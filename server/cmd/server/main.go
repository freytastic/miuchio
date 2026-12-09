package main

import (
	"context"
	"fmt"
	"log"
	"log/slog"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/config"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/e2ee/epoch"
	"github.com/freytastic/miuchio/internal/e2ee/invite"
	"github.com/freytastic/miuchio/internal/e2ee/prekey"
	"github.com/freytastic/miuchio/internal/handler"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/freytastic/miuchio/internal/storage"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/freytastic/miuchio/internal/ws"
	"github.com/golang-migrate/migrate/v4"
	_ "github.com/golang-migrate/migrate/v4/database/postgres"
	_ "github.com/golang-migrate/migrate/v4/source/file"
	"github.com/gorilla/mux"
	"github.com/jackc/pgx/v5/pgxpool"
	"github.com/redis/go-redis/v9"
)

func main() {
	slog.SetDefault(slog.New(slog.NewJSONHandler(os.Stdout, &slog.HandlerOptions{
		Level: slog.LevelInfo,
	})))

	cfg := config.Load()

	dbPool, err := pgxpool.New(context.Background(), cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Unable to connect to database: %v\n", err)
	}
	defer dbPool.Close()

	// Fail startup before serving against an outdated schema
	m, err := migrate.New("file://migrations", cfg.DatabaseURL)
	if err != nil {
		log.Fatalf("Unable to initialize migrations: %v", err)
	}
	if err := m.Up(); err != nil && err != migrate.ErrNoChange {
		log.Fatalf("Unable to apply migrations: %v", err)
	}
	log.Println("Migrations applied successfully!")

	// Railway sets a redis:// URL; local dev uses bare host:port
	var redisOpts *redis.Options
	if strings.HasPrefix(cfg.RedisURL, "redis://") || strings.HasPrefix(cfg.RedisURL, "rediss://") {
		redisOpts, err = redis.ParseURL(cfg.RedisURL)
		if err != nil {
			log.Fatalf("Invalid REDIS_URL: %v", err)
		}
	} else {
		redisOpts = &redis.Options{Addr: cfg.RedisURL}
	}
	rdb := redis.NewClient(redisOpts)
	if err := rdb.Ping(context.Background()).Err(); err != nil {
		log.Fatalf("Unable to connect to redis: %v\n", err)
	}
	defer rdb.Close()

	linker, err := userlink.New(cfg.UserLinkKey)
	if err != nil {
		log.Fatalf("userlink init: %v", err)
	}

	otpRepo := repository.NewOTPRepository(rdb)
	userRepo := repository.NewUserRepository(dbPool)
	prekeyRepo := repository.NewPrekeyRepository(dbPool)
	sessionRepo := repository.NewSessionRepository(dbPool)
	albumRepo := repository.NewAlbumRepository(dbPool, linker)
	quota := repository.StorageQuota{PerUser: cfg.UserStorageQuota, Total: cfg.TotalStorageLimit}
	mediaRepo := repository.NewMediaRepository(dbPool, quota)
	avatarRepo := repository.NewAvatarRepository(dbPool, quota)
	coverRepo := repository.NewCoverRepository(dbPool, quota)

	s3Client, err := storage.NewS3Client(cfg.S3Endpoint, cfg.S3PublicEndpoint, cfg.S3AccessKey, cfg.S3SecretKey, cfg.S3Bucket, cfg.S3Region, cfg.UsePathStyle)
	if err != nil {
		log.Fatalf("s3 init: %v", err)
	}
	if err := s3Client.CreateBucketIfNotExists(context.Background()); err != nil {
		log.Printf("s3 bucket bootstrap: %v", err) // non fatal : bucket may exist + creds may have only object level perms
	}

	var emailService interface {
		service.EmailService
		service.DeletionCodeMailer
		service.ReportAlerter
	} = service.NewResendEmailService(cfg.ResendAPIKey, cfg.EmailFrom)
	if cfg.ResendAPIKey == "" {
		emailService = service.ConsoleEmailService{} // config.Load only allows an empty key in dev mode
	}
	authService := service.NewAuthService(otpRepo, userRepo, sessionRepo, emailService, cfg.EmailHMACKey)
	if cfg.ReviewEmail != "" {
		authService.EnableReviewLogin(cfg.ReviewEmail, cfg.ReviewCode)
		log.Printf("review login enabled")
	}
	userService := service.NewUserService(userRepo, repository.NewStorageRepository(dbPool, linker, quota))
	backupRepo := repository.NewBackupRepository(dbPool)
	userService.SetBackups(backupRepo)
	albumService := service.NewAlbumService(albumRepo)

	hub := ws.NewHub()
	ticketStore := ws.NewTicketStore(rdb)

	epochRepo := epoch.NewRepo(dbPool, linker)
	epochService := epoch.NewService(epochRepo)
	epochHandler := epoch.NewHandler(epochService, epochRepo, hub)

	prekeyEx := prekey.NewRepo(dbPool, prekeyRepo)
	prekeyService := prekey.NewService(prekeyEx)
	// epochRepo also resolves member_token to user_id for the by token bundle
	// fetch, album scoped
	prekeyHandler := prekey.NewHandler(prekeyService, hub, userRepo, epochRepo)

	inviteRepo := invite.NewRepo(dbPool, linker, userRepo)
	inviteService := invite.NewService(inviteRepo)
	memberInviteHandler := invite.NewHandler(inviteService, inviteRepo, hub)
	authorityRepo := authority.NewRepo(dbPool)
	authorityHandler := authority.NewHandler(authorityRepo)

	mediaService := service.NewMediaService(mediaRepo, epochRepo, &s3Adapter{s3Client}, hub, inviteRepo)
	// Deletions queue their objects transactionally, this only deletes them sooner
	albumService.SetObjectCleaner(mediaService)
	avatarService := service.NewAvatarService(avatarRepo, &s3Adapter{s3Client}, mediaService, hub, inviteRepo)
	coverService := service.NewCoverService(coverRepo, &s3Adapter{s3Client}, mediaService, hub, inviteRepo)
	accountDeletions := service.NewAccountDeletionService(
		repository.NewAccountDeletionRepository(dbPool, linker), mediaService, hub)
	webDeletions := service.NewWebDeletionService(repository.NewDeletionCodeRepository(rdb), userRepo,
		repository.NewDeletionTicketRepository(rdb), accountDeletions, emailService, cfg.EmailHMACKey)

	blockService := service.NewBlockService(repository.NewBlockRepository(dbPool), epochRepo, linker)
	reportService := service.NewReportService(repository.NewReportRepository(dbPool), emailService, cfg.ModerationEmail)

	rateLimiter := middleware.NewRateLimiter(rdb)
	if cfg.DailyCodeEmails > 0 {
		budget := repository.NewEmailBudget(rdb, cfg.DailyCodeEmails)
		authService.LimitDailyEmails(budget)
		webDeletions.LimitDailyEmails(budget)
	}

	authHandler := handler.NewAuthHandler(authService)
	userHandler := handler.NewUserHandler(userService)
	albumHandler := handler.NewAlbumHandler(albumService, hub, epochRepo)
	mediaHandler := handler.NewMediaHandler(mediaService)
	avatarHandler := handler.NewAvatarHandler(avatarService)
	coverHandler := handler.NewCoverHandler(coverService)
	inviteHandler := handler.NewInviteHandler()
	accountHandler := handler.NewAccountHandler(accountDeletions)
	backupHandler := handler.NewBackupHandler(service.NewBackupService(backupRepo, hub))
	webDeletionHandler := handler.NewWebDeletionHandler(webDeletions)
	safetyHandler := handler.NewSafetyHandler(reportService, blockService)
	wsHandler := handler.NewWSHandler(hub, ticketStore, sessionRepo)

	authMiddleware := middleware.NewAuthMiddleware(sessionRepo)
	requireMember := middleware.RequireMember(albumRepo, "id")

	r := mux.NewRouter()
	// Router middleware can read the matched route template
	r.Use(middleware.AccessLog)

	// Both routes send email, so one count per client network covers them
	ipKeys := middleware.NewIPKeys(cfg.EmailHMACKey, cfg.ClientIPHeader)
	limitCodeEmails := rateLimiter.StrictMiddleware(ipKeys.For("code-email"), handler.MaxCodeEmailsPerAddress, handler.CodeEmailsWindow)
	codeEmails := func(h http.HandlerFunc) http.Handler { return limitCodeEmails(h) }

	apiV1 := r.PathPrefix("/api/v1").Subrouter()
	apiV1.Handle("/auth/otp/request", codeEmails(authHandler.RequestOTP)).Methods(http.MethodPost)
	apiV1.HandleFunc("/auth/otp/verify", authHandler.VerifyOTP).Methods(http.MethodPost)
	apiV1.HandleFunc("/auth/otp/refresh", authHandler.Refresh).Methods(http.MethodPost)
	apiV1.HandleFunc("/invite/{code}", inviteHandler.GetPreview).Methods(http.MethodGet)
	apiV1.HandleFunc("/account-deletions/{receipt}", accountHandler.DeletionReceipt).Methods(http.MethodGet)
	apiV1.Handle(
		"/account-deletions/{receipt}/abandon",
		rateLimiter.Middleware(handler.KeyReceiptAbandons, handler.MaxReceiptAbandons, handler.ReceiptAbandonsWindow)(
			http.HandlerFunc(accountHandler.AbandonDeletion),
		),
	).Methods(http.MethodPost)
	// The website's deletion page, for people who no longer have the app
	apiV1.Handle("/web-deletion/code", codeEmails(webDeletionHandler.RequestCode)).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/review", webDeletionHandler.VerifyCode).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/confirm", webDeletionHandler.Confirm).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/settle", webDeletionHandler.Settle).Methods(http.MethodPost)

	// Authenticated by ticket rather than bearer, so it sits outside authed
	apiV1.HandleFunc("/ws", wsHandler.ServeWS).Methods(http.MethodGet)

	authed := apiV1.PathPrefix("").Subrouter()
	authed.Use(authMiddleware.Authenticate)

	authed.HandleFunc("/ws-ticket", wsHandler.IssueTicket).Methods(http.MethodPost)
	authed.HandleFunc("/users/me", userHandler.GetMe).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/preferences", userHandler.UpdatePreferences).Methods(http.MethodPut)
	authed.HandleFunc("/users/me/storage", userHandler.GetStorage).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/deletion", accountHandler.DeletionPreflight).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/deletion", accountHandler.RequestDeletion).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/backup", backupHandler.Get).Methods(http.MethodGet)
	authed.Handle(
		"/users/me/backup",
		rateLimiter.Middleware(handler.KeyBackupWrites, handler.MaxBackupWrites, handler.BackupWritesWindow)(
			http.HandlerFunc(backupHandler.Put),
		),
	).Methods(http.MethodPut)
	authed.HandleFunc("/users/me/backup", backupHandler.Delete).Methods(http.MethodDelete)
	authed.HandleFunc("/users/me/backup/restored", backupHandler.Restored).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/keys", prekeyHandler.UpsertIdentity).Methods(http.MethodPut)
	// Does not consume an OPK
	authed.HandleFunc("/users/me/keys", prekeyHandler.GetOwnKeys).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/spk", prekeyHandler.RotateSPK).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/opks", prekeyHandler.ReplenishOPKs).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/opks/count", prekeyHandler.GetOPKCount).Methods(http.MethodGet)
	// Pair limits allow retries while the distinct target tracker catches probing
	authed.Handle(
		"/users/{id}/prekey-bundle",
		rateLimiter.Middleware(prekey.KeyByRequesterAndTarget, 5, 60*time.Second)(
			rateLimiter.ProbeDistinctMiddleware(prekey.KeyByRequesterTargetHourly, 20, time.Hour)(
				http.HandlerFunc(prekeyHandler.GetPrekeyBundle),
			),
		),
	).Methods(http.MethodGet)
	// Per (requester, handle) 5/min plus a per requester cap on all ID lookups.
	// The resolved user_id never leaves the server
	authed.Handle(
		"/users/by-handle/{handle}/prekey-bundle",
		rateLimiter.Middleware(prekey.KeyByRequesterHandleLookups, prekey.MaxHandleLookups, prekey.HandleLookupsWindow)(
			rateLimiter.Middleware(prekey.KeyByRequesterAndHandle, 5, 60*time.Second)(
				http.HandlerFunc(prekeyHandler.GetPrekeyBundleByHandle),
			),
		),
	).Methods(http.MethodGet)

	authed.HandleFunc("/blocks", safetyHandler.ListBlocks).Methods(http.MethodGet)
	authed.HandleFunc("/blocks/{bid}", safetyHandler.Unblock).Methods(http.MethodDelete)

	authed.HandleFunc("/album-handovers/{operation_id}", albumHandler.HandoverOutcome).Methods(http.MethodGet)
	authed.HandleFunc("/albums", albumHandler.CreateAlbum).Methods(http.MethodPost)
	authed.HandleFunc("/albums", albumHandler.ListAlbums).Methods(http.MethodGet)
	authed.HandleFunc("/invite/{code}/join", inviteHandler.JoinAlbum).Methods(http.MethodPost)

	scoped := authed.PathPrefix("/albums/{id}").Subrouter()
	scoped.Use(requireMember)
	scoped.HandleFunc("", albumHandler.GetAlbum).Methods(http.MethodGet)
	scoped.HandleFunc("", albumHandler.UpdateAlbum).Methods(http.MethodPatch)
	scoped.HandleFunc("", albumHandler.DeleteAlbum).Methods(http.MethodDelete)
	scoped.HandleFunc("/members", albumHandler.ListAlbumMembers).Methods(http.MethodGet)
	scoped.HandleFunc("/handover", albumHandler.Handover).Methods(http.MethodPost)
	// Onboarding stays on the E2EE invite path so membership includes MK delivery
	scoped.HandleFunc("/members/me/profile-ct", albumHandler.UpdateMyProfileCT).Methods(http.MethodPut)
	scoped.HandleFunc("/members/me/avatar/upload-url", avatarHandler.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/members/me/avatar/confirm", avatarHandler.Confirm).Methods(http.MethodPost)
	scoped.HandleFunc("/members/me/avatar", avatarHandler.Remove).Methods(http.MethodDelete)
	scoped.HandleFunc("/avatars/{aid}/download-url", avatarHandler.DownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/cover", coverHandler.SetCover).Methods(http.MethodPut)
	scoped.HandleFunc("/cover/upload-url", coverHandler.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/cover/confirm", coverHandler.Confirm).Methods(http.MethodPost)
	scoped.HandleFunc("/covers/{cid}/download-url", coverHandler.DownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/members/{token}", albumHandler.RemoveAlbumMember).Methods(http.MethodDelete)
	// Member token bundle fetch keeps rotation targets pseudonymous
	scoped.Handle(
		"/members/{token}/prekey-bundle",
		rateLimiter.Middleware(prekey.KeyByRequesterAndMemberToken, 5, 60*time.Second)(
			http.HandlerFunc(prekeyHandler.GetPrekeyBundleByMemberToken),
		),
	).Methods(http.MethodGet)
	scoped.HandleFunc("/invites/existing-user", memberInviteHandler.DeliverExistingUser).Methods(http.MethodPost)
	scoped.HandleFunc("/joins", memberInviteHandler.JoinComplete).Methods(http.MethodPost)
	scoped.HandleFunc("/invite", inviteHandler.CreateInvite).Methods(http.MethodPost)
	scoped.HandleFunc("/invite-blob", inviteHandler.CreateInviteBlob).Methods(http.MethodPost)
	scoped.HandleFunc("/invite-blob", inviteHandler.GetInviteBlob).Methods(http.MethodGet)
	scoped.HandleFunc("/media/upload-url", mediaHandler.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/media/confirm", mediaHandler.ConfirmUpload).Methods(http.MethodPost)
	scoped.HandleFunc("/media", mediaHandler.ListMedia).Methods(http.MethodGet)
	scoped.HandleFunc("/media/{mid}/download-url", mediaHandler.RequestDownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/media/{mid}/pending", mediaHandler.AbortPendingUpload).Methods(http.MethodDelete)
	scoped.HandleFunc("/media/{mid}", mediaHandler.DeleteMedia).Methods(http.MethodDelete)
	scoped.Handle(
		"/reports",
		rateLimiter.StrictMiddleware(handler.KeyReports, handler.MaxReports, handler.ReportsWindow)(
			http.HandlerFunc(safetyHandler.Report),
		),
	).Methods(http.MethodPost)
	scoped.Handle(
		"/blocks",
		rateLimiter.StrictMiddleware(handler.KeyBlocks, handler.MaxBlocks, handler.BlocksWindow)(
			http.HandlerFunc(safetyHandler.Block),
		),
	).Methods(http.MethodPost)
	scoped.HandleFunc("/epoch", epochHandler.SetEpoch).Methods(http.MethodPost)
	scoped.HandleFunc("/epoch", epochHandler.GetCurrent).Methods(http.MethodGet)
	scoped.HandleFunc("/epoch/{n}/wrap", epochHandler.GetWrap).Methods(http.MethodGet)
	scoped.HandleFunc("/notes", authorityHandler.ListNotes).Methods(http.MethodGet)
	scoped.HandleFunc("/handovers", authorityHandler.ListHandovers).Methods(http.MethodGet)

	r.HandleFunc("/health", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, "OK")
	}).Methods(http.MethodGet)

	if cfg.DevMode {
		r.HandleFunc("/test/emit-event", wsHandler.TestEmitEvent).Methods(http.MethodPost)
	}

	r.NotFoundHandler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		apierr.Write(w, r, apierr.NotFound("route not found"))
	})
	r.MethodNotAllowedHandler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		apierr.Write(w, r, &apierr.APIError{
			Code: "E_METHOD_NOT_ALLOWED", HTTPStatus: http.StatusMethodNotAllowed, Message: "method not allowed",
		})
	})

	// RequestID must wrap Recover so panic logs retain the generated ID
	rootHandler := middleware.RequestID(middleware.Recover(middleware.CORS(r)))

	srv := &http.Server{
		Addr:           ":" + cfg.Port,
		Handler:        rootHandler,
		ReadTimeout:    5 * time.Second,
		WriteTimeout:   10 * time.Second,
		IdleTimeout:    120 * time.Second,
		MaxHeaderBytes: 1 << 20,
	}
	cleanupCtx, stopPendingCleanup := context.WithCancel(context.Background())
	pendingCleanupDone := make(chan struct{})
	go func() {
		defer close(pendingCleanupDone)
		mediaService.RunPendingUploadCleanup(cleanupCtx)
	}()
	avatarCleanupDone := make(chan struct{})
	go func() {
		defer close(avatarCleanupDone)
		avatarService.RunPendingCleanup(cleanupCtx)
	}()
	coverCleanupDone := make(chan struct{})
	go func() {
		defer close(coverCleanupDone)
		coverService.RunPendingCleanup(cleanupCtx)
	}()
	accountDeletionsDone := make(chan struct{})
	go func() {
		defer close(accountDeletionsDone)
		accountDeletions.Run(cleanupCtx)
	}()
	go webDeletions.RunMailer(cleanupCtx)
	go reportService.RunRetention(cleanupCtx)
	go hub.RunEviction(cleanupCtx, 30*time.Second, userRepo.InactiveAmong)

	serverErrors := make(chan error, 1)
	go func() {
		fmt.Printf("Server starting on port %s\n", cfg.Port)
		serverErrors <- srv.ListenAndServe()
	}()

	shutdown := make(chan os.Signal, 1)
	signal.Notify(shutdown, os.Interrupt, syscall.SIGTERM)

	select {
	case err := <-serverErrors:
		stopPendingCleanup()
		log.Fatalf("Error starting server: %v", err)
	case sig := <-shutdown:
		fmt.Printf("Start shutdown... Signal: %v\n", sig)
		stopPendingCleanup()
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		if err := srv.Shutdown(ctx); err != nil {
			log.Printf("Shutdown failed: %v. Forcing close.", err)
			srv.Close()
		}
		// Cleanup gets a fresh budget if HTTP shutdown consumed its deadline
		drainCtx, cancelDrain := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancelDrain()
		for _, done := range []chan struct{}{pendingCleanupDone, avatarCleanupDone, coverCleanupDone, accountDeletionsDone} {
			select {
			case <-done:
			case <-drainCtx.Done():
				log.Printf("Background workers did not stop before shutdown deadline")
			}
		}
		fmt.Println("Server stopped.")
	}
}

// s3Adapter lets service.ObjectStore stay free of internal/storage, so
// handler tests can mock it
type s3Adapter struct{ c *storage.S3Client }

func (a *s3Adapter) GetPresignedUploadURLWithChecksum(ctx context.Context, key, contentType string, contentLength int64, sha256B64 string, expires time.Duration) (*service.PresignedUpload, error) {
	pre, err := a.c.GetPresignedUploadURLWithChecksum(ctx, key, contentType, contentLength, sha256B64, expires)
	if err != nil {
		return nil, err
	}
	return &service.PresignedUpload{URL: pre.URL, RequiredHeader: pre.RequiredHeader}, nil
}

func (a *s3Adapter) HeadObject(ctx context.Context, key string) (int64, string, error) {
	return a.c.HeadObject(ctx, key)
}

func (a *s3Adapter) GetPresignedDownloadURL(ctx context.Context, key string, expires time.Duration) (string, error) {
	return a.c.GetPresignedDownloadURL(ctx, key, expires)
}

func (a *s3Adapter) DeleteObjects(ctx context.Context, keys []string) ([]string, error) {
	return a.c.DeleteObjects(ctx, keys)
}
