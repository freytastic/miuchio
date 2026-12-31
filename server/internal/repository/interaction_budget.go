package repository

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"
)

const (
	InteractionsPerMinute = 60
	InteractionsPerHour   = 600
	// In one album, so nobody can use up what it holds for everyone
	InteractionsPerAlbumDay = 500
)

// InteractionBudget caps what one account creates, across all its albums and in
// each one. It keeps plain counts under opaque names and no times
type InteractionBudget struct {
	rdb *redis.Client
	ref func(name string, ids ...uuid.UUID) string
}

func NewInteractionBudget(rdb *redis.Client, ref func(name string, ids ...uuid.UUID) string) *InteractionBudget {
	return &InteractionBudget{rdb: rdb, ref: ref}
}

// One script checks every window and counts only what it admits
var takeInteractionScript = redis.NewScript(`
local windows = {86400, 3600, 60}
for i, seconds in ipairs(windows) do
  if tonumber(redis.call('GET', KEYS[i]) or '0') >= tonumber(ARGV[i]) then return seconds end
end
for i, seconds in ipairs(windows) do
  if redis.call('INCR', KEYS[i]) == 1 then redis.call('EXPIRE', KEYS[i], seconds) end
end
return 0
`)

// Take returns zero when admitted, otherwise the longest window that is full
func (b *InteractionBudget) Take(ctx context.Context, userID, albumID uuid.UUID) (time.Duration, error) {
	seconds, err := takeInteractionScript.Run(ctx, b.rdb,
		[]string{
			b.ref("interactions-day", userID, albumID),
			b.ref("interactions-hour", userID),
			b.ref("interactions-minute", userID),
		},
		InteractionsPerAlbumDay, InteractionsPerHour, InteractionsPerMinute).Int()
	return time.Duration(seconds) * time.Second, err
}
