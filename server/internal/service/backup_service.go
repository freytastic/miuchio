package service

import (
	"context"
	"errors"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

const MaxBackupBlobBytes = 1 << 20

type BackupStore interface {
	Get(ctx context.Context, userID uuid.UUID) (repository.Backup, error)
	Exists(ctx context.Context, userID uuid.UUID) (bool, error)
	Put(ctx context.Context, userID, sessionID uuid.UUID, expected int64, blob []byte) (int64, error)
	Delete(ctx context.Context, userID, sessionID uuid.UUID, expected int64) error
	ConfirmRestored(ctx context.Context, userID, sessionID uuid.UUID, version int64) (int64, error)
}

type SocketCloser interface {
	Disconnect(userID uuid.UUID)
}

// The server only stores and versions the backup, it can never open it
type BackupService struct {
	store   BackupStore
	sockets SocketCloser
}

func NewBackupService(store BackupStore, sockets SocketCloser) *BackupService {
	return &BackupService{store: store, sockets: sockets}
}

func (s *BackupService) Get(ctx context.Context, userID uuid.UUID) (repository.Backup, error) {
	b, err := s.store.Get(ctx, userID)
	if errors.Is(err, repository.ErrBackupNotFound) {
		return repository.Backup{}, apierr.NotFound("no backup")
	}
	if err != nil {
		return repository.Backup{}, apierr.Internal("failed to read backup").WithCause(err)
	}
	return b, nil
}

func (s *BackupService) Exists(ctx context.Context, userID uuid.UUID) (bool, error) {
	return s.store.Exists(ctx, userID)
}

func (s *BackupService) Put(ctx context.Context, userID, sessionID uuid.UUID, expected int64, blob []byte) (int64, error) {
	if expected < 0 || len(blob) == 0 {
		return 0, apierr.Validation("expected_version and blob are required")
	}
	if len(blob) > MaxBackupBlobBytes {
		return 0, apierr.TooLarge("backup is too large")
	}
	v, err := s.store.Put(ctx, userID, sessionID, expected, blob)
	if err != nil {
		return 0, backupError(err, "failed to save backup")
	}
	return v, nil
}

func (s *BackupService) Delete(ctx context.Context, userID, sessionID uuid.UUID, expected int64) error {
	if expected <= 0 {
		return apierr.Validation("expected_version is required")
	}
	if err := s.store.Delete(ctx, userID, sessionID, expected); err != nil {
		return backupError(err, "failed to delete backup")
	}
	return nil
}

// Restored signs out every other phone of the account once the new phone
// holds the live backup
func (s *BackupService) Restored(ctx context.Context, userID, sessionID uuid.UUID, version int64) (int64, error) {
	if version <= 0 {
		return 0, apierr.Validation("version is required")
	}
	generation, err := s.store.ConfirmRestored(ctx, userID, sessionID, version)
	if err != nil {
		return 0, backupError(err, "failed to confirm restore")
	}
	// Sockets outlive their session, so the old phone is closed explicitly
	s.sockets.Disconnect(userID)
	return generation, nil
}

func backupError(err error, msg string) error {
	if errors.Is(err, repository.ErrBackupConflict) {
		return apierr.Conflict("backup changed")
	}
	if errors.Is(err, repository.ErrBackupSessionEnded) {
		return apierr.Auth("session ended")
	}
	return apierr.Internal(msg).WithCause(err)
}
