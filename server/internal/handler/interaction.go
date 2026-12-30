package handler

import (
	"encoding/base64"
	"encoding/json"
	"math"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/google/uuid"
	"github.com/gorilla/mux"
)

const (
	interactionBodyLimit = 8 << 10

	// Attempts, valid or not. What an account may really create is counted
	// when it commits
	MaxInteractionAttempts   = 240
	MaxInteractionDeletes    = 120
	MaxAuthorRemovals        = 10
	InteractionLimiterWindow = time.Minute
)

type InteractionHandler struct {
	svc *service.InteractionService
}

func NewInteractionHandler(svc *service.InteractionService) *InteractionHandler {
	return &InteractionHandler{svc: svc}
}

// Create handles POST /albums/{id}/interactions
func (h *InteractionHandler) Create(w http.ResponseWriter, r *http.Request) {
	userID, albumID, token, ok := scopedCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		InteractionID uuid.UUID `json:"interaction_id"`
		MediaID       uuid.UUID `json:"media_id"`
		UploadID      uuid.UUID `json:"upload_id"`
		BlobSHA256    []byte    `json:"blob_sha256"`
		ThumbSHA256   []byte    `json:"thumb_sha256"`
		Generation    int       `json:"generation"`
		Epoch         *int      `json:"epoch"`
		Format        byte      `json:"format"`
		Base          *int64    `json:"base"`
		Payload       []byte    `json:"payload"`
	}
	if !readSmallBody(w, r, &req) {
		return
	}
	if req.InteractionID == uuid.Nil || req.MediaID == uuid.Nil || req.UploadID == uuid.Nil {
		apierr.Write(w, r, apierr.Validation("interaction_id, media_id and upload_id are required"))
		return
	}
	if req.Epoch == nil || *req.Epoch < 0 || *req.Epoch > math.MaxInt32 || req.Base == nil || *req.Base < 0 {
		apierr.Write(w, r, apierr.Validation("epoch and base are required"))
		return
	}
	seq, err := h.svc.Create(r.Context(), repository.NewInteraction{
		AlbumID:     albumID,
		ID:          req.InteractionID,
		MediaID:     req.MediaID,
		UploadID:    req.UploadID,
		BlobSHA256:  req.BlobSHA256,
		ThumbSHA256: req.ThumbSHA256,
		UserID:      userID,
		Author:      token,
		Generation:  req.Generation,
		Epoch:       *req.Epoch,
		Format:      req.Format,
		Base:        *req.Base,
		Payload:     req.Payload,
	})
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(map[string]any{"interaction_id": req.InteractionID, "seq": seq})
}

// Delete handles DELETE /albums/{id}/interactions/{item}?generation=&admin_term=
func (h *InteractionHandler) Delete(w http.ResponseWriter, r *http.Request) {
	_, albumID, token, ok := scopedCaller(w, r)
	if !ok {
		return
	}
	id, err := uuid.Parse(mux.Vars(r)["item"])
	if err != nil {
		apierr.Write(w, r, apierr.Validation("invalid interaction id").WithCause(err))
		return
	}
	q := r.URL.Query()
	generation, err := strconv.Atoi(q.Get("generation"))
	if err != nil {
		apierr.Write(w, r, apierr.Validation("generation is required"))
		return
	}
	removal := repository.InteractionRemoval{AlbumID: albumID, ID: id, Caller: token, Generation: generation}
	if q.Has("admin_term") {
		term, err := strconv.Atoi(q.Get("admin_term"))
		if err != nil {
			apierr.Write(w, r, apierr.Validation("invalid admin_term"))
			return
		}
		removal.AdminTerm = &term
	}
	if err := h.svc.Delete(r.Context(), removal); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// RemoveByAuthor handles POST /albums/{id}/interactions/remove-by-author
func (h *InteractionHandler) RemoveByAuthor(w http.ResponseWriter, r *http.Request) {
	_, albumID, token, ok := scopedCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		InteractionID uuid.UUID `json:"interaction_id"`
		Generation    int       `json:"generation"`
		AdminTerm     *int      `json:"admin_term"`
	}
	if !readSmallBody(w, r, &req) {
		return
	}
	if req.InteractionID == uuid.Nil || req.AdminTerm == nil {
		apierr.Write(w, r, apierr.Validation("interaction_id and admin_term are required"))
		return
	}
	if err := h.svc.RemoveByAuthor(r.Context(), repository.InteractionRemoval{
		AlbumID: albumID, ID: req.InteractionID, Caller: token,
		Generation: req.Generation, AdminTerm: req.AdminTerm,
	}); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// List handles GET /albums/{id}/interactions?mode=&cursor=&through=&after=&limit=
func (h *InteractionHandler) List(w http.ResponseWriter, r *http.Request) {
	_, albumID, token, ok := scopedCaller(w, r)
	if !ok {
		return
	}
	in := r.URL.Query()
	q := repository.InteractionQuery{AlbumID: albumID, Caller: token, Limit: service.InteractionPageSize}
	mode := in.Get("mode")
	cursor, hasCursor, err1 := queryInt(in, "cursor")
	through, hasThrough, err2 := queryInt(in, "through")
	after, _, err3 := queryInt(in, "after")
	limit, hasLimit, err4 := queryInt(in, "limit")
	if err1 != nil || err2 != nil || err3 != nil || err4 != nil ||
		(mode != "snapshot" && mode != "delta") || (mode == "delta") != hasCursor {
		apierr.Write(w, r, apierr.Validation("invalid mode or cursor"))
		return
	}
	if hasLimit {
		if limit < 1 || limit > service.InteractionPageSize {
			apierr.Write(w, r, apierr.Validation("limit is out of range"))
			return
		}
		q.Limit = int(limit)
	}
	if hasCursor {
		q.Since = &cursor
	}
	if hasThrough {
		q.Through = &through
	}
	q.After = after

	page, err := h.svc.Page(r.Context(), q)
	if err != nil {
		apierr.Write(w, r, err)
		return
	}
	changes := make([]map[string]any, len(page.Changes))
	for i, c := range page.Changes {
		if c.Deleted {
			changes[i] = map[string]any{"seq": c.Seq, "interaction_id": c.ID, "deleted": true}
			continue
		}
		changes[i] = map[string]any{
			"seq":               c.Seq,
			"interaction_id":    c.ID,
			"epoch":             c.Epoch,
			"format":            c.Format,
			"author":            base64.StdEncoding.EncodeToString(c.Author),
			"author_generation": c.Generation,
			"media_id":          c.MediaID,
			"upload_id":         c.UploadID,
			"payload":           base64.StdEncoding.EncodeToString(c.Payload),
		}
	}
	out := map[string]any{
		"mode":       mode,
		"floor":      page.Floor,
		"through":    page.Through,
		"next":       nil,
		"changes":    changes,
		"notes":      authority.NotesJSON(page.Notes),
		"incomplete": page.Incomplete,
	}
	if page.Next > 0 {
		out["next"] = page.Next
	}
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(out)
}

func queryInt(q url.Values, name string) (int64, bool, error) {
	if !q.Has(name) {
		return 0, false, nil
	}
	n, err := strconv.ParseInt(q.Get(name), 10, 64)
	if err == nil && n < 0 {
		err = strconv.ErrRange
	}
	return n, true, err
}

func readSmallBody(w http.ResponseWriter, r *http.Request, v any) bool {
	dec := json.NewDecoder(http.MaxBytesReader(w, r.Body, interactionBodyLimit))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		apierr.Write(w, r, apierr.Validation("invalid request body").WithCause(err))
		return false
	}
	return true
}
