package main

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/url"
	"os"
	"strconv"
	"strings"
	"time"
)

type dashboardSystemResponse struct {
	Status         string                     `json:"status"`
	Database       string                     `json:"database"`
	Memory         string                     `json:"memory"`
	Conversation   string                     `json:"conversation"`
	AI             map[string]any             `json:"ai"`
	Perception     dashboardPerceptionMetrics `json:"perception"`
	ActiveSessions int                        `json:"activeSessions"`
	CheckedAt      time.Time                  `json:"checkedAt"`
	// Gemini usage today against the guard's limits (vlm_usage.go).
	VisionLanguageModel map[string]any `json:"visionLanguageModel"`
}

type dashboardPerceptionMetrics struct {
	Status              string  `json:"status"`
	Requests            int64   `json:"requests"`
	Failures            int64   `json:"failures"`
	FailureRate         float64 `json:"failureRate"`
	AverageProcessingMS float64 `json:"averageProcessingMs"`
	LastProcessingMS    int64   `json:"lastProcessingMs"`
	MaximumProcessingMS int64   `json:"maximumProcessingMs"`
	RecentSampleCount   int64   `json:"recentSampleCount"`
	P95ProcessingMS     int64   `json:"p95ProcessingMs"`
}

func registerDashboardRoutes(mux *http.ServeMux) {
	limiter := newIPRateLimiter(240, time.Minute)
	handler := http.HandlerFunc(dashboardAPIHandler)
	mux.Handle(
		"/api/v1/",
		requireSecureTransport(rateLimit(limiter, requireAuthentication(handler))),
	)
}

func dashboardAPIHandler(w http.ResponseWriter, r *http.Request) {
	ownerID, _ := r.Context().Value(userIDContextKey).(string)
	if !validUUID(ownerID) {
		writeAuthenticationError(w, "invalid_identity", "authenticated user is unavailable")
		return
	}
	path := strings.TrimSuffix(r.URL.Path, "/")
	switch {
	case path == "/api/v1/auth/session":
		handleDashboardSession(w, r, ownerID)
	case path == "/api/v1/account" || strings.HasPrefix(path, "/api/v1/account/"):
		handleAccountAPI(w, r, ownerID, path)
	case path == "/api/v1/system":
		handleDashboardSystem(w, r)
	case path == "/api/v1/live/sessions":
		handleDashboardLiveSessions(w, r, ownerID)
	case path == "/api/v1/live/frame":
		handleDashboardLiveFrame(w, r, ownerID)
	case path == "/api/v1/memories":
		handleDashboardMemories(w, r, ownerID)
	case strings.HasPrefix(path, "/api/v1/memories/"):
		remainder := strings.TrimPrefix(path, "/api/v1/memories/")
		if strings.HasSuffix(remainder, "/media") {
			handleDashboardMemoryMedia(w, r, ownerID, strings.TrimSuffix(remainder, "/media"))
		} else if strings.HasSuffix(remainder, "/location") {
			handleDashboardMemoryLocation(w, r, ownerID, strings.TrimSuffix(remainder, "/location"))
		} else {
			handleDashboardMemory(w, r, ownerID, remainder)
		}
	case path == "/api/v1/conversations":
		handleDashboardConversations(w, r, ownerID)
	case path == "/api/v1/export":
		handleDashboardExport(w, r, ownerID)
	case path == "/api/v1/settings":
		handleDashboardSettings(w, r)
	case path == "/api/v1/speech":
		handleSpeechSynthesis(w, r, ownerID)
	case path == "/api/v1/voices":
		handleNaturalVoices(w, r)
	case path == "/api/v1/profile":
		handleAssistantProfile(w, r, ownerID)
	case path == "/api/v1/transcriptions":
		handleSpeechTranscription(w, r)
	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}

func writeDashboardJSON(w http.ResponseWriter, status int, value any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(value)
}

func methodAllowed(w http.ResponseWriter, r *http.Request, methods ...string) bool {
	for _, method := range methods {
		if r.Method == method {
			return true
		}
	}
	w.Header().Set("Allow", strings.Join(methods, ", "))
	writeJSONError(w, http.StatusMethodNotAllowed, "method not allowed")
	return false
}

func handleDashboardSession(w http.ResponseWriter, r *http.Request, ownerID string) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	role := accountRoleFrom(r)
	mode := "account"
	if role == "" {
		mode = "local-development"
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"authenticated": true,
		"userId":        ownerID,
		"role":          role,
		"mode":          mode,
		"expiresIn":     "determined by access token",
	})
}

func requestAIHealth(ctx context.Context) map[string]any {
	result := map[string]any{"status": "unavailable"}
	endpoint := strings.TrimSpace(os.Getenv("AI_HEALTH_URL"))
	if endpoint == "" {
		endpoint = "http://127.0.0.1:8000/health"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return result
	}
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout: 3 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(req)
	if err != nil {
		return result
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result
	}
	decoder := json.NewDecoder(io.LimitReader(response.Body, 64*1024))
	if decoder.Decode(&result) != nil {
		return map[string]any{"status": "invalid-response"}
	}
	return result
}

func requestAIPerceptionMetrics(ctx context.Context) dashboardPerceptionMetrics {
	result := dashboardPerceptionMetrics{Status: "unavailable"}
	endpoint := strings.TrimSpace(os.Getenv("AI_METRICS_URL"))
	if endpoint == "" {
		healthEndpoint := strings.TrimSpace(os.Getenv("AI_HEALTH_URL"))
		if healthEndpoint == "" {
			healthEndpoint = "http://127.0.0.1:8000/health"
		}
		parsed, err := url.Parse(healthEndpoint)
		if err != nil || parsed.Scheme == "" || parsed.Host == "" {
			return result
		}
		parsed.Path = "/metrics/perception"
		parsed.RawPath = ""
		parsed.RawQuery = ""
		parsed.Fragment = ""
		endpoint = parsed.String()
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return result
	}
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout: 3 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(req)
	if err != nil {
		return result
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result
	}
	var payload struct {
		Requests            int64   `json:"requests"`
		Failures            int64   `json:"failures"`
		AverageProcessingMS float64 `json:"averageProcessingMs"`
		LastProcessingMS    int64   `json:"lastProcessingMs"`
		MaximumProcessingMS int64   `json:"maximumProcessingMs"`
		RecentSampleCount   int64   `json:"recentSampleCount"`
		P95ProcessingMS     int64   `json:"p95ProcessingMs"`
	}
	decoder := json.NewDecoder(io.LimitReader(response.Body, 16*1024))
	if decoder.Decode(&payload) != nil ||
		payload.Requests < 0 || payload.Failures < 0 ||
		payload.Failures > payload.Requests ||
		payload.AverageProcessingMS < 0 || payload.AverageProcessingMS > 3_600_000 ||
		payload.LastProcessingMS < 0 || payload.LastProcessingMS > 3_600_000 ||
		payload.MaximumProcessingMS < 0 || payload.MaximumProcessingMS > 3_600_000 ||
		payload.RecentSampleCount < 0 || payload.RecentSampleCount > 128 ||
		payload.RecentSampleCount > payload.Requests ||
		payload.P95ProcessingMS < 0 || payload.P95ProcessingMS > 3_600_000 ||
		(payload.RecentSampleCount == 0 && payload.P95ProcessingMS != 0) ||
		(payload.Requests == 0 && (payload.AverageProcessingMS != 0 ||
			payload.LastProcessingMS != 0 || payload.MaximumProcessingMS != 0 ||
			payload.RecentSampleCount != 0 || payload.P95ProcessingMS != 0)) ||
		payload.AverageProcessingMS > float64(payload.MaximumProcessingMS) ||
		payload.LastProcessingMS > payload.MaximumProcessingMS ||
		payload.P95ProcessingMS > payload.MaximumProcessingMS {
		return result
	}
	failureRate := float64(0)
	if payload.Requests > 0 {
		failureRate = float64(payload.Failures) / float64(payload.Requests)
	}
	return dashboardPerceptionMetrics{
		Status:              "ready",
		Requests:            payload.Requests,
		Failures:            payload.Failures,
		FailureRate:         failureRate,
		AverageProcessingMS: payload.AverageProcessingMS,
		LastProcessingMS:    payload.LastProcessingMS,
		MaximumProcessingMS: payload.MaximumProcessingMS,
		RecentSampleCount:   payload.RecentSampleCount,
		P95ProcessingMS:     payload.P95ProcessingMS,
	}
}

func dashboardOverallStatus(
	database string,
	memory string,
	conversation string,
	ai map[string]any,
) string {
	if database == "unavailable" || memory == "unavailable" || conversation == "unavailable" {
		return "degraded"
	}
	aiStatus, ok := ai["status"].(string)
	if !ok || aiStatus != "ok" {
		return "degraded"
	}
	return "ok"
}

func handleDashboardSystem(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 4*time.Second)
	defer cancel()
	database := databaseStatus(ctx)
	memory := memoryStoreStatus()
	conversation := conversationStoreStatus()
	aiResult := make(chan map[string]any, 1)
	perceptionResult := make(chan dashboardPerceptionMetrics, 1)
	go func() { aiResult <- requestAIHealth(ctx) }()
	go func() { perceptionResult <- requestAIPerceptionMetrics(ctx) }()
	ai := <-aiResult
	perception := <-perceptionResult
	writeDashboardJSON(w, http.StatusOK, dashboardSystemResponse{
		Status:              dashboardOverallStatus(database, memory, conversation, ai),
		Database:            database,
		Memory:              memory,
		Conversation:        conversation,
		AI:                  ai,
		Perception:          perception,
		ActiveSessions:      activeVisionSessionCount(),
		CheckedAt:           time.Now().UTC(),
		VisionLanguageModel: vlmUsageState.snapshot(time.Now()),
	})
}

func handleDashboardLiveSessions(w http.ResponseWriter, r *http.Request, ownerID string) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	sessions := activeVisionSessions(ownerID)
	items := make([]dashboardLiveSession, 0, len(sessions))
	for _, session := range sessions {
		items = append(items, session.dashboardSnapshot())
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{"items": items})
}

func handleDashboardLiveFrame(w http.ResponseWriter, r *http.Request, ownerID string) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	requestedID := strings.TrimSpace(r.URL.Query().Get("sessionId"))
	for _, session := range activeVisionSessions(ownerID) {
		if requestedID != "" && requestedID != session.sessionID {
			continue
		}
		frame, capturedAt, ok := session.consentedFrame()
		if !ok {
			continue
		}
		data, err := encodeSelectedFrame(session.viewerSafeFrame(frame, time.Now().UTC()))
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "live frame encoding failed")
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		w.Header().Set("X-MMDB-Captured-At", capturedAt.Format(time.RFC3339Nano))
		w.Header().Set("Content-Length", strconv.Itoa(len(data)))
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
		return
	}
	writeJSONError(w, http.StatusNotFound, "no recent consented live frame is available")
}

func paginationValues(query url.Values) (int, int) {
	limit, _ := strconv.Atoi(query.Get("limit"))
	offset, _ := strconv.Atoi(query.Get("offset"))
	if limit < 1 || limit > 100 {
		limit = 50
	}
	if offset < 0 || offset > 10000 {
		offset = 0
	}
	return limit, offset
}

func publicMemory(item MemoryObservation) map[string]any {
	result := map[string]any{
		"id": item.ID, "createdAt": item.CreatedAt, "expiresAt": item.ExpiresAt,
		"summary": item.Summary, "objectLabels": item.ObjectLabels,
		"extractedText": item.ExtractedText, "sceneDescription": item.SceneDescription,
		"source": item.Source, "embeddingModel": item.EmbeddingModel,
		"locationStatus":   item.LocationStatus,
		"mediaAvailable":   item.MediaStorageKey != "",
		"redactionVersion": item.RedactionVersion,
	}
	if arabic := arabicMemorySummary(item.Summary); arabic != "" {
		result["summaryAr"] = arabic
	}
	if item.MediaStorageKey != "" {
		result["mediaPath"] = "/api/v1/memories/" + item.ID + "/media"
	}
	if item.LocationStatus == "available" && item.Latitude != nil &&
		item.Longitude != nil && item.LocationAcquiredAt != nil {
		result["latitude"] = *item.Latitude
		result["longitude"] = *item.Longitude
		result["locationAcquiredAt"] = item.LocationAcquiredAt.UTC()
		if item.AccuracyMeters != nil {
			result["accuracyMeters"] = *item.AccuracyMeters
		}
	}
	return result
}

func handleDashboardMemories(w http.ResponseWriter, r *http.Request, ownerID string) {
	if activeMemoryStore == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "visual memory is unavailable")
		return
	}
	switch r.Method {
	case http.MethodGet:
		limit, offset := paginationValues(r.URL.Query())
		query := cleanAssistantText(r.URL.Query().Get("q"), 500)
		ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
		defer cancel()
		if query == "" {
			items, err := activeMemoryStore.List(ctx, ownerID, limit, offset)
			if err != nil {
				writeJSONError(w, http.StatusServiceUnavailable, "memory listing failed")
				return
			}
			public := make([]map[string]any, 0, len(items))
			for _, item := range items {
				public = append(public, publicMemory(item))
			}
			writeDashboardJSON(w, http.StatusOK, map[string]any{
				"mode": "recent", "items": public, "limit": limit, "offset": offset,
			})
			return
		}
		var vector []float64
		model := ""
		if memoryEmbeddingsEnabled() {
			embedding, err := requestMemoryEmbedding(ctx, expandMemoryQuery(query), "query")
			if err == nil {
				vector, model = embedding.Values, embedding.Model
			}
		}
		result, err := activeMemoryStore.Search(ctx, ownerID, query, vector, model, limit)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "memory search failed")
			return
		}
		items := make([]map[string]any, 0, len(result.Items))
		for _, match := range result.Items {
			item := publicMemory(match.Observation)
			item["score"] = match.Score
			items = append(items, item)
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{
			"mode": result.Mode, "items": items, "query": query,
		})
	case http.MethodDelete:
		if r.URL.Query().Get("confirm") != "true" {
			writeJSONError(w, http.StatusBadRequest, "confirm=true is required to delete all memories")
			return
		}
		deleted, err := activeMemoryStore.DeleteAll(r.Context(), ownerID)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "memory deletion failed")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"deleted": deleted})
	default:
		methodAllowed(w, r, http.MethodGet, http.MethodDelete)
	}
}

func handleDashboardMemory(w http.ResponseWriter, r *http.Request, ownerID, memoryID string) {
	if !methodAllowed(w, r, http.MethodDelete) {
		return
	}
	if activeMemoryStore == nil || !validUUID(memoryID) {
		writeJSONError(w, http.StatusNotFound, "memory not found")
		return
	}
	deleted, err := activeMemoryStore.Delete(r.Context(), ownerID, memoryID)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "memory deletion failed")
		return
	}
	if !deleted {
		writeJSONError(w, http.StatusNotFound, "memory not found")
		return
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func handleDashboardMemoryLocation(w http.ResponseWriter, r *http.Request, ownerID, memoryID string) {
	if !methodAllowed(w, r, http.MethodDelete) {
		return
	}
	if activeMemoryStore == nil || !validUUID(memoryID) {
		writeJSONError(w, http.StatusNotFound, "saved memory location not found")
		return
	}
	deleted, err := activeMemoryStore.DeleteLocation(r.Context(), ownerID, memoryID)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "memory location deletion failed")
		return
	}
	if !deleted {
		writeJSONError(w, http.StatusNotFound, "saved memory location not found")
		return
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{"deleted": true})
}

func handleDashboardMemoryMedia(w http.ResponseWriter, r *http.Request, ownerID, memoryID string) {
	if !methodAllowed(w, r, http.MethodGet, http.MethodDelete) {
		return
	}
	if activeMemoryStore == nil || !validUUID(memoryID) {
		writeJSONError(w, http.StatusNotFound, "protected memory image not found")
		return
	}
	if r.Method == http.MethodDelete {
		deleted, err := activeMemoryStore.DeleteMedia(r.Context(), ownerID, memoryID)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "protected memory image deletion failed")
			return
		}
		if !deleted {
			writeJSONError(w, http.StatusNotFound, "protected memory image not found")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"deleted": true})
		return
	}
	item, found, err := activeMemoryStore.Get(r.Context(), ownerID, memoryID)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "protected memory image is unavailable")
		return
	}
	if !found || item.MediaStorageKey == "" || item.MediaContentType != "image/jpeg" ||
		item.FaceRedactedAt.IsZero() || item.RedactionVersion == "" {
		writeJSONError(w, http.StatusNotFound, "protected memory image not found")
		return
	}
	data, err := readProtectedMedia(item.MediaStorageKey)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "protected memory image is unavailable")
		return
	}
	variant := strings.TrimSpace(r.URL.Query().Get("variant"))
	if variant != "" && variant != "thumbnail" {
		writeJSONError(w, http.StatusBadRequest, "unsupported protected image variant")
		return
	}
	if variant == "thumbnail" {
		data, err = protectedMediaThumbnail(data)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "protected memory thumbnail is unavailable")
			return
		}
		w.Header().Set("X-MMDB-Media-Variant", "thumbnail")
	} else {
		w.Header().Set("X-MMDB-Media-Variant", "full")
	}
	w.Header().Set("Content-Type", "image/jpeg")
	w.Header().Set("Cache-Control", "private, no-store")
	w.Header().Set("Content-Length", strconv.Itoa(len(data)))
	w.Header().Set("X-MMDB-Privacy-Version", item.RedactionVersion)
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write(data)
}

func handleDashboardConversations(w http.ResponseWriter, r *http.Request, ownerID string) {
	if activeConversationStore == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "conversation history is unavailable")
		return
	}
	switch r.Method {
	case http.MethodGet:
		limit, offset := paginationValues(r.URL.Query())
		items, err := activeConversationStore.List(r.Context(), ownerID, limit, offset)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "conversation listing failed")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{
			"items": items, "limit": limit, "offset": offset,
		})
	case http.MethodDelete:
		if r.URL.Query().Get("confirm") != "true" {
			writeJSONError(w, http.StatusBadRequest, "confirm=true is required to delete all conversations")
			return
		}
		deleted, err := activeConversationStore.DeleteAll(r.Context(), ownerID)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "conversation deletion failed")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"deleted": deleted})
	default:
		methodAllowed(w, r, http.MethodGet, http.MethodDelete)
	}
}

func handleDashboardExport(w http.ResponseWriter, r *http.Request, ownerID string) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	if activeMemoryStore == nil || activeConversationStore == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "export storage is unavailable")
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 15*time.Second)
	defer cancel()
	memories, memoryErr := activeMemoryStore.List(ctx, ownerID, 100, 0)
	conversations, conversationErr := activeConversationStore.List(ctx, ownerID, 100, 0)
	if memoryErr != nil || conversationErr != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "export generation failed")
		return
	}
	publicMemories := make([]map[string]any, 0, len(memories))
	for _, item := range memories {
		publicMemories = append(publicMemories, publicMemory(item))
	}
	w.Header().Set("Content-Disposition", `attachment; filename="mmdb-vision-export.json"`)
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"version": 1, "exportedAt": time.Now().UTC(),
		"memories": publicMemories, "conversations": conversations,
		"notice": "This export contains observation metadata and conversation text. Raw camera images are not included.",
	})
}

func environmentBool(name string) bool {
	value, err := strconv.ParseBool(strings.TrimSpace(os.Getenv(name)))
	return err == nil && value
}

func handleDashboardSettings(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"memoryRetentionDays":           integerEnvironment("MMDB_MEMORY_RETENTION_DAYS", 30, 1, 365),
		"embeddingsEnabled":             memoryEmbeddingsEnabled(),
		"embeddingProvider":             memoryEmbeddingProvider(),
		"cloudQuestionsEnabled":         cloudQuestionsEnabled(),
		"sceneAnalysisEnabled":          environmentBool("MMDB_SCENE_ANALYSIS_ENABLED"),
		"liveViewRequiresMobileConsent": true,
		"rawCameraImagesPersisted":      false,
		"protectedImagesEnabled":        protectedMemoryMediaEnabled(),
		"naturalVoiceEnabled":           elevenLabsEnabled(),
	})
}
