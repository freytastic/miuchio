package service

import (
	"bytes"
	"context"
	"errors"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

var (
	ErrUnauthorized   = errors.New("unauthorized")
	ErrLastAdmin      = errors.New("cannot remove the last remaining admin")
	ErrMemberNotFound = errors.New("member not found in album")
	// Surfaced as E_MEMBER_REVOKED so the client wipes local album data
	ErrCallerRevoked = errors.New("caller was revoked mid-operation")
)

// The E2EE invite transaction owns the album member cap

type AlbumStore interface {
	CreateWithAdmin(ctx context.Context, nameCT []byte, creatorUserID uuid.UUID) (*model.Album, []byte, error)
	GetByID(ctx context.Context, id uuid.UUID) (*model.Album, error)
	ListForUser(ctx context.Context, userID uuid.UUID) ([]model.AlbumWithMemberInfo, error)
	LookupMember(ctx context.Context, userID, albumID uuid.UUID) ([]byte, string, error)
	ListMembers(ctx context.Context, albumID uuid.UUID) ([]model.MemberWithProfile, error)
	UpdateName(ctx context.Context, albumID uuid.UUID, callerToken, nameCT []byte) error
	UpdateMemberNameCT(ctx context.Context, albumID uuid.UUID, memberToken, nameCT []byte) error
	AcceptAlbum(ctx context.Context, albumID uuid.UUID, memberToken []byte, generation int) error
	// Deletes under the album lock, re checking the caller is the active admin
	DeleteAlbumTx(ctx context.Context, albumID uuid.UUID, callerToken []byte) (repository.AlbumRemoval, error)

	// Shares the album lock with rotation and upload reservation
	// Rechecks caller state and the last admin guard before revoking
	RevokeMemberTx(ctx context.Context, albumID uuid.UUID, callerToken, targetToken []byte, media repository.DepartingMedia) (repository.Revocation, error)

	DepartTx(ctx context.Context, d repository.Departure) (repository.Revocation, error)

	HandoverTx(ctx context.Context, q repository.HandoverRequest) (repository.HandoverResult, error)
	HandoverOutcome(ctx context.Context, operationID uuid.UUID) (uuid.UUID, byte, error)
}

// Deletes objects already queued for durable cleanup
type ObjectCleaner interface {
	CleanupObjectKeys(ctx context.Context, keys []string)
}

type AlbumService struct {
	albumRepo AlbumStore
	cleaner   ObjectCleaner
}

func NewAlbumService(albumRepo AlbumStore) *AlbumService {
	return &AlbumService{albumRepo: albumRepo}
}

func (s *AlbumService) SetObjectCleaner(c ObjectCleaner) { s.cleaner = c }

type CreateAlbumResult struct {
	Album       *model.Album
	MemberToken []byte
	Role        string
}

func (s *AlbumService) CreateAlbum(ctx context.Context, nameCT []byte, creatorID uuid.UUID) (*CreateAlbumResult, error) {
	if len(nameCT) == 0 {
		return nil, errors.New("name_ct is required")
	}
	a, token, err := s.albumRepo.CreateWithAdmin(ctx, nameCT, creatorID)
	if err != nil {
		return nil, err
	}
	return &CreateAlbumResult{Album: a, MemberToken: token, Role: "admin"}, nil
}

func (s *AlbumService) GetAlbum(ctx context.Context, albumID, userID uuid.UUID) (*model.AlbumWithMemberInfo, error) {
	token, role, err := s.albumRepo.LookupMember(ctx, userID, albumID)
	if err != nil {
		if errors.Is(err, repository.ErrMemberNotFound) {
			return nil, ErrUnauthorized
		}
		return nil, err
	}

	a, err := s.albumRepo.GetByID(ctx, albumID)
	if err != nil {
		return nil, err
	}
	return &model.AlbumWithMemberInfo{Album: *a, UserRole: role, MemberToken: token}, nil
}

func (s *AlbumService) ListUserAlbums(ctx context.Context, userID uuid.UUID) ([]model.AlbumWithMemberInfo, error) {
	return s.albumRepo.ListForUser(ctx, userID)
}

func (s *AlbumService) UpdateAlbum(ctx context.Context, albumID, userID uuid.UUID, nameCT []byte) error {
	token, role, err := s.albumRepo.LookupMember(ctx, userID, albumID)
	if err != nil {
		return ErrUnauthorized
	}
	if role != "admin" {
		return ErrUnauthorized
	}
	if len(nameCT) == 0 {
		return errors.New("name_ct is required")
	}
	err = s.albumRepo.UpdateName(ctx, albumID, token, nameCT)
	if errors.Is(err, repository.ErrNotAlbumAdmin) || errors.Is(err, repository.ErrCallerRevoked) ||
		errors.Is(err, repository.ErrAlbumNotFound) {
		return ErrUnauthorized
	}
	return err
}

// DeleteAlbum returns the members who must be told the album is gone
func (s *AlbumService) DeleteAlbum(ctx context.Context, albumID, userID uuid.UUID) ([]uuid.UUID, error) {
	token, role, err := s.albumRepo.LookupMember(ctx, userID, albumID)
	if err != nil || role != "admin" {
		return nil, ErrUnauthorized
	}
	removed, err := s.albumRepo.DeleteAlbumTx(ctx, albumID, token)
	switch {
	case errors.Is(err, repository.ErrCallerRevoked):
		return nil, ErrCallerRevoked
	case errors.Is(err, repository.ErrNotAlbumAdmin), errors.Is(err, repository.ErrAlbumNotFound):
		return nil, ErrUnauthorized
	case err != nil:
		return nil, err
	}
	if s.cleaner != nil {
		s.cleaner.CleanupObjectKeys(ctx, removed.Keys)
	}
	return removed.MemberUserIDs, nil
}

func (s *AlbumService) ListMembers(ctx context.Context, albumID uuid.UUID) ([]model.MemberWithProfile, error) {
	return s.albumRepo.ListMembers(ctx, albumID)
}

type RemoveMemberResult struct {
	TargetToken    []byte
	AlreadyRevoked bool
	Media          repository.MediaRemoval
}

// Revocation must commit before the client's recovery rotation begins
// deleteMedia only applies when leaving, a removal follows the target's setting
func (s *AlbumService) RemoveMember(ctx context.Context, albumID, callerUserID uuid.UUID, targetToken []byte, deleteMedia bool) (*RemoveMemberResult, error) {
	callerToken, callerRole, err := s.albumRepo.LookupMember(ctx, callerUserID, albumID)
	if err != nil {
		return nil, ErrUnauthorized
	}

	// Authorize before reading target state to avoid leaking it through a 204
	isSelf := bytes.Equal(callerToken, targetToken)
	if !isSelf && callerRole != "admin" {
		return nil, ErrUnauthorized
	}

	// The shared lock closes races with another revoke or rotation
	media := repository.PreferredMedia
	if isSelf {
		media = repository.KeepMedia
		if deleteMedia {
			media = repository.DeleteMedia
		}
	}
	rev, err := s.albumRepo.RevokeMemberTx(ctx, albumID, callerToken, targetToken, media)
	return s.departed(ctx, targetToken, rev, err)
}

// Depart leaves or removes with choices the caller spelled out. The repository
// checks them against what the caller saw, under the album lock
func (s *AlbumService) Depart(ctx context.Context, d repository.Departure) (*RemoveMemberResult, error) {
	rev, err := s.albumRepo.DepartTx(ctx, d)
	return s.departed(ctx, d.TargetToken, rev, err)
}

func (s *AlbumService) departed(ctx context.Context, targetToken []byte, rev repository.Revocation, err error) (*RemoveMemberResult, error) {
	if err != nil {
		switch {
		case errors.Is(err, repository.ErrCallerRevoked):
			return nil, ErrCallerRevoked
		case errors.Is(err, repository.ErrMemberNotFound),
			errors.Is(err, repository.ErrAlbumNotFound):
			return nil, ErrMemberNotFound
		case errors.Is(err, repository.ErrLastAdmin):
			return nil, ErrLastAdmin
		case errors.Is(err, repository.ErrNotAlbumAdmin):
			return nil, ErrUnauthorized
		default:
			return nil, err
		}
	}
	if s.cleaner != nil {
		s.cleaner.CleanupObjectKeys(ctx, rev.Media.Keys)
	}
	return &RemoveMemberResult{
		TargetToken:    targetToken,
		AlreadyRevoked: rev.AlreadyRevoked,
		Media:          rev.Media,
	}, nil
}

// The middleware resolves membership before opaque encrypted bytes arrive here
func (s *AlbumService) UpdateMemberNameCT(ctx context.Context, albumID uuid.UUID, memberToken, nameCT []byte) error {
	if len(memberToken) == 0 {
		return ErrUnauthorized
	}
	if len(nameCT) == 0 {
		return errors.New("name_ct is required")
	}
	return s.albumRepo.UpdateMemberNameCT(ctx, albumID, memberToken, nameCT)
}

func (s *AlbumService) AcceptAlbum(ctx context.Context, albumID uuid.UUID, memberToken []byte, generation int) error {
	return s.albumRepo.AcceptAlbum(ctx, albumID, memberToken, generation)
}

// Every check that matters runs under the album lock in the repository
func (s *AlbumService) Handover(ctx context.Context, q repository.HandoverRequest) (repository.HandoverResult, error) {
	res, err := s.albumRepo.HandoverTx(ctx, q)
	if err != nil {
		return repository.HandoverResult{}, err
	}
	if s.cleaner != nil {
		s.cleaner.CleanupObjectKeys(ctx, res.Media.Keys)
	}
	return res, nil
}

func (s *AlbumService) HandoverOutcome(ctx context.Context, operationID uuid.UUID) (uuid.UUID, byte, error) {
	return s.albumRepo.HandoverOutcome(ctx, operationID)
}
