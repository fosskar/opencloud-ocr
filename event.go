package main

import (
	"encoding/json"
	"path"
	"strings"

	provider "github.com/cs3org/go-cs3apis/cs3/storage/provider/v1beta1"
)

// envelope matches go-micro messages on main-queue; reva puts event type in Metadata["eventtype"]
type envelope struct {
	Metadata map[string]string
	Payload  []byte
}

type uploadReady struct {
	UploadID      string
	Filename      string
	Failed        bool
	ExecutingUser *struct {
		ID *struct {
			OpaqueID string `json:"opaque_id"`
		} `json:"id"`
	}
	// ResourceID is canonical in opencloud 9 (reva v3); FileRef is legacy fallback
	ResourceID *provider.ResourceId
	FileRef    *provider.Reference
}

func (ev *uploadReady) ref() *provider.Reference {
	if ev.ResourceID != nil && ev.ResourceID.GetOpaqueId() != "" {
		return &provider.Reference{ResourceId: ev.ResourceID, Path: "."}
	}
	if ev.FileRef != nil && ev.FileRef.GetResourceId() != nil {
		return ev.FileRef
	}
	return nil
}

func parseUploadReady(data []byte) (*uploadReady, error) {
	var env envelope
	if err := json.Unmarshal(data, &env); err != nil {
		return nil, err
	}
	if env.Metadata["eventtype"] != "events.UploadReady" {
		return nil, nil
	}
	var ev uploadReady
	if err := json.Unmarshal(env.Payload, &ev); err != nil {
		return nil, err
	}
	return &ev, nil
}

const reasonNotPDF = "not a pdf"

// skipReason filters out non-pdfs, posix watcher events (no user), and own service-account uploads
func skipReason(ev *uploadReady, serviceAccountID string) string {
	switch {
	case ev.Failed:
		return "upload failed"
	case !strings.EqualFold(path.Ext(ev.Filename), ".pdf"):
		return reasonNotPDF
	case ev.ExecutingUser == nil || ev.ExecutingUser.ID == nil || ev.ExecutingUser.ID.OpaqueID == "":
		return "no executing user"
	case ev.ExecutingUser.ID.OpaqueID == serviceAccountID:
		return "own upload"
	case ev.ref() == nil:
		return "no file reference"
	}
	return ""
}
