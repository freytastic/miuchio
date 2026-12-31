package handler

import (
	"context"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"reflect"
	"strings"
	"testing"

	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/google/uuid"
	"github.com/gorilla/mux"
)

type alertLog []push.Event

func (l *alertLog) Alert(e push.Event) { *l = append(*l, e) }

func (l alertLog) want(t *testing.T, name string, want ...push.Event) {
	t.Helper()
	if !reflect.DeepEqual([]push.Event(l), want) {
		t.Errorf("%s: alerts %+v\nwant %+v", name, l, want)
	}
}

func alertRouter(store *mockAlbumStore, alerts *alertLog) http.Handler {
	h := NewAlbumHandler(service.NewAlbumService(store), nil, nil)
	h.SetAlerts(alerts)
	r := mux.NewRouter()
	scoped := r.PathPrefix("/api/v1/albums/{id}").Subrouter()
	scoped.Use(middleware.RequireMember(store, "id"))
	scoped.HandleFunc("/members/{token}", h.RemoveAlbumMember).Methods(http.MethodDelete)
	scoped.HandleFunc("/handover", h.Handover).Methods(http.MethodPost)
	return r
}

func TestAlerts_LeavingAndRemoving(t *testing.T) {
	album := uuid.New()
	caller, target := []byte("callercallercallercallercaller32"), []byte("targettargettargettargettarget32")
	already := false
	store := &mockAlbumStore{
		lookupMemberFn: func(context.Context, uuid.UUID, uuid.UUID) ([]byte, string, error) { return caller, "admin", nil },
		revokeTxFn:     func(context.Context, uuid.UUID, []byte, []byte) (string, bool, error) { return "member", already, nil },
	}
	remove := func(token []byte) alertLog {
		var alerts alertLog
		rec := doDelete(alertRouter(store, &alerts), album, base64.RawURLEncoding.EncodeToString(token))
		if rec.Code != http.StatusNoContent {
			t.Fatalf("status = %d", rec.Code)
		}
		return alerts
	}
	others := push.Event{Kind: push.MembersChanged, AlbumID: album, Except: caller}
	remove(target).want(t, "removed", push.Event{Kind: push.RemovedFromAlbum, AlbumID: album, To: target}, others)
	remove(caller).want(t, "left", others)
	already = true
	if got := remove(target); got != nil {
		t.Errorf("repeated removal alerted %+v", got)
	}
}

func TestAlerts_Handover(t *testing.T) {
	album := uuid.New()
	caller, next := make([]byte, 32), []byte("nextnextnextnextnextnextnextnext")
	owner := push.Event{Kind: push.BecameOwner, AlbumID: album, To: next}
	for name, c := range map[string]struct {
		mode      byte
		committed bool
		want      []push.Event
	}{
		"stay":   {authority.ModeStay, true, []push.Event{owner}},
		"leave":  {authority.ModeLeave, true, []push.Event{owner, {Kind: push.MembersChanged, AlbumID: album, Except: next}}},
		"replay": {authority.ModeLeave, false, nil},
	} {
		store := &mockAlbumStore{
			lookupMemberFn: func(context.Context, uuid.UUID, uuid.UUID) ([]byte, string, error) { return caller, "admin", nil },
			handover:       repository.HandoverResult{Mode: c.mode, OldToken: caller, NewToken: next, Committed: c.committed},
		}
		body := `{"new_admin_token":"` + base64.StdEncoding.EncodeToString(next) + `","term":1,"mode":1,"sig":"` +
			base64.StdEncoding.EncodeToString(make([]byte, 64)) + `","operation_id":"` + uuid.NewString() + `"}`
		req := httptest.NewRequest(http.MethodPost, "/api/v1/albums/"+album.String()+"/handover", strings.NewReader(body))
		req = req.WithContext(context.WithValue(req.Context(), middleware.UserIDKey, uuid.New()))
		var alerts alertLog
		rec := httptest.NewRecorder()
		alertRouter(store, &alerts).ServeHTTP(rec, req)
		if rec.Code != http.StatusOK {
			t.Fatalf("%s: status = %d: %s", name, rec.Code, rec.Body)
		}
		alerts.want(t, name, c.want...)
	}
}
