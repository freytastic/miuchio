package repository_test

import (
	"bytes"
	"context"
	"crypto/rand"
	"errors"
	"slices"
	"testing"

	"github.com/freytastic/miuchio/internal/e2ee/authority"
	"github.com/freytastic/miuchio/internal/interactionkey"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/freytastic/miuchio/internal/userlink"
	"github.com/google/uuid"
)

// Uses a real database because every rule here holds only under the album lock
type interactionEnv struct {
	*handoverEnv
	vault *repository.InteractionVault
	items *repository.InteractionRepository
}

func interactionVault(t *testing.T, e *rotationEnv, secret byte) *repository.InteractionVault {
	t.Helper()
	keys, err := interactionkey.New(bytes.Repeat([]byte{secret}, 32))
	if err != nil {
		t.Fatal(err)
	}
	return repository.NewInteractionVault(e.pool, keys)
}

func newInteractionEnv(t *testing.T) *interactionEnv {
	t.Helper()
	e := &interactionEnv{handoverEnv: newHandoverEnv(t)}
	ctx := context.Background()
	reset := func() {
		_, _ = e.pool.Exec(ctx, `TRUNCATE interactions, interaction_quarantine, interaction_key_checks, push_registrations`)
		_, _ = e.pool.Exec(ctx, `DELETE FROM media_object_cleanup`)
	}
	reset()
	t.Cleanup(reset)
	e.vault = interactionVault(t, e.rotationEnv, 0x51)
	if err := e.vault.Provision(ctx); err != nil {
		t.Fatalf("provision: %v", err)
	}
	e.use(t, e.vault)
	return e
}

func (e *interactionEnv) use(t *testing.T, v *repository.InteractionVault) {
	t.Helper()
	if err := v.Verify(context.Background()); err != nil {
		t.Fatalf("verify: %v", err)
	}
	e.vault = v
	e.items = repository.NewInteractionRepository(e.pool, v)
	e.repo.SetInteractions(v)
	e.media.SetInteractions(v)
}

func admitAll(context.Context) error { return nil }

func (e *interactionEnv) on(t *testing.T, media uuid.UUID, author []byte, user uuid.UUID) repository.NewInteraction {
	t.Helper()
	in := repository.NewInteraction{
		AlbumID: e.album, ID: uuid.New(), MediaID: media, UserID: user, Author: author,
		Format: 1, Payload: make([]byte, 1053),
	}
	_, _ = rand.Read(in.Payload)
	if err := e.pool.QueryRow(context.Background(),
		`SELECT m.reservation_id, m.blob_sha256, m.thumb_sha256, a.interaction_generation,
		        (SELECT MAX(epoch) FROM album_epochs WHERE album_id = a.id),
		        (SELECT joins FROM album_members WHERE member_token = $2)
		 FROM media m JOIN albums a ON a.id = m.album_id WHERE m.id = $1`, media, author,
	).Scan(&in.UploadID, &in.BlobSHA256, &in.ThumbSHA256, &in.Base, &in.Epoch, &in.Generation); err != nil {
		t.Fatal(err)
	}
	return in
}

func (e *interactionEnv) add(t *testing.T, media uuid.UUID, author []byte, user uuid.UUID) uuid.UUID {
	t.Helper()
	in := e.on(t, media, author, user)
	if _, err := e.items.Create(context.Background(), in, admitAll); err != nil {
		t.Fatalf("create: %v", err)
	}
	return in.ID
}

func (e *interactionEnv) photoOf(t *testing.T, uploader []byte) uuid.UUID {
	t.Helper()
	id, _ := e.addPhotoID(t, e.album, uploader, true)
	return id
}

func (e *interactionEnv) live(t *testing.T) []uuid.UUID {
	t.Helper()
	page, err := e.items.Page(context.Background(),
		repository.InteractionQuery{AlbumID: e.album, Caller: e.admin, Limit: 100})
	if err != nil {
		t.Fatalf("snapshot: %v", err)
	}
	out := make([]uuid.UUID, len(page.Changes))
	for i, c := range page.Changes {
		out[i] = c.ID
	}
	return out
}

func (e *interactionEnv) wantLive(t *testing.T, want ...uuid.UUID) {
	t.Helper()
	if got := e.live(t); !slices.Equal(got, want) {
		t.Fatalf("live = %v, want %v", got, want)
	}
}

func (e *interactionEnv) rejoin(t *testing.T, token []byte) {
	t.Helper()
	if _, err := e.pool.Exec(context.Background(),
		`UPDATE album_members SET revoked_at = NULL, joins = joins + 1, acked_joins = joins + 1
		 WHERE member_token = $1`, token); err != nil {
		t.Fatal(err)
	}
}

func TestInteractionCreate_ChecksEverythingUnderTheLock(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.admin)

	admitted := 0
	admit := func(context.Context) error { admitted++; return nil }
	in := e.on(t, photo, e.member, e.joiner)
	first, err := e.items.Create(ctx, in, admit)
	if err != nil || !first.Created {
		t.Fatalf("create: %+v, %v", first, err)
	}
	again, err := e.items.Create(ctx, in, admit)
	if err != nil || again.Created || again.Seq != first.Seq {
		t.Fatalf("retry: %+v, %v, want the first result", again, err)
	}
	if admitted != 1 {
		t.Fatalf("quota taken %d times, want once", admitted)
	}

	refused := func(name string, want error, change func(*repository.NewInteraction)) {
		t.Helper()
		bad := e.on(t, photo, e.member, e.joiner)
		change(&bad)
		if _, err := e.items.Create(ctx, bad, admitAll); !errors.Is(err, want) {
			t.Errorf("%s: %v, want %v", name, err, want)
		}
	}
	refused("same id, other bytes", repository.ErrInteractionReused, func(n *repository.NewInteraction) { n.ID = in.ID })
	refused("same id, other author", repository.ErrInteractionReused, func(n *repository.NewInteraction) {
		*n = in
		n.Author, n.UserID = e.admin, e.owner
	})
	refused("another upload", repository.ErrMediaChanged, func(n *repository.NewInteraction) { n.UploadID = uuid.New() })
	refused("another file", repository.ErrMediaChanged, func(n *repository.NewInteraction) { n.BlobSHA256 = make([]byte, 31) })
	refused("claims no thumbnail", repository.ErrMediaChanged, func(n *repository.NewInteraction) { n.ThumbSHA256 = nil })
	refused("old membership", repository.ErrMembershipChanged, func(n *repository.NewInteraction) { n.Generation++ })
	refused("cursor from the future", repository.ErrCursorStale, func(n *repository.NewInteraction) { n.Base += 10 })
	refused("another epoch", repository.ErrEpochMismatch, func(n *repository.NewInteraction) { n.Epoch++ })
	if _, err := e.pool.Exec(ctx, `UPDATE album_members SET acked_joins = 0 WHERE member_token = $1`, e.member); err != nil {
		t.Fatal(err)
	}
	refused("no join receipt", repository.ErrNotJoined, func(*repository.NewInteraction) {})
	if _, err := e.pool.Exec(ctx, `UPDATE album_members SET acked_joins = joins WHERE member_token = $1`, e.member); err != nil {
		t.Fatal(err)
	}

	if _, err := e.items.Delete(ctx, repository.InteractionRemoval{
		AlbumID: e.album, ID: in.ID, Caller: e.member, Generation: in.Generation}); err != nil {
		t.Fatal(err)
	}
	refused("deleted id", repository.ErrInteractionDeleted, func(n *repository.NewInteraction) { n.ID = in.ID })
	e.wantLive(t)

	third := e.secondSigner(t, "member")
	if _, err := e.repo.RevokeMemberTx(ctx, e.album, e.admin, third, repository.KeepMedia); err != nil {
		t.Fatal(err)
	}
	refused("rotation owed", repository.ErrPendingRotation, func(*repository.NewInteraction) {})
}

func TestInteractionDelete_AuthorOrTheCurrentOwner(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.admin)
	mine := e.add(t, photo, e.member, e.joiner)
	theirs := e.add(t, photo, e.admin, e.owner)
	del := func(id uuid.UUID, caller []byte, term *int) error {
		_, err := e.items.Delete(ctx, repository.InteractionRemoval{
			AlbumID: e.album, ID: id, Caller: caller, Generation: 1, AdminTerm: term})
		return err
	}
	zero, one := 0, 1
	if err := del(theirs, e.member, &zero); !errors.Is(err, repository.ErrNotAlbumAdmin) {
		t.Fatalf("member deleting the owner's: %v", err)
	}
	if err := del(mine, e.admin, nil); !errors.Is(err, repository.ErrNotAlbumAdmin) {
		t.Fatalf("owner without naming a term: %v", err)
	}
	if _, err := e.repo.HandoverTx(ctx, e.request(t, e.admin, e.member, 1, authority.ModeStay, false)); err != nil {
		t.Fatal(err)
	}
	if err := del(mine, e.admin, &zero); !errors.Is(err, repository.ErrNotAlbumAdmin) {
		t.Fatalf("old owner after a handover: %v", err)
	}
	if err := del(theirs, e.member, &zero); !errors.Is(err, repository.ErrOwnerChanged) {
		t.Fatalf("new owner with the old term: %v", err)
	}
	if err := del(theirs, e.member, &one); err != nil {
		t.Fatalf("new owner: %v", err)
	}
	if err := del(theirs, e.member, &one); err != nil {
		t.Fatalf("repeating a delete: %v", err)
	}
	e.wantLive(t, mine)
}

func TestInteractionSweep_FollowsDepartureChoices(t *testing.T) {
	yes, no := true, false
	for name, tc := range map[string]struct {
		media       repository.DepartingMedia
		explicit    *bool
		saved       bool
		removeAll   bool
		onOwnPhoto  bool
		onOthers    bool
		otherOnMine bool
	}{
		"keep both":                {media: repository.KeepMedia, explicit: &no, saved: true, onOwnPhoto: true, onOthers: true, otherOnMine: true},
		"keep photos only":         {media: repository.KeepMedia, explicit: &yes, otherOnMine: true},
		"keep comments only":       {media: repository.DeleteMedia, explicit: &no, onOthers: true},
		"delete both":              {media: repository.DeleteMedia, explicit: &yes},
		"saved choice deletes":     {media: repository.KeepMedia, saved: true, otherOnMine: true},
		"moderated on the way out": {media: repository.KeepMedia, removeAll: true, otherOnMine: true},
	} {
		t.Run(name, func(t *testing.T) {
			e := newInteractionEnv(t)
			ctx := context.Background()
			own, other := e.photoOf(t, e.member), e.photoOf(t, e.admin)
			ids := map[string]uuid.UUID{
				"onOwnPhoto":  e.add(t, own, e.member, e.joiner),
				"onOthers":    e.add(t, other, e.member, e.joiner),
				"otherOnMine": e.add(t, own, e.admin, e.owner),
			}
			ownersOwn := e.add(t, other, e.admin, e.owner)
			if err := repository.NewUserRepository(e.pool).SetLeavePreferences(ctx, e.joiner,
				repository.LeavePreferences{DeleteInteractions: &tc.saved}); err != nil {
				t.Fatal(err)
			}
			if _, err := e.repo.DepartTx(ctx, repository.Departure{
				AlbumID: e.album, CallerToken: e.admin, TargetToken: e.member, Media: tc.media,
				DeleteInteractions: tc.explicit, RemoveAllInteractions: tc.removeAll,
			}); err != nil {
				t.Fatal(err)
			}
			want := []uuid.UUID{}
			for _, k := range []struct {
				id   uuid.UUID
				kept bool
			}{{ids["onOwnPhoto"], tc.onOwnPhoto}, {ids["onOthers"], tc.onOthers}, {ids["otherOnMine"], tc.otherOnMine}, {ownersOwn, true}} {
				if k.kept {
					want = append(want, k.id)
				}
			}
			e.wantLive(t, want...)
		})
	}
}

func TestInteractionSweep_KeyOutageKeepsTheDecision(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	healthy := e.vault
	photo, doomedPhoto := e.photoOf(t, e.admin), e.photoOf(t, e.admin)
	e.add(t, photo, e.member, e.joiner)
	e.add(t, doomedPhoto, e.admin, e.owner)
	kept := e.add(t, photo, e.admin, e.owner)

	e.use(t, interactionVault(t, e.rotationEnv, 0x99))
	if e.vault.Ready() || !e.vault.SetUp() {
		t.Fatal("a wrong key must read as set up but not ready")
	}
	if err := e.vault.Provision(ctx); !errors.Is(err, repository.ErrInteractionsProvisioned) {
		t.Fatalf("provisioning over existing checks: %v", err)
	}
	if _, err := e.media.DeleteMedia(ctx, e.album, doomedPhoto, e.admin, uuid.Nil); err != nil {
		t.Fatalf("photo deletion during the outage: %v", err)
	}
	yes := true
	if _, err := e.repo.DepartTx(ctx, repository.Departure{
		AlbumID: e.album, CallerToken: e.member, TargetToken: e.member, DeleteInteractions: &yes,
	}); err != nil {
		t.Fatalf("leaving during the outage: %v", err)
	}
	if !e.required(t) {
		t.Fatal("the departure must still owe a rotation")
	}
	if _, err := e.items.Page(ctx, repository.InteractionQuery{AlbumID: e.album, Caller: e.admin, Limit: 10}); !errors.Is(err, repository.ErrInteractionsUnavailable) {
		t.Fatalf("reading during the outage: %v", err)
	}

	// Back before the key is, with a new comment the old decision must not reach
	e.rejoin(t, e.member)
	e.rotate(t, 1, e.admin, e.member)
	e.use(t, healthy)
	e.wantLive(t, kept)
	fresh := e.add(t, photo, e.member, e.joiner)
	e.wantLive(t, kept, fresh)
}

// Whichever request finishes an owed sweep, the other phones must hear of it
func TestInteractionSweep_NamesTheGenerationItReached(t *testing.T) {
	ctx := context.Background()
	for name, finish := range map[string]func(*testing.T, *interactionEnv, uuid.UUID) int64{
		"cleanup job": func(t *testing.T, e *interactionEnv, _ uuid.UUID) int64 {
			settled, err := e.items.SettleOwed(ctx)
			if err != nil || len(settled) != 1 || settled[0].AlbumID != e.album {
				t.Fatalf("settled = %+v, %v", settled, err)
			}
			return settled[0].Generation
		},
		"reading": func(t *testing.T, e *interactionEnv, _ uuid.UUID) int64 {
			page, err := e.items.Page(ctx, repository.InteractionQuery{AlbumID: e.album, Caller: e.admin, Limit: 10})
			if err != nil {
				t.Fatal(err)
			}
			return page.Repaired
		},
		"deleting something already gone": func(t *testing.T, e *interactionEnv, gone uuid.UUID) int64 {
			generation, err := e.items.Delete(ctx, repository.InteractionRemoval{
				AlbumID: e.album, ID: gone, Caller: e.admin, Generation: 1,
			})
			if err != nil {
				t.Fatal(err)
			}
			return generation
		},
	} {
		t.Run(name, func(t *testing.T) {
			e := newInteractionEnv(t)
			healthy := e.vault
			photo := e.photoOf(t, e.admin)
			gone := e.add(t, photo, e.admin, e.owner)
			if _, err := e.items.Delete(ctx, repository.InteractionRemoval{
				AlbumID: e.album, ID: gone, Caller: e.admin, Generation: 1,
			}); err != nil {
				t.Fatal(err)
			}
			e.add(t, photo, e.member, e.joiner)
			e.use(t, interactionVault(t, e.rotationEnv, 0x99))
			yes := true
			if _, err := e.repo.DepartTx(ctx, repository.Departure{
				AlbumID: e.album, CallerToken: e.member, TargetToken: e.member, DeleteInteractions: &yes,
			}); err != nil {
				t.Fatal(err)
			}
			e.use(t, healthy)
			reached := finish(t, e, gone)
			page, err := e.items.Page(ctx, repository.InteractionQuery{AlbumID: e.album, Caller: e.admin, Limit: 10})
			if err != nil {
				t.Fatal(err)
			}
			if reached == 0 || reached != page.Through {
				t.Fatalf("named generation %d, the album is at %d", reached, page.Through)
			}
		})
	}
}

func TestInteractionQuarantine_IsolatesOneRow(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.admin)
	kept := e.add(t, photo, e.admin, e.owner)
	damaged := e.add(t, photo, e.member, e.joiner)
	flip := func(table string) {
		t.Helper()
		if _, err := e.pool.Exec(ctx,
			`UPDATE `+table+` SET sealed_metadata = set_byte(sealed_metadata, 20, get_byte(sealed_metadata, 20) # 1)
			 WHERE interaction_id = $1`, damaged); err != nil {
			t.Fatal(err)
		}
	}
	flip("interactions")
	e.wantLive(t, kept)
	since := int64(2)
	if _, err := e.items.Page(ctx, repository.InteractionQuery{AlbumID: e.album, Caller: e.admin, Since: &since, Limit: 10}); !errors.Is(err, repository.ErrCursorStale) {
		t.Fatalf("a cursor from before the quarantine: %v, want a fresh snapshot", err)
	}

	yes := true
	if _, err := e.repo.DepartTx(ctx, repository.Departure{
		AlbumID: e.album, CallerToken: e.member, TargetToken: e.member, DeleteInteractions: &yes,
	}); err != nil {
		t.Fatal(err)
	}
	e.rejoin(t, e.member)
	e.rotate(t, 1, e.admin, e.member)
	fresh := e.add(t, photo, e.member, e.joiner)

	flip("interaction_quarantine")
	if _, err := e.items.SettleOwed(ctx); err != nil {
		t.Fatal(err)
	}
	e.wantLive(t, kept, fresh)
	if n, _ := e.items.QuarantinedCount(ctx); n != 0 {
		t.Fatalf("%d rows still quarantined", n)
	}
}

func TestInteractionRemoveByAuthor_OnlyADepartedAuthor(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.admin)
	kept := e.add(t, photo, e.admin, e.owner)
	spam := e.add(t, photo, e.member, e.joiner)
	e.add(t, photo, e.member, e.joiner)
	remove := func(id uuid.UUID, term int) error {
		_, err := e.items.RemoveByAuthor(ctx, repository.InteractionRemoval{
			AlbumID: e.album, ID: id, Caller: e.admin, Generation: 1, AdminTerm: &term})
		return err
	}
	if err := remove(spam, 0); !errors.Is(err, repository.ErrAuthorActive) {
		t.Fatalf("an active author: %v", err)
	}
	if _, err := e.repo.RevokeMemberTx(ctx, e.album, e.member, e.member, repository.KeepMedia); err != nil {
		t.Fatal(err)
	}
	if err := remove(spam, 1); !errors.Is(err, repository.ErrOwnerChanged) {
		t.Fatalf("a wrong term: %v", err)
	}
	if err := remove(uuid.New(), 0); !errors.Is(err, repository.ErrInteractionNotFound) {
		t.Fatalf("a missing selector: %v", err)
	}
	if err := remove(spam, 0); err != nil {
		t.Fatal(err)
	}
	e.wantLive(t, kept)
}

func TestInteractionPage_PagesDeltasAndPruning(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.admin)
	a, b := e.add(t, photo, e.admin, e.owner), e.add(t, photo, e.admin, e.owner)
	c := e.add(t, photo, e.member, e.joiner)
	if _, err := e.items.Delete(ctx, repository.InteractionRemoval{AlbumID: e.album, ID: b, Caller: e.admin, Generation: 1}); err != nil {
		t.Fatal(err)
	}

	read := func(since *int64) (ids []uuid.UUID, deleted []uuid.UUID) {
		t.Helper()
		q := repository.InteractionQuery{AlbumID: e.album, Caller: e.member, Since: since, Limit: 1}
		for {
			page, err := e.items.Page(ctx, q)
			if err != nil {
				t.Fatal(err)
			}
			for _, ch := range page.Changes {
				if ch.Deleted {
					deleted = append(deleted, ch.ID)
				} else {
					ids = append(ids, ch.ID)
				}
			}
			if page.Next == 0 {
				return
			}
			q.Through, q.After = &page.Through, page.Next
		}
	}
	if ids, deleted := read(nil); !slices.Equal(ids, []uuid.UUID{a, c}) || deleted != nil {
		t.Fatalf("snapshot = %v, %v", ids, deleted)
	}
	since := int64(2)
	if ids, deleted := read(&since); !slices.Equal(ids, []uuid.UUID{c}) || !slices.Equal(deleted, []uuid.UUID{b}) {
		t.Fatalf("delta = %v, %v", ids, deleted)
	}

	if _, err := e.pool.Exec(ctx, `UPDATE interaction_deletions SET expires_hour = now() WHERE album_id = $1`, e.album); err != nil {
		t.Fatal(err)
	}
	if err := e.items.PruneMarkers(ctx); err != nil {
		t.Fatal(err)
	}
	if _, err := e.items.Page(ctx, repository.InteractionQuery{AlbumID: e.album, Caller: e.member, Since: &since, Limit: 10}); !errors.Is(err, repository.ErrCursorStale) {
		t.Fatalf("a cursor below the pruned marker: %v", err)
	}
	stale := e.on(t, photo, e.admin, e.owner)
	stale.ID, stale.Base = b, since
	if _, err := e.items.Create(ctx, stale, admitAll); !errors.Is(err, repository.ErrCursorStale) {
		t.Fatalf("resending a pruned deletion: %v", err)
	}
}

func TestHandover_InteractionChoiceIsPartOfTheRequest(t *testing.T) {
	e := newInteractionEnv(t)
	ctx := context.Background()
	photo := e.photoOf(t, e.member)
	e.add(t, photo, e.admin, e.owner)
	yes, no := true, false
	req := e.request(t, e.admin, e.member, 1, authority.ModeLeave, false)
	req.DeleteInteractions = &yes
	if _, err := e.repo.HandoverTx(ctx, req); err != nil {
		t.Fatal(err)
	}
	if again, err := e.repo.HandoverTx(ctx, req); err != nil || again.Committed {
		t.Fatalf("exact retry: %+v, %v", again, err)
	}
	for _, other := range []*bool{nil, &no} {
		req.DeleteInteractions = other
		if _, err := e.repo.HandoverTx(ctx, req); !errors.Is(err, repository.ErrHandoverReused) {
			t.Fatalf("retry with another choice: %v", err)
		}
	}
	var left int
	if err := e.pool.QueryRow(ctx, `SELECT count(*) FROM interactions WHERE album_id = $1`, e.album).Scan(&left); err != nil || left != 0 {
		t.Fatalf("%d interactions left, %v", left, err)
	}
}

func TestAccountDeletion_KeepsWhatWasChosen(t *testing.T) {
	for _, choices := range []repository.DeletionChoices{{}, {KeepMedia: true, KeepInteractions: true}} {
		e := newDeletionEnv(t)
		ctx := context.Background()
		e.deletions.SetInteractions(nil)
		if err := e.deletions.Accept(ctx, e.user, []uuid.UUID{e.shared}, choices, e.receipt(t)); err != nil {
			t.Fatal(err)
		}
		e.runJob(t, nil)
		want := 0
		if choices.KeepMedia {
			want = 1
		}
		if n := e.count(t, `SELECT count(*) FROM media WHERE album_id = $1 AND storage_key = ANY($2)`, e.joined, e.userKeys); n != want {
			t.Errorf("%+v: %d photos kept, want %d", choices, n, want)
		}
		if n := e.count(t, `SELECT count(*) FROM album_member_identities WHERE user_handle = $1`, e.linker.Hash(e.user)); n != 0 {
			t.Errorf("%+v: %d rows still link to the account", choices, n)
		}
		if n := e.count(t, `SELECT count(*) FROM users WHERE id = $1`, e.user); n != 0 {
			t.Errorf("%+v: the account survived", choices)
		}
	}
}

// The job finds them gone already, so the removal has to follow what they chose
func TestAccountDeletion_RemovedByTheOwnerBeforeTheJob(t *testing.T) {
	linker, err := userlink.New(bytes.Repeat([]byte{0x42}, 32))
	if err != nil {
		t.Fatal(err)
	}
	for _, keep := range []bool{false, true} {
		e := newInteractionEnv(t)
		ctx := context.Background()
		theirs, others := e.photoOf(t, e.member), e.photoOf(t, e.admin)
		earlier := e.add(t, others, e.member, e.joiner)
		e.rejoin(t, e.member)
		later := e.add(t, others, e.member, e.joiner)

		// The leave setting says the opposite of the deletion
		if err := repository.NewUserRepository(e.pool).SetLeavePreferences(ctx, e.joiner,
			repository.LeavePreferences{DeleteMedia: &keep, DeleteInteractions: &keep}); err != nil {
			t.Fatal(err)
		}
		receipt := make([]byte, 32)
		_, _ = rand.Read(receipt)
		t.Cleanup(func() {
			_, _ = e.pool.Exec(ctx, `DELETE FROM account_deletion_receipts WHERE receipt_hash = $1`, receipt)
		})
		deletions := repository.NewAccountDeletionRepository(e.pool, linker)
		if err := deletions.Accept(ctx, e.joiner, nil,
			repository.DeletionChoices{KeepMedia: keep, KeepInteractions: keep}, receipt); err != nil {
			t.Fatal(err)
		}
		if _, err := e.repo.RevokeMemberTx(ctx, e.album, e.admin, e.member, repository.PreferredMedia); err != nil {
			t.Fatal(err)
		}
		if _, err := deletions.RemoveMembership(ctx, e.joiner, e.album); err != nil {
			t.Fatal(err)
		}

		var left int
		if err := e.pool.QueryRow(ctx, `SELECT count(*) FROM media WHERE id = $1`, theirs).Scan(&left); err != nil {
			t.Fatal(err)
		}
		if (left == 1) != keep {
			t.Errorf("keep=%v: %d of their photos left", keep, left)
		}
		if keep {
			e.wantLive(t, earlier, later)
		} else {
			e.wantLive(t)
		}
	}
}
