from sqlalchemy import create_engine, inspect, text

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
