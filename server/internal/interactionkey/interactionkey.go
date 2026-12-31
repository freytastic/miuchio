// Package interactionkey seals who wrote a heart or comment and on which
// upload, so a copy of the db alone cannot group them by author or photo
// Like userlink this protects data at rest, a live server holds the key
// It also seals the address each phone gets its alerts at
package interactionkey

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/hmac"
	"crypto/rand"
	"crypto/sha256"
	"encoding/binary"
	"errors"
	"fmt"
	"io"

	"github.com/google/uuid"
	"golang.org/x/crypto/hkdf"
)

const Version = 1

const (
	TokenLen = 32

	keyLen   = 32
	nonceLen = 12
	// author token || u32 generation || media id || upload id
	metadataLen = TokenLen + 4 + 16 + 16
)

type Purpose string

const (
	PurposeMetadata Purpose = "metadata"
	PurposePush     Purpose = "push"
)

var Purposes = []Purpose{PurposeMetadata, PurposePush}

// Changing any of these makes every existing record unreadable
var (
	infoMetadata = []byte("miuchio.interaction-metadata-v1")
	infoPush     = []byte("miuchio.push-registration-v1")
	infoPushTag  = []byte("miuchio.push-address-tag-v1")
	checkLabel   = []byte("miuchio.key-check-v1")
	checkValue   = []byte("miuchio interaction key check")
)

var (
	ErrDamaged        = errors.New("interactionkey: sealed metadata does not open")
	ErrUnknownVersion = errors.New("interactionkey: no key for this version")
)

type Keys struct {
	aeads   map[Purpose]cipher.AEAD
	pushTag []byte
}

func New(master []byte) (*Keys, error) {
	if len(master) < keyLen {
		return nil, errors.New("interactionkey: master key must be >= 32 bytes")
	}
	k := &Keys{aeads: map[Purpose]cipher.AEAD{}, pushTag: make([]byte, keyLen)}
	if _, err := io.ReadFull(hkdf.New(sha256.New, master, nil, infoPushTag), k.pushTag); err != nil {
		return nil, fmt.Errorf("interactionkey: derive push tag key: %w", err)
	}
	for purpose, info := range map[Purpose][]byte{
		PurposeMetadata: infoMetadata,
		PurposePush:     infoPush,
	} {
		sub := make([]byte, keyLen)
		if _, err := io.ReadFull(hkdf.New(sha256.New, master, nil, info), sub); err != nil {
			return nil, fmt.Errorf("interactionkey: derive %s key: %w", purpose, err)
		}
		block, err := aes.NewCipher(sub)
		if err != nil {
			return nil, fmt.Errorf("interactionkey: aes: %w", err)
		}
		if k.aeads[purpose], err = cipher.NewGCM(block); err != nil {
			return nil, fmt.Errorf("interactionkey: gcm: %w", err)
		}
	}
	return k, nil
}

// Binding is a row's clear columns, authenticated so its sealed metadata
// cannot be moved to another row
type Binding struct {
	AlbumID       uuid.UUID
	InteractionID uuid.UUID
	Format        byte
	Epoch         uint32
	CreatedSeq    int64
	KeyVersion    byte
}

func (b Binding) aad() []byte {
	out := make([]byte, 0, len(infoMetadata)+16+16+1+4+8+1)
	out = append(out, infoMetadata...)
	out = append(out, b.AlbumID[:]...)
	out = append(out, b.InteractionID[:]...)
	out = append(out, b.Format)
	out = binary.BigEndian.AppendUint32(out, b.Epoch)
	out = binary.BigEndian.AppendUint64(out, uint64(b.CreatedSeq))
	return append(out, b.KeyVersion)
}

type Metadata struct {
	Author     []byte
	Generation uint32
	MediaID    uuid.UUID
	UploadID   uuid.UUID
}

func (k *Keys) Seal(b Binding, m Metadata) ([]byte, error) {
	if b.KeyVersion != Version {
		return nil, ErrUnknownVersion
	}
	if len(m.Author) != TokenLen {
		return nil, errors.New("interactionkey: author token must be 32 bytes")
	}
	plain := make([]byte, 0, metadataLen)
	plain = append(plain, m.Author...)
	plain = binary.BigEndian.AppendUint32(plain, m.Generation)
	plain = append(plain, m.MediaID[:]...)
	plain = append(plain, m.UploadID[:]...)
	return k.seal(PurposeMetadata, plain, b.aad())
}

func (k *Keys) Open(b Binding, sealed []byte) (Metadata, error) {
	if b.KeyVersion != Version {
		return Metadata{}, ErrUnknownVersion
	}
	plain, err := k.open(PurposeMetadata, sealed, b.aad())
	if err != nil || len(plain) != metadataLen {
		return Metadata{}, ErrDamaged
	}
	m := Metadata{
		Author:     plain[:TokenLen:TokenLen],
		Generation: binary.BigEndian.Uint32(plain[TokenLen:]),
	}
	copy(m.MediaID[:], plain[TokenLen+4:])
	copy(m.UploadID[:], plain[TokenLen+20:])
	return m, nil
}

// PushRoute is a registration's clear columns, authenticated so its sealed
// address cannot be moved to another session
type PushRoute struct {
	SessionID  uuid.UUID
	Platform   string
	KeyVersion byte
}

func (r PushRoute) aad() []byte {
	out := append([]byte{}, infoPush...)
	out = append(out, r.SessionID[:]...)
	out = append(out, r.KeyVersion)
	return append(out, r.Platform...)
}

func (k *Keys) SealAddress(r PushRoute, address string) ([]byte, error) {
	if r.KeyVersion != Version {
		return nil, ErrUnknownVersion
	}
	return k.seal(PurposePush, []byte(address), r.aad())
}

func (k *Keys) OpenAddress(r PushRoute, sealed []byte) (string, error) {
	if r.KeyVersion != Version {
		return "", ErrUnknownVersion
	}
	plain, err := k.open(PurposePush, sealed, r.aad())
	if err != nil {
		return "", ErrDamaged
	}
	return string(plain), nil
}

// AddressTag is the same for the same phone, whichever session registers it
func (k *Keys) AddressTag(platform, address string) []byte {
	mac := hmac.New(sha256.New, k.pushTag)
	mac.Write([]byte(platform))
	mac.Write([]byte{0})
	mac.Write([]byte(address))
	return mac.Sum(nil)
}

func (k *Keys) SealCheck(p Purpose) ([]byte, error) {
	return k.seal(p, checkValue, checkAAD(p))
}

func (k *Keys) CheckOpens(p Purpose, sealed []byte) bool {
	plain, err := k.open(p, sealed, checkAAD(p))
	return err == nil && bytes.Equal(plain, checkValue)
}

func checkAAD(p Purpose) []byte {
	out := append([]byte{}, checkLabel...)
	out = append(out, Version)
	return append(out, p...)
}

func (k *Keys) seal(p Purpose, plain, aad []byte) ([]byte, error) {
	aead, ok := k.aeads[p]
	if !ok {
		return nil, fmt.Errorf("interactionkey: unknown purpose %q", p)
	}
	nonce := make([]byte, nonceLen, nonceLen+len(plain)+aead.Overhead())
	if _, err := rand.Read(nonce); err != nil {
		return nil, err
	}
	return aead.Seal(nonce, nonce, plain, aad), nil
}

func (k *Keys) open(p Purpose, sealed, aad []byte) ([]byte, error) {
	aead, ok := k.aeads[p]
	if !ok || len(sealed) < nonceLen {
		return nil, ErrDamaged
	}
	return aead.Open(nil, sealed[:nonceLen], sealed[nonceLen:], aad)
}
