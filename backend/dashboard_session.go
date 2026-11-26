package main

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"net"
	"net/http"
	"net/url"
	"os"
	"strings"
	"time"
)

const dashboardSessionCookieName = "mmdb_dashboard_session"

func registerDashboardSessionRoutes(mux *http.ServeMux) {
	limiter := newIPRateLimiter(12, time.Minute)
	mux.Handle(
		"/api/v1/auth/development-session",
		requireSecureTransport(rateLimit(limiter, http.HandlerFunc(handleDevelopmentDashboardSession))),
	)
	mux.Handle(
		"/api/v1/auth/logout",
		requireSecureTransport(http.HandlerFunc(handleDashboardLogout)),
	)
}

func handleDevelopmentDashboardSession(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	if os.Getenv("MMDB_DEVELOPMENT_MODE") != "true" {
		writeJSONError(w, http.StatusNotFound, "development dashboard session is disabled")
		return
	}
	ownerID := strings.TrimSpace(os.Getenv("MMDB_DEV_USER_ID"))
	if !validUUID(ownerID) {
		writeJSONError(w, http.StatusServiceUnavailable, "development dashboard identity is unavailable")
		return
	}
	if !requestOriginMatchesHost(r) || !loopbackHostname(requestHostname(r)) {
		writeAuthenticationError(w, "invalid_origin", "local same-origin request required")
		return
	}
	now := time.Now().UTC()
	lifetime := time.Duration(integerEnvironment(
		"MMDB_DASHBOARD_SESSION_SECONDS", 28800, 300, 43200,
	)) * time.Second
	token, err := signAccessToken(ownerID, now, lifetime)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "development dashboard session is unavailable")
		return
	}
	http.SetCookie(w, &http.Cookie{
		Name:     dashboardSessionCookieName,
		Value:    token,
		Path:     "/api/v1/",
		MaxAge:   int(lifetime.Seconds()),
		Expires:  now.Add(lifetime),
		HttpOnly: true,
		Secure:   requestIsSecure(r),
		SameSite: http.SameSiteStrictMode,
	})
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"authenticated": true,
		"userId":        ownerID,
		"expiresAt":     now.Add(lifetime),
		"mode":          "local-development",
	})
}

func handleDashboardLogout(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	token := ""
	if header := strings.TrimSpace(r.Header.Get("Authorization")); strings.HasPrefix(header, "Bearer ") {
		token = strings.TrimSpace(header[len("Bearer "):])
	} else if !requestOriginMatchesHost(r) {
		writeAuthenticationError(w, "invalid_origin", "same-origin request required")
		return
	} else if cookie, err := r.Cookie(dashboardSessionCookieName); err == nil {
		token = strings.TrimSpace(cookie.Value)
	}
	if token != "" {
		if userID, sessionID, err := verifyAccessTokenSession(token, time.Now()); err == nil && sessionID != "" {
			_ = accountStoreFactory().RevokeSession(r.Context(), userID, sessionID)
			forgetCachedSessions(userID)
		}
	}
	http.SetCookie(w, &http.Cookie{
		Name:     dashboardSessionCookieName,
		Value:    "",
		Path:     "/api/v1/",
		MaxAge:   -1,
		Expires:  time.Unix(1, 0).UTC(),
		HttpOnly: true,
		Secure:   requestIsSecure(r),
		SameSite: http.SameSiteStrictMode,
	})
	writeDashboardJSON(w, http.StatusOK, map[string]bool{"signedOut": true})
}

func signAccessToken(subject string, now time.Time, lifetime time.Duration) (string, error) {
	return signAccessTokenWithClaims(subject, now, lifetime, nil)
}

func signAccessTokenWithClaims(subject string, now time.Time, lifetime time.Duration, extra map[string]any) (string, error) {
	if !validUUID(subject) || lifetime < 5*time.Minute || lifetime > 12*time.Hour {
		return "", errors.New("invalid session token parameters")
	}
	secret := os.Getenv("MMDB_JWT_SECRET")
	if len(secret) < 32 {
		return "", errors.New("JWT signing is unavailable")
	}
	issuer := strings.TrimSpace(os.Getenv("MMDB_JWT_ISSUER"))
	audience := strings.TrimSpace(os.Getenv("MMDB_JWT_AUDIENCE"))
	header, _ := json.Marshal(map[string]string{"alg": "HS256", "typ": "JWT"})
	claims := map[string]any{
		"sub": subject,
		"iat": now.Unix(),
		"nbf": now.Add(-5 * time.Second).Unix(),
		"exp": now.Add(lifetime).Unix(),
		"iss": issuer,
		"aud": audience,
	}
	for key, value := range extra {
		if _, reserved := claims[key]; !reserved {
			claims[key] = value
		}
	}
	payload, _ := json.Marshal(claims)
	encodedHeader := base64.RawURLEncoding.EncodeToString(header)
	encodedPayload := base64.RawURLEncoding.EncodeToString(payload)
	unsigned := encodedHeader + "." + encodedPayload
	mac := hmac.New(sha256.New, []byte(secret))
	_, _ = mac.Write([]byte(unsigned))
	return unsigned + "." + base64.RawURLEncoding.EncodeToString(mac.Sum(nil)), nil
}

func requestChangesState(method string) bool {
	return method != http.MethodGet && method != http.MethodHead && method != http.MethodOptions
}

func requestIsSecure(r *http.Request) bool {
	if r.TLS != nil {
		return true
	}
	return os.Getenv("MMDB_TRUST_PROXY") == "true" &&
		strings.EqualFold(strings.TrimSpace(r.Header.Get("X-Forwarded-Proto")), "https")
}

func requestOriginMatchesHost(r *http.Request) bool {
	origin := strings.TrimSpace(r.Header.Get("Origin"))
	parsed, err := url.Parse(origin)
	if err != nil || parsed.Scheme == "" || parsed.Host == "" || parsed.User != nil ||
		parsed.Path != "" || parsed.RawQuery != "" || parsed.Fragment != "" {
		return false
	}
	if parsed.Scheme != "http" && parsed.Scheme != "https" {
		return false
	}
	if requestIsSecure(r) != (parsed.Scheme == "https") {
		return false
	}
	return strings.EqualFold(canonicalHost(parsed.Host, parsed.Scheme), canonicalHost(r.Host, parsed.Scheme))
}

func canonicalHost(value, scheme string) string {
	host := strings.TrimSpace(value)
	if parsedHost, parsedPort, err := net.SplitHostPort(host); err == nil {
		if (scheme == "http" && parsedPort == "80") || (scheme == "https" && parsedPort == "443") {
			return strings.ToLower(parsedHost)
		}
		return strings.ToLower(net.JoinHostPort(parsedHost, parsedPort))
	}
	return strings.ToLower(host)
}

func requestHostname(r *http.Request) string {
	host := strings.TrimSpace(r.Host)
	if parsed, _, err := net.SplitHostPort(host); err == nil {
		return parsed
	}
	return strings.Trim(host, "[]")
}

func loopbackHostname(host string) bool {
	if strings.EqualFold(strings.TrimSpace(host), "localhost") {
		return true
	}
	address := net.ParseIP(strings.TrimSpace(host))
	return address != nil && address.IsLoopback()
}
