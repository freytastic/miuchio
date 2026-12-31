package push

import (
	"bytes"
	"context"
	"errors"
	"log/slog"
	"sync"
	"time"

	"github.com/google/uuid"
)

const dispatchTimeout = 30 * time.Second

type slot struct {
	sessionID uuid.UUID
	typ       Type
}

// Dispatcher sends the first event of a type at once and folds the next
// minute's into one more push. Held events live only in memory, so a restart
// can cost an alert but never the change itself
type Dispatcher struct {
	routes  Routes
	spacing Spacing
	senders map[string]Sender

	mu   sync.Mutex
	held map[slot][]Event

	// Tests run these inline
	spawn func(func())
	after func(time.Duration, func())
}

func NewDispatcher(routes Routes, spacing Spacing, senders map[string]Sender) *Dispatcher {
	return &Dispatcher{
		routes: routes, spacing: spacing, senders: senders,
		held:  map[slot][]Event{},
		spawn: func(f func()) { go f() },
		after: func(d time.Duration, f func()) { time.AfterFunc(d, f) },
	}
}

func (d *Dispatcher) Alert(e Event) {
	if len(e.To) == 0 && !e.Kind.Everyone() {
		slog.Error("push: personal alert without a recipient", "kind", e.Kind)
		return
	}
	d.spawn(func() {
		ctx, cancel := context.WithTimeout(context.Background(), dispatchTimeout)
		defer cancel()
		routes, err := d.routes.Routes(ctx, e)
		if err != nil {
			slog.Warn("push: route lookup failed", "kind", e.Kind, "err", err)
			return
		}
		for _, r := range routes {
			// Separate, so one slow send never delays the others
			d.spawn(func() { d.offer(r, e) })
		}
	})
}

func (d *Dispatcher) offer(r Route, e Event) {
	sender, ok := d.senders[r.Platform]
	if !ok {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), dispatchTimeout)
	defer cancel()
	wait, err := d.spacing.Take(ctx, r.SessionID, e.Kind.Type())
	if err != nil {
		slog.Warn("push: spacing unavailable, alert skipped", "kind", e.Kind, "err", err)
		return
	}
	if wait > 0 {
		e.To = r.MemberToken
		d.hold(slot{r.SessionID, e.Kind.Type()}, e, wait)
		return
	}
	err = sender.Send(ctx, r.Address, e.Kind)
	if errors.Is(err, ErrAddressGone) {
		err = d.routes.Drop(ctx, r)
	}
	if err != nil {
		slog.Warn("push: send failed", "platform", r.Platform, "kind", e.Kind, "err", err)
	}
}

func (d *Dispatcher) hold(s slot, e Event, wait time.Duration) {
	d.mu.Lock()
	defer d.mu.Unlock()
	events, scheduled := d.held[s]
	kept := make([]Event, 0, len(events)+1)
	for _, h := range events {
		if h.Kind != e.Kind || h.AlbumID != e.AlbumID || !bytes.Equal(h.To, e.To) {
			kept = append(kept, h)
		}
	}
	d.held[s] = append(kept, e)
	if !scheduled {
		d.after(wait, func() { d.flush(s) })
	}
}

// flush sends the newest held event whose recipient may still hear about it
// A minute is long enough to leave an album, sign out or turn a type off
func (d *Dispatcher) flush(s slot) {
	d.mu.Lock()
	events := d.held[s]
	delete(d.held, s)
	d.mu.Unlock()

	ctx, cancel := context.WithTimeout(context.Background(), dispatchTimeout)
	defer cancel()
	for i := len(events) - 1; i >= 0; i-- {
		routes, err := d.routes.Routes(ctx, events[i])
		if err != nil {
			slog.Warn("push: route lookup failed", "kind", events[i].Kind, "err", err)
			return
		}
		for _, r := range routes {
			if r.SessionID == s.sessionID {
				d.offer(r, events[i])
				return
			}
		}
	}
}
