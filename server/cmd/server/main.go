package main

import (
	"context"
	"fmt"
	"log"
	"log/slog"
	"maps"
	"net/http"
	"os"
	"os/signal"
	"slices"
	"strings"
	"syscall"
	"time"

	"github.com/freytastic/miuchio/internal/config"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/e2ee/epoch"
	"github.com/freytastic/miuchio/internal/e2ee/invite"
	"github.com/freytastic/miuchio/internal/e2ee/prekey"
	"github.com/freytastic/miuchio/internal/handler"
	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
	"github.com/freytastic/miuchio/internal/storage"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/freytastic/miuchio/internal/ws"
	"github.com/golang-migrate/migrate/v4"
	_ "github.com/golang-migrate/migrate/v4/database/postgres"
	_ "github.com/golang-migrate/migrate/v4/source/file"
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

	var interactionKeys *interactionkey.Keys
	if cfg.InteractionKey != nil {
		if interactionKeys, err = interactionkey.New(cfg.InteractionKey); err != nil {
			log.Fatalf("interaction key init: %v", err)
		}
	}
	interactionVault := repository.NewInteractionVault(dbPool, interactionKeys)
	if len(os.Args) > 1 {
		if os.Args[1] != "provision-interaction-key" {
			log.Fatalf("Unknown command %q", os.Args[1])
		}
		if err := interactionVault.Provision(context.Background()); err != nil {
			log.Fatalf("Interaction key not provisioned: %v", err)
		}
		log.Println("Interaction key provisioned")
		return
	}
	if err := interactionVault.Verify(context.Background()); err != nil {
		log.Fatalf("Unable to check the interaction key: %v", err)
	}
	// Local dbs are wiped often, production keeps the explicit command
	if cfg.DevMode && !interactionVault.SetUp() {
		if err := interactionVault.Provision(context.Background()); err != nil {
			log.Printf("Interaction key not provisioned: %v", err)
		} else if err := interactionVault.Verify(context.Background()); err != nil {
			log.Fatalf("Unable to check the interaction key: %v", err)
		}
	}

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
	albumRepo.SetInteractions(interactionVault)
	mediaRepo.SetInteractions(interactionVault)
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
	mediaService.SetTokenUsers(epochRepo)
	// Deletions queue their objects transactionally, this only deletes them sooner
	albumService.SetObjectCleaner(mediaService)
	avatarService := service.NewAvatarService(avatarRepo, &s3Adapter{s3Client}, mediaService, hub, inviteRepo)
	coverService := service.NewCoverService(coverRepo, &s3Adapter{s3Client}, mediaService, hub, inviteRepo)
	accountDeletionRepo := repository.NewAccountDeletionRepository(dbPool, linker)
	accountDeletionRepo.SetInteractions(interactionVault)
	accountDeletions := service.NewAccountDeletionService(accountDeletionRepo, mediaService, hub)
	accountRef := middleware.NewAccountKeys(cfg.EmailHMACKey).Ref
	interactionService := service.NewInteractionService(
		repository.NewInteractionRepository(dbPool, interactionVault), interactionVault,
		repository.NewInteractionBudget(rdb, accountRef), authorityRepo, hub, inviteRepo, cfg.InteractionWrites)
	webDeletions := service.NewWebDeletionService(repository.NewDeletionCodeRepository(rdb), userRepo,
		repository.NewDeletionTicketRepository(rdb), accountDeletions, emailService, cfg.EmailHMACKey)

	blockService := service.NewBlockService(repository.NewBlockRepository(dbPool), epochRepo, linker)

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
	safetyHandler := handler.NewSafetyHandler(blockService)
	wsHandler := handler.NewWSHandler(hub, ticketStore, sessionRepo)

	pushRepo := repository.NewPushRepository(dbPool, interactionVault, linker)
	pushSenders := map[string]push.Sender{}
	if cfg.FCMServiceAccount != "" {
		if fcm, err := push.NewFCM(cfg.FCMServiceAccount); err != nil {
			log.Printf("FCM_SERVICE_ACCOUNT is unusable, alerts on Android stay off: %v", err)
		} else {
			pushSenders[push.Android] = fcm
		}
	}
	pushService := service.NewPushService(pushRepo, slices.Collect(maps.Keys(pushSenders)))
	if cfg.PushDelivery && len(pushSenders) > 0 {
		alerts := push.NewDispatcher(pushRepo, push.NewRedisSpacing(rdb, accountRef), pushSenders)
		interactionService.SetAlerts(alerts)
		mediaService.SetAlerts(alerts)
		memberInviteHandler.SetAlerts(alerts)
		accountDeletions.SetAlerts(alerts)
		albumHandler.SetAlerts(alerts)
	}

	r := newRouter(cfg, routes{
		authenticate:  middleware.NewAuthMiddleware(sessionRepo).Authenticate,
		requireMember: middleware.RequireMember(albumRepo, "id"),
		limits:        rateLimiter,
		auth:          authHandler,
		user:          userHandler,
		album:         albumHandler,
		media:         mediaHandler,
		avatar:        avatarHandler,
		cover:         coverHandler,
		invite:        inviteHandler,
		account:       accountHandler,
		backup:        backupHandler,
		webDeletion:   webDeletionHandler,
		push:          handler.NewPushHandler(pushService),
		safety:        safetyHandler,
		interaction:   handler.NewInteractionHandler(interactionService),
		ws:            wsHandler,
		prekey:        prekeyHandler,
		memberInvite:  memberInviteHandler,
		authority:     authorityHandler,
		epoch:         epochHandler,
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
	interactionsDone := make(chan struct{})
	go func() {
		defer close(interactionsDone)
		interactionService.Run(cleanupCtx)
	}()
	go webDeletions.RunMailer(cleanupCtx)
	go pushService.Run(cleanupCtx)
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
		for _, done := range []chan struct{}{pendingCleanupDone, avatarCleanupDone, coverCleanupDone, accountDeletionsDone, interactionsDone} {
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
