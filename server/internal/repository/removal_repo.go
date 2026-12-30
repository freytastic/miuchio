package repository

import (
	"bytes"
	"context"
	"errors"
	"time"

	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// Long enough for a phone that was off a while to still see the notice
const OwnerRemovalRetention = 30 * 24 * time.Hour

var (
	ErrNotAlbumAdmin  = errors.New("caller is not the album admin")
	ErrNotRequestable = errors.New("photo can be deleted without asking")
	ErrOwnerChanged   = errors.New("album owner changed")
	ErrMediaChanged   = errors.New("photo was replaced")
	ErrUploadRequired = errors.New("upload id required")
)

type AlbumRemoval struct {
	MemberUserIDs []uuid.UUID
	Keys          []string
}

type MediaRemoval struct {
	MediaIDs []uuid.UUID
	// The upload each media id named, in the same order
	UploadIDs []uuid.UUID
	Keys      []string
	// Zero unless comments or hearts went too
	InteractionGeneration int64
}

// DeleteAlbumTx removes an album and queues every object it owned in the same
// transaction, so a crash can orphan neither rows nor encrypted blobs
func (r *AlbumRepository) DeleteAlbumTx(ctx context.Context, albumID uuid.UUID, callerToken []byte) (AlbumRemoval, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return AlbumRemoval{}, err
	}
	defer tx.Rollback(ctx)

	if err := lockAlbumAdmin(ctx, tx, albumID, callerToken); err != nil {
		return AlbumRemoval{}, err
	}

	out, err := removeAlbum(ctx, tx, r.linker, albumID, callerToken)
	if err != nil {
		return AlbumRemoval{}, err
	}
	return out, tx.Commit(ctx)
}

// DeleteMedia lets the uploader or the album owner delete a photo. An owner
// deleting someone else's photo must name the upload it saw, since media ids
// can be reused, and leaves the uploader a notice while they are still a
// member. Uploaders may omit it for their own photo
func (r *MediaRepository) DeleteMedia(ctx context.Context, albumID, mediaID uuid.UUID, callerToken []byte, upload uuid.UUID) (MediaRemoval, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return MediaRemoval{}, err
	}
	defer tx.Rollback(ctx)

	if err := lockAlbum(ctx, tx, albumID); err != nil {
		return MediaRemoval{}, err
	}
	var owner []byte
	var reservation uuid.UUID
	err = tx.QueryRow(ctx,
		`SELECT uploader_token, reservation_id FROM media
		 WHERE id = $1 AND album_id = $2 AND confirmed = TRUE`,
		mediaID, albumID,
	).Scan(&owner, &reservation)
	if errors.Is(err, pgx.ErrNoRows) {
		return MediaRemoval{}, ErrMediaNotFound
	}
	if err != nil {
		return MediaRemoval{}, err
	}
	if upload != uuid.Nil && upload != reservation {
		return MediaRemoval{}, ErrMediaChanged
	}
	if !bytes.Equal(owner, callerToken) {
		admin, err := isActiveAdmin(ctx, tx, albumID, callerToken)
		if err != nil {
			return MediaRemoval{}, err
		}
		if !admin {
			return MediaRemoval{}, ErrMediaNotOwned
		}
		if upload == uuid.Nil {
			return MediaRemoval{}, ErrUploadRequired
		}
		// Nobody to tell once the uploader left, and a rejoin must not find it
		if _, err := tx.Exec(ctx,
			`INSERT INTO owner_removals (album_id, uploader_token, upload_id)
			 SELECT $1, $2, $3 WHERE EXISTS (
			   SELECT 1 FROM album_members
			   WHERE album_id = $1 AND member_token = $2 AND revoked_at IS NULL)
			 ON CONFLICT DO NOTHING`,
			albumID, owner, reservation,
		); err != nil {
			return MediaRemoval{}, err
		}
	}

	out, err := removeMedia(ctx, tx,
		`DELETE FROM media WHERE id = $1 AND album_id = $2
		 RETURNING id, reservation_id, storage_key, thumb_key`, mediaID, albumID)
	if err != nil {
		return MediaRemoval{}, err
	}
	if out.InteractionGeneration, err = r.interactions.sweep(ctx, tx, albumID); err != nil {
		return MediaRemoval{}, err
	}
	return out, tx.Commit(ctx)
}

// RequestRemoval asks the owner named by ownerToken to remove the upload
// the requester saw. inserted is false when they had already asked
func (r *MediaRepository) RequestRemoval(ctx context.Context, albumID, mediaID uuid.UUID, requesterToken, ownerToken []byte, upload uuid.UUID) (bool, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return false, err
	}
	defer tx.Rollback(ctx)

	if err := lockAlbum(ctx, tx, albumID); err != nil {
		return false, err
	}
	member, err := isActiveMember(ctx, tx, albumID, requesterToken)
	if err != nil {
		return false, err
	}
	if !member {
		return false, ErrMemberRevoked
	}
	var uploader, admin []byte
	var reservation uuid.UUID
	err = tx.QueryRow(ctx,
		`SELECT m.uploader_token, m.reservation_id, am.member_token
		 FROM media m
		 JOIN album_members am ON am.album_id = m.album_id
		  AND am.role = 'admin' AND am.revoked_at IS NULL
		 WHERE m.id = $1 AND m.album_id = $2 AND m.confirmed = TRUE`,
		mediaID, albumID,
	).Scan(&uploader, &reservation, &admin)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, ErrMediaNotFound
	}
	if err != nil {
		return false, err
	}
	if upload != reservation {
		return false, ErrMediaChanged
	}
	// The requester confirmed a named owner, so a handover since must not
	// redirect the request
	if !bytes.Equal(ownerToken, admin) {
		return false, ErrOwnerChanged
	}
	// The owner and the uploader can delete it themselves
	if bytes.Equal(requesterToken, uploader) || bytes.Equal(requesterToken, admin) {
		return false, ErrNotRequestable
	}
	tag, err := tx.Exec(ctx,
		`INSERT INTO removal_requests (album_id, media_id, requester_token)
		 VALUES ($1, $2, $3) ON CONFLICT DO NOTHING`,
		albumID, mediaID, requesterToken,
	)
	if err != nil {
		return false, err
	}
	return tag.RowsAffected() > 0, tx.Commit(ctx)
}

// KeepMedia is the owner turning down every request for the upload
func (r *MediaRepository) KeepMedia(ctx context.Context, albumID, mediaID uuid.UUID, callerToken []byte, upload uuid.UUID) error {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)

	if err := lockAlbumAdmin(ctx, tx, albumID, callerToken); err != nil {
		return err
	}
	tag, err := tx.Exec(ctx,
		`DELETE FROM removal_requests r USING media m
		 WHERE r.album_id = $1 AND r.media_id = $2
		   AND m.id = r.media_id AND m.reservation_id = $3`,
		albumID, mediaID, upload,
	)
	if err != nil {
		return err
	}
	if tag.RowsAffected() == 0 {
		return ErrMediaChanged
	}
	return tx.Commit(ctx)
}

// forgetMember drops what a departing member asked for and the notices left
// for them, under the album lock
func forgetMember(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, token []byte) error {
	if _, err := tx.Exec(ctx,
		`DELETE FROM removal_requests WHERE album_id = $1 AND requester_token = $2`,
		albumID, token,
	); err != nil {
		return err
	}
	_, err := tx.Exec(ctx,
		`DELETE FROM owner_removals WHERE album_id = $1 AND uploader_token = $2`,
		albumID, token,
	)
	return err
}

func (r *MediaRepository) PurgeOwnerRemovals(ctx context.Context, before time.Time) (int64, error) {
	tag, err := r.DB.Exec(ctx, `DELETE FROM owner_removals WHERE created_at < $1`, before)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

func isActiveMember(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, token []byte) (bool, error) {
	var ok bool
	err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM album_members
		 WHERE album_id = $1 AND member_token = $2 AND revoked_at IS NULL)`,
		albumID, token,
	).Scan(&ok)
	return ok, err
}

func isActiveAdmin(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, token []byte) (bool, error) {
	var admin bool
	err := tx.QueryRow(ctx,
		`SELECT role = 'admin' FROM album_members
		 WHERE album_id = $1 AND member_token = $2 AND revoked_at IS NULL`,
		albumID, token,
	).Scan(&admin)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return admin, err
}

func lockAlbum(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) error {
	var locked uuid.UUID
	err := tx.QueryRow(ctx, `SELECT id FROM albums WHERE id = $1 FOR UPDATE`, albumID).Scan(&locked)
	if errors.Is(err, pgx.ErrNoRows) {
		return ErrAlbumNotFound
	}
	return err
}

// removeAlbum must run under the album lock
func removeAlbum(ctx context.Context, tx pgx.Tx, linker *userlink.Hasher, albumID uuid.UUID, exceptToken []byte) (AlbumRemoval, error) {
	users, err := activeUserIDs(ctx, tx, linker, albumID, exceptToken)
	if err != nil {
		return AlbumRemoval{}, err
	}
	media, err := removeMedia(ctx, tx,
		`DELETE FROM media WHERE album_id = $1
		 RETURNING id, reservation_id, storage_key, thumb_key`, albumID)
	if err != nil {
		return AlbumRemoval{}, err
	}
	avatars, err := removeStoredObjects(ctx, tx,
		`DELETE FROM member_avatars WHERE album_id = $1 RETURNING storage_key`, albumID)
	if err != nil {
		return AlbumRemoval{}, err
	}
	covers, err := removeStoredObjects(ctx, tx,
		`DELETE FROM album_covers WHERE album_id = $1 AND storage_key IS NOT NULL
		 RETURNING storage_key`, albumID)
	if err != nil {
		return AlbumRemoval{}, err
	}
	if _, err := tx.Exec(ctx, `DELETE FROM albums WHERE id = $1`, albumID); err != nil {
		return AlbumRemoval{}, err
	}
	keys := append(append(media.Keys, avatars...), covers...)
	return AlbumRemoval{MemberUserIDs: users, Keys: keys}, nil
}

// removeMedia runs a DELETE returning (id, reservation_id, storage_key,
// thumb_key) and queues the keys before the caller commits
func removeMedia(ctx context.Context, tx pgx.Tx, sql string, args ...any) (MediaRemoval, error) {
	rows, err := tx.Query(ctx, sql, args...)
	if err != nil {
		return MediaRemoval{}, err
	}
	var out MediaRemoval
	for rows.Next() {
		var id, upload uuid.UUID
		var key string
		var thumb *string
		if err := rows.Scan(&id, &upload, &key, &thumb); err != nil {
			rows.Close()
			return MediaRemoval{}, err
		}
		out.MediaIDs = append(out.MediaIDs, id)
		out.UploadIDs = append(out.UploadIDs, upload)
		out.Keys = append(out.Keys, cleanupKeys(key, thumb)...)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return MediaRemoval{}, err
	}
	return out, enqueueObjectCleanup(ctx, tx, out.Keys)
}

func activeUserIDs(ctx context.Context, tx pgx.Tx, linker *userlink.Hasher, albumID uuid.UUID, exceptToken []byte) ([]uuid.UUID, error) {
	rows, err := tx.Query(ctx,
		`SELECT ami.member_token, ami.user_id_enc
		 FROM album_members am
		 JOIN album_member_identities ami ON ami.member_token = am.member_token
		 WHERE am.album_id = $1 AND am.revoked_at IS NULL`,
		albumID,
	)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []uuid.UUID
	for rows.Next() {
		var token, sealed []byte
		if err := rows.Scan(&token, &sealed); err != nil {
			return nil, err
		}
		if string(token) == string(exceptToken) {
			continue
		}
		id, err := linker.Open(sealed, token)
		if err != nil {
			continue
		}
		out = append(out, id)
	}
	return out, rows.Err()
}
