package repository_test

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
	"github.com/redis/go-redis/v9"
)

func TestInteractionBudget_CountsWithoutTimesOrNames(t *testing.T) {
	addr := os.Getenv("MIUCHIO_TEST_REDIS_URL")
	if addr == "" {
		t.Skip("MIUCHIO_TEST_REDIS_URL not set")
	}
	ctx := context.Background()
	rdb := redis.NewClient(&redis.Options{Addr: addr})
	defer rdb.Close()
	user, album, other := uuid.New(), uuid.New(), uuid.New()
	secret := uuid.NewString()
	ref := func(name string, ids ...uuid.UUID) string {
		key := "test:" + secret + ":" + name
		if len(ids) > 1 {
			key += ":" + ids[1].String()
		}
		return key
	}
	minute, hour := ref("interactions-minute", user), ref("interactions-hour", user)
	day, otherDay := ref("interactions-day", user, album), ref("interactions-day", user, other)
	defer rdb.Del(ctx, minute, hour, day, otherDay)

	b := repository.NewInteractionBudget(rdb, ref)
	takeIn := func(albumID uuid.UUID) time.Duration {
		t.Helper()
		wait, err := b.Take(ctx, user, albumID)
		if err != nil {
			t.Fatal(err)
		}
		return wait
	}
	take := func() time.Duration { t.Helper(); return takeIn(album) }
	for i := range repository.InteractionsPerMinute {
		if wait := take(); wait != 0 {
			t.Fatalf("request %d: wait %v", i+1, wait)
		}
	}
	if wait := take(); wait != time.Minute {
		t.Fatalf("over the minute: wait %v, want 1m", wait)
	}
	for key, limit := range map[string]time.Duration{minute: time.Minute, hour: time.Hour, day: 24 * time.Hour} {
		if got, _ := rdb.Get(ctx, key).Result(); got != "60" {
			t.Fatalf("%s holds %q, want the plain count", strings.TrimPrefix(key, "test:"+secret), got)
		}
		if ttl := rdb.TTL(ctx, key).Val(); ttl <= 0 || ttl > limit {
			t.Fatalf("ttl = %v, want at most %v", ttl, limit)
		}
	}
	rdb.Del(ctx, minute)
	rdb.Set(ctx, hour, repository.InteractionsPerHour, time.Hour)
	if wait := take(); wait != time.Hour {
		t.Fatalf("over the hour: wait %v, want 1h", wait)
	}
	rdb.Del(ctx, hour)
	rdb.Set(ctx, day, repository.InteractionsPerAlbumDay, 24*time.Hour)
	if wait := take(); wait != 24*time.Hour {
		t.Fatalf("over the day: wait %v, want 24h", wait)
	}
	if wait := takeIn(other); wait != 0 {
		t.Fatalf("a full day in one album holds up another: wait %v", wait)
	}
}
