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

	// Seals who wrote each comment or heart and on which photo. Nil when
	// missing or unusable, which turns only those off
	InteractionKey []byte

	// Refuses new comments and hearts while reading and deleting still work
	InteractionWrites bool

	// Firebase service account key file or its base64, empty turns off alerts
	// on Android
	FCMServiceAccount string

	// Stops sending alerts, phones can still register and sign off
	PushDelivery bool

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

	// Upload limits in bytes, zero turns one off. The total is the backstop
	// against many accounts each filling their own quota
	UserStorageQuota  int64
	TotalStorageLimit int64

	// Sign-in and deletion code emails per UTC day, zero turns the cap off
	DailyCodeEmails int

	// Proxy header holding the one client address, empty reads the connection
	ClientIPHeader string

	// Oldest app builds still served, zero serves every build
	MinAndroidBuild int
	MinIOSBuild     int
}

func Load() *Config {
	devMode := getEnv("APP_ENV", "") == "dev"
	reviewEmail, reviewCode := loadReviewLogin()
	return &Config{
		DatabaseURL:       getEnv("DATABASE_URL", "postgres://postgres:password@localhost:5432/miuchio?sslmode=disable"),
		RedisURL:          getEnv("REDIS_URL", "localhost:6379"),
		Port:              getEnv("PORT", "8080"),
		ResendAPIKey:      requireOutsideDev("RESEND_API_KEY", devMode),
		EmailFrom:         loadEmailFrom(devMode),
		DevMode:           devMode,
		EmailHMACKey:      loadEmailHMACKey(devMode),
		UserLinkKey:       loadKeyOrDevPlaceholder("MIUCHIO_USER_LINK_KEY", "miuchio-dev-userlink-placeholder-do-not-deploy", devMode),
		InteractionKey:    loadInteractionKey(devMode),
		InteractionWrites: loadSwitch("INTERACTION_WRITES", devMode),
		FCMServiceAccount: getEnv("FCM_SERVICE_ACCOUNT", ""),
		PushDelivery:      loadSwitch("PUSH_DELIVERY", true),
		ReviewEmail:       reviewEmail,
		ReviewCode:        reviewCode,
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
		ClientIPHeader:    loadClientIPHeader(devMode),
		MinAndroidBuild:   int(loadSize("MIN_ANDROID_BUILD", 0, 1)),
		MinIOSBuild:       int(loadSize("MIN_IOS_BUILD", 0, 1)),
	}
}

// Required outside dev, since behind a proxy the connection address is the
// proxy and every client would share one count, while "none" means clients
// connect directly
func loadClientIPHeader(devMode bool) string {
	header := strings.TrimSpace(getEnv("TRUSTED_PROXY_HEADER", ""))
	if header == "" && !devMode {
		log.Fatalf("TRUSTED_PROXY_HEADER is required in non dev mode: the proxy's client address header, such as X-Real-IP, or none")
	}
	if header == "none" {
		return ""
	}
	return header
}

func loadSwitch(key string, fallback bool) bool {
	switch raw := getEnv(key, ""); raw {
	case "":
		return fallback
	case "on", "off":
		return raw == "on"
	default:
		log.Fatalf("%s must be on or off, got %q", key, raw)
		return false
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

func loadInteractionKey(devMode bool) []byte {
	const envKey = "MIUCHIO_INTERACTION_KEY"
	raw := getEnv(envKey, "")
	if raw == "" && devMode {
		return loadKeyOrDevPlaceholder(envKey, "miuchio-dev-interaction-placeholder-do-not-deploy", devMode)
	}
	key, err := base64.StdEncoding.DecodeString(raw)
	if err != nil || len(key) != 32 {
		log.Printf("%s must be base64 of 32 bytes: comments and hearts stay off", envKey)
		return nil
	}
	return key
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
