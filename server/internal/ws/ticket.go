package ws

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"strings"
	"time"

	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"
)

const (
	ticketTTL    = 60 * time.Second
	ticketPrefix = "ws-ticket:"
)

// A ticket names the session that asked for it, so ending the session also
// voids its unused tickets
type Tickets interface {
	Issue(ctx context.Context, userID, sessionID uuid.UUID) (ticket string, expiresAt time.Time, err error)
	Consume(ctx context.Context, ticket string) (userID, sessionID uuid.UUID, ok bool)
}

// TicketStore backs single use WS tickets in Redis
type TicketStore struct {
	rdb *redis.Client
}

func NewTicketStore(rdb *redis.Client) *TicketStore {
	return &TicketStore{rdb: rdb}
}

// Issue stores a random 32 byte ticket for 60s and returns it base64url encoded
func (s *TicketStore) Issue(ctx context.Context, userID, sessionID uuid.UUID) (string, time.Time, error) {
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		return "", time.Time{}, err
	}
	ticket := base64.RawURLEncoding.EncodeToString(raw)
	expiresAt := time.Now().Add(ticketTTL)
	if err := s.rdb.Set(ctx, ticketPrefix+ticket, userID.String()+":"+sessionID.String(), ticketTTL).Err(); err != nil {
		return "", time.Time{}, err
	}
	return ticket, expiresAt, nil
}

// consumeScript gets and deletes in one step, so a ticket is single use even under races
var consumeScript = redis.NewScript(`
	local v = redis.call("GET", KEYS[1])
	if v == false then return false end
	redis.call("DEL", KEYS[1])
	return v
`)

// Consume atomically retrieves and deletes a ticket. ok is false if the
// ticket is missing, expired, already consumed or from before session binding
func (s *TicketStore) Consume(ctx context.Context, ticket string) (uuid.UUID, uuid.UUID, bool) {
	val, err := consumeScript.Run(ctx, s.rdb, []string{ticketPrefix + ticket}).Text()
	if err != nil {
		return uuid.Nil, uuid.Nil, false
	}
	user, session, found := strings.Cut(val, ":")
	if !found {
		return uuid.Nil, uuid.Nil, false
	}
	userID, err := uuid.Parse(user)
	if err != nil {
		return uuid.Nil, uuid.Nil, false
	}
	sessionID, err := uuid.Parse(session)
	if err != nil {
		return uuid.Nil, uuid.Nil, false
	}
	return userID, sessionID, true
}
