CREATE TABLE IF NOT EXISTS urls (
    id UUID PRIMARY KEY,
    short_code VARCHAR(32) NOT NULL,
    original_url VARCHAR(2048) NOT NULL,
    click_count INTEGER NOT NULL DEFAULT 0,
    created_at TIMESTAMPTZ DEFAULT NOW(),
    expires_at TIMESTAMPTZ NOT NULL,
    owner_token_hash VARCHAR(64),
    owner_public_id VARCHAR(32),
    legacy_code VARCHAR(32)
);
CREATE INDEX IF NOT EXISTS ix_urls_owner_created_id
    ON urls (owner_token_hash, created_at DESC, id DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_urls_owner_shortcode ON urls (owner_token_hash, short_code);
CREATE UNIQUE INDEX IF NOT EXISTS uq_urls_public_shortcode ON urls (owner_public_id, short_code);
CREATE UNIQUE INDEX IF NOT EXISTS uq_urls_legacy_code ON urls (legacy_code);
