package main

import (
	"context"
	"net/http"
	"sort"
	"strings"
	"sync"
	"time"
)

// Live caregiver state kept in memory: phone presence heartbeats and voice
// call requests with their WebRTC offer/answer. Nothing here is persisted.
// Calls are audio-only, need an active link with allow_calls, and the blind
// user must accept on the phone before any answer SDP exists, so a caregiver
// can never join silently.

const (
	presenceOnlineWindow = 75 * time.Second
	callRingTimeout      = 60 * time.Second
	callMaximumLength    = 2 * time.Hour
	maximumSDPBytes      = 16 * 1024
)

type presenceState struct {
	LastSeen        time.Time
	AssistantActive bool
}

var accountPresence = struct {
	sync.Mutex
	byUser map[string]presenceState
}{byUser: map[string]presenceState{}}

func recordPresence(userID string, assistantActive bool, now time.Time) {
	accountPresence.Lock()
	defer accountPresence.Unlock()
	accountPresence.byUser[userID] = presenceState{LastSeen: now, AssistantActive: assistantActive}
	if len(accountPresence.byUser) > 10000 {
		for id, state := range accountPresence.byUser {
			if now.Sub(state.LastSeen) > time.Hour {
				delete(accountPresence.byUser, id)
			}
		}
	}
}

func presenceOf(userID string, now time.Time) (online bool, assistantActive bool, lastSeen *time.Time) {
	accountPresence.Lock()
	state, ok := accountPresence.byUser[userID]
	accountPresence.Unlock()
	sessions := len(activeVisionSessions(userID))
	if ok {
		seen := state.LastSeen
		lastSeen = &seen
		online = now.Sub(state.LastSeen) <= presenceOnlineWindow
		assistantActive = online && state.AssistantActive
	}
	if sessions > 0 {
		online = true
		assistantActive = true
	}
	return online, assistantActive, lastSeen
}

type caregiverCall struct {
	ID            string    `json:"id"`
	UserID        string    `json:"userId"`
	CaregiverID   string    `json:"caregiverId"`
	CaregiverName string    `json:"caregiverName"`
	State         string    `json:"state"` // ringing, accepted, connected, declined, ended
	Offer         string    `json:"offer,omitempty"`
	Answer        string    `json:"answer,omitempty"`
	EndedBy       string    `json:"endedBy,omitempty"`
	CreatedAt     time.Time `json:"createdAt"`
	UpdatedAt     time.Time `json:"updatedAt"`
}

var caregiverCalls = struct {
	sync.Mutex
	byID map[string]*caregiverCall
}{byID: map[string]*caregiverCall{}}

func expireCalls(now time.Time) {
	for id, call := range caregiverCalls.byID {
		if call.State == "ringing" && now.Sub(call.CreatedAt) > callRingTimeout {
			call.State, call.EndedBy, call.UpdatedAt = "ended", "timeout", now
		}
		if call.State != "ended" && call.State != "declined" && now.Sub(call.CreatedAt) > callMaximumLength {
			call.State, call.EndedBy, call.UpdatedAt = "ended", "timeout", now
		}
		if (call.State == "ended" || call.State == "declined") && now.Sub(call.UpdatedAt) > 2*time.Minute {
			delete(caregiverCalls.byID, id)
		}
	}
}

func callView(call *caregiverCall, actor string) map[string]any {
	view := map[string]any{
		"id": call.ID, "userId": call.UserID, "caregiverId": call.CaregiverID,
		"caregiverName": call.CaregiverName, "state": call.State,
		"createdAt": call.CreatedAt, "updatedAt": call.UpdatedAt,
	}
	if call.EndedBy != "" {
		view["endedBy"] = call.EndedBy
	}
	// Each side only receives the other side's session description.
	if actor == call.UserID && call.Offer != "" && call.State != "ringing" {
		view["offer"] = call.Offer
	}
	if actor == call.CaregiverID && call.Answer != "" {
		view["answer"] = call.Answer
	}
	return view
}

func ringingCallFor(userID string, now time.Time) map[string]any {
	caregiverCalls.Lock()
	defer caregiverCalls.Unlock()
	expireCalls(now)
	var newest *caregiverCall
	for _, call := range caregiverCalls.byID {
		if call.UserID == userID && call.State != "ended" && call.State != "declined" &&
			(newest == nil || call.CreatedAt.After(newest.CreatedAt)) {
			newest = call
		}
	}
	if newest == nil {
		return nil
	}
	return callView(newest, userID)
}

func endCallsBetween(actor, _ string) {
	caregiverCalls.Lock()
	defer caregiverCalls.Unlock()
	now := time.Now()
	for _, call := range caregiverCalls.byID {
		if (call.UserID == actor || call.CaregiverID == actor) && call.State != "ended" && call.State != "declined" {
			call.State, call.EndedBy, call.UpdatedAt = "ended", "link-revoked", now
		}
	}
}

func handleAccountPresence(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, role string, fail func(error),
) {
	if role != accountRoleUser {
		writeJSONError(w, http.StatusForbidden, errAccountForbidden.Error())
		return
	}
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	var request struct {
		AssistantActive bool `json:"assistantActive"`
	}
	if !decodeJSONBody(w, r, 256, &request) {
		return
	}
	now := time.Now().UTC()
	recordPresence(actor, request.AssistantActive, now)
	response := map[string]any{"recordedAt": now}
	if call := ringingCallFor(actor, now); call != nil {
		response["call"] = call
	}
	if request := pendingCameraRequest(actor, now); request != nil {
		response["cameraRequest"] = request
	}
	response["cameraSharingWith"] = cameraSharingNames(actor, now)
	writeDashboardJSON(w, http.StatusOK, response)
}

func handleCaregiverOverview(
	w http.ResponseWriter, r *http.Request, store accountStore, actor string, parts []string, fail func(error),
) {
	if len(parts) >= 3 && parts[0] == "users" && validUUID(parts[1]) && parts[2] == "camera" {
		handleCaregiverCamera(w, r, store, actor, parts[1], parts[3:], fail)
		return
	}
	if len(parts) >= 3 && parts[0] == "users" && validUUID(parts[1]) && parts[2] == "memories" {
		handleCaregiverMemories(w, r, store, actor, parts[1], parts[3:], fail)
		return
	}
	if len(parts) == 3 && parts[0] == "users" && validUUID(parts[1]) && parts[2] == "conversations" {
		handleCaregiverConversations(w, r, store, actor, parts[1], fail)
		return
	}
	if len(parts) != 1 || parts[0] != "users" {
		writeJSONError(w, http.StatusNotFound, "API route not found")
		return
	}
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	ctx := r.Context()
	links, err := store.Links(ctx, actor)
	if err != nil {
		fail(err)
		return
	}
	alerts, err := store.SOSAlerts(ctx, actor)
	if err != nil {
		fail(err)
		return
	}
	now := time.Now().UTC()
	users := make([]map[string]any, 0, len(links))
	for _, link := range links {
		if link.Status != "active" || link.CaregiverID == nil || *link.CaregiverID != actor {
			continue
		}
		entry := map[string]any{
			"linkId": link.ID, "userId": link.UserID, "name": link.UserName, "email": link.UserEmail,
			"permissions": link.linkPermissions,
			// Kept for older dashboards.
			"shareLocation": link.ShareLocation || link.LiveLocation, "allowCalls": link.AllowCalls,
		}
		// Presence is private unless the user chose to show activity.
		if link.ShowActivity {
			online, assistantActive, lastSeen := presenceOf(link.UserID, now)
			entry["online"], entry["assistantActive"], entry["lastSeenAt"] = online, assistantActive, lastSeen
		}
		if link.ShareLocation || link.LiveLocation {
			location, err := store.UserLocation(ctx, actor, link.UserID)
			if err == nil && location != nil {
				entry["location"] = location
				entry["locationAgeSeconds"] = int(now.Sub(location.RecordedAt).Seconds())
			}
		}
		open := []sosAlert{}
		for _, alert := range alerts {
			if alert.UserID == link.UserID && (alert.Status == "open" || alert.Status == "acknowledged") {
				open = append(open, alert)
			}
		}
		entry["openAlerts"] = open
		users = append(users, entry)
	}
	sort.Slice(users, func(i, j int) bool {
		return len(users[i]["openAlerts"].([]sosAlert)) > len(users[j]["openAlerts"].([]sosAlert))
	})
	writeDashboardJSON(w, http.StatusOK, map[string]any{"users": users, "checkedAt": now})
}

func handleAccountCalls(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, role string,
	parts []string, fail func(error),
) {
	ctx := r.Context()
	now := time.Now().UTC()
	switch {
	case len(parts) == 0:
		// Caregiver requests a voice session with a linked user.
		if role != accountRoleCaregiver {
			writeJSONError(w, http.StatusForbidden, errAccountForbidden.Error())
			return
		}
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		var request struct {
			UserID string `json:"userId"`
			Offer  string `json:"offer"`
		}
		if !decodeJSONBody(w, r, maximumSDPBytes+512, &request) {
			return
		}
		if !validUUID(request.UserID) || !validSDP(request.Offer) {
			writeJSONError(w, http.StatusBadRequest, "userId and an audio offer are required")
			return
		}
		allowed, err := store.LinkAllows(ctx, actor, request.UserID, "call")
		if err != nil {
			fail(err)
			return
		}
		if !allowed {
			writeJSONError(w, http.StatusForbidden, "calls are not enabled for this user")
			return
		}
		if online, _, _ := presenceOf(request.UserID, now); !online {
			writeJSONError(w, http.StatusConflict, "the user's phone is offline")
			return
		}
		name := ""
		if account, err := store.Get(ctx, actor); err == nil && account != nil {
			name = account.DisplayName
		}
		caregiverCalls.Lock()
		expireCalls(now)
		for _, existing := range caregiverCalls.byID {
			if existing.UserID == request.UserID && existing.State != "ended" && existing.State != "declined" {
				caregiverCalls.Unlock()
				writeJSONError(w, http.StatusConflict, "a call with this user is already in progress")
				return
			}
		}
		call := &caregiverCall{
			ID: randomUUID(), UserID: request.UserID, CaregiverID: actor, CaregiverName: name,
			State: "ringing", Offer: request.Offer, CreatedAt: now, UpdatedAt: now,
		}
		caregiverCalls.byID[call.ID] = call
		view := callView(call, actor)
		caregiverCalls.Unlock()
		writeDashboardJSON(w, http.StatusCreated, map[string]any{"call": view})

	case len(parts) >= 1 && validUUID(parts[0]):
		caregiverCalls.Lock()
		defer caregiverCalls.Unlock()
		expireCalls(now)
		call := caregiverCalls.byID[parts[0]]
		if call == nil || (call.UserID != actor && call.CaregiverID != actor) {
			writeJSONError(w, http.StatusNotFound, "call not found")
			return
		}
		if len(parts) == 1 {
			if !methodAllowed(w, r, http.MethodGet) {
				return
			}
			writeDashboardJSON(w, http.StatusOK, map[string]any{"call": callView(call, actor)})
			return
		}
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		switch parts[1] {
		case "answer":
			if actor != call.UserID || call.State != "ringing" {
				writeJSONError(w, http.StatusConflict, "call cannot be answered")
				return
			}
			var request struct {
				Accept bool `json:"accept"`
			}
			if !decodeJSONBody(w, r, 256, &request) {
				return
			}
			if request.Accept {
				call.State = "accepted"
			} else {
				call.State, call.EndedBy = "declined", "user"
			}
			call.UpdatedAt = now
		case "sdp":
			if actor != call.UserID || call.State != "accepted" {
				writeJSONError(w, http.StatusConflict, "call is not waiting for an answer")
				return
			}
			var request struct {
				Answer string `json:"answer"`
			}
			if !decodeJSONBody(w, r, maximumSDPBytes+256, &request) {
				return
			}
			if !validSDP(request.Answer) {
				writeJSONError(w, http.StatusBadRequest, "invalid answer")
				return
			}
			call.Answer, call.State, call.UpdatedAt = request.Answer, "connected", now
		case "end":
			if call.State != "ended" && call.State != "declined" {
				call.State, call.UpdatedAt = "ended", now
				if actor == call.UserID {
					call.EndedBy = "user"
				} else {
					call.EndedBy = "caregiver"
				}
			}
		default:
			writeJSONError(w, http.StatusNotFound, "API route not found")
			return
		}
		writeDashboardJSON(w, http.StatusOK, map[string]any{"call": callView(call, actor)})

	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}

// validSDP accepts a bounded, audio-only session description.
func validSDP(value string) bool {
	if len(value) < 20 || len(value) > maximumSDPBytes || !strings.HasPrefix(value, "v=0") {
		return false
	}
	return !strings.Contains(value, "m=video") && strings.Contains(value, "m=audio")
}

// handleCaregiverMemories lets a linked caregiver read the user's saved
// observations only with the "memories" permission, and the protected
// (face-redacted) photographs only with "photos". The permission is checked
// in the database for every request, so a revoked permission is effective
// immediately. Saved locations are included only with "location".
func handleCaregiverMemories(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, userID string, rest []string,
	fail func(error),
) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	ctx := r.Context()
	allowed, err := store.LinkAllows(ctx, actor, userID, "memories")
	if err != nil {
		fail(err)
		return
	}
	if !allowed {
		writeJSONError(w, http.StatusForbidden, "this person has not shared their memories with you")
		return
	}
	photos, _ := store.LinkAllows(ctx, actor, userID, "photos")
	location, _ := store.LinkAllows(ctx, actor, userID, "location")
	if activeMemoryStore == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "visual memory is unavailable")
		return
	}
	base := "/api/v1/account/caregiver/users/" + userID + "/memories/"
	if len(rest) == 2 && validUUID(rest[0]) && rest[1] == "media" {
		if !photos {
			writeJSONError(w, http.StatusForbidden, "this person has not shared photographs with you")
			return
		}
		item, found, err := activeMemoryStore.Get(ctx, userID, rest[0])
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "protected memory image is unavailable")
			return
		}
		if !found || item.MediaStorageKey == "" || item.MediaContentType != "image/jpeg" ||
			item.FaceRedactedAt.IsZero() || item.RedactionVersion == "" {
			writeJSONError(w, http.StatusNotFound, "protected memory image not found")
			return
		}
		data, err := readProtectedMedia(item.MediaStorageKey)
		if err == nil {
			data, err = protectedMediaThumbnail(data)
		}
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "protected memory image is unavailable")
			return
		}
		w.Header().Set("Content-Type", "image/jpeg")
		w.Header().Set("Cache-Control", "private, no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.WriteHeader(http.StatusOK)
		_, _ = w.Write(data)
		return
	}
	if len(rest) != 0 {
		writeJSONError(w, http.StatusNotFound, "API route not found")
		return
	}
	limit, offset := paginationValues(r.URL.Query())
	// ?q= searches by meaning ("a red chair", "كرسي"), as the user's own
	// memory search does; without it the newest come first.
	query := cleanAssistantText(r.URL.Query().Get("q"), 500)
	var items []MemoryObservation
	scores := map[string]float64{}
	mode := "recent"
	if query == "" {
		listed, err := activeMemoryStore.List(ctx, userID, limit, offset)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "memory listing failed")
			return
		}
		items = listed
	} else {
		searchCtx, cancel := context.WithTimeout(ctx, 20*time.Second)
		defer cancel()
		var vector []float64
		model := ""
		if memoryEmbeddingsEnabled() {
			if embedding, err := requestMemoryEmbedding(searchCtx, expandMemoryQuery(query), "query"); err == nil {
				vector, model = embedding.Values, embedding.Model
			}
		}
		result, err := activeMemoryStore.Search(searchCtx, userID, query, vector, model, limit)
		if err != nil {
			writeJSONError(w, http.StatusServiceUnavailable, "memory search failed")
			return
		}
		mode = result.Mode
		for _, match := range result.Items {
			items = append(items, match.Observation)
			scores[match.Observation.ID] = match.Score
		}
	}
	public := make([]map[string]any, 0, len(items))
	for _, item := range items {
		entry := publicMemory(item)
		if score, ok := scores[item.ID]; ok {
			entry["score"] = score
		}
		delete(entry, "mediaPath")
		delete(entry, "embeddingModel")
		delete(entry, "redactionVersion")
		if photos && item.MediaStorageKey != "" {
			entry["mediaPath"] = base + item.ID + "/media"
		}
		if !location {
			for _, key := range []string{"latitude", "longitude", "locationAcquiredAt", "accuracyMeters"} {
				delete(entry, key)
			}
		}
		public = append(public, entry)
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"items": public, "photosShared": photos, "locationShared": location,
		"mode": mode, "query": query,
	})
}

// handleCaregiverConversations lets a linked caregiver read the user's past
// questions and answers, read-only, under the same "memories" permission as
// the saved observations: they are what the assistant saw and said. The
// permission is checked in the database on every request, so revoking it
// hides the history at once. The caregiver can never delete it.
func handleCaregiverConversations(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, userID string, fail func(error),
) {
	if !methodAllowed(w, r, http.MethodGet) {
		return
	}
	allowed, err := store.LinkAllows(r.Context(), actor, userID, "memories")
	if err != nil {
		fail(err)
		return
	}
	if !allowed {
		writeJSONError(w, http.StatusForbidden, "this person has not shared their memories with you")
		return
	}
	if activeConversationStore == nil {
		writeJSONError(w, http.StatusServiceUnavailable, "conversation history is unavailable")
		return
	}
	limit, offset := paginationValues(r.URL.Query())
	items, err := activeConversationStore.List(r.Context(), userID, limit, offset)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "conversation listing failed")
		return
	}
	// The face-blurred photo nearest to the frame each answer used, served
	// by the shared-memories photo route, only with the "photos" permission.
	photos, _ := store.LinkAllows(r.Context(), actor, userID, "photos")
	var matched map[string]photoMatch
	if photos {
		matched = nearestSharedPhotos(r.Context(), userID, items)
	}
	base := "/api/v1/account/caregiver/users/" + userID + "/memories/"
	public := make([]map[string]any, 0, len(items))
	for _, item := range items {
		entry := map[string]any{
			"id": item.ID, "createdAt": item.CreatedAt, "question": item.Question,
			"answer": item.Answer, "language": item.Language, "source": item.Source,
			"usedCloud": item.UsedCloud,
		}
		if match, ok := matched[item.ID]; ok {
			entry["photoPath"] = base + match.memoryID + "/media"
			entry["photoOffsetSeconds"] = match.offsetSeconds
		}
		public = append(public, entry)
	}
	writeDashboardJSON(w, http.StatusOK, map[string]any{
		"items": public, "limit": limit, "offset": offset, "photosShared": photos,
	})
}

// sharedPhotoWindow is how far a stored photo may be from the frame an answer
// used. Photos are stored when the scene changes, not for every question.
const sharedPhotoWindow = 30 * time.Second

type photoMatch struct {
	memoryID      string
	offsetSeconds int
}

// nearestSharedPhotos pairs each answer with the stored, face-redacted photo
// closest in time to the frame it used, within sharedPhotoWindow. Any error
// simply leaves the answers without photos.
func nearestSharedPhotos(ctx context.Context, userID string, turns []ConversationTurn) map[string]photoMatch {
	result := map[string]photoMatch{}
	if activeMemoryStore == nil {
		return result
	}
	oldest := time.Time{}
	for _, turn := range turns {
		if !turn.CapturedAt.IsZero() && (oldest.IsZero() || turn.CapturedAt.Before(oldest)) {
			oldest = turn.CapturedAt
		}
	}
	if oldest.IsZero() {
		return result
	}
	var photos []MemoryObservation
	for page := 0; page < 10; page++ {
		items, err := activeMemoryStore.List(ctx, userID, 100, page*100)
		if err != nil {
			return result
		}
		for _, item := range items {
			if item.MediaStorageKey != "" && item.MediaContentType == "image/jpeg" &&
				!item.FaceRedactedAt.IsZero() && item.RedactionVersion != "" {
				photos = append(photos, item)
			}
		}
		if len(items) < 100 || items[len(items)-1].CreatedAt.Before(oldest.Add(-sharedPhotoWindow)) {
			break
		}
	}
	for _, turn := range turns {
		if turn.CapturedAt.IsZero() {
			continue
		}
		best, bestGap := "", sharedPhotoWindow+time.Nanosecond
		offset := time.Duration(0)
		for _, photo := range photos {
			difference := photo.CreatedAt.Sub(turn.CapturedAt)
			gap := difference
			if gap < 0 {
				gap = -gap
			}
			if gap < bestGap {
				best, bestGap, offset = photo.ID, gap, difference
			}
		}
		if best != "" {
			result[turn.ID] = photoMatch{memoryID: best, offsetSeconds: int(offset.Round(time.Second) / time.Second)}
		}
	}
	return result
}
