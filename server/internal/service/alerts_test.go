package service

import (
	"bytes"
	"context"
	"reflect"
	"testing"

	"github.com/freytastic/miuchio/internal/apierr"
	"github.com/freytastic/miuchio/internal/push"
	"github.com/freytastic/miuchio/internal/repository"
	"github.com/google/uuid"
)

type alertLog []push.Event

func (l *alertLog) Alert(e push.Event) { *l = append(*l, e) }

func (l *alertLog) want(t *testing.T, name string, want ...push.Event) {
	t.Helper()
	if !reflect.DeepEqual([]push.Event(*l), want) {
		t.Errorf("%s: alerts %+v\nwant %+v", name, *l, want)
	}
	*l = nil
}

func TestAlerts_ConfirmedPhotoOnce(t *testing.T) {
	svc, repo, s3 := newSvc(&fakeEpochs{cur: 3, exists: true})
	var alerts alertLog
	svc.SetAlerts(&alerts)
	album, uploader := uuid.New(), []byte{0xCC}
	in := validInput()
	res, err := svc.RequestUploadURL(context.Background(), album, uploader, in)
	if err != nil {
		t.Fatal(err)
	}
	row, err := repo.GetByID(context.Background(), res.MediaID, album)
	if err != nil {
		t.Fatal(err)
	}
	s3.headSize = row.BlobSize
	confirm := func() {
		t.Helper()
		if _, err := svc.ConfirmUpload(context.Background(), album, res.MediaID, uuid.New(), uploader); err != nil {
			t.Fatal(err)
		}
	}
	confirm()
	alerts.want(t, "confirm", push.Event{Kind: push.NewPhoto, AlbumID: album, Except: uploader})
	confirm()
	alerts.want(t, "confirm again")
}

type removalStore struct {
	MediaStore
	inserted bool
}

func (s removalStore) RequestRemoval(context.Context, uuid.UUID, uuid.UUID, []byte, []byte, uuid.UUID) (bool, error) {
	return s.inserted, nil
}

type interactionStore struct {
	InteractionStore
	stored repository.StoredInteraction
}

func (s interactionStore) Create(context.Context, repository.NewInteraction, func(context.Context) error) (repository.StoredInteraction, error) {
	return s.stored, nil
}

func TestAlerts_OnlyWhatIsNew(t *testing.T) {
	album, asker, owner := uuid.New(), []byte("asker"), []byte("owner")
	var alerts alertLog
	for _, inserted := range []bool{true, false} {
		svc := NewMediaService(removalStore{inserted: inserted}, nil, nil, nil, nil)
		svc.SetAlerts(&alerts)
		if err := svc.RequestRemoval(context.Background(), album, uuid.New(), asker, owner, uuid.New()); err != nil {
			t.Fatal(err)
		}
		var want []push.Event
		if inserted {
			want = []push.Event{{Kind: push.RemovalRequested, AlbumID: album, To: owner, Except: asker}}
		}
		alerts.want(t, "removal request", want...)

		heart := NewInteractionService(interactionStore{stored: repository.StoredInteraction{Created: inserted, Uploader: owner}},
			nil, nil, nil, nil, nil, true)
		heart.SetAlerts(&alerts)
		if _, err := heart.Create(context.Background(), repository.NewInteraction{
			AlbumID: album, Author: asker, Format: InteractionFormat,
			Payload: make([]byte, InteractionPayloadLen), BlobSHA256: make([]byte, sha256Len),
		}); err != nil {
			t.Fatal(err)
		}
		want = nil
		if inserted {
			want = []push.Event{{Kind: push.NewInteraction, AlbumID: album, To: owner, Except: asker}}
		}
		alerts.want(t, "interaction", want...)
	}
}

func TestAlerts_DeletedAccountOnlyLeaves(t *testing.T) {
	svc := NewAccountDeletionService(nil, nil, nil)
	var alerts alertLog
	svc.SetAlerts(&alerts)
	album, gone := uuid.New(), []byte("gone")
	for _, outcome := range []repository.DeletionOutcome{repository.OutcomeDeleteAlbum, repository.OutcomeDeleteShared} {
		svc.afterRemoval(context.Background(), repository.MembershipRemoval{AlbumID: album, MemberToken: gone, Outcome: outcome})
	}
	alerts.want(t, "deleted album")
	svc.afterRemoval(context.Background(), repository.MembershipRemoval{AlbumID: album, MemberToken: gone, Outcome: repository.OutcomeLeave})
	alerts.want(t, "left", push.Event{Kind: push.MembersChanged, AlbumID: album, Except: gone})
}

type pushStore struct {
	PushStore
	saved []repository.PushRegistration
}

func (s *pushStore) Register(_ context.Context, in repository.PushRegistration) error {
	s.saved = append(s.saved, in)
	return nil
}

func TestPushRegister_ChecksTheRequest(t *testing.T) {
	store := &pushStore{}
	svc := NewPushService(store, []string{push.Android})
	for name, c := range map[string]struct {
		in   repository.PushRegistration
		code string
	}{
		"platform":     {repository.PushRegistration{Platform: "web", Address: "a", Types: push.Types}, "E_VALIDATION"},
		"no address":   {repository.PushRegistration{Platform: push.Android, Types: push.Types}, "E_VALIDATION"},
		"long address": {repository.PushRegistration{Platform: push.Android, Address: string(bytes.Repeat([]byte("a"), maxPushAddress+1)), Types: push.Types}, "E_VALIDATION"},
		"no types":     {repository.PushRegistration{Platform: push.Android, Address: "a"}, "E_VALIDATION"},
		"unknown type": {repository.PushRegistration{Platform: push.Android, Address: "a", Types: []push.Type{"covers"}}, "E_VALIDATION"},
		"no sender":    {repository.PushRegistration{Platform: push.IOS, Address: "a", Types: push.Types}, "E_PUSH_UNAVAILABLE"},
	} {
		if err := svc.Register(context.Background(), c.in); !apierr.IsCode(err, c.code) {
			t.Errorf("%s: %v, want %s", name, err, c.code)
		}
	}
	if err := svc.Register(context.Background(), repository.PushRegistration{
		Platform: push.Android, Address: "a", Types: []push.Type{push.Photos, push.Albums, push.Photos},
	}); err != nil {
		t.Fatal(err)
	}
	if len(store.saved) != 1 || !reflect.DeepEqual(store.saved[0].Types, []push.Type{push.Albums, push.Photos}) {
		t.Fatalf("saved %+v", store.saved)
	}
}
