package main

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"math"
	"net/http"
	"os"
	"strings"
	"sync"

	"github.com/jackc/pgx/v5"
)

// AssistantProfile holds a user's optional assistant voice preferences. The
// gender preference is self-declared in Settings; it is never inferred from
// camera images or speech.
type AssistantProfile struct {
	PreferredLanguage string  `json:"preferredLanguage"`
	GenderPreference  string  `json:"genderPreference"`
	VoiceID           string  `json:"voiceId"`
	VoiceStyle        string  `json:"voiceStyle"`
	SpeechRate        float64 `json:"speechRate"`
}

func defaultAssistantProfile() AssistantProfile {
	return AssistantProfile{
		PreferredLanguage: "auto",
		GenderPreference:  "unspecified",
		VoiceStyle:        "natural",
		SpeechRate:        1.0,
	}
}

func validateAssistantProfile(profile AssistantProfile) (AssistantProfile, error) {
	profile.PreferredLanguage = strings.ToLower(strings.TrimSpace(profile.PreferredLanguage))
	profile.GenderPreference = strings.ToLower(strings.TrimSpace(profile.GenderPreference))
	profile.VoiceStyle = strings.ToLower(strings.TrimSpace(profile.VoiceStyle))
	profile.VoiceID = strings.TrimSpace(profile.VoiceID)
	switch profile.PreferredLanguage {
	case "auto", "en", "ar":
	default:
		return profile, errors.New("preferredLanguage must be auto, en or ar")
	}
	switch profile.GenderPreference {
	case "female", "male", "unspecified":
	default:
		return profile, errors.New("genderPreference must be female, male or unspecified")
	}
	switch profile.VoiceStyle {
	case "natural", "calm", "expressive":
	default:
		return profile, errors.New("voiceStyle must be natural, calm or expressive")
	}
	if math.IsNaN(profile.SpeechRate) || profile.SpeechRate < 0.7 || profile.SpeechRate > 1.2 {
		return profile, errors.New("speechRate must be between 0.7 and 1.2")
	}
	profile.SpeechRate = math.Round(profile.SpeechRate*100) / 100
	if profile.VoiceID != "" && !naturalVoiceInCatalog(profile.VoiceID) {
		return profile, errors.New("voiceId is not an available assistant voice")
	}
	return profile, nil
}

type AssistantProfileStore interface {
	Get(context.Context, string) (AssistantProfile, error)
	Put(context.Context, string, AssistantProfile) error
}

var (
	assistantProfilesOnce   sync.Once
	activeAssistantProfiles AssistantProfileStore
)

func assistantProfileStore() AssistantProfileStore {
	assistantProfilesOnce.Do(func() {
		if databasePool != nil {
			activeAssistantProfiles = postgresAssistantProfileStore{}
		} else {
			activeAssistantProfiles = &memoryAssistantProfileStore{profiles: map[string]AssistantProfile{}}
		}
	})
	return activeAssistantProfiles
}

type postgresAssistantProfileStore struct{}

func (postgresAssistantProfileStore) Get(ctx context.Context, ownerID string) (AssistantProfile, error) {
	profile := defaultAssistantProfile()
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		var rate float32
		err := tx.QueryRow(ctx, `SELECT preferred_language, gender_preference, voice_id, voice_style, speech_rate
			FROM assistant_profiles WHERE owner_id = $1`, ownerID).Scan(
			&profile.PreferredLanguage, &profile.GenderPreference, &profile.VoiceID,
			&profile.VoiceStyle, &rate,
		)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		profile.SpeechRate = math.Round(float64(rate)*100) / 100
		return err
	})
	return profile, err
}

func (postgresAssistantProfileStore) Put(ctx context.Context, ownerID string, profile AssistantProfile) error {
	return withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `INSERT INTO assistant_profiles
			(owner_id, preferred_language, gender_preference, voice_id, voice_style, speech_rate, updated_at)
			VALUES ($1, $2, $3, $4, $5, $6, now())
			ON CONFLICT (owner_id) DO UPDATE SET
				preferred_language = EXCLUDED.preferred_language,
				gender_preference = EXCLUDED.gender_preference,
				voice_id = EXCLUDED.voice_id,
				voice_style = EXCLUDED.voice_style,
				speech_rate = EXCLUDED.speech_rate,
				updated_at = now()`,
			ownerID, profile.PreferredLanguage, profile.GenderPreference, profile.VoiceID,
			profile.VoiceStyle, profile.SpeechRate,
		)
		return err
	})
}

// memoryAssistantProfileStore is used only when no database is configured
// (local development without PostgreSQL).
type memoryAssistantProfileStore struct {
	sync.Mutex
	profiles map[string]AssistantProfile
}

func (s *memoryAssistantProfileStore) Get(_ context.Context, ownerID string) (AssistantProfile, error) {
	s.Lock()
	defer s.Unlock()
	if profile, ok := s.profiles[ownerID]; ok {
		return profile, nil
	}
	return defaultAssistantProfile(), nil
}

func (s *memoryAssistantProfileStore) Put(_ context.Context, ownerID string, profile AssistantProfile) error {
	s.Lock()
	defer s.Unlock()
	s.profiles[ownerID] = profile
	return nil
}

// naturalVoice is one vetted ElevenLabs voice offered in Settings.
type naturalVoice struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Gender string `json:"gender"`
	// Language: "ar" or "en" for a voice made for one language (a Lebanese
	// voice); empty for a voice used for both.
	Language string `json:"language,omitempty"`
}

func (v naturalVoice) fits(language string) bool {
	return v.Language == "" || v.Language == normalizedVoiceLanguage(language)
}

func normalizedVoiceLanguage(language string) string {
	if strings.HasPrefix(strings.ToLower(language), "ar") {
		return "ar"
	}
	return "en"
}

func validVoiceID(value string) bool {
	if value == "" || len(value) > 64 {
		return false
	}
	for _, character := range value {
		if (character < 'a' || character > 'z') &&
			(character < 'A' || character > 'Z') &&
			(character < '0' || character > '9') &&
			character != '-' && character != '_' {
			return false
		}
	}
	return true
}

// naturalVoiceCatalog parses ELEVENLABS_VOICE_CATALOG
// ("voiceId:Name:female|male|neutral[:ar|en],..."). Only voices that were tested
// against the configured account belong there; invalid entries are skipped.
func naturalVoiceCatalog() []naturalVoice {
	voices := []naturalVoice{}
	seen := map[string]bool{}
	for _, entry := range strings.Split(os.Getenv("ELEVENLABS_VOICE_CATALOG"), ",") {
		parts := strings.Split(strings.TrimSpace(entry), ":")
		if len(parts) != 3 && len(parts) != 4 {
			continue
		}
		language := ""
		if len(parts) == 4 {
			language = strings.ToLower(strings.TrimSpace(parts[3]))
			if language != "ar" && language != "en" {
				continue
			}
		}
		id := strings.TrimSpace(parts[0])
		name := strings.TrimSpace(parts[1])
		gender := strings.ToLower(strings.TrimSpace(parts[2]))
		if !validVoiceID(id) || seen[id] || name == "" || len([]rune(name)) > 40 {
			continue
		}
		if gender != "female" && gender != "male" && gender != "neutral" {
			continue
		}
		seen[id] = true
		voices = append(voices, naturalVoice{ID: id, Name: name, Gender: gender, Language: language})
	}
	return voices
}

func naturalVoiceInCatalog(id string) bool {
	_, ok := catalogVoice(id)
	return ok
}

func hasNativeVoices(language string) bool {
	for _, voice := range naturalVoiceCatalog() {
		if voice.Language == normalizedVoiceLanguage(language) {
			return true
		}
	}
	return false
}

func catalogVoice(id string) (naturalVoice, bool) {
	for _, voice := range naturalVoiceCatalog() {
		if voice.ID == id {
			return voice, true
		}
	}
	return naturalVoice{}, false
}

func firstVoiceWithGender(voices []naturalVoice, gender string) string {
	for _, voice := range voices {
		if voice.Gender == gender {
			return voice.ID
		}
	}
	return ""
}

// defaultVoiceForProfile applies the owner's requested default: a male
// profile hears a female assistant voice, a female profile a male voice, and
// an unspecified profile a neutral voice.
//
// Voices made for the language (the Lebanese voices for Arabic) come first,
// so Arabic is spoken with a Lebanese accent.
func defaultVoiceForProfile(profile AssistantProfile, language string) string {
	all := naturalVoiceCatalog()
	wanted := "neutral"
	switch profile.GenderPreference {
	case "male":
		wanted = "female"
	case "female":
		wanted = "male"
	}
	native := []naturalVoice{}
	voices := []naturalVoice{}
	for _, voice := range all {
		if voice.Language == normalizedVoiceLanguage(language) {
			native = append(native, voice)
		}
		if voice.fits(language) {
			voices = append(voices, voice)
		}
	}
	if len(native) > 0 {
		if id := firstVoiceWithGender(native, wanted); id != "" {
			return id
		}
		if voice, ok := catalogVoice(elevenLabsVoiceID(language)); ok && voice.Language == native[0].Language {
			return voice.ID
		}
		return native[0].ID
	}
	if id := firstVoiceWithGender(voices, wanted); id != "" {
		return id
	}
	if id := elevenLabsVoiceID(language); id != "" {
		return id
	}
	if len(voices) > 0 {
		return voices[0].ID
	}
	return ""
}

// resolveNaturalVoice picks the voice for a synthesis request: an explicit
// catalog voice, else the saved manual choice, else the profile default.
func resolveNaturalVoice(profile AssistantProfile, requested, language string) string {
	if requested != "" && naturalVoiceInCatalog(requested) {
		return requested
	}
	// A voice the user picked speaks every answer, in both languages (the
	// multilingual model speaks both). Before, a Lebanese pick spoke only the
	// Arabic answers, so with English answers the choice seemed to do
	// nothing on the TECNO. "Automatic" still picks per language below.
	if _, ok := catalogVoice(profile.VoiceID); ok {
		return profile.VoiceID
	}
	return defaultVoiceForProfile(profile, language)
}

func handleAssistantProfile(w http.ResponseWriter, r *http.Request, ownerID string) {
	if !methodAllowed(w, r, http.MethodGet, http.MethodPut) {
		return
	}
	store := assistantProfileStore()
	if r.Method == http.MethodPut {
		mediaType := strings.ToLower(strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]))
		if mediaType != "application/json" {
			writeJSONError(w, http.StatusUnsupportedMediaType, "Content-Type must be application/json")
			return
		}
		decoder := json.NewDecoder(io.LimitReader(r.Body, 4*1024))
		decoder.DisallowUnknownFields()
		var profile AssistantProfile
		if err := decoder.Decode(&profile); err != nil {
			writeJSONError(w, http.StatusBadRequest, "invalid assistant profile")
			return
		}
		profile, err := validateAssistantProfile(profile)
		if err != nil {
			writeJSONError(w, http.StatusBadRequest, err.Error())
			return
		}
		if err := store.Put(r.Context(), ownerID, profile); err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "assistant profile could not be saved")
			return
		}
	}
	profile, err := store.Get(r.Context(), ownerID)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "assistant profile is unavailable")
		return
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"profile":        profile,
		"effectiveVoice": defaultOrSavedVoice(profile),
	})
}

func defaultOrSavedVoice(profile AssistantProfile) string {
	language := profile.PreferredLanguage
	if language == "auto" {
		language = "ar"
	}
	return resolveNaturalVoice(profile, "", language)
}

func handleNaturalVoices(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	voices := naturalVoiceCatalog()
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"enabled": elevenLabsEnabled(),
		"voices":  voices,
		"defaults": map[string]string{
			"male":        firstVoiceWithGender(voices, "female"),
			"female":      firstVoiceWithGender(voices, "male"),
			"unspecified": defaultVoiceForProfile(defaultAssistantProfile(), "ar"),
		},
	})
}
