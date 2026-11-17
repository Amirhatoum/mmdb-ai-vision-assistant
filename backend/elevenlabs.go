package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	maximumSpeechCharacters = 600
	maximumSpeechBytes      = 5 * 1024 * 1024
)

type speechSynthesisRequest struct {
	Text     string `json:"text"`
	Language string `json:"language"`
}

type elevenLabsUsageRecord struct {
	Day        string `json:"day"`
	Characters int    `json:"characters"`
}

var elevenLabsUsage = struct {
	sync.Mutex
	loadedPath string
	record     elevenLabsUsageRecord
}{}

func elevenLabsEnabled() bool {
	return environmentBool("MMDB_ELEVENLABS_ENABLED") &&
		strings.TrimSpace(os.Getenv("ELEVENLABS_API_KEY")) != ""
}

func elevenLabsVoiceID(language string) string {
	name := "ELEVENLABS_VOICE_ID_EN"
	if language == "ar" {
		name = "ELEVENLABS_VOICE_ID_AR"
	}
	value := strings.TrimSpace(os.Getenv(name))
	if value == "" || len(value) > 128 {
		return ""
	}
	for _, character := range value {
		if (character < 'a' || character > 'z') &&
			(character < 'A' || character > 'Z') &&
			(character < '0' || character > '9') &&
			character != '-' && character != '_' {
			return ""
		}
	}
	return value
}

func elevenLabsUsagePath() string {
	value := strings.TrimSpace(os.Getenv("MMDB_ELEVENLABS_USAGE_FILE"))
	if value != "" {
		return filepath.Clean(value)
	}
	return filepath.Join(os.TempDir(), "mmdb-vision-elevenlabs-usage.json")
}

func loadElevenLabsUsageLocked(path string) {
	if elevenLabsUsage.loadedPath == path {
		return
	}
	elevenLabsUsage.loadedPath = path
	elevenLabsUsage.record = elevenLabsUsageRecord{}
	data, err := os.ReadFile(path)
	if err != nil {
		return
	}
	var record elevenLabsUsageRecord
	if json.Unmarshal(data, &record) == nil && record.Characters >= 0 {
		elevenLabsUsage.record = record
	}
}

func writeElevenLabsUsageLocked(path string) error {
	directory := filepath.Dir(path)
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return err
	}
	data, err := json.Marshal(elevenLabsUsage.record)
	if err != nil {
		return err
	}
	temporary, err := os.CreateTemp(directory, ".elevenlabs-usage-*.json")
	if err != nil {
		return err
	}
	temporaryName := temporary.Name()
	defer os.Remove(temporaryName)
	if err := temporary.Chmod(0o600); err != nil {
		temporary.Close()
		return err
	}
	if _, err := temporary.Write(data); err != nil {
		temporary.Close()
		return err
	}
	if err := temporary.Sync(); err != nil {
		temporary.Close()
		return err
	}
	if err := temporary.Close(); err != nil {
		return err
	}
	return os.Rename(temporaryName, path)
}

func reserveElevenLabsCharacters(count int, now time.Time) error {
	limit := integerEnvironment("MMDB_ELEVENLABS_DAILY_CHARACTER_LIMIT", 5000, 100, 1000000)
	path := elevenLabsUsagePath()
	day := now.UTC().Format("2006-01-02")
	elevenLabsUsage.Lock()
	defer elevenLabsUsage.Unlock()
	loadElevenLabsUsageLocked(path)
	if elevenLabsUsage.record.Day != day {
		elevenLabsUsage.record = elevenLabsUsageRecord{Day: day}
	}
	if count > limit-elevenLabsUsage.record.Characters {
		return errors.New("daily natural-voice character limit reached")
	}
	elevenLabsUsage.record.Characters += count
	if err := writeElevenLabsUsageLocked(path); err != nil {
		elevenLabsUsage.record.Characters -= count
		return fmt.Errorf("persist voice usage: %w", err)
	}
	return nil
}

func releaseElevenLabsCharacters(count int, now time.Time) {
	path := elevenLabsUsagePath()
	day := now.UTC().Format("2006-01-02")
	elevenLabsUsage.Lock()
	defer elevenLabsUsage.Unlock()
	loadElevenLabsUsageLocked(path)
	if elevenLabsUsage.record.Day != day {
		return
	}
	elevenLabsUsage.record.Characters -= count
	if elevenLabsUsage.record.Characters < 0 {
		elevenLabsUsage.record.Characters = 0
	}
	_ = writeElevenLabsUsageLocked(path)
}

func elevenLabsBaseURL() (*url.URL, error) {
	value := strings.TrimSpace(os.Getenv("ELEVENLABS_BASE_URL"))
	if value == "" {
		value = "https://api.elevenlabs.io/v1"
	}
	parsed, err := url.Parse(value)
	if err != nil || parsed.Scheme == "" || parsed.Host == "" ||
		(parsed.Scheme != "https" && parsed.Scheme != "http") {
		return nil, errors.New("invalid ElevenLabs base URL")
	}
	return parsed, nil
}

func requestElevenLabsSpeech(ctx context.Context, request speechSynthesisRequest) ([]byte, error) {
	voiceID := elevenLabsVoiceID(request.Language)
	if voiceID == "" {
		return nil, fmt.Errorf("natural voice is not configured for %s", request.Language)
	}
	base, err := elevenLabsBaseURL()
	if err != nil {
		return nil, err
	}
	base.Path = strings.TrimSuffix(base.Path, "/") + "/text-to-speech/" + voiceID + "/stream"
	query := base.Query()
	query.Set("output_format", "mp3_44100_128")
	base.RawQuery = query.Encode()
	model := strings.TrimSpace(os.Getenv("ELEVENLABS_MODEL_ID"))
	if model == "" {
		model = "eleven_flash_v2_5"
	}
	payload, err := json.Marshal(map[string]any{
		"text":          request.Text,
		"model_id":      model,
		"language_code": request.Language,
		"voice_settings": map[string]float64{
			"stability": 0.5, "similarity_boost": 0.75, "speed": 1.0,
		},
	})
	if err != nil {
		return nil, err
	}
	upstreamRequest, err := http.NewRequestWithContext(ctx, http.MethodPost, base.String(), bytes.NewReader(payload))
	if err != nil {
		return nil, err
	}
	upstreamRequest.Header.Set("Content-Type", "application/json")
	upstreamRequest.Header.Set("Accept", "audio/mpeg")
	upstreamRequest.Header.Set("xi-api-key", strings.TrimSpace(os.Getenv("ELEVENLABS_API_KEY")))
	client := &http.Client{
		Timeout: 25 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(upstreamRequest)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode < 200 || response.StatusCode >= 300 {
		_, _ = io.Copy(io.Discard, io.LimitReader(response.Body, 64*1024))
		return nil, fmt.Errorf("natural voice provider returned HTTP %d", response.StatusCode)
	}
	contentType := strings.ToLower(response.Header.Get("Content-Type"))
	if !strings.HasPrefix(contentType, "audio/mpeg") && !strings.HasPrefix(contentType, "audio/mp3") {
		return nil, errors.New("natural voice provider returned an unsupported media type")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, maximumSpeechBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) == 0 || len(data) > maximumSpeechBytes {
		return nil, errors.New("natural voice provider returned invalid audio")
	}
	return data, nil
}

func handleSpeechSynthesis(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	if !elevenLabsEnabled() {
		writeJSONError(w, http.StatusServiceUnavailable, "natural voice is disabled or not configured")
		return
	}
	mediaType := strings.ToLower(strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]))
	if mediaType != "application/json" {
		writeJSONError(w, http.StatusUnsupportedMediaType, "Content-Type must be application/json")
		return
	}
	decoder := json.NewDecoder(io.LimitReader(r.Body, 16*1024))
	decoder.DisallowUnknownFields()
	var request speechSynthesisRequest
	if err := decoder.Decode(&request); err != nil {
		writeJSONError(w, http.StatusBadRequest, "invalid natural voice request")
		return
	}
	request.Text = strings.TrimSpace(request.Text)
	request.Language = strings.ToLower(strings.TrimSpace(request.Language))
	characters := len([]rune(request.Text))
	if characters < 1 || characters > maximumSpeechCharacters {
		writeJSONError(w, http.StatusBadRequest, "speech text must contain 1 to "+strconv.Itoa(maximumSpeechCharacters)+" characters")
		return
	}
	if request.Language != "en" && request.Language != "ar" {
		writeJSONError(w, http.StatusBadRequest, "speech language must be en or ar")
		return
	}
	now := time.Now().UTC()
	if err := reserveElevenLabsCharacters(characters, now); err != nil {
		writeJSONError(w, http.StatusTooManyRequests, err.Error())
		return
	}
	contextWithTimeout, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	audio, err := requestElevenLabsSpeech(contextWithTimeout, request)
	if err != nil {
		releaseElevenLabsCharacters(characters, now)
		writeJSONError(w, http.StatusBadGateway, "natural voice provider is unavailable")
		return
	}
	w.Header().Set("Content-Type", "audio/mpeg")
	w.Header().Set("Content-Length", strconv.Itoa(len(audio)))
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-MMDB-Voice-Provider", "elevenlabs")
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(audio)
}
