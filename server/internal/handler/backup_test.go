package handler

import (
	"bytes"
	"context"
	"encoding/base64"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/google/uuid"
)

type stubBackupStore struct {
	puts int
	err  error
}

func (s *stubBackupStore) Get(context.Context, uuid.UUID) (repository.Backup, error) {
	return repository.Backup{}, s.err
}

func (s *stubBackupStore) Exists(context.Context, uuid.UUID) (bool, error) { return false, nil }

func (s *stubBackupStore) Put(context.Context, uuid.UUID, uuid.UUID, int64, []byte) (int64, error) {
	s.puts++
	return 2, s.err
}

func (s *stubBackupStore) Delete(context.Context, uuid.UUID, uuid.UUID, int64) error { return s.err }

func (s *stubBackupStore) ConfirmRestored(context.Context, uuid.UUID, uuid.UUID, int64) (int64, error) {
	return 1, s.err
}

type nopSockets struct{}

func (nopSockets) Disconnect(uuid.UUID) {}

func putBackup(t *testing.T, store *stubBackupStore, blobLen int, raw []byte) int {
	t.Helper()
	body := raw
	if body == nil {
		blob := base64.StdEncoding.EncodeToString(make([]byte, blobLen))
		body = []byte(fmt.Sprintf(`{"expected_version":1,"blob":%q}`, blob))
	}
	h := NewBackupHandler(service.NewBackupService(store, nopSockets{}))
	req := httptest.NewRequest(http.MethodPut, "/users/me/backup", bytes.NewReader(body))
	ctx := context.WithValue(req.Context(), middleware.UserIDKey, uuid.New())
	req = req.WithContext(context.WithValue(ctx, middleware.SessionIDKey, uuid.New()))
	rec := httptest.NewRecorder()
	h.Put(rec, req)
	return rec.Code
}

func TestBackupPut_SizeCapAndConflict(t *testing.T) {
	store := &stubBackupStore{}
	if code := putBackup(t, store, service.MaxBackupBlobBytes, nil); code != http.StatusOK {
		t.Fatalf("a blob at the cap = %d, want 200", code)
	}
	if code := putBackup(t, store, service.MaxBackupBlobBytes+1, nil); code != http.StatusRequestEntityTooLarge {
		t.Fatalf("a blob over the cap = %d, want 413", code)
	}
	// Valid JSON up to the limit, so the decoder reads into it
	huge := []byte(`{"expected_version":1,"blob":"` + strings.Repeat("A", backupBodyLimit) + `"}`)
	if code := putBackup(t, store, 0, huge); code != http.StatusRequestEntityTooLarge {
		t.Fatalf("a body over the limit = %d, want 413", code)
	}
	if code := putBackup(t, store, 0, []byte(`{"expected_version":`)); code != http.StatusBadRequest {
		t.Fatalf("malformed JSON = %d, want 400", code)
	}
	if store.puts != 1 {
		t.Fatalf("store saw %d puts, only the blob at the cap may reach it", store.puts)
	}

	store.err = repository.ErrBackupConflict
	if code := putBackup(t, store, 16, nil); code != http.StatusConflict {
		t.Fatalf("a version conflict = %d, want 409", code)
	}
}
