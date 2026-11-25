package main

import (
	"strings"
	"testing"
)

func structureMatch(name, position string, confidence float64) Detection {
	return Detection{Name: name, SpatialPosition: position, Confidence: confidence}
}

func TestWallAheadIsDescribedWhenCocoSeesNothing(t *testing.T) {
	local := AssistantProviderAnswer{Answer: "The object detector did not identify supported objects in the latest camera frame. This does not mean the area is clear or safe.", Source: "local:yolo"}
	got := mergeStructureAnswer("What is in front of me?", local, []Detection{structureMatch("wall", "center", 0.62)}, false)
	if !strings.Contains(got.Answer, "a wall ahead") || strings.Contains(got.Answer, "did not identify supported") {
		t.Fatalf("unexpected answer %q", got.Answer)
	}
}

func TestOpenDoorIsAppendedToObjectAnswerInArabic(t *testing.T) {
	local := AssistantProviderAnswer{Answer: "أرى كرسياً في الوسط.", Source: "local:yolo"}
	got := mergeStructureAnswer("شو قدامي؟", local, []Detection{structureMatch("door", "left", 0.5)}, true)
	if !strings.HasPrefix(got.Answer, "أرى كرسياً") || !strings.Contains(got.Answer, "باباً على اليسار") {
		t.Fatalf("unexpected answer %q", got.Answer)
	}
}

func TestDoorQuestionAnsweredFromStructureSearch(t *testing.T) {
	local := AssistantProviderAnswer{Answer: "The current object detector is not trained to recognise doors", Source: "local"}
	got := mergeStructureAnswer("Is there a door?", local, []Detection{structureMatch("door", "right", 0.41)}, false)
	if got.Answer != "Yes, there appears to be a door on the right." {
		t.Fatalf("unexpected answer %q", got.Answer)
	}
	got = mergeStructureAnswer("في باب؟", local, nil, true)
	if !strings.HasPrefix(got.Answer, "لم أكتشف باب") {
		t.Fatalf("unexpected Arabic miss answer %q", got.Answer)
	}
}

func TestLowConfidenceStructuresAreNotMentioned(t *testing.T) {
	local := AssistantProviderAnswer{Answer: "I can see a chair ahead.", Source: "local:yolo"}
	got := mergeStructureAnswer("What do you see?", local, []Detection{structureMatch("wall", "center", 0.22)}, false)
	if got != local {
		t.Fatalf("low-confidence wall was mentioned: %q", got.Answer)
	}
}

func TestStructureSearchSkippedForSpecificObjectQuestions(t *testing.T) {
	if shouldSearchStructures("Is there a laptop?") {
		t.Fatal("laptop question should not trigger wall search")
	}
	for _, question := range []string{"What is in front of me?", "شو في قدامي", "is there a wall", "وين الباب"} {
		if !shouldSearchStructures(question) {
			t.Errorf("%q should trigger structure search", question)
		}
	}
}
