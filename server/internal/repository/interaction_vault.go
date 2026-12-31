package repository

import (
	"context"
	"errors"
	"sync/atomic"

	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var (
	ErrInteractionsProvisioned = errors.New("interaction key checks or data already exist")
	ErrInteractionsUnavailable = errors.New("interactions cannot be opened right now")
)

// InteractionVault uses the interaction key only once it opens the stored
// check records. A nil vault acts like a missing key
type InteractionVault struct {
	db    *pgxpool.Pool
	keys  *interactionkey.Keys
	setUp atomic.Bool
	ready atomic.Bool
}

func NewInteractionVault(db *pgxpool.Pool, keys *interactionkey.Keys) *InteractionVault {
	return &InteractionVault{db: db, keys: keys}
}

// SetUp stays true through a key outage
func (v *InteractionVault) SetUp() bool { return v != nil && v.setUp.Load() }

func (v *InteractionVault) Ready() bool { return v != nil && v.ready.Load() }

func (v *InteractionVault) Verify(ctx context.Context) error {
	rows, err := v.db.Query(ctx, `SELECT key_version, purpose, sealed FROM interaction_key_checks`)
	if err != nil {
		return err
	}
	opened, total := 0, 0
	var version int16
	var purpose string
	var sealed []byte
	if _, err := pgx.ForEachRow(rows, []any{&version, &purpose, &sealed}, func() error {
		total++
		if v.keys != nil && version == interactionkey.Version &&
			v.keys.CheckOpens(interactionkey.Purpose(purpose), sealed) {
			opened++
		}
		return nil
	}); err != nil {
		return err
	}
	data, err := hasInteractionData(ctx, v.db)
	if err != nil {
		return err
	}
	v.setUp.Store(total > 0 || data)
	v.ready.Store(opened == len(interactionkey.Purposes) && opened == total)
	return nil
}

func (v *InteractionVault) Provision(ctx context.Context) error {
	if v.keys == nil {
		return ErrInteractionsUnavailable
	}
	tx, err := v.db.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if _, err := tx.Exec(ctx, `LOCK TABLE interaction_key_checks IN ACCESS EXCLUSIVE MODE`); err != nil {
		return err
	}
	var checks bool
	if err := tx.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM interaction_key_checks)`).Scan(&checks); err != nil {
		return err
	}
	data, err := hasInteractionData(ctx, tx)
	if err != nil {
		return err
	}
	if checks || data {
		return ErrInteractionsProvisioned
	}
	for _, p := range interactionkey.Purposes {
		sealed, err := v.keys.SealCheck(p)
		if err != nil {
			return err
		}
		if _, err := tx.Exec(ctx,
			`INSERT INTO interaction_key_checks (key_version, purpose, sealed) VALUES ($1, $2, $3)`,
			interactionkey.Version, string(p), sealed,
		); err != nil {
			return err
		}
	}
	return tx.Commit(ctx)
}

type rowQuerier interface {
	QueryRow(ctx context.Context, sql string, args ...any) pgx.Row
}

func hasInteractionData(ctx context.Context, q rowQuerier) (bool, error) {
	var ok bool
	err := q.QueryRow(ctx,
		`SELECT EXISTS (SELECT 1 FROM interactions) OR EXISTS (SELECT 1 FROM interaction_quarantine)
		     OR EXISTS (SELECT 1 FROM push_registrations)`,
	).Scan(&ok)
	return ok, err
}
