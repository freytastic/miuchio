package service

import (
	"context"
	"errors"
	"log/slog"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/ws"
	"github.com/google/uuid"
)

const (
	InteractionFormat = 1
	// version || nonce || tag || 1024 byte padded body
	InteractionPayloadLen = 1 + 12 + 16 + 1024
	InteractionPageSize   = 100

	interactionUpkeepInterval = 10 * time.Minute
	// Picks up a provisioning run or a restored key without a restart
	interactionRecheckInterval = time.Minute
)

type InteractionStore interface {
	Create(ctx context.Context, in repository.NewInteraction, admit func(context.Context) error) (repository.StoredInteraction, error)
	Delete(ctx context.Context, q repository.InteractionRemoval) (int64, error)
	RemoveByAuthor(ctx context.Context, q repository.InteractionRemoval) (int64, error)
	Page(ctx context.Context, q repository.InteractionQuery) (repository.InteractionPage, error)
	SettleOwed(ctx context.Context) ([]repository.SettledAlbum, error)
	PruneMarkers(ctx context.Context) error
	QuarantinedCount(ctx context.Context) (int, error)
}

type InteractionVault interface {
	Verify(ctx context.Context) error
	Ready() bool
	SetUp() bool
}

type InteractionQuota interface {
	Take(ctx context.Context, userID, albumID uuid.UUID) (time.Duration, error)
}

type SignerNotes interface {
	NotesForSigners(ctx context.Context, albumID uuid.UUID, tokens [][]byte, generations []int) ([]authority.SignedNote, error)
}

type InteractionService struct {
	repo     InteractionStore
	vault    InteractionVault
	quota    InteractionQuota
	notes    SignerNotes
	notifier Notifier
	lookup   MemberLookup
	writable bool
	alerts   push.Alerter
}

// writable false refuses new interactions and leaves everything else working
func NewInteractionService(repo InteractionStore, vault InteractionVault, quota InteractionQuota,
	notes SignerNotes, notifier Notifier, lookup MemberLookup, writable bool) *InteractionService {
	return &InteractionService{repo: repo, vault: vault, quota: quota, notes: notes,
		notifier: notifier, lookup: lookup, writable: writable}
}

func (s *InteractionService) SetAlerts(a push.Alerter) { s.alerts = a }

func (s *InteractionService) Create(ctx context.Context, in repository.NewInteraction) (int64, error) {
	if in.Format != InteractionFormat {
		return 0, apierr.Validation("unsupported interaction format")
	}
	if len(in.Payload) != InteractionPayloadLen {
		return 0, apierr.Validation("payload has the wrong length")
	}
	if len(in.BlobSHA256) != sha256Len || (in.ThumbSHA256 != nil && len(in.ThumbSHA256) != sha256Len) {
		return 0, apierr.Validation("photo digests must be 32 bytes")
	}
	if !s.writable {
		return 0, apierr.InteractionsPaused("comments and hearts are paused")
	}
	stored, err := s.repo.Create(ctx, in, func(ctx context.Context) error {
		wait, err := s.quota.Take(ctx, in.UserID, in.AlbumID)
		if err != nil {
			return err
		}
		if wait > 0 {
			return apierr.RateLimited("too many comments and hearts").
				WithDetail(map[string]any{"window_seconds": int(wait.Seconds())})
		}
		return nil
	})
	if err != nil {
		return 0, interactionErr(err)
	}
	emitInteractionsChanged(s.lookup, s.notifier, in.AlbumID, stored.Generation)
	if s.alerts != nil && stored.Created {
		s.alerts.Alert(push.Event{Kind: push.NewInteraction, AlbumID: in.AlbumID, To: stored.Uploader, Except: in.Author})
	}
	return stored.Seq, nil
}

func (s *InteractionService) Delete(ctx context.Context, q repository.InteractionRemoval) error {
	generation, err := s.repo.Delete(ctx, q)
	if err != nil {
		return interactionErr(err)
	}
	emitInteractionsChanged(s.lookup, s.notifier, q.AlbumID, generation)
	return nil
}

func (s *InteractionService) RemoveByAuthor(ctx context.Context, q repository.InteractionRemoval) error {
	generation, err := s.repo.RemoveByAuthor(ctx, q)
	if err != nil {
		return interactionErr(err)
	}
	emitInteractionsChanged(s.lookup, s.notifier, q.AlbumID, generation)
	return nil
}

type InteractionPageResult struct {
	repository.InteractionPage
	Notes []authority.SignedNote
}

func (s *InteractionService) Page(ctx context.Context, q repository.InteractionQuery) (InteractionPageResult, error) {
	page, err := s.repo.Page(ctx, q)
	emitInteractionsChanged(s.lookup, s.notifier, q.AlbumID, page.Repaired)
	if err != nil {
		return InteractionPageResult{}, interactionErr(err)
	}
	type signer struct {
		token      string
		generation int
	}
	seen := map[signer]bool{}
	var tokens [][]byte
	var generations []int
	for _, c := range page.Changes {
		k := signer{string(c.Author), c.Generation}
		if c.Deleted || seen[k] {
			continue
		}
		seen[k] = true
		tokens = append(tokens, c.Author)
		generations = append(generations, c.Generation)
	}
	out := InteractionPageResult{InteractionPage: page}
	if len(tokens) == 0 {
		return out, nil
	}
	if out.Notes, err = s.notes.NotesForSigners(ctx, q.AlbumID, tokens, generations); err != nil {
		return InteractionPageResult{}, apierr.Internal("failed to read member notes").WithCause(err)
	}
	return out, nil
}

func (s *InteractionService) Run(ctx context.Context) {
	for {
		s.upkeep(ctx)
		wait := interactionUpkeepInterval
		if !s.vault.Ready() {
			wait = interactionRecheckInterval
		}
		select {
		case <-ctx.Done():
			return
		case <-time.After(wait):
		}
	}
}

func (s *InteractionService) upkeep(ctx context.Context) {
	if !s.vault.Ready() {
		if err := s.vault.Verify(ctx); err != nil {
			slog.ErrorContext(ctx, "interactions: key check failed to run", "err", err)
			return
		}
		if !s.vault.Ready() {
			if s.vault.SetUp() {
				slog.ErrorContext(ctx, "interactions: key check failed, comments and hearts are off")
			}
			return
		}
		slog.InfoContext(ctx, "interactions: key check passed")
	}
	settled, err := s.repo.SettleOwed(ctx)
	if err != nil {
		slog.ErrorContext(ctx, "interactions: owed cleanup failed", "err", err)
	}
	for _, a := range settled {
		emitInteractionsChanged(s.lookup, s.notifier, a.AlbumID, a.Generation)
	}
	if n, err := s.repo.QuarantinedCount(ctx); err == nil && n > 0 {
		slog.WarnContext(ctx, "interactions: unreadable records are held back", "count", n)
	}
	if err := s.repo.PruneMarkers(ctx); err != nil {
		slog.ErrorContext(ctx, "interactions: marker prune failed", "err", err)
	}
}

func interactionErr(err error) error {
	var ae *apierr.APIError
	if errors.As(err, &ae) {
		return ae
	}
	if e := epochErr(err); e != nil {
		return e
	}
	switch {
	case errors.Is(err, repository.ErrInteractionsUnavailable):
		return apierr.InteractionsUnavailable("comments and hearts are unavailable right now")
	case errors.Is(err, repository.ErrCallerRevoked), errors.Is(err, repository.ErrAlbumNotFound):
		return apierr.MemberRevoked("your access to this album has been revoked")
	case errors.Is(err, repository.ErrMembershipChanged), errors.Is(err, repository.ErrNotJoined):
		return apierr.MembershipChanged("your membership changed ; refresh the album")
	case errors.Is(err, repository.ErrAccountDeleting):
		return apierr.AccountDeleting("this account is being deleted")
	case errors.Is(err, repository.ErrMediaNotFound), errors.Is(err, repository.ErrMediaChanged):
		return apierr.UploadChanged("this photo was deleted or replaced")
	case errors.Is(err, repository.ErrCursorStale):
		return apierr.CursorStale("cursor is outside the kept history ; take a snapshot")
	case errors.Is(err, repository.ErrInteractionReused):
		return apierr.InteractionReused("interaction_id is used by another record")
	case errors.Is(err, repository.ErrInteractionDeleted):
		return apierr.InteractionDeleted("this was already deleted")
	case errors.Is(err, repository.ErrInteractionNotFound):
		return apierr.NotFound("interaction not found")
	case errors.Is(err, repository.ErrInteractionLimit):
		return apierr.InteractionLimit("this album can't hold more comments and hearts")
	case errors.Is(err, repository.ErrNotAlbumAdmin):
		return apierr.Forbidden("only the author or the album owner can delete this")
	case errors.Is(err, repository.ErrOwnerChanged):
		return apierr.OwnerChanged("the album owner changed")
	case errors.Is(err, repository.ErrAuthorActive):
		return apierr.MemberActive("the author is a member of this album")
	}
	return apierr.Internal("interaction request failed").WithCause(err)
}

func interactionsChanged(albumID uuid.UUID, generation int64) map[string]any {
	return map[string]any{"album_id": albumID.String(), "interaction_generation": generation}
}

// The author is included, since a write response never advances its cursor
func emitInteractionsChanged(lookup MemberLookup, notifier Notifier, albumID uuid.UUID, generation int64) {
	if generation == 0 {
		return
	}
	emitToOthers(lookup, notifier, albumID, uuid.Nil, ws.EventInteractionsChanged, interactionsChanged(albumID, generation))
}
