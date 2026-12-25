package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/freytastic/miuchio/internal/config"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/gorilla/mux"
)

// Every route a shipped app may call. Store builds keep calling them until
// they update, so dropping one breaks phones already in people's hands
var shippedRoutes = []struct{ method, template string }{
	{http.MethodGet, "/api/v1/client-check"},
	{http.MethodPost, "/api/v1/auth/otp/request"},
	{http.MethodPost, "/api/v1/auth/otp/verify"},
	{http.MethodPost, "/api/v1/auth/otp/refresh"},
	{http.MethodGet, "/api/v1/invite/{code}"},
	{http.MethodGet, "/api/v1/account-deletions/{receipt}"},
	{http.MethodPost, "/api/v1/account-deletions/{receipt}/abandon"},
	{http.MethodPost, "/api/v1/web-deletion/code"},
	{http.MethodPost, "/api/v1/web-deletion/review"},
	{http.MethodPost, "/api/v1/web-deletion/confirm"},
	{http.MethodPost, "/api/v1/web-deletion/settle"},
	{http.MethodGet, "/api/v1/ws"},
	{http.MethodPost, "/api/v1/ws-ticket"},
	{http.MethodGet, "/api/v1/users/me"},
	{http.MethodPut, "/api/v1/users/me/preferences"},
	{http.MethodGet, "/api/v1/users/me/storage"},
	{http.MethodGet, "/api/v1/users/me/deletion"},
	{http.MethodPost, "/api/v1/users/me/deletion"},
	{http.MethodGet, "/api/v1/users/me/backup"},
	{http.MethodPut, "/api/v1/users/me/backup"},
	{http.MethodDelete, "/api/v1/users/me/backup"},
	{http.MethodPost, "/api/v1/users/me/backup/restored"},
	{http.MethodPut, "/api/v1/users/me/keys"},
	{http.MethodGet, "/api/v1/users/me/keys"},
	{http.MethodPost, "/api/v1/users/me/spk"},
	{http.MethodPost, "/api/v1/users/me/opks"},
	{http.MethodGet, "/api/v1/users/me/opks/count"},
	{http.MethodGet, "/api/v1/users/{id}/prekey-bundle"},
	{http.MethodGet, "/api/v1/users/by-handle/{handle}/prekey-bundle"},
	{http.MethodGet, "/api/v1/blocks"},
	{http.MethodDelete, "/api/v1/blocks/{bid}"},
	{http.MethodGet, "/api/v1/album-handovers/{operation_id}"},
	{http.MethodPost, "/api/v1/albums"},
	{http.MethodGet, "/api/v1/albums"},
	{http.MethodPost, "/api/v1/invite/{code}/join"},
	{http.MethodGet, "/api/v1/albums/{id}"},
	{http.MethodPatch, "/api/v1/albums/{id}"},
	{http.MethodDelete, "/api/v1/albums/{id}"},
	{http.MethodGet, "/api/v1/albums/{id}/members"},
	{http.MethodPost, "/api/v1/albums/{id}/handover"},
	{http.MethodPut, "/api/v1/albums/{id}/members/me/profile-ct"},
	{http.MethodPost, "/api/v1/albums/{id}/members/me/avatar/upload-url"},
	{http.MethodPost, "/api/v1/albums/{id}/members/me/avatar/confirm"},
	{http.MethodDelete, "/api/v1/albums/{id}/members/me/avatar"},
	{http.MethodPost, "/api/v1/albums/{id}/avatars/{aid}/download-url"},
	{http.MethodPut, "/api/v1/albums/{id}/cover"},
	{http.MethodPost, "/api/v1/albums/{id}/cover/upload-url"},
	{http.MethodPost, "/api/v1/albums/{id}/cover/confirm"},
	{http.MethodPost, "/api/v1/albums/{id}/covers/{cid}/download-url"},
	{http.MethodDelete, "/api/v1/albums/{id}/members/{token}"},
	{http.MethodGet, "/api/v1/albums/{id}/members/{token}/prekey-bundle"},
	{http.MethodPost, "/api/v1/albums/{id}/invites/existing-user"},
	{http.MethodPost, "/api/v1/albums/{id}/joins"},
	{http.MethodPost, "/api/v1/albums/{id}/invite"},
	{http.MethodPost, "/api/v1/albums/{id}/invite-blob"},
	{http.MethodGet, "/api/v1/albums/{id}/invite-blob"},
	{http.MethodPost, "/api/v1/albums/{id}/media/upload-url"},
	{http.MethodPost, "/api/v1/albums/{id}/media/confirm"},
	{http.MethodGet, "/api/v1/albums/{id}/media"},
	{http.MethodPost, "/api/v1/albums/{id}/media/{mid}/download-url"},
	{http.MethodDelete, "/api/v1/albums/{id}/media/{mid}/pending"},
	{http.MethodDelete, "/api/v1/albums/{id}/media/{mid}"},
	{http.MethodPost, "/api/v1/albums/{id}/media/{mid}/removal-request"},
	{http.MethodDelete, "/api/v1/albums/{id}/media/{mid}/removal-request"},
	{http.MethodPost, "/api/v1/albums/{id}/blocks"},
	{http.MethodPost, "/api/v1/albums/{id}/epoch"},
	{http.MethodGet, "/api/v1/albums/{id}/epoch"},
	{http.MethodGet, "/api/v1/albums/{id}/epoch/{n}/wrap"},
	{http.MethodGet, "/api/v1/albums/{id}/notes"},
	{http.MethodGet, "/api/v1/albums/{id}/handovers"},
	{http.MethodGet, "/health"},
}

// Stands in for each path variable, shaped like the real values
var sampleVars = strings.NewReplacer(
	"{id}", "3f6d2a7e-1c4b-4e8a-9d2f-0b5c7e9a1d34",
	"{aid}", "8a1c3e5f-7b9d-4f2a-8c6e-1d3f5a7b9c2e",
	"{cid}", "2b4d6f8a-0c2e-4a6c-8e0a-2c4e6a8c0e2a",
	"{mid}", "5e7a9c1e-3a5c-4e7a-9c1e-3a5c7e9a1c3e",
	"{bid}", "9d1f3b5d-7f9b-4d1f-8b5d-7f9b1d3f5b7d",
	"{operation_id}", "6c8e0a2c-4e6a-4c8e-8a2c-4e6a8c0e2a4c",
	"{token}", "dG9rZW4",
	"{code}", "invitecode",
	"{receipt}", "cmVjZWlwdA",
	"{handle}", "K7F29QXM",
	"{n}", "3",
)

func TestRouterMatchesShippedRoutes(t *testing.T) {
	pass := func(next http.Handler) http.Handler { return next }
	r := newRouter(&config.Config{}, routes{
		authenticate:  pass,
		requireMember: pass,
		limits:        middleware.NewRateLimiter(nil),
	})
	for _, want := range shippedRoutes {
		req := httptest.NewRequest(want.method, sampleVars.Replace(want.template), nil)
		var m mux.RouteMatch
		if !r.Match(req, &m) || m.MatchErr != nil {
			t.Errorf("%s %s is not routed", want.method, want.template)
			continue
		}
		if got, _ := m.Route.GetPathTemplate(); got != want.template {
			t.Errorf("%s %s routed to %s", want.method, want.template, got)
		}
	}
}

// Reachable without a session. Every other route must authenticate, and every
// route of one album must also check membership
var publicRoutes = map[string]bool{
	"GET /api/v1/client-check":                         true,
	"POST /api/v1/auth/otp/request":                    true,
	"POST /api/v1/auth/otp/verify":                     true,
	"POST /api/v1/auth/otp/refresh":                    true,
	"GET /api/v1/invite/{code}":                        true,
	"GET /api/v1/account-deletions/{receipt}":          true,
	"POST /api/v1/account-deletions/{receipt}/abandon": true,
	"POST /api/v1/web-deletion/code":                   true,
	"POST /api/v1/web-deletion/review":                 true,
	"POST /api/v1/web-deletion/confirm":                true,
	"POST /api/v1/web-deletion/settle":                 true,
	"GET /api/v1/ws":                                   true,
	"GET /health":                                      true,
}

func TestRouterGuardsShippedRoutes(t *testing.T) {
	var ran []string
	record := func(name string, proceed bool) mux.MiddlewareFunc {
		return func(next http.Handler) http.Handler {
			return http.HandlerFunc(func(w http.ResponseWriter, req *http.Request) {
				ran = append(ran, name)
				if proceed {
					next.ServeHTTP(w, req)
					return
				}
				w.WriteHeader(http.StatusTeapot)
			})
		}
	}
	// Membership stops the request, so only auth-only routes reach a handler
	r := newRouter(&config.Config{}, routes{
		authenticate:  record("auth", true),
		requireMember: record("member", false),
		limits:        middleware.NewRateLimiter(nil),
	})
	serve := func(req *http.Request) {
		// Handlers are nil here and the run ends at the first one reached
		defer func() { _ = recover() }()
		r.ServeHTTP(httptest.NewRecorder(), req)
	}

	for _, rt := range shippedRoutes {
		key := rt.method + " " + rt.template
		ran = nil
		serve(httptest.NewRequest(rt.method, sampleVars.Replace(rt.template), nil))
		want := "auth"
		switch {
		case publicRoutes[key]:
			want = ""
		case strings.HasPrefix(rt.template, "/api/v1/albums/{id}"):
			want = "auth member"
		}
		if got := strings.Join(ran, " "); got != want {
			t.Errorf("%s ran %q, want %q", key, got, want)
		}
	}
	for key := range publicRoutes {
		found := false
		for _, rt := range shippedRoutes {
			found = found || rt.method+" "+rt.template == key
		}
		if !found {
			t.Errorf("public route %s is not shipped", key)
		}
	}
}

// The website and in-flight deletions must keep working for people whose app
// is refused, and a websocket already proved its build to get a ticket
func TestRouterRefusesOldBuilds(t *testing.T) {
	open := map[string]bool{
		"GET /api/v1/account-deletions/{receipt}":          true,
		"POST /api/v1/account-deletions/{receipt}/abandon": true,
		"POST /api/v1/web-deletion/code":                   true,
		"POST /api/v1/web-deletion/review":                 true,
		"POST /api/v1/web-deletion/confirm":                true,
		"POST /api/v1/web-deletion/settle":                 true,
		"GET /api/v1/ws":                                   true,
		"GET /health":                                      true,
	}
	stop := func(http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusUnauthorized) })
	}
	r := newRouter(&config.Config{MinAndroidBuild: 2, MinIOSBuild: 2}, routes{
		authenticate:  stop,
		requireMember: stop,
		limits:        middleware.NewRateLimiter(nil),
	})
	for _, rt := range shippedRoutes {
		rr := httptest.NewRecorder()
		func() {
			defer func() { _ = recover() }()
			r.ServeHTTP(rr, httptest.NewRequest(rt.method, sampleVars.Replace(rt.template), nil))
		}()
		key := rt.method + " " + rt.template
		if refused := rr.Code == http.StatusUpgradeRequired; refused == open[key] {
			t.Errorf("%s: refused %v, want %v", key, refused, !open[key])
		}
	}
}
