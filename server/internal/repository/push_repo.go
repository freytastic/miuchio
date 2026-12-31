package repository

import (
	"context"
	"errors"

	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/jackc/pgx/v5/pgxpool"
)

var ErrPushUnavailable = errors.New("push registrations cannot be sealed right now")

// PushRepository keeps where each session gets its alerts. Addresses are
// sealed under the interaction vault's key
type PushRepository struct {
	DB     *pgxpool.Pool
	vault  *InteractionVault
	linker *userlink.Hasher
}

func NewPushRepository(db *pgxpool.Pool, vault *InteractionVault, linker *userlink.Hasher) *PushRepository {
	return &PushRepository{DB: db, vault: vault, linker: linker}
}

type PushRegistration struct {
	SessionID uuid.UUID
	Platform  string
	Address   string
	Types     []push.Type
}

// Register replaces the session's registration and takes the address from any
// other session. A session that ended meanwhile fails the foreign key
func (r *PushRepository) Register(ctx context.Context, in PushRegistration) error {
	if !r.vault.Ready() {
		return ErrPushUnavailable
	}
	route := interactionkey.PushRoute{SessionID: in.SessionID, Platform: in.Platform, KeyVersion: interactionkey.Version}
	sealed, err := r.vault.keys.SealAddress(route, in.Address)
	if err != nil {
		return err
	}
	tag := r.vault.keys.AddressTag(in.Platform, in.Address)
	err = pgx.BeginFunc(ctx, r.DB, func(tx pgx.Tx) error {
		if _, err := tx.Exec(ctx,
			`DELETE FROM push_registrations WHERE address_tag = $1 AND session_id <> $2`,
			tag, in.SessionID); err != nil {
			return err
		}
		_, err := tx.Exec(ctx,
			`INSERT INTO push_registrations (session_id, platform, key_version, sealed_address, address_tag, types)
			 VALUES ($1, $2, $3, $4, $5, $6)
			 ON CONFLICT (session_id) DO UPDATE SET
			   platform = EXCLUDED.platform, key_version = EXCLUDED.key_version,
			   sealed_address = EXCLUDED.sealed_address, address_tag = EXCLUDED.address_tag,
			   types = EXCLUDED.types`,
			in.SessionID, in.Platform, interactionkey.Version, sealed, tag, in.Types)
		return err
	})
	var pgErr *pgconn.PgError
	if errors.As(err, &pgErr) && pgErr.Code == "23503" {
		return ErrSessionNotFound
	}
	return err
}

func (r *PushRepository) Unregister(ctx context.Context, sessionID uuid.UUID) error {
	_, err := r.DB.Exec(ctx, `DELETE FROM push_registrations WHERE session_id = $1`, sessionID)
	return err
}

// PruneExpired forgets phones whose session ran out without a logout
func (r *PushRepository) PruneExpired(ctx context.Context) error {
	_, err := r.DB.Exec(ctx,
		`DELETE FROM push_registrations p USING sessions s
		 WHERE s.id = p.session_id AND s.expires_at <= now()`)
	return err
}

// Drop keeps the row when the phone replaced its address meanwhile
func (r *PushRepository) Drop(ctx context.Context, route push.Route) error {
	if !r.vault.Ready() {
		return ErrPushUnavailable
	}
	_, err := r.DB.Exec(ctx,
		`DELETE FROM push_registrations WHERE session_id = $1 AND address_tag = $2`,
		route.SessionID, r.vault.keys.AddressTag(route.Platform, route.Address))
	return err
}

// Who in the album a kind may reach. Someone who has not accepted this stay
// only hears that they were added
func pushStanding(k push.Kind) string {
	switch k {
	case push.AddedToAlbum:
		return `am.revoked_at IS NULL`
	case push.BecameOwner, push.RemovalRequested:
		return `am.revoked_at IS NULL AND am.role = 'admin'`
	case push.RemovedFromAlbum:
		return `am.revoked_at IS NOT NULL`
	default:
		return `am.revoked_at IS NULL AND am.accepted_joins = am.joins`
	}
}

// Routes checks membership, session and chosen types as they are now
func (r *PushRepository) Routes(ctx context.Context, e push.Event) ([]push.Route, error) {
	// The interaction upkeep already reports a key that fails its check
	if !r.vault.Ready() {
		return nil, nil
	}
	tokens, err := r.pushRecipients(ctx, e)
	if err != nil || len(tokens) == 0 {
		return nil, err
	}
	users := make([]uuid.UUID, 0, len(tokens))
	for id := range tokens {
		users = append(users, id)
	}
	rows, err := r.DB.Query(ctx,
		`SELECT p.session_id, s.user_id, p.platform, p.key_version, p.sealed_address
		 FROM push_registrations p
		 JOIN sessions s ON s.id = p.session_id
		 JOIN users u ON u.id = s.user_id
		 WHERE s.user_id = ANY($1) AND s.expires_at > now()
		   AND u.deleting_at IS NULL AND $2 = ANY(p.types)`,
		users, string(e.Kind.Type()))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	var out []push.Route
	for rows.Next() {
		var userID uuid.UUID
		var version int16
		var sealed []byte
		var route push.Route
		if err := rows.Scan(&route.SessionID, &userID, &route.Platform, &version, &sealed); err != nil {
			return nil, err
		}
		route.Address, err = r.vault.keys.OpenAddress(interactionkey.PushRoute{
			SessionID: route.SessionID, Platform: route.Platform, KeyVersion: byte(version),
		}, sealed)
		if err != nil {
			// Replaced the next time that phone registers
			continue
		}
		route.MemberToken = tokens[userID]
		out = append(out, route)
	}
	return out, rows.Err()
}

func (r *PushRepository) pushRecipients(ctx context.Context, e push.Event) (map[uuid.UUID][]byte, error) {
	rows, err := r.DB.Query(ctx,
		`SELECT ami.member_token, ami.user_id_enc
		 FROM album_members am
		 JOIN album_member_identities ami ON ami.member_token = am.member_token
		 WHERE am.album_id = $1 AND ($2::bytea IS NULL OR am.member_token = $2)
		   AND am.member_token IS DISTINCT FROM $3::bytea
		   AND `+pushStanding(e.Kind),
		e.AlbumID, e.To, e.Except)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[uuid.UUID][]byte{}
	for rows.Next() {
		var token, sealed []byte
		if err := rows.Scan(&token, &sealed); err != nil {
			return nil, err
		}
		userID, err := r.linker.Open(sealed, token)
		if err != nil {
			continue
		}
		out[userID] = token
	}
	return out, rows.Err()
}
