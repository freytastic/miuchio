package ws

import (
	"encoding/json"
	"fmt"

	"github.com/google/uuid"
)

const (
	EventEpochChanged        = "e2ee.epoch_changed"
	EventManifestUpdated     = "e2ee.manifest_updated"
	EventMemberAdded         = "e2ee.member_added"
	EventMemberRevoked       = "e2ee.member_revoked"
	EventMemberUpdated       = "e2ee.member_updated"
	EventAdminChanged        = "e2ee.admin_changed"
	EventMediaAdded          = "e2ee.media_added"
	EventMediaDeleted        = "e2ee.media_deleted"
	EventAlbumDeleted        = "e2ee.album_deleted"
	EventAlbumUpdated        = "e2ee.album_updated"
	EventOPKLow              = "e2ee.opk_low"
	EventInteractionsChanged = "e2ee.interactions_changed"
)

var allowedEventTypes = map[string]struct{}{
	EventEpochChanged:        {},
	EventManifestUpdated:     {},
	EventMemberAdded:         {},
	EventMemberRevoked:       {},
	EventMemberUpdated:       {},
	EventAdminChanged:        {},
	EventMediaAdded:          {},
	EventMediaDeleted:        {},
	EventAlbumDeleted:        {},
	EventAlbumUpdated:        {},
	EventOPKLow:              {},
	EventInteractionsChanged: {},
}

// Event is the JSON frame sent over the WebSocket
type Event struct {
	Type    string          `json:"type"`
	Payload json.RawMessage `json:"payload"`
}

// MediaDeleted names the upload behind each media id, since an id can be
// reused before a delayed event arrives
func MediaDeleted(albumID uuid.UUID, mediaIDs, uploadIDs []uuid.UUID) map[string]any {
	out := map[string]any{"album_id": albumID.String(), "media_ids": mediaIDs}
	if len(uploadIDs) == len(mediaIDs) {
		out["upload_ids"] = uploadIDs
	}
	return out
}

// NewEvent constructs a validated Event. Returns an error for unknown type
func NewEvent(typ string, payload any) (Event, error) {
	if _, ok := allowedEventTypes[typ]; !ok {
		return Event{}, fmt.Errorf("ws: unknown event type %q", typ)
	}
	b, err := json.Marshal(payload)
	if err != nil {
		return Event{}, err
	}
	return Event{Type: typ, Payload: b}, nil
}
