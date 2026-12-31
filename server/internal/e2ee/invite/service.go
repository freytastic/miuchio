package invite

import (
	"context"
	"crypto/ed25519"
	"encoding/base64"
	"errors"
	"sort"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/handle"
	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

const (
	wrapNonceLen = 12
	wrapTagCTLen = 48 // tag(16) + MK ciphertext(32)
	sigLen       = ed25519.SignatureSize
	pubLen       = 32
)

// ErrAlreadyMember maps to 409 so a reinvite is idempotent
var ErrAlreadyMember = errors.New("invite: target already a member of this album")

var ErrAlbumFull = errors.New("invite: album has reached the maximum number of members")

const MaxAlbumMembers = 10

// store is the repo surface DeliverExistingUser needs
type store interface {
	FindUserIDByMiuchioID(ctx context.Context, miuchioID string) (uuid.UUID, error)
	CurrentEpoch(ctx context.Context, albumID uuid.UUID) (int, error)
	DeliverMember(ctx context.Context, in DeliverMemberInput) ([]byte, error)
	IKByMemberToken(ctx context.Context, memberToken []byte) ([]byte, error)
	AckJoin(ctx context.Context, albumID uuid.UUID, memberToken []byte, epoch int, ekPub []byte) error
}

type Service struct{ repo store }

func NewService(repo store) *Service { return &Service{repo: repo} }

// Envelope is one epoch's MK wrap split into nonce and tag‖ct, plus the
// sender_sig the recipient verifies
type Envelope struct {
	Epoch     int
	WrapNonce []byte
	WrapTagCT []byte
	SenderSig []byte
}

type DeliverExistingUserInput struct {
	TargetMiuchioID string
	EKPub           []byte
	OPKIdxUsed      *int
	Envelopes       []Envelope
	// Vouches for the newcomer and proposes their member token
	Note authority.SignedNote
	// Reissued for current members the admin's term has no note for yet
	ExtraNotes []authority.SignedNote
	// When they were added, sealed. Nil from an older app
	TimeCT []byte
}

// DeliverMemberInput is the single tx write shape handed to the repo
type DeliverMemberInput struct {
	AlbumID     uuid.UUID
	UserID      uuid.UUID
	SenderToken []byte
	EKPub       []byte
	OPKIdxUsed  *int
	Envelopes   []Envelope // ascending and contiguous from epoch 0
	Note        authority.SignedNote
	ExtraNotes  []authority.SignedNote
	TimeCT      []byte
}

// Validates and delivers every historical MK wrap to the target membership
func (s *Service) DeliverExistingUser(ctx context.Context, albumID uuid.UUID, callerToken []byte, callerRole string, in DeliverExistingUserInput) ([]byte, uuid.UUID, error) {
	if callerRole != "admin" {
		return nil, uuid.Nil, apierr.Forbidden("only the admin can invite")
	}
	if len(in.EKPub) != pubLen {
		return nil, uuid.Nil, apierr.Validation("ek_pub must be 32 bytes")
	}
	if in.OPKIdxUsed != nil && *in.OPKIdxUsed < 0 {
		return nil, uuid.Nil, apierr.Validation("opk_idx_used must be >= 0 when present")
	}

	if in.TimeCT != nil && len(in.TimeCT) != model.TimeCTLen {
		return nil, uuid.Nil, apierr.Validation("time_ct must be 41 bytes")
	}

	norm, err := handle.Normalize(in.TargetMiuchioID)
	if err != nil {
		return nil, uuid.Nil, apierr.NotFound("user not found")
	}
	userID, err := s.repo.FindUserIDByMiuchioID(ctx, norm)
	if err != nil {
		if errors.Is(err, repository.ErrUserNotFound) {
			return nil, uuid.Nil, apierr.NotFound("user not found")
		}
		return nil, uuid.Nil, err
	}

	current, err := s.repo.CurrentEpoch(ctx, albumID)
	if err != nil {
		return nil, uuid.Nil, err
	}
	if current < 0 {
		return nil, uuid.Nil, apierr.Validation("album has no epochs to deliver")
	}
	if len(in.Envelopes) == 0 {
		return nil, uuid.Nil, apierr.Validation("envelopes must be a non-empty array")
	}

	sorted := make([]Envelope, len(in.Envelopes))
	copy(sorted, in.Envelopes)
	sort.Slice(sorted, func(i, j int) bool { return sorted[i].Epoch < sorted[j].Epoch })

	if sorted[len(sorted)-1].Epoch != current {
		return nil, uuid.Nil, apierr.EpochReplay("envelopes must cover up to the current epoch")
	}
	if len(sorted) != current+1 {
		return nil, uuid.Nil, apierr.Validation("envelopes must contiguously cover epochs 0..current")
	}
	for i, e := range sorted {
		if e.Epoch != i {
			return nil, uuid.Nil, apierr.Validation("envelopes must contiguously cover epochs 0..current")
		}
		if len(e.WrapNonce) != wrapNonceLen {
			return nil, uuid.Nil, apierr.Validation("envelopes[].wrap_nonce must be 12 bytes")
		}
		if len(e.WrapTagCT) != wrapTagCTLen {
			return nil, uuid.Nil, apierr.Validation("envelopes[].wrap_tag_ct must be 48 bytes")
		}
		if len(e.SenderSig) != sigLen {
			return nil, uuid.Nil, apierr.Validation("envelopes[].sender_sig must be 64 bytes")
		}
	}

	token, err := s.repo.DeliverMember(ctx, DeliverMemberInput{
		AlbumID:     albumID,
		UserID:      userID,
		SenderToken: callerToken,
		EKPub:       in.EKPub,
		OPKIdxUsed:  in.OPKIdxUsed,
		Envelopes:   sorted,
		Note:        in.Note,
		ExtraNotes:  in.ExtraNotes,
		TimeCT:      in.TimeCT,
	})
	var mismatch *TokenMismatchError
	if errors.As(err, &mismatch) {
		return nil, uuid.Nil, apierr.MemberTokenMismatch("the note must name this member token and generation").
			WithDetail(map[string]any{
				"member_token": base64.StdEncoding.EncodeToString(mismatch.Token),
				"generation":   mismatch.Generation,
			})
	}
	if errors.Is(err, ErrAlreadyMember) {
		return nil, uuid.Nil, apierr.Conflict("target is already a member of this album")
	}
	if errors.Is(err, ErrAlbumFull) {
		return nil, uuid.Nil, apierr.AlbumFull(err.Error())
	}
	switch {
	case errors.Is(err, ErrSenderRevoked):
		return nil, uuid.Nil, apierr.MemberRevoked("your access to this album has been revoked")
	case errors.Is(err, ErrSenderNotAdmin):
		return nil, uuid.Nil, apierr.Forbidden("only the admin can invite")
	case errors.Is(err, ErrEpochMoved):
		return nil, uuid.Nil, apierr.EpochReplay("envelopes must cover up to the current epoch")
	case errors.Is(err, ErrPendingRotation):
		return nil, uuid.Nil, apierr.EpochPendingRotation("album keys are being replaced ; invite again once they update")
	case errors.Is(err, ErrTargetDeleting):
		return nil, uuid.Nil, apierr.NotFound("user not found")
	case errors.Is(err, ErrBlocked):
		return nil, uuid.Nil, apierr.Blocked("this person can't be added")
	case errors.Is(err, ErrNoteInvalid):
		return nil, uuid.Nil, apierr.Validation("a note does not match the album's current members and keys")
	case errors.Is(err, ErrNoteSig):
		return nil, uuid.Nil, apierr.SigInvalid("note signature verification failed")
	case errors.Is(err, ErrNotesMissing):
		return nil, uuid.Nil, apierr.Validation("every current member needs a note from this admin")
	}
	if err != nil {
		return nil, uuid.Nil, err
	}
	return token, userID, nil
}
