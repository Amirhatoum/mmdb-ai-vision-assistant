package main

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

// fakeAccountStore mirrors the ownership and link rules enforced by the SQL
// functions (covered separately by db/tests/accounts_test.sql).
type fakeAccountStore struct {
	mu        sync.Mutex
	accounts  map[string]*fakeAccount
	sessions  map[string]*fakeSession
	links     map[string]*caregiverLink
	invites   map[string]string // hash -> link id
	carerCode map[string]string // hash -> caregiver id
	used      map[string]string // hash of a redeemed code -> its owner
	locations map[string]sharedLocation
	alerts    map[string]*sosAlert
}

type fakeAccount struct {
	Account
	hash, recovery string
	failed         int
	locked         *time.Time
}

type fakeSession struct {
	account string
	revoked bool
}

func newFakeAccountStore() *fakeAccountStore {
	return &fakeAccountStore{
		accounts: map[string]*fakeAccount{}, sessions: map[string]*fakeSession{},
		links: map[string]*caregiverLink{}, invites: map[string]string{}, carerCode: map[string]string{},
		locations: map[string]sharedLocation{}, alerts: map[string]*sosAlert{},
	}
}

func (f *fakeAccountStore) Create(_ context.Context, email, hash, role, name, language, recovery string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, account := range f.accounts {
		if account.Email == email {
			return "", errAccountExists
		}
	}
	id := randomUUID()
	f.accounts[id] = &fakeAccount{Account: Account{ID: id, Email: email, Role: role, DisplayName: name,
		PreferredLanguage: language, CreatedAt: time.Now()}, hash: hash, recovery: recovery}
	return id, nil
}

func (f *fakeAccountStore) byEmail(email string) *fakeAccount {
	for _, account := range f.accounts {
		if account.Email == email {
			return account
		}
	}
	return nil
}

func (f *fakeAccountStore) LoginLookup(_ context.Context, email string) (*loginRecord, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if account := f.byEmail(email); account != nil {
		return &loginRecord{ID: account.ID, PasswordHash: account.hash, Role: account.Role, LockedUntil: account.locked}, nil
	}
	return nil, nil
}

func (f *fakeAccountStore) RecoveryLookup(_ context.Context, email string) (*loginRecord, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if account := f.byEmail(email); account != nil {
		return &loginRecord{ID: account.ID, PasswordHash: account.recovery, Role: account.Role, LockedUntil: account.locked}, nil
	}
	return nil, nil
}

func (f *fakeAccountStore) LoginResult(_ context.Context, id string, success bool) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	account := f.accounts[id]
	if success {
		account.failed, account.locked = 0, nil
		return nil
	}
	account.failed++
	if account.failed >= 5 {
		until := time.Now().Add(15 * time.Minute)
		account.locked, account.failed = &until, 0
	}
	return nil
}

func (f *fakeAccountStore) CreateSession(_ context.Context, id, _ string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	sid := randomUUID()
	f.sessions[sid] = &fakeSession{account: id}
	return sid, nil
}

func (f *fakeAccountStore) CheckSession(_ context.Context, sid, id string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	session := f.sessions[sid]
	if session == nil || session.revoked || session.account != id {
		return "", nil
	}
	return f.accounts[id].Role, nil
}

func (f *fakeAccountStore) RevokeSession(_ context.Context, actor, sid string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if session := f.sessions[sid]; session != nil && session.account == actor {
		session.revoked = true
	}
	return nil
}

func (f *fakeAccountStore) Sessions(_ context.Context, actor string) ([]accountSession, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	list := []accountSession{}
	for id, session := range f.sessions {
		if session.account == actor && !session.revoked {
			list = append(list, accountSession{ID: id})
		}
	}
	return list, nil
}

func (f *fakeAccountStore) Get(_ context.Context, actor string) (*Account, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if account := f.accounts[actor]; account != nil {
		copy := account.Account
		return &copy, nil
	}
	return nil, nil
}

func (f *fakeAccountStore) Update(_ context.Context, actor, name, language string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.accounts[actor].DisplayName, f.accounts[actor].PreferredLanguage = name, language
	return nil
}

func (f *fakeAccountStore) PasswordHash(_ context.Context, actor string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.accounts[actor].hash, nil
}

func (f *fakeAccountStore) revokeAll(actor string) {
	for _, session := range f.sessions {
		if session.account == actor {
			session.revoked = true
		}
	}
}

func (f *fakeAccountStore) SetPassword(_ context.Context, actor, hash string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.accounts[actor].hash = hash
	f.revokeAll(actor)
	return nil
}

func (f *fakeAccountStore) SetRecovery(_ context.Context, actor, hash string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.accounts[actor].recovery = hash
	return nil
}

func (f *fakeAccountStore) RecoveryReset(_ context.Context, id, hash, recovery string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.accounts[id].hash, f.accounts[id].recovery = hash, recovery
	f.revokeAll(id)
	return nil
}

func (f *fakeAccountStore) CreateInvite(_ context.Context, actor, hash string, _ time.Duration) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.accounts[actor].Role != accountRoleUser {
		return errAccountForbidden
	}
	id := randomUUID()
	f.links[id] = &caregiverLink{ID: id, UserID: actor, UserName: f.accounts[actor].DisplayName, Status: "invited"}
	f.invites[hash] = id
	return nil
}

func (f *fakeAccountStore) AcceptInvite(_ context.Context, actor, hash string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.accounts[actor].Role != accountRoleCaregiver {
		return "", errAccountForbidden
	}
	id, ok := f.invites[hash]
	if !ok {
		return "", nil
	}
	delete(f.invites, hash)
	if f.used == nil {
		f.used = map[string]string{}
	}
	f.used[hash] = f.links[id].UserID
	caregiver := actor
	name := f.accounts[actor].DisplayName
	f.links[id].CaregiverID, f.links[id].CaregiverName, f.links[id].Status = &caregiver, &name, "pending"
	return id, nil
}

func (f *fakeAccountStore) SetLinkPermissions(_ context.Context, actor, id string, p linkPermissions) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	link := f.links[id]
	if link == nil || link.UserID != actor || (link.Status != "pending" && link.Status != "active") {
		return false, nil
	}
	link.Status, link.linkPermissions = "active", p
	if !p.ShareLocation && !p.LiveLocation {
		delete(f.locations, actor)
	}
	return true, nil
}

func (f *fakeAccountStore) RejectLink(_ context.Context, actor, id string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	link := f.links[id]
	if link == nil || link.UserID != actor || link.Status != "pending" {
		return false, nil
	}
	link.Status = "revoked"
	return true, nil
}

func (f *fakeAccountStore) CreateCaregiverInvite(_ context.Context, actor, hash string, lifetime time.Duration) (time.Time, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.accounts[actor].Role != accountRoleCaregiver {
		return time.Time{}, errAccountForbidden
	}
	for key, owner := range f.carerCode {
		if owner == actor {
			delete(f.carerCode, key)
		}
	}
	f.carerCode[hash] = actor
	return time.Now().Add(lifetime), nil
}

func (f *fakeAccountStore) CancelCaregiverInvite(_ context.Context, actor string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	for key, owner := range f.carerCode {
		if owner == actor {
			delete(f.carerCode, key)
		}
	}
	return nil
}

func (f *fakeAccountStore) CaregiverInviteStatus(_ context.Context, actor string) (*time.Time, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, owner := range f.carerCode {
		if owner == actor {
			expires := time.Now().Add(time.Minute)
			return &expires, nil
		}
	}
	return nil, nil
}

func (f *fakeAccountStore) LinkCodeProblem(_ context.Context, actor, hash, expected string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if id, ok := f.invites[hash]; ok {
		if f.links[id].UserID == actor {
			return "own_code", nil
		}
		if expected != "user" {
			return "wrong_direction", nil
		}
		return "invalid", nil
	}
	if carer, ok := f.carerCode[hash]; ok {
		if carer == actor {
			return "own_code", nil
		}
		if expected != "caregiver" {
			return "wrong_direction", nil
		}
		return "invalid", nil
	}
	if owner, ok := f.used[hash]; ok {
		if owner == actor {
			return "own_code", nil
		}
		return "used", nil
	}
	return "invalid", nil
}

func (f *fakeAccountStore) LinkRequestStatus(_ context.Context, actor, id string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	link := f.links[id]
	if link == nil || (link.UserID != actor && (link.CaregiverID == nil || *link.CaregiverID != actor)) {
		return "", nil
	}
	if link.Status == "revoked" {
		if link.ApprovedAt == nil {
			return "declined", nil
		}
		return "removed", nil
	}
	return link.Status, nil
}

func (f *fakeAccountStore) RedeemCaregiverInvite(_ context.Context, actor, hash string) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.accounts[actor].Role != accountRoleUser {
		return "", errAccountForbidden
	}
	carer, ok := f.carerCode[hash]
	if !ok {
		return "", nil
	}
	delete(f.carerCode, hash)
	if f.used == nil {
		f.used = map[string]string{}
	}
	f.used[hash] = carer
	id := randomUUID()
	name := f.accounts[carer].DisplayName
	email := f.accounts[carer].Email
	f.links[id] = &caregiverLink{
		ID: id, UserID: actor, UserName: f.accounts[actor].DisplayName, CaregiverID: &carer,
		CaregiverName: &name, CaregiverEmail: &email, Status: "pending", InitiatedBy: "caregiver",
	}
	return id, nil
}

func (f *fakeAccountStore) RevokeLink(_ context.Context, actor, id string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	link := f.links[id]
	if link == nil || link.Status == "revoked" ||
		(link.UserID != actor && (link.CaregiverID == nil || *link.CaregiverID != actor)) {
		return false, nil
	}
	link.Status = "revoked"
	delete(f.locations, link.UserID)
	return true, nil
}

func (f *fakeAccountStore) Links(_ context.Context, actor string) ([]caregiverLink, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	list := []caregiverLink{}
	for _, link := range f.links {
		if link.Status != "revoked" && (link.UserID == actor || (link.CaregiverID != nil && *link.CaregiverID == actor)) {
			list = append(list, *link)
		}
	}
	return list, nil
}

func (f *fakeAccountStore) allows(user, caregiver, permission string) bool {
	for _, link := range f.links {
		if link.UserID == user && link.CaregiverID != nil && *link.CaregiverID == caregiver && link.Status == "active" &&
			(permission == "view" ||
				(permission == "location" && (link.ShareLocation || link.LiveLocation)) ||
				(permission == "live_location" && link.LiveLocation) ||
				(permission == "call" && link.AllowCalls) ||
				(permission == "sos" && link.SOSAlerts) ||
				(permission == "memories" && link.ShareMemories) ||
				(permission == "photos" && link.ShareMemories && link.SharePhotos) ||
				(permission == "activity" && link.ShowActivity) ||
				(permission == "camera" && link.ShareCamera)) {
			return true
		}
	}
	return false
}

func (f *fakeAccountStore) LinkAllows(_ context.Context, actor, user, permission string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.allows(user, actor, permission), nil
}

func (f *fakeAccountStore) LinkedCaregivers(_ context.Context, actor, permission string) ([]string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	ids := []string{}
	for _, link := range f.links {
		if link.UserID == actor && link.CaregiverID != nil && f.allows(actor, *link.CaregiverID, permission) {
			ids = append(ids, *link.CaregiverID)
		}
	}
	return ids, nil
}

func (f *fakeAccountStore) ShareLocation(_ context.Context, actor string, lat, lon float64, accuracy *float32) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, link := range f.links {
		if link.UserID == actor && link.Status == "active" && link.ShareLocation {
			f.locations[actor] = sharedLocation{Latitude: lat, Longitude: lon, AccuracyM: accuracy, RecordedAt: time.Now()}
			return true, nil
		}
	}
	delete(f.locations, actor)
	return false, nil
}

func (f *fakeAccountStore) StopSharingLocation(_ context.Context, actor string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.locations, actor)
	return nil
}

func (f *fakeAccountStore) UserLocation(_ context.Context, actor, user string) (*sharedLocation, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if location, ok := f.locations[user]; ok && f.allows(user, actor, "location") {
		return &location, nil
	}
	return nil, nil
}

func (f *fakeAccountStore) CreateSOS(_ context.Context, actor, kind string, lat, lon *float64) (string, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.accounts[actor].Role != accountRoleUser {
		return "", errAccountForbidden
	}
	id := randomUUID()
	f.alerts[id] = &sosAlert{ID: id, UserID: actor, Kind: kind, Status: "open", Latitude: lat, Longitude: lon, CreatedAt: time.Now()}
	return id, nil
}

func (f *fakeAccountStore) UpdateSOS(_ context.Context, actor, id, action string) (bool, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	alert := f.alerts[id]
	if alert == nil {
		return false, nil
	}
	switch action {
	case "cancel":
		if alert.UserID != actor || alert.Status == "cancelled" || alert.Status == "resolved" {
			return false, nil
		}
		alert.Status = "cancelled"
	case "acknowledge":
		if alert.Status != "open" || !f.allows(alert.UserID, actor, "sos") {
			return false, nil
		}
		alert.Status = "acknowledged"
	case "resolve":
		if alert.UserID != actor && !f.allows(alert.UserID, actor, "sos") {
			return false, nil
		}
		alert.Status = "resolved"
	}
	return true, nil
}

func (f *fakeAccountStore) SOSAlerts(_ context.Context, actor string) ([]sosAlert, error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	list := []sosAlert{}
	for _, alert := range f.alerts {
		if alert.UserID == actor || f.allows(alert.UserID, actor, "sos") {
			list = append(list, *alert)
		}
	}
	return list, nil
}

// ------------------------------------------------------------------ helpers

type accountTestServer struct {
	t     *testing.T
	store *fakeAccountStore
	mux   *http.ServeMux
}

func newAccountTestServer(t *testing.T) *accountTestServer {
	t.Setenv("MMDB_JWT_SECRET", strings.Repeat("s", 40))
	store := newFakeAccountStore()
	previous := accountStoreFactory
	accountStoreFactory = func() accountStore { return store }
	t.Cleanup(func() { accountStoreFactory = previous })
	sessionValidationCache.Lock()
	sessionValidationCache.entries = map[string]sessionCacheEntry{}
	sessionValidationCache.Unlock()
	mux := http.NewServeMux()
	registerDashboardSessionRoutes(mux)
	registerAccountAuthRoutes(mux)
	registerDashboardRoutes(mux)
	return &accountTestServer{t: t, store: store, mux: mux}
}

func (s *accountTestServer) call(method, path, token string, body any) (int, map[string]any) {
	s.t.Helper()
	var reader *bytes.Reader
	if body != nil {
		encoded, _ := json.Marshal(body)
		reader = bytes.NewReader(encoded)
	} else {
		reader = bytes.NewReader(nil)
	}
	request := httptest.NewRequest(method, path, reader)
	request.RemoteAddr = randomUUID()[:8] + ":1" // separate rate-limit bucket per call
	if body != nil {
		request.Header.Set("Content-Type", "application/json")
	}
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	recorder := httptest.NewRecorder()
	s.mux.ServeHTTP(recorder, request)
	result := map[string]any{}
	_ = json.Unmarshal(recorder.Body.Bytes(), &result)
	return recorder.Code, result
}

func (s *accountTestServer) signup(email, role, name string) (token, id, recovery string) {
	s.t.Helper()
	status, body := s.call(http.MethodPost, "/api/v1/auth/signup", "", map[string]string{
		"email": email, "password": "correct horse 1", "role": role, "displayName": name,
		"language": "ar", "client": "mobile",
	})
	if status != http.StatusCreated {
		s.t.Fatalf("signup %s: %d %v", email, status, body)
	}
	return body["accessToken"].(string), body["userId"].(string), body["recoveryCode"].(string)
}

// ------------------------------------------------------------------- tests

func TestAccountSignupLoginLogoutAndPasswordChange(t *testing.T) {
	server := newAccountTestServer(t)
	token, _, recovery := server.signup("Rana@Example.com", "user", "Rana")
	if len(normalizeCode(recovery)) != 16 {
		t.Fatalf("recovery code %q", recovery)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/signup", "", map[string]string{
		"email": "rana@example.com", "password": "another pass", "role": "user", "client": "mobile",
	}); status != http.StatusConflict {
		t.Fatalf("duplicate signup: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/signup", "", map[string]string{
		"email": "short@example.com", "password": "short", "role": "user", "client": "mobile",
	}); status != http.StatusBadRequest {
		t.Fatalf("weak password accepted: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/signup", "", map[string]string{
		"email": "admin@example.com", "password": "long enough", "role": "admin", "client": "mobile",
	}); status != http.StatusBadRequest {
		t.Fatalf("unknown role accepted: %d", status)
	}

	status, body := server.call(http.MethodGet, "/api/v1/account", token, nil)
	if status != http.StatusOK || body["account"].(map[string]any)["email"] != "rana@example.com" {
		t.Fatalf("profile: %d %v", status, body)
	}

	if status, _ := server.call(http.MethodPost, "/api/v1/auth/login", "", map[string]string{
		"email": "rana@example.com", "password": "wrong password", "client": "mobile",
	}); status != http.StatusUnauthorized {
		t.Fatalf("wrong password: %d", status)
	}
	status, body = server.call(http.MethodPost, "/api/v1/auth/login", "", map[string]string{
		"email": "RANA@example.com ", "password": "correct horse 1", "client": "mobile",
	})
	if status != http.StatusOK {
		t.Fatalf("login: %d %v", status, body)
	}
	second := body["accessToken"].(string)

	// Logout ends only that session.
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/logout", second, nil); status != http.StatusOK {
		t.Fatalf("logout: %d", status)
	}
	if status, body := server.call(http.MethodGet, "/api/v1/account", second, nil); status != http.StatusUnauthorized || body["code"] != "session_ended" {
		t.Fatalf("logged-out token still works: %d %v", status, body)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account", token, nil); status != http.StatusOK {
		t.Fatalf("other session ended by logout: %d", status)
	}

	// Password change: wrong current password rejected; success ends old sessions.
	if status, _ := server.call(http.MethodPost, "/api/v1/account/password", token, map[string]string{
		"currentPassword": "nope nope", "newPassword": "brand new pass",
	}); status != http.StatusUnauthorized {
		t.Fatalf("password change without current password: %d", status)
	}
	status, body = server.call(http.MethodPost, "/api/v1/account/password", token, map[string]string{
		"currentPassword": "correct horse 1", "newPassword": "brand new pass",
	})
	if status != http.StatusOK {
		t.Fatalf("password change: %d %v", status, body)
	}
	fresh := body["accessToken"].(string)
	if status, _ := server.call(http.MethodGet, "/api/v1/account", token, nil); status != http.StatusUnauthorized {
		t.Fatalf("old session survived password change: %d", status)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account", fresh, nil); status != http.StatusOK {
		t.Fatalf("new session rejected: %d", status)
	}

	// Recovery: wrong code rejected; right code resets and is single-use.
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/recover", "", map[string]string{
		"email": "rana@example.com", "recoveryCode": "AAAA-AAAA-AAAA-AAAA", "newPassword": "recovered pass", "client": "mobile",
	}); status != http.StatusUnauthorized {
		t.Fatalf("wrong recovery code: %d", status)
	}
	status, body = server.call(http.MethodPost, "/api/v1/auth/recover", "", map[string]string{
		"email": "rana@example.com", "recoveryCode": strings.ToLower(strings.ReplaceAll(recovery, "-", " ")),
		"newPassword": "recovered pass", "client": "mobile",
	})
	if status != http.StatusOK || body["recoveryCode"] == recovery {
		t.Fatalf("recovery: %d %v", status, body)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account", fresh, nil); status != http.StatusUnauthorized {
		t.Fatalf("session survived recovery: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/recover", "", map[string]string{
		"email": "rana@example.com", "recoveryCode": recovery, "newPassword": "again again", "client": "mobile",
	}); status != http.StatusUnauthorized {
		t.Fatalf("recovery code reused: %d", status)
	}
}

func TestAccountLockoutAndUnknownEmail(t *testing.T) {
	server := newAccountTestServer(t)
	server.signup("lock@example.com", "user", "")
	for attempt := 0; attempt < 5; attempt++ {
		server.call(http.MethodPost, "/api/v1/auth/login", "", map[string]string{
			"email": "lock@example.com", "password": "wrong wrong", "client": "mobile",
		})
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/auth/login", "", map[string]string{
		"email": "lock@example.com", "password": "correct horse 1", "client": "mobile",
	}); status != http.StatusTooManyRequests {
		t.Fatalf("not locked after five failures: %d", status)
	}
	status, body := server.call(http.MethodPost, "/api/v1/auth/login", "", map[string]string{
		"email": "nobody@example.com", "password": "whatever 1", "client": "mobile",
	})
	if status != http.StatusUnauthorized || body["error"] != errInvalidCredentials.Error() {
		t.Fatalf("unknown email must look like a wrong password: %d %v", status, body)
	}
}

func TestBrowserSignupNeedsSameOriginAndGetsCookie(t *testing.T) {
	server := newAccountTestServer(t)
	body := `{"email":"carer@example.com","password":"correct horse 1","role":"caregiver","client":"dashboard"}`
	request := httptest.NewRequest(http.MethodPost, "http://localhost:5173/api/v1/auth/signup", strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Origin", "http://evil.example")
	recorder := httptest.NewRecorder()
	server.mux.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusUnauthorized {
		t.Fatalf("cross-origin signup: %d", recorder.Code)
	}
	request = httptest.NewRequest(http.MethodPost, "http://localhost:5173/api/v1/auth/signup", strings.NewReader(body))
	request.Header.Set("Content-Type", "application/json")
	request.Header.Set("Origin", "http://localhost:5173")
	recorder = httptest.NewRecorder()
	server.mux.ServeHTTP(recorder, request)
	if recorder.Code != http.StatusCreated {
		t.Fatalf("same-origin signup: %d %s", recorder.Code, recorder.Body)
	}
	if strings.Contains(recorder.Body.String(), "accessToken") {
		t.Fatal("browser sign-up must not expose the token to JavaScript")
	}
	cookie := recorder.Result().Cookies()
	if len(cookie) != 1 || !cookie[0].HttpOnly || cookie[0].SameSite != http.SameSiteStrictMode {
		t.Fatalf("session cookie: %+v", cookie)
	}
}

func TestDevelopmentTokenIsNotAnAccount(t *testing.T) {
	server := newAccountTestServer(t)
	devToken, err := signAccessToken("11111111-1111-4111-8111-111111111111", time.Now(), time.Hour)
	if err != nil {
		t.Fatal(err)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account", devToken, nil); status != http.StatusForbidden {
		t.Fatalf("development token used account API: %d", status)
	}
	// A forged session id on a token is rejected outright.
	forged, _ := signAccountToken("11111111-1111-4111-8111-111111111111", "caregiver", randomUUID(), time.Now())
	if status, _ := server.call(http.MethodGet, "/api/v1/account", forged, nil); status != http.StatusUnauthorized {
		t.Fatalf("token for unknown session accepted: %d", status)
	}
}

func TestCaregiverLinkLocationSOSAndIsolation(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("carer@example.com", "caregiver", "Ameer")
	strangerToken, _, _ := server.signup("stranger@example.com", "caregiver", "X")
	otherUserToken, _, _ := server.signup("other@example.com", "user", "Sami")

	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/invite", carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("caregiver created invite: %d", status)
	}
	status, body := server.call(http.MethodPost, "/api/v1/account/links/invite", userToken, nil)
	if status != http.StatusCreated {
		t.Fatalf("invite: %d %v", status, body)
	}
	code := body["code"].(string)
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": "ZZZZ-ZZZZ"}); status != http.StatusNotFound {
		t.Fatalf("wrong code: %d", status)
	}
	status, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken,
		map[string]string{"code": strings.ToLower(code)})
	if status != http.StatusOK {
		t.Fatalf("accept: %d %v", status, body)
	}
	linkID := body["linkId"].(string)
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/accept", strangerToken, map[string]string{"code": code}); status != http.StatusConflict {
		t.Fatalf("invite reused: %d", status)
	}

	// Pending: caregiver sees no users yet; nobody but the user approves.
	status, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	if status != http.StatusOK || len(body["users"].([]any)) != 0 {
		t.Fatalf("pending link exposed user: %v", body)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", carerToken, map[string]bool{"shareLocation": true}); status != http.StatusForbidden {
		t.Fatalf("caregiver approved: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", otherUserToken, map[string]bool{"shareLocation": true}); status != http.StatusNotFound {
		t.Fatalf("other user approved: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken,
		map[string]bool{"shareLocation": true, "allowCalls": true, "sosAlerts": true, "showActivity": true}); status != http.StatusOK {
		t.Fatalf("approve: %d", status)
	}

	if status, body := server.call(http.MethodPost, "/api/v1/account/location", userToken,
		map[string]float64{"latitude": 33.89, "longitude": 35.5}); status != http.StatusOK || body["sharing"] != true {
		t.Fatalf("location: %d %v", status, body)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/location", userToken,
		map[string]float64{"latitude": 133, "longitude": 35.5}); status != http.StatusBadRequest {
		t.Fatalf("invalid location accepted: %d", status)
	}
	server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{"assistantActive": true})

	status, body = server.call(http.MethodPost, "/api/v1/account/sos", userToken, map[string]any{"kind": "manual", "latitude": 33.89, "longitude": 35.5})
	if status != http.StatusCreated || body["caregiversNotified"].(float64) != 1 {
		t.Fatalf("sos: %d %v", status, body)
	}
	alertID := body["id"].(string)

	status, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	users := body["users"].([]any)
	if status != http.StatusOK || len(users) != 1 {
		t.Fatalf("caregiver overview: %d %v", status, body)
	}
	entry := users[0].(map[string]any)
	if entry["userId"] != userID || entry["online"] != true || entry["location"] == nil || len(entry["openAlerts"].([]any)) != 1 {
		t.Fatalf("caregiver overview entry: %v", entry)
	}

	// The stranger sees nothing and cannot act.
	status, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", strangerToken, nil)
	if len(body["users"].([]any)) != 0 {
		t.Fatalf("stranger sees users: %v", body)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/sos/"+alertID+"/acknowledge", strangerToken, nil); status != http.StatusNotFound {
		t.Fatalf("stranger acknowledged: %d", status)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account/caregiver/users", userToken, nil); status != http.StatusForbidden {
		t.Fatalf("user used caregiver endpoint: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/sos/"+alertID+"/acknowledge", carerToken, nil); status != http.StatusOK {
		t.Fatalf("acknowledge: %d", status)
	}

	// The user revokes: caregiver loses everything immediately.
	if status, _ := server.call(http.MethodDelete, "/api/v1/account/links/"+linkID, userToken, nil); status != http.StatusOK {
		t.Fatalf("revoke: %d", status)
	}
	status, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	if len(body["users"].([]any)) != 0 {
		t.Fatalf("revoked caregiver still sees user: %v", body)
	}
	status, body = server.call(http.MethodGet, "/api/v1/account/sos", carerToken, nil)
	if len(body["alerts"].([]any)) != 0 {
		t.Fatalf("revoked caregiver still sees alerts: %v", body)
	}
}

const testAudioOffer = "v=0\r\no=- 1 1 IN IP4 0.0.0.0\r\ns=-\r\nt=0 0\r\nm=audio 9 UDP/TLS/RTP/SAVPF 111\r\n"

func TestCaregiverCallNeedsLinkAndUserConsent(t *testing.T) {
	server := newAccountTestServer(t)
	caregiverCalls.Lock()
	caregiverCalls.byID = map[string]*caregiverCall{}
	caregiverCalls.Unlock()
	userToken, userID, _ := server.signup("call-user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("call-carer@example.com", "caregiver", "Ameer")
	strangerToken, _, _ := server.signup("call-stranger@example.com", "caregiver", "X")
	_, body := server.call(http.MethodPost, "/api/v1/account/links/invite", userToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": body["code"].(string)})
	linkID := body["linkId"].(string)
	server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken, map[string]bool{"allowCalls": false})
	server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{})

	request := map[string]string{"userId": userID, "offer": testAudioOffer}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/calls", carerToken, request); status != http.StatusForbidden {
		t.Fatalf("call without permission: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/calls", strangerToken, request); status != http.StatusForbidden {
		t.Fatalf("stranger call: %d", status)
	}
	server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken, map[string]bool{"allowCalls": true})
	video := map[string]string{"userId": userID, "offer": testAudioOffer + "m=video 9 UDP/TLS/RTP/SAVPF 96\r\n"}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/calls", carerToken, video); status != http.StatusBadRequest {
		t.Fatalf("video offer accepted: %d", status)
	}
	status, body := server.call(http.MethodPost, "/api/v1/account/calls", carerToken, request)
	if status != http.StatusCreated {
		t.Fatalf("call: %d %v", status, body)
	}
	callID := body["call"].(map[string]any)["id"].(string)

	// The phone learns about the call from its heartbeat but gets no offer
	// until the user accepts; it cannot post an answer before accepting.
	_, body = server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{})
	ringing := body["call"].(map[string]any)
	if ringing["id"] != callID || ringing["caregiverName"] != "Ameer" || ringing["offer"] != nil {
		t.Fatalf("ringing call: %v", ringing)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/calls/"+callID+"/sdp", userToken, map[string]string{"answer": testAudioOffer}); status != http.StatusConflict {
		t.Fatalf("answer before consent: %d", status)
	}
	if status, _ := server.call(http.MethodGet, "/api/v1/account/calls/"+callID, strangerToken, nil); status != http.StatusNotFound {
		t.Fatalf("stranger read call: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/calls/"+callID+"/answer", carerToken, map[string]bool{"accept": true}); status != http.StatusConflict {
		t.Fatalf("caregiver accepted own call: %d", status)
	}
	_, body = server.call(http.MethodPost, "/api/v1/account/calls/"+callID+"/answer", userToken, map[string]bool{"accept": true})
	if body["call"].(map[string]any)["offer"] != testAudioOffer {
		t.Fatalf("accepted call should carry the offer: %v", body)
	}
	server.call(http.MethodPost, "/api/v1/account/calls/"+callID+"/sdp", userToken, map[string]string{"answer": testAudioOffer})
	_, body = server.call(http.MethodGet, "/api/v1/account/calls/"+callID, carerToken, nil)
	if body["call"].(map[string]any)["state"] != "connected" || body["call"].(map[string]any)["answer"] == nil {
		t.Fatalf("caregiver view: %v", body)
	}
	_, body = server.call(http.MethodPost, "/api/v1/account/calls/"+callID+"/end", userToken, nil)
	if body["call"].(map[string]any)["state"] != "ended" || body["call"].(map[string]any)["endedBy"] != "user" {
		t.Fatalf("end: %v", body)
	}
}

func TestCaregiverCodeReverseLinkRejectAndPermissions(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("rev-user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("rev-carer@example.com", "caregiver", "Maya")
	otherCarerToken, _, _ := server.signup("rev-other@example.com", "caregiver", "Omar")

	// Only caregivers create caregiver codes; only users redeem them.
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", userToken, nil); status != http.StatusForbidden {
		t.Fatalf("user created caregiver code: %d", status)
	}
	status, body := server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", carerToken, nil)
	if status != http.StatusCreated {
		t.Fatalf("caregiver code: %d %v", status, body)
	}
	code := body["code"].(string)
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/redeem", carerToken, map[string]string{"code": code}); status != http.StatusForbidden {
		t.Fatalf("caregiver redeemed: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": "ABCD"}); status != http.StatusBadRequest {
		t.Fatalf("short code: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": "WXYZ-2345"}); status != http.StatusNotFound {
		t.Fatalf("wrong code: %d", status)
	}
	status, body = server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": strings.ToLower(code)})
	if status != http.StatusOK || body["status"] != "pending" {
		t.Fatalf("redeem: %d %v", status, body)
	}
	linkID := body["linkId"].(string)
	if status, body := server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": code}); status != http.StatusConflict || body["reason"] != "used" {
		t.Fatalf("code reused: %d %v", status, body)
	}

	// The user sees who is asking before approving; the caregiver sees nothing.
	_, body = server.call(http.MethodGet, "/api/v1/account/links", userToken, nil)
	link := body["links"].([]any)[0].(map[string]any)
	if link["caregiverEmail"] != "rev-carer@example.com" || link["initiatedBy"] != "caregiver" || link["status"] != "pending" {
		t.Fatalf("pending link identity: %v", link)
	}
	_, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	if len(body["users"].([]any)) != 0 {
		t.Fatalf("pending link exposed user: %v", body)
	}

	// Approve with only SOS: no presence, location, calls or memories.
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken,
		map[string]bool{"sosAlerts": true, "sharePhotos": true}); status != http.StatusOK {
		t.Fatalf("approve: %d", status)
	}
	server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{"assistantActive": true})
	_, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	entry := body["users"].([]any)[0].(map[string]any)
	if _, shown := entry["online"]; shown || entry["location"] != nil {
		t.Fatalf("private details shown without permission: %v", entry)
	}
	if entry["permissions"].(map[string]any)["sharePhotos"] != false {
		t.Fatalf("photos granted without memories: %v", entry)
	}
	memories := "/api/v1/account/caregiver/users/" + userID + "/memories"
	if status, _ := server.call(http.MethodGet, memories, carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("memories without permission: %d", status)
	}
	if status, _ := server.call(http.MethodGet, memories, otherCarerToken, nil); status != http.StatusForbidden {
		t.Fatalf("stranger read memories: %d", status)
	}

	// Grant activity, then take it back: effective immediately.
	server.call(http.MethodPut, "/api/v1/account/links/"+linkID+"/permissions", userToken,
		map[string]bool{"sosAlerts": true, "showActivity": true})
	_, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	if body["users"].([]any)[0].(map[string]any)["online"] != true {
		t.Fatalf("activity not shown after grant: %v", body)
	}
	server.call(http.MethodPut, "/api/v1/account/links/"+linkID+"/permissions", userToken, map[string]bool{"sosAlerts": true})
	_, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", carerToken, nil)
	if _, shown := body["users"].([]any)[0].(map[string]any)["online"]; shown {
		t.Fatalf("activity still shown after revoke: %v", body)
	}

	// Reject: another caregiver's request never becomes active.
	_, body = server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", otherCarerToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": body["code"].(string)})
	otherLink := body["linkId"].(string)
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+otherLink+"/reject", otherCarerToken, nil); status != http.StatusForbidden {
		t.Fatalf("caregiver rejected for user: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+otherLink+"/reject", userToken, nil); status != http.StatusOK {
		t.Fatalf("reject: %d", status)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/"+otherLink+"/approve", userToken, map[string]bool{}); status != http.StatusNotFound {
		t.Fatalf("rejected link approved later: %d", status)
	}
	_, body = server.call(http.MethodGet, "/api/v1/account/caregiver/users", otherCarerToken, nil)
	if len(body["users"].([]any)) != 0 {
		t.Fatalf("rejected caregiver sees user: %v", body)
	}

	// Cancelled caregiver code no longer works.
	_, body = server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", otherCarerToken, nil)
	cancelled := body["code"].(string)
	server.call(http.MethodDelete, "/api/v1/account/links/caregiver-code", otherCarerToken, nil)
	if status, _ := server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": cancelled}); status != http.StatusNotFound {
		t.Fatalf("cancelled code worked: %d", status)
	}
}

func TestLinkCodeProblemsAreSpecific(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, _, _ := server.signup("why-user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("why-carer@example.com", "caregiver", "Maya")

	// The screenshot case: a caregiver types their own code on the dashboard.
	_, body := server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", carerToken, nil)
	own := body["code"].(string)
	status, body := server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": own})
	if status != http.StatusConflict || body["reason"] != "own_code" {
		t.Fatalf("own code: %d %v", status, body)
	}
	// The person types their own phone code on the phone's caregiver-code box.
	_, body = server.call(http.MethodPost, "/api/v1/account/links/invite", userToken, nil)
	phoneCode := body["code"].(string)
	status, body = server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": phoneCode})
	if status != http.StatusConflict || body["reason"] != "own_code" {
		t.Fatalf("own phone code: %d %v", status, body)
	}
	status, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": "QQQQ-RRRR"})
	if status != http.StatusNotFound || body["reason"] != "invalid" || !strings.Contains(body["error"].(string), "not right") {
		t.Fatalf("invalid: %d %v", status, body)
	}
	// Primary flow, then the request status the dashboard follows.
	status, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": phoneCode})
	if status != http.StatusOK {
		t.Fatalf("accept: %d %v", status, body)
	}
	link := body["linkId"].(string)
	_, body = server.call(http.MethodGet, "/api/v1/account/links/"+link+"/status", carerToken, nil)
	if body["status"] != "pending" {
		t.Fatalf("pending status: %v", body)
	}
	status, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": phoneCode})
	if status != http.StatusConflict || body["reason"] != "used" {
		t.Fatalf("used: %d %v", status, body)
	}
	server.call(http.MethodPost, "/api/v1/account/links/"+link+"/reject", userToken, nil)
	_, body = server.call(http.MethodGet, "/api/v1/account/links/"+link+"/status", carerToken, nil)
	if body["status"] != "declined" {
		t.Fatalf("declined status: %v", body)
	}
}

func TestCaregiverCameraNeedsPermissionAndPhoneConsent(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("cam-user@example.com", "user", "Rana")
	carerToken, carerID, _ := server.signup("cam-carer@example.com", "caregiver", "Maya")
	_, body := server.call(http.MethodPost, "/api/v1/account/links/invite", userToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": body["code"].(string)})
	link := body["linkId"].(string)
	base := "/api/v1/account/caregiver/users/" + userID + "/camera"

	// Approved without the camera permission: no request possible.
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"sosAlerts": true})
	if status, _ := server.call(http.MethodPost, base, carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("request without permission: %d", status)
	}
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"sosAlerts": true, "shareCamera": true})
	// Camera off: the caregiver is told so; viewing never turns it on.
	_, body = server.call(http.MethodPost, base, carerToken, nil)
	if body["state"] != "camera_off" {
		t.Fatalf("request while camera off: %v", body)
	}
	if _, body = server.call(http.MethodGet, base, carerToken, nil); body["state"] != "none" {
		t.Fatalf("camera off must not leave a request: %v", body)
	}
	session := newVisionSession(userID)
	defer unregisterVisionSession(session)
	_, body = server.call(http.MethodPost, base, carerToken, nil)
	if body["state"] != "requested" {
		t.Fatalf("request: %v", body)
	}
	// Not accepted yet: no frames.
	if status, _ := server.call(http.MethodGet, base+"/frame", carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("frame before consent: %d", status)
	}
	// The phone hears about it in its heartbeat and the person says yes.
	_, body = server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{"assistantActive": true})
	request, _ := body["cameraRequest"].(map[string]any)
	if request["caregiverId"] != carerID || request["caregiverName"] != "Maya" {
		t.Fatalf("heartbeat request: %v", body)
	}
	if status, _ := server.call(http.MethodPost, "/api/v1/account/camera/"+carerID+"/accept", carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("caregiver accepted for the user: %d", status)
	}
	_, body = server.call(http.MethodPost, "/api/v1/account/camera/"+carerID+"/accept", userToken, nil)
	if body["state"] != "sharing" {
		t.Fatalf("accept: %v", body)
	}
	_, body = server.call(http.MethodPost, "/api/v1/account/presence", userToken, map[string]bool{"assistantActive": true})
	if names, _ := body["cameraSharingWith"].([]any); len(names) != 1 {
		t.Fatalf("sharing indicator: %v", body)
	}
	// No vision session in this test, so the camera is reported off.
	if status, _ := server.call(http.MethodGet, base+"/frame", carerToken, nil); status != http.StatusNotFound {
		t.Fatalf("frame with camera off: %d", status)
	}
	// Revoking the permission ends the view immediately.
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"sosAlerts": true})
	if status, _ := server.call(http.MethodGet, base+"/frame", carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("frame after revoke: %d", status)
	}
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"sosAlerts": true, "shareCamera": true})
	_, body = server.call(http.MethodGet, base, carerToken, nil)
	if body["state"] != "none" {
		t.Fatalf("share survived revoke: %v", body)
	}
	// The person can stop a share at any time.
	server.call(http.MethodPost, base, carerToken, nil)
	server.call(http.MethodPost, "/api/v1/account/camera/"+carerID+"/accept", userToken, nil)
	server.call(http.MethodDelete, "/api/v1/account/camera", userToken, nil)
	_, body = server.call(http.MethodGet, base, carerToken, nil)
	if body["state"] != "none" {
		t.Fatalf("stop: %v", body)
	}
}
