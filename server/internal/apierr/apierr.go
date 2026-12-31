package apierr

import (
	"errors"
	"fmt"
	"net/http"
)

type APIError struct {
	Code       string         `json:"code"`
	Message    string         `json:"message"`
	Detail     map[string]any `json:"detail,omitempty"`
	HTTPStatus int            `json:"-"`
	Cause      error          `json:"-"`
}

func (e *APIError) Error() string {
	if e.Cause != nil {
		return fmt.Sprintf("%s: %s: %v", e.Code, e.Message, e.Cause)
	}
	return fmt.Sprintf("%s: %s", e.Code, e.Message)
}

func (e *APIError) Unwrap() error { return e.Cause }

func (e *APIError) WithCause(cause error) *APIError {
	cp := *e
	cp.Cause = cause
	return &cp
}

func (e *APIError) WithDetail(d map[string]any) *APIError {
	cp := *e
	cp.Detail = d
	return &cp
}

func (e *APIError) WithMessage(msg string) *APIError {
	cp := *e
	cp.Message = msg
	return &cp
}

func IsCode(err error, code string) bool {
	var ae *APIError
	if !errors.As(err, &ae) {
		return false
	}
	return ae.Code == code
}

func Validation(message string) *APIError {
	return &APIError{Code: "E_VALIDATION", HTTPStatus: http.StatusBadRequest, Message: message}
}

func Auth(message string) *APIError {
	return &APIError{Code: "E_AUTH", HTTPStatus: http.StatusUnauthorized, Message: message}
}

// SessionMoved tells a phone a restore elsewhere ended its session, so it
// clears itself rather than signing in again over stale keys
func SessionMoved() *APIError {
	return &APIError{Code: "E_SESSION_MOVED", HTTPStatus: http.StatusUnauthorized, Message: "account moved to another phone"}
}

// UpdateRequired carries the oldest build still served, so the app stays
// blocked offline and unblocks itself once updated
func UpdateRequired(minBuild int) *APIError {
	return &APIError{Code: "E_UPDATE_REQUIRED", HTTPStatus: http.StatusUpgradeRequired, Message: "this app version is no longer supported",
		Detail: map[string]any{"min_build": minBuild}}
}

func Forbidden(message string) *APIError {
	return &APIError{Code: "E_FORBIDDEN", HTTPStatus: http.StatusForbidden, Message: message}
}

func NotMember(message string) *APIError {
	return &APIError{Code: "E_NOT_MEMBER", HTTPStatus: http.StatusForbidden, Message: message}
}

func MemberRevoked(message string) *APIError {
	return &APIError{Code: "E_MEMBER_REVOKED", HTTPStatus: http.StatusForbidden, Message: message}
}

func NotFound(message string) *APIError {
	return &APIError{Code: "E_NOT_FOUND", HTTPStatus: http.StatusNotFound, Message: message}
}

func Conflict(message string) *APIError {
	return &APIError{Code: "E_CONFLICT", HTTPStatus: http.StatusConflict, Message: message}
}

// Detail carries the member_token and generation the note must name
func MemberTokenMismatch(message string) *APIError {
	return &APIError{Code: "E_MEMBER_TOKEN_MISMATCH", HTTPStatus: http.StatusConflict, Message: message}
}

func SuccessorIneligible(message string) *APIError {
	return &APIError{Code: "E_SUCCESSOR_INELIGIBLE", HTTPStatus: http.StatusConflict, Message: message}
}

func AlbumFull(message string) *APIError {
	return &APIError{Code: "E_ALBUM_FULL", HTTPStatus: http.StatusConflict, Message: message}
}

func QuotaExceeded(message string) *APIError {
	return &APIError{Code: "E_QUOTA_EXCEEDED", HTTPStatus: http.StatusConflict, Message: message}
}

func TooLarge(message string) *APIError {
	return &APIError{Code: "E_TOO_LARGE", HTTPStatus: http.StatusRequestEntityTooLarge, Message: message}
}

// UploadChanged means the photo is gone or is now a different upload
func UploadChanged(message string) *APIError {
	return &APIError{Code: "E_UPLOAD_CHANGED", HTTPStatus: http.StatusConflict, Message: message}
}

func MembershipChanged(message string) *APIError {
	return &APIError{Code: "E_MEMBERSHIP_CHANGED", HTTPStatus: http.StatusConflict, Message: message}
}

func OwnerChanged(message string) *APIError {
	return &APIError{Code: "E_OWNER_CHANGED", HTTPStatus: http.StatusConflict, Message: message}
}

func MemberActive(message string) *APIError {
	return &APIError{Code: "E_MEMBER_ACTIVE", HTTPStatus: http.StatusConflict, Message: message}
}

func InteractionReused(message string) *APIError {
	return &APIError{Code: "E_INTERACTION_REUSED", HTTPStatus: http.StatusConflict, Message: message}
}

func InteractionDeleted(message string) *APIError {
	return &APIError{Code: "E_INTERACTION_DELETED", HTTPStatus: http.StatusConflict, Message: message}
}

func InteractionLimit(message string) *APIError {
	return &APIError{Code: "E_INTERACTION_LIMIT", HTTPStatus: http.StatusConflict, Message: message}
}

// CursorStale asks for a fresh snapshot before anything is sent again
func CursorStale(message string) *APIError {
	return &APIError{Code: "E_CURSOR_STALE", HTTPStatus: http.StatusConflict, Message: message}
}

func InteractionsUnavailable(message string) *APIError {
	return &APIError{Code: "E_INTERACTIONS_UNAVAILABLE", HTTPStatus: http.StatusServiceUnavailable, Message: message}
}

// InteractionsPaused refuses only new ones, reading and deleting still work
func InteractionsPaused(message string) *APIError {
	return &APIError{Code: "E_INTERACTIONS_PAUSED", HTTPStatus: http.StatusServiceUnavailable, Message: message}
}

func PushUnavailable(message string) *APIError {
	return &APIError{Code: "E_PUSH_UNAVAILABLE", HTTPStatus: http.StatusServiceUnavailable, Message: message}
}

func StorageFull(message string) *APIError {
	return &APIError{Code: "E_STORAGE_FULL", HTTPStatus: http.StatusConflict, Message: message}
}

func OPKExhausted(message string) *APIError {
	return &APIError{Code: "E_OPK_EXHAUSTED", HTTPStatus: http.StatusConflict, Message: message}
}

func EpochReplay(message string) *APIError {
	return &APIError{Code: "E_EPOCH_REPLAY", HTTPStatus: http.StatusConflict, Message: message}
}

func MemberSetDrift(message string) *APIError {
	return &APIError{Code: "E_MEMBER_SET_DRIFT", HTTPStatus: http.StatusConflict, Message: message}
}

func EpochPendingRotation(message string) *APIError {
	return &APIError{Code: "E_EPOCH_PENDING_ROTATION", HTTPStatus: http.StatusConflict, Message: message}
}

func InviteExpired(message string) *APIError {
	return &APIError{Code: "E_INVITE_EXPIRED", HTTPStatus: http.StatusGone, Message: message}
}

func InviteConsumed(message string) *APIError {
	return &APIError{Code: "E_INVITE_CONSUMED", HTTPStatus: http.StatusGone, Message: message}
}

func AccountDeleting(message string) *APIError {
	return &APIError{Code: "E_ACCOUNT_DELETING", HTTPStatus: http.StatusConflict, Message: message}
}

func Blocked(message string) *APIError {
	return &APIError{Code: "E_BLOCKED", HTTPStatus: http.StatusForbidden, Message: message}
}

func DeletionPlanStale(message string) *APIError {
	return &APIError{Code: "E_DELETION_PLAN_STALE", HTTPStatus: http.StatusConflict, Message: message}
}

func DeletionAbandoned(message string) *APIError {
	return &APIError{Code: "E_DELETION_ABANDONED", HTTPStatus: http.StatusConflict, Message: message}
}

func DeletionAccepted(message string) *APIError {
	return &APIError{Code: "E_DELETION_ACCEPTED", HTTPStatus: http.StatusConflict, Message: message}
}

func SigInvalid(message string) *APIError {
	return &APIError{Code: "E_SIG_INVALID", HTTPStatus: http.StatusBadRequest, Message: message}
}

func ManifestTamper(message string) *APIError {
	return &APIError{Code: "E_MANIFEST_TAMPER", HTTPStatus: http.StatusBadRequest, Message: message}
}

func RateLimited(message string) *APIError {
	return &APIError{Code: "E_RATE_LIMITED", HTTPStatus: http.StatusTooManyRequests, Message: message}
}

func TsSkew(message string) *APIError {
	return &APIError{Code: "E_TS_SKEW", HTTPStatus: http.StatusBadRequest, Message: message}
}

func TsNotMonotonic(message string) *APIError {
	return &APIError{Code: "E_TS_NOT_MONOTONIC", HTTPStatus: http.StatusConflict, Message: message}
}

func IdentityAlreadySet(message string) *APIError {
	return &APIError{Code: "E_IDENTITY_ALREADY_SET", HTTPStatus: http.StatusConflict, Message: message}
}

func IdentityNotSet(message string) *APIError {
	return &APIError{Code: "E_IDENTITY_NOT_SET", HTTPStatus: http.StatusConflict, Message: message}
}

func OPKIndexTaken(message string) *APIError {
	return &APIError{Code: "E_OPK_INDEX_TAKEN", HTTPStatus: http.StatusConflict, Message: message}
}

func Internal(message string) *APIError {
	return &APIError{Code: "E_INTERNAL", HTTPStatus: http.StatusInternalServerError, Message: message}
}

func NotImplemented(message string) *APIError {
	return &APIError{Code: "E_NOT_IMPLEMENTED", HTTPStatus: http.StatusNotImplemented, Message: message}
}
