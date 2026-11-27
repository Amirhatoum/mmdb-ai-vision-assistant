package main

import (
	"bytes"
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// The caregiver stream sends real JPEG frames from the person's vision
// session at several frames a second and ends when the permission goes.
func TestCaregiverCameraStreamSendsFramesAndStopsOnRevoke(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("stream-user@example.com", "user", "Rana")
	carerToken, carerID, _ := server.signup("stream-carer@example.com", "caregiver", "Maya")
	_, body := server.call(http.MethodPost, "/api/v1/account/links/invite", userToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/accept", carerToken, map[string]string{"code": body["code"].(string)})
	link := body["linkId"].(string)
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"shareCamera": true})
	base := "/api/v1/account/caregiver/users/" + userID + "/camera"
	server.call(http.MethodPost, base, carerToken, nil)
	server.call(http.MethodPost, "/api/v1/account/camera/"+carerID+"/accept", userToken, nil)

	session := newVisionSession(userID)
	defer unregisterVisionSession(session)
	frame := RawFrame{Width: 64, Height: 48, Pixels: bytes.Repeat([]byte{40, 90, 160}, 64*48)}
	stop := make(chan struct{})
	go func() {
		for {
			select {
			case <-stop:
				return
			case <-time.After(50 * time.Millisecond):
				session.updateLatestFrame(frame, time.Now().UTC())
			}
		}
	}()
	defer close(stop)

	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	request := httptest.NewRequest(http.MethodGet, base+"/stream", nil).WithContext(ctx)
	request.RemoteAddr = "10.9.9.9:1"
	request.Header.Set("Authorization", "Bearer "+carerToken)
	recorder := httptest.NewRecorder()
	server.mux.ServeHTTP(recorder, request)

	if !strings.HasPrefix(recorder.Header().Get("Content-Type"), "multipart/x-mixed-replace") {
		t.Fatalf("content type %q (status %d)", recorder.Header().Get("Content-Type"), recorder.Code)
	}
	frames := bytes.Count(recorder.Body.Bytes(), []byte("Content-Type: image/jpeg"))
	jpegs := bytes.Count(recorder.Body.Bytes(), []byte{0xFF, 0xD8, 0xFF})
	// About 8 per second for 2 s; allow scheduling slack.
	if frames < 8 || jpegs < frames {
		t.Fatalf("got %d frames (%d JPEG starts) in 2 s", frames, jpegs)
	}
	t.Logf("stream delivered %d frames in 2 s", frames)

	// Revoking the permission ends a new stream at once.
	server.call(http.MethodPut, "/api/v1/account/links/"+link+"/permissions", userToken, map[string]bool{"sosAlerts": true})
	if status, _ := server.call(http.MethodGet, base+"/stream", carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("stream after revoke: %d", status)
	}
}
