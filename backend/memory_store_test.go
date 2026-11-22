package main

import (
	"bytes"
	"context"
	"errors"
	"image"
	"image/color"
	"image/jpeg"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func protectedTestJPEG(t *testing.T) []byte {
	t.Helper()
	canvas := image.NewRGBA(image.Rect(0, 0, 12, 12))
	for y := 0; y < 12; y++ {
		for x := 0; x < 12; x++ {
			canvas.Set(x, y, color.RGBA{R: uint8(x * 15), G: uint8(y * 15), B: 80, A: 255})
		}
	}
	var output bytes.Buffer
	if err := jpeg.Encode(&output, canvas, &jpeg.Options{Quality: 80}); err != nil {
		t.Fatal(err)
	}
	return output.Bytes()
}

const (
	memoryOwnerOne = "11111111-1111-4111-8111-111111111111"
	memoryOwnerTwo = "22222222-2222-4222-8222-222222222222"
)

func TestLocalMemoryPersistsDeduplicatesAndIsolatesUsers(t *testing.T) {
	path := filepath.Join(t.TempDir(), "memory.json")
	store, err := newLocalMemoryStore(path)
	if err != nil {
		t.Fatal(err)
	}
	observedAt := time.Now().UTC().Add(-time.Minute)
	observation := MemoryObservation{
		OwnerID: memoryOwnerOne, CreatedAt: observedAt,
		Summary:      "Observed red backpack on a chair.",
		ObjectLabels: []string{"backpack", "chair"}, Source: "local:yolo",
	}
	saved, err := store.Save(context.Background(), observation)
	if err != nil || !saved {
		t.Fatalf("first save failed: saved=%v err=%v", saved, err)
	}
	saved, err = store.Save(context.Background(), observation)
	if err != nil || saved {
		t.Fatalf("duplicate was not suppressed: saved=%v err=%v", saved, err)
	}
	_, err = store.Save(context.Background(), MemoryObservation{
		OwnerID: memoryOwnerTwo, Summary: "Observed a bottle.",
		ObjectLabels: []string{"bottle"}, Source: "local:yolo",
	})
	if err != nil {
		t.Fatal(err)
	}

	reopened, err := newLocalMemoryStore(path)
	if err != nil {
		t.Fatal(err)
	}
	result, err := reopened.Search(
		context.Background(), memoryOwnerOne,
		"Where did I last see my bag?", nil, "", 5,
	)
	if err != nil {
		t.Fatal(err)
	}
	if result.Mode != "text" || len(result.Items) != 1 ||
		result.Items[0].Observation.OwnerID != memoryOwnerOne {
		t.Fatalf("unexpected owner-one result: %#v", result)
	}
	other, err := reopened.Search(
		context.Background(), memoryOwnerTwo, "backpack", nil, "", 5,
	)
	if err != nil {
		t.Fatal(err)
	}
	if len(other.Items) != 0 {
		t.Fatalf("another owner could retrieve private memory: %#v", other)
	}
}

func TestMemoryServiceInitializationSurvivesRestart(t *testing.T) {
	path := filepath.Join(t.TempDir(), "service-memory.json")
	t.Setenv("MMDB_LOCAL_MEMORY_PATH", path)
	databasePool = nil
	closeMemoryStore()
	t.Cleanup(closeMemoryStore)

	if err := initializeMemoryStore(); err != nil {
		t.Fatal(err)
	}
	observation, meaningful := detectionMemoryObservation(
		memoryOwnerOne,
		DetectionResult{Objects: []Detection{{
			Name: "backpack", Confidence: 0.93,
			Box: &BoundingBox{Left: 0.05, Top: 0.2, Right: 0.3, Bottom: 0.9},
		}}},
		time.Now().UTC(),
	)
	if !meaningful {
		t.Fatal("known detection did not produce a memory observation")
	}
	if saved, err := activeMemoryStore.Save(context.Background(), observation); err != nil || !saved {
		t.Fatalf("service save failed: saved=%v err=%v", saved, err)
	}

	// Recreate the active store through the same initialization path used by a
	// fresh backend process, rather than searching the existing in-memory copy.
	closeMemoryStore()
	if err := initializeMemoryStore(); err != nil {
		t.Fatal(err)
	}
	result, err := activeMemoryStore.Search(
		context.Background(), memoryOwnerOne, "Where was my bag?", nil, "", 5,
	)
	if err != nil {
		t.Fatal(err)
	}
	if result.Mode != "text" || len(result.Items) != 1 ||
		result.Items[0].Observation.ObjectLabels[0] != "backpack" {
		t.Fatalf("memory did not survive service reinitialization: %#v", result)
	}
}

func TestLocalMemorySemanticRankingAndDeletion(t *testing.T) {
	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	redBag := make([]float64, 768)
	redBag[0] = 1
	bottle := make([]float64, 768)
	bottle[1] = 1
	for _, observation := range []MemoryObservation{
		{
			OwnerID: memoryOwnerOne, Summary: "Red backpack on a chair.",
			ObjectLabels: []string{"backpack"}, Source: "local:yolo",
			Embedding: redBag, EmbeddingModel: "gemini-embedding-2",
		},
		{
			OwnerID: memoryOwnerOne, Summary: "Blue bottle on a table.",
			ObjectLabels: []string{"bottle"}, Source: "local:yolo",
			Embedding: bottle, EmbeddingModel: "gemini-embedding-2",
		},
		{
			OwnerID:      memoryOwnerOne,
			Summary:      "A bag label was read, but this record has no vector.",
			ObjectLabels: []string{"bag"}, Source: "local:ocr",
		},
	} {
		if _, err := store.Save(context.Background(), observation); err != nil {
			t.Fatal(err)
		}
	}
	result, err := store.Search(
		context.Background(), memoryOwnerOne, "my bag",
		redBag, "gemini-embedding-2", 5,
	)
	if err != nil {
		t.Fatal(err)
	}
	if result.Mode != "semantic" || len(result.Items) != 1 ||
		result.Items[0].Observation.ObjectLabels[0] != "backpack" {
		t.Fatalf("unexpected semantic result: %#v", result)
	}
	if result.Items[0].Observation.Summary == "A bag label was read, but this record has no vector." {
		t.Fatal("semantic results included a lexical-only observation")
	}
	deleted, err := store.DeleteAll(context.Background(), memoryOwnerOne)
	if err != nil || deleted != 3 {
		t.Fatalf("delete failed: deleted=%d err=%v", deleted, err)
	}
}

func TestLocalMemoryLocationPersistsAndCanBeDeletedIndependently(t *testing.T) {
	path := filepath.Join(t.TempDir(), "memory.json")
	store, err := newLocalMemoryStore(path)
	if err != nil {
		t.Fatal(err)
	}
	latitude, longitude, accuracy := 33.8938, 35.5018, 6.0
	acquiredAt := time.Now().UTC().Add(-time.Second)
	saved, err := store.Save(context.Background(), MemoryObservation{
		OwnerID: memoryOwnerOne, CreatedAt: time.Now().UTC(),
		Summary: "Observed a laptop on a desk.", Source: "manual:assistant",
		ObjectLabels: []string{"laptop"}, LocationStatus: "available",
		Latitude: &latitude, Longitude: &longitude, AccuracyMeters: &accuracy,
		LocationAcquiredAt: &acquiredAt,
	})
	if err != nil || !saved {
		t.Fatalf("location memory save failed: saved=%v err=%v", saved, err)
	}

	reopened, err := newLocalMemoryStore(path)
	if err != nil {
		t.Fatal(err)
	}
	items, err := reopened.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 1 || items[0].Latitude == nil ||
		*items[0].Latitude != latitude || items[0].LocationAcquiredAt == nil {
		t.Fatalf("location did not survive restart: items=%#v err=%v", items, err)
	}
	deleted, err := reopened.DeleteLocation(
		context.Background(), memoryOwnerOne, items[0].ID,
	)
	if err != nil || !deleted {
		t.Fatalf("location deletion failed: deleted=%v err=%v", deleted, err)
	}
	item, found, err := reopened.Get(context.Background(), memoryOwnerOne, items[0].ID)
	if err != nil || !found || item.LocationStatus != "deleted" ||
		item.Latitude != nil || item.LocationAcquiredAt != nil {
		t.Fatalf("location deletion damaged or retained data: %#v found=%v err=%v", item, found, err)
	}
	if deleted, err := reopened.DeleteLocation(
		context.Background(), memoryOwnerTwo, items[0].ID,
	); err != nil || deleted {
		t.Fatalf("another owner changed a location: deleted=%v err=%v", deleted, err)
	}
}

func TestProtectedMediaIsPersistedAndDeletedWithMemory(t *testing.T) {
	root := t.TempDir()
	t.Setenv("MMDB_PROTECTED_MEDIA_DIR", filepath.Join(root, "protected"))
	store, err := newLocalMemoryStore(filepath.Join(root, "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	saved, err := store.Save(context.Background(), MemoryObservation{
		OwnerID: memoryOwnerOne, Summary: "Protected visual memory.", Source: "test",
		ProtectedMedia: protectedTestJPEG(t), MediaContentType: "image/jpeg",
		FaceRedactedAt: time.Now().UTC(), RedactionVersion: "test-redaction-v1",
	})
	if err != nil || !saved {
		t.Fatalf("protected save failed: saved=%v err=%v", saved, err)
	}
	items, err := store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 1 || items[0].MediaStorageKey == "" {
		t.Fatalf("protected metadata missing: %#v err=%v", items, err)
	}
	path, err := protectedMediaPath(items[0].MediaStorageKey)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(path); err != nil {
		t.Fatalf("protected media was not written: %v", err)
	}
	deleted, err := store.Delete(context.Background(), memoryOwnerOne, items[0].ID)
	if err != nil || !deleted {
		t.Fatalf("protected delete failed: deleted=%v err=%v", deleted, err)
	}
	if _, err := os.Stat(path); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("protected media was not removed: %v", err)
	}
}

func TestProtectedMediaCanBeDeletedWithoutDeletingMemory(t *testing.T) {
	root := t.TempDir()
	t.Setenv("MMDB_PROTECTED_MEDIA_DIR", filepath.Join(root, "protected"))
	store, err := newLocalMemoryStore(filepath.Join(root, "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	if saved, err := store.Save(context.Background(), MemoryObservation{
		OwnerID: memoryOwnerOne, Summary: "Keep this observation.", Source: "test",
		ProtectedMedia: protectedTestJPEG(t), MediaContentType: "image/jpeg",
		FaceRedactedAt: time.Now().UTC(), RedactionVersion: "test-redaction-v1",
	}); err != nil || !saved {
		t.Fatalf("protected save failed: saved=%v err=%v", saved, err)
	}
	items, err := store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 1 {
		t.Fatalf("protected fixture failed: items=%#v err=%v", items, err)
	}
	mediaPath, err := protectedMediaPath(items[0].MediaStorageKey)
	if err != nil {
		t.Fatal(err)
	}
	if deleted, err := store.DeleteMedia(
		context.Background(), memoryOwnerTwo, items[0].ID,
	); err != nil || deleted {
		t.Fatalf("another owner deleted protected media: deleted=%v err=%v", deleted, err)
	}
	if deleted, err := store.DeleteMedia(
		context.Background(), memoryOwnerOne, items[0].ID,
	); err != nil || !deleted {
		t.Fatalf("protected media deletion failed: deleted=%v err=%v", deleted, err)
	}
	item, found, err := store.Get(context.Background(), memoryOwnerOne, items[0].ID)
	if err != nil || !found || item.Summary != "Keep this observation." ||
		item.MediaStorageKey != "" || item.MediaContentType != "" ||
		!item.FaceRedactedAt.IsZero() || item.RedactionVersion != "" {
		t.Fatalf("media deletion damaged or retained metadata: item=%#v found=%v err=%v", item, found, err)
	}
	if _, err := os.Stat(mediaPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("protected media bytes survived image-only deletion: %v", err)
	}
}

func TestMemoryRejectsUnverifiedImageBytes(t *testing.T) {
	_, err := prepareMemory(MemoryObservation{
		OwnerID: memoryOwnerOne, Summary: "Unsafe image.", Source: "test",
		ProtectedMedia: protectedTestJPEG(t),
	})
	if err == nil {
		t.Fatal("memory accepted image bytes without privacy metadata")
	}
}

func TestExpiredProtectedMediaIsRemovedDuringPurge(t *testing.T) {
	root := t.TempDir()
	t.Setenv("MMDB_PROTECTED_MEDIA_DIR", filepath.Join(root, "protected"))
	store, err := newLocalMemoryStore(filepath.Join(root, "memory.json"))
	if err != nil {
		t.Fatal(err)
	}
	saved, err := store.Save(context.Background(), MemoryObservation{
		OwnerID: memoryOwnerOne, Summary: "Short-lived protected memory.", Source: "test",
		ProtectedMedia: protectedTestJPEG(t), MediaContentType: "image/jpeg",
		FaceRedactedAt: time.Now().UTC(), RedactionVersion: "test-redaction-v1",
	})
	if err != nil || !saved {
		t.Fatalf("protected save failed: saved=%v err=%v", saved, err)
	}
	mediaKey := store.observations[0].MediaStorageKey
	mediaPath, err := protectedMediaPath(mediaKey)
	if err != nil {
		t.Fatal(err)
	}
	store.observations[0].ExpiresAt = time.Now().UTC().Add(-time.Minute)
	if err := store.persistLocked(); err != nil {
		t.Fatal(err)
	}

	items, err := store.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 0 {
		t.Fatalf("expired memory was not purged: items=%#v err=%v", items, err)
	}
	if _, err := os.Stat(mediaPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("expired protected media was not removed: %v", err)
	}
}
