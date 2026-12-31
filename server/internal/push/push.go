// Package push tells closed phones that something happened. A push carries one
// fixed code and nothing else, so Google and Apple never see names, albums or
// what was written
package push

import (
	"context"
	"errors"
	"time"

	"github.com/google/uuid"
)

const (
	Android = "android"
	IOS     = "ios"
)

// Type is one switch in the app's notification settings
type Type string

const (
	Interactions Type = "interactions"
	Photos       Type = "photos"
	Albums       Type = "albums"
	Requests     Type = "requests"
	Members      Type = "members"
)

var Types = []Type{Interactions, Photos, Albums, Requests, Members}

// Kind is the code a phone receives and turns into one fixed sentence
type Kind string

const (
	NewInteraction   Kind = "interaction"
	NewPhoto         Kind = "photo"
	AddedToAlbum     Kind = "added"
	BecameOwner      Kind = "owner"
	RemovalRequested Kind = "request"
	MembersChanged   Kind = "members"
	RemovedFromAlbum Kind = "removed"
)

func (k Kind) Type() Type {
	switch k {
	case NewInteraction:
		return Interactions
	case NewPhoto:
		return Photos
	case AddedToAlbum, BecameOwner:
		return Albums
	case RemovalRequested:
		return Requests
	default:
		return Members
	}
}

// Everyone reports whether a kind may go to a whole album. The others are
// about one person and need a recipient
func (k Kind) Everyone() bool { return k == NewPhoto || k == MembersChanged }

// Event says what happened, never who did it
type Event struct {
	Kind    Kind
	AlbumID uuid.UUID
	// One member, or nil for everyone the kind may reach
	To []byte
	// Whoever caused it, or hears about it another way
	Except []byte
}

// Alerter must only be called once the change committed, and only when it was
// new, so a replayed request never alerts twice
type Alerter interface {
	Alert(Event)
}

type Route struct {
	SessionID   uuid.UUID
	MemberToken []byte
	Platform    string
	Address     string
}

type Routes interface {
	// Routes finds the phones an event may still reach right now
	Routes(ctx context.Context, e Event) ([]Route, error)
	// Drop forgets an address the provider no longer knows
	Drop(ctx context.Context, r Route) error
}

type Spacing interface {
	// Take returns zero when a push may go out now, otherwise how long until
	// the next one may
	Take(ctx context.Context, sessionID uuid.UUID, t Type) (time.Duration, error)
}

// ErrAddressGone means the app was uninstalled or its address replaced
var ErrAddressGone = errors.New("push: address is no longer registered")

type Sender interface {
	Send(ctx context.Context, address string, k Kind) error
}
