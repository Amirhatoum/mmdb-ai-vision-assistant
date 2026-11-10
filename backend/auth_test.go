package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"fmt"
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
	if _, err := verifyAccessToken(token, now); err == nil {
		t.Fatal("expected an expired token to be rejected")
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
