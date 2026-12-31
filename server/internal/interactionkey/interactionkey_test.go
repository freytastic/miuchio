package interactionkey

import (
	"bytes"
	"errors"
	"testing"

	"github.com/google/uuid"
)

func TestMetadataOpensOnlyForItsOwnRow(t *testing.T) {
	k, err := New(bytes.Repeat([]byte{7}, 32))
	if err != nil {
		t.Fatal(err)
	}
	b := Binding{AlbumID: uuid.New(), InteractionID: uuid.New(), Format: 1, Epoch: 3, CreatedSeq: 9, KeyVersion: Version}
	want := Metadata{Author: bytes.Repeat([]byte{1}, TokenLen), Generation: 2, MediaID: uuid.New(), UploadID: uuid.New()}
	sealed, err := k.Seal(b, want)
	if err != nil {
		t.Fatal(err)
	}
	got, err := k.Open(b, sealed)
	if err != nil || !bytes.Equal(got.Author, want.Author) || got.Generation != want.Generation ||
		got.MediaID != want.MediaID || got.UploadID != want.UploadID {
		t.Fatalf("open = %+v, %v", got, err)
	}
	if again, _ := k.Seal(b, want); bytes.Equal(again, sealed) {
		t.Fatal("sealing twice must not repeat the bytes")
	}
	for name, change := range map[string]func(*Binding){
		"album":       func(b *Binding) { b.AlbumID = uuid.New() },
		"interaction": func(b *Binding) { b.InteractionID = uuid.New() },
		"format":      func(b *Binding) { b.Format++ },
		"epoch":       func(b *Binding) { b.Epoch++ },
		"sequence":    func(b *Binding) { b.CreatedSeq++ },
	} {
		moved := b
		change(&moved)
		if _, err := k.Open(moved, sealed); !errors.Is(err, ErrDamaged) {
			t.Errorf("another %s: %v", name, err)
		}
	}
	other := b
	other.KeyVersion++
	if _, err := k.Open(other, sealed); !errors.Is(err, ErrUnknownVersion) {
		t.Errorf("unknown version: %v", err)
	}
}

func TestAddressOpensOnlyForItsOwnSession(t *testing.T) {
	k, err := New(bytes.Repeat([]byte{7}, 32))
	if err != nil {
		t.Fatal(err)
	}
	r := PushRoute{SessionID: uuid.New(), Platform: "android", KeyVersion: Version}
	sealed, err := k.SealAddress(r, "phone")
	if err != nil {
		t.Fatal(err)
	}
	if got, err := k.OpenAddress(r, sealed); err != nil || got != "phone" {
		t.Fatalf("open = %q, %v", got, err)
	}
	other := r
	other.SessionID = uuid.New()
	if _, err := k.OpenAddress(other, sealed); !errors.Is(err, ErrDamaged) {
		t.Errorf("another session: %v", err)
	}
	other = r
	other.Platform = "ios"
	if _, err := k.OpenAddress(other, sealed); !errors.Is(err, ErrDamaged) {
		t.Errorf("another platform: %v", err)
	}
	if bytes.Equal(k.AddressTag("android", "phone"), k.AddressTag("ios", "phone")) ||
		!bytes.Equal(k.AddressTag("android", "phone"), k.AddressTag("android", "phone")) {
		t.Error("the tag must depend on the platform and address alone")
	}
}
