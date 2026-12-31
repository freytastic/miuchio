package handler

import (
	"bytes"
	"encoding/json"
	"errors"
	"net/http"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/service"
)

// optionalBool tells an absent field from false, and refuses null
type optionalBool struct{ value *bool }

func (b *optionalBool) UnmarshalJSON(raw []byte) error {
	if bytes.Equal(raw, []byte("null")) {
		return errors.New("must be true or false")
	}
	return json.Unmarshal(raw, &b.value)
}

// Depart handles POST /albums/{id}/member-departures. Leaving states both
// personal choices, removing someone can only add moderation on top of theirs
func (h *AlbumHandler) Depart(w http.ResponseWriter, r *http.Request) {
	_, albumID, caller, ok := scopedCaller(w, r)
	if !ok {
		return
	}
	var req struct {
		Action                string       `json:"action"`
		MemberToken           []byte       `json:"member_token"`
		MemberGeneration      int          `json:"member_generation"`
		Generation            int          `json:"generation"`
		AdminTerm             *int         `json:"admin_term"`
		DeleteMedia           optionalBool `json:"delete_media"`
		DeleteInteractions    optionalBool `json:"delete_interactions"`
		RemoveAllInteractions optionalBool `json:"remove_all_interactions"`
	}
	if !readSmallBody(w, r, &req) {
		return
	}
	if len(req.MemberToken) != authority.TokenLen {
		apierr.Write(w, r, apierr.Validation("member_token must be 32 bytes of base64"))
		return
	}
	self := bytes.Equal(req.MemberToken, caller)
	personal := req.DeleteMedia.value != nil && req.DeleteInteractions.value != nil
	anyPersonal := req.DeleteMedia.value != nil || req.DeleteInteractions.value != nil
	d := repository.Departure{
		AlbumID:     albumID,
		CallerToken: caller,
		TargetToken: req.MemberToken,
		Expect: &repository.DepartureExpectation{
			CallerGeneration: req.Generation,
			TargetGeneration: req.MemberGeneration,
		},
	}
	switch {
	case req.Action == "leave" && self && personal && req.AdminTerm == nil && req.RemoveAllInteractions.value == nil:
		if *req.DeleteMedia.value {
			d.Media = repository.DeleteMedia
		}
		d.DeleteInteractions = req.DeleteInteractions.value
	case req.Action == "remove" && !self && !anyPersonal && req.AdminTerm != nil:
		d.Media = repository.PreferredMedia
		d.RemoveAllInteractions = req.RemoveAllInteractions.value != nil && *req.RemoveAllInteractions.value
		d.Expect.AdminTerm = req.AdminTerm
	default:
		apierr.Write(w, r, apierr.Validation("the choices do not fit this action"))
		return
	}
	res, err := h.albumService.Depart(r.Context(), d)
	h.finishRemoval(w, r, albumID, req.MemberToken, res, err)
}

func removalErr(err error) error {
	switch {
	case errors.Is(err, service.ErrLastAdmin):
		return apierr.Forbidden("cannot remove the last remaining admin; delete the album instead")
	case errors.Is(err, service.ErrMemberNotFound):
		return apierr.NotFound("no such member in this album")
	case errors.Is(err, service.ErrCallerRevoked):
		return apierr.MemberRevoked("your access to this album has been revoked")
	case errors.Is(err, service.ErrUnauthorized):
		return apierr.Forbidden("only the admin can remove another member")
	case errors.Is(err, repository.ErrMembershipChanged):
		return apierr.MembershipChanged("the membership changed ; refresh the album")
	case errors.Is(err, repository.ErrOwnerChanged):
		return apierr.OwnerChanged("the album owner changed")
	}
	return apierr.Internal("failed to remove member").WithCause(err)
}
