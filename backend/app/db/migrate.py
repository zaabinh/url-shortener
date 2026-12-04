"""Add anonymous ownership to an existing schema without claiming legacy links."""
from sqlalchemy import inspect, text

from app.db.database import engine
from app.db.models import Url


def migrate_ownership(target_engine=engine):
    with target_engine.begin() as connection:
        if connection.dialect.name == "postgresql":
            connection.execute(text("SELECT pg_advisory_xact_lock(34720261203)"))
        if not inspect(connection).has_table("urls"):
            Url.__table__.create(connection)
            return
        columns = {column["name"] for column in inspect(connection).get_columns("urls")}
        if "owner_token_hash" not in columns:
            connection.execute(text("ALTER TABLE urls ADD COLUMN owner_token_hash VARCHAR(64)"))
        for index in Url.__table__.indexes:
            if index.name == "ix_urls_owner_created_id":
                index.create(connection, checkfirst=True)


if __name__ == "__main__":
    migrate_ownership()
