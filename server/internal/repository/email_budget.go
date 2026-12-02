package repository

import (
	"context"
	"time"

	"github.com/redis/go-redis/v9"
)

// EmailBudget caps code emails per UTC day across every server instance and
// never hands a slot back, since a send that failed on our side may still
// have reached the provider
type EmailBudget struct {
	rdb *redis.Client
	max int
	now func() time.Time
}

func NewEmailBudget(rdb *redis.Client, max int) *EmailBudget {
	return &EmailBudget{rdb: rdb, max: max, now: time.Now}
}

func (b *EmailBudget) key() string {
	return "email-budget:" + b.now().UTC().Format("2006-01-02")
}

// Over the cap the increment is undone in the same script, so parallel
// requests can never push the day past max
var reserveEmailScript = redis.NewScript(`
local n = redis.call('INCR', KEYS[1])
if n == 1 then redis.call('PEXPIRE', KEYS[1], ARGV[2]) end
if n > tonumber(ARGV[1]) then
  redis.call('DECR', KEYS[1])
  return 0
end
return 1
`)

// Reserve takes one slot for an email about to be sent
func (b *EmailBudget) Reserve(ctx context.Context) (bool, error) {
	n, err := reserveEmailScript.Run(ctx, b.rdb, []string{b.key()}, b.max, (48 * time.Hour).Milliseconds()).Int()
	return n == 1, err
}

// Available reports whether a slot is left without taking one
func (b *EmailBudget) Available(ctx context.Context) (bool, error) {
	n, err := b.rdb.Get(ctx, b.key()).Int()
	if err == redis.Nil {
		return true, nil
	}
	if err != nil {
		return false, err
	}
	return n < b.max, nil
}
