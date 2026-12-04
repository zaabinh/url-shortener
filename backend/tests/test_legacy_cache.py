from datetime import datetime, timedelta, timezone
from unittest.mock import MagicMock

from app.db.models import Url
from app.services import cache_service
from app.utils.ownership import public_owner_id
from conftest import TEST_OWNER_HASH


def test_deleting_owned_legacy_link_invalidates_both_public_paths(client, db, monkeypatch):
    namespace = public_owner_id(TEST_OWNER_HASH)
    db.add(Url(short_code="old", legacy_code="old", owner_token_hash=TEST_OWNER_HASH,
               owner_public_id=namespace, original_url="https://example.com/old",
               expires_at=datetime.now(timezone.utc) + timedelta(days=1)))
    db.commit()
    values = {}
    cache = MagicMock()
    cache.get.side_effect = lambda key: values.get(key)
    cache.set.side_effect = lambda key, value, **kwargs: values.update({key: value})
    cache.delete.side_effect = lambda key: values.pop(key, None)
    monkeypatch.setattr(cache_service, "_client", cache)
    for path in ["/old", f"/u/{namespace}/old"]:
        assert client.get(path, follow_redirects=False).status_code == 302
    assert len(values) == 2
    assert client.get("/api/urls").json()[0]["short_path"] == "/old"
    assert client.delete("/api/urls/old").status_code == 204
    assert values == {}
