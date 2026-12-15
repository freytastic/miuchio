package handler

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/ws"
	"github.com/google/uuid"
)

// mockTickets is a test double for ws.Tickets
type mockTickets struct {
	issueFunc   func(ctx context.Context, userID uuid.UUID) (string, time.Time, error)
	consumeFunc func(ctx context.Context, ticket string) (uuid.UUID, bool)
}

func (m *mockTickets) Issue(ctx context.Context, userID, _ uuid.UUID) (string, time.Time, error) {
	return m.issueFunc(ctx, userID)
}
func (m *mockTickets) Consume(ctx context.Context, ticket string) (uuid.UUID, uuid.UUID, bool) {
	id, ok := m.consumeFunc(ctx, ticket)
	return id, uuid.New(), ok
}

func newTestWSHandler() *WSHandler {
	consumed := map[string]bool{}
	return NewWSHandler(ws.NewHub(), &mockTickets{
		issueFunc: func(_ context.Context, _ uuid.UUID) (string, time.Time, error) {
			return "valid-ticket", time.Now().Add(60 * time.Second), nil
		},
		consumeFunc: func(_ context.Context, ticket string) (uuid.UUID, bool) {
			if ticket == "valid-ticket" && !consumed[ticket] {
				consumed[ticket] = true
				return uuid.New(), true
			}
			return uuid.Nil, false
		},
	}, liveSessions{})
}

type liveSessions struct{}

func (liveSessions) Live(context.Context, uuid.UUID, uuid.UUID) (bool, error) { return true, nil }

func withUserCtx(r *http.Request, userID uuid.UUID) *http.Request {
	ctx := context.WithValue(r.Context(), middleware.UserIDKey, userID)
	ctx = context.WithValue(ctx, middleware.SessionIDKey, uuid.New())
	return r.WithContext(ctx)
}

func TestServeWS_MissingTicket_Returns401(t *testing.T) {
	h := newTestWSHandler()
	w := httptest.NewRecorder()
	h.ServeWS(w, httptest.NewRequest(http.MethodGet, "/api/v1/ws", nil))
	if w.Code != http.StatusUnauthorized {
		t.Errorf("got %d, want 401", w.Code)
	}
}

func TestServeWS_InvalidTicket_Returns401(t *testing.T) {
	h := newTestWSHandler()
	w := httptest.NewRecorder()
	h.ServeWS(w, httptest.NewRequest(http.MethodGet, "/api/v1/ws?ticket=bogus", nil))
	if w.Code != http.StatusUnauthorized {
		t.Errorf("got %d, want 401", w.Code)
	}
}

func TestIssueTicket_NoAuth_Returns401(t *testing.T) {
	h := newTestWSHandler()
	w := httptest.NewRecorder()
	h.IssueTicket(w, httptest.NewRequest(http.MethodPost, "/api/v1/ws-ticket", nil))
	if w.Code != http.StatusUnauthorized {
		t.Errorf("got %d, want 401", w.Code)
	}
}

func TestIssueTicket_AuthedUser_Returns200WithTicketField(t *testing.T) {
	h := newTestWSHandler()
	w := httptest.NewRecorder()
	r := withUserCtx(httptest.NewRequest(http.MethodPost, "/api/v1/ws-ticket", nil), uuid.New())
	h.IssueTicket(w, r)
	if w.Code != http.StatusOK {
		t.Fatalf("got %d, want 200", w.Code)
	}
	var body map[string]any
	if err := json.NewDecoder(w.Body).Decode(&body); err != nil {
		t.Fatalf("decode response: %v", err)
	}
	if body["ticket"] == nil {
		t.Error("response missing ticket field")
	}
	if body["expires_at"] == nil {
		t.Error("response missing expires_at field")
	}
}

func TestServeWS_ConsumedTicket_Returns401OnSecondUse(t *testing.T) {
	h := newTestWSHandler()

	// First call: valid-ticket is consumed but websocket.Accept fails
	// (httptest.Recorder can't upgrade), thats fine:  ticket is already consumed
	w1 := httptest.NewRecorder()
	h.ServeWS(w1, httptest.NewRequest(http.MethodGet, "/api/v1/ws?ticket=valid-ticket", nil))
	// First call may succeed (consumed) or fail at WS upgrade (101/other),
	// but the ticket is now consumed regardless

	// Second call with the same ticket must always be 401
	w2 := httptest.NewRecorder()
	h.ServeWS(w2, httptest.NewRequest(http.MethodGet, "/api/v1/ws?ticket=valid-ticket", nil))
	if w2.Code != http.StatusUnauthorized {
		t.Errorf("second use: got %d, want 401", w2.Code)
	}
}

type endsAfterFirstCheck struct{ checks atomic.Int32 }

func (s *endsAfterFirstCheck) Live(context.Context, uuid.UUID, uuid.UUID) (bool, error) {
	return s.checks.Add(1) == 1, nil
}

// A restore elsewhere can end the session between the first check and
// Register, the socket must still close
func TestServeWS_SessionEndedBeforeRegisterClosesSocket(t *testing.T) {
	sessions := &endsAfterFirstCheck{}
	h := NewWSHandler(ws.NewHub(), &mockTickets{
		consumeFunc: func(context.Context, string) (uuid.UUID, bool) { return uuid.New(), true },
	}, sessions)
	srv := httptest.NewServer(http.HandlerFunc(h.ServeWS))
	defer srv.Close()

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(srv.URL, "http")+"?ticket=t", nil)
	if err != nil {
		t.Fatalf("dial: %v", err)
	}
	defer c.CloseNow()
	_, _, err = c.Read(ctx)
	if websocket.CloseStatus(err) != websocket.StatusPolicyViolation {
		t.Fatalf("read = %v, want a policy violation close", err)
	}
	if got := sessions.checks.Load(); got != 2 {
		t.Fatalf("session checked %d times, want 2", got)
	}
}
