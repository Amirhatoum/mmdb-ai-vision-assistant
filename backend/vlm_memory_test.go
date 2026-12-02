package main

import (
	"context"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

func TestObjectsNamedInGeminiAnswers(t *testing.T) {
	cases := map[string][]string{
		"A white plate with a spoon on a wooden table.": {"dining table", "plate", "spoon"},
		"في صحن وملعقة على الطاولة.":                    {"dining table", "plate", "spoon"},
		"A man is holding a cup.":                       {"cup"},
		"Bright light from a window.":                   {"window"},
		"It is dark.":                                   {},
	}
	for answer, want := range cases {
		got := objectsNamedIn(answer)
		if len(got) == 0 && len(want) == 0 {
			continue
		}
		if !reflect.DeepEqual(got, want) {
			t.Errorf("%q: got %v want %v", answer, got, want)
		}
	}
}

func TestGeminiAnswerIsRememberedAndFoundByAnArabicQuestion(t *testing.T) {
	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memories.json"))
	if err != nil {
		t.Fatal(err)
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })

	session := newVisionSession(memoryOwnerOne)
	defer unregisterVisionSession(session)
	// Saves run in the background: wait for them before the store is
	// swapped back (the race detector caught that on GitHub).
	t.Cleanup(func() {
		session.memorySlots <- struct{}{}
		<-session.memorySlots
	})
	session.configureMemory(true, false, false, false)
	now := time.Now().UTC()
	snapshot := assistantSnapshot{frameAt: now}

	session.rememberVLMAnswer("I'm not sure, it may be a plate.", snapshot, now)
	session.rememberVLMAnswer("A white plate with a spoon on a wooden table.", snapshot, now)
	deadline := time.Now().Add(3 * time.Second)
	var result MemorySearchResult
	for time.Now().Before(deadline) {
		result, err = store.Search(context.Background(), memoryOwnerOne, expandMemoryQuery("وين الصحن والملعقة"), nil, "", 5)
		if err == nil && len(result.Items) > 0 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	if len(result.Items) != 1 {
		t.Fatalf("want exactly the one confident description, got %#v %v", result.Items, err)
	}
	// An answer that names no known object is kept too, under its own words,
	// so the question it answered has its exact photo. (Saves run one at a
	// time per session, so it is asked after the first one is stored.)
	session.rememberVLMAnswer("An armchair with a leopard pattern.", snapshot, now.Add(5*time.Second))
	var leopard []MemoryObservation
	for time.Now().Before(deadline) {
		leopard, _ = store.List(context.Background(), memoryOwnerOne, 10, 0)
		if len(leopard) == 2 {
			break
		}
		time.Sleep(20 * time.Millisecond)
	}
	found := false
	for _, item := range leopard {
		found = found || item.Summary == "An armchair with a leopard pattern."
	}
	if len(leopard) != 2 || !found {
		t.Fatalf("answer without a known object not kept: %#v", leopard)
	}
	saved := result.Items[0].Observation
	if saved.Source != "gemini:vision" || saved.Summary != "Observed dining table, plate, spoon." ||
		!strings.Contains(saved.SceneDescription, "white plate") {
		t.Fatalf("saved %#v", saved)
	}
	answer := memoryAnswerAt("ar", "وين الصحن والملعقة", result, now.Add(3*time.Minute), "")
	if !strings.Contains(answer, "صحن") && !strings.Contains(answer, "ملعقة") {
		t.Fatalf("arabic memory answer %q", answer)
	}

	// Memory off: nothing is saved.
	other := newVisionSession(memoryOwnerTwo)
	defer unregisterVisionSession(other)
	other.rememberVLMAnswer("A plate with a spoon.", snapshot, now)
	time.Sleep(50 * time.Millisecond)
	if items, _ := store.Search(context.Background(), memoryOwnerTwo, "plate", nil, "", 5); len(items.Items) != 0 {
		t.Fatal("memory is off for this user")
	}
}

func TestLatestSightingAnswersWhereDidISee(t *testing.T) {
	now := time.Now().UTC()
	old := MemoryMatch{Score: 0.95, Observation: MemoryObservation{
		Summary: "Observed dining table in the center, spoon on the right.", CreatedAt: now.Add(-48 * time.Hour)}}
	unrelated := MemoryMatch{Score: 0.9, Observation: MemoryObservation{
		Summary: "Observed laptop.", CreatedAt: now}}
	recent := MemoryMatch{Score: 0.85, Observation: MemoryObservation{
		Summary: "Observed plate, spoon.", ObjectLabels: []string{"plate", "spoon"}, CreatedAt: now.Add(-3 * time.Minute)}}
	got := latestSightingFirst("أين رأيت الصحن والملعقة؟", []MemoryMatch{old, unrelated, recent})
	if got[0].Observation.Summary != recent.Observation.Summary || got[1].Observation.Summary != old.Observation.Summary {
		t.Fatalf("order %q, %q, %q", got[0].Observation.Summary, got[1].Observation.Summary, got[2].Observation.Summary)
	}
	if plain := latestSightingFirst("what did I see", []MemoryMatch{old, recent}); plain[0].Observation.Summary != old.Observation.Summary {
		t.Fatal("without an object, the ranking stays")
	}
}
