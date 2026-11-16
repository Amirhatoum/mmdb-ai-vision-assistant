package main

import (
	"context"
	"path/filepath"
	"testing"
	"time"
)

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
