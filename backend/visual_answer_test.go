package main

import (
	"context"
	"strings"
	"testing"
	"time"
)

func TestConfirmedCloseHazardIsSaidBeforeTheGeminiAnswer(t *testing.T) {
	now := time.Now().UTC()
	chairAt := func(distance float64, age time.Duration) assistantSnapshot {
		return assistantSnapshot{
			detectionsAt: now.Add(-age),
			detections: DetectionResult{
				Objects: []Detection{{Name: "chair", Confidence: 0.8, DistanceM: float(distance),
					Box: &BoundingBox{Left: 0.35, Top: 0.4, Right: 0.65, Bottom: 0.95}}},
				Depth: &DepthSummary{Unit: "meters", AheadM: distance, AheadSurface: 0.2},
			},
		}
	}
	hazard, ok := immediateHazard(chairAt(0.8, 500*time.Millisecond), now)
	if !ok {
		t.Fatal("a chair 0.8 m ahead is an immediate hazard")
	}
	answer := withHazardFirst("A kitchen with a table and a chair.", hazard, false)
	if !strings.HasPrefix(answer, "Careful, a chair ahead") || !strings.HasSuffix(answer, "a table and a chair.") {
		t.Fatalf("answer %q", answer)
	}
	if again := withHazardFirst(answer, hazard, false); again != answer {
		t.Fatal("the warning is said once")
	}
	arabic := withHazardFirst("في مطبخ.", hazard, true)
	if !strings.HasPrefix(arabic, "انتبه") {
		t.Fatalf("arabic %q", arabic)
	}
	if _, ok := immediateHazard(chairAt(1.8, 500*time.Millisecond), now); ok {
		t.Fatal("1.8 m away is not immediate")
	}
	if _, ok := immediateHazard(chairAt(0.8, 5*time.Second), now); ok {
		t.Fatal("stale detections are not evidence")
	}
}

func TestLimitedLocalAnswerIsSpoken(t *testing.T) {
	if got := limitedLocalAnswer("I can see a chair.", false); !strings.HasPrefix(got, "I couldn't get the detailed description") ||
		!strings.HasSuffix(got, "I can see a chair.") {
		t.Fatalf("english %q", got)
	}
	if got := limitedLocalAnswer("شايف كرسي.", true); !strings.Contains(got, "من الكاشف السريع بس") {
		t.Fatalf("arabic %q", got)
	}
}

func TestGeneralQuestionsCountTowardTheGeminiLimit(t *testing.T) {
	t.Setenv("MMDB_VLM_PER_MINUTE", "1")
	t.Setenv("MMDB_VLM_PER_DAY", "100")
	t.Setenv("AI_GENERAL_QUESTION_URL", "http://127.0.0.1:1/vision/general-question")
	previous := vlmUsageState
	vlmUsageState = &vlmUsage{}
	t.Cleanup(func() { vlmUsageState = previous })

	ctx := context.Background()
	query := AssistantQuery{Question: "Who wrote Hamlet?", Language: "en"}
	_, _ = callGeneralQuestion(ctx, query) // fails to connect, but used the call
	_, err := callGeneralQuestion(ctx, query)
	if err == nil || !strings.Contains(err.Error(), "per-minute limit") {
		t.Fatalf("second call in the minute must be held back: %v", err)
	}
	if status := vlmUsageState.snapshot(time.Now()); status["callsToday"] != 1 {
		t.Fatalf("status %#v", status)
	}
}
