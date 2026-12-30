package service

import (
	"context"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

type UserStore interface {
	GetByID(ctx context.Context, id uuid.UUID) (*model.User, error)
	SetLeavePreferences(ctx context.Context, id uuid.UUID, p repository.LeavePreferences) error
}

type StorageReader interface {
	Usage(ctx context.Context, userID uuid.UUID) (repository.StorageUsage, error)
}

type BackupChecker interface {
	Exists(ctx context.Context, userID uuid.UUID) (bool, error)
}

type UserService struct {
	userRepo UserStore
	storage  StorageReader
	backups  BackupChecker
}

func NewUserService(userRepo UserStore, storage StorageReader) *UserService {
	return &UserService{userRepo: userRepo, storage: storage}
}

func (s *UserService) SetBackups(b BackupChecker) { s.backups = b }

// False when no backup store is wired
func (s *UserService) HasBackup(ctx context.Context, id uuid.UUID) (bool, error) {
	if s.backups == nil {
		return false, nil
	}
	return s.backups.Exists(ctx, id)
}

func (s *UserService) GetUserByID(ctx context.Context, id uuid.UUID) (*model.User, error) {
	return s.userRepo.GetByID(ctx, id)
}

func (s *UserService) SetLeavePreferences(ctx context.Context, id uuid.UUID, p repository.LeavePreferences) error {
	return s.userRepo.SetLeavePreferences(ctx, id, p)
}

func (s *UserService) StorageUsage(ctx context.Context, id uuid.UUID) (repository.StorageUsage, error) {
	return s.storage.Usage(ctx, id)
}
