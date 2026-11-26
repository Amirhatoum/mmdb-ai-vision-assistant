package main

import (
	"context"
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

type contextKey string

const userIDContextKey contextKey = "authenticated-user-id"

var errAccessTokenExpired = errors.New("access token expired")

type tokenClaims struct {
	Subject   string          `json:"sub"`
	ExpiresAt json.Number     `json:"exp"`
	NotBefore json.Number     `json:"nbf"`
	Issuer    string          `json:"iss"`
	Audience  json.RawMessage `json:"aud"`
	SessionID string          `json:"sid"`
}

func verifyAccessToken(token string, now time.Time) (string, error) {
	subject, _, err := verifyAccessTokenSession(token, now)
	return subject, err
}

// verifyAccessTokenSession also returns the account session id ("sid") that
// account sign-ins carry; development tokens have none.
func verifyAccessTokenSession(token string, now time.Time) (string, string, error) {
	subject, claims, err := verifyAccessTokenClaims(token, now)
	if err != nil {
		return "", "", err
	}
	if claims.SessionID != "" && !validUUID(claims.SessionID) {
		return "", "", errors.New("invalid session id")
	}
	return subject, claims.SessionID, nil
}

func verifyAccessTokenClaims(token string, now time.Time) (string, tokenClaims, error) {
	var claims tokenClaims
	subject, err := verifyAccessTokenInner(token, now, &claims)
	return subject, claims, err
}

func verifyAccessTokenInner(token string, now time.Time, out *tokenClaims) (string, error) {
	if len(token) == 0 || len(token) > 8192 {
		return "", errors.New("invalid token length")
	}

	secret := os.Getenv("MMDB_JWT_SECRET")
	if len(secret) < 32 {
		return "", errors.New("MMDB_JWT_SECRET must contain at least 32 characters")
	}

	parts := strings.Split(token, ".")
	if len(parts) != 3 {
		return "", errors.New("invalid token format")
	}

	headerBytes, err := base64.RawURLEncoding.DecodeString(parts[0])
	if err != nil {
		return "", errors.New("invalid token header")
	}

	var header struct {
		Algorithm string `json:"alg"`
		Type      string `json:"typ"`
	}
	if err := json.Unmarshal(headerBytes, &header); err != nil ||
		header.Algorithm != "HS256" ||
		(header.Type != "" && header.Type != "JWT") {
		return "", errors.New("unsupported token header")
	}

	signature, err := base64.RawURLEncoding.DecodeString(parts[2])
	if err != nil {
		return "", errors.New("invalid token signature")
	}

	mac := hmac.New(sha256.New, []byte(secret))
	_, _ = mac.Write([]byte(parts[0] + "." + parts[1]))
	if !hmac.Equal(signature, mac.Sum(nil)) {
		return "", errors.New("invalid token signature")
	}

	payload, err := base64.RawURLEncoding.DecodeString(parts[1])
	if err != nil {
		return "", errors.New("invalid token payload")
	}

	decoder := json.NewDecoder(strings.NewReader(string(payload)))
	decoder.UseNumber()
	var claims tokenClaims
	if err := decoder.Decode(&claims); err != nil {
		return "", errors.New("invalid token claims")
	}

	if !validUUID(claims.Subject) {
		return "", errors.New("token subject must be a UUID")
	}

	expiresAt, err := claims.ExpiresAt.Int64()
	if err != nil || expiresAt <= now.Unix() {
		return "", errAccessTokenExpired
	}

	if claims.NotBefore != "" {
		notBefore, err := claims.NotBefore.Int64()
		if err != nil || notBefore > now.Add(30*time.Second).Unix() {
			return "", errors.New("token is not active")
		}
	}

	if issuer := strings.TrimSpace(os.Getenv("MMDB_JWT_ISSUER")); issuer != "" && claims.Issuer != issuer {
		return "", errors.New("invalid token issuer")
	}

	if audience := strings.TrimSpace(os.Getenv("MMDB_JWT_AUDIENCE")); audience != "" && !claimHasAudience(claims.Audience, audience) {
		return "", errors.New("invalid token audience")
	}

	*out = claims
	return claims.Subject, nil
}

func claimHasAudience(raw json.RawMessage, expected string) bool {
	var single string
	if json.Unmarshal(raw, &single) == nil {
		return single == expected
	}

	var multiple []string
	if json.Unmarshal(raw, &multiple) != nil {
		return false
	}
	for _, candidate := range multiple {
		if candidate == expected {
			return true
		}
	}
	return false
}

func validUUID(value string) bool {
	if len(value) != 36 {
		return false
	}
	for index, character := range value {
		if index == 8 || index == 13 || index == 18 || index == 23 {
			if character != '-' {
				return false
			}
			continue
		}
		if !((character >= '0' && character <= '9') ||
			(character >= 'a' && character <= 'f') ||
			(character >= 'A' && character <= 'F')) {
			return false
		}
	}
	return true
}

func requireAuthentication(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		header := strings.TrimSpace(r.Header.Get("Authorization"))
		const prefix = "Bearer "
		token := ""
		cookieAuthenticated := false
		if header != "" {
			if !strings.HasPrefix(header, prefix) {
				writeAuthenticationError(w, "invalid_token", "invalid access token")
				return
			}
			token = strings.TrimSpace(header[len(prefix):])
		} else if cookie, err := r.Cookie(dashboardSessionCookieName); err == nil {
			token = strings.TrimSpace(cookie.Value)
			cookieAuthenticated = true
		}
		if token == "" {
			writeAuthenticationError(w, "authentication_required", "authentication required")
			return
		}
		if cookieAuthenticated && requestChangesState(r.Method) && !requestOriginMatchesHost(r) {
			writeAuthenticationError(w, "invalid_origin", "same-origin request required")
			return
		}

		userID, sessionID, err := verifyAccessTokenSession(token, time.Now())
		role := ""
		if err == nil && sessionID != "" {
			role, err = validateAccountSession(r.Context(), sessionID, userID)
			if err != nil {
				writeAuthenticationError(w, "session_ended", "session has ended; sign in again")
				return
			}
		}
		if err != nil {
			if errors.Is(err, errAccessTokenExpired) {
				writeAuthenticationError(
					w,
					"token_expired",
					"access token expired",
				)
				return
			}
			writeAuthenticationError(
				w,
				"invalid_token",
				"invalid access token",
			)
			return
		}

		ctx := context.WithValue(r.Context(), userIDContextKey, userID)
		if role != "" {
			ctx = context.WithValue(ctx, accountRoleContextKey, role)
			ctx = context.WithValue(ctx, accountSessionCtxKey, sessionID)
		}
		next.ServeHTTP(w, r.WithContext(ctx))
	})
}

func writeAuthenticationError(w http.ResponseWriter, code, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("WWW-Authenticate", "Bearer")
	w.WriteHeader(http.StatusUnauthorized)
	_ = json.NewEncoder(w).Encode(map[string]string{
		"error": message,
		"code":  code,
	})
}

type rateBucket struct {
	windowStarted time.Time
	requests      int
}

type ipRateLimiter struct {
	mu      sync.Mutex
	buckets map[string]rateBucket
	limit   int
	window  time.Duration
}

func newIPRateLimiter(limit int, window time.Duration) *ipRateLimiter {
	return &ipRateLimiter{
		buckets: make(map[string]rateBucket),
		limit:   limit,
		window:  window,
	}
}

func (limiter *ipRateLimiter) allow(key string, now time.Time) bool {
	limiter.mu.Lock()
	defer limiter.mu.Unlock()

	bucket := limiter.buckets[key]
	if bucket.windowStarted.IsZero() || now.Sub(bucket.windowStarted) >= limiter.window {
		bucket = rateBucket{windowStarted: now}
	}
	if bucket.requests >= limiter.limit {
		return false
	}
	bucket.requests++
	limiter.buckets[key] = bucket

	if len(limiter.buckets) > 4096 {
		for candidate, item := range limiter.buckets {
			if now.Sub(item.windowStarted) >= 2*limiter.window {
				delete(limiter.buckets, candidate)
			}
		}
	}
	return true
}

func rateLimit(limiter *ipRateLimiter, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		key := r.RemoteAddr
		if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
			key = host
		}
		if os.Getenv("MMDB_TRUST_PROXY") == "true" {
			forwarded := strings.Split(r.Header.Get("X-Forwarded-For"), ",")[0]
			if candidate := strings.TrimSpace(forwarded); net.ParseIP(candidate) != nil {
				key = candidate
			}
		}
		if !limiter.allow(key, time.Now()) {
			w.Header().Set("Retry-After", strconv.Itoa(int(limiter.window.Seconds())))
			writeJSONError(w, http.StatusTooManyRequests, "request rate limit exceeded")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func requireSecureTransport(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if os.Getenv("MMDB_REQUIRE_HTTPS") != "true" {
			next.ServeHTTP(w, r)
			return
		}

		secure := r.TLS != nil
		if !secure && os.Getenv("MMDB_TRUST_PROXY") == "true" {
			secure = strings.EqualFold(r.Header.Get("X-Forwarded-Proto"), "https")
		}
		if !secure {
			writeJSONError(w, http.StatusUpgradeRequired, "HTTPS is required")
			return
		}
		next.ServeHTTP(w, r)
	})
}

func securityHeaders(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; frame-ancestors 'none'")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("X-Frame-Options", "DENY")
		next.ServeHTTP(w, r)
	})
}

func writeJSONError(w http.ResponseWriter, status int, message string) {
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": message})
}
