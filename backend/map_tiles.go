package main

import (
	"fmt"
	"io"
	"net/http"
	"strconv"
	"sync"
	"time"
)

// Map tiles for the caregiver dashboard, fetched by the backend from the
// OpenStreetMap tile server with an identifying User-Agent and cached for a
// day. Browsers that send no Referer (the dashboard's privacy policy) are
// refused by public tile servers; through this route the caregiver's
// browser also never contacts a third party. Only signed-in accounts can
// use it, and only zoom levels the dashboard uses.

var (
	tileHTTP    = &http.Client{Timeout: 8 * time.Second}
	tileBaseURL = "https://tile.openstreetmap.org"
	tileCache   = struct {
		sync.Mutex
		items map[string]tileCacheEntry
	}{items: map[string]tileCacheEntry{}}
)

type tileCacheEntry struct {
	data    []byte
	expires time.Time
}

func handleMapTile(w http.ResponseWriter, r *http.Request, rest []string) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	if len(rest) != 3 {
		writeJSONError(w, http.StatusNotFound, "API route not found")
		return
	}
	z, errZ := strconv.Atoi(rest[0])
	x, errX := strconv.Atoi(rest[1])
	yText := rest[2]
	if len(yText) > 4 && yText[len(yText)-4:] == ".png" {
		yText = yText[:len(yText)-4]
	}
	y, errY := strconv.Atoi(yText)
	if errZ != nil || errX != nil || errY != nil || z < 3 || z > 18 || x < 0 || y < 0 || x >= 1<<z || y >= 1<<z {
		writeJSONError(w, http.StatusBadRequest, "invalid tile")
		return
	}
	key := fmt.Sprintf("%d/%d/%d", z, x, y)
	now := time.Now()
	tileCache.Lock()
	entry, ok := tileCache.items[key]
	tileCache.Unlock()
	if !ok || now.After(entry.expires) {
		request, err := http.NewRequestWithContext(r.Context(), http.MethodGet, tileBaseURL+"/"+key+".png", nil)
		if err != nil {
			writeJSONError(w, http.StatusInternalServerError, "tile request failed")
			return
		}
		request.Header.Set("User-Agent", "mmdb-vision-assistant/1.0 (caregiver dashboard, local deployment)")
		response, err := tileHTTP.Do(request)
		if err != nil {
			writeJSONError(w, http.StatusBadGateway, "map tiles unavailable")
			return
		}
		data, readErr := io.ReadAll(io.LimitReader(response.Body, 512*1024))
		response.Body.Close()
		if readErr != nil || response.StatusCode != http.StatusOK || len(data) < 8 || string(data[1:4]) != "PNG" {
			writeJSONError(w, http.StatusBadGateway, "map tiles unavailable")
			return
		}
		entry = tileCacheEntry{data: data, expires: now.Add(24 * time.Hour)}
		tileCache.Lock()
		if len(tileCache.items) > 2000 {
			for cacheKey, cached := range tileCache.items {
				if now.After(cached.expires) || len(tileCache.items) > 1500 {
					delete(tileCache.items, cacheKey)
				}
			}
		}
		tileCache.items[key] = entry
		tileCache.Unlock()
	}
	w.Header().Set("Content-Type", "image/png")
	w.Header().Set("Cache-Control", "private, max-age=86400")
	w.Header().Set("Content-Length", strconv.Itoa(len(entry.data)))
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(entry.data)
}
