package repository

import (
	"bytes"
	"context"
	"errors"

	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

const (
	InteractionMarkerDays = 30
	MaxLiveInteractions   = 20000
)

var (
	ErrMembershipChanged   = errors.New("membership generation changed")
	ErrNotJoined           = errors.New("membership has no join receipt yet")
	ErrInteractionReused   = errors.New("interaction id already used for other content")
	ErrInteractionDeleted  = errors.New("interaction was deleted")
	ErrInteractionNotFound = errors.New("interaction not found")
	ErrInteractionLimit    = errors.New("album holds the most interactions it can")
	ErrCursorStale         = errors.New("interaction cursor is outside the kept history")
	ErrAuthorActive        = errors.New("author is still a member")
)

type InteractionRepository struct {
	DB    *pgxpool.Pool
	vault *InteractionVault
}

func NewInteractionRepository(db *pgxpool.Pool, vault *InteractionVault) *InteractionRepository {
	return &InteractionRepository{DB: db, vault: vault}
}

type interactionRow struct {
	AlbumID    uuid.UUID
	ID         uuid.UUID
	CreatedSeq int64
	Epoch      int32
	Format     int16
	KeyVersion int16
	Payload    []byte
	sealed     []byte
}

func (r interactionRow) binding() interactionkey.Binding {
	return interactionkey.Binding{
		AlbumID:       r.AlbumID,
		InteractionID: r.ID,
		Format:        byte(r.Format),
		Epoch:         uint32(r.Epoch),
		CreatedSeq:    r.CreatedSeq,
		KeyVersion:    byte(r.KeyVersion),
	}
}

type NewInteraction struct {
	AlbumID     uuid.UUID
	ID          uuid.UUID
	MediaID     uuid.UUID
	UploadID    uuid.UUID
	BlobSHA256  []byte
	ThumbSHA256 []byte // nil when the upload has no thumbnail
	UserID      uuid.UUID
	Author      []byte
	Generation  int
	Epoch       int
	Format      byte
	Base        int64
	Payload     []byte
}

type StoredInteraction struct {
	Seq int64
	// False on a replayed retry
	Created bool
	// Zero when nothing changed
	Generation int64
	// Whose photo it is on, set when created
	Uploader []byte
}

// Create stores one interaction. admit runs last, so a refused or replayed
// request never spends the caller's quota
func (r *InteractionRepository) Create(ctx context.Context, in NewInteraction, admit func(context.Context) error) (StoredInteraction, error) {
	var out StoredInteraction
	settled, err := r.locked(ctx, in.AlbumID, func(tx pgx.Tx) error {
		caller, err := activeCaller(ctx, tx, in.AlbumID, in.Author, in.Generation)
		if err != nil {
			return err
		}
		if !caller.joined {
			return ErrNotJoined
		}
		var deleting bool
		if err := tx.QueryRow(ctx,
			`SELECT deleting_at IS NOT NULL FROM users WHERE id = $1`, in.UserID).Scan(&deleting); err != nil {
			return err
		}
		if deleting {
			return ErrAccountDeleting
		}
		uploader, err := matchUpload(ctx, tx, in)
		if err != nil {
			return err
		}
		seq, found, err := r.replayed(ctx, tx, in)
		if err != nil || found {
			out.Seq = seq
			return err
		}

		var generation, floor int64
		var live int
		if err := tx.QueryRow(ctx,
			`SELECT interaction_generation, interaction_floor,
			        (SELECT count(*) FROM interactions WHERE album_id = $1)
			 FROM albums WHERE id = $1`, in.AlbumID).Scan(&generation, &floor, &live); err != nil {
			return err
		}
		if in.Base < floor || in.Base > generation {
			return ErrCursorStale
		}
		if live >= MaxLiveInteractions {
			return ErrInteractionLimit
		}
		if err := requireCurrentEpoch(ctx, tx, in.AlbumID, in.Epoch); err != nil {
			return err
		}
		row := interactionRow{
			AlbumID: in.AlbumID, ID: in.ID, CreatedSeq: generation + 1,
			Epoch: int32(in.Epoch), Format: int16(in.Format), KeyVersion: interactionkey.Version,
		}
		if row.sealed, err = r.vault.keys.Seal(row.binding(), interactionkey.Metadata{
			Author: in.Author, Generation: uint32(in.Generation), MediaID: in.MediaID, UploadID: in.UploadID,
		}); err != nil {
			return err
		}
		if err := admit(ctx); err != nil {
			return err
		}
		if _, err := tx.Exec(ctx,
			`INSERT INTO interactions
			 (album_id, interaction_id, created_seq, epoch, format, key_version, sealed_metadata, payload)
			 VALUES ($1, $2, $3, $4, $5, $6, $7, $8)`,
			row.AlbumID, row.ID, row.CreatedSeq, row.Epoch, row.Format, row.KeyVersion, row.sealed, in.Payload,
		); err != nil {
			return err
		}
		out = StoredInteraction{Seq: row.CreatedSeq, Created: true, Generation: row.CreatedSeq, Uploader: uploader}
		_, err = tx.Exec(ctx,
			`UPDATE albums SET interaction_generation = $2 WHERE id = $1`, in.AlbumID, row.CreatedSeq)
		return err
	})
	out.Generation = max(out.Generation, settled)
	return out, err
}

// replayed returns the first result of a request the album already holds, even
// after its epoch moved on
func (r *InteractionRepository) replayed(ctx context.Context, tx pgx.Tx, in NewInteraction) (int64, bool, error) {
	row, meta, err := r.open(ctx, tx, in.AlbumID, in.ID)
	switch {
	case err == nil:
		same := bytes.Equal(meta.Author, in.Author) && meta.Generation == uint32(in.Generation) &&
			meta.MediaID == in.MediaID && meta.UploadID == in.UploadID &&
			int(row.Epoch) == in.Epoch && byte(row.Format) == in.Format && bytes.Equal(row.Payload, in.Payload)
		if !same {
			return 0, false, ErrInteractionReused
		}
		return row.CreatedSeq, true, nil
	case !errors.Is(err, ErrInteractionNotFound):
		return 0, false, err
	}
	var deleted bool
	if err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM interaction_deletions WHERE album_id = $1 AND interaction_id = $2)`,
		in.AlbumID, in.ID).Scan(&deleted); err != nil {
		return 0, false, err
	}
	if deleted {
		return 0, false, ErrInteractionDeleted
	}
	return 0, false, nil
}

type InteractionRemoval struct {
	AlbumID    uuid.UUID
	ID         uuid.UUID
	Caller     []byte
	Generation int
	// The ownership term the caller saw. Nil when acting as the author
	AdminTerm *int
}

func (r *InteractionRepository) Delete(ctx context.Context, q InteractionRemoval) (int64, error) {
	var generation int64
	settled, err := r.locked(ctx, q.AlbumID, func(tx pgx.Tx) error {
		caller, err := activeCaller(ctx, tx, q.AlbumID, q.Caller, q.Generation)
		if err != nil {
			return err
		}
		_, meta, err := r.open(ctx, tx, q.AlbumID, q.ID)
		if errors.Is(err, ErrInteractionNotFound) {
			return nil
		}
		if err != nil {
			return err
		}
		if !bytes.Equal(meta.Author, q.Caller) {
			if err := caller.requireOwner(q.AdminTerm); err != nil {
				return err
			}
		}
		generation, err = deleteInteractions(ctx, tx, q.AlbumID, []uuid.UUID{q.ID})
		return err
	})
	return max(generation, settled), err
}

// RemoveByAuthor deletes everything a departed author left in the album. The
// ID only selects whose
func (r *InteractionRepository) RemoveByAuthor(ctx context.Context, q InteractionRemoval) (int64, error) {
	var generation int64
	settled, err := r.locked(ctx, q.AlbumID, func(tx pgx.Tx) error {
		caller, err := activeCaller(ctx, tx, q.AlbumID, q.Caller, q.Generation)
		if err != nil {
			return err
		}
		if err := caller.requireOwner(q.AdminTerm); err != nil {
			return err
		}
		_, meta, err := r.open(ctx, tx, q.AlbumID, q.ID)
		if err != nil {
			return err
		}
		active, err := isActiveMember(ctx, tx, q.AlbumID, meta.Author)
		if err != nil {
			return err
		}
		if active {
			return ErrAuthorActive
		}
		through := everyGeneration
		err = tx.QueryRow(ctx,
			`SELECT joins FROM album_members WHERE album_id = $1 AND member_token = $2`,
			q.AlbumID, meta.Author).Scan(&through)
		if err != nil && !errors.Is(err, pgx.ErrNoRows) {
			return err
		}
		if err := eraseAuthor(ctx, tx, q.AlbumID, meta.Author, through); err != nil {
			return err
		}
		generation, err = r.vault.sweep(ctx, tx, q.AlbumID)
		return err
	})
	return max(generation, settled), err
}

type InteractionQuery struct {
	AlbumID uuid.UUID
	Caller  []byte
	// Nil asks for a snapshot of everything live
	Since *int64
	// Set by the first page and repeated on the rest
	Through *int64
	After   int64
	Limit   int
}

type InteractionChange struct {
	Seq        int64
	ID         uuid.UUID
	Deleted    bool
	Epoch      int
	Format     byte
	Author     []byte
	Generation int
	MediaID    uuid.UUID
	UploadID   uuid.UUID
	Payload    []byte
}

type InteractionPage struct {
	Floor   int64
	Through int64
	Changes []InteractionChange
	// Zero on the last page
	Next int64
	// Some rows are in quarantine
	Incomplete bool
	// The generation a repair reached on the way, which other phones must hear
	Repaired int64
}

// Page reads one page of a pass. ErrCursorStale means the pass can no longer
// be completed and has to start over with a snapshot
func (r *InteractionRepository) Page(ctx context.Context, q InteractionQuery) (InteractionPage, error) {
	if !r.vault.Ready() {
		return InteractionPage{}, ErrInteractionsUnavailable
	}
	tx, err := r.DB.BeginTx(ctx, pgx.TxOptions{IsoLevel: pgx.RepeatableRead, AccessMode: pgx.ReadOnly})
	if err != nil {
		return InteractionPage{}, err
	}
	defer tx.Rollback(ctx)

	var out InteractionPage
	var generation int64
	var owed, active bool
	err = tx.QueryRow(ctx,
		`SELECT interaction_generation, interaction_floor, interaction_cleanup,
		        EXISTS (SELECT 1 FROM interaction_quarantine WHERE album_id = $1),
		        EXISTS (SELECT 1 FROM album_members
		                WHERE album_id = $1 AND member_token = $2 AND revoked_at IS NULL)
		 FROM albums WHERE id = $1`, q.AlbumID, q.Caller,
	).Scan(&generation, &out.Floor, &owed, &out.Incomplete, &active)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && !active) {
		return InteractionPage{}, ErrCallerRevoked
	}
	if err != nil {
		return InteractionPage{}, err
	}
	if owed {
		tx.Rollback(ctx)
		return r.repairedPage(ctx, q)
	}
	out.Through = generation
	if q.Through != nil {
		out.Through = *q.Through
	}
	oldest := out.Through
	after := q.After
	if q.Since != nil {
		oldest = *q.Since
		after = max(after, oldest)
	}
	if oldest < out.Floor || oldest > generation || out.Through > generation {
		return InteractionPage{}, ErrCursorStale
	}

	rows, err := tx.Query(ctx,
		`SELECT * FROM (
		   (SELECT created_seq AS seq, interaction_id, FALSE, epoch, format, key_version, sealed_metadata, payload
		    FROM interactions WHERE album_id = $1 AND created_seq > $2 AND created_seq <= $3
		    ORDER BY created_seq LIMIT $4)
		   UNION ALL
		   (SELECT deleted_seq, interaction_id, TRUE, 0, 0::smallint, 0::smallint, NULL, NULL
		    FROM interaction_deletions
		    WHERE $5 AND album_id = $1 AND deleted_seq > $2 AND deleted_seq <= $3
		    ORDER BY deleted_seq LIMIT $4)
		 ) c ORDER BY seq LIMIT $4`,
		q.AlbumID, after, out.Through, q.Limit+1, q.Since != nil)
	if err != nil {
		return InteractionPage{}, err
	}
	defer rows.Close()
	damaged := false
	for rows.Next() {
		row := interactionRow{AlbumID: q.AlbumID}
		var deleted bool
		if err := rows.Scan(&row.CreatedSeq, &row.ID, &deleted, &row.Epoch, &row.Format,
			&row.KeyVersion, &row.sealed, &row.Payload); err != nil {
			return InteractionPage{}, err
		}
		if len(out.Changes) == q.Limit {
			out.Next = out.Changes[q.Limit-1].Seq
			break
		}
		c := InteractionChange{Seq: row.CreatedSeq, ID: row.ID, Deleted: deleted}
		if !deleted {
			meta, err := r.vault.keys.Open(row.binding(), row.sealed)
			if err != nil {
				damaged = true
				break
			}
			c.Epoch, c.Format, c.Payload = int(row.Epoch), byte(row.Format), row.Payload
			c.Author, c.Generation = meta.Author, int(meta.Generation)
			c.MediaID, c.UploadID = meta.MediaID, meta.UploadID
		}
		out.Changes = append(out.Changes, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return InteractionPage{}, err
	}
	if damaged {
		tx.Rollback(ctx)
		return r.repairedPage(ctx, q)
	}
	return out, nil
}

// repairedPage reads again once a sweep has moved every damaged row aside. The
// sweep fails when it cannot, so this never repeats
func (r *InteractionRepository) repairedPage(ctx context.Context, q InteractionQuery) (InteractionPage, error) {
	var generation int64
	settled, err := r.locked(ctx, q.AlbumID, func(tx pgx.Tx) (err error) {
		if err := sweepOwed(ctx, tx, q.AlbumID); err != nil {
			return err
		}
		generation, err = r.vault.settle(ctx, tx, q.AlbumID)
		return err
	})
	if err != nil {
		return InteractionPage{}, err
	}
	out, err := r.Page(ctx, q)
	out.Repaired = max(out.Repaired, generation, settled)
	return out, err
}

type SettledAlbum struct {
	AlbumID    uuid.UUID
	Generation int64
}

func (r *InteractionRepository) SettleOwed(ctx context.Context) ([]SettledAlbum, error) {
	albums, err := r.albumIDs(ctx,
		`SELECT id FROM albums WHERE interaction_cleanup
		 UNION SELECT album_id FROM interaction_quarantine`)
	if err != nil {
		return nil, err
	}
	var out []SettledAlbum
	for _, id := range albums {
		var generation int64
		settled, err := r.locked(ctx, id, func(tx pgx.Tx) (err error) {
			generation, err = r.vault.sweep(ctx, tx, id)
			return err
		})
		generation = max(generation, settled)
		if errors.Is(err, ErrAlbumNotFound) || errors.Is(err, ErrInteractionsUnavailable) {
			continue
		}
		if err != nil {
			return out, err
		}
		if generation > 0 {
			out = append(out, SettledAlbum{AlbumID: id, Generation: generation})
		}
	}
	return out, nil
}

// PruneMarkers raises the floor with the markers it drops, so a phone that
// missed one takes a snapshot
func (r *InteractionRepository) PruneMarkers(ctx context.Context) error {
	albums, err := r.albumIDs(ctx,
		`SELECT DISTINCT album_id FROM interaction_deletions WHERE expires_hour <= now()`)
	if err != nil {
		return err
	}
	for _, id := range albums {
		tx, err := r.DB.Begin(ctx)
		if err != nil {
			return err
		}
		err = lockAlbum(ctx, tx, id)
		if err == nil {
			_, err = tx.Exec(ctx,
				`WITH gone AS (
				   DELETE FROM interaction_deletions WHERE album_id = $1 AND expires_hour <= now()
				   RETURNING deleted_seq)
				 UPDATE albums
				 SET interaction_floor = GREATEST(interaction_floor, (SELECT max(deleted_seq) FROM gone))
				 WHERE id = $1`, id)
		}
		if err == nil {
			err = tx.Commit(ctx)
		}
		tx.Rollback(ctx)
		if err != nil && !errors.Is(err, ErrAlbumNotFound) {
			return err
		}
	}
	return nil
}

func (r *InteractionRepository) QuarantinedCount(ctx context.Context) (int, error) {
	var n int
	err := r.DB.QueryRow(ctx, `SELECT count(*) FROM interaction_quarantine`).Scan(&n)
	return n, err
}

func (r *InteractionRepository) albumIDs(ctx context.Context, sql string) ([]uuid.UUID, error) {
	rows, err := r.DB.Query(ctx, sql)
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[uuid.UUID])
}

// locked runs fn under the album lock once any owed sweep is settled. It
// returns the generation that sweep reached, zero when it changed nothing
func (r *InteractionRepository) locked(ctx context.Context, albumID uuid.UUID, fn func(pgx.Tx) error) (int64, error) {
	tx, err := r.DB.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback(ctx)
	if err := lockAlbum(ctx, tx, albumID); err != nil {
		return 0, err
	}
	settled, err := r.vault.settle(ctx, tx, albumID)
	if err != nil {
		return 0, err
	}
	if err := fn(tx); err != nil {
		return 0, err
	}
	return settled, tx.Commit(ctx)
}

func (r *InteractionRepository) open(ctx context.Context, tx pgx.Tx, albumID, id uuid.UUID) (interactionRow, interactionkey.Metadata, error) {
	row := interactionRow{AlbumID: albumID, ID: id}
	err := tx.QueryRow(ctx,
		`SELECT created_seq, epoch, format, key_version, sealed_metadata, payload
		 FROM interactions WHERE album_id = $1 AND interaction_id = $2`, albumID, id,
	).Scan(&row.CreatedSeq, &row.Epoch, &row.Format, &row.KeyVersion, &row.sealed, &row.Payload)
	if errors.Is(err, pgx.ErrNoRows) {
		var held bool
		if err := tx.QueryRow(ctx,
			`SELECT EXISTS (SELECT 1 FROM interaction_quarantine WHERE album_id = $1 AND interaction_id = $2)`,
			albumID, id).Scan(&held); err != nil {
			return row, interactionkey.Metadata{}, err
		}
		if held {
			return row, interactionkey.Metadata{}, ErrInteractionsUnavailable
		}
		return row, interactionkey.Metadata{}, ErrInteractionNotFound
	}
	if err != nil {
		return row, interactionkey.Metadata{}, err
	}
	meta, err := r.vault.keys.Open(row.binding(), row.sealed)
	if err != nil {
		return row, meta, ErrInteractionsUnavailable
	}
	return row, meta, nil
}

func matchUpload(ctx context.Context, tx pgx.Tx, in NewInteraction) ([]byte, error) {
	var upload uuid.UUID
	var blob, thumb, uploader []byte
	err := tx.QueryRow(ctx,
		`SELECT reservation_id, blob_sha256, thumb_sha256, uploader_token FROM media
		 WHERE id = $1 AND album_id = $2 AND confirmed = TRUE`, in.MediaID, in.AlbumID,
	).Scan(&upload, &blob, &thumb, &uploader)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, ErrMediaNotFound
	}
	if err != nil {
		return nil, err
	}
	if upload != in.UploadID || !bytes.Equal(blob, in.BlobSHA256) || !bytes.Equal(thumb, in.ThumbSHA256) {
		return nil, ErrMediaChanged
	}
	return uploader, nil
}

type callerState struct {
	joined bool
	owner  bool
	term   int
}

func (c callerState) requireOwner(term *int) error {
	if !c.owner || term == nil {
		return ErrNotAlbumAdmin
	}
	if *term != c.term {
		return ErrOwnerChanged
	}
	return nil
}

func activeCaller(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, token []byte, generation int) (callerState, error) {
	var c callerState
	var joins int
	var revoked bool
	err := tx.QueryRow(ctx,
		`SELECT m.joins, m.acked_joins = m.joins, m.role = 'admin', m.revoked_at IS NOT NULL, a.admin_term
		 FROM album_members m JOIN albums a ON a.id = m.album_id
		 WHERE m.album_id = $1 AND m.member_token = $2`, albumID, token,
	).Scan(&joins, &c.joined, &c.owner, &revoked, &c.term)
	if errors.Is(err, pgx.ErrNoRows) || (err == nil && revoked) {
		return c, ErrCallerRevoked
	}
	if err != nil {
		return c, err
	}
	if joins != generation {
		return c, ErrMembershipChanged
	}
	return c, nil
}
