-- One locked key backup per account, opaque to the server. Turning backup
-- off clears blob but keeps the row, so version never repeats and a phone
-- holding an older version cannot overwrite a newer backup
CREATE TABLE user_backups (
    user_id    UUID PRIMARY KEY REFERENCES users(id) ON DELETE CASCADE,
    version    BIGINT NOT NULL,
    blob       BYTEA,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT date_trunc('hour', now())
);
