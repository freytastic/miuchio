package middleware

import (
	"strings"
	"testing"

	"github.com/google/uuid"
)

func TestAccountKeys_NameNobodyAndDoNotMatch(t *testing.T) {
	k := NewAccountKeys(testIPSecret)
	user := uuid.New()
	a := k.Ref("interaction-attempts", user)
	if a != k.Ref("interaction-attempts", user) {
		t.Fatal("the key of one account moved")
	}
	if strings.Contains(a, user.String()) {
		t.Fatalf("%q names the account", a)
	}
	digest := a[strings.LastIndex(a, ":")+1:]
	if strings.HasSuffix(k.Ref("interaction-deletes", user), digest) {
		t.Fatal("two counters can be matched to one account")
	}
	album := uuid.New()
	perAlbum := k.Ref("interactions-day", user, album)
	if perAlbum == k.Ref("interactions-day", user, uuid.New()) || strings.Contains(perAlbum, album.String()) {
		t.Fatalf("%q must differ per album without naming it", perAlbum)
	}
	if a == k.Ref("interaction-attempts", uuid.New()) {
		t.Fatal("two accounts share a counter")
	}
}
