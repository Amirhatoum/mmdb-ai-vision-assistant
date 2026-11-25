package main

import (
	"strings"
	"testing"
	"time"
)

func answerFor(t *testing.T, question, language string, objects ...Detection) string {
	t.Helper()
	now := time.Now().UTC()
	return localAssistantAnswer(
		AssistantQuery{Question: question, Language: language},
		assistantSnapshot{detectionsAt: now, detections: DetectionResult{Objects: objects}},
		now,
	).Answer
}

func box(left, right float64) *BoundingBox {
	return &BoundingBox{Left: left, Top: 0.2, Right: right, Bottom: 0.8}
}

func TestLocalAnswerCountsPeopleAndUsesArticles(t *testing.T) {
	answer := answerFor(t, "What is in front of me?", "en",
		Detection{Name: "person", Confidence: 0.9, Box: box(0.05, 0.25)},
		Detection{Name: "person", Confidence: 0.8, Box: box(0.7, 0.9)},
		Detection{Name: "laptop", Confidence: 0.85, Box: box(0.4, 0.6)},
	)
	if !strings.Contains(answer, "2 people on the left") || !strings.Contains(answer, "a laptop in the center") {
		t.Fatalf("unexpected answer %q", answer)
	}
}

func TestLocalAnswerArabicUsesArabicNamesForEveryClass(t *testing.T) {
	answer := answerFor(t, "شو في قدامي؟", "ar",
		Detection{Name: "dining table", Confidence: 0.9, Box: box(0.7, 0.95)},
		Detection{Name: "chair", Confidence: 0.8, Box: box(0.05, 0.2)},
		Detection{Name: "chair", Confidence: 0.7, Box: box(0.1, 0.3)},
	)
	if strings.ContainsAny(answer, "abcdefghijklmnopqrstuvwxyz") {
		t.Fatalf("Arabic answer contains English words: %q", answer)
	}
	if !strings.Contains(answer, "طاولة على اليمين") || !strings.Contains(answer, "2 كراسي") {
		t.Fatalf("unexpected Arabic answer %q", answer)
	}
	for class := range cocoLabels {
		if cocoLabels[class].arabic == "" || cocoLabels[class].arabicPlural == "" {
			t.Fatalf("missing Arabic label for %s", class)
		}
	}
	if len(cocoLabels) != 80 {
		t.Fatalf("expected the 80 COCO classes, got %d", len(cocoLabels))
	}
}

func TestLocalAnswerMarksLowConfidenceAsUncertain(t *testing.T) {
	answer := answerFor(t, "What do you see?", "en", Detection{Name: "cup", Confidence: 0.45})
	if !strings.Contains(answer, "possibly a cup") {
		t.Fatalf("low-confidence detection stated as fact: %q", answer)
	}
	arabic := answerFor(t, "شو في؟", "ar", Detection{Name: "cup", Confidence: 0.45})
	if !strings.Contains(arabic, "ربما كوب") {
		t.Fatalf("low-confidence Arabic detection stated as fact: %q", arabic)
	}
}

func TestLocalAnswerAnswersTargetedPresenceQuestions(t *testing.T) {
	laptop := Detection{Name: "laptop", Confidence: 0.9, Box: box(0.4, 0.6)}
	if got := answerFor(t, "Is there a laptop?", "en", laptop); !strings.HasPrefix(got, "Yes, I can see a laptop") {
		t.Fatalf("unexpected yes answer %q", got)
	}
	if got := answerFor(t, "Is there a chair?", "en", laptop); !strings.HasPrefix(got, "I don't see a chair") {
		t.Fatalf("unexpected no answer %q", got)
	}
	if got := answerFor(t, "في لابتوب؟", "ar", laptop); !strings.HasPrefix(got, "نعم، أرى حاسوب محمول") {
		t.Fatalf("unexpected Lebanese yes answer %q", got)
	}
	if got := answerFor(t, "هل يوجد كرسي؟", "ar", laptop); !strings.HasPrefix(got, "لا أرى كرسي") {
		t.Fatalf("unexpected Arabic no answer %q", got)
	}
}

func TestLocalAnswerAdmitsUnsupportedClasses(t *testing.T) {
	if got := answerFor(t, "Is there a door?", "en"); !strings.Contains(got, "not trained to recognise doors") {
		t.Fatalf("door claim not refused: %q", got)
	}
	if got := answerFor(t, "في باب قدامي؟", "ar"); !strings.Contains(got, "الأبواب") {
		t.Fatalf("Arabic door claim not refused: %q", got)
	}
}

func TestLocalAnswerDoesNotInventSpatialRelations(t *testing.T) {
	got := answerFor(t, "شو موجود على الطاولة؟", "ar",
		Detection{Name: "dining table", Confidence: 0.9, Box: box(0.3, 0.7)},
		Detection{Name: "laptop", Confidence: 0.9, Box: box(0.4, 0.6)},
	)
	if !strings.Contains(got, "لا أستطيع التأكد من مواضع") {
		t.Fatalf("relation question answered without a caveat: %q", got)
	}
}

func TestLocalAnswerIgnoresSpecialistKinds(t *testing.T) {
	got := answerFor(t, "What do you see?", "en",
		Detection{Name: "pothole", Confidence: 0.9, Kind: "hazard"},
		Detection{Name: "stop sign", Confidence: 0.9, Kind: "traffic-sign"},
	)
	if strings.Contains(got, "pothole") || strings.Contains(got, "stop sign") {
		t.Fatalf("specialist detection leaked into the answer: %q", got)
	}
}
