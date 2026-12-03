import os
from hashlib import sha256

# Tests never load or mutate the developer's PostgreSQL/Redis databases.
os.environ["DATABASE_URL"] = "sqlite://"
os.environ["REDIS_URL"] = ""
os.environ["OWNER_COOKIE_SECURE"] = "true"
TEST_OWNER_TOKEN = "a" * 43
TEST_OWNER_HASH = sha256(TEST_OWNER_TOKEN.encode()).hexdigest()

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import create_engine
from sqlalchemy.orm import sessionmaker
from sqlalchemy.pool import StaticPool

from app.db.database import Base, get_db
from app.main import app
from app.services import cache_service


@pytest.fixture
def db(monkeypatch):
    engine = create_engine("sqlite://", connect_args={"check_same_thread": False}, poolclass=StaticPool)
    Base.metadata.create_all(engine)
    session = sessionmaker(bind=engine, expire_on_commit=False)()
    monkeypatch.setattr(cache_service, "_client", None)
    try:
        yield session
    finally:
        session.close()
        engine.dispose()


@pytest.fixture
def client(db):
    def override_db():
        try:
            yield db
        except Exception:
            db.rollback()
            raise
    app.dependency_overrides[get_db] = override_db
    try:
        with TestClient(app, base_url="https://testserver") as test_client:
            test_client.cookies.set("__Host-urlshortener_owner", TEST_OWNER_TOKEN, domain="testserver.local", path="/")
            assert test_client.post("/api/session").status_code == 204
            yield test_client
    finally:
        app.dependency_overrides.clear()
