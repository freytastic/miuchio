ALTER TABLE account_deletions
    DROP COLUMN IF EXISTS delete_interactions,
    DROP COLUMN IF EXISTS delete_media;
ALTER TABLE users DROP COLUMN IF EXISTS delete_interactions_on_leave;

DROP TABLE IF EXISTS interaction_key_checks;
DROP TABLE IF EXISTS interaction_erasures;
DROP TABLE IF EXISTS interaction_quarantine;
DROP TABLE IF EXISTS interaction_deletions;
DROP TABLE IF EXISTS interactions;

ALTER TABLE albums
    DROP COLUMN IF EXISTS interaction_cleanup,
    DROP COLUMN IF EXISTS interaction_floor,
    DROP COLUMN IF EXISTS interaction_generation;

DROP INDEX IF EXISTS idx_media_reservation;
