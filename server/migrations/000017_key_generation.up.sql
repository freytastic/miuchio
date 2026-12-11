-- Counts restores. A phone holds the generation its keys came with, so one
-- still holding keys from before a restore elsewhere is told apart from the
-- phone that restored, though both hold the same keys
ALTER TABLE users ADD COLUMN key_generation BIGINT NOT NULL DEFAULT 0;
