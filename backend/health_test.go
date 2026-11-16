package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestHealthReportsDatabaseDisabledAndUnavailableMemoryHonestly(t *testing.T) {
	t.Setenv("DATABASE_URL", "")
	t.Setenv("PGHOST", "")
	databasePool = nil

	request := httptest.NewRequest(http.MethodGet, "/health", nil)
	response := httptest.NewRecorder()
	healthHandler(response, request)

	if response.Code != http.StatusOK {
		t.Fatalf("expected HTTP 200, got %d", response.Code)
	}
	var body HealthResponse
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode health response: %v", err)
	}
	if body.Status != "ok" || body.Database != "disabled" || body.Memory != "unavailable" {
		t.Fatalf("unexpected health response: %+v", body)
	}
}

func TestHealthReportsConfiguredUnavailableDatabaseAsDegraded(t *testing.T) {
	t.Setenv("DATABASE_URL", "postgres://127.0.0.1:1/mmdb")
	t.Setenv("PGHOST", "")
	databasePool = nil

	request := httptest.NewRequest(http.MethodGet, "/health", nil)
	response := httptest.NewRecorder()
	healthHandler(response, request)

	var body HealthResponse
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode health response: %v", err)
	}
	if body.Status != "degraded" || body.Database != "unavailable" {
		t.Fatalf("unexpected health response: %+v", body)
	}
}

func TestListenAddressDefaultsAndAllowsIsolatedDevelopmentPort(t *testing.T) {
	t.Setenv("MMDB_LISTEN_ADDR", "")
	if actual := listenAddress(); actual != ":8080" {
		t.Fatalf("expected default :8080, got %q", actual)
	}
	t.Setenv("MMDB_LISTEN_ADDR", "127.0.0.1:8081")
	if actual := listenAddress(); actual != "127.0.0.1:8081" {
		t.Fatalf("unexpected configured address %q", actual)
	}
}
