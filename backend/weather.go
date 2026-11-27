package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Live weather comes from Open-Meteo (no API key). Only a location rounded
// to about 1 km leaves the server; answers are cached for 10 minutes per
// rounded location and upstream calls are rate limited.

type AssistantLocation struct {
	Latitude  float64 `json:"latitude"`
	Longitude float64 `json:"longitude"`
}

type weatherReport struct {
	Temperature   float64
	FeelsLike     float64
	Code          int
	WindKmh       float64
	High          float64
	Low           float64
	RainChance    int
	FetchedAt     time.Time
	TimezoneLabel string
	// Stale: the provider did not answer; this is the last report.
	Stale bool
}

type weatherCacheEntry struct {
	report  weatherReport
	expires time.Time
}

var (
	weatherCacheMu   sync.Mutex
	weatherCache     = map[string]weatherCacheEntry{}
	weatherCallTimes []time.Time
	weatherHTTP      = &http.Client{Timeout: 4 * time.Second}
	weatherBaseURL   = "https://api.open-meteo.com/v1/forecast"
)

const (
	// weatherStaleLimit: when the provider is slow or unreachable, a report
	// up to this old is still given, with its time said aloud.
	weatherStaleLimit      = 3 * time.Hour
	weatherCacheTTL        = 10 * time.Minute
	weatherCallsPerMinute  = 20
	weatherMaxResponseSize = 64 * 1024
)

func validLocation(location *AssistantLocation) bool {
	return location != nil &&
		!math.IsNaN(location.Latitude) && !math.IsNaN(location.Longitude) &&
		location.Latitude >= -90 && location.Latitude <= 90 &&
		location.Longitude >= -180 && location.Longitude <= 180 &&
		!(location.Latitude == 0 && location.Longitude == 0)
}

// defaultWeatherLocation is an optional place the owner selected in the
// server configuration ("33.89,35.50"), used when the phone shares none.
func defaultWeatherLocation() *AssistantLocation {
	raw := strings.TrimSpace(os.Getenv("MMDB_DEFAULT_WEATHER_LOCATION"))
	parts := strings.Split(raw, ",")
	if len(parts) != 2 {
		return nil
	}
	lat, err1 := strconv.ParseFloat(strings.TrimSpace(parts[0]), 64)
	lon, err2 := strconv.ParseFloat(strings.TrimSpace(parts[1]), 64)
	location := &AssistantLocation{Latitude: lat, Longitude: lon}
	if err1 != nil || err2 != nil || !validLocation(location) {
		return nil
	}
	return location
}

func roundedCoordinate(value float64) float64 {
	return math.Round(value*100) / 100
}

// fetchWeather returns a fresh report, retrying once when the provider is
// slow; if both attempts fail it returns the last report for this place when
// it is at most weatherStaleLimit old (report.Stale is then true).
func fetchWeather(ctx context.Context, location AssistantLocation, now time.Time) (weatherReport, error) {
	report, err := fetchWeatherOnce(ctx, location, now)
	if err == nil {
		return report, nil
	}
	if ctx.Err() == nil && !strings.Contains(err.Error(), "rate limit") {
		if report, retryErr := fetchWeatherOnce(ctx, location, now); retryErr == nil {
			return report, nil
		}
	}
	key := fmt.Sprintf("%.2f,%.2f", roundedCoordinate(location.Latitude), roundedCoordinate(location.Longitude))
	weatherCacheMu.Lock()
	entry, ok := weatherCache[key]
	weatherCacheMu.Unlock()
	if ok && now.Sub(entry.report.FetchedAt) <= weatherStaleLimit {
		stale := entry.report
		stale.Stale = true
		return stale, nil
	}
	return weatherReport{}, err
}

func fetchWeatherOnce(ctx context.Context, location AssistantLocation, now time.Time) (weatherReport, error) {
	lat := roundedCoordinate(location.Latitude)
	lon := roundedCoordinate(location.Longitude)
	key := fmt.Sprintf("%.2f,%.2f", lat, lon)

	weatherCacheMu.Lock()
	if entry, ok := weatherCache[key]; ok && now.Before(entry.expires) {
		weatherCacheMu.Unlock()
		return entry.report, nil
	}
	recent := weatherCallTimes[:0]
	for _, at := range weatherCallTimes {
		if now.Sub(at) < time.Minute {
			recent = append(recent, at)
		}
	}
	weatherCallTimes = recent
	if len(weatherCallTimes) >= weatherCallsPerMinute {
		weatherCacheMu.Unlock()
		return weatherReport{}, errors.New("weather rate limit reached")
	}
	weatherCallTimes = append(weatherCallTimes, now)
	weatherCacheMu.Unlock()

	query := url.Values{}
	query.Set("latitude", strconv.FormatFloat(lat, 'f', 2, 64))
	query.Set("longitude", strconv.FormatFloat(lon, 'f', 2, 64))
	query.Set("current", "temperature_2m,apparent_temperature,weather_code,wind_speed_10m")
	query.Set("daily", "temperature_2m_max,temperature_2m_min,precipitation_probability_max")
	query.Set("timezone", "auto")
	query.Set("forecast_days", "1")
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, weatherBaseURL+"?"+query.Encode(), nil)
	if err != nil {
		return weatherReport{}, err
	}
	request.Header.Set("Accept", "application/json")
	request.Header.Set("User-Agent", "mmdb-vision-assistant")
	response, err := weatherHTTP.Do(request)
	if err != nil {
		return weatherReport{}, fmt.Errorf("weather provider unreachable: %w", err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return weatherReport{}, fmt.Errorf("weather provider returned %d", response.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, weatherMaxResponseSize+1))
	if err != nil {
		return weatherReport{}, err
	}
	if len(data) > weatherMaxResponseSize {
		return weatherReport{}, errors.New("weather response too large")
	}
	report, err := parseOpenMeteo(data, now)
	if err != nil {
		return weatherReport{}, err
	}
	weatherCacheMu.Lock()
	weatherCache[key] = weatherCacheEntry{report: report, expires: now.Add(weatherCacheTTL)}
	if len(weatherCache) > 256 {
		for cacheKey, entry := range weatherCache {
			if now.Sub(entry.report.FetchedAt) > weatherStaleLimit {
				delete(weatherCache, cacheKey)
			}
		}
	}
	weatherCacheMu.Unlock()
	return report, nil
}

func parseOpenMeteo(data []byte, now time.Time) (weatherReport, error) {
	var payload struct {
		Current *struct {
			Temperature *float64 `json:"temperature_2m"`
			FeelsLike   *float64 `json:"apparent_temperature"`
			Code        *int     `json:"weather_code"`
			Wind        *float64 `json:"wind_speed_10m"`
		} `json:"current"`
		Daily *struct {
			Max  []float64 `json:"temperature_2m_max"`
			Min  []float64 `json:"temperature_2m_min"`
			Rain []*int    `json:"precipitation_probability_max"`
		} `json:"daily"`
	}
	if err := json.Unmarshal(data, &payload); err != nil {
		return weatherReport{}, fmt.Errorf("invalid weather response: %w", err)
	}
	current := payload.Current
	if current == nil || current.Temperature == nil || current.Code == nil {
		return weatherReport{}, errors.New("weather response has no current conditions")
	}
	report := weatherReport{Temperature: *current.Temperature, Code: *current.Code, FetchedAt: now, RainChance: -1}
	report.FeelsLike = report.Temperature
	if current.FeelsLike != nil {
		report.FeelsLike = *current.FeelsLike
	}
	if current.Wind != nil {
		report.WindKmh = *current.Wind
	}
	report.High, report.Low = math.NaN(), math.NaN()
	if daily := payload.Daily; daily != nil {
		if len(daily.Max) > 0 && len(daily.Min) > 0 {
			report.High, report.Low = daily.Max[0], daily.Min[0]
		}
		if len(daily.Rain) > 0 && daily.Rain[0] != nil {
			report.RainChance = *daily.Rain[0]
		}
	}
	return report, nil
}

// WMO weather codes grouped into spoken conditions.
func weatherCondition(code int, arabic bool) string {
	type pair struct{ en, ar string }
	var p pair
	switch {
	case code == 0:
		p = pair{"clear", "صحو"}
	case code <= 2:
		p = pair{"partly cloudy", "غائم جزئياً"}
	case code == 3:
		p = pair{"overcast", "غائم"}
	case code == 45 || code == 48:
		p = pair{"foggy", "ضباب"}
	case code >= 51 && code <= 57:
		p = pair{"drizzling", "رذاذ مطر"}
	case code >= 61 && code <= 67, code >= 80 && code <= 82:
		p = pair{"raining", "ماطر"}
	case code >= 71 && code <= 77, code == 85 || code == 86:
		p = pair{"snowing", "ثلج"}
	case code >= 95:
		p = pair{"stormy with thunder", "عاصف مع رعد"}
	default:
		p = pair{"changeable", "متقلّب"}
	}
	if arabic {
		return p.ar
	}
	return p.en
}

func weatherAnswer(report weatherReport, arabic bool) AssistantProviderAnswer {
	temperature := int(math.Round(report.Temperature))
	feels := int(math.Round(report.FeelsLike))
	parts := []string{}
	if arabic {
		parts = append(parts, fmt.Sprintf("الطقس هلق %s، والحرارة %d درجة", weatherCondition(report.Code, true), temperature))
		if abs(feels-temperature) >= 3 {
			parts[0] += fmt.Sprintf("، بتحسّها %d", feels)
		}
		parts[0] += "."
		if !math.IsNaN(report.High) {
			parts = append(parts, fmt.Sprintf("اليوم بين %d و%d درجة.", int(math.Round(report.Low)), int(math.Round(report.High))))
		}
		if report.RainChance >= 40 {
			parts = append(parts, fmt.Sprintf("احتمال الشتي %d بالمية، خود شمسية.", report.RainChance))
		}
		if report.WindKmh >= 35 {
			parts = append(parts, "في هوا قوي.")
		}
	} else {
		sentence := fmt.Sprintf("It is %s and %d degrees Celsius", weatherCondition(report.Code, false), temperature)
		if abs(feels-temperature) >= 3 {
			sentence += fmt.Sprintf(", feeling like %d", feels)
		}
		parts = append(parts, sentence+".")
		if !math.IsNaN(report.High) {
			parts = append(parts, fmt.Sprintf("Today ranges from %d to %d degrees.", int(math.Round(report.Low)), int(math.Round(report.High))))
		}
		if report.RainChance >= 40 {
			parts = append(parts, fmt.Sprintf("There is a %d percent chance of rain; take an umbrella.", report.RainChance))
		}
		if report.WindKmh >= 35 {
			parts = append(parts, "It is windy.")
		}
	}
	if report.Stale {
		minutes := int(time.Since(report.FetchedAt).Minutes())
		if arabic {
			parts = append(parts, fmt.Sprintf("هيدا من قبل %d دقيقة، الخدمة بطيئة هلق.", minutes))
		} else {
			parts = append(parts, fmt.Sprintf("This is from %d minutes ago; the weather service is slow right now.", minutes))
		}
	}
	return AssistantProviderAnswer{Answer: strings.Join(parts, " "), Source: "open-meteo"}
}

func abs(value int) int {
	if value < 0 {
		return -value
	}
	return value
}

func weatherUnavailableAnswer(reason string, arabic bool) AssistantProviderAnswer {
	if reason == "location" {
		if arabic {
			return AssistantProviderAnswer{Answer: "لأعرف الطقس بحتاج موقعك التقريبي. اسمح للتطبيق باستعمال الموقع وجرّب مرة تانية.", Source: "local:weather"}
		}
		return AssistantProviderAnswer{Answer: "To check the weather I need your approximate location. Allow location access in the app and try again.", Source: "local:weather"}
	}
	if arabic {
		return AssistantProviderAnswer{Answer: "ما قدرت جيب الطقس هلق، يمكن ما في إنترنت. ما بدي خمّن.", Source: "local:weather"}
	}
	return AssistantProviderAnswer{Answer: "I could not get live weather right now, possibly no connection. I won't guess.", Source: "local:weather"}
}

func assistantLocationFrom(input *memoryLocationInput) *AssistantLocation {
	if input == nil {
		return nil
	}
	return &AssistantLocation{Latitude: input.Latitude, Longitude: input.Longitude}
}
