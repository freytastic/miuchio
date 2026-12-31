package push

import (
	"context"
	"os"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"
)

func TestRedisSpacing_OnePushPerWindow(t *testing.T) {
	addr := os.Getenv("MIUCHIO_TEST_REDIS_URL")
	if addr == "" {
		t.Skip("MIUCHIO_TEST_REDIS_URL not set")
	}
	ctx := context.Background()
	rdb := redis.NewClient(&redis.Options{Addr: addr})
	defer rdb.Close()
	s := NewRedisSpacing(rdb, func(name string, ids ...uuid.UUID) string { return "test:" + name + ids[0].String() })
	s.window = 150 * time.Millisecond
	phone := uuid.New()
	take := func(id uuid.UUID, typ Type) time.Duration {
		t.Helper()
		wait, err := s.Take(ctx, id, typ)
		if err != nil {
			t.Fatal(err)
		}
		return wait
	}
	if wait := take(phone, Photos); wait != 0 {
		t.Fatalf("first: wait %v", wait)
	}
	wait := take(phone, Photos)
	if wait <= 0 || wait > s.window {
		t.Fatalf("second: wait %v, want up to %v", wait, s.window)
	}
	if take(phone, Interactions) != 0 || take(uuid.New(), Photos) != 0 {
		t.Fatal("another type or phone was held back")
	}
	time.Sleep(wait + 20*time.Millisecond)
	if wait := take(phone, Photos); wait != 0 {
		t.Fatalf("after the window: wait %v", wait)
	}
}
