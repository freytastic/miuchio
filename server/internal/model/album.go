package model

import (
	"time"

	"github.com/google/uuid"
)

type Album struct {
	ID        uuid.UUID `json:"id"`
	NameCT    []byte    `json:"name_ct"`
	CreatedAt time.Time `json:"created_at"`
	UpdatedAt time.Time `json:"updated_at"`
}

type AlbumMember struct {
	AlbumID     uuid.UUID  `json:"album_id"`
	MemberToken []byte     `json:"member_token"`
	Role        string     `json:"role"`
	RevokedAt   *time.Time `json:"revoked_at,omitempty"`
}

type AlbumWithMemberInfo struct {
	Album
	UserRole    string `json:"user_role"`
	MemberToken []byte `json:"member_token"`
	Joins       int    `json:"joins"`
	// The person accepted this stay on their phone
	Accepted bool `json:"accepted"`
	Summary  AlbumSummary
	// Nil while the newest photo leads
	Cover *CoverRef
}

type AlbumSummary struct {
	MediaCount        int
	ActiveMemberCount int
	LatestActivityAt  *time.Time
	MediaGeneration   int64
	// Nil until the server is set up for comments and hearts
	InteractionGeneration *int64
	RotationRequired      bool
	PreviewMedia          []PreviewMedia
	MemberPreviews        []MemberPreview
	// Only the owner sees requests
	RemovalRequests []RemovalRequest
	// Your photos the owner removed
	OwnerRemovals []OwnerRemoval
}

type RemovalRequest struct {
	ID             uuid.UUID
	MediaID        uuid.UUID
	UploadID       uuid.UUID
	RequesterToken []byte
	CreatedAt      time.Time
}

// The exact size of a time sealed by a phone
const TimeCTLen = 41

type OwnerRemoval struct {
	UploadID  uuid.UUID
	CreatedAt time.Time
}

type PreviewMedia struct {
	MediaID        uuid.UUID
	EpochTag       int
	ThumbWrapNonce []byte
	ThumbWrapTagCT []byte
	ThumbSize      int64
	ThumbSHA256    []byte
}

// Excludes identity keys bcs shelf previews are not trust verified
type MemberPreview struct {
	MemberToken []byte
	NameCT      []byte
	// When they were added, sealed by the owner. Null from an older app
	TimeCT []byte
	Avatar *AvatarRef
}

// MemberProfile holds the public bytes members need to render each other. The
// name and the avatar key are sealed under the album MK
type MemberProfile struct {
	IKPub  []byte     `json:"ik_pub"`
	LKPub  []byte     `json:"lk_pub"`
	NameCT []byte     `json:"name_ct,omitempty"`
	Avatar *AvatarRef `json:"-"`
}

type MemberWithProfile struct {
	MemberToken []byte `json:"member_token"`
	Role        string `json:"role"`
	Revoked     bool   `json:"revoked"`
	// Rises on every re add of the same token
	Generation int `json:"generation"`
	// True once the member proved they installed this membership's keys
	Joined   bool          `json:"joined"`
	JoinedAt time.Time     `json:"joined_at"`
	Profile  MemberProfile `json:"profile"`
}
