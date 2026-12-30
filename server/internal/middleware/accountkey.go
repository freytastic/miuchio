package middleware

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"net/http"

	"github.com/google/uuid"
)

// AccountKeys names an account in Redis by an HMAC, so a copy of Redis alone
// cannot say who was commenting. Counters with different names do not match
type AccountKeys struct {
	key []byte
}

func NewAccountKeys(secret []byte) *AccountKeys {
	mac := hmac.New(sha256.New, secret)
	mac.Write([]byte("miuchio-account-limit-key-v1"))
	return &AccountKeys{key: mac.Sum(nil)}
}

func (k *AccountKeys) Ref(name string, ids ...uuid.UUID) string {
	mac := hmac.New(sha256.New, k.key)
	mac.Write([]byte(name))
	for _, id := range ids {
		mac.Write(id[:])
	}
	return "ratelimit:" + name + ":" + hex.EncodeToString(mac.Sum(nil))
}

// For returns a RateLimiter key function
func (k *AccountKeys) For(name string) func(*http.Request) string {
	return func(r *http.Request) string {
		userID, ok := GetUserID(r.Context())
		if !ok {
			return ""
		}
		return k.Ref(name, userID)
	}
}
