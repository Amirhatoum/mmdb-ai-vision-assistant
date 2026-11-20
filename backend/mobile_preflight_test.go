package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
)

func TestMobilePreflightReportsCompatibleProtocols(t *testing.T) {
	request := httptest.NewRequest(http.MethodGet, "/api/v1/mobile/preflight", nil)
	response := httptest.NewRecorder()

	mobilePreflightHandler(response, request)

	if response.Code != http.StatusOK {
		t.Fatalf("expected HTTP 200, got %d", response.Code)
	}
	if response.Header().Get("Cache-Control") != "no-store" {
		t.Fatalf("expected no-store cache policy")
	}
	var body mobilePreflightResponse
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode preflight response: %v", err)
	}
	if body.Status != "ready" ||
		body.Service != "mmdb-backend" ||
		body.SignalingProtocol != mobileProtocolVersion ||
		body.DataChannelProtocol != mobileProtocolVersion {
		t.Fatalf("unexpected preflight response: %+v", body)
	}
}

func TestMobilePreflightRejectsUnsupportedMethods(t *testing.T) {
	request := httptest.NewRequest(http.MethodPost, "/api/v1/mobile/preflight", nil)
	response := httptest.NewRecorder()

	mobilePreflightHandler(response, request)

	if response.Code != http.StatusMethodNotAllowed {
		t.Fatalf("expected HTTP 405, got %d", response.Code)
	}
	if response.Header().Get("Allow") != http.MethodGet {
		t.Fatalf("expected Allow: GET")
	}
}
