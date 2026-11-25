package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

const testSpeechServiceToken = "test-ai-service-token-at-least-32-characters"

func TestSpeechTranscriptionProxiesAuthenticatedBoundedAudio(t *testing.T) {
	service := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Authorization") != "Bearer "+testSpeechServiceToken ||
			r.Header.Get("X-MMDB-Speech-Language") != "ar" ||
			r.Header.Get("X-MMDB-Speech-Context") != "wake" ||
			r.Header.Get("Content-Type") != "audio/wav" {
			t.Fatal("speech request metadata was not protected")
		}
		_ = json.NewEncoder(w).Encode(transcriptionResponse{
			Text:            "مرحبا بكم",
			Language:        "ar",
			ProcessingMs:    1200,
			AudioDurationMs: 2400,
			Provider:        "whisper.cpp",
			Model:           "ggml-base.bin",
		})
	}))
	defer service.Close()
	t.Setenv("AI_SERVICE_TOKEN", testSpeechServiceToken)
	t.Setenv("AI_SPEECH_URL", service.URL)

	request := dashboardRequest(http.MethodPost, "/api/v1/transcriptions", memoryOwnerOne)
	request.Header.Set("Content-Type", "audio/wav")
	request.Header.Set("X-MMDB-Speech-Language", "ar")
	request.Header.Set("X-MMDB-Speech-Context", "wake")
	request.Body = io.NopCloser(strings.NewReader("RIFF bounded test audio"))
	response := httptest.NewRecorder()
	handleSpeechTranscription(response, request)
	if response.Code != http.StatusOK || !strings.Contains(response.Body.String(), "whisper.cpp") {
		t.Fatalf("unexpected transcription response %d: %s", response.Code, response.Body.String())
	}
}

func TestSpeechTranscriptionDefaultsToQuestionContext(t *testing.T) {
	service := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("X-MMDB-Speech-Context") != "question" {
			t.Fatalf("unexpected default context %q", r.Header.Get("X-MMDB-Speech-Context"))
		}
		_ = json.NewEncoder(w).Encode(transcriptionResponse{
			Text: "hello", Language: "en", ProcessingMs: 10,
			AudioDurationMs: 500, Provider: "whisper.cpp", Model: "test.bin",
		})
	}))
	defer service.Close()
	t.Setenv("AI_SERVICE_TOKEN", testSpeechServiceToken)
	t.Setenv("AI_SPEECH_URL", service.URL)

	request := dashboardRequest(http.MethodPost, "/api/v1/transcriptions", memoryOwnerOne)
	request.Header.Set("Content-Type", "audio/wav")
	request.Header.Set("X-MMDB-Speech-Language", "en")
	request.Body = io.NopCloser(strings.NewReader("RIFF bounded test audio"))
	response := httptest.NewRecorder()
	handleSpeechTranscription(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("default context returned %d: %s", response.Code, response.Body.String())
	}
}

func TestSpeechTranscriptionRejectsUnknownContext(t *testing.T) {
	request := dashboardRequest(http.MethodPost, "/api/v1/transcriptions", memoryOwnerOne)
	request.Header.Set("Content-Type", "audio/wav")
	request.Header.Set("X-MMDB-Speech-Language", "ar")
	request.Header.Set("X-MMDB-Speech-Context", "background")
	request.Body = io.NopCloser(strings.NewReader("RIFF bounded test audio"))
	response := httptest.NewRecorder()
	handleSpeechTranscription(response, request)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("unknown speech context returned %d", response.Code)
	}
}

func TestSpeechTranscriptionRejectsUnsupportedMedia(t *testing.T) {
	request := dashboardRequest(http.MethodPost, "/api/v1/transcriptions", memoryOwnerOne)
	request.Header.Set("Content-Type", "audio/mpeg")
	request.Body = io.NopCloser(strings.NewReader("audio"))
	response := httptest.NewRecorder()
	handleSpeechTranscription(response, request)
	if response.Code != http.StatusUnsupportedMediaType {
		t.Fatalf("unsupported media returned %d", response.Code)
	}
}
