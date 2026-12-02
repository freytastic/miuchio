package middleware

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"log/slog"
	"net/http"
	"net/netip"
	"strings"
	"sync"
)

// IPKeys turns a request into a rate limit key per client network, as an HMAC
// so Redis never holds an address
type IPKeys struct {
	key        []byte
	header     string
	warnUnread sync.Once
}

// header names a proxy header holding exactly one client address, never a
// list, and empty reads the connection's own address
func NewIPKeys(secret []byte, header string) *IPKeys {
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte("miuchio-ip-limit-key-v1"))
	return &IPKeys{key: mac.Sum(nil), header: header}
}

func (k *IPKeys) clientIP(r *http.Request) (netip.Addr, bool) {
	if k.header == "" {
		if ap, err := netip.ParseAddrPort(r.RemoteAddr); err == nil {
			return ap.Addr().Unmap(), true
		}
		return netip.Addr{}, false
	}
	addr, err := netip.ParseAddr(strings.TrimSpace(r.Header.Get(k.header)))
	if err != nil {
		return netip.Addr{}, false
	}
	return addr.Unmap(), true
}

// One phone usually holds a whole IPv6 /64, so the limit counts the /64
func network(addr netip.Addr) string {
	if addr.Is4() {
		return addr.String()
	}
	p, err := addr.WithZone("").Prefix(64)
	if err != nil {
		return "unknown"
	}
	return p.String()
}

// For returns a RateLimiter key function where routes given the same name share
// one count and every unreadable address shares a single bucket
func (k *IPKeys) For(name string) func(*http.Request) string {
	return func(r *http.Request) string {
		net := "unknown"
		if addr, ok := k.clientIP(r); ok {
			net = network(addr)
		} else {
			k.warnUnread.Do(func() {
				slog.Warn("ratelimit: client address unreadable, check TRUSTED_PROXY_HEADER", "header", k.header)
			})
		}
		mac := hmac.New(sha256.New, k.key)
		mac.Write([]byte(net))
		return "ratelimit:ip:" + name + ":" + hex.EncodeToString(mac.Sum(nil))
	}
}
