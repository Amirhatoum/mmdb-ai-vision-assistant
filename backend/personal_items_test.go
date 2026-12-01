package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

// Keys are not a detector class: they are looked for on the frame of an
// automatic memory, saved with it, and "where did I leave my keys?" is then
// answered from memory in the user's language.
func TestKeysSeenOnAMemoryFrameAreRemembered(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	defer unregisterVisionSession(session)
	store, err := newLocalMemoryStore(t.TempDir() + "/memory.json")
	if err != nil {
		t.Fatal(err)
	}
	previousStore, previousSearch := activeMemoryStore, personalItemSearch
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore, personalItemSearch = previousStore, previousSearch })
	var searched []string
	personalItemSearch = func(_ context.Context, terms []string, _ RawFrame) (ObjectSearchResult, error) {
		searched = terms
		return ObjectSearchResult{Matches: []Detection{
			{Name: "keys", Confidence: 0.42, Box: &BoundingBox{Left: 0.7, Top: 0.5, Right: 0.9, Bottom: 0.7}},
			{Name: "wallet", Confidence: 0.1, Box: &BoundingBox{Left: 0.1, Top: 0.5, Right: 0.2, Bottom: 0.7}},
		}}, nil
	}
	session.configureMemory(true, false, false, false)
	now := time.Now().UTC()
	session.updateLatestFrame(RawFrame{Width: 2, Height: 2, Pixels: make([]byte, 12)}, now)
	session.maybeAutoRemember(DetectionResult{Objects: []Detection{{
		Name: "dining table", Confidence: 0.9, Box: &BoundingBox{Left: 0.3, Top: 0.4, Right: 0.7, Bottom: 1},
	}}}, now)

	var items []MemoryObservation
	for deadline := time.Now().Add(3 * time.Second); time.Now().Before(deadline) && len(items) == 0; {
		time.Sleep(20 * time.Millisecond)
		items, _ = store.List(t.Context(), memoryOwnerOne, 10, 0)
	}
	if len(items) != 1 {
		t.Fatalf("memories = %d, want 1", len(items))
	}
	if strings.Join(searched, ",") != "keys,wallet,glasses" {
		t.Fatalf("searched %v", searched)
	}
	summary := items[0].Summary
	if !strings.Contains(summary, "keys on the right") || strings.Contains(summary, "wallet") {
		t.Fatalf("summary %q", summary)
	}

	result := MemorySearchResult{Items: []MemoryMatch{{Observation: items[0], Score: 0.9}}}
	answer := memoryAnswerAt("ar", "وين حطيت مفاتيحي؟", result, now.Add(3*time.Minute), "")
	if !strings.HasPrefix(answer, "شفت مفاتيح على يمينك قبل") {
		t.Fatalf("arabic keys answer %q", answer)
	}
	answer = memoryAnswerAt("en", "Where did I leave my keys?", result, now.Add(3*time.Minute), "")
	if !strings.HasPrefix(answer, "I saw keys on your right") {
		t.Fatalf("english keys answer %q", answer)
	}
}

func TestMemorySummaryHasAnArabicForm(t *testing.T) {
	got := arabicMemorySummary("Observed tv in the center, mouse on the right.")
	if got != "انشاف: تلفاز بالنص، فأرة حاسوب على اليمين." {
		t.Fatalf("arabic summary %q", got)
	}
	if arabicMemorySummary("Room 204") != "" {
		t.Fatal("no objects, no arabic summary")
	}
}
