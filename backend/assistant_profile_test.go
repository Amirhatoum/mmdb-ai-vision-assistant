package main

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
)

const testVoiceCatalog = "femaleVoice1:Matilda:female,maleVoice1:Brian:male,neutralVoice1:River:neutral,maleVoice2:Daniel:male"

func TestVoiceCatalogSkipsInvalidEntries(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog+",bad id:X:female,ok2:Y:robot,femaleVoice1:Dup:female,short")
	voices := naturalVoiceCatalog()
	if len(voices) != 4 || voices[0].Name != "Matilda" || voices[3].ID != "maleVoice2" {
		t.Fatalf("unexpected catalog %#v", voices)
	}
}

func TestProfileDefaultVoiceFollowsOwnerRequestedPairing(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	cases := map[string]string{"male": "femaleVoice1", "female": "maleVoice1", "unspecified": "neutralVoice1"}
	for gender, want := range cases {
		profile := defaultAssistantProfile()
		profile.GenderPreference = gender
		if got := resolveNaturalVoice(profile, "", "ar"); got != want {
			t.Errorf("%s profile got %q, want %q", gender, got, want)
		}
	}
	// A manual choice overrides the gender default for any user.
	profile := defaultAssistantProfile()
	profile.GenderPreference = "male"
	profile.VoiceID = "maleVoice2"
	if got := resolveNaturalVoice(profile, "", "en"); got != "maleVoice2" {
		t.Fatalf("manual override ignored: %q", got)
	}
	// A preview request wins only when the voice is in the catalog.
	if got := resolveNaturalVoice(profile, "notInCatalog", "en"); got != "maleVoice2" {
		t.Fatalf("uncatalogued preview voice was used: %q", got)
	}
}

func TestProfileDefaultFallsBackToLanguageVoiceWithoutCatalog(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", "")
	t.Setenv("ELEVENLABS_VOICE_ID_AR", "arabic_voice")
	if got := resolveNaturalVoice(defaultAssistantProfile(), "", "ar"); got != "arabic_voice" {
		t.Fatalf("got %q", got)
	}
}

func TestProfileValidation(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	valid := AssistantProfile{"ar", "Female", "maleVoice1", "calm", 0.9}
	if got, err := validateAssistantProfile(valid); err != nil || got.GenderPreference != "female" {
		t.Fatalf("valid profile rejected: %v %#v", err, got)
	}
	for _, invalid := range []AssistantProfile{
		{"fr", "female", "", "natural", 1},
		{"ar", "other", "", "natural", 1},
		{"ar", "female", "unknownVoice", "natural", 1},
		{"ar", "female", "", "loud", 1},
		{"ar", "female", "", "natural", 1.5},
	} {
		if _, err := validateAssistantProfile(invalid); err == nil {
			t.Errorf("invalid profile accepted: %#v", invalid)
		}
	}
}

func TestProfileEndpointStoresPerAccountVoice(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	put := func(owner, body string) *httptest.ResponseRecorder {
		response := httptest.NewRecorder()
		request := dashboardRequest(http.MethodPut, "/api/v1/profile", owner)
		request.Header.Set("Content-Type", "application/json")
		request.Body = io.NopCloser(strings.NewReader(body))
		dashboardAPIHandler(response, request)
		return response
	}
	if response := put(memoryOwnerOne, `{"preferredLanguage":"ar","genderPreference":"male","voiceId":"","voiceStyle":"natural","speechRate":1}`); response.Code != http.StatusOK {
		t.Fatalf("profile save failed %d %s", response.Code, response.Body.String())
	}
	if response := put(memoryOwnerTwo, `{"preferredLanguage":"en","genderPreference":"female","voiceId":"","voiceStyle":"calm","speechRate":0.9}`); response.Code != http.StatusOK {
		t.Fatalf("profile save failed %d", response.Code)
	}
	read := func(owner string) map[string]any {
		response := httptest.NewRecorder()
		dashboardAPIHandler(response, dashboardRequest(http.MethodGet, "/api/v1/profile", owner))
		var payload map[string]any
		_ = json.Unmarshal(response.Body.Bytes(), &payload)
		return payload
	}
	if got := read(memoryOwnerOne)["effectiveVoice"]; got != "femaleVoice1" {
		t.Fatalf("male profile effective voice %v", got)
	}
	if got := read(memoryOwnerTwo)["effectiveVoice"]; got != "maleVoice1" {
		t.Fatalf("female profile effective voice %v", got)
	}
	if response := put(memoryOwnerOne, `{"preferredLanguage":"ar","genderPreference":"male","voiceId":"neutralVoice1","voiceStyle":"natural","speechRate":1,"apiKey":"x"}`); response.Code != http.StatusBadRequest {
		t.Fatalf("unknown field accepted: %d", response.Code)
	}
}

func TestVoicesEndpointNeverExposesKey(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	t.Setenv("MMDB_ELEVENLABS_ENABLED", "true")
	t.Setenv("ELEVENLABS_API_KEY", "test-secret-key")
	response := httptest.NewRecorder()
	dashboardAPIHandler(response, dashboardRequest(http.MethodGet, "/api/v1/voices", memoryOwnerOne))
	body := response.Body.String()
	if response.Code != http.StatusOK || strings.Contains(body, "test-secret-key") || !strings.Contains(body, "Matilda") {
		t.Fatalf("unexpected voices response %d %s", response.Code, body)
	}
}

func TestRepeatedSpeechIsServedFromCacheWithoutSecondUpstreamCall(t *testing.T) {
	var calls atomic.Int32
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		var payload map[string]any
		_ = json.NewDecoder(r.Body).Decode(&payload)
		settings, _ := payload["voice_settings"].(map[string]any)
		if settings["speed"] != 0.9 || settings["stability"] != 0.75 {
			t.Errorf("profile voice settings not applied: %#v", settings)
		}
		if r.URL.Path != "/v1/text-to-speech/maleVoice1/stream" {
			t.Errorf("unexpected voice path %q", r.URL.Path)
		}
		w.Header().Set("Content-Type", "audio/mpeg")
		_, _ = w.Write([]byte("mp3"))
	}))
	defer upstream.Close()
	configureElevenLabsTest(t, upstream.URL+"/v1")
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	if err := assistantProfileStore().Put(t.Context(), memoryOwnerTwo, AssistantProfile{"en", "female", "", "calm", 0.9}); err != nil {
		t.Fatal(err)
	}
	for attempt := 0; attempt < 2; attempt++ {
		response := httptest.NewRecorder()
		request := dashboardRequest(http.MethodPost, "/api/v1/speech", memoryOwnerTwo)
		request.Header.Set("Content-Type", "application/json")
		request.Body = io.NopCloser(strings.NewReader(`{"text":"Cache check phrase","language":"en"}`))
		dashboardAPIHandler(response, request)
		if response.Code != http.StatusOK || response.Body.String() != "mp3" {
			t.Fatalf("attempt %d: %d %q", attempt, response.Code, response.Body.String())
		}
		if attempt == 1 && response.Header().Get("X-MMDB-Voice-Cache") != "hit" {
			t.Fatal("second request was not served from cache")
		}
	}
	if calls.Load() != 1 {
		t.Fatalf("upstream called %d times", calls.Load())
	}
}

func TestSpeechRejectsUncataloguedVoicePreview(t *testing.T) {
	configureElevenLabsTest(t, "http://127.0.0.1:1/v1")
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog)
	response := httptest.NewRecorder()
	request := dashboardRequest(http.MethodPost, "/api/v1/speech", memoryOwnerOne)
	request.Header.Set("Content-Type", "application/json")
	request.Body = io.NopCloser(strings.NewReader(`{"text":"Hi","language":"en","voiceId":"someoneElse"}`))
	dashboardAPIHandler(response, request)
	if response.Code != http.StatusBadRequest {
		t.Fatalf("got %d", response.Code)
	}
}

func TestLebaneseVoicesSpeakArabicAndTheChoiceFollowsTheLanguage(t *testing.T) {
	t.Setenv("ELEVENLABS_VOICE_CATALOG", testVoiceCatalog+
		",mimi:Mimi (Lebanese):female:ar,fadi:Fadi (Lebanese):male:ar,bad:Bad:male:fr")
	t.Setenv("ELEVENLABS_VOICE_ID_AR", "fadi")
	if voices := naturalVoiceCatalog(); len(voices) != 6 || voices[4].Language != "ar" {
		t.Fatalf("catalog %#v", voices)
	}
	cases := []struct{ gender, language, want string }{
		{"male", "ar", "mimi"}, {"female", "ar", "fadi"}, {"unspecified", "ar", "fadi"},
		{"male", "en", "femaleVoice1"}, {"female", "en", "maleVoice1"}, {"unspecified", "en", "neutralVoice1"},
	}
	for _, c := range cases {
		profile := defaultAssistantProfile()
		profile.GenderPreference = c.gender
		if got := resolveNaturalVoice(profile, "", c.language); got != c.want {
			t.Errorf("%s profile %s: got %q want %q", c.gender, c.language, got, c.want)
		}
	}
	// A saved Lebanese voice speaks Arabic only; a saved English voice
	// leaves Arabic to the Lebanese default.
	profile := defaultAssistantProfile()
	profile.GenderPreference = "male"
	profile.VoiceID = "fadi"
	if got := resolveNaturalVoice(profile, "", "ar"); got != "fadi" {
		t.Fatalf("saved Lebanese voice for Arabic: %q", got)
	}
	if got := resolveNaturalVoice(profile, "", "en"); got != "femaleVoice1" {
		t.Fatalf("English with a saved Lebanese voice: %q", got)
	}
	profile.VoiceID = "maleVoice2"
	if got := resolveNaturalVoice(profile, "", "ar"); got != "mimi" {
		t.Fatalf("Arabic with a saved English voice: %q", got)
	}
	if got := resolveNaturalVoice(profile, "", "en"); got != "maleVoice2" {
		t.Fatalf("saved English voice: %q", got)
	}
}
