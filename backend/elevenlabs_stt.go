package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

// Question speech recognition through ElevenLabs Scribe. The local Whisper
// (small, Q8) misheard Lebanese Arabic badly on the TECNO ("أنا منيح" as
// "أرم لي") and got stuck repeating one word for 8.5 s ("عشرة عشرة ...").
// Scribe is used for questions in both languages, only when the user turned
// it on in the phone's settings (X-MMDB-Cloud-Speech), only when ElevenLabs
// is configured, and within a daily audio budget. Start/stop words and idle
// room sound never reach it. Any failure falls back to Whisper.

var elevenLabsSTTHTTP = &http.Client{
	Timeout: 6 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	},
}

var sttBudget = struct {
	sync.Mutex
	day     string
	seconds float64
}{}

func reserveCloudSpeechSeconds(seconds float64, now time.Time) bool {
	limit := float64(integerEnvironment("MMDB_ELEVENLABS_STT_DAILY_SECONDS", 1200, 60, 36000))
	sttBudget.Lock()
	defer sttBudget.Unlock()
	day := now.UTC().Format("2006-01-02")
	if sttBudget.day != day {
		sttBudget.day, sttBudget.seconds = day, 0
	}
	if sttBudget.seconds+seconds > limit {
		return false
	}
	sttBudget.seconds += seconds
	return true
}

// wavSeconds reads the duration of a PCM WAV from its header.
func wavSeconds(audio []byte) float64 {
	if len(audio) < 44 || string(audio[:4]) != "RIFF" {
		return 0
	}
	byteRate := uint32(audio[28]) | uint32(audio[29])<<8 | uint32(audio[30])<<16 | uint32(audio[31])<<24
	if byteRate == 0 {
		return 0
	}
	return float64(len(audio)-44) / float64(byteRate)
}

func useCloudSpeech(r *http.Request, speechContext string) bool {
	return speechContext == "question" &&
		strings.EqualFold(strings.TrimSpace(r.Header.Get("X-MMDB-Cloud-Speech")), "true") &&
		elevenLabsEnabled()
}

var elevenLabsTranscribe = requestElevenLabsTranscription

func requestElevenLabsTranscription(ctx context.Context, audio []byte, language string) (transcriptionResponse, error) {
	seconds := wavSeconds(audio)
	if seconds <= 0.2 || seconds > 30 {
		return transcriptionResponse{}, errors.New("audio length is not usable")
	}
	if !reserveCloudSpeechSeconds(seconds, time.Now()) {
		return transcriptionResponse{}, errors.New("daily ElevenLabs speech budget used")
	}
	base, err := elevenLabsBaseURL()
	if err != nil {
		return transcriptionResponse{}, err
	}
	model := strings.TrimSpace(os.Getenv("ELEVENLABS_STT_MODEL_ID"))
	if model == "" {
		model = "scribe_v1"
	}
	var body bytes.Buffer
	form := multipart.NewWriter(&body)
	_ = form.WriteField("model_id", model)
	switch language {
	case "ar":
		_ = form.WriteField("language_code", "ara")
	case "en":
		_ = form.WriteField("language_code", "eng")
	}
	_ = form.WriteField("tag_audio_events", "false")
	part, err := form.CreateFormFile("file", "question.wav")
	if err != nil {
		return transcriptionResponse{}, err
	}
	if _, err := part.Write(audio); err != nil {
		return transcriptionResponse{}, err
	}
	if err := form.Close(); err != nil {
		return transcriptionResponse{}, err
	}
	endpoint := base.JoinPath("speech-to-text")
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint.String(), &body)
	if err != nil {
		return transcriptionResponse{}, err
	}
	request.Header.Set("Content-Type", form.FormDataContentType())
	request.Header.Set("Accept", "application/json")
	request.Header.Set("xi-api-key", strings.TrimSpace(os.Getenv("ELEVENLABS_API_KEY")))
	started := time.Now()
	response, err := elevenLabsSTTHTTP.Do(request)
	if err != nil {
		return transcriptionResponse{}, err
	}
	defer response.Body.Close()
	payload, err := io.ReadAll(io.LimitReader(response.Body, 256*1024))
	if err != nil {
		return transcriptionResponse{}, err
	}
	if response.StatusCode != http.StatusOK {
		return transcriptionResponse{}, fmt.Errorf("ElevenLabs speech-to-text returned HTTP %d", response.StatusCode)
	}
	var result struct {
		Text         string `json:"text"`
		LanguageCode string `json:"language_code"`
	}
	if err := json.Unmarshal(payload, &result); err != nil {
		return transcriptionResponse{}, err
	}
	text := strings.Join(strings.Fields(result.Text), " ")
	if len([]rune(text)) > 1800 {
		text = string([]rune(text)[:1800])
	}
	return transcriptionResponse{
		Text:            text,
		Language:        scribeLanguage(result.LanguageCode, language),
		ProcessingMs:    int(time.Since(started).Milliseconds()),
		AudioDurationMs: int(seconds * 1000),
		Provider:        "elevenlabs",
		Model:           model,
	}, nil
}

// scribeLanguage maps Scribe's language ("ara", "eng", "ar") to "ar"/"en".
func scribeLanguage(detected, requested string) string {
	switch strings.ToLower(strings.TrimSpace(detected)) {
	case "ar", "ara", "arb", "apc", "ajp":
		return "ar"
	case "en", "eng":
		return "en"
	}
	if requested == "ar" {
		return "ar"
	}
	return "en"
}
