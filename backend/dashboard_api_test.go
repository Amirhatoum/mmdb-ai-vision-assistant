package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

func dashboardRequest(method, target, ownerID string) *http.Request {
	request := httptest.NewRequest(method, target, nil)
	return request.WithContext(context.WithValue(request.Context(), userIDContextKey, ownerID))
}

func TestDashboardMemoriesReturnsOnlyAuthenticatedOwner(t *testing.T) {
	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memories.json"))
	if err != nil {
		t.Fatal(err)
	}
	for _, observation := range []MemoryObservation{
		{OwnerID: memoryOwnerOne, Summary: "Observed keys on a desk.", ObjectLabels: []string{"keys"}, Source: "test"},
		{OwnerID: memoryOwnerTwo, Summary: "Observed a private wallet.", ObjectLabels: []string{"wallet"}, Source: "test"},
	} {
		if _, err := store.Save(context.Background(), observation); err != nil {
			t.Fatal(err)
		}
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })

	response := httptest.NewRecorder()
	dashboardAPIHandler(response, dashboardRequest(http.MethodGet, "/api/v1/memories", memoryOwnerOne))
	if response.Code != http.StatusOK {
		t.Fatalf("unexpected status %d: %s", response.Code, response.Body.String())
	}
	var payload struct {
		Items []MemoryObservation `json:"items"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
		t.Fatal(err)
	}
	if len(payload.Items) != 1 || payload.Items[0].Summary != "Observed keys on a desk." {
		t.Fatalf("dashboard leaked or omitted owner data: %#v", payload.Items)
	}
}

func TestDashboardLiveFrameRequiresExplicitCurrentConsent(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	t.Cleanup(session.close)
	session.updateLatestFrame(RawFrame{Width: 1, Height: 1, Pixels: []byte{10, 20, 30}}, time.Now().UTC())

	withoutConsent := httptest.NewRecorder()
	dashboardAPIHandler(withoutConsent, dashboardRequest(
		http.MethodGet,
		"/api/v1/live/frame?sessionId="+session.sessionID,
		memoryOwnerOne,
	))
	if withoutConsent.Code != http.StatusNotFound {
		t.Fatalf("unconsented live frame returned status %d", withoutConsent.Code)
	}

	session.setLiveViewConsent(true)
	withConsent := httptest.NewRecorder()
	dashboardAPIHandler(withConsent, dashboardRequest(
		http.MethodGet,
		"/api/v1/live/frame?sessionId="+session.sessionID,
		memoryOwnerOne,
	))
	if withConsent.Code != http.StatusOK || withConsent.Header().Get("Content-Type") != "image/jpeg" ||
		len(withConsent.Body.Bytes()) == 0 {
		t.Fatalf("consented frame failed: status=%d type=%q bytes=%d", withConsent.Code,
			withConsent.Header().Get("Content-Type"), len(withConsent.Body.Bytes()))
	}
}

func TestDashboardSnapshotReportsPerSessionPipelineFreshness(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	t.Cleanup(session.close)
	capturedAt := time.Date(2026, 11, 20, 1, 2, 3, 0, time.UTC)
	processedAt := capturedAt.Add(275 * time.Millisecond)
	session.stateMu.Lock()
	session.latestDetections = DetectionResult{ProcessingMS: 190}
	session.latestDetectionAt = capturedAt
	session.latestDetectionProcessedAt = processedAt
	session.stateMu.Unlock()

	snapshot := session.dashboardSnapshot()
	if snapshot.DetectionAt == nil || !snapshot.DetectionAt.Equal(capturedAt) ||
		snapshot.DetectionProcessedAt == nil ||
		!snapshot.DetectionProcessedAt.Equal(processedAt) ||
		snapshot.AIProcessingMS != 190 || snapshot.PipelineLatencyMS != 275 {
		t.Fatalf("unexpected session telemetry: %+v", snapshot)
	}

	session.stateMu.Lock()
	session.latestDetectionProcessedAt = capturedAt.Add(-time.Second)
	session.stateMu.Unlock()
	if latency := session.dashboardSnapshot().PipelineLatencyMS; latency != 0 {
		t.Fatalf("negative clock delta must be clamped, got %d", latency)
	}
}

func TestDashboardSnapshotOmitsUnknownTimestamps(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	t.Cleanup(session.close)

	payload, err := json.Marshal(session.dashboardSnapshot())
	if err != nil {
		t.Fatal(err)
	}
	var decoded map[string]any
	if err := json.Unmarshal(payload, &decoded); err != nil {
		t.Fatal(err)
	}
	for _, field := range []string{"frameCapturedAt", "detectionAt", "detectionProcessedAt"} {
		if _, exists := decoded[field]; exists {
			t.Fatalf("unknown timestamp %q leaked into dashboard JSON: %s", field, payload)
		}
	}
}

func TestDashboardOverallStatusRequiresEveryCoreService(t *testing.T) {
	tests := []struct {
		name         string
		database     string
		memory       string
		conversation string
		ai           map[string]any
		expected     string
	}{
		{
			name: "all ready", database: "ready", memory: "postgres-vector",
			conversation: "postgres", ai: map[string]any{"status": "ok"}, expected: "ok",
		},
		{
			name: "database unavailable", database: "unavailable", memory: "local-text",
			conversation: "local-text", ai: map[string]any{"status": "ok"}, expected: "degraded",
		},
		{
			name: "memory unavailable", database: "disabled", memory: "unavailable",
			conversation: "local-text", ai: map[string]any{"status": "ok"}, expected: "degraded",
		},
		{
			name: "conversation unavailable", database: "ready", memory: "postgres-vector",
			conversation: "unavailable", ai: map[string]any{"status": "ok"}, expected: "degraded",
		},
		{
			name: "AI unavailable", database: "ready", memory: "postgres-vector",
			conversation: "postgres", ai: map[string]any{"status": "unavailable"}, expected: "degraded",
		},
		{
			name: "AI response missing status", database: "ready", memory: "postgres-vector",
			conversation: "postgres", ai: map[string]any{}, expected: "degraded",
		},
	}
	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			actual := dashboardOverallStatus(
				test.database,
				test.memory,
				test.conversation,
				test.ai,
			)
			if actual != test.expected {
				t.Fatalf("expected %q, got %q", test.expected, actual)
			}
		})
	}
}

func TestDashboardPerceptionMetricsAreAuthenticatedAndBounded(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/metrics/perception" {
			t.Fatalf("unexpected metrics path %q", r.URL.Path)
		}
		if r.Header.Get("Authorization") != "Bearer service-secret" {
			t.Fatalf("missing service authentication")
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{
			"requests": 10, "failures": 2, "averageProcessingMs": 41.5,
			"lastProcessingMs": 38, "maximumProcessingMs": 97,
			"recentSampleCount": 10, "p95ProcessingMs": 88,
		})
	}))
	t.Cleanup(server.Close)
	t.Setenv("AI_METRICS_URL", server.URL+"/metrics/perception")
	t.Setenv("AI_SERVICE_TOKEN", "service-secret")

	metrics := requestAIPerceptionMetrics(context.Background())
	if metrics.Status != "ready" || metrics.Requests != 10 || metrics.Failures != 2 ||
		metrics.FailureRate != 0.2 || metrics.AverageProcessingMS != 41.5 ||
		metrics.LastProcessingMS != 38 || metrics.MaximumProcessingMS != 97 ||
		metrics.RecentSampleCount != 10 || metrics.P95ProcessingMS != 88 {
		t.Fatalf("unexpected perception metrics: %+v", metrics)
	}
}

func TestDashboardPerceptionMetricsRejectInvalidCounters(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		writeDashboardJSON(w, http.StatusOK, map[string]any{
			"requests": 1, "failures": 2, "averageProcessingMs": 10,
			"lastProcessingMs": 10, "maximumProcessingMs": 10,
		})
	}))
	t.Cleanup(server.Close)
	t.Setenv("AI_METRICS_URL", server.URL)

	metrics := requestAIPerceptionMetrics(context.Background())
	if metrics.Status != "unavailable" {
		t.Fatalf("invalid counters were accepted: %+v", metrics)
	}
}
