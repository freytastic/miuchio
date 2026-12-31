package push

import (
	"bytes"
	"context"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"time"

	"golang.org/x/oauth2"
	"golang.org/x/oauth2/jwt"
)

const (
	fcmEndpoint = "https://fcm.googleapis.com"
	fcmScope    = "https://www.googleapis.com/auth/firebase.messaging"
	// An alert a phone could not get for a day is no longer news
	fcmTTL         = "86400s"
	providerWait   = 10 * time.Second
	maxFCMResponse = 64 << 10
)

// FCM sends to Android phones through Firebase
type FCM struct {
	url    string
	client *http.Client
}

// NewFCM takes a Firebase service account key file, as it is or in base64
func NewFCM(credentials string) (*FCM, error) {
	raw := bytes.TrimSpace([]byte(credentials))
	if !bytes.HasPrefix(raw, []byte("{")) {
		decoded, err := base64.StdEncoding.DecodeString(string(raw))
		if err != nil {
			return nil, errors.New("fcm: not a service account key file or its base64")
		}
		raw = decoded
	}
	var account struct {
		Type         string `json:"type"`
		ProjectID    string `json:"project_id"`
		PrivateKeyID string `json:"private_key_id"`
		PrivateKey   string `json:"private_key"`
		ClientEmail  string `json:"client_email"`
		TokenURI     string `json:"token_uri"`
	}
	// The parse error could quote the key, so it is not passed on
	if json.Unmarshal(raw, &account) != nil || account.Type != "service_account" ||
		account.ProjectID == "" || account.ClientEmail == "" || account.TokenURI == "" {
		return nil, errors.New("fcm: not a service account key file")
	}
	block, _ := pem.Decode([]byte(account.PrivateKey))
	if block == nil {
		return nil, errors.New("fcm: the service account has no private key")
	}
	if _, err := x509.ParsePKCS8PrivateKey(block.Bytes); err != nil {
		return nil, errors.New("fcm: the service account private key is damaged")
	}
	auth := &jwt.Config{
		Email:        account.ClientEmail,
		PrivateKey:   []byte(account.PrivateKey),
		PrivateKeyID: account.PrivateKeyID,
		Scopes:       []string{fcmScope},
		TokenURL:     account.TokenURI,
	}
	ctx := context.WithValue(context.Background(), oauth2.HTTPClient, &http.Client{Timeout: providerWait})
	client := auth.Client(ctx)
	client.Timeout = providerWait
	return &FCM{
		url:    fcmEndpoint + "/v1/projects/" + url.PathEscape(account.ProjectID) + "/messages:send",
		client: client,
	}, nil
}

type fcmMessage struct {
	// The app registers its Firebase installation ID, not an older token
	FID     string            `json:"fid"`
	Data    map[string]string `json:"data"`
	Android fcmAndroid        `json:"android"`
}

type fcmAndroid struct {
	Priority    string `json:"priority"`
	TTL         string `json:"ttl"`
	CollapseKey string `json:"collapse_key,omitempty"`
}

// Firebase keeps at most four collapse keys per phone and slows those pushes
// down, so only the types that can pile up while a phone is offline have one
func collapseKey(t Type) string {
	switch t {
	case Interactions, Photos, Members:
		return string(t)
	}
	return ""
}

func (f *FCM) Send(ctx context.Context, address string, k Kind) error {
	body, err := json.Marshal(map[string]fcmMessage{"message": {
		FID:     address,
		Data:    map[string]string{"type": string(k)},
		Android: fcmAndroid{Priority: "HIGH", TTL: fcmTTL, CollapseKey: collapseKey(k.Type())},
	}})
	if err != nil {
		return err
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, f.url, bytes.NewReader(body))
	if err != nil {
		return err
	}
	req.Header.Set("Content-Type", "application/json")
	res, err := f.client.Do(req)
	if err != nil {
		return err
	}
	defer res.Body.Close()
	reply, _ := io.ReadAll(io.LimitReader(res.Body, maxFCMResponse))
	if res.StatusCode == http.StatusOK {
		return nil
	}
	return fcmError(res.StatusCode, reply)
}

func fcmError(status int, reply []byte) error {
	var out struct {
		Error struct {
			Status  string `json:"status"`
			Details []struct {
				ErrorCode       string `json:"errorCode"`
				FieldViolations []struct {
					Field string `json:"field"`
				} `json:"fieldViolations"`
			} `json:"details"`
		} `json:"error"`
	}
	_ = json.Unmarshal(reply, &out)
	code := out.Error.Status
	for _, d := range out.Error.Details {
		if d.ErrorCode != "" {
			code = d.ErrorCode
		}
		for _, v := range d.FieldViolations {
			// Any other invalid field is our mistake, not a dead address
			if v.Field == "message.fid" {
				return ErrAddressGone
			}
		}
	}
	if code == "UNREGISTERED" {
		return ErrAddressGone
	}
	return fmt.Errorf("fcm: %d %s", status, code)
}
