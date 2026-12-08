"""Opt-in real PostgreSQL migration checks in a disposable, isolated schema."""
import os
import uuid

from sqlalchemy import create_engine, inspect, text
from sqlalchemy.exc import IntegrityError

from app.db.migrate import migrate_ownership


admin = create_engine(os.environ["DATABASE_URL"])
try:
    for use_index in [True, False]:
        schema = "test_owner_codes_" + uuid.uuid4().hex
        with admin.begin() as connection:
            connection.execute(text(f"CREATE SCHEMA {schema}"))
        isolated = create_engine(os.environ["DATABASE_URL"], connect_args={"options": f"-csearch_path={schema}"})
        try:
            with isolated.begin() as connection:
                unique = "" if use_index else "UNIQUE"
                connection.execute(text(f"""CREATE TABLE urls (
                    id UUID PRIMARY KEY, short_code VARCHAR(32) NOT NULL {unique},
                    original_url VARCHAR(2048) NOT NULL, click_count INTEGER NOT NULL,
                    created_at TIMESTAMPTZ, expires_at TIMESTAMPTZ NOT NULL,
                    owner_token_hash VARCHAR(64))"""))
                if use_index:
                    connection.execute(text("CREATE UNIQUE INDEX ix_urls_short_code ON urls(short_code)"))
                connection.execute(text("""INSERT INTO urls VALUES (
                    :id, 'shared', 'https://example.com/old', 42, NOW(), NOW()+INTERVAL '1 day', :owner)"""),
                                   {"id": uuid.uuid4(), "owner": "a" * 64})
            migrate_ownership(isolated)
            migrate_ownership(isolated)
            with isolated.begin() as connection:
                row = connection.execute(text("SELECT * FROM urls")).one()
                assert row.legacy_code == "shared" and row.click_count == 42
                assert len(row.owner_public_id) == 32
                assert "uq_urls_owner_shortcode" in {i["name"] for i in inspect(connection).get_indexes("urls")}
                connection.execute(text("""INSERT INTO urls
                    (id,short_code,original_url,click_count,expires_at,owner_token_hash,owner_public_id)
                    VALUES (:id,'shared','https://example.com/new',0,NOW()+INTERVAL '1 day',:owner,:public)"""),
                                   {"id": uuid.uuid4(), "owner": "b" * 64, "public": "c" * 32})
            migrate_ownership(isolated)
            with isolated.connect() as connection:
                alias = connection.scalar(text("SELECT legacy_code FROM urls WHERE owner_token_hash=:owner"), {"owner": "b" * 64})
                assert len(alias) == 8 and alias.isalnum() and alias != 'shared'
            try:
                with isolated.begin() as connection:
                    connection.execute(text("""INSERT INTO urls
                        (id,short_code,original_url,click_count,expires_at,owner_token_hash,owner_public_id)
                        VALUES (:id,'shared','https://example.com/duplicate',0,NOW()+INTERVAL '1 day',:owner,:public)"""),
                                       {"id": uuid.uuid4(), "owner": "b" * 64, "public": "c" * 32})
            except IntegrityError:
                pass
            else:
                raise AssertionError("Same-owner duplicate must fail")
            print(f"PASS: PostgreSQL migration from {'unique index' if use_index else 'unique constraint'}")
        finally:
            isolated.dispose()
            with admin.begin() as connection:
                connection.execute(text(f"DROP SCHEMA {schema} CASCADE"))
finally:
    admin.dispose()
