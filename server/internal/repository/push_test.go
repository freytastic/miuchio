package repository_test

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"testing"
	"time"

	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/google/uuid"
)

type pushEnv struct {
	*interactionEnv
	pushes *repository.PushRepository
}

func newPushEnv(t *testing.T) *pushEnv {
	t.Helper()
	e := &pushEnv{interactionEnv: newInteractionEnv(t)}
	e.pushes = e.under(t, e.vault)
	return e
}

func (e *pushEnv) under(t *testing.T, v *repository.InteractionVault) *repository.PushRepository {
	t.Helper()
	linker, err := userlink.New(bytes.Repeat([]byte{0x42}, 32))
	if err != nil {
		t.Fatal(err)
	}
	return repository.NewPushRepository(e.pool, v, linker)
}

func (e *pushEnv) signIn(t *testing.T, user uuid.UUID, until time.Duration) uuid.UUID {
	t.Helper()
	s := model.Session{UserID: user, TokenHash: repository.HashToken(uuid.NewString()), ExpiresAt: time.Now().Add(until)}
	if err := repository.NewSessionRepository(e.pool).Create(context.Background(), &s); err != nil {
		t.Fatal(err)
	}
	return s.ID
}

func (e *pushEnv) register(t *testing.T, session uuid.UUID, address string, types ...push.Type) {
	t.Helper()
	if len(types) == 0 {
		types = push.Types
	}
	if err := e.pushes.Register(context.Background(), repository.PushRegistration{
		SessionID: session, Platform: push.Android, Address: address, Types: types,
	}); err != nil {
		t.Fatal(err)
	}
}

func (e *pushEnv) wantReached(t *testing.T, name string, ev push.Event, want ...string) {
	t.Helper()
	ev.AlbumID = e.album
	routes, err := e.pushes.Routes(context.Background(), ev)
	if err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	got := []string{}
	for _, r := range routes {
		got = append(got, r.Address)
	}
	slices.Sort(got)
	if !slices.Equal(got, want) {
		t.Errorf("%s reached %v, want %v", name, got, want)
	}
}

func (e *pushEnv) accept(t *testing.T, token []byte, generation int) error {
	t.Helper()
	return e.repo.AcceptAlbum(context.Background(), e.album, token, generation)
}

func TestPushRoutes_FollowMembershipAndAcceptance(t *testing.T) {
	e := newPushEnv(t)
	e.register(t, e.signIn(t, e.owner, time.Hour), "owner")
	e.register(t, e.signIn(t, e.joiner, time.Hour), "member")

	photo := push.Event{Kind: push.NewPhoto}
	heart := push.Event{Kind: push.NewInteraction, To: e.member}
	e.wantReached(t, "photo before accepting", photo, "owner")
	e.wantReached(t, "heart before accepting", heart)
	e.wantReached(t, "added", push.Event{Kind: push.AddedToAlbum, To: e.member}, "member")

	if err := e.accept(t, e.member, 2); !errors.Is(err, repository.ErrMembershipChanged) {
		t.Fatalf("accepting another stay: %v", err)
	}
	for range 2 {
		if err := e.accept(t, e.member, 1); err != nil {
			t.Fatal(err)
		}
	}
	e.wantReached(t, "photo", photo, "member", "owner")
	e.wantReached(t, "own photo", push.Event{Kind: push.NewPhoto, Except: e.member}, "owner")
	e.wantReached(t, "heart", heart, "member")
	e.wantReached(t, "own heart", push.Event{Kind: push.NewInteraction, To: e.member, Except: e.member})
	e.wantReached(t, "request to a member", push.Event{Kind: push.RemovalRequested, To: e.member})
	e.wantReached(t, "request to the owner", push.Event{Kind: push.RemovalRequested, To: e.admin}, "owner")
	e.wantReached(t, "removed while still in", push.Event{Kind: push.RemovedFromAlbum, To: e.member})

	if _, err := e.repo.RevokeMemberTx(context.Background(), e.album, e.admin, e.member, repository.KeepMedia); err != nil {
		t.Fatal(err)
	}
	e.wantReached(t, "photo after removal", photo, "owner")
	e.wantReached(t, "heart after removal", heart)
	e.wantReached(t, "removed", push.Event{Kind: push.RemovedFromAlbum, To: e.member}, "member")

	e.rejoin(t, e.member)
	e.wantReached(t, "photo after coming back", photo, "owner")
	if err := e.accept(t, e.member, 1); !errors.Is(err, repository.ErrMembershipChanged) {
		t.Fatalf("accepting the old stay: %v", err)
	}
}

func TestPushRoutes_NewOwnerCountsAsAccepted(t *testing.T) {
	e := newPushEnv(t)
	ctx := context.Background()
	e.register(t, e.signIn(t, e.joiner, time.Hour), "member")
	if _, err := e.repo.HandoverTx(ctx, e.request(t, e.admin, e.member, 1, authority.ModeStay, false)); err != nil {
		t.Fatal(err)
	}
	e.wantReached(t, "became owner", push.Event{Kind: push.BecameOwner, To: e.member}, "member")
	e.wantReached(t, "photo", push.Event{Kind: push.NewPhoto}, "member")
	albums, err := e.repo.ListForUser(ctx, e.joiner)
	if err != nil || len(albums) != 1 || !albums[0].Accepted {
		t.Fatalf("listing = %+v, %v", albums, err)
	}
}

func TestPushRoutes_NeedALiveSessionThatWantsTheType(t *testing.T) {
	e := newPushEnv(t)
	ctx := context.Background()
	photo := push.Event{Kind: push.NewPhoto}
	first := e.signIn(t, e.owner, time.Hour)
	e.register(t, first, "phone", push.Photos)
	e.wantReached(t, "wanted", photo, "phone")
	e.wantReached(t, "turned off", push.Event{Kind: push.RemovalRequested, To: e.admin})

	// The same phone signed in again without a logout
	second := e.signIn(t, e.owner, time.Hour)
	e.register(t, second, "phone", push.Requests)
	e.wantReached(t, "the older session's choice", photo)

	e.register(t, second, "phone-2", push.Photos)
	if err := e.pushes.Drop(ctx, push.Route{SessionID: second, Platform: push.Android, Address: "phone"}); err != nil {
		t.Fatal(err)
	}
	e.wantReached(t, "after a late drop of the old address", photo, "phone-2")

	if _, err := e.pool.Exec(ctx, `UPDATE sessions SET expires_at = now() WHERE id = $1`, second); err != nil {
		t.Fatal(err)
	}
	e.wantReached(t, "expired", photo)
	if err := e.pushes.PruneExpired(ctx); err != nil {
		t.Fatal(err)
	}
	e.register(t, first, "phone")
	if _, err := e.pool.Exec(ctx, `DELETE FROM sessions WHERE id = $1`, first); err != nil {
		t.Fatal(err)
	}
	var left int
	if err := e.pool.QueryRow(ctx,
		`SELECT count(*) FROM push_registrations WHERE session_id IN ($1, $2)`, first, second).Scan(&left); err != nil || left != 0 {
		t.Fatalf("%d registrations left, %v", left, err)
	}
	err := e.pushes.Register(ctx, repository.PushRegistration{
		SessionID: first, Platform: push.Android, Address: "late", Types: push.Types})
	if !errors.Is(err, repository.ErrSessionNotFound) {
		t.Fatalf("registering an ended session: %v", err)
	}
}

func TestPush_StopsWithTheWrongKey(t *testing.T) {
	e := newPushEnv(t)
	ctx := context.Background()
	session := e.signIn(t, e.owner, time.Hour)
	e.register(t, session, "phone")
	wrong := interactionVault(t, e.rotationEnv, 0x52)
	if err := wrong.Verify(ctx); err != nil {
		t.Fatal(err)
	}
	e.pushes = e.under(t, wrong)
	e.wantReached(t, "wrong key", push.Event{Kind: push.NewPhoto})
	err := e.pushes.Register(ctx, repository.PushRegistration{
		SessionID: session, Platform: push.Android, Address: "x", Types: push.Types})
	if !errors.Is(err, repository.ErrPushUnavailable) {
		t.Fatalf("register: %v", err)
	}
	if err := e.pushes.Unregister(ctx, session); err != nil {
		t.Fatalf("turning alerts off must still work: %v", err)
	}
}
