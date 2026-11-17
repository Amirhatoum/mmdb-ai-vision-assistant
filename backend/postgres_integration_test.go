package main

import (
	"context"
	"errors"
	"os"
	"testing"
	"time"
)

// This test is intentionally opt-in because it requires the real pgvector
// schema and mmdb_app role. CI and local isolated-stack validation enable it;
// ordinary unit tests remain hermetic.
func TestPostgresMemoryAndConversationRoundTripIntegration(t *testing.T) {
	if os.Getenv("MMDB_INTEGRATION_POSTGRES") != "true" {
		t.Skip("set MMDB_INTEGRATION_POSTGRES=true with an isolated PostgreSQL/pgvector service")
	}
	if databasePool != nil {
		t.Fatal("integration test requires an isolated database pool")
	}
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	if err := connectDatabase(ctx); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(closeDatabase)
	t.Setenv("MMDB_PROTECTED_MEDIA_DIR", t.TempDir())

	const ownerOne = "33333333-3333-4333-8333-333333333333"
	const ownerTwo = "44444444-4444-4444-8444-444444444444"
	memoryStore := &postgresMemoryStore{}
	conversationStore := &postgresConversationStore{}
	_, _ = memoryStore.DeleteAll(ctx, ownerOne)
	_, _ = memoryStore.DeleteAll(ctx, ownerTwo)
	_, _ = conversationStore.DeleteAll(ctx, ownerOne)
	_, _ = conversationStore.DeleteAll(ctx, ownerTwo)
	t.Cleanup(func() {
		cleanupContext, cleanupCancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cleanupCancel()
		_, _ = memoryStore.DeleteAll(cleanupContext, ownerOne)
		_, _ = memoryStore.DeleteAll(cleanupContext, ownerTwo)
		_, _ = conversationStore.DeleteAll(cleanupContext, ownerOne)
		_, _ = conversationStore.DeleteAll(cleanupContext, ownerTwo)
	})

	embedding := make([]float64, 768)
	embedding[0] = 1
	saved, err := memoryStore.Save(ctx, MemoryObservation{
		OwnerID: ownerOne, Summary: "Keys were visible on the kitchen table.",
		ObjectLabels: []string{"keys", "table"}, Source: "integration:yolo",
		Embedding: embedding, EmbeddingModel: "integration-vector-v1",
		ProtectedMedia: protectedTestJPEG(t), MediaContentType: "image/jpeg",
		FaceRedactedAt: time.Now().UTC(), RedactionVersion: "integration-yunet-v1",
	})
	if err != nil || !saved {
		t.Fatalf("PostgreSQL protected-memory save failed: saved=%v err=%v", saved, err)
	}
	// This record intentionally has no image or privacy timestamp, exercising
	// the nullable PostgreSQL path rather than a synthetic year-one timestamp.
	saved, err = memoryStore.Save(ctx, MemoryObservation{
		OwnerID: ownerOne, Summary: "A blue bottle was visible.",
		ObjectLabels: []string{"bottle"}, Source: "integration:yolo",
	})
	if err != nil || !saved {
		t.Fatalf("PostgreSQL metadata-memory save failed: saved=%v err=%v", saved, err)
	}

	items, err := memoryStore.List(ctx, ownerOne, 10, 0)
	if err != nil || len(items) != 2 {
		t.Fatalf("PostgreSQL memory list failed: count=%d err=%v", len(items), err)
	}
	var protected MemoryObservation
	for _, item := range items {
		if item.MediaStorageKey != "" {
			protected = item
		}
	}
	if protected.ID == "" || protected.RedactionVersion != "integration-yunet-v1" {
		t.Fatalf("protected metadata did not round-trip: %#v", protected)
	}
	if _, err := readProtectedMedia(protected.MediaStorageKey); err != nil {
		t.Fatalf("protected JPEG did not round-trip: %v", err)
	}

	result, err := memoryStore.Search(
		ctx, ownerOne, "Where were my keys?", embedding, "integration-vector-v1", 5,
	)
	if err != nil || result.Mode != "semantic" || len(result.Items) != 1 ||
		result.Items[0].Observation.ID != protected.ID {
		t.Fatalf("pgvector retrieval failed: result=%#v err=%v", result, err)
	}
	otherOwnerItems, err := memoryStore.List(ctx, ownerTwo, 10, 0)
	if err != nil || len(otherOwnerItems) != 0 {
		t.Fatalf("RLS owner isolation failed: items=%#v err=%v", otherOwnerItems, err)
	}

	if err := conversationStore.Save(ctx, ConversationTurn{
		OwnerID: ownerOne, Question: "Where were my keys?",
		Answer:   "The latest stored observation placed them on the kitchen table.",
		Language: "en", Source: "memory:semantic",
	}); err != nil {
		t.Fatalf("conversation save failed: %v", err)
	}
	turns, err := conversationStore.List(ctx, ownerOne, 10, 0)
	if err != nil || len(turns) != 1 || turns[0].Source != "memory:semantic" {
		t.Fatalf("conversation round-trip failed: turns=%#v err=%v", turns, err)
	}
	otherTurns, err := conversationStore.List(ctx, ownerTwo, 10, 0)
	if err != nil || len(otherTurns) != 0 {
		t.Fatalf("conversation RLS isolation failed: turns=%#v err=%v", otherTurns, err)
	}

	mediaPath, err := protectedMediaPath(protected.MediaStorageKey)
	if err != nil {
		t.Fatal(err)
	}
	deleted, err := memoryStore.Delete(ctx, ownerOne, protected.ID)
	if err != nil || !deleted {
		t.Fatalf("PostgreSQL memory deletion failed: deleted=%v err=%v", deleted, err)
	}
	if _, err := os.Stat(mediaPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("protected JPEG survived database deletion: %v", err)
	}
}
