package main

import (
	"bytes"
	"context"
	"crypto/sha256"
	"encoding/hex"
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
	// VoiceID optionally previews a catalog voice; otherwise the account's
	// saved voice or its profile default is used.
	VoiceID string `json:"voiceId,omitempty"`
	// Cacheable marks a fixed system phrase (warnings, signs, status). Only
	// those are kept on disk, so each costs credits once; normal answers
	// stay in the memory cache only.
	Cacheable bool `json:"cacheable,omitempty"`
}

// naturalSpeechSettings are resolved on the server from the account profile.
type naturalSpeechSettings struct {
	VoiceID string
	Style   string
	Speed   float64
}

func elevenLabsVoiceSettings(settings naturalSpeechSettings) map[string]float64 {
	values := map[string]float64{"stability": 0.5, "similarity_boost": 0.75, "style": 0, "speed": 1.0}
	switch settings.Style {
	case "calm":
		values["stability"] = 0.75
	case "expressive":
		values["stability"] = 0.35
		values["style"] = 0.3
	}
	if settings.Speed >= 0.7 && settings.Speed <= 1.2 {
		values["speed"] = settings.Speed
	}
	return values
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

func requestElevenLabsSpeech(ctx context.Context, request speechSynthesisRequest, settings naturalSpeechSettings) ([]byte, error) {
	voiceID := settings.VoiceID
	if voiceID == "" {
		voiceID = elevenLabsVoiceID(request.Language)
	}
	if voiceID == "" || !validVoiceID(voiceID) {
		return nil, fmt.Errorf("natural voice is not configured for %s", request.Language)
	}
	base, err := elevenLabsBaseURL()
	if err != nil {
		return nil, err
	}
	base.Path = strings.TrimSuffix(base.Path, "/") + "/text-to-speech/" + voiceID + "/stream"
	query := base.Query()
	// 64 kbit/s keeps speech clear while halving the download to the phone.
	query.Set("output_format", "mp3_44100_64")
	base.RawQuery = query.Encode()
	model := strings.TrimSpace(os.Getenv("ELEVENLABS_MODEL_ID"))
	if model == "" {
		model = "eleven_flash_v2_5"
	}
	payload, err := json.Marshal(map[string]any{
		"text":          request.Text,
		"model_id":      model,
		"language_code": request.Language,
		"voice_settings": elevenLabsVoiceSettings(settings),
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

func handleSpeechSynthesis(w http.ResponseWriter, r *http.Request, ownerID string) {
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
	request.VoiceID = strings.TrimSpace(request.VoiceID)
	if request.VoiceID != "" && !naturalVoiceInCatalog(request.VoiceID) {
		writeJSONError(w, http.StatusBadRequest, "voiceId is not an available assistant voice")
		return
	}
	profile, err := assistantProfileStore().Get(r.Context(), ownerID)
	if err != nil {
		profile = defaultAssistantProfile()
	}
	settings := naturalSpeechSettings{
		VoiceID: resolveNaturalVoice(profile, request.VoiceID, request.Language),
		Style:   profile.VoiceStyle,
		Speed:   profile.SpeechRate,
	}
	if settings.VoiceID == "" {
		writeJSONError(w, http.StatusServiceUnavailable, "natural voice is disabled or not configured")
		return
	}
	cacheKey := naturalSpeechCacheKey(request, settings)
	if audio, ok := naturalSpeechCache.get(cacheKey); ok {
		writeNaturalSpeech(w, audio, true)
		return
	}
	if request.Cacheable {
		if audio, ok := readPhraseCache(cacheKey); ok {
			naturalSpeechCache.put(cacheKey, audio)
			writeNaturalSpeech(w, audio, true)
			return
		}
	}
	now := time.Now().UTC()
	if err := reserveElevenLabsCharacters(characters, now); err != nil {
		writeJSONError(w, http.StatusTooManyRequests, err.Error())
		return
	}
	contextWithTimeout, cancel := context.WithTimeout(r.Context(), 25*time.Second)
	defer cancel()
	audio, err := requestElevenLabsSpeech(contextWithTimeout, request, settings)
	if err != nil {
		releaseElevenLabsCharacters(characters, now)
		writeJSONError(w, http.StatusBadGateway, "natural voice provider is unavailable")
		return
	}
	naturalSpeechCache.put(cacheKey, audio)
	if request.Cacheable {
		writePhraseCache(cacheKey, audio)
	}
	writeNaturalSpeech(w, audio, false)
}

func writeNaturalSpeech(w http.ResponseWriter, audio []byte, cached bool) {
	w.Header().Set("Content-Type", "audio/mpeg")
	w.Header().Set("Content-Length", strconv.Itoa(len(audio)))
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("X-MMDB-Voice-Provider", "elevenlabs")
	if cached {
		w.Header().Set("X-MMDB-Voice-Cache", "hit")
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(audio)
}

func naturalSpeechCacheKey(request speechSynthesisRequest, settings naturalSpeechSettings) string {
	model := strings.TrimSpace(os.Getenv("ELEVENLABS_MODEL_ID"))
	digest := sha256.Sum256([]byte(strings.Join([]string{
		settings.VoiceID, model, request.Language, settings.Style,
		strconv.FormatFloat(settings.Speed, 'f', 2, 64), request.Text,
	}, "|")))
	return hex.EncodeToString(digest[:])
}

// naturalSpeechCache keeps recent synthesized answers in memory so repeated
// phrases ("Assistant stopped.", repeat-last-answer) cost no further
// characters. It is bounded by entries and bytes and never written to disk.
var naturalSpeechCache = &speechAudioCache{maxEntries: 64, maxBytes: 8 << 20}

type speechAudioCache struct {
	sync.Mutex
	maxEntries int
	maxBytes   int
	bytes      int
	order      []string
	entries    map[string][]byte
}

func (c *speechAudioCache) get(key string) ([]byte, bool) {
	c.Lock()
	defer c.Unlock()
	audio, ok := c.entries[key]
	if ok {
		c.touch(key)
	}
	return audio, ok
}

func (c *speechAudioCache) put(key string, audio []byte) {
	c.Lock()
	defer c.Unlock()
	if c.entries == nil {
		c.entries = map[string][]byte{}
	}
	if len(audio) > c.maxBytes {
		return
	}
	if old, ok := c.entries[key]; ok {
		c.bytes -= len(old)
	}
	c.entries[key] = audio
	c.bytes += len(audio)
	c.touch(key)
	for len(c.order) > 0 && (len(c.order) > c.maxEntries || c.bytes > c.maxBytes) {
		oldest := c.order[0]
		c.order = c.order[1:]
		c.bytes -= len(c.entries[oldest])
		delete(c.entries, oldest)
	}
}

func (c *speechAudioCache) touch(key string) {
	for index, existing := range c.order {
		if existing == key {
			c.order = append(c.order[:index], c.order[index+1:]...)
			break
		}
	}
	c.order = append(c.order, key)
}
