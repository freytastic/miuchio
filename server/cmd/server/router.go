package main

import (
	"fmt"
	"net/http"
	"time"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/config"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/e2ee/epoch"
	"github.com/freytastic/miuchio/internal/e2ee/invite"
	"github.com/freytastic/miuchio/internal/e2ee/prekey"
	"github.com/freytastic/miuchio/internal/handler"
	"github.com/freytastic/miuchio/internal/middleware"
	"github.com/gorilla/mux"
)

// Everything route registration needs, built in main
type routes struct {
	authenticate  mux.MiddlewareFunc
	requireMember mux.MiddlewareFunc
	limits        *middleware.RateLimiter

	auth         *handler.AuthHandler
	user         *handler.UserHandler
	album        *handler.AlbumHandler
	media        *handler.MediaHandler
	avatar       *handler.AvatarHandler
	cover        *handler.CoverHandler
	invite       *handler.InviteHandler
	account      *handler.AccountHandler
	backup       *handler.BackupHandler
	webDeletion  *handler.WebDeletionHandler
	push         *handler.PushHandler
	safety       *handler.SafetyHandler
	interaction  *handler.InteractionHandler
	ws           *handler.WSHandler
	prekey       *prekey.Handler
	memberInvite *invite.Handler
	authority    *authority.Handler
	epoch        *epoch.Handler
}

func newRouter(cfg *config.Config, h routes) *mux.Router {
	r := mux.NewRouter()
	// Router middleware can read the matched route template
	r.Use(middleware.AccessLog)

	// Both routes send email, so one count per client network covers them
	ipKeys := middleware.NewIPKeys(cfg.EmailHMACKey, cfg.ClientIPHeader)
	accountKeys := middleware.NewAccountKeys(cfg.EmailHMACKey)
	limitCodeEmails := h.limits.StrictMiddleware(ipKeys.For("code-email"), handler.MaxCodeEmailsPerAddress, handler.CodeEmailsWindow)
	codeEmails := func(next http.HandlerFunc) http.Handler { return limitCodeEmails(next) }

	apiV1 := r.PathPrefix("/api/v1").Subrouter()
	// Deletion receipts outlive any build, so a retired one can still finish
	apiV1.HandleFunc("/account-deletions/{receipt}", h.account.DeletionReceipt).Methods(http.MethodGet)
	apiV1.Handle(
		"/account-deletions/{receipt}/abandon",
		h.limits.Middleware(handler.KeyReceiptAbandons, handler.MaxReceiptAbandons, handler.ReceiptAbandonsWindow)(
			http.HandlerFunc(h.account.AbandonDeletion),
		),
	).Methods(http.MethodPost)
	// The website's deletion page, for people who no longer have the app
	apiV1.Handle("/web-deletion/code", codeEmails(h.webDeletion.RequestCode)).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/review", h.webDeletion.VerifyCode).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/confirm", h.webDeletion.Confirm).Methods(http.MethodPost)
	apiV1.HandleFunc("/web-deletion/settle", h.webDeletion.Settle).Methods(http.MethodPost)

	// Authenticated by ticket rather than bearer, so it sits outside authed
	apiV1.HandleFunc("/ws", h.ws.ServeWS).Methods(http.MethodGet)

	// Everything below is refused to builds older than the configured minimum
	app := apiV1.PathPrefix("").Subrouter()
	app.Use(middleware.RequireClientBuild(middleware.MinBuilds{Android: cfg.MinAndroidBuild, IOS: cfg.MinIOSBuild}))

	// Lets the app learn at launch whether its build is still served
	app.HandleFunc("/client-check", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}).Methods(http.MethodGet)
	app.Handle("/auth/otp/request", codeEmails(h.auth.RequestOTP)).Methods(http.MethodPost)
	app.HandleFunc("/auth/otp/verify", h.auth.VerifyOTP).Methods(http.MethodPost)
	app.HandleFunc("/auth/otp/refresh", h.auth.Refresh).Methods(http.MethodPost)
	app.HandleFunc("/invite/{code}", h.invite.GetPreview).Methods(http.MethodGet)

	authed := app.PathPrefix("").Subrouter()
	authed.Use(h.authenticate)

	authed.HandleFunc("/ws-ticket", h.ws.IssueTicket).Methods(http.MethodPost)
	authed.HandleFunc("/users/me", h.user.GetMe).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/preferences", h.user.UpdatePreferences).Methods(http.MethodPut)
	authed.HandleFunc("/users/me/storage", h.user.GetStorage).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/deletion", h.account.DeletionPreflight).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/deletion", h.account.RequestDeletion).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/backup", h.backup.Get).Methods(http.MethodGet)
	authed.Handle(
		"/users/me/backup",
		h.limits.Middleware(handler.KeyBackupWrites, handler.MaxBackupWrites, handler.BackupWritesWindow)(
			http.HandlerFunc(h.backup.Put),
		),
	).Methods(http.MethodPut)
	authed.HandleFunc("/users/me/backup", h.backup.Delete).Methods(http.MethodDelete)
	authed.HandleFunc("/users/me/backup/restored", h.backup.Restored).Methods(http.MethodPost)
	authed.Handle(
		"/users/me/push-registration",
		h.limits.StrictMiddleware(accountKeys.For("push-registrations"), handler.MaxPushRegistrations, handler.PushRegistrationsWindow)(
			http.HandlerFunc(h.push.Register),
		),
	).Methods(http.MethodPut)
	// Never limited, so turning alerts off always works
	authed.HandleFunc("/users/me/push-registration", h.push.Unregister).Methods(http.MethodDelete)
	authed.HandleFunc("/users/me/keys", h.prekey.UpsertIdentity).Methods(http.MethodPut)
	// Does not consume an OPK
	authed.HandleFunc("/users/me/keys", h.prekey.GetOwnKeys).Methods(http.MethodGet)
	authed.HandleFunc("/users/me/spk", h.prekey.RotateSPK).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/opks", h.prekey.ReplenishOPKs).Methods(http.MethodPost)
	authed.HandleFunc("/users/me/opks/count", h.prekey.GetOPKCount).Methods(http.MethodGet)
	// Pair limits allow retries while the distinct target tracker catches probing
	authed.Handle(
		"/users/{id}/prekey-bundle",
		h.limits.Middleware(prekey.KeyByRequesterAndTarget, 5, 60*time.Second)(
			h.limits.ProbeDistinctMiddleware(prekey.KeyByRequesterTargetHourly, 20, time.Hour)(
				http.HandlerFunc(h.prekey.GetPrekeyBundle),
			),
		),
	).Methods(http.MethodGet)
	// Per (requester, handle) 5/min plus a per requester cap on all ID lookups
	// The resolved user_id never leaves the server
	authed.Handle(
		"/users/by-handle/{handle}/prekey-bundle",
		h.limits.Middleware(prekey.KeyByRequesterHandleLookups, prekey.MaxHandleLookups, prekey.HandleLookupsWindow)(
			h.limits.Middleware(prekey.KeyByRequesterAndHandle, 5, 60*time.Second)(
				http.HandlerFunc(h.prekey.GetPrekeyBundleByHandle),
			),
		),
	).Methods(http.MethodGet)

	authed.HandleFunc("/blocks", h.safety.ListBlocks).Methods(http.MethodGet)
	authed.HandleFunc("/blocks/{bid}", h.safety.Unblock).Methods(http.MethodDelete)

	authed.HandleFunc("/album-handovers/{operation_id}", h.album.HandoverOutcome).Methods(http.MethodGet)
	authed.HandleFunc("/albums", h.album.CreateAlbum).Methods(http.MethodPost)
	authed.HandleFunc("/albums", h.album.ListAlbums).Methods(http.MethodGet)
	authed.HandleFunc("/invite/{code}/join", h.invite.JoinAlbum).Methods(http.MethodPost)

	scoped := authed.PathPrefix("/albums/{id}").Subrouter()
	scoped.Use(h.requireMember)
	scoped.HandleFunc("", h.album.GetAlbum).Methods(http.MethodGet)
	scoped.HandleFunc("", h.album.UpdateAlbum).Methods(http.MethodPatch)
	scoped.HandleFunc("", h.album.DeleteAlbum).Methods(http.MethodDelete)
	scoped.HandleFunc("/members", h.album.ListAlbumMembers).Methods(http.MethodGet)
	scoped.HandleFunc("/handover", h.album.Handover).Methods(http.MethodPost)
	// Onboarding stays on the E2EE invite path so membership includes MK delivery
	scoped.HandleFunc("/members/me/profile-ct", h.album.UpdateMyProfileCT).Methods(http.MethodPut)
	scoped.HandleFunc("/members/me/accepted", h.album.AcceptAlbum).Methods(http.MethodPut)
	scoped.HandleFunc("/members/me/avatar/upload-url", h.avatar.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/members/me/avatar/confirm", h.avatar.Confirm).Methods(http.MethodPost)
	scoped.HandleFunc("/members/me/avatar", h.avatar.Remove).Methods(http.MethodDelete)
	scoped.HandleFunc("/avatars/{aid}/download-url", h.avatar.DownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/cover", h.cover.SetCover).Methods(http.MethodPut)
	scoped.HandleFunc("/cover/upload-url", h.cover.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/cover/confirm", h.cover.Confirm).Methods(http.MethodPost)
	scoped.HandleFunc("/covers/{cid}/download-url", h.cover.DownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/members/{token}", h.album.RemoveAlbumMember).Methods(http.MethodDelete)
	scoped.HandleFunc("/member-departures", h.album.Depart).Methods(http.MethodPost)
	// Member token bundle fetch keeps rotation targets pseudonymous
	scoped.Handle(
		"/members/{token}/prekey-bundle",
		h.limits.Middleware(prekey.KeyByRequesterAndMemberToken, 5, 60*time.Second)(
			http.HandlerFunc(h.prekey.GetPrekeyBundleByMemberToken),
		),
	).Methods(http.MethodGet)
	scoped.HandleFunc("/invites/existing-user", h.memberInvite.DeliverExistingUser).Methods(http.MethodPost)
	scoped.HandleFunc("/joins", h.memberInvite.JoinComplete).Methods(http.MethodPost)
	scoped.HandleFunc("/invite", h.invite.CreateInvite).Methods(http.MethodPost)
	scoped.HandleFunc("/invite-blob", h.invite.CreateInviteBlob).Methods(http.MethodPost)
	scoped.HandleFunc("/invite-blob", h.invite.GetInviteBlob).Methods(http.MethodGet)
	scoped.HandleFunc("/media/upload-url", h.media.RequestUploadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/media/confirm", h.media.ConfirmUpload).Methods(http.MethodPost)
	scoped.HandleFunc("/media", h.media.ListMedia).Methods(http.MethodGet)
	scoped.HandleFunc("/media/{mid}/download-url", h.media.RequestDownloadURL).Methods(http.MethodPost)
	scoped.HandleFunc("/media/{mid}/pending", h.media.AbortPendingUpload).Methods(http.MethodDelete)
	scoped.HandleFunc("/media/{mid}", h.media.DeleteMedia).Methods(http.MethodDelete)
	scoped.Handle(
		"/media/{mid}/removal-request",
		h.limits.StrictMiddleware(handler.KeyRemovalRequests, handler.MaxRemovalRequests, handler.RemovalRequestsWindow)(
			http.HandlerFunc(h.media.RequestRemoval),
		),
	).Methods(http.MethodPost)
	scoped.HandleFunc("/media/{mid}/removal-request", h.media.KeepMedia).Methods(http.MethodDelete)
	scoped.Handle(
		"/blocks",
		h.limits.StrictMiddleware(handler.KeyBlocks, handler.MaxBlocks, handler.BlocksWindow)(
			http.HandlerFunc(h.safety.Block),
		),
	).Methods(http.MethodPost)
	scoped.HandleFunc("/interactions", h.interaction.List).Methods(http.MethodGet)
	scoped.Handle(
		"/interactions",
		h.limits.StrictMiddleware(accountKeys.For("interaction-attempts"), handler.MaxInteractionAttempts, handler.InteractionLimiterWindow)(
			http.HandlerFunc(h.interaction.Create),
		),
	).Methods(http.MethodPost)
	scoped.Handle(
		"/interactions/remove-by-author",
		h.limits.StrictMiddleware(accountKeys.For("author-removals"), handler.MaxAuthorRemovals, handler.InteractionLimiterWindow)(
			http.HandlerFunc(h.interaction.RemoveByAuthor),
		),
	).Methods(http.MethodPost)
	scoped.Handle(
		"/interactions/{item}",
		h.limits.StrictMiddleware(accountKeys.For("interaction-deletes"), handler.MaxInteractionDeletes, handler.InteractionLimiterWindow)(
			http.HandlerFunc(h.interaction.Delete),
		),
	).Methods(http.MethodDelete)
	scoped.HandleFunc("/epoch", h.epoch.SetEpoch).Methods(http.MethodPost)
	scoped.HandleFunc("/epoch", h.epoch.GetCurrent).Methods(http.MethodGet)
	scoped.HandleFunc("/epoch/{n}/wrap", h.epoch.GetWrap).Methods(http.MethodGet)
	scoped.HandleFunc("/notes", h.authority.ListNotes).Methods(http.MethodGet)
	scoped.HandleFunc("/handovers", h.authority.ListHandovers).Methods(http.MethodGet)

	r.HandleFunc("/health", func(w http.ResponseWriter, _ *http.Request) {
		fmt.Fprintf(w, "OK")
	}).Methods(http.MethodGet)

	if cfg.DevMode {
		r.HandleFunc("/test/emit-event", h.ws.TestEmitEvent).Methods(http.MethodPost)
	}

	r.NotFoundHandler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		apierr.Write(w, r, apierr.NotFound("route not found"))
	})
	r.MethodNotAllowedHandler = http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		apierr.Write(w, r, &apierr.APIError{
			Code: "E_METHOD_NOT_ALLOWED", HTTPStatus: http.StatusMethodNotAllowed, Message: "method not allowed",
		})
	})

	return r
}
