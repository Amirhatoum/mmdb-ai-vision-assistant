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

// Live detections are saved only while the user has memory on, and then at
// most once per scene change (see TestAutoMemoryIsThrottledAndChangeBased).
func TestPublishingLiveDetectionsPersistsOnlyWithMemoryOn(t *testing.T) {
	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })

	session := newVisionSession(memoryOwnerOne)
	defer unregisterVisionSession(session)
	now := time.Now().UTC()
	laptop := DetectionResult{Objects: []Detection{{Name: "laptop", Confidence: 0.94}}}
	session.publishDetections(laptop, now, now)
	waitForMemorySlot(t, session)
	items, err := store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 0 {
		t.Fatalf("detections persisted while memory was off: %#v", items)
	}

	session.configureMemory(true, false, false, false)
	session.publishDetections(laptop, now.Add(time.Second), now.Add(time.Second))
	waitForMemorySlot(t, session)
	items, err = store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].Source != "local:yolo" {
		t.Fatalf("memory on: want one automatic memory, got %#v", items)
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

func TestRequestedMemoryLocationRequiresConsentAndFreshCoordinates(t *testing.T) {
	now := time.Now().UTC()
	accuracy := 7.5
	location := &memoryLocationInput{
		Latitude: 33.8938, Longitude: 35.5018, AccuracyMeters: &accuracy,
		AcquiredAt: now.Add(-2 * time.Second).Format(time.RFC3339Nano),
	}
	observation := MemoryObservation{CreatedAt: now.Add(-3 * time.Second)}
	if err := applyRequestedMemoryLocation(
		&observation, true, true, location, now,
	); err != nil {
		t.Fatal(err)
	}
	if observation.LocationStatus != "available" || observation.Latitude == nil ||
		*observation.Latitude != location.Latitude || observation.LocationAcquiredAt == nil {
		t.Fatalf("fresh location was not applied: %#v", observation)
	}

	for name, testCase := range map[string]struct {
		requested bool
		consented bool
		location  *memoryLocationInput
	}{
		"without-consent": {true, false, location},
		"without-request": {false, true, location},
		"stale": {true, true, &memoryLocationInput{
			Latitude: 33.8938, Longitude: 35.5018,
			AcquiredAt: now.Add(-memoryLocationMaximumAge - time.Second).Format(time.RFC3339Nano),
		}},
		"out-of-range": {true, true, &memoryLocationInput{
			Latitude: 91, Longitude: 35.5018,
			AcquiredAt: now.Format(time.RFC3339Nano),
		}},
	} {
		t.Run(name, func(t *testing.T) {
			item := MemoryObservation{CreatedAt: now}
			if err := applyRequestedMemoryLocation(
				&item, testCase.requested, testCase.consented,
				testCase.location, now,
			); err == nil {
				t.Fatal("invalid location was accepted")
			}
		})
	}
}

func TestRequestedUnavailableLocationStoresNoCoordinates(t *testing.T) {
	observation := MemoryObservation{CreatedAt: time.Now().UTC()}
	if err := applyRequestedMemoryLocation(
		&observation, true, true, nil, time.Now().UTC(),
	); err != nil {
		t.Fatal(err)
	}
	if observation.LocationStatus != "unavailable" ||
		observation.Latitude != nil || observation.LocationAcquiredAt != nil {
		t.Fatalf("unavailable location fabricated metadata: %#v", observation)
	}
}

func TestMemoryLocationAnswerIsExplicitWhenAvailableOrMissing(t *testing.T) {
	latitude, longitude, accuracy := 33.8938, 35.5018, 9.0
	acquiredAt := time.Now().UTC()
	available := MemorySearchResult{Items: []MemoryMatch{{Observation: MemoryObservation{
		CreatedAt: acquiredAt, Summary: "Observed a laptop.",
		LocationStatus: "available", Latitude: &latitude, Longitude: &longitude,
		AccuracyMeters: &accuracy, LocationAcquiredAt: &acquiredAt,
	}}}}
	// Spoken answers name the place, never raw coordinates.
	answer := memoryAnswerAt("en", "Where did I see my laptop?", available, acquiredAt.Add(5*time.Minute),
		placePhrase(placeName{Road: "Bliss Street", Area: "Hamra"}, false))
	if !strings.Contains(answer, "laptop") || !strings.Contains(answer, "5 minutes ago") ||
		!strings.Contains(answer, "near Bliss Street, in Hamra") || strings.Contains(answer, "33.89") {
		t.Fatalf("location answer must say what, when and where: %q", answer)
	}
	answer = memoryAnswer("en", "Where did I see my laptop?", available)
	if !strings.Contains(answer, "location is saved") {
		t.Fatalf("answer without a place name must say the location is saved: %q", answer)
	}
	missing := available
	missing.Items[0].Observation.LocationStatus = "not_requested"
	missing.Items[0].Observation.Latitude = nil
	missing.Items[0].Observation.Longitude = nil
	missing.Items[0].Observation.LocationAcquiredAt = nil
	answer = memoryAnswer("en", "Where was it?", missing)
	if !strings.Contains(answer, "no location was saved") {
		t.Fatalf("missing-location answer was ambiguous: %q", answer)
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
