"""Repeatable ownership migration preserving existing public aliases."""
from sqlalchemy import inspect, text
from sqlalchemy.schema import CreateTable

from app.db.database import engine
from app.db.models import Url
from app.utils.ownership import public_owner_id
from app.utils.short_code import generate_public_code


def migrate_ownership(target_engine=engine):
    with target_engine.begin() as connection:
        dialect = connection.dialect.name
        if dialect == "postgresql":
            connection.execute(text("SELECT pg_advisory_xact_lock(34720261203)"))
        elif dialect == "sqlite":
            # Keep SQLite DDL and the table copy in a single transaction.
            connection.exec_driver_sql("BEGIN IMMEDIATE")
        if not inspect(connection).has_table("urls"):
            Url.__table__.create(connection)
            return
        columns = {column["name"] for column in inspect(connection).get_columns("urls")}
        for name, length in [("owner_token_hash", 64), ("owner_public_id", 32), ("legacy_code", 32)]:
            if name not in columns:
                connection.execute(text(f"ALTER TABLE urls ADD COLUMN {name} VARCHAR({length})"))
        if "legacy_code" not in columns:
            # Preserve original /short_code links; scoped rows get random aliases below.
            connection.execute(text("UPDATE urls SET legacy_code = short_code"))
        owners = connection.execute(text("SELECT DISTINCT owner_token_hash FROM urls WHERE owner_token_hash IS NOT NULL AND owner_public_id IS NULL")).scalars().all()
        for owner in owners:
            connection.execute(text("UPDATE urls SET owner_public_id=:public WHERE owner_token_hash=:owner AND owner_public_id IS NULL"),
                               {"public": public_owner_id(owner), "owner": owner})
        schema = inspect(connection)
        constraints = [c for c in schema.get_unique_constraints("urls") if c["column_names"] == ["short_code"]]
        indexes = [i for i in schema.get_indexes("urls") if i["unique"] and i["column_names"] == ["short_code"]]
        quote = connection.dialect.identifier_preparer.quote
        has_global_unique = bool(constraints or indexes)
        if dialect == "sqlite":
            # PRAGMA also sees autoindexes when SQLite's DDL parser misses UNIQUE.
            for item in connection.exec_driver_sql("PRAGMA index_list('urls')").all():
                if item[2] and [row[2] for row in connection.exec_driver_sql(f"PRAGMA index_info({quote(item[1])})")] == ["short_code"]:
                    has_global_unique = True
        if dialect == "sqlite" and has_global_unique:
            # SQLite cannot drop inline UNIQUE; copy rows inside the transaction.
            connection.exec_driver_sql("ALTER TABLE urls RENAME TO urls_before_owner_codes")
            for index in inspect(connection).get_indexes("urls_before_owner_codes"):
                connection.exec_driver_sql(f"DROP INDEX {quote(index['name'])}")
            connection.execute(CreateTable(Url.__table__))
            names = ", ".join(quote(column.name) for column in Url.__table__.columns)
            connection.exec_driver_sql(f"INSERT INTO urls ({names}) SELECT {names} FROM urls_before_owner_codes")
            connection.exec_driver_sql("DROP TABLE urls_before_owner_codes")
        elif dialect == "postgresql":
            for constraint in constraints:
                connection.exec_driver_sql(f"ALTER TABLE urls DROP CONSTRAINT {quote(constraint['name'])}")
            for index in indexes:
                if not index.get("duplicates_constraint"):
                    connection.exec_driver_sql(f"DROP INDEX IF EXISTS {quote(index['name'])}")
        for index in Url.__table__.indexes:
            index.create(connection, checkfirst=True)
        # Shorten existing owner-scoped links without changing their old public paths.
        missing = connection.execute(text("SELECT id FROM urls WHERE legacy_code IS NULL")).scalars().all()
        if missing:
            used = set(connection.execute(text("SELECT legacy_code FROM urls WHERE legacy_code IS NOT NULL")).scalars())
            for row_id in missing:
                for _ in range(10):
                    alias = generate_public_code()
                    if alias not in used:
                        break
                else:
                    raise RuntimeError("Could not allocate a public alias during migration")
                connection.execute(text("UPDATE urls SET legacy_code=:alias WHERE id=:id AND legacy_code IS NULL"),
                                   {"alias": alias, "id": row_id})
                used.add(alias)


if __name__ == "__main__":
    migrate_ownership()
