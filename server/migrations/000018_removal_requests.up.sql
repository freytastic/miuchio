DROP TABLE IF EXISTS moderation_actions;
DROP TABLE IF EXISTS reports;
ALTER TABLE users DROP COLUMN IF EXISTS suspended_at;

-- A member asking the album owner to remove a photo. Goes with the photo
CREATE TABLE removal_requests (
    -- New for every ask, so asking again after a Keep is a new request
    id              UUID NOT NULL DEFAULT gen_random_uuid() UNIQUE,
    album_id        UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    media_id        UUID NOT NULL REFERENCES media(id) ON DELETE CASCADE,
    requester_token BYTEA NOT NULL,
    created_at      TIMESTAMPTZ NOT NULL DEFAULT date_trunc('hour', now()),
    PRIMARY KEY (media_id, requester_token)
);

CREATE INDEX idx_removal_requests_album ON removal_requests(album_id);

-- Tells an uploader the owner removed their photo, kept for a while since
-- the photo row itself is gone
CREATE TABLE owner_removals (
    album_id       UUID NOT NULL REFERENCES albums(id) ON DELETE CASCADE,
    uploader_token BYTEA NOT NULL,
    -- The upload's reservation id, since media ids can be reused
    upload_id      UUID NOT NULL,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT date_trunc('hour', now()),
    PRIMARY KEY (album_id, uploader_token, upload_id)
);

CREATE INDEX idx_owner_removals_created ON owner_removals(created_at);
