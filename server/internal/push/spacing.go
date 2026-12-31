package push

import (
	"context"
	"time"

	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"
)

const Window = time.Minute

// RedisSpacing keeps one short lived mark per phone and type, under an opaque
// name and with nothing about the event in it
type RedisSpacing struct {
	rdb    *redis.Client
	ref    func(name string, ids ...uuid.UUID) string
	window time.Duration
}

func NewRedisSpacing(rdb *redis.Client, ref func(name string, ids ...uuid.UUID) string) *RedisSpacing {
	return &RedisSpacing{rdb: rdb, ref: ref, window: Window}
}

var takeSpacingScript = redis.NewScript(`
if redis.call('SET', KEYS[1], 1, 'NX', 'PX', ARGV[1]) then return 0 end
return redis.call('PTTL', KEYS[1])
`)

func (s *RedisSpacing) Take(ctx context.Context, sessionID uuid.UUID, t Type) (time.Duration, error) {
	ms, err := takeSpacingScript.Run(ctx, s.rdb,
		[]string{s.ref("push-"+string(t), sessionID)}, s.window.Milliseconds()).Int64()
	return time.Duration(ms) * time.Millisecond, err
}
