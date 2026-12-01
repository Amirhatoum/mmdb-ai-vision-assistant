package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestNormalizeAssistantQueryBoundsContext(t *testing.T) {
	query, err := normalizeAssistantQuery(AssistantQuery{
		RequestID: "assistant-1",
		Question:  "  What   is here?  ",
		Language:  "ar-LB",
		Context: []AssistantContextTurn{
			{Question: "one", Answer: "answer one"},
			{Question: "two", Answer: "answer two"},
			{Question: "three", Answer: "answer three"},
			{Question: "four", Answer: "answer four"},
			{Question: "five", Answer: "answer five"},
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	if query.Question != "What is here?" || query.Language != "ar" {
		t.Fatalf("unexpected normalized query: %#v", query)
	}
	if len(query.Context) != 4 || query.Context[0].Question != "two" {
		t.Fatalf("context was not bounded to the newest turns: %#v", query.Context)
	}
}

func TestLocalAssistantAnswerIsGroundedAndDirectional(t *testing.T) {
	now := time.Now().UTC()
	answer := localAssistantAnswer(
		AssistantQuery{Question: "Describe the room", Language: "en"},
		assistantSnapshot{
			detectionsAt: now,
			detections: DetectionResult{Objects: []Detection{{
				Name: "chair", Confidence: 0.91,
				Box: &BoundingBox{Left: 0.05, Top: 0.2, Right: 0.25, Bottom: 0.8},
			}}},
		},
		now,
	)
	if !strings.Contains(answer.Answer, "chair on the left") {
		t.Fatalf("expected grounded direction, got %q", answer.Answer)
	}
	if strings.Contains(answer.Answer, "cannot reliably answer") {
		t.Fatalf("expected a concise object answer, got %q", answer.Answer)
	}
	if !strings.HasPrefix(answer.Answer, "I can see") {
		t.Fatalf("expected a natural object answer, got %q", answer.Answer)
	}
	if answer.Source != "local:yolo" {
		t.Fatalf("unexpected source %q", answer.Source)
	}
}

func TestLocalAssistantAnswerUsesDetectionWhileFlutterStillShowsIt(t *testing.T) {
	now := time.Now().UTC()
	answer := localAssistantAnswer(
		AssistantQuery{Question: "What can you see?", Language: "en"},
		assistantSnapshot{
			detectionsAt: now.Add(-7 * time.Second),
			detections: DetectionResult{Objects: []Detection{{
				Name: "laptop", Confidence: 0.92,
			}}},
		},
		now,
	)
	if !strings.Contains(answer.Answer, "laptop") || answer.Source != "local:yolo" {
		t.Fatalf("visible detection was not used by the answer: %#v", answer)
	}
}

func TestLocalAssistantAnswerPreservesArabicLanguage(t *testing.T) {
	now := time.Now().UTC()
	answer := localAssistantAnswer(
		AssistantQuery{Question: "شو في قدامي؟", Language: "ar"},
		assistantSnapshot{
			detectionsAt: now,
			detections: DetectionResult{Objects: []Detection{{
				Name: "laptop", Confidence: 0.91,
				Box: &BoundingBox{Left: 0.35, Top: 0.2, Right: 0.65, Bottom: 0.8},
			}}},
		},
		now,
	)
	if !strings.Contains(answer.Answer, "حاسوب محمول في الوسط") {
		t.Fatalf("expected a grounded Arabic answer, got %q", answer.Answer)
	}
	if answer.Source != "local:yolo" {
		t.Fatalf("unexpected source %q", answer.Source)
	}
}

func TestLocalAssistantAnswerRefusesSafetyClaim(t *testing.T) {
	answer := localAssistantAnswer(
		AssistantQuery{Question: "Is the road safe to cross?", Language: "en"},
		assistantSnapshot{},
		time.Now().UTC(),
	)
	if !strings.Contains(answer.Answer, "cannot confirm") ||
		answer.Source != "local:safety" {
		t.Fatalf("unsafe answer: %#v", answer)
	}
}

func TestCallQuestionProviderUsesAuthenticatedMultipart(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer service-token" {
			t.Fatalf("missing service authentication")
		}
		if err := r.ParseMultipartForm(1 << 20); err != nil {
			t.Fatal(err)
		}
		if r.FormValue("metadata") == "" {
			t.Fatal("missing metadata")
		}
		file, _, err := r.FormFile("image")
		if err != nil {
			t.Fatal(err)
		}
		_ = file.Close()
		w.Header().Set("Content-Type", "application/json")
		_ = json.NewEncoder(w).Encode(AssistantProviderAnswer{
			Answer: "A chair is visible.",
			Source: "gemini:test-model",
		})
	}))
	defer server.Close()

	t.Setenv("AI_QUESTION_URL", server.URL)
	previousFaces := faceBoxDetector
	t.Cleanup(func() { faceBoxDetector = previousFaces })
	faceBoxDetector = func(context.Context, RawFrame) ([]BoundingBox, error) { return nil, nil }
	t.Setenv("AI_SERVICE_TOKEN", "service-token")
	now := time.Now().UTC()
	answer, err := callQuestionProvider(
		context.Background(),
		AssistantQuery{Question: "What is here?", Language: "en"},
		assistantSnapshot{
			frame:   RawFrame{Width: 1, Height: 1, Pixels: []byte{0, 0, 0}},
			frameAt: now,
		},
		now,
	)
	if err != nil {
		t.Fatal(err)
	}
	if answer.Source != "gemini:test-model" || answer.Answer == "" {
		t.Fatalf("unexpected answer: %#v", answer)
	}
}
