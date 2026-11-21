package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestCurrentMemoryObservationUsesFreshGroundedEvidence(t *testing.T) {
	now := time.Now().UTC()
	observation, frame, err := currentMemoryObservation(
		memoryOwnerOne,
		assistantSnapshot{
			frame:   RawFrame{Width: 1, Height: 1, Pixels: []byte{1, 2, 3}},
			frameAt: now.Add(-time.Second),
			detections: DetectionResult{Objects: []Detection{{
				Name: "laptop", Confidence: 0.91,
				Box: &BoundingBox{Left: 0.4, Right: 0.6},
			}}},
			detectionsAt: now.Add(-time.Second),
			ocrText:      "Room 204",
			ocrAt:        now.Add(-2 * time.Second),
			scene: &SceneObservation{
				DoorState: "open", PathState: "unclear", DogContext: "no_dog",
			},
			sceneAt: now.Add(-2 * time.Second),
		},
		now,
	)
	if err != nil {
		t.Fatal(err)
	}
	if frame == nil || frame.Width != 1 {
		t.Fatalf("fresh frame was not retained: %#v", frame)
	}
	for _, expected := range []string{"laptop in the center", "Room 204", "Door open"} {
		if !strings.Contains(observation.Summary, expected) {
			t.Fatalf("summary %q is missing %q", observation.Summary, expected)
		}
	}
	if observation.Source != "manual:assistant" || len(observation.ObjectLabels) != 1 {
		t.Fatalf("unexpected manual observation: %#v", observation)
	}
}

func TestCurrentMemoryObservationRejectsStaleOrEmptyEvidence(t *testing.T) {
	now := time.Now().UTC()
	_, _, err := currentMemoryObservation(
		memoryOwnerOne,
		assistantSnapshot{frameAt: now.Add(-assistantFrameMaxAge - time.Second)},
		now,
	)
	if err == nil || !strings.Contains(err.Error(), "fresh camera") {
		t.Fatalf("expected stale-frame rejection, got %v", err)
	}
	_, _, err = currentMemoryObservation(
		memoryOwnerOne,
		assistantSnapshot{frameAt: now, frame: RawFrame{Width: 1, Height: 1}},
		now,
	)
	if err == nil || !strings.Contains(err.Error(), "no current observation") {
		t.Fatalf("expected empty-evidence rejection, got %v", err)
	}
}

func TestMemoryEmbeddingProviderDefaultsLocalAndAllowsGemini(t *testing.T) {
	t.Setenv("MMDB_EMBEDDING_PROVIDER", "")
	if provider := memoryEmbeddingProvider(); provider != "local" {
		t.Fatalf("unexpected default provider %q", provider)
	}
	t.Setenv("MMDB_EMBEDDING_PROVIDER", "gemini")
	if provider := memoryEmbeddingProvider(); provider != "gemini" {
		t.Fatalf("unexpected cloud provider %q", provider)
	}
}

func TestRequestMemoryDeleteRejectsInvalidIdentifiers(t *testing.T) {
	session := &VisionSession{}
	if err := session.requestMemoryDelete("bad request", "not-a-uuid"); err == nil {
		t.Fatal("expected invalid deletion request to be rejected")
	}
}

func TestPrivacyFailurePersistsMetadataWithoutAnyImage(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		http.Error(w, "intentional privacy failure", http.StatusServiceUnavailable)
	}))
	t.Cleanup(server.Close)
	t.Setenv("AI_PRIVACY_URL", server.URL)

	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })

	session := &VisionSession{ctx: context.Background()}
	observation, saved, err := session.enrichAndSaveMemory(
		context.Background(),
		MemoryObservation{
			OwnerID:      memoryOwnerOne,
			Summary:      "Observed a person beside a door.",
			ObjectLabels: []string{"person", "door"},
			Source:       "test:privacy-failure",
		},
		false,
		true,
		&RawFrame{Width: 1, Height: 1, Pixels: []byte{10, 20, 30}},
	)
	if err != nil || !saved {
		t.Fatalf("metadata fallback failed: saved=%v err=%v", saved, err)
	}
	if len(observation.ProtectedMedia) != 0 ||
		observation.MediaStorageKey != "" ||
		observation.RedactionVersion != "" ||
		!observation.FaceRedactedAt.IsZero() {
		t.Fatalf("privacy failure retained image metadata: %#v", observation)
	}
	items, err := store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 1 || items[0].MediaStorageKey != "" {
		t.Fatalf("privacy failure persisted an image: items=%#v err=%v", items, err)
	}
}
