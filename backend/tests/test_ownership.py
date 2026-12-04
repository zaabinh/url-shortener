from datetime import datetime, timedelta, timezone
from hashlib import sha256

from fastapi.testclient import TestClient
from sqlalchemy import select

from app.core.config import settings
from app.db.models import Url
from app.main import app


def test_clients_only_list_and_delete_their_own_links(client, db):
    with TestClient(app, base_url="https://testserver") as other:
        assert other.post("/api/session").status_code == 204
        first = client.post("/api/urls", json={"original_url": "https://example.com/a"}).json()
        second = other.post("/api/urls", json={"original_url": "https://example.com/b"}).json()
        assert [item["id"] for item in client.get("/api/urls").json()] == [first["id"]]
        assert [item["id"] for item in other.get("/api/urls").json()] == [second["id"]]
        assert other.delete(f'/api/urls/{first["short_code"]}').status_code == 404
        assert other.get(first["short_path"], follow_redirects=False).status_code == 302
        assert db.scalar(select(Url.click_count).where(Url.short_code == first["short_code"])) == 1
        assert client.delete(f'/api/urls/{first["short_code"]}').status_code == 204
        assert other.delete(f'/api/urls/{second["short_code"]}').status_code == 204


def test_missing_cookie_cannot_manage_links_and_legacy_links_stay_public(client, db):
    db.add(Url(short_code="legacy", legacy_code="legacy", original_url="https://example.com/old",
               expires_at=datetime.now(timezone.utc) + timedelta(days=1)))
    db.commit()
    assert client.get("/api/urls").json() == []
    assert client.delete("/api/urls/legacy").status_code == 404
    with TestClient(app, base_url="https://testserver") as visitor:
        assert visitor.get("/api/urls").json() == []
        assert visitor.delete("/api/urls/legacy").status_code == 404
        assert visitor.post("/api/urls", json={"original_url": "https://example.com"}).status_code == 401
        assert visitor.get("/legacy", follow_redirects=False).status_code == 302


def test_cookie_is_private_host_only_and_only_its_hash_is_stored(client, db):
    response = client.post("/api/session")
    cookie = response.headers["set-cookie"]
    assert "HttpOnly" in cookie and "Secure" in cookie and "SameSite=lax" in cookie
    assert "Domain=" not in cookie and "Path=/" in cookie
    token = client.cookies.get("__Host-urlshortener_owner")
    assert len(token) == 43
    assert client.post("/api/session").status_code == 204
    assert client.cookies.get("__Host-urlshortener_owner") == token
    response = client.post("/api/urls", json={"original_url": "https://example.com"})
    row = db.scalar(select(Url))
    assert row.owner_token_hash == sha256(token.encode()).hexdigest()
    assert "owner_token_hash" not in response.json()
    assert token not in response.text


def test_lost_or_malformed_cookie_never_falls_back_to_all_links(client):
    code = client.post("/api/urls", json={"original_url": "https://example.com"}).json()["short_code"]
    client.cookies.clear()
    assert client.get("/api/urls").json() == []
    assert client.delete(f"/api/urls/{code}").status_code == 404
    client.cookies.set("__Host-urlshortener_owner", "invalid")
    assert client.get("/api/urls").json() == []
    assert client.post("/api/session").status_code == 204
    assert client.get("/api/urls").json() == []


def test_cross_origin_writes_are_rejected_even_with_owner_cookie(client):
    code = client.post("/api/urls", json={"original_url": "https://example.com"}).json()["short_code"]
    headers = {"Origin": "https://untrusted.zaabinh.id.vn"}
    assert client.post("/api/session", headers=headers).status_code == 403
    assert client.post("/api/urls", headers=headers, json={"original_url": "https://example.com"}).status_code == 403
    assert client.delete(f"/api/urls/{code}", headers=headers).status_code == 403
    assert client.delete(f"/api/urls/{code}").status_code == 204


def test_local_http_cookie_configuration(client, monkeypatch):
    monkeypatch.setattr(settings, "owner_cookie_secure", False)
    response = client.post("/api/session")
    assert response.status_code == 204
    assert "urlshortener_owner=" in response.headers["set-cookie"]
    assert "Secure" not in response.headers["set-cookie"]


def test_trusted_frontend_can_send_credentialed_requests(client):
    origin = settings.cors_origin_list[0]
    response = client.post("/api/session", headers={"Origin": origin})
    assert response.status_code == 204
    assert response.headers["access-control-allow-origin"] == origin
    assert response.headers["access-control-allow-credentials"] == "true"
    assert response.headers["cache-control"] == "no-store"
    assert client.get("/api/urls").headers["cache-control"] == "no-store"


def test_pagination_filters_owner_before_limit_and_offset(client, db):
    for i in range(4):
        client.post("/api/urls", json={"original_url": f"https://example.com/{i}", "short_code": f"mine{i}"})
    db.add(Url(short_code="notmine", original_url="https://example.com/legacy",
               created_at=datetime.now(timezone.utc) + timedelta(days=1),
               expires_at=datetime.now(timezone.utc) + timedelta(days=2)))
    db.commit()
    assert [row["short_code"] for row in client.get("/api/urls?limit=2&offset=1").json()] == ["mine2", "mine1"]
