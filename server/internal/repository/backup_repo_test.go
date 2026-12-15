package repository_test

import (
	"context"
	"errors"
	"testing"
	"time"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

type backupEnv struct {
	pool     *pgxpool.Pool
	repo     *repository.BackupRepository
	sessions *repository.SessionRepository
	userID   uuid.UUID
}

func newBackupEnv(t *testing.T) *backupEnv {
	t.Helper()
	pool := openDB(t)
	return &backupEnv{
		pool:     pool,
		repo:     repository.NewBackupRepository(pool),
		sessions: repository.NewSessionRepository(pool),
		userID:   seedSessionUser(t, pool),
	}
}

func (e *backupEnv) session(t *testing.T, token string) uuid.UUID {
	t.Helper()
	s := &model.Session{
		UserID:    e.userID,
		TokenHash: repository.HashToken(token),
		ExpiresAt: time.Now().Add(time.Hour),
	}
	if err := e.sessions.Create(context.Background(), s); err != nil {
		t.Fatalf("create session: %v", err)
	}
	return s.ID
}

// whileLocked holds the account's backup lock, starts every call, waits until
// all of them are blocked behind it, then runs during and commits
func (e *backupEnv) whileLocked(t *testing.T, during func(pgx.Tx), calls ...func() error) []error {
	t.Helper()
	ctx := context.Background()
	tx, err := e.pool.Begin(ctx)
	if err != nil {
		t.Fatalf("begin: %v", err)
	}
	defer tx.Rollback(ctx)
	if _, err := tx.Exec(ctx, `SELECT 1 FROM users WHERE id = $1 FOR NO KEY UPDATE`, e.userID); err != nil {
		t.Fatalf("lock: %v", err)
	}
	results := make(chan struct {
		i   int
		err error
	}, len(calls))
	for i, call := range calls {
		go func() {
			results <- struct {
				i   int
				err error
			}{i, call()}
		}()
	}
	// A row lock waiter waits on a transaction, not on the table, and a second
	// waiter queues behind the first rather than the holder
	deadline := time.Now().Add(5 * time.Second)
	for {
		var waiting int
		if err := e.pool.QueryRow(ctx,
			`SELECT count(*) FROM pg_stat_activity
			 WHERE datname = current_database() AND cardinality(pg_blocking_pids(pid)) > 0`,
		).Scan(&waiting); err != nil {
			t.Fatalf("blocked count: %v", err)
		}
		if waiting == len(calls) {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("%d of %d calls waited on the lock", waiting, len(calls))
		}
		time.Sleep(10 * time.Millisecond)
	}
	during(tx)
	if err := tx.Commit(ctx); err != nil {
		t.Fatalf("commit: %v", err)
	}

	errs := make([]error, len(calls))
	timeout := time.After(5 * time.Second)
	for range calls {
		select {
		case r := <-results:
			errs[r.i] = r.err
		case <-timeout:
			t.Fatal("a call did not finish after the lock was released")
		}
	}
	return errs
}

func TestBackupRepository_VersionsNeverRepeat(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	sid := e.session(t, "phone")

	v1, err := e.repo.Put(ctx, e.userID, sid, 0, []byte("a"))
	if err != nil || v1 != 1 {
		t.Fatalf("first put = %d, %v", v1, err)
	}
	if _, err := e.repo.Put(ctx, e.userID, sid, 0, []byte("b")); !errors.Is(err, repository.ErrBackupConflict) {
		t.Fatalf("a second first upload must conflict, got %v", err)
	}
	v2, err := e.repo.Put(ctx, e.userID, sid, v1, []byte("b"))
	if err != nil || v2 != 2 {
		t.Fatalf("put = %d, %v", v2, err)
	}
	if _, err := e.repo.Put(ctx, e.userID, sid, v1, []byte("stale")); !errors.Is(err, repository.ErrBackupConflict) {
		t.Fatalf("a stale version must conflict, got %v", err)
	}

	if err := e.repo.Delete(ctx, e.userID, sid, v2); err != nil {
		t.Fatalf("delete: %v", err)
	}
	if ok, _ := e.repo.Exists(ctx, e.userID); ok {
		t.Fatal("a deleted backup must not exist")
	}

	// Turning backup on again must not reuse a version an old phone still holds
	v4, err := e.repo.Put(ctx, e.userID, sid, 0, []byte("c"))
	if err != nil || v4 <= v2+1 {
		t.Fatalf("put after delete = %d, %v, must pass the deleted %d", v4, err, v2+1)
	}
	for _, old := range []int64{v1, v2, v2 + 1} {
		if _, err := e.repo.Put(ctx, e.userID, sid, old, []byte("old")); !errors.Is(err, repository.ErrBackupConflict) {
			t.Fatalf("old version %d must conflict, got %v", old, err)
		}
	}
	got, err := e.repo.Get(ctx, e.userID)
	if err != nil || got.Version != v4 || string(got.Blob) != "c" {
		t.Fatalf("get = %+v, %v", got, err)
	}

	if _, err := e.pool.Exec(ctx, `DELETE FROM users WHERE id = $1`, e.userID); err != nil {
		t.Fatalf("delete user: %v", err)
	}
	var n int
	_ = e.pool.QueryRow(ctx, `SELECT count(*) FROM user_backups WHERE user_id = $1`, e.userID).Scan(&n)
	if n != 0 {
		t.Fatal("deleting the account must delete its backup")
	}
}

// The old phone authenticated before the restore and reaches the lock after it
func TestBackupRepository_WriteWaitingOnRestoreIsRefused(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	newPhone := e.session(t, "new-phone")
	v, err := e.repo.Put(ctx, e.userID, newPhone, 0, []byte("a"))
	if err != nil {
		t.Fatalf("put: %v", err)
	}

	for name, write := range map[string]func(oldPhone uuid.UUID) error{
		"put": func(oldPhone uuid.UUID) error {
			_, err := e.repo.Put(ctx, e.userID, oldPhone, v, []byte("late"))
			return err
		},
		"delete": func(oldPhone uuid.UUID) error { return e.repo.Delete(ctx, e.userID, oldPhone, v) },
	} {
		oldPhone := e.session(t, "old-phone-"+name)
		errs := e.whileLocked(t, func(tx pgx.Tx) {
			// What a restore confirmed in the meantime commits
			if _, err := tx.Exec(ctx,
				`DELETE FROM sessions WHERE user_id = $1 AND id <> $2`, e.userID, newPhone); err != nil {
				t.Fatalf("end sessions: %v", err)
			}
		}, func() error { return write(oldPhone) })
		if err := errs[0]; !errors.Is(err, repository.ErrBackupSessionEnded) {
			t.Fatalf("%s after restore = %v, want ErrBackupSessionEnded", name, err)
		}
	}
	got, err := e.repo.Get(ctx, e.userID)
	if err != nil || got.Version != v || string(got.Blob) != "a" {
		t.Fatalf("the restored backup must be untouched, got %+v, %v", got, err)
	}
}

// The old phone's write holds the lock first, so the restore must see it
func TestBackupRepository_RestoreWaitingOnWriteConflicts(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	oldPhone := e.session(t, "old-phone")
	newPhone := e.session(t, "new-phone")
	v, err := e.repo.Put(ctx, e.userID, oldPhone, 0, []byte("a"))
	if err != nil {
		t.Fatalf("put: %v", err)
	}

	errs := e.whileLocked(t, func(tx pgx.Tx) {
		if _, err := tx.Exec(ctx,
			`UPDATE user_backups SET version = version + 1 WHERE user_id = $1`, e.userID); err != nil {
			t.Fatalf("write: %v", err)
		}
	}, func() error { _, err := e.repo.ConfirmRestored(ctx, e.userID, newPhone, v); return err })
	if err := errs[0]; !errors.Is(err, repository.ErrBackupConflict) {
		t.Fatalf("restore after a write = %v, want ErrBackupConflict", err)
	}
	if _, err := e.sessions.GetByToken(ctx, "old-phone"); err != nil {
		t.Fatalf("a refused restore must sign nobody out: %v", err)
	}

	if _, err := e.repo.ConfirmRestored(ctx, e.userID, newPhone, v+1); err != nil {
		t.Fatalf("confirm: %v", err)
	}
	if _, err := e.sessions.GetByToken(ctx, "old-phone"); !errors.Is(err, repository.ErrSessionMoved) {
		t.Fatalf("the old phone must learn its account moved, got %v", err)
	}
	if _, err := e.sessions.GetByToken(ctx, "new-phone"); err != nil {
		t.Fatalf("the restoring phone must stay signed in: %v", err)
	}
}

// Two phones restore the same version at once, exactly one may win
func TestBackupRepository_OverlappingRestoresKeepOne(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	tokens := []string{"first", "second"}
	ids := []uuid.UUID{e.session(t, tokens[0]), e.session(t, tokens[1])}
	v, err := e.repo.Put(ctx, e.userID, ids[0], 0, []byte("a"))
	if err != nil {
		t.Fatalf("put: %v", err)
	}

	errs := e.whileLocked(t, func(pgx.Tx) {},
		func() error { _, err := e.repo.ConfirmRestored(ctx, e.userID, ids[0], v); return err },
		func() error { _, err := e.repo.ConfirmRestored(ctx, e.userID, ids[1], v); return err },
	)
	winner := -1
	for i, err := range errs {
		switch {
		case err == nil:
			if winner != -1 {
				t.Fatal("both restores succeeded")
			}
			winner = i
		case !errors.Is(err, repository.ErrBackupSessionEnded):
			t.Fatalf("restore %d = %v, want success or ErrBackupSessionEnded", i, err)
		}
	}
	if winner == -1 {
		t.Fatal("neither restore succeeded")
	}
	if _, err := e.sessions.GetByToken(ctx, tokens[winner]); err != nil {
		t.Fatalf("the winning restore's session must survive: %v", err)
	}
	if _, err := e.sessions.GetByToken(ctx, tokens[1-winner]); !errors.Is(err, repository.ErrSessionMoved) {
		t.Fatalf("the losing restore's session must end, got %v", err)
	}
}

// A moved answer lasts only as long as the session would have
func TestBackupRepository_MovedSessionExpires(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	oldPhone := e.session(t, "old-phone")
	newPhone := e.session(t, "new-phone")
	v, err := e.repo.Put(ctx, e.userID, oldPhone, 0, []byte("a"))
	if err != nil {
		t.Fatalf("put: %v", err)
	}
	if _, err := e.repo.ConfirmRestored(ctx, e.userID, newPhone, v); err != nil {
		t.Fatalf("confirm: %v", err)
	}
	if _, err := e.pool.Exec(ctx,
		`UPDATE moved_sessions SET expires_at = now() - interval '1 second' WHERE user_id = $1`,
		e.userID); err != nil {
		t.Fatalf("expire: %v", err)
	}
	if _, err := e.sessions.GetByToken(ctx, "old-phone"); !errors.Is(err, repository.ErrSessionNotFound) {
		t.Fatalf("an expired move must read as signed out, got %v", err)
	}
}

// Each restore moves the account to a new generation, and a session ended by
// one keeps saying so even when it tries to extend
func TestBackupRepository_RestoreAdvancesGeneration(t *testing.T) {
	e := newBackupEnv(t)
	ctx := context.Background()
	oldPhone := e.session(t, "old-phone")
	newPhone := e.session(t, "new-phone")
	v, err := e.repo.Put(ctx, e.userID, oldPhone, 0, []byte("a"))
	if err != nil {
		t.Fatalf("put: %v", err)
	}
	first, err := e.repo.ConfirmRestored(ctx, e.userID, newPhone, v)
	if err != nil {
		t.Fatalf("confirm: %v", err)
	}
	second, err := e.repo.ConfirmRestored(ctx, e.userID, newPhone, v)
	if err != nil {
		t.Fatalf("confirm again: %v", err)
	}
	if first != 1 || second != 2 {
		t.Fatalf("generations = %d, %d, want 1, 2", first, second)
	}
	err = e.sessions.ExtendByToken(ctx, "old-phone", time.Now().Add(time.Hour))
	if !errors.Is(err, repository.ErrSessionMoved) {
		t.Fatalf("extending a moved session = %v, want ErrSessionMoved", err)
	}
}
