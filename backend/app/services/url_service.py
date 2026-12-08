import logging
import sqlite3
from datetime import datetime, timedelta, timezone

from sqlalchemy import delete as sql_delete, select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.orm import Session

from app.core.config import settings
from app.db.models import Url
from app.schemas.url import RESERVED_SHORT_CODES, UrlCreate
from app.services import cache_service
from app.utils.short_code import generate_public_code, generate_short_code
from app.utils.ownership import public_owner_id

logger = logging.getLogger(__name__)
MAX_ATTEMPTS = 10


class CodeGenerationError(Exception):
    pass


class ShortCodeTaken(Exception):
    pass


def _as_utc(value: datetime) -> datetime:
    # Legacy naive timestamps are assumed to have been stored in UTC.
    return value.replace(tzinfo=timezone.utc) if value.tzinfo is None else value.astimezone(timezone.utc)


def _short_code_collision(error: IntegrityError) -> bool:
    original = error.orig
    if getattr(original, "sqlstate", None) == "23505":
        constraint = getattr(getattr(original, "diag", None), "constraint_name", None)
        return constraint in {"uq_urls_owner_shortcode", "uq_urls_public_shortcode"}
    return isinstance(original, sqlite3.IntegrityError) and str(original) in {
        "UNIQUE constraint failed: urls.owner_token_hash, urls.short_code",
        "UNIQUE constraint failed: urls.owner_public_id, urls.short_code",
    }


def _public_code_collision(error: IntegrityError) -> bool:
    original = error.orig
    if getattr(original, "sqlstate", None) == "23505":
        return getattr(getattr(original, "diag", None), "constraint_name", None) == "uq_urls_legacy_code"
    return isinstance(original, sqlite3.IntegrityError) and str(original) == "UNIQUE constraint failed: urls.legacy_code"


def create_short_url(db: Session, payload: UrlCreate, owner_token_hash: str) -> Url:
    expiration = payload.expires_at or datetime.now(timezone.utc) + timedelta(days=30)
    custom_code = payload.short_code
    attempts = MAX_ATTEMPTS
    for attempt in range(attempts):
        # Old owner-scoped codes may already use a newly requested public code.
        short_code = custom_code if custom_code and attempt == 0 else generate_short_code(settings.short_code_length)
        if short_code.lower() in RESERVED_SHORT_CODES:
            continue
        url = Url(short_code=short_code,
                  legacy_code=custom_code or generate_public_code(),
                  owner_token_hash=owner_token_hash,
                  owner_public_id=public_owner_id(owner_token_hash),
                  original_url=str(payload.original_url),
                  created_at=datetime.now(timezone.utc), expires_at=_as_utc(expiration))
        db.add(url)
        try:
            db.commit()
        except IntegrityError as error:
            db.rollback()
            if _public_code_collision(error):
                if custom_code is not None:
                    raise ShortCodeTaken() from error
                logger.warning("Public alias collision (attempt %d/%d)", attempt + 1, attempts)
                continue
            if not _short_code_collision(error):
                raise
            logger.warning("Short code collision (attempt %d/%d)", attempt + 1, attempts)
            continue
        db.refresh(url)
        logger.info("[DATABASE] Created %s", url.short_code)
        return url
    raise CodeGenerationError("Could not allocate a short code")


def list_urls(db: Session, owner_token_hash: str, limit: int = 20, offset: int = 0) -> list[Url]:
    return list(db.scalars(
        select(Url)
        .where(Url.owner_token_hash == owner_token_hash)
        .order_by(Url.created_at.desc(), Url.id.desc()).offset(offset).limit(limit)
    ))


def delete_url(db: Session, short_code: str, owner_token_hash: str) -> bool:
    row = db.execute(
        sql_delete(Url).where(Url.short_code == short_code, Url.owner_token_hash == owner_token_hash)
        .returning(Url).execution_options(synchronize_session=False)
    ).scalar_one_or_none()
    db.commit()
    if row is None:
        return False
    cache_keys = {row.short_path.lstrip("/")}
    if row.owner_public_id:
        cache_keys.add(f"u/{row.owner_public_id}/{row.short_code}")
    for cache_key in cache_keys:
        cache_service.delete_cached_url(cache_key)
    return True


def resolve_short_code(db: Session, short_code: str, owner_public_id: str | None = None) -> tuple[str | None, int]:
    scope = (Url.legacy_code == short_code) if owner_public_id is None else (
        (Url.owner_public_id == owner_public_id) & (Url.short_code == short_code)
    )
    cache_key = short_code if owner_public_id is None else f"u/{owner_public_id}/{short_code}"
    cached = cache_service.get_cached_url(cache_key)
    click = (
        update(Url).where(scope)
        .values(click_count=Url.click_count + 1)
        .execution_options(synchronize_session=False)
    )
    if cached is not None:
        # Validate cached mappings too: a deleted/reused code must not use an old destination.
        matched = db.execute(
            click.where(Url.original_url == cached, Url.expires_at > datetime.now(timezone.utc))
            .returning(Url.short_code)
        ).scalar_one_or_none()
        db.commit()
        if matched is not None:
            return cached, 302
        cache_service.delete_cached_url(cache_key)

    logger.info("[DATABASE] Query PostgreSQL: %s", short_code)
    # The guarded UPDATE returns a fresh mapping and increments clicks exactly once.
    row = db.execute(
        click.where(Url.expires_at > datetime.now(timezone.utc))
        .returning(Url.original_url, Url.expires_at)
    ).first()
    db.commit()
    if row is None:
        cache_service.delete_cached_url(cache_key)
        # Select a column, not a stale ORM object when expire_on_commit=False.
        expiration = db.scalar(select(Url.expires_at).where(scope))
        expired = expiration is not None and _as_utc(expiration) <= datetime.now(timezone.utc)
        return None, 410 if expired else 404
    destination, expiration = row
    # A reused code must never redirect to a stale cached destination.
    if cached != destination:
        remaining = int((_as_utc(expiration) - datetime.now(timezone.utc)).total_seconds())
        cache_service.cache_url(cache_key, destination, ttl_seconds=min(settings.cache_ttl_seconds, remaining))
    return destination, 302
