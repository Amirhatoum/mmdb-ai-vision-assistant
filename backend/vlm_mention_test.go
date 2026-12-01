package main

import (
	"strings"
	"testing"
	"time"
)

func TestWhereWasTheMouseUsesWhatGeminiSaid(t *testing.T) {
	now := time.Now().UTC()
	session := &VisionSession{}
	session.noteVLMMentions("A black computer mouse is on a paper in front of you, with a tissue pack and bottle nearby.", now.Add(-2*time.Minute))
	question := "Okay. Do you remember where we saw the mouse?"

	// Only Gemini saw it.
	answer, ok := session.recentSightingAnswer(question, false, assistantSnapshot{}, now)
	if !ok || !strings.Contains(answer, "2 minutes ago") || !strings.Contains(answer, "on a paper in front of you") {
		t.Fatalf("gemini only: %q", answer)
	}

	// The detector saw it too: side first, then Gemini's sentence.
	session.recordSightings(DetectionResult{Objects: []Detection{{Name: "mouse", Confidence: 0.8,
		Box: &BoundingBox{Left: 0.05, Top: 0.5, Right: 0.25, Bottom: 0.7}}}}, now.Add(-90*time.Second))
	answer, ok = session.recentSightingAnswer(question, false, assistantSnapshot{}, now)
	if !ok || !strings.Contains(answer, "not in the camera view now") || !strings.Contains(answer, "I described it then: A black computer mouse") {
		t.Fatalf("both: %q", answer)
	}

	// Unsure Gemini answers and old ones are not used.
	other := &VisionSession{}
	other.noteVLMMentions("I'm not sure, maybe a mouse.", now)
	other.noteVLMMentions("A cup on the table.", now.Add(-time.Hour))
	if answer, ok := other.recentSightingAnswer("where is the mouse", false, assistantSnapshot{}, now); ok {
		t.Fatalf("unsure: %q", answer)
	}
	if answer, ok := other.recentSightingAnswer("where is the cup", false, assistantSnapshot{}, now); ok {
		t.Fatalf("old: %q", answer)
	}
}
