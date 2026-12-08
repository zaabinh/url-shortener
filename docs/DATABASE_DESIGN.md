# Database design

PostgreSQL is the source of truth. backend/app/db/models.py defines a single urls table, with no user account or per-click analytics tables.

| Column | Type | Constraints/default |
|---|---|---|
| id | UUID | Primary key; Python uuid4 |
| short_code | VARCHAR(32) | NOT NULL; unique with owner_token_hash |
| original_url | VARCHAR(2048) | NOT NULL |
| click_count | INTEGER | NOT NULL; ORM default 0 |
| created_at | TIMESTAMPTZ | Server default NOW(); nullable for legacy records |
| expires_at | TIMESTAMPTZ | NOT NULL |
| owner_token_hash | VARCHAR(64) | Private ownership hash; NULL for unclaimed legacy links |
| owner_public_id | VARCHAR(32) | Public namespace for /u/{owner_id}/{short_code} |
| legacy_code | VARCHAR(32) | Globally unique public code; custom input or eight random characters; existing aliases preserved |

UUID and click_count defaults run through the ORM; raw SQL inserts must supply those values. Run python -m app.db.migrate to initialize or migrate the schema. The repeatable migration removes global short_code uniqueness, preserves existing aliases, and creates unique indexes for owner/code, public namespace/code and legacy aliases.

## URL lifecycle

Only HTTP/HTTPS destinations up to 2048 characters are accepted. Explicit expires_at must include a timezone and be in the future; omitted expiration defaults to 30 days. Times are normalized to UTC. Legacy naive timestamps are treated as UTC when evaluating expiration.

Multiple links may share a destination. Custom public codes are case-sensitive and globally unique through uq_urls_legacy_code. A claimed code returns HTTP 409, including collisions with historical aliases and concurrent inserts. Blank input generates an eight-character public code and retries collisions up to 10 times. The owner-scoped short_code remains the management key for compatibility; if an older management key already uses a newly requested public code, creation generates a different internal key. Other integrity failures are not retried as collisions.

New public redirects use /{public_code}, with no owner ID in the URL. The historical
legacy_code column stores this alias; its unique index also prevents collisions with
older /short_code links. Migration backfills aliases for existing owner-scoped rows
without changing ownership or counters. /u/{owner_id}/{short_code} remains supported.
Redirects use a conditional UPDATE with RETURNING to check expiration, increment
clicks and retrieve the destination. Missing links return 404; expired links return
410 without increasing clicks. SQL increments avoid lost concurrent updates.

Lists sort by created_at descending, then id descending, with limit/offset pagination. Pages can shift when records are inserted or removed between requests. Deletion commits the database change before invalidating cache.

## Redis

The url:{redirect_path_without_leading_slash} key stores the destination, including
the public alias or the full legacy owner-scoped path. TTL cannot exceed either
the remaining URL lifetime or CACHE_TTL_SECONDS. TTL 0 skips cache writes. Cache
hits still perform a conditional database UPDATE and verify the cached destination.
Stale cache entries are discarded. Redis failures fall back to PostgreSQL;
database failures return 503.

Ownership columns are required by the current model and are added by the repeatable
migration. Older SERIAL or expired_at schemas need a separate data-preserving migration.
