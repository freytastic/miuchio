DROP TABLE IF EXISTS owner_removals;
DROP TABLE IF EXISTS removal_requests;

ALTER TABLE users ADD COLUMN suspended_at TIMESTAMPTZ;

CREATE TABLE reports (
    id             UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    album_id       UUID NOT NULL,
    media_id       UUID,
    media_upload   UUID,
    kind           TEXT NOT NULL CHECK (kind IN ('photo', 'person')),
    subject_token  BYTEA NOT NULL,
    subject_enc    BYTEA NOT NULL,
    reporter_token BYTEA NOT NULL,
    reporter_enc   BYTEA NOT NULL,
    sealed         BYTEA NOT NULL,
    created_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    resolved_at    TIMESTAMPTZ,
    resolution     TEXT CHECK (resolution IN ('dismissed', 'inconclusive', 'removed', 'suspended')),
    CHECK ((resolved_at IS NULL) = (resolution IS NULL)),
    CHECK (kind <> 'photo' OR (media_id IS NOT NULL AND media_upload IS NOT NULL))
);

CREATE INDEX idx_reports_open ON reports(created_at) WHERE resolved_at IS NULL;
CREATE INDEX idx_reports_resolved ON reports(resolved_at) WHERE resolved_at IS NOT NULL;

CREATE TABLE moderation_actions (
    id         UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    report_id  UUID,
    action     TEXT NOT NULL CHECK (action IN ('dismissed', 'inconclusive', 'removed', 'suspended', 'unsuspended')),
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

CREATE INDEX idx_moderation_actions_report ON moderation_actions(report_id);
