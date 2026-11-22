package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

const dashboardSessionTestSecret = "dashboard-session-test-secret-at-least-32-characters"

func configureDashboardSessionTest(t *testing.T) {
	t.Helper()
	t.Setenv("MMDB_DEVELOPMENT_MODE", "true")
	t.Setenv("MMDB_DEV_USER_ID", memoryOwnerOne)
	t.Setenv("MMDB_JWT_SECRET", dashboardSessionTestSecret)
	t.Setenv("MMDB_JWT_ISSUER", "dashboard-test")
	t.Setenv("MMDB_JWT_AUDIENCE", "dashboard-test-client")
}

func localDashboardRequest(method, target string) *http.Request {
	request := httptest.NewRequest(method, target, nil)
	request.Host = "127.0.0.1:5173"
	request.RemoteAddr = "127.0.0.1:41234"
	request.Header.Set("Origin", "http://127.0.0.1:5173")
	return request
}

func TestDevelopmentDashboardSessionIssuesStrictHTTPOnlyCookie(t *testing.T) {
	configureDashboardSessionTest(t)
	response := httptest.NewRecorder()
	handleDevelopmentDashboardSession(
		response,
		localDashboardRequest(http.MethodPost, "/api/v1/auth/development-session"),
	)
	if response.Code != http.StatusOK {
		t.Fatalf("development session failed: %d %s", response.Code, response.Body.String())
	}
	cookies := response.Result().Cookies()
	if len(cookies) != 1 {
		t.Fatalf("expected one session cookie, got %#v", cookies)
	}
	cookie := cookies[0]
	if cookie.Name != dashboardSessionCookieName || !cookie.HttpOnly ||
		cookie.SameSite != http.SameSiteStrictMode || cookie.Path != "/api/v1/" ||
		cookie.Secure || cookie.MaxAge < 300 || strings.TrimSpace(cookie.Value) == "" {
		t.Fatalf("unsafe or incomplete session cookie: %#v", cookie)
	}
	owner, err := verifyAccessToken(cookie.Value, time.Now())
	if err != nil || owner != memoryOwnerOne {
		t.Fatalf("issued cookie is not a valid owner token: owner=%q err=%v", owner, err)
	}

	protected := requireAuthentication(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		ownerID, _ := r.Context().Value(userIDContextKey).(string)
		if ownerID != memoryOwnerOne {
			t.Fatalf("cookie resolved wrong owner: %q", ownerID)
		}
		w.WriteHeader(http.StatusNoContent)
	}))
	request := localDashboardRequest(http.MethodGet, "/api/v1/memories")
	request.AddCookie(cookie)
	authorized := httptest.NewRecorder()
	protected.ServeHTTP(authorized, request)
	if authorized.Code != http.StatusNoContent {
		t.Fatalf("valid session cookie was rejected: %d %s", authorized.Code, authorized.Body.String())
	}
}

func TestDevelopmentDashboardSessionIsExplicitAndSameOriginOnly(t *testing.T) {
	configureDashboardSessionTest(t)

	t.Run("disabled", func(t *testing.T) {
		t.Setenv("MMDB_DEVELOPMENT_MODE", "false")
		response := httptest.NewRecorder()
		handleDevelopmentDashboardSession(
			response,
			localDashboardRequest(http.MethodPost, "/api/v1/auth/development-session"),
		)
		if response.Code != http.StatusNotFound || len(response.Result().Cookies()) != 0 {
			t.Fatalf("disabled development session was exposed: %d", response.Code)
		}
	})

	t.Run("foreign origin", func(t *testing.T) {
		request := localDashboardRequest(http.MethodPost, "/api/v1/auth/development-session")
		request.Header.Set("Origin", "http://example.test")
		response := httptest.NewRecorder()
		handleDevelopmentDashboardSession(response, request)
		if response.Code != http.StatusUnauthorized || len(response.Result().Cookies()) != 0 {
			t.Fatalf("foreign origin obtained a session: %d", response.Code)
		}
	})

	t.Run("non-loopback host", func(t *testing.T) {
		request := localDashboardRequest(http.MethodPost, "/api/v1/auth/development-session")
		request.Host = "example.test"
		request.Header.Set("Origin", "http://example.test")
		response := httptest.NewRecorder()
		handleDevelopmentDashboardSession(response, request)
		if response.Code != http.StatusUnauthorized || len(response.Result().Cookies()) != 0 {
			t.Fatalf("non-loopback host obtained a session: %d", response.Code)
		}
	})
}

func TestCookieAuthenticatedMutationRequiresSameOrigin(t *testing.T) {
	configureDashboardSessionTest(t)
	token, err := signAccessToken(memoryOwnerOne, time.Now().UTC(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	protected := requireAuthentication(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusNoContent)
	}))

	missingOrigin := httptest.NewRequest(http.MethodDelete, "/api/v1/memories/11111111-1111-4111-8111-111111111111", nil)
	missingOrigin.Host = "127.0.0.1:5173"
	missingOrigin.AddCookie(&http.Cookie{Name: dashboardSessionCookieName, Value: token})
	rejected := httptest.NewRecorder()
	protected.ServeHTTP(rejected, missingOrigin)
	if rejected.Code != http.StatusUnauthorized {
		t.Fatalf("cookie mutation without same-origin proof returned %d", rejected.Code)
	}

	sameOrigin := localDashboardRequest(http.MethodDelete, "/api/v1/memories/11111111-1111-4111-8111-111111111111")
	sameOrigin.AddCookie(&http.Cookie{Name: dashboardSessionCookieName, Value: token})
	accepted := httptest.NewRecorder()
	protected.ServeHTTP(accepted, sameOrigin)
	if accepted.Code != http.StatusNoContent {
		t.Fatalf("same-origin cookie mutation returned %d: %s", accepted.Code, accepted.Body.String())
	}
}

func TestDashboardLogoutClearsOnlySameOriginSession(t *testing.T) {
	request := localDashboardRequest(http.MethodPost, "/api/v1/auth/logout")
	response := httptest.NewRecorder()
	handleDashboardLogout(response, request)
	if response.Code != http.StatusOK {
		t.Fatalf("logout failed: %d %s", response.Code, response.Body.String())
	}
	cookies := response.Result().Cookies()
	if len(cookies) != 1 || cookies[0].Name != dashboardSessionCookieName || cookies[0].MaxAge != -1 {
		t.Fatalf("logout did not clear the session cookie: %#v", cookies)
	}
}
