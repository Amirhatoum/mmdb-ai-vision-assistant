package main

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestRemoteServiceErrorIncludesBoundedDetail(t *testing.T) {
	response := &http.Response{
		StatusCode: http.StatusServiceUnavailable,
		Body: io.NopCloser(strings.NewReader(
			`{"detail":"Object detection model unavailable: weights missing"}`,
		)),
	}

	err := remoteServiceError(response, "Python AI")
	if err == nil || !strings.Contains(err.Error(), "weights missing") {
		t.Fatalf("expected actionable upstream detail, got %v", err)
	}
}

func TestRemoteServiceErrorDoesNotEchoNonJSONBody(t *testing.T) {
	response := &http.Response{
		StatusCode: http.StatusServiceUnavailable,
		Body:       io.NopCloser(strings.NewReader("internal stack trace")),
	}

	err := remoteServiceError(response, "Python AI")
	if strings.Contains(err.Error(), "stack trace") {
		t.Fatalf("unexpected raw upstream body in error: %v", err)
	}
}
