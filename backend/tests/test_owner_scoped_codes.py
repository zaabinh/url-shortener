from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.db.models import Url
from app.main import app
from app.services import cache_service


def test_duplicate_codes_are_scoped_in_database_redirects_cache_and_delete(client, db, monkeypatch):
    values = {}
    cache = MagicMock()
    cache.get.side_effect = lambda key: values.get(key)
    cache.set.side_effect = lambda key, value, **kwargs: values.update({key: value})
    cache.delete.side_effect = lambda key: values.pop(key, None)
    monkeypatch.setattr(cache_service, "_client", cache)
    with TestClient(app, base_url="https://testserver") as other:
        assert other.post("/api/session").status_code == 204
        links = []
        for browser, suffix in [(client, "a"), (other, "b")]:
            response = browser.post("/api/urls", json={"short_code": "shared", "original_url": f"https://example.com/{suffix}"})
            assert response.status_code == 201
            links.append(response.json())
            assert browser.post("/api/urls", json={"short_code": "shared", "original_url": "https://example.com/duplicate"}).status_code == 409
        a, b = links
        assert a["short_path"] != b["short_path"]
        assert a["short_path"].startswith("/u/")
        assert client.get("/shared", follow_redirects=False).status_code == 404
        assert [r["id"] for r in client.get("/api/urls").json()] == [a["id"]]
        assert [r["id"] for r in other.get("/api/urls").json()] == [b["id"]]
        for item in [a, b, a]:
            response = other.get(item["short_path"], follow_redirects=False)
            assert response.status_code == 302
            assert response.headers["location"] == item["original_url"]
        rows = {str(row.id): row for row in db.scalars(select(Url))}
        db.expire_all()
        assert rows[a["id"]].click_count == 2
        assert rows[b["id"]].click_count == 1
        assert rows[a["id"]].owner_token_hash not in a["short_path"]
        assert len(values) == 2
        rows[a["id"]].expires_at = datetime.now(timezone.utc) - timedelta(seconds=1)
        db.commit()
        assert other.get(a["short_path"], follow_redirects=False).status_code == 410
        assert other.get(b["short_path"], follow_redirects=False).status_code == 302
        assert client.delete("/api/urls/shared").status_code == 204
        assert other.get(a["short_path"], follow_redirects=False).status_code == 404
        assert other.get(b["short_path"], follow_redirects=False).status_code == 302
        assert len(values) == 1
        assert other.delete("/api/urls/shared").status_code == 204
        assert values == {}


def test_legacy_alias_does_not_block_new_owners_and_never_points_to_them(client, db):
    db.add(Url(short_code="old", legacy_code="old", original_url="https://example.com/legacy",
               expires_at=datetime.now(timezone.utc) + timedelta(days=1)))
    db.commit()
    created = client.post("/api/urls", json={"short_code": "old", "original_url": "https://example.com/new"})
    assert created.status_code == 201
    assert client.get("/old", follow_redirects=False).headers["location"] == "https://example.com/legacy"
    assert client.get(created.json()["short_path"], follow_redirects=False).headers["location"] == "https://example.com/new"
    assert client.delete("/api/urls/old").status_code == 204
    assert client.get("/old", follow_redirects=False).headers["location"] == "https://example.com/legacy"
