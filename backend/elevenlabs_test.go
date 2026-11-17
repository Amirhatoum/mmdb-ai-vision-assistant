package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func configureElevenLabsTest(t *testing.T, serverURL string) {
	t.Helper()
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "true")
	t.Setenv("ELEVENLABS_API_KEY", "test-secret-key")
	t.Setenv("ELEVENLABS_VOICE_ID_EN", "english_voice")
	t.Setenv("ELEVENLABS_VOICE_ID_AR", "arabic_voice")
	t.Setenv("ELEVENLABS_BASE_URL", serverURL)
	t.Setenv("MMDB_ELEVENLABS_USAGE_FILE", t.TempDir()+"/usage.json")
}

func TestSpeechSynthesisIsDisabledWithoutExplicitConfiguration(t *testing.T) {
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "false")
	t.Setenv("ELEVENLABS_API_KEY", "")
	response := httptest.NewRecorder()
	request := dashboardRequest(http.MethodPost, "/api/v1/speech", memoryOwnerOne)
	request.Header.Set("Content-Type", "application/json")
	request.Body = io.NopCloser(strings.NewReader(`{"text":"Hello","language":"en"}`))
	dashboardAPIHandler(response, request)
	if response.Code != http.StatusServiceUnavailable {
		t.Fatalf("disabled natural voice returned %d: %s", response.Code, response.Body.String())
	}
}

func TestSpeechSynthesisProxiesAuthenticatedAudioWithoutExposingKey(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/text-to-speech/arabic_voice/stream" {
			t.Errorf("unexpected upstream path %q", r.URL.Path)
		}
		if r.Header.Get("xi-api-key") != "test-secret-key" {
			t.Error("upstream request did not contain the server-side API key")
		}
		var payload map[string]any
		if err := json.NewDecoder(r.Body).Decode(&payload); err != nil {
			t.Fatal(err)
		}
		if payload["language_code"] != "ar" || payload["text"] != "مرحبا" {
			t.Errorf("unexpected upstream payload: %#v", payload)
		}
		w.Header().Set("Content-Type", "audio/mpeg")
		_, _ = w.Write([]byte("test-mp3"))
	}))
	defer upstream.Close()
	configureElevenLabsTest(t, upstream.URL+"/v1")

	response := httptest.NewRecorder()
	request := dashboardRequest(http.MethodPost, "/api/v1/speech", memoryOwnerOne)
	request.Header.Set("Content-Type", "application/json")
	request.Body = io.NopCloser(strings.NewReader(`{"text":"مرحبا","language":"ar"}`))
	dashboardAPIHandler(response, request)
	if response.Code != http.StatusOK || response.Body.String() != "test-mp3" {
		t.Fatalf("unexpected speech response %d: %q", response.Code, response.Body.String())
	}
	if response.Header().Get("Content-Type") != "audio/mpeg" || strings.Contains(response.Body.String(), "test-secret-key") {
		t.Fatal("speech response metadata was incorrect or exposed a secret")
	}
}
