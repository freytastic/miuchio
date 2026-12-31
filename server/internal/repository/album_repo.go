package repository

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"time"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrAlbumNotFound  = errors.New("album not found")
	ErrMemberNotFound = errors.New("member not found in album")
	ErrMemberRevoked  = errors.New("member is revoked from album")
	ErrLastAdmin      = errors.New("cannot remove the last remaining admin")
	ErrCallerRevoked  = errors.New("caller was revoked before the operation committed")
)

type AlbumRepository struct {
	DB           *pgxpool.Pool
	linker       *userlink.Hasher
	interactions *InteractionVault
}

func NewAlbumRepository(db *pgxpool.Pool, linker *userlink.Hasher) *AlbumRepository {
	if linker == nil {
		panic("AlbumRepository: linker is required")
	}
	return &AlbumRepository{DB: db, linker: linker}
}

func (r *AlbumRepository) SetInteractions(v *InteractionVault) { r.interactions = v }

func newMemberToken() ([]byte, error) {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		return nil, err
	}
	return b, nil
}

// CreateWithAdmin creates the album, the creator's member_token, the identity
// bridge row and the admin membership in one transaction
func (r *AlbumRepository) CreateWithAdmin(ctx context.Context, nameCT []byte, creatorUserID uuid.UUID) (*model.Album, []byte, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return nil, nil, err
	}
	defer tx.Rollback(ctx)

	// FOR SHARE holds off the deletion job's final step until this commits
	var deleting bool
	err = tx.QueryRow(ctx,
		`SELECT deleting_at IS NOT NULL FROM users WHERE id = $1 FOR SHARE`, creatorUserID,
	).Scan(&deleting)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, nil, ErrUserNotFound
	}
	if err != nil {
		return nil, nil, err
	}
	if deleting {
		return nil, nil, ErrAccountDeleting
	}

	// Sequence empty albums created within the same hour
	a := &model.Album{ID: uuid.New(), NameCT: nameCT}
	err = tx.QueryRow(ctx,
		`INSERT INTO albums (id, name_ct, last_activity_seq)
		 VALUES ($1, $2, nextval('album_activity_seq'))
		 RETURNING created_at, updated_at`,
		a.ID, a.NameCT,
	).Scan(&a.CreatedAt, &a.UpdatedAt)
	if err != nil {
		return nil, nil, err
	}

	token, err := newMemberToken()
	if err != nil {
		return nil, nil, err
	}
	handle := r.linker.Hash(creatorUserID)
	sealed, err := r.linker.Seal(creatorUserID, token)
	if err != nil {
		return nil, nil, err
	}

	_, err = tx.Exec(ctx,
		`INSERT INTO album_member_identities (member_token, user_handle, user_id_enc, album_id)
		 VALUES ($1, $2, $3, $4)`,
		token, handle, sealed, a.ID)
	if err != nil {
		return nil, nil, err
	}

	_, err = tx.Exec(ctx,
		`INSERT INTO album_members (album_id, member_token, role, acked_joins, accepted_joins) VALUES ($1, $2, 'admin', 1, 1)`,
		a.ID, token)
	if err != nil {
		return nil, nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, nil, err
	}
	return a, token, nil
}

func (r *AlbumRepository) GetByID(ctx context.Context, id uuid.UUID) (*model.Album, error) {
	var a model.Album
	err := r.DB.QueryRow(ctx,
		`SELECT id, name_ct, created_at, updated_at FROM albums WHERE id = $1`, id,
	).Scan(&a.ID, &a.NameCT, &a.CreatedAt, &a.UpdatedAt)
	if err == pgx.ErrNoRows {
		return nil, ErrAlbumNotFound
	}
	if err != nil {
		return nil, err
	}
	return &a, nil
}

// ListForUser returns authorized shelf summaries in confirm order
// Aggregates repeat membership checks because the route has no album context
func (r *AlbumRepository) ListForUser(ctx context.Context, userID uuid.UUID) ([]model.AlbumWithMemberInfo, error) {
	handle := r.linker.Hash(userID)
	rows, err := r.DB.Query(ctx, `
		SELECT a.id, a.name_ct, a.created_at, a.updated_at, a.media_generation,
		       a.interaction_generation, am.role, ami.member_token, am.joins,
		       am.accepted_joins = am.joins,
		       COALESCE(stats.media_count, 0),
		       stats.latest_activity_at,
		       COALESCE(members.active_count, 0),
		       `+RotationRequiredExpr("a.id")+`,
		       cov.cover_id, cov.set_by, cov.media_id,
		       cov.blob_size, cov.blob_sha256, cov.key_ct
		FROM albums a
		JOIN album_member_identities ami ON ami.album_id = a.id
		JOIN album_members am ON am.album_id = a.id AND am.member_token = ami.member_token
		LEFT JOIN album_covers cov ON cov.album_id = a.id AND cov.confirmed = TRUE
		LEFT JOIN LATERAL (
		    SELECT COUNT(*) AS media_count,
		           MAX(m.created_at) AS latest_activity_at
		    FROM media m WHERE m.album_id = a.id AND m.confirmed = TRUE
		) stats ON TRUE
		LEFT JOIN LATERAL (
		    SELECT COUNT(*) AS active_count
		    FROM album_members x
		    WHERE x.album_id = a.id AND x.revoked_at IS NULL
		) members ON TRUE
		WHERE ami.user_handle = $1 AND am.revoked_at IS NULL
		ORDER BY a.last_activity_seq DESC NULLS LAST,
		         COALESCE(stats.latest_activity_at, a.created_at) DESC,
		         a.created_at DESC, a.id`,
		handle)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	var out []model.AlbumWithMemberInfo
	ids := []uuid.UUID{}
	for rows.Next() {
		var a model.AlbumWithMemberInfo
		var cov coverColumns
		var interactions int64
		if err := rows.Scan(&a.ID, &a.NameCT, &a.CreatedAt, &a.UpdatedAt,
			&a.Summary.MediaGeneration, &interactions, &a.UserRole, &a.MemberToken, &a.Joins, &a.Accepted,
			&a.Summary.MediaCount, &a.Summary.LatestActivityAt,
			&a.Summary.ActiveMemberCount, &a.Summary.RotationRequired,
			&cov.id, &cov.setBy, &cov.mediaID, &cov.size, &cov.sha, &cov.keyCT); err != nil {
			return nil, err
		}
		a.Cover = cov.ref()
		if r.interactions.SetUp() {
			a.Summary.InteractionGeneration = &interactions
		}
		out = append(out, a)
		ids = append(ids, a.ID)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if len(out) == 0 {
		return out, nil
	}

	previews, err := r.previewMediaFor(ctx, handle, ids)
	if err != nil {
		return nil, err
	}
	members, err := r.memberPreviewsFor(ctx, handle, ids)
	if err != nil {
		return nil, err
	}
	requests, err := r.removalRequestsFor(ctx, handle, ids)
	if err != nil {
		return nil, err
	}
	removals, err := r.ownerRemovalsFor(ctx, handle, ids)
	if err != nil {
		return nil, err
	}
	for i := range out {
		out[i].Summary.PreviewMedia = previews[out[i].ID]
		out[i].Summary.MemberPreviews = members[out[i].ID]
		out[i].Summary.RemovalRequests = requests[out[i].ID]
		out[i].Summary.OwnerRemovals = removals[out[i].ID]
	}
	return out, nil
}

func (r *AlbumRepository) removalRequestsFor(ctx context.Context, handle []byte, ids []uuid.UUID) (map[uuid.UUID][]model.RemovalRequest, error) {
	rows, err := r.DB.Query(ctx, `
		SELECT rr.album_id, rr.id, rr.media_id, m.reservation_id, rr.requester_token, rr.created_at
		FROM removal_requests rr
		JOIN media m ON m.id = rr.media_id
		JOIN album_member_identities ami ON ami.album_id = rr.album_id
		JOIN album_members am ON am.album_id = rr.album_id AND am.member_token = ami.member_token
		WHERE ami.user_handle = $1 AND am.revoked_at IS NULL AND am.role = 'admin'
		  AND rr.album_id = ANY($2)
		ORDER BY rr.created_at, rr.media_id`,
		handle, ids)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := map[uuid.UUID][]model.RemovalRequest{}
	for rows.Next() {
		var albumID uuid.UUID
		var q model.RemovalRequest
		if err := rows.Scan(&albumID, &q.ID, &q.MediaID, &q.UploadID, &q.RequesterToken, &q.CreatedAt); err != nil {
			return nil, err
		}
		out[albumID] = append(out[albumID], q)
	}
	return out, rows.Err()
}

func (r *AlbumRepository) ownerRemovalsFor(ctx context.Context, handle []byte, ids []uuid.UUID) (map[uuid.UUID][]model.OwnerRemoval, error) {
	rows, err := r.DB.Query(ctx, `
		SELECT o.album_id, o.upload_id, o.created_at
		FROM owner_removals o
		JOIN album_member_identities ami ON ami.album_id = o.album_id AND ami.member_token = o.uploader_token
		JOIN album_members am ON am.album_id = o.album_id AND am.member_token = o.uploader_token
		WHERE ami.user_handle = $1 AND am.revoked_at IS NULL AND o.album_id = ANY($2)
		  AND o.created_at >= $3
		ORDER BY o.created_at, o.upload_id`,
		handle, ids, time.Now().Add(-OwnerRemovalRetention))
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := map[uuid.UUID][]model.OwnerRemoval{}
	for rows.Next() {
		var albumID uuid.UUID
		var o model.OwnerRemoval
		if err := rows.Scan(&albumID, &o.UploadID, &o.CreatedAt); err != nil {
			return nil, err
		}
		out[albumID] = append(out[albumID], o)
	}
	return out, rows.Err()
}

// Use confirm order bcs media timestamps are hour quantized
func (r *AlbumRepository) previewMediaFor(ctx context.Context, handle []byte, ids []uuid.UUID) (map[uuid.UUID][]model.PreviewMedia, error) {
	rows, err := r.DB.Query(ctx, `
		SELECT m.album_id, m.id, m.epoch_tag, m.thumb_wrap_nonce,
		       m.thumb_wrap_tag_ct, m.thumb_size, m.thumb_sha256
		FROM albums a
		JOIN album_member_identities ami ON ami.album_id = a.id
		JOIN album_members am ON am.album_id = a.id AND am.member_token = ami.member_token
		LEFT JOIN album_covers cov ON cov.album_id = a.id AND cov.confirmed = TRUE
		JOIN LATERAL (
		    SELECT * FROM media mm
		    WHERE mm.album_id = a.id AND mm.confirmed = TRUE
		      AND mm.thumb_wrap_nonce IS NOT NULL
		    -- A chosen photo leads, the newest follow it
		    ORDER BY mm.id = cov.media_id DESC NULLS LAST,
		             mm.album_seq DESC NULLS LAST, mm.id DESC
		    LIMIT 3
		) m ON TRUE
		WHERE ami.user_handle = $1 AND am.revoked_at IS NULL AND a.id = ANY($2)`,
		handle, ids)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := map[uuid.UUID][]model.PreviewMedia{}
	for rows.Next() {
		var albumID uuid.UUID
		var p model.PreviewMedia
		if err := rows.Scan(&albumID, &p.MediaID, &p.EpochTag, &p.ThumbWrapNonce,
			&p.ThumbWrapTagCT, &p.ThumbSize, &p.ThumbSHA256); err != nil {
			return nil, err
		}
		out[albumID] = append(out[albumID], p)
	}
	return out, rows.Err()
}

// Clients treat previews as a roster, so the limit must cover the invite cap
const MemberPreviewLimit = 10

// Stable join order avoids ranking members by activity
func (r *AlbumRepository) memberPreviewsFor(ctx context.Context, handle []byte, ids []uuid.UUID) (map[uuid.UUID][]model.MemberPreview, error) {
	rows, err := r.DB.Query(ctx, `
		SELECT p.album_id, p.member_token, p.name_ct, p.time_ct,
		       av.avatar_id, av.blob_size, av.blob_sha256, av.key_ct
		FROM albums a
		JOIN album_member_identities ami ON ami.album_id = a.id
		JOIN album_members am ON am.album_id = a.id AND am.member_token = ami.member_token
		JOIN LATERAL (
		    SELECT x.album_id, x.member_token, x.name_ct, x.time_ct
		    FROM album_members x
		    JOIN album_member_identities xi ON xi.member_token = x.member_token
		    WHERE x.album_id = a.id AND x.revoked_at IS NULL
		    ORDER BY xi.joined_at ASC, x.member_token ASC
		    LIMIT $3
		) p ON TRUE
		LEFT JOIN member_avatars av ON av.album_id = p.album_id
		    AND av.member_token = p.member_token AND av.confirmed = TRUE
		WHERE ami.user_handle = $1 AND am.revoked_at IS NULL AND a.id = ANY($2)`,
		handle, ids, MemberPreviewLimit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()

	out := map[uuid.UUID][]model.MemberPreview{}
	for rows.Next() {
		var albumID uuid.UUID
		var m model.MemberPreview
		var av avatarColumns
		if err := rows.Scan(&albumID, &m.MemberToken, &m.NameCT, &m.TimeCT,
			&av.id, &av.size, &av.sha, &av.keyCT); err != nil {
			return nil, err
		}
		m.Avatar = av.ref()
		out[albumID] = append(out[albumID], m)
	}
	return out, rows.Err()
}

// LookupMember backs middleware.RequireMember. Returns ErrMemberNotFound or
// ErrMemberRevoked
func (r *AlbumRepository) LookupMember(ctx context.Context, userID uuid.UUID, albumID uuid.UUID) ([]byte, string, error) {
	var token []byte
	var role string
	var revoked *string
	err := r.DB.QueryRow(ctx, `
		SELECT ami.member_token, am.role, am.revoked_at::text
		FROM album_member_identities ami
		JOIN album_members am ON am.album_id = ami.album_id AND am.member_token = ami.member_token
		WHERE ami.user_handle = $1 AND ami.album_id = $2`,
		r.linker.Hash(userID), albumID,
	).Scan(&token, &role, &revoked)
	if err == pgx.ErrNoRows {
		return nil, "", ErrMemberNotFound
	}
	if err != nil {
		return nil, "", err
	}
	if revoked != nil {
		return nil, "", ErrMemberRevoked
	}
	return token, role, nil
}

// Test fixture only because this bypasses X3DH key delivery
func (r *AlbumRepository) AddMember(ctx context.Context, albumID, userID uuid.UUID, role string) ([]byte, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return nil, err
	}
	defer tx.Rollback(ctx)

	token, err := newMemberToken()
	if err != nil {
		return nil, err
	}
	handle := r.linker.Hash(userID)
	sealed, err := r.linker.Seal(userID, token)
	if err != nil {
		return nil, err
	}

	_, err = tx.Exec(ctx,
		`INSERT INTO album_member_identities (member_token, user_handle, user_id_enc, album_id) VALUES ($1, $2, $3, $4)`,
		token, handle, sealed, albumID)
	if err != nil {
		return nil, err
	}

	_, err = tx.Exec(ctx,
		`INSERT INTO album_members (album_id, member_token, role) VALUES ($1, $2, $3)`,
		albumID, token, role)
	if err != nil {
		return nil, err
	}

	if err := tx.Commit(ctx); err != nil {
		return nil, err
	}
	return token, nil
}

func (r *AlbumRepository) ListMembers(ctx context.Context, albumID uuid.UUID) ([]model.MemberWithProfile, error) {
	// Open sealed user links before the bulk public key lookup
	rows, err := r.DB.Query(ctx, `
		SELECT
			am.member_token,
			am.role,
			am.revoked_at IS NOT NULL,
			am.joins,
			am.acked_joins = am.joins,
			ami.joined_at,
			ami.user_id_enc,
			-- Someone who left is shown without a name, so it is not served
			CASE WHEN am.revoked_at IS NULL THEN am.name_ct END,
			av.avatar_id, av.blob_size, av.blob_sha256, av.key_ct
		FROM album_members am
		JOIN album_member_identities ami ON ami.member_token = am.member_token
		LEFT JOIN member_avatars av ON av.album_id = am.album_id
		    AND av.member_token = am.member_token AND av.confirmed = TRUE
		WHERE am.album_id = $1
		ORDER BY ami.joined_at ASC`,
		albumID)
	if err != nil {
		return nil, err
	}
	type pending struct {
		idx    int
		userID uuid.UUID
	}
	var members []model.MemberWithProfile
	var pendings []pending
	for rows.Next() {
		var m model.MemberWithProfile
		var sealed []byte
		var av avatarColumns
		if err := rows.Scan(
			&m.MemberToken,
			&m.Role,
			&m.Revoked,
			&m.Generation,
			&m.Joined,
			&m.JoinedAt,
			&sealed,
			&m.Profile.NameCT,
			&av.id, &av.size, &av.sha, &av.keyCT,
		); err != nil {
			rows.Close()
			return nil, err
		}
		m.Profile.Avatar = av.ref()
		userID, err := r.linker.Open(sealed, m.MemberToken)
		if err != nil {
			// Skip invalid user link seals instead of failing the full roster
			continue
		}
		pendings = append(pendings, pending{idx: len(members), userID: userID})
		members = append(members, m)
	}
	rows.Close()
	if len(members) == 0 {
		return members, nil
	}

	ids := make([]uuid.UUID, len(pendings))
	for i, p := range pendings {
		ids[i] = p.userID
	}
	pubRows, err := r.DB.Query(ctx,
		`SELECT id, ik_pub, lk_pub FROM users WHERE id = ANY($1)`, ids)
	if err != nil {
		return nil, err
	}
	defer pubRows.Close()
	pubs := make(map[uuid.UUID]struct{ IK, LK []byte }, len(ids))
	for pubRows.Next() {
		var id uuid.UUID
		var ik, lk []byte
		if err := pubRows.Scan(&id, &ik, &lk); err != nil {
			return nil, err
		}
		pubs[id] = struct{ IK, LK []byte }{ik, lk}
	}
	for _, p := range pendings {
		if pk, ok := pubs[p.userID]; ok {
			members[p.idx].Profile.IKPub = pk.IK
			members[p.idx].Profile.LKPub = pk.LK
		}
	}
	return members, nil
}

// Stores the caller's encrypted display name as opaque bytes
func (r *AlbumRepository) UpdateMemberNameCT(ctx context.Context, albumID uuid.UUID, memberToken, nameCT []byte) error {
	_, err := r.DB.Exec(ctx,
		`UPDATE album_members SET name_ct = $1 WHERE album_id = $2 AND member_token = $3`,
		nameCT, albumID, memberToken,
	)
	return err
}

// AcceptAlbum only counts for the stay the phone names, so being added again
// has to be accepted again
func (r *AlbumRepository) AcceptAlbum(ctx context.Context, albumID uuid.UUID, memberToken []byte, generation int) error {
	tag, err := r.DB.Exec(ctx,
		`UPDATE album_members SET accepted_joins = joins
		 WHERE album_id = $1 AND member_token = $2 AND joins = $3 AND revoked_at IS NULL`,
		albumID, memberToken, generation)
	if err == nil && tag.RowsAffected() == 0 {
		return ErrMembershipChanged
	}
	return err
}

// What revocation does with the departing member's photos
type DepartingMedia int

const (
	KeepMedia DepartingMedia = iota
	DeleteMedia
	// Follows the member's own setting, for removals they didn't start
	PreferredMedia
)

type Departure struct {
	AlbumID     uuid.UUID
	CallerToken []byte
	TargetToken []byte
	Media       DepartingMedia
	// Nil follows the member's own setting
	DeleteInteractions *bool
	// The owner also clears what the member chose to keep
	RemoveAllInteractions bool
	// What the caller saw, rechecked under the lock. Nil on the older route
	Expect *DepartureExpectation
}

type DepartureExpectation struct {
	CallerGeneration int
	TargetGeneration int
	// Nil when leaving
	AdminTerm *int
}

type Revocation struct {
	Role           string
	AlreadyRevoked bool
	Media          MediaRemoval
}

// RevokeMemberTx serves the older removal route, where comments and hearts
// always follow the departing member's setting
func (r *AlbumRepository) RevokeMemberTx(ctx context.Context, albumID uuid.UUID, callerToken, targetToken []byte, media DepartingMedia) (Revocation, error) {
	return r.DepartTx(ctx, Departure{
		AlbumID: albumID, CallerToken: callerToken, TargetToken: targetToken, Media: media,
	})
}

// Serializes revocation with rotation and upload reservation on the album lock
// Caller state and the last admin guard are rechecked inside the transaction
func (r *AlbumRepository) DepartTx(ctx context.Context, d Departure) (Revocation, error) {
	albumID, callerToken, targetToken := d.AlbumID, d.CallerToken, d.TargetToken
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return Revocation{}, err
	}
	defer tx.Rollback(ctx)

	var locked uuid.UUID
	err = tx.QueryRow(ctx, `SELECT id FROM albums WHERE id = $1 FOR UPDATE`, albumID).Scan(&locked)
	if err == pgx.ErrNoRows {
		return Revocation{}, ErrAlbumNotFound
	}
	if err != nil {
		return Revocation{}, err
	}

	// Caller must still be an active member at commit time, and still the
	// admin to remove anyone else, since a handover can demote them meanwhile
	var callerRole string
	var callerRevoked bool
	err = tx.QueryRow(ctx,
		`SELECT role, revoked_at IS NOT NULL FROM album_members
		 WHERE album_id = $1 AND member_token = $2`,
		albumID, callerToken,
	).Scan(&callerRole, &callerRevoked)
	if err == pgx.ErrNoRows {
		return Revocation{}, ErrCallerRevoked
	}
	if err != nil {
		return Revocation{}, err
	}
	if callerRevoked {
		return Revocation{}, ErrCallerRevoked
	}
	if callerRole != "admin" && !bytes.Equal(callerToken, targetToken) {
		return Revocation{}, ErrNotAlbumAdmin
	}
	if d.Expect != nil {
		caller, err := activeCaller(ctx, tx, albumID, callerToken, d.Expect.CallerGeneration)
		if err != nil {
			return Revocation{}, err
		}
		if d.Expect.AdminTerm != nil {
			if err := caller.requireOwner(d.Expect.AdminTerm); err != nil {
				return Revocation{}, err
			}
		}
	}

	out, err := r.revokeLocked(ctx, tx, d)
	if err != nil {
		return Revocation{}, err
	}
	return out, tx.Commit(ctx)
}

// Runs under the album lock. An already revoked target is reported, not an error
func (r *AlbumRepository) revokeLocked(ctx context.Context, tx pgx.Tx, d Departure) (Revocation, error) {
	albumID, targetToken := d.AlbumID, d.TargetToken
	var role string
	var revoked bool
	var generation int
	err := tx.QueryRow(ctx,
		`SELECT role, revoked_at IS NOT NULL, joins FROM album_members
		 WHERE album_id = $1 AND member_token = $2`,
		albumID, targetToken,
	).Scan(&role, &revoked, &generation)
	if err == pgx.ErrNoRows {
		return Revocation{}, ErrMemberNotFound
	}
	if err != nil {
		return Revocation{}, err
	}
	if d.Expect != nil && d.Expect.TargetGeneration != generation {
		return Revocation{}, ErrMembershipChanged
	}
	if revoked {
		return Revocation{Role: role, AlreadyRevoked: true}, nil
	}

	if role == "admin" {
		var n int
		if err := tx.QueryRow(ctx,
			`SELECT COUNT(*) FROM album_members
			 WHERE album_id = $1 AND role = 'admin' AND revoked_at IS NULL`,
			albumID,
		).Scan(&n); err != nil {
			return Revocation{}, err
		}
		if n <= 1 {
			return Revocation{}, ErrLastAdmin
		}
	}

	if _, err := tx.Exec(ctx,
		`UPDATE album_members SET revoked_at = NOW()
		 WHERE album_id = $1 AND member_token = $2 AND revoked_at IS NULL`,
		albumID, targetToken,
	); err != nil {
		return Revocation{}, err
	}
	// The departed member still holds the current key until the next epoch
	if _, err := tx.Exec(ctx,
		`UPDATE albums SET rotation_required = TRUE WHERE id = $1`, albumID,
	); err != nil {
		return Revocation{}, err
	}
	if err := forgetMember(ctx, tx, albumID, targetToken); err != nil {
		return Revocation{}, err
	}
	// The periodic sweep deletes the queued object
	if _, err := removeStoredObjects(ctx, tx,
		`DELETE FROM member_avatars WHERE album_id = $1 AND member_token = $2
		 RETURNING storage_key`, albumID, targetToken,
	); err != nil {
		return Revocation{}, err
	}
	out := Revocation{Role: role}
	saved, err := r.savedChoices(ctx, tx, targetToken)
	if err != nil {
		return Revocation{}, err
	}
	deleteMedia := d.Media == DeleteMedia || (d.Media == PreferredMedia && saved.deleteMedia)
	deleteInteractions := saved.deleteInteractions
	if d.DeleteInteractions != nil {
		deleteInteractions = *d.DeleteInteractions
	}
	deleteInteractions = deleteInteractions || d.RemoveAllInteractions
	through := generation
	if saved.deletingAccount {
		through = everyGeneration
	}
	if deleteMedia {
		if out.Media, err = removeMedia(ctx, tx,
			`DELETE FROM media WHERE album_id = $1 AND uploader_token = $2
			 RETURNING id, reservation_id, storage_key, thumb_key`, albumID, targetToken,
		); err != nil {
			return Revocation{}, err
		}
	}
	if deleteInteractions {
		if err := eraseAuthor(ctx, tx, albumID, targetToken, through); err != nil {
			return Revocation{}, err
		}
	}
	if deleteMedia || deleteInteractions {
		if out.Media.InteractionGeneration, err = r.interactions.sweep(ctx, tx, albumID); err != nil {
			return Revocation{}, err
		}
	}
	return out, nil
}

type savedChoices struct{ deleteMedia, deleteInteractions, deletingAccount bool }

// What an account being deleted chose outranks its leave setting, since the
// deletion job no longer touches an album it was removed from. An unreadable
// link or a deleted account keeps everything
func (r *AlbumRepository) savedChoices(ctx context.Context, tx pgx.Tx, memberToken []byte) (savedChoices, error) {
	var out savedChoices
	var sealed []byte
	err := tx.QueryRow(ctx,
		`SELECT user_id_enc FROM album_member_identities WHERE member_token = $1`,
		memberToken,
	).Scan(&sealed)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, nil
	}
	if err != nil {
		return out, err
	}
	userID, err := r.linker.Open(sealed, memberToken)
	if err != nil {
		return out, nil
	}
	err = tx.QueryRow(ctx,
		`SELECT COALESCE(d.delete_media, u.delete_media_on_leave),
		        COALESCE(d.delete_interactions, u.delete_interactions_on_leave),
		        d.user_id IS NOT NULL
		 FROM users u LEFT JOIN account_deletions d ON d.user_id = u.id
		 WHERE u.id = $1`, userID,
	).Scan(&out.deleteMedia, &out.deleteInteractions, &out.deletingAccount)
	if errors.Is(err, pgx.ErrNoRows) {
		return out, nil
	}
	return out, err
}

// The role is read under the album lock. A single statement would not do,
// its role lookup can see a snapshot from before a concurrent handover
func (r *AlbumRepository) UpdateName(ctx context.Context, albumID uuid.UUID, callerToken, nameCT []byte) error {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if err := lockAlbumAdmin(ctx, tx, albumID, callerToken); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx,
		`UPDATE albums SET name_ct = $1, updated_at = date_trunc('hour', now())
		 WHERE id = $2`,
		nameCT, albumID,
	); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

func (r *AlbumRepository) Delete(ctx context.Context, id uuid.UUID) error {
	_, err := r.DB.Exec(ctx, `DELETE FROM albums WHERE id = $1`, id)
	return err
}
