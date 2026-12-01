package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func TestQuestionIntentClassification(t *testing.T) {
	cases := map[string]questionIntent{
		"كيف الطقس اليوم؟":                 intentWeather,
		"what's the weather like":          intentWeather,
		"بتشتي اليوم؟":                     intentWeather,
		"ما هو التقس اليوم؟":               intentWeather,
		"كيف الطئس برا":                    intentWeather,
		"ما هو التقسيط الشهري":             intentGeneral,
		"قديش الساعة؟":                     intentTimeDate,
		"what time is it":                  intentTimeDate,
		"شو التاريخ اليوم":                 intentTimeDate,
		"فيني امشي هلق؟":                   intentWalking,
		"can I walk forward":               intentWalking,
		"is it safe to cross":              intentWalking,
		"call an ambulance":                intentEmergency,
		"وقعت على الأرض":                   intentEmergency,
		"what is the capital of France":    intentGeneral,
		"مين اخترع الكهربا":                intentGeneral,
		"what is in front of me":           intentVisual,
		"شو قدامي":                         intentVisual,
		"what is this":                     intentVisual,
		"is there a laptop":                intentVisual,
		"what color is the chair":          intentVisual,
		"وين الباب":                        intentVisual,
		"help me find the door":            intentVisual,
		"how many people are here":         intentVisual,
		"describe":                         intentVisual,
		"tell me about the train schedule": intentGeneral,
		"what is written on the sign":      intentVisual,
		"شو مكتوب عالباب":                  intentVisual,
		"explain how photosynthesis works": intentGeneral,
		"what is he doing":                 intentVisual,
		"what is she wearing":              intentVisual,
		"who is he":                        intentVisual,
		"what's happening":                 intentVisual,
		"شو عم يعمل":                       intentVisual,
		"what is the meaning of life":      intentGeneral,
	}
	for question, want := range cases {
		if got := classifyQuestion(question); got != want {
			t.Errorf("%q: got %s want %s", question, got, want)
		}
	}
}

func TestTimeDateAnswerUsesBeirutClock(t *testing.T) {
	t.Setenv("MMDB_TIMEZONE", "Asia/Beirut")
	now := time.Date(2026, 11, 26, 13, 5, 0, 0, time.UTC) // 15:05 in Beirut (UTC+2)
	got := timeDateAnswer("what time is it", now, false)
	if got.Answer != "It is 3:05 PM." {
		t.Fatalf("unexpected %q", got.Answer)
	}
	ar := timeDateAnswer("شو التاريخ اليوم", now, true)
	if !strings.Contains(ar.Answer, "الخميس 26 تشرين الثاني 2026") {
		t.Fatalf("unexpected %q", ar.Answer)
	}
}

const openMeteoSample = `{"current":{"temperature_2m":17.6,"apparent_temperature":14.1,"weather_code":61,"wind_speed_10m":12.0},"daily":{"temperature_2m_max":[19.2],"temperature_2m_min":[11.8],"precipitation_probability_max":[70]}}`

func TestWeatherIsFetchedCachedAndSpokenInArabic(t *testing.T) {
	calls := 0
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if r.URL.Query().Get("latitude") != "33.89" || r.URL.Query().Get("longitude") != "35.50" {
			t.Errorf("location not rounded: %s", r.URL.RawQuery)
		}
		_, _ = w.Write([]byte(openMeteoSample))
	}))
	defer server.Close()
	previous := weatherBaseURL
	weatherBaseURL = server.URL
	weatherCache = map[string]weatherCacheEntry{}
	defer func() { weatherBaseURL = previous }()

	now := time.Now()
	location := AssistantLocation{Latitude: 33.88863, Longitude: 35.49548}
	report, err := fetchWeather(context.Background(), location, now)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := fetchWeather(context.Background(), location, now.Add(time.Minute)); err != nil {
		t.Fatal(err)
	}
	if calls != 1 {
		t.Fatalf("expected one upstream call, got %d", calls)
	}
	ar := weatherAnswer(report, true).Answer
	for _, want := range []string{"ماطر", "18 درجة", "بتحسّها 14", "بين 12 و19", "70 بالمية"} {
		if !strings.Contains(ar, want) {
			t.Errorf("Arabic weather %q lacks %q", ar, want)
		}
	}
	en := weatherAnswer(report, false).Answer
	if !strings.HasPrefix(en, "It is raining and 18 degrees Celsius") {
		t.Errorf("unexpected English weather %q", en)
	}
}

func TestWeatherFailureIsReportedNotGuessed(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusServiceUnavailable)
	}))
	defer server.Close()
	previous := weatherBaseURL
	weatherBaseURL = server.URL
	weatherCache = map[string]weatherCacheEntry{}
	defer func() { weatherBaseURL = previous }()
	if _, err := fetchWeather(context.Background(), AssistantLocation{Latitude: 34.1, Longitude: 35.6}, time.Now()); err == nil {
		t.Fatal("expected an error")
	}
	if !strings.Contains(weatherUnavailableAnswer("provider", false).Answer, "won't guess") {
		t.Fatal("unavailable answer must not guess")
	}
	if validLocation(&AssistantLocation{}) || validLocation(&AssistantLocation{Latitude: 99, Longitude: 1}) {
		t.Fatal("invalid locations accepted")
	}
}

func TestWeatherRetriesOnceThenUsesRecentReport(t *testing.T) {
	calls, failing := 0, false
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls++
		if failing || calls == 1 {
			w.WriteHeader(http.StatusServiceUnavailable)
			return
		}
		_, _ = w.Write([]byte(openMeteoSample))
	}))
	defer server.Close()
	previous := weatherBaseURL
	weatherBaseURL = server.URL
	weatherCache = map[string]weatherCacheEntry{}
	weatherCallTimes = nil
	defer func() { weatherBaseURL = previous }()

	now := time.Now()
	location := AssistantLocation{Latitude: 33.5, Longitude: 35.4}
	// First attempt fails, the retry succeeds.
	report, err := fetchWeather(context.Background(), location, now)
	if err != nil || calls != 2 || report.Stale {
		t.Fatalf("retry: calls=%d err=%v stale=%v", calls, err, report.Stale)
	}
	// Provider down after the cache expired: the recent report is used and
	// its age is said.
	failing = true
	report, err = fetchWeather(context.Background(), location, now.Add(20*time.Minute))
	if err != nil || !report.Stale {
		t.Fatalf("stale fallback: err=%v stale=%v", err, report.Stale)
	}
	if !strings.Contains(weatherAnswer(report, true).Answer, "من قبل") {
		t.Fatal("stale Arabic answer must say how old it is")
	}
}

func TestWalkingAnswerNamesObstaclesAndNeverConfirmsSafety(t *testing.T) {
	chair := detectionGroup{class: "chair", count: 1, confidence: 0.8, box: &BoundingBox{Left: 0.4, Right: 0.6}}
	person := detectionGroup{class: "person", count: 1, confidence: 0.9, box: &BoundingBox{Left: 0.8, Right: 0.95}}
	ar := walkingAnswer([]detectionGroup{chair, person}, nil, true).Answer
	if !strings.HasPrefix(ar, "في كرسي ظاهر قدامك، انتبه.") || !strings.Contains(ar, "شخص على اليمين") ||
		!strings.Contains(ar, "ما فيني أكّد إنو الطريق آمن") {
		t.Fatalf("unexpected Arabic walking answer %q", ar)
	}
	stairs := []Detection{{Name: "stairs", SpatialPosition: "center", Confidence: 0.5}}
	en := walkingAnswer(nil, stairs, false).Answer
	if !strings.HasPrefix(en, "I can see stairs in your way.") {
		t.Fatalf("unexpected English stairs answer %q", en)
	}
	empty := walkingAnswer(nil, nil, false).Answer
	if !strings.Contains(empty, "does not mean the path is safe") || strings.Contains(strings.ToLower(empty), "you can walk") {
		t.Fatalf("empty scene must not be called safe: %q", empty)
	}
}
