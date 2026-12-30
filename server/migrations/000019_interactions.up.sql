-- Fails on a duplicate, which has to be investigated rather than rewritten
CREATE UNIQUE INDEX idx_media_reservation ON media(reservation_id);

ALTER TABLE albums
    ADD COLUMN interaction_generation BIGINT NOT NULL DEFAULT 0,
    -- Oldest cursor the kept deletion markers can still bring up to date
    ADD COLUMN interaction_floor BIGINT NOT NULL DEFAULT 0,
    -- A deletion committed while its interactions could not be opened
    ADD COLUMN interaction_cleanup BOOLEAN NOT NULL DEFAULT FALSE;

-- The author, photo and upload are inside sealed_metadata, so no column
-- groups rows by either
CREATE TABLE interactions (
    album_id        UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    interaction_id  UUID NOT NULL,
    created_seq     BIGINT NOT NULL,
    epoch           INTEGER NOT NULL,
    format          SMALLINT NOT NULL,
    key_version     SMALLINT NOT NULL,
    sealed_metadata BYTEA NOT NULL,
    payload         BYTEA NOT NULL,
    PRIMARY KEY (album_id, interaction_id)
);

CREATE UNIQUE INDEX idx_interactions_seq ON interactions(album_id, created_seq);

CREATE TABLE interaction_deletions (
    album_id       UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    interaction_id UUID NOT NULL,
    deleted_seq    BIGINT NOT NULL,
    expires_hour   TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (album_id, interaction_id)
);

CREATE UNIQUE INDEX idx_interaction_deletions_seq ON interaction_deletions(album_id, deleted_seq);
CREATE INDEX idx_interaction_deletions_expiry ON interaction_deletions(expires_hour);

-- Rows whose metadata no longer opens under a healthy key, never purged by age
CREATE TABLE interaction_quarantine (
    album_id        UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    interaction_id  UUID NOT NULL,
    created_seq     BIGINT NOT NULL,
    epoch           INTEGER NOT NULL,
    format          SMALLINT NOT NULL,
    key_version     SMALLINT NOT NULL,
    sealed_metadata BYTEA NOT NULL,
    payload         BYTEA NOT NULL,
    PRIMARY KEY (album_id, interaction_id)
);

-- Kept until every row it could cover has been checked. Later stays are
-- outside through_generation
CREATE TABLE interaction_erasures (
    album_id           UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    author_token       BYTEA NOT NULL,
    through_generation INTEGER NOT NULL,
    PRIMARY KEY (album_id, author_token)
);

-- Written once by provision-interaction-key, so a wrong key is caught before
-- it touches a record
CREATE TABLE interaction_key_checks (
    key_version SMALLINT NOT NULL,
    purpose     TEXT NOT NULL,
    sealed      BYTEA NOT NULL,
    PRIMARY KEY (key_version, purpose)
);

ALTER TABLE users ADD COLUMN delete_interactions_on_leave BOOLEAN NOT NULL DEFAULT FALSE;

-- Frozen at acceptance. Omitted choices delete, as deletion always did
ALTER TABLE account_deletions
    ADD COLUMN delete_media BOOLEAN NOT NULL DEFAULT TRUE,
    ADD COLUMN delete_interactions BOOLEAN NOT NULL DEFAULT TRUE;
