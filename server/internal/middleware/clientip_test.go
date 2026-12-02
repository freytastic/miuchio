package middleware

import (
	"net/http/httptest"
	"strings"
	"testing"
)

var testIPSecret = []byte("0123456789abcdef0123456789abcdef")

func keyFor(k *IPKeys, remote, header string) string {
	r := httptest.NewRequest("POST", "/", nil)
	r.RemoteAddr = remote
	if header != "" {
		r.Header.Set("X-Real-IP", header)
	}
	return k.For("code-email")(r)
}

func TestIPKeys_HeaderIsTheClientNotTheProxy(t *testing.T) {
	k := NewIPKeys(testIPSecret, "X-Real-IP")
	a := keyFor(k, "10.0.0.1:443", "203.0.113.7")
	b := keyFor(k, "10.0.0.1:443", "198.51.100.9")
	if a == b {
		t.Fatal("two clients behind one proxy share a key")
	}
	if a != keyFor(k, "10.0.0.2:443", "203.0.113.7") {
		t.Fatal("the proxy's own address changed the key")
	}
}

func TestIPKeys_ListInSingleValueHeaderIsUnreadable(t *testing.T) {
	k := NewIPKeys(testIPSecret, "X-Real-IP")
	spoofed := keyFor(k, "10.0.0.1:443", "1.2.3.4, 203.0.113.7")
	if spoofed == keyFor(k, "10.0.0.1:443", "1.2.3.4") {
		t.Fatal("a client written list entry was trusted as the address")
	}
	if spoofed != keyFor(k, "10.0.0.1:443", "") {
		t.Fatal("an unreadable header must fall into the shared unknown bucket")
	}
}

func TestIPKeys_NoHeaderReadsTheConnection(t *testing.T) {
	k := NewIPKeys(testIPSecret, "")
	if keyFor(k, "203.0.113.7:1000", "1.2.3.4") != keyFor(k, "203.0.113.7:2000", "") {
		t.Fatal("a header was read while none is trusted")
	}
}

func TestIPKeys_IPv6CountsTheSlash64(t *testing.T) {
	k := NewIPKeys(testIPSecret, "X-Real-IP")
	same := keyFor(k, "", "2001:db8:1:2::1")
	if same != keyFor(k, "", "2001:db8:1:2:ffff::9") {
		t.Fatal("two addresses in one /64 got different keys")
	}
	if same == keyFor(k, "", "2001:db8:1:3::1") {
		t.Fatal("different /64 networks share a key")
	}
	if keyFor(k, "", "::ffff:203.0.113.7") != keyFor(k, "", "203.0.113.7") {
		t.Fatal("an IPv4 mapped address is counted apart from the IPv4 one")
	}
}

func TestIPKeys_KeyHoldsNoAddress(t *testing.T) {
	k := NewIPKeys(testIPSecret, "X-Real-IP")
	if key := keyFor(k, "", "203.0.113.7"); strings.Contains(key, "203.0.113") {
		t.Fatalf("key %q contains the address", key)
	}
}
