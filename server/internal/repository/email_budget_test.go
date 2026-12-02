package repository

import (
	"context"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/redis/go-redis/v9"
)

func testEmailBudget(t *testing.T, max int) *EmailBudget {
	t.Helper()
	addr := os.Getenv("MIUCHIO_TEST_REDIS_URL")
	if addr == "" {
		t.Skip("MIUCHIO_TEST_REDIS_URL not set")
	}
	rdb := redis.NewClient(&redis.Options{Addr: addr})
	if err := rdb.Ping(context.Background()).Err(); err != nil {
		t.Skipf("redis ping: %v", err)
	}
	// A far future day so the test never shares a key with a real server
	b := NewEmailBudget(rdb, max)
	b.now = func() time.Time { return time.Date(2199, 1, 1, 12, 0, 0, 0, time.UTC) }
	day := b.key()
	t.Cleanup(func() {
		rdb.Del(context.Background(), day)
		rdb.Close()
	})
	rdb.Del(context.Background(), day)
	return b
}

func TestEmailBudget_ParallelReservesNeverPassTheCap(t *testing.T) {
	b := testEmailBudget(t, 5)
	ctx := context.Background()
	var granted atomic.Int32
	var wg sync.WaitGroup
	for range 40 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			if ok, err := b.Reserve(ctx); err == nil && ok {
				granted.Add(1)
			}
		}()
	}
	wg.Wait()
	if granted.Load() != 5 {
		t.Fatalf("granted %d slots, want exactly 5", granted.Load())
	}
	if ok, err := b.Available(ctx); err != nil || ok {
		t.Fatalf("Available = %v, %v after the cap was reached", ok, err)
	}
}

func TestEmailBudget_NewDayStartsEmpty(t *testing.T) {
	b := testEmailBudget(t, 1)
	ctx := context.Background()
	if ok, _ := b.Reserve(ctx); !ok {
		t.Fatal("first slot refused")
	}
	if ok, _ := b.Reserve(ctx); ok {
		t.Fatal("second slot granted past a cap of 1")
	}
	b.now = func() time.Time { return time.Date(2199, 1, 2, 0, 0, 1, 0, time.UTC) }
	t.Cleanup(func() { b.rdb.Del(context.Background(), b.key()) })
	if ok, _ := b.Reserve(ctx); !ok {
		t.Fatal("the next UTC day did not start a new budget")
	}
}
