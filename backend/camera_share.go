package main

import (
	"net/http"
	"strconv"
	"sync"
	"time"
)

// Caregiver live camera view. Three things must all hold for a caregiver to
// receive a frame:
//   1. the link is active with the "camera" permission (checked in the
//      database on every frame, so revoking it stops the view at once);
//   2. the person said yes on the phone to this caregiver's request (kept
//      here in memory; ends when either side stops, after
//      cameraShareMaximum, or when the backend restarts);
//   3. the person's assistant is running, so the camera is already on. The
//      caregiver can never turn the camera on.
// Frames are the ones the vision session already receives over WebRTC; no
// second capture is made on the phone.

const (
	cameraRequestTimeout = 60 * time.Second
	cameraShareMaximum   = time.Hour
	cameraFrameMaxAge    = 3 * time.Second
)

type cameraShare struct {
	UserID        string
	CaregiverID   string
	CaregiverName string
	State         string // requested, sharing, declined
	CreatedAt     time.Time
	UpdatedAt     time.Time
}

var cameraShares = struct {
	sync.Mutex
	byKey map[string]*cameraShare
}{byKey: map[string]*cameraShare{}}

func cameraKey(userID, caregiverID string) string { return userID + "|" + caregiverID }

func expireCameraSharesLocked(now time.Time) {
	for key, share := range cameraShares.byKey {
		switch {
		case share.State == "requested" && now.Sub(share.UpdatedAt) > cameraRequestTimeout,
			share.State == "sharing" && now.Sub(share.UpdatedAt) > cameraShareMaximum,
			share.State == "declined" && now.Sub(share.UpdatedAt) > 2*time.Minute:
			delete(cameraShares.byKey, key)
		}
	}
}

func cameraShareState(userID, caregiverID string, now time.Time) string {
	cameraShares.Lock()
	defer cameraShares.Unlock()
	expireCameraSharesLocked(now)
	if share := cameraShares.byKey[cameraKey(userID, caregiverID)]; share != nil {
		return share.State
	}
	return "none"
}

func endCameraShare(userID, caregiverID string) {
	cameraShares.Lock()
	defer cameraShares.Unlock()
	delete(cameraShares.byKey, cameraKey(userID, caregiverID))
}

// pendingCameraRequest is the oldest request waiting for the person's answer.
func pendingCameraRequest(userID string, now time.Time) map[string]any {
	cameraShares.Lock()
	defer cameraShares.Unlock()
	expireCameraSharesLocked(now)
	var oldest *cameraShare
	for _, share := range cameraShares.byKey {
		if share.UserID == userID && share.State == "requested" &&
			(oldest == nil || share.CreatedAt.Before(oldest.CreatedAt)) {
			oldest = share
		}
	}
	if oldest == nil {
		return nil
	}
	return map[string]any{"caregiverId": oldest.CaregiverID, "caregiverName": oldest.CaregiverName,
		"requestedAt": oldest.CreatedAt}
}

func cameraSharingNames(userID string, now time.Time) []map[string]string {
	cameraShares.Lock()
	defer cameraShares.Unlock()
	expireCameraSharesLocked(now)
	names := []map[string]string{}
	for _, share := range cameraShares.byKey {
		if share.UserID == userID && share.State == "sharing" {
			names = append(names, map[string]string{"caregiverId": share.CaregiverID, "caregiverName": share.CaregiverName})
		}
	}
	return names
}

// handleCaregiverCamera: GET state, POST request, DELETE stop, GET frame.
func handleCaregiverCamera(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, userID string, rest []string,
	fail func(error),
) {
	ctx := r.Context()
	allowed, err := store.LinkAllows(ctx, actor, userID, "camera")
	if err != nil {
		fail(err)
		return
	}
	if !allowed {
		endCameraShare(userID, actor)
		writeJSONError(w, http.StatusForbidden, "this person has not allowed you to view their camera")
		return
	}
	now := time.Now().UTC()
	if len(rest) == 1 && rest[0] == "frame" {
		if !methodAllowed(w, r, http.MethodGet) {
			return
		}
		if cameraShareState(userID, actor, now) != "sharing" {
			writeJSONError(w, http.StatusForbidden, "the person has not accepted camera sharing")
			return
		}
		for _, session := range activeVisionSessions(userID) {
			session.stateMu.RLock()
			frame, capturedAt := session.latestFrame, session.latestFrameAt
			session.stateMu.RUnlock()
			if capturedAt.IsZero() || now.Sub(capturedAt) > cameraFrameMaxAge {
				continue
			}
			data, err := encodeSelectedFrame(frame)
			if err != nil {
				writeJSONError(w, http.StatusServiceUnavailable, "live frame encoding failed")
				return
			}
			w.Header().Set("Content-Type", "image/jpeg")
			w.Header().Set("Cache-Control", "no-store")
			w.Header().Set("X-MMDB-Captured-At", capturedAt.Format(time.RFC3339Nano))
			w.Header().Set("Content-Length", strconv.Itoa(len(data)))
			w.WriteHeader(http.StatusOK)
			_, _ = w.Write(data)
			return
		}
		writeJSONError(w, http.StatusNotFound, "the camera is not on right now")
		return
	}
	if len(rest) != 0 || !methodAllowed(w, r, http.MethodGet, http.MethodPost, http.MethodDelete) {
		if len(rest) != 0 {
			writeJSONError(w, http.StatusNotFound, "API route not found")
		}
		return
	}
	switch r.Method {
	case http.MethodPost:
		name := "Your caregiver"
		if links, err := store.Links(ctx, actor); err == nil {
			for _, link := range links {
				if link.UserID == userID && link.CaregiverName != nil && *link.CaregiverName != "" {
					name = *link.CaregiverName
				}
			}
		}
		cameraShares.Lock()
		expireCameraSharesLocked(now)
		key := cameraKey(userID, actor)
		share := cameraShares.byKey[key]
		if share == nil || share.State == "declined" {
			share = &cameraShare{UserID: userID, CaregiverID: actor, CaregiverName: name,
				State: "requested", CreatedAt: now, UpdatedAt: now}
			cameraShares.byKey[key] = share
		}
		state := share.State
		cameraShares.Unlock()
		writeDashboardJSON(w, http.StatusOK, map[string]any{"state": state})
	case http.MethodDelete:
		endCameraShare(userID, actor)
		writeDashboardJSON(w, http.StatusOK, map[string]any{"state": "none"})
	default:
		_, active, _ := presenceOf(userID, now)
		writeDashboardJSON(w, http.StatusOK, map[string]any{
			"state": cameraShareState(userID, actor, now), "cameraOn": active && len(activeVisionSessions(userID)) > 0,
		})
	}
}

// handleUserCamera: the person answers a request or stops sharing.
//   POST camera/{caregiverId}/accept | decline, DELETE camera (stop all),
//   DELETE camera/{caregiverId}.
func handleUserCamera(
	w http.ResponseWriter, r *http.Request, store accountStore, actor, role string, rest []string,
	fail func(error),
) {
	if role != accountRoleUser {
		writeJSONError(w, http.StatusForbidden, errAccountForbidden.Error())
		return
	}
	now := time.Now().UTC()
	switch {
	case len(rest) == 0:
		if !methodAllowed(w, r, http.MethodDelete) {
			return
		}
		cameraShares.Lock()
		for key, share := range cameraShares.byKey {
			if share.UserID == actor {
				delete(cameraShares.byKey, key)
			}
		}
		cameraShares.Unlock()
		writeDashboardJSON(w, http.StatusOK, map[string]any{"sharing": false})
	case len(rest) == 1 && validUUID(rest[0]):
		if !methodAllowed(w, r, http.MethodDelete) {
			return
		}
		endCameraShare(actor, rest[0])
		writeDashboardJSON(w, http.StatusOK, map[string]any{"sharing": false})
	case len(rest) == 2 && validUUID(rest[0]) && (rest[1] == "accept" || rest[1] == "decline"):
		if !methodAllowed(w, r, http.MethodPost) {
			return
		}
		if rest[1] == "accept" {
			permitted, err := store.LinkedCaregivers(r.Context(), actor, "camera")
			if err != nil {
				fail(err)
				return
			}
			allowed := false
			for _, id := range permitted {
				allowed = allowed || id == rest[0]
			}
			if !allowed {
				endCameraShare(actor, rest[0])
				writeJSONError(w, http.StatusForbidden, "camera sharing is not allowed for this caregiver")
				return
			}
		}
		cameraShares.Lock()
		expireCameraSharesLocked(now)
		share := cameraShares.byKey[cameraKey(actor, rest[0])]
		if share == nil || share.State != "requested" {
			cameraShares.Unlock()
			writeJSONError(w, http.StatusNotFound, "no camera request from this caregiver")
			return
		}
		if rest[1] == "accept" {
			share.State = "sharing"
		} else {
			share.State = "declined"
		}
		share.UpdatedAt = now
		state := share.State
		cameraShares.Unlock()
		writeDashboardJSON(w, http.StatusOK, map[string]any{"state": state})
	default:
		writeJSONError(w, http.StatusNotFound, "API route not found")
	}
}
