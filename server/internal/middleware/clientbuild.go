package middleware

import (
	"net/http"
	"strconv"
	"strings"

	"github.com/freytastic/miuchio/internal/apierr"
)

// ClientBuildHeader carries "<platform>/<build>", such as android/2
const ClientBuildHeader = "X-Miuchio-Client"

// The only release that sends no header, on either platform
const headerlessBuild = 1

// MinBuilds is the oldest app build still served per platform, zero turns a
// platform's check off
type MinBuilds struct {
	Android int
	IOS     int
}

// RequireClientBuild must run before authentication, since an old phone that
// got a 401 instead would drop its session
func RequireClientBuild(min MinBuilds) func(http.Handler) http.Handler {
	return func(next http.Handler) http.Handler {
		return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			need, ok := min.allows(r.Header.Get(ClientBuildHeader))
			if !ok {
				apierr.Write(w, r, apierr.UpdateRequired(need))
				return
			}
			next.ServeHTTP(w, r)
		})
	}
}

func (m MinBuilds) allows(header string) (need int, ok bool) {
	platform, raw, _ := strings.Cut(header, "/")
	build, err := strconv.Atoi(raw)
	if err != nil {
		build = headerlessBuild
	}
	switch platform {
	case "android":
		need = m.Android
	case "ios":
		need = m.IOS
	default:
		// Without a platform either minimum applies
		need, build = max(m.Android, m.IOS), headerlessBuild
	}
	return need, build >= need
}
