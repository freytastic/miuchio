package middleware

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

// MockSessionStore is solely for testing
type MockSessionStore struct {
	GetByTokenFunc func(ctx context.Context, token string) (*model.Session, error)
}

// GetByToken implements the SessionStore interface for the mock
func (m *MockSessionStore) GetByToken(ctx context.Context, token string) (*model.Session, error) {
	return m.GetByTokenFunc(ctx, token)
}

func TestAuthMiddleware_Authenticate(t *testing.T) {
	userID := uuid.New()

	// define all the test scenarios
	tests := []struct {
		name           string
		authHeader     string
		mockFunc       func(ctx context.Context, token string) (*model.Session, error)
		expectedStatus int
	}{
		{
			name:       "Success - Valid Token",
			authHeader: "Bearer valid-token",
			mockFunc: func(ctx context.Context, token string) (*model.Session, error) {
				return &model.Session{
					UserID:    userID,
					ExpiresAt: time.Now().Add(1 * time.Hour),
				}, nil
			},
			expectedStatus: http.StatusOK,
		},
		{
			name:           "Failure - Missing Header",
			authHeader:     "",
			expectedStatus: http.StatusUnauthorized,
		},
		{
			name:           "Failure - Invalid Format",
			authHeader:     "Token my-token", // missing "Bearer"
			expectedStatus: http.StatusUnauthorized,
		},
		{
			name:       "Failure - Token Not Found",
			authHeader: "Bearer ghost-token",
			mockFunc: func(ctx context.Context, token string) (*model.Session, error) {
				return nil, errors.New("not found")
			},
			expectedStatus: http.StatusUnauthorized,
		},
		{
			name:       "Failure - Token Expired",
			authHeader: "Bearer old-token",
			mockFunc: func(ctx context.Context, token string) (*model.Session, error) {
				return &model.Session{
					UserID:    userID,
					ExpiresAt: time.Now().Add(-1 * time.Hour), // 1h ago
				}, nil
			},
			expectedStatus: http.StatusUnauthorized,
		},
	}

	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {

			mockRepo := &MockSessionStore{GetByTokenFunc: tt.mockFunc}
			middleware := NewAuthMiddleware(mockRepo)

			// dummy handler
			handler := middleware.Authenticate(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				// middleware passed
				w.WriteHeader(http.StatusOK)

				// check if UserID was correctly injected into context
				gotID, ok := GetUserID(r.Context())
				if !ok || gotID != userID {
					t.Errorf("Authenticate() context did not have expected UserID")
				}
			}))

			// HTTP request
			req := httptest.NewRequest(http.MethodGet, "/any-path", nil)
			if tt.authHeader != "" {
				req.Header.Set("Authorization", tt.authHeader)
			}

			// "Recorder" to capture the response
			rr := httptest.NewRecorder()

			handler.ServeHTTP(rr, req)

			if rr.Code != tt.expectedStatus {
				t.Errorf("expected status %d, got %d", tt.expectedStatus, rr.Code)
			}
		})
	}
}

// The code, not just the status, is what tells the phone to clear itself
func TestAuthMiddleware_MovedSessionSaysSo(t *testing.T) {
	store := &MockSessionStore{GetByTokenFunc: func(context.Context, string) (*model.Session, error) {
		return nil, repository.ErrSessionMoved
	}}
	handler := NewAuthMiddleware(store).Authenticate(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		t.Error("a moved session must not reach the handler")
	}))
	req := httptest.NewRequest(http.MethodGet, "/any-path", nil)
	req.Header.Set("Authorization", "Bearer moved-token")
	rr := httptest.NewRecorder()
	handler.ServeHTTP(rr, req)

	if rr.Code != http.StatusUnauthorized || !strings.Contains(rr.Body.String(), "E_SESSION_MOVED") {
		t.Errorf("got %d %s, want 401 E_SESSION_MOVED", rr.Code, rr.Body.String())
	}
}
