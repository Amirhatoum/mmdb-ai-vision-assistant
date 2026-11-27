package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"regexp"
	"strings"
	"sync"
	"time"
	"unicode/utf8"

	"golang.org/x/crypto/bcrypt"
)

// Real user and caregiver accounts. Passwords are bcrypt hashes; tokens are
// the existing HS256 access tokens plus a session id ("sid") that is checked
// against account_sessions on every request, so logout, password changes and
// recovery end sessions immediately. Development tokens (no sid) keep working
// only where MMDB_DEVELOPMENT_MODE issues them and are never account logins.

const (
	accountRoleUser      = "user"
	accountRoleCaregiver = "caregiver"
	bcryptCost           = 12
	minimumPasswordRunes = 8
	maximumPasswordBytes = 72 // bcrypt limit
	accountTokenLifetime = 12 * time.Hour
	accountSessionDays   = 30
	inviteLifetime       = 30 * time.Minute
)

var (
	errAccountExists       = errors.New("an account with this email already exists")
	errAccountUnavailable  = errors.New("accounts are unavailable")
	errInvalidCredentials  = errors.New("email or password is incorrect")
	errAccountLocked       = errors.New("too many attempts; try again in 15 minutes")
	errAccountForbidden    = errors.New("not permitted for this account")
	errLinkCodeAttempts    = errors.New("too many wrong codes; wait 15 minutes and try again")
	emailPattern           = regexp.MustCompile(`^[^@\s]{1,64}@[^@\s]+\.[^@\s]+$`)
	recoveryAlphabet       = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	dummyPasswordHash, _   = bcrypt.GenerateFromPassword([]byte("mmdb-timing-equaliser"), bcryptCost)
	accountRoleContextKey  = contextKey("account-role")
	accountSessionCtxKey   = contextKey("account-session")
	accountStoreFactory    = func() accountStore { return &postgresAccountStore{} }
	sessionValidationCache = struct {
		sync.Mutex
		entries map[string]sessionCacheEntry
	}{entries: map[string]sessionCacheEntry{}}
)

type sessionCacheEntry struct {
	role    string
	checked time.Time
}

type Account struct {
	ID                string    `json:"id"`
	Email             string    `json:"email"`
	Role              string    `json:"role"`
	DisplayName       string    `json:"displayName"`
	PreferredLanguage string    `json:"preferredLanguage"`
	CreatedAt         time.Time `json:"createdAt"`
}

type loginRecord struct {
	ID           string
	PasswordHash string
	Role         string
	LockedUntil  *time.Time
}

type accountSession struct {
	ID         string    `json:"id"`
	Client     string    `json:"client"`
	CreatedAt  time.Time `json:"createdAt"`
	LastSeenAt time.Time `json:"lastSeenAt"`
	ExpiresAt  time.Time `json:"expiresAt"`
	Current    bool      `json:"current"`
}

// linkPermissions are chosen by the user; every one is off by default.
type linkPermissions struct {
	ShareLocation bool `json:"shareLocation"` // approximate last-known location
	LiveLocation  bool `json:"liveLocation"`  // precise, updated every 30 s
	SOSAlerts     bool `json:"sosAlerts"`
	AllowCalls    bool `json:"allowCalls"`
	ShareMemories bool `json:"shareMemories"` // saved observations (text)
	SharePhotos   bool `json:"sharePhotos"`   // saved photographs; needs ShareMemories
	ShowActivity  bool `json:"showActivity"`  // online and assistant-active state
	// ShareCamera lets the caregiver ask to watch the live camera; the
	// person still says yes on the phone for every viewing.
	ShareCamera bool `json:"shareCamera"`
}

type caregiverLink struct {
	ID             string  `json:"id"`
	UserID         string  `json:"userId"`
	UserName       string  `json:"userName"`
	UserEmail      string  `json:"userEmail"`
	CaregiverID    *string `json:"caregiverId,omitempty"`
	CaregiverName  *string `json:"caregiverName,omitempty"`
	CaregiverEmail *string `json:"caregiverEmail,omitempty"`
	Status         string  `json:"status"`
	InitiatedBy    string  `json:"initiatedBy"`
	linkPermissions
	CreatedAt       time.Time  `json:"createdAt"`
	ApprovedAt      *time.Time `json:"approvedAt,omitempty"`
	InviteExpiresAt *time.Time `json:"inviteExpiresAt,omitempty"`
}

type sharedLocation struct {
	Latitude   float64   `json:"latitude"`
	Longitude  float64   `json:"longitude"`
	AccuracyM  *float32  `json:"accuracyM,omitempty"`
	RecordedAt time.Time `json:"recordedAt"`
}

type sosAlert struct {
	ID                 string     `json:"id"`
	UserID             string     `json:"userId"`
	UserName           string     `json:"userName"`
	Kind               string     `json:"kind"`
	Status             string     `json:"status"`
	Latitude           *float64   `json:"latitude,omitempty"`
	Longitude          *float64   `json:"longitude,omitempty"`
	CreatedAt          time.Time  `json:"createdAt"`
	AcknowledgedByName *string    `json:"acknowledgedByName,omitempty"`
	AcknowledgedAt     *time.Time `json:"acknowledgedAt,omitempty"`
	ClosedAt           *time.Time `json:"closedAt,omitempty"`
}

// accountStore is implemented by PostgreSQL (account functions in
// db/init/003_accounts.sql, which enforce ownership and links) and by an
// in-memory fake in tests. actor is the verified token subject.
type accountStore interface {
	Create(ctx context.Context, email, hash, role, name, language, recoveryHash string) (string, error)
	LoginLookup(ctx context.Context, email string) (*loginRecord, error)
	LoginResult(ctx context.Context, accountID string, success bool) error
	CreateSession(ctx context.Context, accountID, client string) (string, error)
	CheckSession(ctx context.Context, sessionID, accountID string) (string, error)
	RevokeSession(ctx context.Context, actor, sessionID string) error
	Sessions(ctx context.Context, actor string) ([]accountSession, error)
	Get(ctx context.Context, actor string) (*Account, error)
	Update(ctx context.Context, actor, name, language string) error
	PasswordHash(ctx context.Context, actor string) (string, error)
	SetPassword(ctx context.Context, actor, hash string) error
	SetRecovery(ctx context.Context, actor, recoveryHash string) error
	RecoveryLookup(ctx context.Context, email string) (*loginRecord, error)
	RecoveryReset(ctx context.Context, accountID, hash, recoveryHash string) error
	CreateInvite(ctx context.Context, actor, inviteHash string, lifetime time.Duration) error
	AcceptInvite(ctx context.Context, actor, inviteHash string) (string, error)
	SetLinkPermissions(ctx context.Context, actor, linkID string, permissions linkPermissions) (bool, error)
	RejectLink(ctx context.Context, actor, linkID string) (bool, error)
	CreateCaregiverInvite(ctx context.Context, actor, inviteHash string, lifetime time.Duration) (time.Time, error)
	CancelCaregiverInvite(ctx context.Context, actor string) error
	CaregiverInviteStatus(ctx context.Context, actor string) (*time.Time, error)
	RedeemCaregiverInvite(ctx context.Context, actor, inviteHash string) (string, error)
	// LinkCodeProblem explains a refused code: own_code, wrong_direction,
	// expired, used, already_linked or invalid.
	LinkCodeProblem(ctx context.Context, actor, inviteHash, expected string) (string, error)
	// LinkRequestStatus is pending, active, declined, removed or "" (not
	// a link of this account).
	LinkRequestStatus(ctx context.Context, actor, linkID string) (string, error)
	RevokeLink(ctx context.Context, actor, linkID string) (bool, error)
	Links(ctx context.Context, actor string) ([]caregiverLink, error)
	LinkAllows(ctx context.Context, actor, userID, permission string) (bool, error)
	LinkedCaregivers(ctx context.Context, actor, permission string) ([]string, error)
	ShareLocation(ctx context.Context, actor string, latitude, longitude float64, accuracy *float32) (bool, error)
	StopSharingLocation(ctx context.Context, actor string) error
	UserLocation(ctx context.Context, actor, userID string) (*sharedLocation, error)
	CreateSOS(ctx context.Context, actor, kind string, latitude, longitude *float64) (string, error)
	UpdateSOS(ctx context.Context, actor, alertID, action string) (bool, error)
	SOSAlerts(ctx context.Context, actor string) ([]sosAlert, error)
}

// ------------------------------------------------------------- validation

func normalizeEmail(value string) (string, error) {
	email := strings.ToLower(strings.TrimSpace(value))
	if len(email) > 254 || !emailPattern.MatchString(email) {
		return "", errors.New("enter a valid email address")
	}
	return email, nil
}

func validatePassword(password string) error {
	if utf8.RuneCountInString(password) < minimumPasswordRunes {
		return errors.New("password must have at least 8 characters")
	}
	if len(password) > maximumPasswordBytes {
		return errors.New("password is too long")
	}
	if strings.TrimSpace(password) == "" {
		return errors.New("password must not be blank")
	}
	return nil
}

func validateDisplayName(value string) (string, error) {
	name := strings.TrimSpace(value)
	if utf8.RuneCountInString(name) > 80 {
		return "", errors.New("name is too long")
	}
	for _, character := range name {
		if character < 0x20 || character == 0x7f {
			return "", errors.New("name contains invalid characters")
		}
	}
	return name, nil
}

func validateAccountLanguage(value string) string {
	if strings.TrimSpace(value) == "en" {
		return "en"
	}
	return "ar"
}

func hashSecret(secret string) (string, error) {
	hash, err := bcrypt.GenerateFromPassword([]byte(secret), bcryptCost)
	return string(hash), err
}

func secretMatches(hash, secret string) bool {
	if hash == "" {
		_ = bcrypt.CompareHashAndPassword(dummyPasswordHash, []byte(secret))
		return false
	}
	return bcrypt.CompareHashAndPassword([]byte(hash), []byte(secret)) == nil
}

func randomCode(groups, groupLength int) string {
	raw := make([]byte, groups*groupLength)
	if _, err := rand.Read(raw); err != nil {
		panic("secure random source unavailable")
	}
	var builder strings.Builder
	for index, value := range raw {
		if index > 0 && index%groupLength == 0 {
			builder.WriteByte('-')
		}
		builder.WriteByte(recoveryAlphabet[int(value)%len(recoveryAlphabet)])
	}
	return builder.String()
}

// normalizeCode accepts codes typed with spaces, lowercase or missing dashes.
func normalizeCode(value string) string {
	var builder strings.Builder
	for _, character := range strings.ToUpper(value) {
		if strings.ContainsRune(recoveryAlphabet, character) {
			builder.WriteRune(character)
		}
	}
	return builder.String()
}

func inviteHash(code string) string {
	sum := sha256.Sum256([]byte("mmdb-invite:" + normalizeCode(code)))
	return hex.EncodeToString(sum[:])
}

// ------------------------------------------------------------- tokens

func signAccountToken(accountID, role, sessionID string, now time.Time) (string, error) {
	return signAccessTokenWithClaims(accountID, now, accountTokenLifetime, map[string]any{
		"sid":  sessionID,
		"role": role,
	})
}

// validateAccountSession is called by requireAuthentication for tokens that
// carry a session id. Results are cached for 15 s; failures are not cached.
var validateAccountSession = func(ctx context.Context, sessionID, accountID string) (string, error) {
	key := sessionID + "/" + accountID
	sessionValidationCache.Lock()
	if entry, ok := sessionValidationCache.entries[key]; ok && time.Since(entry.checked) < 15*time.Second {
		sessionValidationCache.Unlock()
		return entry.role, nil
	}
	sessionValidationCache.Unlock()
	role, err := accountStoreFactory().CheckSession(ctx, sessionID, accountID)
	if err != nil {
		return "", err
	}
	if role == "" {
		return "", errors.New("session ended")
	}
	sessionValidationCache.Lock()
	if len(sessionValidationCache.entries) > 4096 {
		sessionValidationCache.entries = map[string]sessionCacheEntry{}
	}
	sessionValidationCache.entries[key] = sessionCacheEntry{role: role, checked: time.Now()}
	sessionValidationCache.Unlock()
	return role, nil
}

func forgetCachedSessions(accountID string) {
	sessionValidationCache.Lock()
	defer sessionValidationCache.Unlock()
	for key := range sessionValidationCache.entries {
		if strings.HasSuffix(key, "/"+accountID) {
			delete(sessionValidationCache.entries, key)
		}
	}
}

func accountRoleFrom(r *http.Request) string {
	role, _ := r.Context().Value(accountRoleContextKey).(string)
	return role
}

func accountSessionFrom(r *http.Request) string {
	session, _ := r.Context().Value(accountSessionCtxKey).(string)
	return session
}

// --------------------------------------------------------------- routes

func registerAccountAuthRoutes(mux *http.ServeMux) {
	limiter := newIPRateLimiter(10, time.Minute)
	for path, handler := range map[string]http.HandlerFunc{
		"/api/v1/auth/signup":  handleAccountSignup,
		"/api/v1/auth/login":   handleAccountLogin,
		"/api/v1/auth/recover": handleAccountRecover,
	} {
		mux.Handle(path, requireSecureTransport(rateLimit(limiter, handler)))
	}
}

type credentialsRequest struct {
	Email        string `json:"email"`
	Password     string `json:"password"`
	Role         string `json:"role"`
	DisplayName  string `json:"displayName"`
	Language     string `json:"language"`
	Client       string `json:"client"`
	RecoveryCode string `json:"recoveryCode"`
	NewPassword  string `json:"newPassword"`
}

func decodeJSONBody(w http.ResponseWriter, r *http.Request, limit int64, target any) bool {
	mediaType := strings.ToLower(strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0]))
	if mediaType != "application/json" {
		writeJSONError(w, http.StatusUnsupportedMediaType, "Content-Type must be application/json")
		return false
	}
	decoder := json.NewDecoder(io.LimitReader(r.Body, limit))
	decoder.DisallowUnknownFields()
	if err := decoder.Decode(target); err != nil {
		writeJSONError(w, http.StatusBadRequest, "invalid request body")
		return false
	}
	return true
}

func clientKind(value string) string {
	if value == "mobile" {
		return "mobile"
	}
	return "dashboard"
}

// Browsers must call the cookie-issuing endpoints from the dashboard's own
// origin; the mobile app sends no Origin header and receives a bearer token.
func accountRequestOriginAllowed(r *http.Request, client string) bool {
	if client == "mobile" && strings.TrimSpace(r.Header.Get("Origin")) == "" {
		return true
	}
	return requestOriginMatchesHost(r)
}

func handleAccountSignup(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	var request credentialsRequest
	if !decodeJSONBody(w, r, 4096, &request) {
		return
	}
	client := clientKind(request.Client)
	if !accountRequestOriginAllowed(r, client) {
		writeAuthenticationError(w, "invalid_origin", "same-origin request required")
		return
	}
	email, err := normalizeEmail(request.Email)
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	if err := validatePassword(request.Password); err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	name, err := validateDisplayName(request.DisplayName)
	if err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	role := request.Role
	if role != accountRoleUser && role != accountRoleCaregiver {
		writeJSONError(w, http.StatusBadRequest, "role must be user or caregiver")
		return
	}
	passwordHash, err := hashSecret(request.Password)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "account could not be created")
		return
	}
	recoveryCode := randomCode(4, 4)
	recoveryHash, err := hashSecret(normalizeCode(recoveryCode))
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "account could not be created")
		return
	}
	store := accountStoreFactory()
	accountID, err := store.Create(r.Context(), email, passwordHash, role, name,
		validateAccountLanguage(request.Language), recoveryHash)
	if errors.Is(err, errAccountExists) {
		writeJSONError(w, http.StatusConflict, err.Error())
		return
	}
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
		return
	}
	issueAccountSession(w, r, store, accountID, role, client, http.StatusCreated, map[string]any{
		"recoveryCode": recoveryCode,
	})
}

func handleAccountLogin(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	var request credentialsRequest
	if !decodeJSONBody(w, r, 4096, &request) {
		return
	}
	client := clientKind(request.Client)
	if !accountRequestOriginAllowed(r, client) {
		writeAuthenticationError(w, "invalid_origin", "same-origin request required")
		return
	}
	email, emailErr := normalizeEmail(request.Email)
	store := accountStoreFactory()
	var record *loginRecord
	var err error
	if emailErr == nil {
		record, err = store.LoginLookup(r.Context(), email)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
			return
		}
	}
	if record != nil && record.LockedUntil != nil && record.LockedUntil.After(time.Now()) {
		writeJSONError(w, http.StatusTooManyRequests, errAccountLocked.Error())
		return
	}
	hash := ""
	if record != nil {
		hash = record.PasswordHash
	}
	if !secretMatches(hash, request.Password) || record == nil {
		if record != nil {
			_ = store.LoginResult(r.Context(), record.ID, false)
		}
		writeJSONError(w, http.StatusUnauthorized, errInvalidCredentials.Error())
		return
	}
	_ = store.LoginResult(r.Context(), record.ID, true)
	issueAccountSession(w, r, store, record.ID, record.Role, client, http.StatusOK, nil)
}

// Password recovery uses the one-time recovery code shown at signup (and
// regenerable while signed in). Without e-mail/SMS infrastructure this is the
// only verified mechanism; there is deliberately no unverified reset.
func handleAccountRecover(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	var request credentialsRequest
	if !decodeJSONBody(w, r, 4096, &request) {
		return
	}
	client := clientKind(request.Client)
	if !accountRequestOriginAllowed(r, client) {
		writeAuthenticationError(w, "invalid_origin", "same-origin request required")
		return
	}
	if err := validatePassword(request.NewPassword); err != nil {
		writeJSONError(w, http.StatusBadRequest, err.Error())
		return
	}
	email, emailErr := normalizeEmail(request.Email)
	store := accountStoreFactory()
	var record *loginRecord
	if emailErr == nil {
		var err error
		record, err = store.RecoveryLookup(r.Context(), email)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
			return
		}
	}
	if record != nil && record.LockedUntil != nil && record.LockedUntil.After(time.Now()) {
		writeJSONError(w, http.StatusTooManyRequests, errAccountLocked.Error())
		return
	}
	code := normalizeCode(request.RecoveryCode)
	hash := ""
	if record != nil {
		hash = record.PasswordHash // RecoveryLookup returns the recovery hash here
	}
	if len(code) != 16 || !secretMatches(hash, code) || record == nil {
		if record != nil {
			_ = store.LoginResult(r.Context(), record.ID, false)
		}
		writeJSONError(w, http.StatusUnauthorized, "email or recovery code is incorrect")
		return
	}
	passwordHash, err := hashSecret(request.NewPassword)
	if err != nil {
		writeJSONError(w, http.StatusInternalServerError, "password could not be reset")
		return
	}
	newCode := randomCode(4, 4)
	newRecoveryHash, err := hashSecret(normalizeCode(newCode))
	if err != nil || store.RecoveryReset(r.Context(), record.ID, passwordHash, newRecoveryHash) != nil {
		writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
		return
	}
	forgetCachedSessions(record.ID)
	issueAccountSession(w, r, store, record.ID, record.Role, client, http.StatusOK, map[string]any{
		"recoveryCode": newCode,
	})
}

func issueAccountSession(
	w http.ResponseWriter, r *http.Request, store accountStore,
	accountID, role, client string, status int, extra map[string]any,
) {
	sessionID, err := store.CreateSession(r.Context(), accountID, client)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
		return
	}
	now := time.Now().UTC()
	token, err := signAccountToken(accountID, role, sessionID, now)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "sign-in is unavailable")
		return
	}
	response := map[string]any{
		"authenticated": true,
		"userId":        accountID,
		"role":          role,
		"expiresAt":     now.Add(accountTokenLifetime),
	}
	for key, value := range extra {
		response[key] = value
	}
	if client == "mobile" {
		response["accessToken"] = token
	} else {
		setDashboardSessionCookie(w, r, token, accountTokenLifetime, now)
	}
	writeDashboardJSON(w, status, response)
}

func setDashboardSessionCookie(w http.ResponseWriter, r *http.Request, token string, lifetime time.Duration, now time.Time) {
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
}

// handleAccountAPI serves /api/v1/account/... for authenticated accounts.
func handleAccountAPI(w http.ResponseWriter, r *http.Request, actor, path string) {
	role := accountRoleFrom(r)
	if role == "" {
		writeJSONError(w, http.StatusForbidden, "sign in with an MMDB account to use this feature")
		return
	}
	store := accountStoreFactory()
	ctx := r.Context()
	parts := strings.Split(strings.Trim(strings.TrimPrefix(path, "/api/v1/account"), "/"), "/")
	if len(parts) == 1 && parts[0] == "" {
		parts = nil
	}
	fail := func(err error) {
		if errors.Is(err, errAccountForbidden) {
			writeJSONError(w, http.StatusForbidden, err.Error())
			return
		}
		if errors.Is(err, errLinkCodeAttempts) {
			writeJSONError(w, http.StatusTooManyRequests, err.Error())
			return
		}
		writeJSONError(w, http.StatusServiceUnavailable, errAccountUnavailable.Error())
	}
	requireRole := func(expected string) bool {
		if role != expected {
			writeJSONError(w, http.StatusForbidden, errAccountForbidden.Error())
			return false
		}
		return true
	}

	switch {
	case len(parts) == 0:
		if !methodAllowed(w, r, http.MethodGet, http.MethodPatch) {
			return
		}
		if r.Method == http.MethodPatch {
			var request struct {
				DisplayName string `json:"displayName"`
				Language    string `json:"language"`
			}
			if !decodeJSONBody(w, r, 2048, &request) {
				return
			}
			name, err := validateDisplayName(request.DisplayName)
			if err != nil {
				writeJSONError(w, http.StatusBadRequest, err.Error())
				return
			}
			if err := store.Update(ctx, actor, name, validateAccountLanguage(request.Language)); err != nil {
				fail(err)
				return
			}
		}
		account, err := store.Get(ctx, actor)
		if err != nil || account == nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"account": account})

	case len(parts) == 1 && parts[0] == "refresh":
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		token, err := signAccountToken(actor, role, accountSessionFrom(r), time.Now().UTC())
		if err != nil {
			fail(err)
			return
		}
		response := map[string]any{"expiresAt": time.Now().UTC().Add(accountTokenLifetime)}
		if strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
			response["accessToken"] = token
		} else {
			setDashboardSessionCookie(w, r, token, accountTokenLifetime, time.Now().UTC())
		}
		writeDashboardJSON(w, http.StatusOK, response)

	case len(parts) == 1 && parts[0] == "password":
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		var request struct {
			CurrentPassword string `json:"currentPassword"`
			NewPassword     string `json:"newPassword"`
		}
		if !decodeJSONBody(w, r, 2048, &request) {
			return
		}
		if err := validatePassword(request.NewPassword); err != nil {
			writeJSONError(w, http.StatusBadRequest, err.Error())
			return
		}
		current, err := store.PasswordHash(ctx, actor)
		if err != nil {
			fail(err)
			return
		}
		if !secretMatches(current, request.CurrentPassword) {
			writeJSONError(w, http.StatusUnauthorized, "current password is incorrect")
			return
		}
		hash, err := hashSecret(request.NewPassword)
		if err != nil || store.SetPassword(ctx, actor, hash) != nil {
			fail(err)
			return
		}
		forgetCachedSessions(actor)
		client := "dashboard"
		if strings.HasPrefix(r.Header.Get("Authorization"), "Bearer ") {
			client = "mobile"
		}
		issueAccountSession(w, r, store, actor, role, client, http.StatusOK, map[string]any{"otherSessionsEnded": true})

	case len(parts) == 1 && parts[0] == "recovery-code":
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		var request struct {
			Password string `json:"password"`
		}
		if !decodeJSONBody(w, r, 1024, &request) {
			return
		}
		current, err := store.PasswordHash(ctx, actor)
		if err != nil {
			fail(err)
			return
		}
		if !secretMatches(current, request.Password) {
			writeJSONError(w, http.StatusUnauthorized, "password is incorrect")
			return
		}
		code := randomCode(4, 4)
		hash, err := hashSecret(normalizeCode(code))
		if err != nil || store.SetRecovery(ctx, actor, hash) != nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]string{"recoveryCode": code})

	case len(parts) >= 1 && parts[0] == "sessions":
		if len(parts) == 1 {
			if !methodAllowed(w, r, http.MethodGet) {
				return
			}
			sessions, err := store.Sessions(ctx, actor)
			if err != nil {
				fail(err)
				return
			}
			for index := range sessions {
				sessions[index].Current = sessions[index].ID == accountSessionFrom(r)
			}
			writeDashboardJSON(w, http.StatusOK, map[string]any{"sessions": sessions})
			return
		}
		if len(parts) != 2 || !validUUID(parts[1]) || !methodAllowed(w, r, http.MethodDelete) {
			if len(parts) != 2 || !validUUID(parts[1]) {
				writeJSONError(w, http.StatusNotFound, "session not found")
			}
			return
		}
		if err := store.RevokeSession(ctx, actor, parts[1]); err != nil {
			fail(err)
			return
		}
		forgetCachedSessions(actor)
		writeDashboardJSON(w, http.StatusOK, map[string]bool{"revoked": true})

	case len(parts) >= 1 && parts[0] == "links":
		handleAccountLinks(w, r, store, actor, role, parts[1:], fail, requireRole)

	case len(parts) == 1 && parts[0] == "location":
		if !requireRole(accountRoleUser) || !methodAllowed(w, r, http.MethodPost, http.MethodDelete) {
			return
		}
		if r.Method == http.MethodDelete {
			if err := store.StopSharingLocation(ctx, actor); err != nil {
				fail(err)
				return
			}
			writeDashboardJSON(w, http.StatusOK, map[string]bool{"sharing": false})
			return
		}
		var request struct {
			Latitude  float64  `json:"latitude"`
			Longitude float64  `json:"longitude"`
			AccuracyM *float32 `json:"accuracyM"`
		}
		if !decodeJSONBody(w, r, 1024, &request) {
			return
		}
		if !validCoordinate(request.Latitude, request.Longitude) ||
			(request.AccuracyM != nil && (*request.AccuracyM < 0 || *request.AccuracyM > 100000)) {
			writeJSONError(w, http.StatusBadRequest, "invalid location")
			return
		}
		stored, err := store.ShareLocation(ctx, actor, request.Latitude, request.Longitude, request.AccuracyM)
		if err != nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]bool{"sharing": stored})

	case len(parts) >= 1 && parts[0] == "presence":
		handleAccountPresence(w, r, store, actor, role, fail)

	case len(parts) >= 1 && parts[0] == "sos":
		handleAccountSOS(w, r, store, actor, role, parts[1:], fail, requireRole)

	case len(parts) >= 1 && parts[0] == "caregiver":
		if !requireRole(accountRoleCaregiver) {
			return
		}
		handleCaregiverOverview(w, r, store, actor, parts[1:], fail)

	case len(parts) >= 1 && parts[0] == "map":
		handleMapTile(w, r, parts[1:])

	case len(parts) >= 1 && parts[0] == "camera":
		handleUserCamera(w, r, store, actor, role, parts[1:], fail)

	case len(parts) >= 1 && parts[0] == "calls":
		handleAccountCalls(w, r, store, actor, role, parts[1:], fail)

	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}

func validCoordinate(latitude, longitude float64) bool {
	return latitude >= -90 && latitude <= 90 && longitude >= -180 && longitude <= 180 &&
		!(latitude == 0 && longitude == 0)
}

func handleAccountLinks(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, role string,
	parts []string, fail func(error), requireRole func(string) bool,
) {
	ctx := r.Context()
	switch {
	case len(parts) == 0:
		if !methodAllowed(w, r, http.MethodGet) {
			return
		}
		links, err := store.Links(ctx, actor)
		if err != nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"links": links})
	case len(parts) == 1 && parts[0] == "invite":
		if !requireRole(accountRoleUser) || !methodAllowed(w, r, http.MethodPost) {
			return
		}
		code := randomCode(2, 4)
		if err := store.CreateInvite(ctx, actor, inviteHash(code), inviteLifetime); err != nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusCreated, map[string]any{
			"code":      code,
			"expiresAt": time.Now().UTC().Add(inviteLifetime),
		})
	case len(parts) == 1 && parts[0] == "accept":
		if !requireRole(accountRoleCaregiver) || !methodAllowed(w, r, http.MethodPost) {
			return
		}
		var request struct {
			Code string `json:"code"`
		}
		if !decodeJSONBody(w, r, 512, &request) {
			return
		}
		if len(normalizeCode(request.Code)) != 8 {
			writeJSONError(w, http.StatusBadRequest, "invitation code must have 8 characters")
			return
		}
		linkID, err := store.AcceptInvite(ctx, actor, inviteHash(request.Code))
		if err != nil {
			fail(err)
			return
		}
		if linkID == "" {
			writeLinkCodeProblem(ctx, w, store, actor, request.Code, "user")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"linkId": linkID, "status": "pending"})
	case len(parts) == 1 && parts[0] == "caregiver-code":
		// A caregiver's own code that the user enters on the phone.
		if !requireRole(accountRoleCaregiver) ||
			!methodAllowed(w, r, http.MethodGet, http.MethodPost, http.MethodDelete) {
			return
		}
		switch r.Method {
		case http.MethodGet:
			expires, err := store.CaregiverInviteStatus(ctx, actor)
			if err != nil {
				fail(err)
				return
			}
			writeDashboardJSON(w, http.StatusOK, map[string]any{"active": expires != nil, "expiresAt": expires})
		case http.MethodDelete:
			if err := store.CancelCaregiverInvite(ctx, actor); err != nil {
				fail(err)
				return
			}
			writeDashboardJSON(w, http.StatusOK, map[string]any{"active": false})
		default:
			code := randomCode(2, 4)
			expires, err := store.CreateCaregiverInvite(ctx, actor, inviteHash(code), inviteLifetime)
			if err != nil {
				fail(err)
				return
			}
			writeDashboardJSON(w, http.StatusCreated, map[string]any{"code": code, "expiresAt": expires})
		}
	case len(parts) == 1 && parts[0] == "redeem":
		// The user enters a caregiver's code. The link is pending until the
		// user approves it and chooses permissions.
		if !requireRole(accountRoleUser) || !methodAllowed(w, r, http.MethodPost) {
			return
		}
		var request struct {
			Code string `json:"code"`
		}
		if !decodeJSONBody(w, r, 512, &request) {
			return
		}
		if len(normalizeCode(request.Code)) != 8 {
			writeJSONError(w, http.StatusBadRequest, "invitation code must have 8 characters")
			return
		}
		linkID, err := store.RedeemCaregiverInvite(ctx, actor, inviteHash(request.Code))
		if err != nil {
			fail(err)
			return
		}
		if linkID == "" {
			writeLinkCodeProblem(ctx, w, store, actor, request.Code, "caregiver")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"linkId": linkID, "status": "pending"})
	case len(parts) == 2 && validUUID(parts[0]) && parts[1] == "status":
		// Lets the caregiver's dashboard follow a request it sent: pending,
		// active, declined or removed.
		if !methodAllowed(w, r, http.MethodGet) {
			return
		}
		status, err := store.LinkRequestStatus(ctx, actor, parts[0])
		if err != nil {
			fail(err)
			return
		}
		if status == "" {
			writeJSONError(w, http.StatusNotFound, "request not found")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"linkId": parts[0], "status": status})
	case len(parts) == 2 && validUUID(parts[0]) && parts[1] == "reject":
		if !requireRole(accountRoleUser) || !methodAllowed(w, r, http.MethodPost) {
			return
		}
		ok, err := store.RejectLink(ctx, actor, parts[0])
		if err != nil {
			fail(err)
			return
		}
		if !ok {
			writeJSONError(w, http.StatusNotFound, "request not found")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"status": "rejected"})
	case len(parts) == 2 && validUUID(parts[0]) && (parts[1] == "approve" || parts[1] == "permissions"):
		if !requireRole(accountRoleUser) || !methodAllowed(w, r, http.MethodPost, http.MethodPut) {
			return
		}
		var request linkPermissions
		if !decodeJSONBody(w, r, 1024, &request) {
			return
		}
		if !request.ShareMemories {
			request.SharePhotos = false
		}
		ok, err := store.SetLinkPermissions(ctx, actor, parts[0], request)
		if err != nil {
			fail(err)
			return
		}
		if !ok {
			writeJSONError(w, http.StatusNotFound, "link not found")
			return
		}
		if !request.AllowCalls {
			endCallsBetween(actor, parts[0])
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"status": "active", "permissions": request})
	case len(parts) == 1 && validUUID(parts[0]):
		if !methodAllowed(w, r, http.MethodDelete) {
			return
		}
		ok, err := store.RevokeLink(ctx, actor, parts[0])
		if err != nil {
			fail(err)
			return
		}
		if !ok {
			writeJSONError(w, http.StatusNotFound, "link not found")
			return
		}
		endCallsBetween(actor, parts[0])
		writeDashboardJSON(w, http.StatusOK, map[string]any{"status": "revoked"})
	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}

func handleAccountSOS(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, role string,
	parts []string, fail func(error), requireRole func(string) bool,
) {
	ctx := r.Context()
	switch {
	case len(parts) == 0:
		if !methodAllowed(w, r, http.MethodGet, http.MethodPost) {
			return
		}
		if r.Method == http.MethodPost {
			if !requireRole(accountRoleUser) {
				return
			}
			var request struct {
				Kind      string   `json:"kind"`
				Latitude  *float64 `json:"latitude"`
				Longitude *float64 `json:"longitude"`
			}
			if !decodeJSONBody(w, r, 1024, &request) {
				return
			}
			if request.Kind != "manual" && request.Kind != "fall" {
				writeJSONError(w, http.StatusBadRequest, "kind must be manual or fall")
				return
			}
			if (request.Latitude == nil) != (request.Longitude == nil) ||
				(request.Latitude != nil && !validCoordinate(*request.Latitude, *request.Longitude)) {
				writeJSONError(w, http.StatusBadRequest, "invalid location")
				return
			}
			alertID, err := store.CreateSOS(ctx, actor, request.Kind, request.Latitude, request.Longitude)
			if err != nil {
				fail(err)
				return
			}
			caregivers, _ := store.LinkedCaregivers(ctx, actor, "sos")
			writeDashboardJSON(w, http.StatusCreated, map[string]any{
				"id": alertID, "status": "open", "caregiversNotified": len(caregivers),
			})
			return
		}
		alerts, err := store.SOSAlerts(ctx, actor)
		if err != nil {
			fail(err)
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"alerts": alerts})
	case len(parts) == 2 && validUUID(parts[0]):
		action := parts[1]
		if action != "cancel" && action != "acknowledge" && action != "resolve" {
			writeJSONError(w, http.StatusNotFound, "API route not found")
			return
		}
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		if (action == "cancel" && !requireRole(accountRoleUser)) ||
			(action == "acknowledge" && !requireRole(accountRoleCaregiver)) {
			return
		}
		ok, err := store.UpdateSOS(ctx, actor, parts[0], action)
		if err != nil {
			fail(err)
			return
		}
		if !ok {
			writeJSONError(w, http.StatusNotFound, "alert not found or already closed")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]bool{"updated": true})
	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}
