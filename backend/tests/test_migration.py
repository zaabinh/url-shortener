import pytest
from sqlalchemy import create_engine, inspect, text
from sqlalchemy.exc import IntegrityError

from app.db.migrate import migrate_ownership


def test_existing_rows_survive_repeatable_ownership_migration():
    engine = create_engine("sqlite://")
    with engine.begin() as connection:
        connection.execute(text("""CREATE TABLE urls (
            id VARCHAR(32) PRIMARY KEY, short_code VARCHAR(32) UNIQUE NOT NULL,
            original_url VARCHAR(2048) NOT NULL, click_count INTEGER NOT NULL,
            created_at TIMESTAMP, expires_at TIMESTAMP NOT NULL)"""))
        connection.execute(text("""INSERT INTO urls VALUES (
            'legacy-id', 'legacy', 'https://example.com', 17,
            '2026-01-01', '2099-01-01')"""))
    migrate_ownership(engine)
    migrate_ownership(engine)
    with engine.connect() as connection:
        row = connection.execute(text("SELECT short_code, original_url, click_count, owner_token_hash FROM urls")).one()
        assert tuple(row) == ("legacy", "https://example.com", 17, None)
        assert "ix_urls_owner_created_id" in {index["name"] for index in inspect(connection).get_indexes("urls")}
    engine.dispose()


def test_migration_initializes_empty_database():
    engine = create_engine("sqlite://")
    migrate_ownership(engine)
    migrate_ownership(engine)
    assert "owner_token_hash" in {column["name"] for column in inspect(engine).get_columns("urls")}
    engine.dispose()


@pytest.mark.parametrize("global_index", [True, False])
def test_scoped_migration_preserves_old_aliases_and_backfills_stable_public_codes(global_index):
    engine = create_engine("sqlite://")
    with engine.begin() as connection:
        unique = "" if global_index else "UNIQUE"
        connection.execute(text(f"""CREATE TABLE urls (
            id VARCHAR(32) PRIMARY KEY, short_code VARCHAR(32) NOT NULL {unique},
            original_url VARCHAR(2048) NOT NULL, click_count INTEGER NOT NULL,
            created_at TIMESTAMP, expires_at TIMESTAMP NOT NULL, owner_token_hash VARCHAR(64))"""))
        if global_index:
            connection.execute(text("CREATE UNIQUE INDEX ix_urls_short_code ON urls (short_code)"))
        connection.execute(text("""INSERT INTO urls VALUES (
            'old', 'shared', 'https://example.com/old', 42, '2026-01-01', '2099-01-01', :owner)"""), {"owner": "a" * 64})
    migrate_ownership(engine)
    with engine.begin() as connection:
        old = connection.execute(text("SELECT legacy_code, owner_public_id, click_count FROM urls WHERE id='old'")).one()
        assert old.legacy_code == "shared" and len(old.owner_public_id) == 32 and old.click_count == 42
        connection.execute(text("""INSERT INTO urls (id, short_code, original_url, click_count, expires_at, owner_token_hash, owner_public_id)
            VALUES ('new', 'shared', 'https://example.com/new', 0, '2099-01-01', :owner, :public)"""), {"owner": "b" * 64, "public": "c" * 32})
    migrate_ownership(engine)
    with engine.connect() as connection:
        alias = connection.scalar(text("SELECT legacy_code FROM urls WHERE id='new'"))
        assert len(alias) == 8 and alias.isalnum() and alias != 'shared'
    migrate_ownership(engine)
    with engine.connect() as connection:
        assert connection.scalar(text("SELECT legacy_code FROM urls WHERE id='new'")) == alias
    with pytest.raises(IntegrityError), engine.begin() as connection:
        connection.execute(text("""INSERT INTO urls (id, short_code, original_url, click_count, expires_at, owner_token_hash, owner_public_id)
            VALUES ('duplicate', 'shared', 'https://example.com/duplicate', 0, '2099-01-01', :owner, :public)"""), {"owner": "b" * 64, "public": "c" * 32})
    engine.dispose()
