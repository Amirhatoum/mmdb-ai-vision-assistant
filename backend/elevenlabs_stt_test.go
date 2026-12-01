package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestQuestionSpeechUsesElevenLabsOnlyWhenTheUserChoseIt(t *testing.T) {
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "true")
	t.Setenv("ELEVENLABS_API_KEY", "test-key")
	request := func(cloud string) *http.Request {
		r := httptest.NewRequest(http.MethodPost, "/api/v1/transcriptions", nil)
		if cloud != "" {
			r.Header.Set("X-MMDB-Cloud-Speech", cloud)
		}
		return r
	}
	if !useCloudSpeech(request("true"), "question") {
		t.Fatal("question with the switch on")
	}
	for _, c := range []struct {
		r       *http.Request
		context string
	}{
		{request(""), "question"},
		{request("false"), "question"},
		{request("true"), "wake"},
	} {
		if useCloudSpeech(c.r, c.context) {
			t.Errorf("must stay local: %q %s", c.r.Header.Get("X-MMDB-Cloud-Speech"), c.context)
		}
	}
	if scribeLanguage("eng", "auto") != "en" || scribeLanguage("ara", "auto") != "ar" || scribeLanguage("", "ar") != "ar" {
		t.Fatal("language mapping")
	}
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "false")
	if useCloudSpeech(request("true"), "question") {
		t.Fatal("ElevenLabs off on the server")
	}
}

func TestElevenLabsTranscriptionRequestAndReply(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/v1/speech-to-text" || r.Header.Get("xi-api-key") != "test-key" {
			t.Errorf("request %s key %q", r.URL.Path, r.Header.Get("xi-api-key"))
		}
		_, params, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
		reader := multipart.NewReader(r.Body, params["boundary"])
		fields := map[string]string{}
		for {
			part, err := reader.NextPart()
			if err != nil {
				break
			}
			value, _ := io.ReadAll(part)
			if part.FormName() == "file" {
				fields["file"] = string(value[:4])
			} else {
				fields[part.FormName()] = string(value)
			}
		}
		if fields["model_id"] != "scribe_v1" || fields["language_code"] != "ara" || fields["file"] != "RIFF" {
			t.Errorf("fields %#v", fields)
		}
		_ = json.NewEncoder(w).Encode(map[string]any{"text": "  أنا   منيح ", "language_code": "ara"})
	}))
	defer server.Close()
	t.Setenv("ELEVENLABS_BASE_URL", server.URL+"/v1")
	t.Setenv("ELEVENLABS_API_KEY", "test-key")
	result, err := requestElevenLabsTranscription(context.Background(), silentWAV(2*time.Second), "ar")
	if err != nil {
		t.Fatal(err)
	}
	if result.Text != "أنا منيح" || result.Language != "ar" || result.Provider != "elevenlabs" || result.AudioDurationMs != 2000 {
		t.Fatalf("result %#v", result)
	}
}

func TestArabicSpeechFallsBackToWhisper(t *testing.T) {
	whisper := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		_ = json.NewEncoder(w).Encode(map[string]any{
			"text": "شو في قدامي", "language": "ar", "provider": "whisper.cpp",
			"processingMs": 900, "audioDurationMs": 2000, "model": "small",
		})
	}))
	defer whisper.Close()
	t.Setenv("AI_SPEECH_URL", whisper.URL)
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "true")
	t.Setenv("ELEVENLABS_API_KEY", "test-key")
	previous := elevenLabsTranscribe
	t.Cleanup(func() { elevenLabsTranscribe = previous })
	elevenLabsTranscribe = func(context.Context, []byte, string) (transcriptionResponse, error) {
		return transcriptionResponse{}, errors.New("HTTP 500")
	}
	r := httptest.NewRequest(http.MethodPost, "/api/v1/transcriptions", strings.NewReader(string(silentWAV(2*time.Second))))
	r.Header.Set("Content-Type", "audio/wav")
	r.Header.Set("X-MMDB-Speech-Language", "ar")
	r.Header.Set("X-MMDB-Cloud-Speech", "true")
	w := httptest.NewRecorder()
	handleSpeechTranscription(w, r)
	if w.Code != http.StatusOK || !strings.Contains(w.Body.String(), "whisper.cpp") {
		t.Fatalf("%d %s", w.Code, w.Body.String())
	}
}

func TestCloudSpeechDailyBudget(t *testing.T) {
	t.Setenv("MMDB_ELEVENLABS_STT_DAILY_SECONDS", "60")
	now := time.Date(2030, 1, 1, 10, 0, 0, 0, time.UTC)
	if !reserveCloudSpeechSeconds(50, now) || reserveCloudSpeechSeconds(20, now) {
		t.Fatal("budget of 60 s")
	}
	if !reserveCloudSpeechSeconds(20, now.Add(24*time.Hour)) {
		t.Fatal("new day")
	}
}
