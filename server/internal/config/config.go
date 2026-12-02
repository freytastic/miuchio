package config

import (
	"crypto/sha256"
	"encoding/base64"
	"log"
	"os"
	"regexp"
	"strconv"
	"strings"
)

type Config struct {
	DatabaseURL  string
	RedisURL     string
	Port         string
	ResendAPIKey string
	EmailFrom    string
	DevMode      bool // enables /test/* endpoints: never true in production

	// HMAC key for users.email_hmac. Rotating it orphans every account, so treat
	// it as a primary secret. Required outside dev, dev derives a deterministic
	// placeholder when unset
	EmailHMACKey []byte

	// Master key for userlink, which derives the user_handle HMAC subkey and
	// the user_id_enc AEAD subkey. Rotating it bricks every membership row
	UserLinkKey []byte

	// App store review login, off unless both are set. Both are secrets
	// bcs together they sign in without email
	ReviewEmail string
	ReviewCode  string

	S3Endpoint       string
	S3PublicEndpoint string // optional: used for presigning if S3Endpoint is internal (e.g. http://minio:9000)
	S3AccessKey      string
	S3SecretKey      string
	S3Bucket         string
	S3Region         string
	UsePathStyle     bool

	// Gets a content free alert for each new report, off when unset
	ModerationEmail string

	// Upload limits in bytes, zero turns one off. The total is the backstop
	// against many accounts each filling their own quota
	UserStorageQuota  int64
	TotalStorageLimit int64

	// Sign-in and deletion code emails per UTC day, zero turns the cap off
	DailyCodeEmails int

	// ClientIPHeader names the proxy header holding the one client address and
	// empty reads the connection, while ClientIPKnown is false when production
	// left TRUSTED_PROXY_HEADER unset so the per address limit turns off rather
	// than count every client as the proxy
	ClientIPHeader string
	ClientIPKnown  bool

	// Temporary: serves /debug/ip to see which headers the host sets
	IPCheck bool
}

func Load() *Config {
	devMode := getEnv("APP_ENV", "") == "dev"
	reviewEmail, reviewCode := loadReviewLogin()
	clientIPHeader, clientIPKnown := loadClientIPHeader(devMode)
	return &Config{
		DatabaseURL:       getEnv("DATABASE_URL", "postgres://postgres:password@localhost:5432/miuchio?sslmode=disable"),
		RedisURL:          getEnv("REDIS_URL", "localhost:6379"),
		Port:              getEnv("PORT", "8080"),
		ResendAPIKey:      requireOutsideDev("RESEND_API_KEY", devMode),
		EmailFrom:         loadEmailFrom(devMode),
		DevMode:           devMode,
		EmailHMACKey:      loadEmailHMACKey(devMode),
		UserLinkKey:       loadKeyOrDevPlaceholder("MIUCHIO_USER_LINK_KEY", "miuchio-dev-userlink-placeholder-do-not-deploy", devMode),
		ReviewEmail:       reviewEmail,
		ReviewCode:        reviewCode,
		ModerationEmail:   getEnv("MODERATION_EMAIL", ""),
		S3Endpoint:        getEnv("S3_ENDPOINT", "http://localhost:9000"),
		S3PublicEndpoint:  getEnv("S3_PUBLIC_ENDPOINT", ""),
		S3AccessKey:       getEnv("S3_ACCESS_KEY", "minioadmin"),
		S3SecretKey:       getEnv("S3_SECRET_KEY", "minioadmin"),
		S3Bucket:          getEnv("S3_BUCKET", "miuchio"),
		S3Region:          getEnv("S3_REGION", "auto"),
		UsePathStyle:      getEnv("USE_PATH_STYLE", "true") == "true",
		UserStorageQuota:  loadSize("USER_STORAGE_QUOTA_MB", 1536, 1<<20),
		TotalStorageLimit: loadSize("TOTAL_STORAGE_LIMIT_GB", 100, 1<<30),
		DailyCodeEmails:   int(loadSize("DAILY_CODE_EMAILS", 90, 1)),
		ClientIPHeader:    clientIPHeader,
		ClientIPKnown:     clientIPKnown,
		IPCheck:           getEnv("IP_CHECK", "") == "true",
	}
}

// "none" means clients connect directly, as on a server with no proxy in front
func loadClientIPHeader(devMode bool) (string, bool) {
	switch header := strings.TrimSpace(getEnv("TRUSTED_PROXY_HEADER", "")); header {
	case "none":
		return "", true
	case "":
		return "", devMode
	default:
		return header, true
	}
}

func loadSize(key string, fallback, unit int64) int64 {
	raw := getEnv(key, "")
	if raw == "" {
		return fallback * unit
	}
	n, err := strconv.ParseInt(raw, 10, 64)
	if err != nil || n < 0 {
		log.Fatalf("%s must be a whole number of at least 0, got %q", key, raw)
	}
	return n * unit
}

func loadEmailHMACKey(devMode bool) []byte {
	return loadKeyOrDevPlaceholder("MIUCHIO_EMAIL_HMAC_KEY", "miuchio-dev-email-hmac-placeholder-do-not-deploy", devMode)
}

// loadKeyOrDevPlaceholder reads a base64 secret of 32B or more. In dev mode a
// missing value falls back to SHA256(devSeed), never deploy with APP_ENV=dev
func loadKeyOrDevPlaceholder(envKey, devSeed string, devMode bool) []byte {
	raw := getEnv(envKey, "")
	if raw != "" {
		key, err := base64.StdEncoding.DecodeString(raw)
		if err != nil {
			log.Fatalf("%s: not valid base64: %v", envKey, err)
		}
		if len(key) < 32 {
			log.Fatalf("%s: must decode to >= 32 bytes, got %d", envKey, len(key))
		}
		return key
	}
	if !devMode {
		log.Fatalf("%s is required in non dev mode", envKey)
	}
	d := sha256.Sum256([]byte(devSeed))
	return d[:]
}

// Resend only delivers its onboarding sender to the account owner, so it is a
// dev fallback and production must name a sender on a verified domain
func loadEmailFrom(devMode bool) string {
	from := requireOutsideDev("EMAIL_FROM", devMode)
	if from == "" {
		return "Miuchio <onboarding@resend.dev>"
	}
	return from
}

// requireOutsideDev stops startup when key is unset outside dev mode, so a
// production server never falls back to printing sign-in codes to its log
func requireOutsideDev(key string, devMode bool) string {
	value := getEnv(key, "")
	if value == "" && !devMode {
		log.Fatalf("%s is required in non dev mode", key)
	}
	return value
}

func loadReviewLogin() (string, string) {
	email := strings.ToLower(strings.TrimSpace(getEnv("REVIEW_EMAIL", "")))
	code := getEnv("REVIEW_CODE", "")
	if email == "" && code == "" {
		return "", ""
	}
	if !reviewEmailPattern.MatchString(email) || !reviewCodePattern.MatchString(code) {
		log.Fatalf("REVIEW_EMAIL must look like review-<16+ random letters or digits>@miuchio.com and REVIEW_CODE must be 6 digits, both set together")
	}
	return email, code
}

var (
	reviewEmailPattern = regexp.MustCompile(`^review-[a-z0-9]{16,}@miuchio\.com$`)
	reviewCodePattern  = regexp.MustCompile(`^[0-9]{6}$`)
)

func getEnv(key, fallback string) string {
	if value, ok := os.LookupEnv(key); ok {
		return value
	}
	return fallback
}
