package main

import (
	"strings"
	"testing"
)

func TestExpandMemoryQueryAddsEnglishClassForLebaneseWords(t *testing.T) {
	cases := map[string]string{
		"وين حطيت الكباية":   "cup",
		"وين البسكليت":       "bicycle",
		"وين التلفون":        "phone",
		"where is my laptop": "laptop",
	}
	for query, want := range cases {
		if got := expandMemoryQuery(query); !strings.Contains(got, "("+want) && !strings.Contains(got, ", "+want) {
			t.Fatalf("%q expanded to %q, want %s", query, got, want)
		}
	}
	if got := expandMemoryQuery("ماذا رأيت أمس"); got != "ماذا رأيت أمس" {
		t.Fatalf("query without objects was changed: %q", got)
	}
}

func TestRelevantSemanticMatchesRejectsUnrelatedMemories(t *testing.T) {
	laptop := MemoryObservation{Summary: "YOLO identified laptop in the center", ObjectLabels: []string{"laptop", "chair"}}
	dog := MemoryObservation{Summary: "YOLO identified dog on the right", ObjectLabels: []string{"dog"}}
	matches := []MemoryMatch{{Observation: laptop, Score: 0.806}, {Observation: dog, Score: 0.79}}

	// A dog question must not be answered with the laptop memory even though
	// it scores above the threshold (the 0.806 unrelated maximum observed).
	if got := relevantSemanticMatches("شفت كلب؟", matches, 5); len(got) != 0 {
		t.Fatalf("unrelated memory recalled: %#v", got)
	}
	if got := relevantSemanticMatches("وين اللابتوب؟", matches, 5); len(got) != 1 || got[0].Observation.Summary != laptop.Summary {
		t.Fatalf("expected the laptop memory, got %#v", got)
	}
	// Queries without object words rely on the calibrated threshold only.
	if got := relevantSemanticMatches("what did I see earlier", matches, 5); len(got) != 1 {
		t.Fatalf("threshold not applied: %#v", got)
	}
}

func TestRelevantSemanticMatchesUsesOCRText(t *testing.T) {
	sign := MemoryObservation{ExtractedText: "The history of Beirut, chapter one", ObjectLabels: []string{"book"}}
	if got := relevantSemanticMatches("الكتاب عن بيروت", []MemoryMatch{{Observation: sign, Score: 0.81}}, 5); len(got) != 1 {
		t.Fatalf("book memory not kept: %#v", got)
	}
}
