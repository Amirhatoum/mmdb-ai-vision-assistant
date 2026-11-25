package main

import (
	"bytes"
	"context"
	"errors"
	"image/jpeg"
	"os"
	"strings"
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
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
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
	latitude, longitude, accuracy := 33.8938, 35.5018, 7.0
	locationAcquiredAt := time.Now().UTC().Add(-2 * time.Second)
	persistStarted := time.Now()
	saved, err := memoryStore.Save(ctx, MemoryObservation{
		OwnerID: ownerOne, Summary: "Keys were visible on the kitchen table.",
		ObjectLabels: []string{"keys", "table"}, Source: "integration:yolo",
		Embedding: embedding, EmbeddingModel: "integration-vector-v1",
		ProtectedMedia: protectedTestJPEG(t), MediaContentType: "image/jpeg",
		FaceRedactedAt: time.Now().UTC(), RedactionVersion: "integration-yunet-v1",
		LocationStatus: "available", Latitude: &latitude, Longitude: &longitude,
		AccuracyMeters: &accuracy, LocationAcquiredAt: &locationAcquiredAt,
	})
	if err != nil || !saved {
		t.Fatalf("PostgreSQL protected-memory save failed: saved=%v err=%v", saved, err)
	}
	t.Logf(
		"protected memory persistence including JPEG write: %.2f ms",
		float64(time.Since(persistStarted).Microseconds())/1000,
	)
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
	if protected.ID == "" || protected.RedactionVersion != "integration-yunet-v1" ||
		protected.LocationStatus != "available" || protected.Latitude == nil ||
		*protected.Latitude != latitude || protected.LocationAcquiredAt == nil {
		t.Fatalf("protected metadata did not round-trip: %#v", protected)
	}
	if _, err := readProtectedMedia(protected.MediaStorageKey); err != nil {
		t.Fatalf("protected JPEG did not round-trip: %v", err)
	}

	searchStarted := time.Now()
	result, err := memoryStore.Search(
		ctx, ownerOne, "Where were my keys?", embedding, "integration-vector-v1", 5,
	)
	if err != nil || result.Mode != "semantic" || len(result.Items) != 1 ||
		result.Items[0].Observation.ID != protected.ID {
		t.Fatalf("pgvector retrieval failed: result=%#v err=%v", result, err)
	}
	t.Logf(
		"pgvector semantic memory search: %.2f ms",
		float64(time.Since(searchStarted).Microseconds())/1000,
	)
	if answer := memoryAnswer("en", "Where were my keys?", result); !strings.Contains(answer, "33.89380") {
		t.Fatalf("location-aware retrieval omitted persisted coordinates: %q", answer)
	}
	if deleted, deleteErr := memoryStore.DeleteLocation(ctx, ownerTwo, protected.ID); deleteErr != nil || deleted {
		t.Fatalf("RLS allowed another owner to delete location: deleted=%v err=%v", deleted, deleteErr)
	}
	locationDeleted, err := memoryStore.DeleteLocation(ctx, ownerOne, protected.ID)
	if err != nil || !locationDeleted {
		t.Fatalf("location deletion failed: deleted=%v err=%v", locationDeleted, err)
	}
	withoutLocation, found, err := memoryStore.Get(ctx, ownerOne, protected.ID)
	if err != nil || !found || withoutLocation.LocationStatus != "deleted" ||
		withoutLocation.Latitude != nil || withoutLocation.LocationAcquiredAt != nil ||
		withoutLocation.MediaStorageKey == "" {
		t.Fatalf("location-only deletion damaged the memory: item=%#v found=%v err=%v", withoutLocation, found, err)
	}
	if os.Getenv("MMDB_INTEGRATION_EMBEDDING") == "true" {
		documentEmbedding, embeddingErr := requestMemoryEmbedding(
			ctx,
			"The red backpack is beside the front door under the coat rack.",
			"document",
		)
		if embeddingErr != nil {
			t.Fatalf("real document embedding failed: %v", embeddingErr)
		}
		// Production embeds the expanded query (see expandMemoryQuery).
		queryEmbedding, embeddingErr := requestMemoryEmbedding(
			ctx,
			expandMemoryQuery("أين حقيبة الظهر الحمراء؟"),
			"query",
		)
		if embeddingErr != nil {
			t.Fatalf("real Arabic query embedding failed: %v", embeddingErr)
		}
		if documentEmbedding.Model != queryEmbedding.Model {
			t.Fatalf(
				"embedding model changed between document and query: %q != %q",
				documentEmbedding.Model,
				queryEmbedding.Model,
			)
		}
		realSaved, saveErr := memoryStore.Save(ctx, MemoryObservation{
			OwnerID:        ownerOne,
			Summary:        "The red backpack is beside the front door under the coat rack.",
			ObjectLabels:   []string{"backpack", "door"},
			Source:         "integration:multilingual-e5",
			Embedding:      documentEmbedding.Values,
			EmbeddingModel: documentEmbedding.Model,
		})
		if saveErr != nil || !realSaved {
			t.Fatalf("real embedded memory save failed: saved=%v err=%v", realSaved, saveErr)
		}
		realResult, searchErr := memoryStore.Search(
			ctx,
			ownerOne,
			"أين حقيبة الظهر الحمراء؟",
			queryEmbedding.Values,
			queryEmbedding.Model,
			5,
		)
		if searchErr != nil || realResult.Mode != "semantic" || len(realResult.Items) != 1 ||
			realResult.Items[0].Observation.Source != "integration:multilingual-e5" {
			t.Fatalf("real multilingual pgvector retrieval failed: result=%#v err=%v", realResult, searchErr)
		}
		if realResult.Items[0].Score < semanticMemoryMinimumScore {
			t.Fatalf("real multilingual semantic score is too low: %.4f", realResult.Items[0].Score)
		}
		t.Logf(
			"real multilingual semantic retrieval model=%s score=%.4f",
			documentEmbedding.Model,
			realResult.Items[0].Score,
		)
	}
	privacyImageList := strings.TrimSpace(os.Getenv("MMDB_INTEGRATION_PRIVACY_IMAGES"))
	if privacyImageList != "" {
		for index, imagePath := range strings.Split(privacyImageList, string(os.PathListSeparator)) {
			imagePath = strings.TrimSpace(imagePath)
			if imagePath == "" {
				continue
			}
			sourceJPEG, readErr := os.ReadFile(imagePath)
			if readErr != nil {
				t.Fatalf("read privacy integration image %d: %v", index, readErr)
			}
			frame, decodeErr := integrationJPEGFrame(sourceJPEG)
			if decodeErr != nil {
				t.Fatalf("decode privacy integration image %d: %v", index, decodeErr)
			}
			protectedResult, privacyErr := protectMemoryFrame(ctx, frame)
			if privacyErr != nil {
				t.Fatalf("privacy service failed for image %d: %v", index, privacyErr)
			}
			if len(protectedResult.JPEG) == 0 ||
				protectedResult.RedactionVersion != "opencv-yunet-yolo-person-v1" ||
				bytes.Equal(protectedResult.JPEG, sourceJPEG) {
				t.Fatalf("privacy service returned invalid evidence for image %d", index)
			}
			privacySource := "integration:privacy-" + string(rune('a'+index))
			privacySaved, saveErr := memoryStore.Save(ctx, MemoryObservation{
				OwnerID:          ownerOne,
				Summary:          "Privacy validation observation " + string(rune('a'+index)) + ".",
				ObjectLabels:     []string{"privacy-validation"},
				Source:           privacySource,
				ProtectedMedia:   protectedResult.JPEG,
				MediaContentType: "image/jpeg",
				FaceRedactedAt:   protectedResult.RedactedAt,
				RedactionVersion: protectedResult.RedactionVersion,
			})
			if saveErr != nil || !privacySaved {
				t.Fatalf("persist protected image %d failed: saved=%v err=%v", index, privacySaved, saveErr)
			}
			allItems, listErr := memoryStore.List(ctx, ownerOne, 50, 0)
			if listErr != nil {
				t.Fatalf("list protected image %d: %v", index, listErr)
			}
			var persisted MemoryObservation
			for _, item := range allItems {
				if item.Source == privacySource {
					persisted = item
					break
				}
			}
			if persisted.ID == "" || persisted.MediaStorageKey == "" ||
				persisted.RedactionVersion != protectedResult.RedactionVersion {
				t.Fatalf("protected image metadata %d did not round-trip: %#v", index, persisted)
			}
			persistedBytes, mediaErr := readProtectedMedia(persisted.MediaStorageKey)
			if mediaErr != nil || !bytes.Equal(persistedBytes, protectedResult.JPEG) {
				t.Fatalf("persisted bytes %d differ from privacy output: err=%v", index, mediaErr)
			}
			if _, decodeErr := jpeg.Decode(bytes.NewReader(persistedBytes)); decodeErr != nil {
				t.Fatalf("persisted protected image %d is not a JPEG: %v", index, decodeErr)
			}
			mediaPath, pathErr := protectedMediaPath(persisted.MediaStorageKey)
			if pathErr != nil {
				t.Fatal(pathErr)
			}
			deleted, deleteErr := memoryStore.Delete(ctx, ownerOne, persisted.ID)
			if deleteErr != nil || !deleted {
				t.Fatalf("delete protected image %d failed: deleted=%v err=%v", index, deleted, deleteErr)
			}
			if _, statErr := os.Stat(mediaPath); !errors.Is(statErr, os.ErrNotExist) {
				t.Fatalf("protected image %d survived deletion: %v", index, statErr)
			}
		}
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
	if deleted, deleteErr := memoryStore.DeleteMedia(ctx, ownerTwo, protected.ID); deleteErr != nil || deleted {
		t.Fatalf("RLS allowed another owner to delete media: deleted=%v err=%v", deleted, deleteErr)
	}
	mediaDeleted, err := memoryStore.DeleteMedia(ctx, ownerOne, protected.ID)
	if err != nil || !mediaDeleted {
		t.Fatalf("PostgreSQL image-only deletion failed: deleted=%v err=%v", mediaDeleted, err)
	}
	withoutMedia, found, err := memoryStore.Get(ctx, ownerOne, protected.ID)
	if err != nil || !found || withoutMedia.MediaStorageKey != "" ||
		withoutMedia.Summary != protected.Summary || withoutMedia.LocationStatus != "deleted" {
		t.Fatalf("image-only deletion damaged the memory: item=%#v found=%v err=%v", withoutMedia, found, err)
	}
	if _, err := os.Stat(mediaPath); !errors.Is(err, os.ErrNotExist) {
		t.Fatalf("protected JPEG survived image-only deletion: %v", err)
	}
	deleted, err := memoryStore.Delete(ctx, ownerOne, protected.ID)
	if err != nil || !deleted {
		t.Fatalf("PostgreSQL memory deletion failed: deleted=%v err=%v", deleted, err)
	}
}

func integrationJPEGFrame(data []byte) (RawFrame, error) {
	decoded, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		return RawFrame{}, err
	}
	bounds := decoded.Bounds()
	width, height := bounds.Dx(), bounds.Dy()
	if width <= 0 || height <= 0 || width > maxVideoWidth || height > maxVideoHeight {
		return RawFrame{}, errors.New("privacy integration image dimensions are invalid")
	}
	pixels := make([]byte, width*height*3)
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			red, green, blue, _ := decoded.At(bounds.Min.X+x, bounds.Min.Y+y).RGBA()
			offset := (y*width + x) * 3
			pixels[offset] = byte(blue >> 8)
			pixels[offset+1] = byte(green >> 8)
			pixels[offset+2] = byte(red >> 8)
		}
	}
	return RawFrame{Width: width, Height: height, Pixels: pixels}, nil
}
