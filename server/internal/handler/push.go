package handler

import (
	"net/http"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
)

const (
	MaxPushRegistrations    = 30
	PushRegistrationsWindow = time.Minute
)

type PushHandler struct {
	svc *service.PushService
}

func NewPushHandler(svc *service.PushService) *PushHandler {
	return &PushHandler{svc: svc}
}

// Register handles PUT /users/me/push-registration
func (h *PushHandler) Register(w http.ResponseWriter, r *http.Request) {
	_, sessionID, ok := sessionCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		Platform string      `json:"platform"`
		Address  string      `json:"address"`
		Types    []push.Type `json:"types"`
	}
	if !readSmallBody(w, r, &req) {
		return
	}
	if err := h.svc.Register(r.Context(), repository.PushRegistration{
		SessionID: sessionID, Platform: req.Platform, Address: req.Address, Types: req.Types,
	}); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}

// Unregister handles DELETE /users/me/push-registration
func (h *PushHandler) Unregister(w http.ResponseWriter, r *http.Request) {
	_, sessionID, ok := sessionCaller(w, r)
	if !ok {
		return
	}
	if err := h.svc.Unregister(r.Context(), sessionID); err != nil {
		apierr.Write(w, r, err)
		return
	}
	w.WriteHeader(http.StatusNoContent)
}
