-- When the photo or the person was added, to the minute, sealed under the
-- album MK by the phone that did it. NULL from an older app
ALTER TABLE media
    ADD COLUMN time_ct BYTEA CHECK (octet_length(time_ct) = 41);
ALTER TABLE album_members
    ADD COLUMN time_ct BYTEA CHECK (octet_length(time_ct) = 41);
