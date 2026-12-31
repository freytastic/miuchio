-- Where one session's phone gets alerts. Logout, moving the account and
-- deleting it all delete the session, and this row goes with it
CREATE TABLE push_registrations (
    session_id     UUID PRIMARY KEY REFERENCES sessions(id) ON DELETE CASCADE,
    platform       TEXT NOT NULL CHECK (platform IN ('android', 'ios')),
    key_version    SMALLINT NOT NULL CHECK (key_version BETWEEN 1 AND 255),
    sealed_address BYTEA NOT NULL,
    -- Keyed, so one phone never keeps two sessions' alerts
    address_tag    BYTEA NOT NULL UNIQUE CHECK (octet_length(address_tag) = 32),
    types          TEXT[] NOT NULL CHECK (
        cardinality(types) > 0
        AND types <@ ARRAY['interactions', 'photos', 'albums', 'requests', 'members'])
);

-- The stay the member accepted on their phone, compared with joins like
-- acked_joins. Only decides alerts, never access
ALTER TABLE album_members ADD COLUMN accepted_joins INTEGER NOT NULL DEFAULT 0;
UPDATE album_members SET accepted_joins = joins WHERE role = 'admin';
