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
	"strconv"
	"strings"
	"sync"
	"time"
)

// Place names for "where am I". The phone sends its position; the backend
// asks OpenStreetMap Nominatim for the nearest street and area, with the
// position rounded to about 100 m, at most one request per second (the
// Nominatim usage policy) and a one-day cache per rounded position.

var (
	placeHTTP    = &http.Client{Timeout: 5 * time.Second}
	placeBaseURL = "https://nominatim.openstreetmap.org/reverse"
	placeMu      sync.Mutex
	placeCache   = map[string]placeCacheEntry{}
	placeLastAt  time.Time
)

type placeCacheEntry struct {
	place   placeName
	expires time.Time
}

type placeName struct {
	Road        string `json:"road,omitempty"`
	Area        string `json:"area,omitempty"`
	City        string `json:"city,omitempty"`
	Country     string `json:"country,omitempty"`
	DisplayName string `json:"-"`
}

func roundedPlaceCoordinate(value float64) float64 { return math.Round(value*1000) / 1000 }

func lookupPlaceName(ctx context.Context, latitude, longitude float64, language string) (placeName, error) {
	lat, lon := roundedPlaceCoordinate(latitude), roundedPlaceCoordinate(longitude)
	key := fmt.Sprintf("%.3f,%.3f,%s", lat, lon, language)
	now := time.Now()
	placeMu.Lock()
	if entry, ok := placeCache[key]; ok && now.Before(entry.expires) {
		placeMu.Unlock()
		return entry.place, nil
	}
	if wait := time.Second - now.Sub(placeLastAt); wait > 0 {
		placeMu.Unlock()
		select {
		case <-time.After(wait):
		case <-ctx.Done():
			return placeName{}, ctx.Err()
		}
		placeMu.Lock()
	}
	placeLastAt = time.Now()
	placeMu.Unlock()

	query := url.Values{}
	query.Set("format", "jsonv2")
	query.Set("lat", strconv.FormatFloat(lat, 'f', 3, 64))
	query.Set("lon", strconv.FormatFloat(lon, 'f', 3, 64))
	query.Set("zoom", "17")
	query.Set("addressdetails", "1")
	query.Set("accept-language", language)
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, placeBaseURL+"?"+query.Encode(), nil)
	if err != nil {
		return placeName{}, err
	}
	request.Header.Set("User-Agent", "mmdb-vision-assistant/1.0 (assistive app, local deployment)")
	request.Header.Set("Accept", "application/json")
	response, err := placeHTTP.Do(request)
	if err != nil {
		return placeName{}, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return placeName{}, fmt.Errorf("place service returned %d", response.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 64*1024))
	if err != nil {
		return placeName{}, err
	}
	place, err := parseNominatim(data)
	if err != nil {
		return placeName{}, err
	}
	placeMu.Lock()
	placeCache[key] = placeCacheEntry{place: place, expires: time.Now().Add(24 * time.Hour)}
	if len(placeCache) > 2000 {
		for cacheKey, entry := range placeCache {
			if time.Now().After(entry.expires) {
				delete(placeCache, cacheKey)
			}
		}
	}
	placeMu.Unlock()
	return place, nil
}

func parseNominatim(data []byte) (placeName, error) {
	var payload struct {
		Address map[string]string `json:"address"`
		Display string            `json:"display_name"`
	}
	if err := json.Unmarshal(data, &payload); err != nil {
		return placeName{}, err
	}
	first := func(keys ...string) string {
		for _, key := range keys {
			if value := strings.TrimSpace(payload.Address[key]); value != "" {
				return value
			}
		}
		return ""
	}
	place := placeName{
		Road:        first("road", "pedestrian", "footway", "street"),
		Area:        first("neighbourhood", "suburb", "quarter", "city_district", "hamlet"),
		City:        first("city", "town", "village", "municipality", "county"),
		Country:     first("country"),
		DisplayName: payload.Display,
	}
	if place.Road == "" && place.Area == "" && place.City == "" {
		return placeName{}, errors.New("no place name here")
	}
	if place.Area == place.City {
		place.Area = ""
	}
	return place, nil
}

// spokenPlace: "You are near Hamra Street, in Hamra, Beirut."
func spokenPlace(place placeName, accuracy float64, arabic bool) string {
	parts := []string{}
	if arabic {
		sentence := "إنت"
		if place.Road != "" {
			sentence += " قريب من " + place.Road
		}
		where := []string{}
		for _, value := range []string{place.Area, place.City} {
			if value != "" {
				where = append(where, value)
			}
		}
		if len(where) > 0 {
			if place.Road != "" {
				sentence += "،"
			}
			sentence += " ب" + strings.Join(where, "، ")
		}
		parts = append(parts, sentence+".")
		if accuracy > 100 {
			parts = append(parts, "الموقع تقريبي.")
		}
		return strings.Join(parts, " ")
	}
	sentence := "You are"
	if place.Road != "" {
		sentence += " near " + place.Road
	}
	where := []string{}
	for _, value := range []string{place.Area, place.City} {
		if value != "" {
			where = append(where, value)
		}
	}
	if len(where) > 0 {
		if place.Road != "" {
			sentence += ","
		}
		sentence += " in " + strings.Join(where, ", ")
	}
	parts = append(parts, sentence+".")
	if accuracy > 100 {
		parts = append(parts, "The position is approximate.")
	}
	return strings.Join(parts, " ")
}

// handlePlaceName: GET /api/v1/location/name?lat=..&lon=..&lang=ar|en[&acc=metres]
func handlePlaceName(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	query := r.URL.Query()
	lat, errLat := strconv.ParseFloat(query.Get("lat"), 64)
	lon, errLon := strconv.ParseFloat(query.Get("lon"), 64)
	if errLat != nil || errLon != nil || !validCoordinate(lat, lon) {
		writeJSONError(w, http.StatusBadRequest, "invalid position")
		return
	}
	accuracy, _ := strconv.ParseFloat(query.Get("acc"), 64)
	arabic := query.Get("lang") == "ar"
	language := "en"
	if arabic {
		language = "ar"
	}
	ctx, cancel := context.WithTimeout(r.Context(), 8*time.Second)
	defer cancel()
	place, err := lookupPlaceName(ctx, lat, lon, language)
	if err != nil {
		fmt.Println("Place name unavailable:", err)
		writeJSONError(w, http.StatusServiceUnavailable, "place name unavailable")
		return
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"spoken": spokenPlace(place, accuracy, arabic), "place": place,
	})
}
