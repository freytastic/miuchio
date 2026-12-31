package handler

import (
	"encoding/json"
	"errors"
	"net/http"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/google/uuid"
)

const (
	// Room for the base64 blob at its cap plus the version field
	backupBodyLimit = service.MaxBackupBlobBytes*4/3 + 4<<10
	backupMetaLimit = 4 << 10
	// A blob near its cap outlasts the server wide deadlines on a slow phone,
	// and the write deadline leaves room to answer after the last byte arrives
	backupReadTimeout  = 60 * time.Second
	backupWriteTimeout = backupReadTimeout + 15*time.Second
	// Far above any real phone, only stops a client stuck in a loop
	MaxBackupWrites    = 120
	BackupWritesWindow = time.Hour
)

func KeyBackupWrites(r *http.Request) string { return perAccountKey(r, "backup-writes:") }

type BackupHandler struct {
	svc *service.BackupService
}

func NewBackupHandler(svc *service.BackupService) *BackupHandler {
	return &BackupHandler{svc: svc}
}

// Get handles GET /users/me/backup
func (h *BackupHandler) Get(w http.ResponseWriter, r *http.Request) {
	userID, ok := middleware.MustGetUserID(w, r)
	if !ok {
		return
	}
	b, err := h.svc.Get(r.Context(), userID)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	writeJSON(w, map[string]any{"version": b.Version, "blob": b.Blob})
}

// Put handles PUT /users/me/backup, expected_version 0 for the first upload
func (h *BackupHandler) Put(w http.ResponseWriter, r *http.Request) {
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Now().Add(backupReadTimeout))
	_ = rc.SetWriteDeadline(time.Now().Add(backupWriteTimeout))
	userID, sessionID, ok := sessionCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		ExpectedVersion *int64 `json:"expected_version"`
		Blob            []byte `json:"blob"`
	}
	if !decodeBackupBody(w, r, backupBodyLimit, &req) {
		return
	}
	if req.ExpectedVersion == nil {
		apierr.Write(w, r, apierr.Validation("expected_version is required"))
		return
	}
	v, err := h.svc.Put(r.Context(), userID, sessionID, *req.ExpectedVersion, req.Blob)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	writeJSON(w, map[string]any{"version": v})
}

// Delete handles DELETE /users/me/backup
func (h *BackupHandler) Delete(w http.ResponseWriter, r *http.Request) {
	userID, sessionID, ok := sessionCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		ExpectedVersion int64 `json:"expected_version"`
	}
	if !decodeBackupBody(w, r, backupMetaLimit, &req) {
		return
	}
	if err := h.svc.Delete(r.Context(), userID, sessionID, req.ExpectedVersion); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// Restored handles POST /users/me/backup/restored with the version the new
// phone downloaded
func (h *BackupHandler) Restored(w http.ResponseWriter, r *http.Request) {
	userID, sessionID, ok := sessionCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		Version int64 `json:"version"`
	}
	if !decodeBackupBody(w, r, backupMetaLimit, &req) {
		return
	}
	generation, err := h.svc.Restored(r.Context(), userID, sessionID, req.Version)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]int64{"key_generation": generation})
}

// For requests that act on the caller's own session, not only the account
func sessionCaller(w http.ResponseWriter, r *http.Request) (uuid.UUID, uuid.UUID, bool) {
	userID, ok := middleware.MustGetUserID(w, r)
	if !ok {
		return uuid.Nil, uuid.Nil, false
	}
	sessionID, ok := middleware.GetSessionID(r.Context())
	if !ok {
		apierr.Write(w, r, apierr.Auth("authentication required"))
		return uuid.Nil, uuid.Nil, false
	}
	return userID, sessionID, true
}

func decodeBackupBody(w http.ResponseWriter, r *http.Request, limit int64, v any) bool {
	err := json.NewDecoder(http.MaxBytesReader(w, r.Body, limit)).Decode(v)
	if err == nil {
		return true
	}
	var tooBig *http.MaxBytesError
	if errors.As(err, &tooBig) {
		apierr.Write(w, r, apierr.TooLarge("backup is too large"))
	} else {
		apierr.Write(w, r, apierr.Validation("invalid request body").WithCause(err))
	}
	return false
}

func writeJSON(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(v)
}
