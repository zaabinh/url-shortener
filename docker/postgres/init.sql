CREATE TABLE IF NOT EXISTS urls (
    id UUID PRIMARY KEY,
    short_code VARCHAR(32) NOT NULL UNIQUE,
    original_url VARCHAR(2048) NOT NULL,
    click_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL,
    owner_token_hash VARCHAR(64)
);
CREATE INDEX IF NOT EXISTS ix_urls_owner_created_id
    ON urls (owner_token_hash, created_at DESC, id DESC);
