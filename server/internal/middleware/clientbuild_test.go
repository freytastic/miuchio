package middleware

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestRequireClientBuild(t *testing.T) {
	cases := []struct {
		name   string
		min    MinBuilds
		header string
		want   int
	}{
		{"off serves the headerless release", MinBuilds{}, "", http.StatusOK},
		{"off serves a garbled header", MinBuilds{}, "android/x", http.StatusOK},
		{"headerless release refused", MinBuilds{Android: 2, IOS: 2}, "", http.StatusUpgradeRequired},
		{"one platform set still refuses headerless", MinBuilds{Android: 2}, "", http.StatusUpgradeRequired},
		{"old build refused", MinBuilds{Android: 3}, "android/2", http.StatusUpgradeRequired},
		{"exact minimum served", MinBuilds{Android: 3}, "android/3", http.StatusOK},
		{"newer build served", MinBuilds{IOS: 3}, "ios/10", http.StatusOK},
		{"platforms are separate", MinBuilds{Android: 3}, "ios/2", http.StatusOK},
		{"garbled build refused", MinBuilds{IOS: 2}, "ios/", http.StatusUpgradeRequired},
		{"unknown platform cannot claim a build", MinBuilds{IOS: 2}, "web/99", http.StatusUpgradeRequired},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			h := RequireClientBuild(c.min)(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {}))
			req := httptest.NewRequest(http.MethodGet, "/", nil)
			if c.header != "" {
				req.Header.Set(ClientBuildHeader, c.header)
			}
			rr := httptest.NewRecorder()
			h.ServeHTTP(rr, req)
			if rr.Code != c.want {
				t.Fatalf("got %d, want %d", rr.Code, c.want)
			}
			if c.want != http.StatusOK && !strings.Contains(rr.Body.String(), `"code":"E_UPDATE_REQUIRED"`) {
				t.Errorf("body %s", rr.Body.String())
			}
		})
	}
}
