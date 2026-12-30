package repository

import (
	"context"
	"errors"
	"math"

	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
)

// More unreadable rows than this points at the key, not the rows
const maxDamagedPerSweep = 20

const everyGeneration = math.MaxInt32

type uploadKey struct{ media, upload uuid.UUID }

// eraseAuthor records the decision before a sweep acts on it, so a key outage
// cannot lose it
func eraseAuthor(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, author []byte, throughGeneration int) error {
	_, err := tx.Exec(ctx,
		`INSERT INTO interaction_erasures (album_id, author_token, through_generation)
		 VALUES ($1, $2, $3)
		 ON CONFLICT (album_id, author_token) DO UPDATE
		 SET through_generation = GREATEST(interaction_erasures.through_generation, EXCLUDED.through_generation)`,
		albumID, author, throughGeneration)
	return err
}

// sweep removes interactions whose upload is gone or whose author is erased
// Needs the album lock. Without a usable key it marks the album as owing one,
// so the caller's own change still commits. Zero means nothing changed
func (v *InteractionVault) sweep(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) (int64, error) {
	var live, quarantined bool
	if err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM interactions WHERE album_id = $1),
		        EXISTS (SELECT 1 FROM interaction_quarantine WHERE album_id = $1)`, albumID,
	).Scan(&live, &quarantined); err != nil {
		return 0, err
	}
	if !live && !quarantined {
		return 0, sweepDone(ctx, tx, albumID, true)
	}
	if !v.Ready() {
		return 0, sweepOwed(ctx, tx, albumID)
	}
	gone, err := departedMatcher(ctx, tx, albumID)
	if err != nil {
		return 0, err
	}
	doomed, damaged, _, err := v.classify(ctx, tx, "interactions", albumID, gone)
	if errors.Is(err, interactionkey.ErrUnknownVersion) || len(damaged) > maxDamagedPerSweep {
		return 0, sweepOwed(ctx, tx, albumID)
	}
	if err != nil {
		return 0, err
	}
	generation, err := deleteInteractions(ctx, tx, albumID, doomed)
	if err != nil {
		return 0, err
	}
	if quarantined {
		doomed, _, readable, err := v.classify(ctx, tx, "interaction_quarantine", albumID, gone)
		if err != nil && !errors.Is(err, interactionkey.ErrUnknownVersion) {
			return 0, err
		}
		if _, err := tx.Exec(ctx,
			`DELETE FROM interaction_quarantine WHERE album_id = $1 AND interaction_id = ANY($2)`,
			albumID, doomed); err != nil {
			return 0, err
		}
		if moved, err := moveInteractions(ctx, tx, albumID, "interaction_quarantine", "interactions", readable); err != nil {
			return 0, err
		} else if moved > 0 {
			generation = moved
		}
	}
	if moved, err := moveInteractions(ctx, tx, albumID, "interactions", "interaction_quarantine", damaged); err != nil {
		return 0, err
	} else if moved > 0 {
		generation = moved
	}
	if err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM interaction_quarantine WHERE album_id = $1)`, albumID,
	).Scan(&quarantined); err != nil {
		return 0, err
	}
	return generation, sweepDone(ctx, tx, albumID, !quarantined)
}

// settle finishes a sweep an earlier outage left owed, before any row is served
func (v *InteractionVault) settle(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) (int64, error) {
	if !v.Ready() {
		return 0, ErrInteractionsUnavailable
	}
	owed, err := sweepIsOwed(ctx, tx, albumID)
	if err != nil || !owed {
		return 0, err
	}
	generation, err := v.sweep(ctx, tx, albumID)
	if err != nil {
		return 0, err
	}
	if owed, err = sweepIsOwed(ctx, tx, albumID); err == nil && owed {
		err = ErrInteractionsUnavailable
	}
	return generation, err
}

func (v *InteractionVault) classify(ctx context.Context, tx pgx.Tx, table string, albumID uuid.UUID,
	gone func(interactionkey.Metadata) bool) (doomed, damaged, readable []uuid.UUID, err error) {
	rows, err := tx.Query(ctx,
		`SELECT interaction_id, created_seq, epoch, format, key_version, sealed_metadata
		 FROM `+table+` WHERE album_id = $1`, albumID)
	if err != nil {
		return nil, nil, nil, err
	}
	defer rows.Close()
	for rows.Next() {
		r := interactionRow{AlbumID: albumID}
		if err := rows.Scan(&r.ID, &r.CreatedSeq, &r.Epoch, &r.Format, &r.KeyVersion, &r.sealed); err != nil {
			return nil, nil, nil, err
		}
		meta, err := v.keys.Open(r.binding(), r.sealed)
		switch {
		case errors.Is(err, interactionkey.ErrUnknownVersion):
			return nil, nil, nil, err
		case err != nil:
			damaged = append(damaged, r.ID)
		case gone(meta):
			doomed = append(doomed, r.ID)
		case table == "interaction_quarantine":
			readable = append(readable, r.ID)
		}
	}
	return doomed, damaged, readable, rows.Err()
}

func departedMatcher(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) (func(interactionkey.Metadata) bool, error) {
	uploads := map[uploadKey]struct{}{}
	rows, err := tx.Query(ctx,
		`SELECT id, reservation_id FROM media WHERE album_id = $1 AND confirmed = TRUE`, albumID)
	if err != nil {
		return nil, err
	}
	var k uploadKey
	if _, err := pgx.ForEachRow(rows, []any{&k.media, &k.upload}, func() error {
		uploads[k] = struct{}{}
		return nil
	}); err != nil {
		return nil, err
	}
	erased := map[string]int64{}
	rows, err = tx.Query(ctx,
		`SELECT author_token, through_generation FROM interaction_erasures WHERE album_id = $1`, albumID)
	if err != nil {
		return nil, err
	}
	var author []byte
	var through int64
	if _, err := pgx.ForEachRow(rows, []any{&author, &through}, func() error {
		erased[string(author)] = through
		return nil
	}); err != nil {
		return nil, err
	}
	return func(m interactionkey.Metadata) bool {
		if _, ok := uploads[uploadKey{m.MediaID, m.UploadID}]; !ok {
			return true
		}
		through, ok := erased[string(m.Author)]
		return ok && int64(m.Generation) <= through
	}, nil
}

func deleteInteractions(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, ids []uuid.UUID) (int64, error) {
	if len(ids) == 0 {
		return 0, nil
	}
	var generation int64
	if err := tx.QueryRow(ctx,
		`UPDATE albums SET interaction_generation = interaction_generation + $2
		 WHERE id = $1 RETURNING interaction_generation`, albumID, len(ids),
	).Scan(&generation); err != nil {
		return 0, err
	}
	_, err := tx.Exec(ctx,
		`WITH gone AS (
		   DELETE FROM interactions WHERE album_id = $1 AND interaction_id = ANY($2)
		   RETURNING interaction_id, created_seq)
		 INSERT INTO interaction_deletions (album_id, interaction_id, deleted_seq, expires_hour)
		 SELECT $1, interaction_id, $3 + row_number() OVER (ORDER BY created_seq),
		        date_trunc('hour', now()) + $4 * interval '1 day'
		 FROM gone`,
		albumID, ids, generation-int64(len(ids)), InteractionMarkerDays)
	return generation, err
}

// Raising the floor with the generation sends every phone a fresh snapshot
func moveInteractions(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, from, to string, ids []uuid.UUID) (int64, error) {
	if len(ids) == 0 {
		return 0, nil
	}
	const columns = `album_id, interaction_id, created_seq, epoch, format, key_version, sealed_metadata, payload`
	if _, err := tx.Exec(ctx,
		`WITH moved AS (DELETE FROM `+from+` WHERE album_id = $1 AND interaction_id = ANY($2) RETURNING `+columns+`)
		 INSERT INTO `+to+` (`+columns+`) SELECT `+columns+` FROM moved`, albumID, ids); err != nil {
		return 0, err
	}
	var generation int64
	err := tx.QueryRow(ctx,
		`UPDATE albums SET interaction_generation = interaction_generation + 1,
		                   interaction_floor = interaction_generation + 1
		 WHERE id = $1 RETURNING interaction_generation`, albumID).Scan(&generation)
	return generation, err
}

func sweepIsOwed(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) (bool, error) {
	var owed bool
	err := tx.QueryRow(ctx, `SELECT interaction_cleanup FROM albums WHERE id = $1`, albumID).Scan(&owed)
	return owed, err
}

func sweepOwed(ctx context.Context, tx pgx.Tx, albumID uuid.UUID) error {
	_, err := tx.Exec(ctx, `UPDATE albums SET interaction_cleanup = TRUE WHERE id = $1`, albumID)
	return err
}

// Erasures outlive the sweep while a quarantined row could still be covered
func sweepDone(ctx context.Context, tx pgx.Tx, albumID uuid.UUID, dropErasures bool) error {
	if dropErasures {
		if _, err := tx.Exec(ctx,
			`DELETE FROM interaction_erasures WHERE album_id = $1`, albumID); err != nil {
			return err
		}
	}
	_, err := tx.Exec(ctx,
		`UPDATE albums SET interaction_cleanup = FALSE WHERE id = $1 AND interaction_cleanup`, albumID)
	return err
}
