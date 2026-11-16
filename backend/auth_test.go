package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func signedTestToken(secret, subject string, expires int64) string {
	header := base64.RawURLEncoding.EncodeToString([]byte(`{"alg":"HS256","typ":"JWT"}`))
	payload := base64.RawURLEncoding.EncodeToString([]byte(fmt.Sprintf(
		`{"sub":%q,"exp":%d,"iss":"test","aud":"mmdb-mobile"}`,
		subject,
		expires,
	)))
	mac := hmac.New(sha256.New, []byte(secret))
	_, _ = mac.Write([]byte(header + "." + payload))
	return header + "." + payload + "." + base64.RawURLEncoding.EncodeToString(mac.Sum(nil))
}

func TestVerifyAccessToken(t *testing.T) {
	secret := "test-secret-that-is-at-least-32-characters-long"
	t.Setenv("MMDB_JWT_SECRET", secret)
	t.Setenv("MMDB_JWT_ISSUER", "test")
	t.Setenv("MMDB_JWT_AUDIENCE", "mmdb-mobile")
	now := time.Unix(2_000_000_000, 0)
	subject := "123e4567-e89b-12d3-a456-426614174000"

	actual, err := verifyAccessToken(signedTestToken(secret, subject, now.Add(time.Hour).Unix()), now)
	if err != nil {
		t.Fatalf("expected a valid token: %v", err)
	}
	if actual != subject {
		t.Fatalf("expected subject %q, got %q", subject, actual)
	}
}

func TestVerifyAccessTokenRejectsExpiredToken(t *testing.T) {
	secret := "test-secret-that-is-at-least-32-characters-long"
	t.Setenv("MMDB_JWT_SECRET", secret)
	now := time.Unix(2_000_000_000, 0)
	token := signedTestToken(
		secret,
		"123e4567-e89b-12d3-a456-426614174000",
		now.Add(-time.Minute).Unix(),
	)
	if _, err := verifyAccessToken(token, now); !errors.Is(err, errAccessTokenExpired) {
		t.Fatalf("expected an expired-token error, got %v", err)
	}
}

func TestRequireAuthentication(t *testing.T) {
	secret := "test-secret-that-is-at-least-32-characters-long"
	t.Setenv("MMDB_JWT_SECRET", secret)
	t.Setenv("MMDB_JWT_ISSUER", "test")
	t.Setenv("MMDB_JWT_AUDIENCE", "mmdb-mobile")
	subject := "123e4567-e89b-12d3-a456-426614174000"

	handler := requireAuthentication(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if actual, _ := r.Context().Value(userIDContextKey).(string); actual != subject {
			t.Fatalf("expected authenticated subject %q, got %q", subject, actual)
		}
		w.WriteHeader(http.StatusNoContent)
	}))

	t.Run("valid bearer token reaches protected handler", func(t *testing.T) {
		request := httptest.NewRequest(http.MethodPost, "/webrtc/offer", nil)
		request.Header.Set(
			"Authorization",
			"Bearer "+signedTestToken(secret, subject, time.Now().Add(time.Hour).Unix()),
		)
		response := httptest.NewRecorder()

		handler.ServeHTTP(response, request)

		if response.Code != http.StatusNoContent {
			t.Fatalf("expected HTTP 204, got %d: %s", response.Code, response.Body.String())
		}
	})

	t.Run("missing bearer token is rejected", func(t *testing.T) {
		request := httptest.NewRequest(http.MethodPost, "/webrtc/offer", nil)
		response := httptest.NewRecorder()

		handler.ServeHTTP(response, request)

		assertAuthenticationError(t, response, "authentication_required")
	})

	t.Run("expired bearer token is rejected distinctly", func(t *testing.T) {
		request := httptest.NewRequest(http.MethodPost, "/webrtc/offer", nil)
		request.Header.Set(
			"Authorization",
			"Bearer "+signedTestToken(secret, subject, time.Now().Add(-time.Minute).Unix()),
		)
		response := httptest.NewRecorder()

		handler.ServeHTTP(response, request)

		assertAuthenticationError(t, response, "token_expired")
	})
}

func assertAuthenticationError(t *testing.T, response *httptest.ResponseRecorder, expectedCode string) {
	t.Helper()
	if response.Code != http.StatusUnauthorized {
		t.Fatalf("expected HTTP 401, got %d", response.Code)
	}
	if response.Header().Get("WWW-Authenticate") != "Bearer" {
		t.Fatal("expected a Bearer authentication challenge")
	}
	var body map[string]string
	if err := json.Unmarshal(response.Body.Bytes(), &body); err != nil {
		t.Fatalf("decode authentication response: %v", err)
	}
	if body["code"] != expectedCode {
		t.Fatalf("expected code %q, got %q", expectedCode, body["code"])
	}
}

func TestIPRateLimiter(t *testing.T) {
	limiter := newIPRateLimiter(2, time.Minute)
	now := time.Unix(2_000_000_000, 0)
	if !limiter.allow("client", now) || !limiter.allow("client", now) {
		t.Fatal("expected the first two requests to pass")
	}
	if limiter.allow("client", now) {
		t.Fatal("expected the third request to be rate limited")
	}
	if !limiter.allow("client", now.Add(time.Minute)) {
		t.Fatal("expected a request in a new window to pass")
	}
}
