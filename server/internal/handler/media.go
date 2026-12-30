package handler

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"net/http"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/google/uuid"
	"github.com/gorilla/mux"
)

// storage_key is a random opaque value from newStorageKey and must never
// contain album_id or media_id, or the storage host could group objects by key
type MediaHandler struct {
	svc *service.MediaService
}

func NewMediaHandler(svc *service.MediaService) *MediaHandler {
	return &MediaHandler{svc: svc}
}

type requestUploadReq struct {
	MediaID    string `json:"media_id"`
	BlobSize   int64  `json:"blob_size"`
	BlobSHA256 string `json:"blob_sha256"`
	MimeType   string `json:"mime_type"`
	MediaType  string `json:"media_type"`
	WrapNonce  string `json:"wrap_nonce"`
	WrapTagCT  string `json:"wrap_tag_ct"`
	EpochTag   int    `json:"epoch_tag"`
	// All thumb fields are present together or absent, the service enforces it
	ThumbSize      int64  `json:"thumb_size,omitempty"`
	ThumbSHA256    string `json:"thumb_sha256,omitempty"`
	ThumbWrapNonce string `json:"thumb_wrap_nonce,omitempty"`
	ThumbWrapTagCT string `json:"thumb_wrap_tag_ct,omitempty"`
	TimeCT         string `json:"time_ct,omitempty"`
}

func (h *MediaHandler) RequestUploadURL(w http.ResponseWriter, r *http.Request) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	memberToken, ok := middleware.MustGetMemberToken(r)
	if !ok {
		apierr.Write(w, r, apierr.Auth("member token missing in context"))
		return
	}
	var req requestUploadReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		apierr.Write(w, r, apierr.Validation("invalid request body").WithCause(err))
		return
	}
	mediaID, err := parseOptionalUUID(req.MediaID)
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid media_id").WithCause(err))
		return
	}
	sha, err := base64.StdEncoding.DecodeString(req.BlobSHA256)
	if err != nil {
		apierr.Write(w, r, apierr.Validation("blob_sha256 must be base64").WithCause(err))
		return
	}
	wrapNonce, err := base64.StdEncoding.DecodeString(req.WrapNonce)
	if err != nil {
		apierr.Write(w, r, apierr.Validation("wrap_nonce must be base64").WithCause(err))
		return
	}
	wrapTagCT, err := base64.StdEncoding.DecodeString(req.WrapTagCT)
	if err != nil {
		apierr.Write(w, r, apierr.Validation("wrap_tag_ct must be base64").WithCause(err))
		return
	}
	// An empty string decodes to an empty slice, which the service treats as no thumb
	thumbSHA256, err := decodeOptionalBase64(req.ThumbSHA256, "thumb_sha256")
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	thumbWrapNonce, err := decodeOptionalBase64(req.ThumbWrapNonce, "thumb_wrap_nonce")
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	thumbWrapTagCT, err := decodeOptionalBase64(req.ThumbWrapTagCT, "thumb_wrap_tag_ct")
	if err != nil {
		apierr.Write(w, r, err)
		return
	}

	timeCT, err := decodeOptionalBase64(req.TimeCT, "time_ct")
	if err != nil {
		apierr.Write(w, r, err)
		return
	}

	res, err := h.svc.RequestUploadURL(r.Context(), albumID, memberToken, service.RequestUploadInput{
		MediaID:        mediaID,
		BlobSize:       req.BlobSize,
		BlobSHA256:     sha,
		MimeType:       req.MimeType,
		MediaType:      req.MediaType,
		WrapNonce:      wrapNonce,
		WrapTagCT:      wrapTagCT,
		EpochTag:       req.EpochTag,
		ThumbSize:      req.ThumbSize,
		ThumbSHA256:    thumbSHA256,
		ThumbWrapNonce: thumbWrapNonce,
		ThumbWrapTagCT: thumbWrapTagCT,
		TimeCT:         timeCT,
	})
	if err != nil {
		apierr.Write(w, r, err)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(http.StatusCreated)
	out := map[string]any{
		"media_id":        res.MediaID,
		"upload_url":      res.UploadURL,
		"required_header": res.RequiredHeader,
	}
	if res.ThumbUploadURL != "" {
		out["thumb_upload_url"] = res.ThumbUploadURL
		out["thumb_required_header"] = res.ThumbRequiredHeader
	}
	_ = json.NewEncoder(w).Encode(out)
}

type confirmUploadReq struct {
	MediaID string `json:"media_id"`
}

func (h *MediaHandler) ConfirmUpload(w http.ResponseWriter, r *http.Request) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	uploaderUserID, ok := middleware.MustGetUserID(w, r)
	if !ok {
		return
	}
	memberToken, ok := middleware.MustGetMemberToken(r)
	if !ok {
		apierr.Write(w, r, apierr.Auth("member token missing in context"))
		return
	}
	var req confirmUploadReq
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		apierr.Write(w, r, apierr.Validation("invalid request body").WithCause(err))
		return
	}
	mediaID, err := uuid.Parse(req.MediaID)
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid media_id").WithCause(err))
		return
	}
	generation, err := h.svc.ConfirmUpload(r.Context(), albumID, mediaID, uploaderUserID, memberToken)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	// Let the uploader advance its seen watermark
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{"media_generation": generation})
}

// AbortPendingUpload retires the caller's unconfirmed reservation
func (h *MediaHandler) AbortPendingUpload(w http.ResponseWriter, r *http.Request) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	memberToken, ok := middleware.MustGetMemberToken(r)
	if !ok {
		apierr.Write(w, r, apierr.Auth("member token missing in context"))
		return
	}
	mediaID, err := uuid.Parse(mux.Vars(r)["mid"])
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid media id").WithCause(err))
		return
	}
	if err := h.svc.AbortPendingUpload(r.Context(), albumID, mediaID, memberToken); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func (h *MediaHandler) ListMedia(w http.ResponseWriter, r *http.Request) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	rows, err := h.svc.ListMedia(r.Context(), albumID)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	out := make([]map[string]any, len(rows))
	for i, m := range rows {
		out[i] = mediaRow(m)
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(out)
}

func mediaRow(m model.Media) map[string]any {
	row := map[string]any{
		"id":             m.ID,
		"album_id":       m.AlbumID,
		"uploader_token": base64.StdEncoding.EncodeToString(m.UploaderToken),
		"wrap_nonce":     base64.StdEncoding.EncodeToString(m.WrapNonce),
		"wrap_tag_ct":    base64.StdEncoding.EncodeToString(m.WrapTagCT),
		"epoch_tag":      m.EpochTag,
		"blob_size":      m.BlobSize,
		"blob_sha256":    base64.StdEncoding.EncodeToString(m.BlobSHA256),
		"media_type":     m.MediaType,
		"mime_type":      m.MimeType,
		"created_at":     m.CreatedAt,
	}
	// Tells this upload apart from a later one reusing the media id
	if m.ReservationID != uuid.Nil {
		row["upload_id"] = m.ReservationID
	}
	// Confirm sequence lets clients identify rows added since their last listing
	if m.AlbumSeq != nil {
		row["album_seq"] = *m.AlbumSeq
	}
	// Rows without a thumb fall back to the full file on the client
	if m.ThumbSize != nil {
		row["thumb_wrap_nonce"] = base64.StdEncoding.EncodeToString(m.ThumbWrapNonce)
		row["thumb_wrap_tag_ct"] = base64.StdEncoding.EncodeToString(m.ThumbWrapTagCT)
		row["thumb_size"] = *m.ThumbSize
		row["thumb_sha256"] = base64.StdEncoding.EncodeToString(m.ThumbSHA256)
	}
	if m.TimeCT != nil {
		row["time_ct"] = base64.StdEncoding.EncodeToString(m.TimeCT)
	}
	return row
}

// RequestDownloadURL handles POST /albums/{id}/media/{mid}/download-url. The
// URL lives 15 minutes and only confirmed media qualifies. ?asset=thumb asks for
// the thumbnail instead of the file
func (h *MediaHandler) RequestDownloadURL(w http.ResponseWriter, r *http.Request) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	mediaID, err := uuid.Parse(mux.Vars(r)["mid"])
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid media id").WithCause(err))
		return
	}
	asset := r.URL.Query().Get("asset")
	if asset == "" {
		asset = "file"
	}
	res, err := h.svc.RequestDownloadURL(r.Context(), albumID, mediaID, asset)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{
		"url":        res.URL,
		"expires_at": res.ExpiresAt.UTC().Format("2006-01-02T15:04:05Z07:00"),
	})
}

const (
	MaxRemovalRequests    = 30
	RemovalRequestsWindow = time.Hour
)

func KeyRemovalRequests(r *http.Request) string { return perAccountKey(r, "removal-requests:") }

func (h *MediaHandler) DeleteMedia(w http.ResponseWriter, r *http.Request) {
	h.onMedia(w, r, false, func(ctx context.Context, albumID, mediaID uuid.UUID, caller []byte, upload uuid.UUID) error {
		return h.svc.DeleteMedia(ctx, albumID, mediaID, caller, upload)
	})
}

// RequestRemoval handles POST /albums/{id}/media/{mid}/removal-request?owner=&upload=
func (h *MediaHandler) RequestRemoval(w http.ResponseWriter, r *http.Request) {
	owner, err := base64.RawURLEncoding.DecodeString(r.URL.Query().Get("owner"))
	if err != nil || len(owner) == 0 {
		apierr.Write(w, r, apierr.Validation("invalid owner"))
		return
	}
	h.onMedia(w, r, true, func(ctx context.Context, albumID, mediaID uuid.UUID, caller []byte, upload uuid.UUID) error {
		return h.svc.RequestRemoval(ctx, albumID, mediaID, caller, owner, upload)
	})
}

// KeepMedia handles DELETE /albums/{id}/media/{mid}/removal-request?upload=
func (h *MediaHandler) KeepMedia(w http.ResponseWriter, r *http.Request) {
	h.onMedia(w, r, true, h.svc.KeepMedia)
}

// onMedia passes the upload query value, which pins the upload the caller
// saw. uuid.Nil when it is optional and absent
func (h *MediaHandler) onMedia(w http.ResponseWriter, r *http.Request, required bool,
	act func(ctx context.Context, albumID, mediaID uuid.UUID, callerToken []byte, upload uuid.UUID) error) {
	albumID, ok := scopedAlbumID(w, r)
	if !ok {
		return
	}
	memberToken, ok := middleware.MustGetMemberToken(r)
	if !ok {
		apierr.Write(w, r, apierr.Auth("member token missing in context"))
		return
	}
	mediaID, err := uuid.Parse(mux.Vars(r)["mid"])
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid media id").WithCause(err))
		return
	}
	var upload uuid.UUID
	if raw := r.URL.Query().Get("upload"); raw != "" || required {
		if upload, err = uuid.Parse(raw); err != nil || upload == uuid.Nil {
			apierr.Write(w, r, apierr.Validation("invalid upload"))
			return
		}
	}
	if err := act(r.Context(), albumID, mediaID, memberToken, upload); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

func scopedAlbumID(w http.ResponseWriter, r *http.Request) (uuid.UUID, bool) {
	id, err := uuid.Parse(mux.Vars(r)["id"])
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid album id").WithCause(err))
		return uuid.Nil, false
	}
	return id, true
}

func parseOptionalUUID(s string) (uuid.UUID, error) {
	if s == "" {
		return uuid.Nil, nil
	}
	return uuid.Parse(s)
}

// An empty string returns nil to represent an absent field
func decodeOptionalBase64(s, name string) ([]byte, error) {
	if s == "" {
		return nil, nil
	}
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil {
		return nil, apierr.Validation(name + " must be base64").WithCause(err)
	}
	return b, nil
}
