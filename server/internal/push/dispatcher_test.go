package push

import (
	"bytes"
	"context"
	"errors"
	"slices"
	"testing"
	"time"

	"github.com/google/uuid"
)

type sent struct {
	address string
	kind    Kind
}

// A phone per member, an open or closed minute per phone and type, and timers
// that run when the test says so
type world struct {
	*Dispatcher
	phones  []Route
	gone    map[string]bool
	busy    map[slot]bool
	timers  []func()
	sent    []sent
	dropped []string
	takeErr error
	sendErr error
}

func newWorld(members ...string) *world {
	w := &world{gone: map[string]bool{}, busy: map[slot]bool{}}
	for _, m := range members {
		w.phones = append(w.phones, Route{
			SessionID: uuid.New(), MemberToken: []byte(m), Platform: Android, Address: m + "-phone",
		})
	}
	w.Dispatcher = NewDispatcher(w, w, map[string]Sender{Android: w})
	w.spawn = func(f func()) { f() }
	w.after = func(_ time.Duration, f func()) { w.timers = append(w.timers, f) }
	return w
}

func (w *world) Routes(_ context.Context, e Event) ([]Route, error) {
	var out []Route
	for _, p := range w.phones {
		if w.gone[string(p.MemberToken)] || bytes.Equal(p.MemberToken, e.Except) ||
			(e.To != nil && !bytes.Equal(p.MemberToken, e.To)) {
			continue
		}
		out = append(out, p)
	}
	return out, nil
}

func (w *world) Drop(_ context.Context, r Route) error {
	w.dropped = append(w.dropped, r.Address)
	return nil
}

func (w *world) Take(_ context.Context, id uuid.UUID, t Type) (time.Duration, error) {
	if w.takeErr != nil {
		return 0, w.takeErr
	}
	if w.busy[slot{id, t}] {
		return time.Minute, nil
	}
	w.busy[slot{id, t}] = true
	return 0, nil
}

func (w *world) Send(_ context.Context, address string, k Kind) error {
	w.sent = append(w.sent, sent{address, k})
	return w.sendErr
}

func (w *world) minutePasses() {
	timers := w.timers
	w.timers, w.busy = nil, map[slot]bool{}
	for _, f := range timers {
		f()
	}
}

func (w *world) wantSent(t *testing.T, want ...sent) {
	t.Helper()
	if !slices.Equal(w.sent, want) {
		t.Fatalf("sent %v, want %v", w.sent, want)
	}
}

func TestAlert_ABurstIsTwoPushes(t *testing.T) {
	w := newWorld("alice", "bob")
	album := uuid.New()
	for range 40 {
		w.Alert(Event{Kind: NewPhoto, AlbumID: album, Except: []byte("alice")})
	}
	one := sent{"bob-phone", NewPhoto}
	w.wantSent(t, one)
	w.minutePasses()
	w.wantSent(t, one, one)
	w.minutePasses()
	w.wantSent(t, one, one)
	if len(w.held) != 0 {
		t.Fatalf("still holding %d", len(w.held))
	}
}

func TestAlert_TypesAreSpacedApart(t *testing.T) {
	w := newWorld("bob")
	w.Alert(Event{Kind: NewPhoto, AlbumID: uuid.New()})
	w.Alert(Event{Kind: NewInteraction, AlbumID: uuid.New(), To: []byte("bob")})
	w.wantSent(t, sent{"bob-phone", NewPhoto}, sent{"bob-phone", NewInteraction})
}

func TestAlert_HeldEventsAreCheckedAgain(t *testing.T) {
	w := newWorld("bob", "carol")
	for range 2 {
		w.Alert(Event{Kind: NewPhoto, AlbumID: uuid.New()})
	}
	w.sent = nil
	w.gone["bob"] = true
	w.minutePasses()
	w.wantSent(t, sent{"carol-phone", NewPhoto})
}

func TestAlert_PersonalKindNeedsARecipient(t *testing.T) {
	w := newWorld("bob", "carol")
	for _, k := range []Kind{NewInteraction, AddedToAlbum, BecameOwner, RemovalRequested, RemovedFromAlbum} {
		w.Alert(Event{Kind: k, AlbumID: uuid.New()})
	}
	w.wantSent(t)
}

func TestAlert_ForgetsOnlyDeadAddresses(t *testing.T) {
	w := newWorld("bob")
	w.sendErr = errors.New("fcm: 503 UNAVAILABLE")
	w.Alert(Event{Kind: NewPhoto, AlbumID: uuid.New()})
	if len(w.dropped) != 0 {
		t.Fatalf("dropped %v after a passing failure", w.dropped)
	}
	w.minutePasses()
	w.sendErr = ErrAddressGone
	w.Alert(Event{Kind: NewPhoto, AlbumID: uuid.New()})
	if !slices.Equal(w.dropped, []string{"bob-phone"}) {
		t.Fatalf("dropped %v, want bob-phone", w.dropped)
	}
}

func TestAlert_NoSpacingMeansNoPush(t *testing.T) {
	w := newWorld("bob")
	w.takeErr = errors.New("redis is down")
	w.Alert(Event{Kind: NewPhoto, AlbumID: uuid.New()})
	w.wantSent(t)
}
