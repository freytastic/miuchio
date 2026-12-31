package push

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func serviceAccount(t *testing.T, tokenURI string) string {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	if err != nil {
		t.Fatal(err)
	}
	der, err := x509.MarshalPKCS8PrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	raw, _ := json.Marshal(map[string]string{
		"type": "service_account", "project_id": "demo", "client_email": "push@demo.example",
		"private_key_id": "k1", "token_uri": tokenURI,
		"private_key": string(pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})),
	})
	return string(raw)
}

func TestFCM_Send(t *testing.T) {
	var body, auth, path, reply string
	logins, status := 0, http.StatusOK
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/token" {
			logins++
			w.Header().Set("Content-Type", "application/json")
			_, _ = io.WriteString(w, `{"access_token":"granted","token_type":"Bearer","expires_in":3600}`)
			return
		}
		raw, _ := io.ReadAll(r.Body)
		body, auth, path = string(raw), r.Header.Get("Authorization"), r.URL.Path
		w.WriteHeader(status)
		_, _ = io.WriteString(w, reply)
	}))
	defer srv.Close()

	account := serviceAccount(t, srv.URL+"/token")
	f, err := NewFCM(base64.StdEncoding.EncodeToString([]byte(account)) + "\n")
	if err != nil {
		t.Fatal(err)
	}
	f.url = strings.Replace(f.url, fcmEndpoint, srv.URL, 1)

	// Exact, since anything added here is something Google learns
	for kind, want := range map[Kind]string{
		NewPhoto:     `{"message":{"fid":"addr","data":{"type":"photo"},"android":{"priority":"HIGH","ttl":"86400s","collapse_key":"photos"}}}`,
		AddedToAlbum: `{"message":{"fid":"addr","data":{"type":"added"},"android":{"priority":"HIGH","ttl":"86400s"}}}`,
	} {
		if err := f.Send(context.Background(), "addr", kind); err != nil {
			t.Fatal(err)
		}
		if body != want {
			t.Errorf("%s sent %s\nwant %s", kind, body, want)
		}
	}
	if auth != "Bearer granted" || path != "/v1/projects/demo/messages:send" || logins != 1 {
		t.Fatalf("auth %q path %q logins %d", auth, path, logins)
	}

	const fcmType = `"@type":"type.googleapis.com/google.firebase.fcm.v1.FcmError"`
	for name, c := range map[string]struct {
		status int
		reply  string
		gone   bool
	}{
		"uninstalled":   {404, `{"error":{"status":"NOT_FOUND","details":[{` + fcmType + `,"errorCode":"UNREGISTERED"}]}}`, true},
		"garbage":       {400, `{"error":{"status":"INVALID_ARGUMENT","details":[{` + fcmType + `,"errorCode":"INVALID_ARGUMENT"},{"fieldViolations":[{"field":"message.fid"}]}]}}`, true},
		"our mistake":   {400, `{"error":{"status":"INVALID_ARGUMENT","details":[{"fieldViolations":[{"field":"message.android.ttl"}]}]}}`, false},
		"wrong project": {404, `{"error":{"status":"NOT_FOUND"}}`, false},
		"other sender":  {403, `{"error":{"status":"PERMISSION_DENIED","details":[{` + fcmType + `,"errorCode":"SENDER_ID_MISMATCH"}]}}`, false},
		"outage":        {503, `<html>`, false},
	} {
		status, reply = c.status, c.reply
		err := f.Send(context.Background(), "addr", NewPhoto)
		if err == nil || errors.Is(err, ErrAddressGone) != c.gone {
			t.Errorf("%s: %v, want gone %v", name, err, c.gone)
		}
	}
}

func TestNewFCM_RefusesWithoutQuotingTheKey(t *testing.T) {
	good := serviceAccount(t, "https://example.com/token")
	for name, raw := range map[string]string{
		"not base64":  "secret-value!",
		"other json":  `{"project_info":{"project_id":"secret-value"}}`,
		"cut short":   good[:len(good)/2],
		"damaged key": strings.Replace(good, "MII", "AII", 1),
	} {
		_, err := NewFCM(raw)
		if err == nil {
			t.Errorf("%s was accepted", name)
		} else if strings.Contains(err.Error(), "secret-value") || strings.Contains(err.Error(), "MII") {
			t.Errorf("%s: error quotes the key: %v", name, err)
		}
	}
}
