package repository

import (
	"context"
	"errors"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrBackupNotFound = errors.New("backup not found")
	// The stored version is not the one the caller last saw
	ErrBackupConflict = errors.New("backup version conflict")
	// A restore on another phone ended the caller's session while it waited
	ErrBackupSessionEnded = errors.New("session ended")
)

type Backup struct {
	Version int64
	Blob    []byte
}

type BackupRepository struct {
	DB *pgxpool.Pool
}

func NewBackupRepository(db *pgxpool.Pool) *BackupRepository {
	return &BackupRepository{DB: db}
}

func (r *BackupRepository) Get(ctx context.Context, userID uuid.UUID) (Backup, error) {
	var b Backup
	err := r.DB.QueryRow(ctx,
		`SELECT version, blob FROM user_backups WHERE user_id = $1 AND blob IS NOT NULL`,
		userID).Scan(&b.Version, &b.Blob)
	if errors.Is(err, pgx.ErrNoRows) {
		return Backup{}, ErrBackupNotFound
	}
	return b, err
}

func (r *BackupRepository) Exists(ctx context.Context, userID uuid.UUID) (bool, error) {
	var ok bool
	err := r.DB.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM user_backups WHERE user_id = $1 AND blob IS NOT NULL)`,
		userID).Scan(&ok)
	return ok, err
}

// Put replaces the backup only if it is still at expected. Expected 0 means
// no live backup, which also matches a row left by turning backup off
func (r *BackupRepository) Put(ctx context.Context, userID, sessionID uuid.UUID, expected int64, blob []byte) (int64, error) {
	var version int64
	err := r.locked(ctx, userID, sessionID, func(tx pgx.Tx) error {
		if expected == 0 {
			return tx.QueryRow(ctx,
				`INSERT INTO user_backups (user_id, version, blob) VALUES ($1, 1, $2)
				 ON CONFLICT (user_id) DO UPDATE
				   SET version = user_backups.version + 1, blob = EXCLUDED.blob,
				       updated_at = date_trunc('hour', now())
				   WHERE user_backups.blob IS NULL
				 RETURNING version`,
				userID, blob).Scan(&version)
		}
		return tx.QueryRow(ctx,
			`UPDATE user_backups
			 SET version = version + 1, blob = $3, updated_at = date_trunc('hour', now())
			 WHERE user_id = $1 AND version = $2 AND blob IS NOT NULL
			 RETURNING version`,
			userID, expected, blob).Scan(&version)
	})
	return version, err
}

// Delete keeps the row with a raised version so no earlier version matches again
func (r *BackupRepository) Delete(ctx context.Context, userID, sessionID uuid.UUID, expected int64) error {
	return r.locked(ctx, userID, sessionID, func(tx pgx.Tx) error {
		tag, err := tx.Exec(ctx,
			`UPDATE user_backups
			 SET version = version + 1, blob = NULL, updated_at = date_trunc('hour', now())
			 WHERE user_id = $1 AND version = $2 AND blob IS NOT NULL`,
			userID, expected)
		if err == nil && tag.RowsAffected() == 0 {
			return ErrBackupConflict
		}
		return err
	})
}

// ConfirmRestored ends every other session only while the backup the new phone
// restored is still the live one
// returns the account's new key generation, which the restoring phone keeps with its keys
func (r *BackupRepository) ConfirmRestored(ctx context.Context, userID, sessionID uuid.UUID, version int64) (int64, error) {
	var generation int64
	err := r.locked(ctx, userID, sessionID, func(tx pgx.Tx) error {
		var live bool
		err := tx.QueryRow(ctx,
			`SELECT TRUE FROM user_backups WHERE user_id = $1 AND version = $2 AND blob IS NOT NULL`,
			userID, version).Scan(&live)
		if err != nil {
			return err
		}
		// The ended sessions are remembered, so those phones learn the account
		// moved and clear themselves
		if _, err = tx.Exec(ctx,
			`DELETE FROM moved_sessions WHERE user_id = $1 AND expires_at <= now()`,
			userID); err != nil {
			return err
		}
		_, err = tx.Exec(ctx,
			`WITH ended AS (
			   DELETE FROM sessions WHERE user_id = $1 AND id <> $2
			   RETURNING token_hash, expires_at)
			 INSERT INTO moved_sessions (token_hash, user_id, expires_at)
			 SELECT token_hash, $1, expires_at FROM ended
			 ON CONFLICT (token_hash) DO NOTHING`,
			userID, sessionID)
		if err != nil {
			return err
		}
		// Phones still holding the old generation are refused at sign in, even
		// after their moved session has expired
		return tx.QueryRow(ctx,
			`UPDATE users SET key_generation = key_generation + 1 WHERE id = $1
			 RETURNING key_generation`, userID).Scan(&generation)
	})
	return generation, err
}

// locked runs fn under one lock per account shared by every backup write and
// restore. The session check is a separate statement after the lock, so under
// read committed it sees a restore that committed while this call waited
func (r *BackupRepository) locked(ctx context.Context, userID, sessionID uuid.UUID, fn func(pgx.Tx) error) error {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)

	if _, err := tx.Exec(ctx,
		`SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE`, userID); err != nil {
		return err
	}
	var live bool
	if err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM sessions WHERE id = $1 AND user_id = $2 AND expires_at > now())`,
		sessionID, userID).Scan(&live); err != nil {
		return err
	}
	if !live {
		return ErrBackupSessionEnded
	}
	if err := fn(tx); err != nil {
		if errors.Is(err, pgx.ErrNoRows) {
			return ErrBackupConflict
		}
		return err
	}
	return tx.Commit(ctx)
}
