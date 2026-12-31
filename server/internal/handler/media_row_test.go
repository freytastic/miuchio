package handler

import (
	"testing"

	"github.com/freytastic/miuchio/internal/model"
	"github.com/google/uuid"
)

func TestMediaRow_CarriesAlbumSeq(t *testing.T) {
	seq := int64(7)
	row := mediaRow(model.Media{ID: uuid.New(), AlbumID: uuid.New(), AlbumSeq: &seq})
	if row["album_seq"] != seq {
		t.Fatalf("album_seq = %v, want %d", row["album_seq"], seq)
	}
}

func TestMediaRow_OmitsMissingAlbumSeq(t *testing.T) {
	row := mediaRow(model.Media{ID: uuid.New(), AlbumID: uuid.New()})
	if _, ok := row["album_seq"]; ok {
		t.Fatalf("album_seq present for a row without one: %v", row["album_seq"])
	}
}

func TestMediaRow_CarriesTheSealedTimeOnlyWhenThereIsOne(t *testing.T) {
	row := mediaRow(model.Media{ID: uuid.New(), AlbumID: uuid.New(), TimeCT: []byte{1, 2, 3}})
	if row["time_ct"] != "AQID" {
		t.Fatalf("time_ct = %v, want AQID", row["time_ct"])
	}
	row = mediaRow(model.Media{ID: uuid.New(), AlbumID: uuid.New()})
	if _, ok := row["time_ct"]; ok {
		t.Fatalf("time_ct present for a row without one: %v", row["time_ct"])
	}
}

func TestMemberPreviewsJSON_CarriesTheSealedTimeOnlyWhenThereIsOne(t *testing.T) {
	rows := memberPreviewsJSON([]model.MemberPreview{
		{MemberToken: []byte{9}, TimeCT: []byte{1, 2, 3}},
		{MemberToken: []byte{8}},
	})
	if rows[0]["time_ct"] != "AQID" {
		t.Fatalf("time_ct = %v, want AQID", rows[0]["time_ct"])
	}
	if _, ok := rows[1]["time_ct"]; ok {
		t.Fatalf("time_ct present for a member without one: %v", rows[1]["time_ct"])
	}
}
