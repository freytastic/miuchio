-- Sessions a restore ended on the account's other phones. Kept only to tell
-- that phone its account moved, so it clears itself instead of reading as
-- signed out. Expired rows answer nothing
CREATE TABLE moved_sessions (
    token_hash BYTEA PRIMARY KEY,
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    expires_at TIMESTAMPTZ NOT NULL
);

CREATE INDEX moved_sessions_user_id_idx ON moved_sessions (user_id);
