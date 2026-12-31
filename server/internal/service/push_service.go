package service

import (
	"context"
	"errors"
	"log/slog"
	"slices"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

const (
	// Firebase addresses are under 200 bytes today and may grow
	maxPushAddress    = 4096
	pushPruneInterval = time.Hour
)

type PushStore interface {
	Register(ctx context.Context, in repository.PushRegistration) error
	Unregister(ctx context.Context, sessionID uuid.UUID) error
	PruneExpired(ctx context.Context) error
}

type PushService struct {
	repo PushStore
	// Platforms the server holds credentials for
	platforms []string
}

func NewPushService(repo PushStore, platforms []string) *PushService {
	return &PushService{repo: repo, platforms: platforms}
}

func (s *PushService) Register(ctx context.Context, in repository.PushRegistration) error {
	if in.Platform != push.Android && in.Platform != push.IOS {
		return apierr.Validation("platform must be android or ios")
	}
	if in.Address == "" || len(in.Address) > maxPushAddress {
		return apierr.Validation("address is missing or too long")
	}
	if len(in.Types) == 0 {
		return apierr.Validation("choose at least one type, or delete the registration")
	}
	for _, t := range in.Types {
		if !slices.Contains(push.Types, t) {
			return apierr.Validation("unknown notification type")
		}
	}
	slices.Sort(in.Types)
	in.Types = slices.Compact(in.Types)
	if !slices.Contains(s.platforms, in.Platform) {
		return apierr.PushUnavailable("notifications are not available on this server")
	}
	err := s.repo.Register(ctx, in)
	switch {
	case errors.Is(err, repository.ErrPushUnavailable):
		return apierr.PushUnavailable("notifications are unavailable right now")
	case errors.Is(err, repository.ErrSessionNotFound):
		return apierr.Auth("this session has ended")
	case err != nil:
		return apierr.Internal("failed to save the push registration").WithCause(err)
	}
	return nil
}

func (s *PushService) Unregister(ctx context.Context, sessionID uuid.UUID) error {
	if err := s.repo.Unregister(ctx, sessionID); err != nil {
		return apierr.Internal("failed to delete the push registration").WithCause(err)
	}
	return nil
}

func (s *PushService) Run(ctx context.Context) {
	for {
		if err := s.repo.PruneExpired(ctx); err != nil && ctx.Err() == nil {
			slog.ErrorContext(ctx, "push: prune failed", "err", err)
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(pushPruneInterval):
		}
	}
}
