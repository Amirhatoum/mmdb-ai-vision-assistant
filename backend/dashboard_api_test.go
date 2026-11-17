package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"testing"
	"time"
)

func dashboardRequest(method, target, ownerID string) *http.Request {
	request := httptest.NewRequest(method, target, nil)
	return request.WithContext(context.WithValue(request.Context(), userIDContextKey, ownerID))
}

func TestDashboardMemoriesReturnsOnlyAuthenticatedOwner(t *testing.T) {
	store, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memories.json"))
	if err != nil {
		t.Fatal(err)
	}
	for _, observation := range []MemoryObservation{
		{OwnerID: memoryOwnerOne, Summary: "Observed keys on a desk.", ObjectLabels: []string{"keys"}, Source: "test"},
		{OwnerID: memoryOwnerTwo, Summary: "Observed a private wallet.", ObjectLabels: []string{"wallet"}, Source: "test"},
	} {
		if _, err := store.Save(context.Background(), observation); err != nil {
			t.Fatal(err)
		}
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })

	response := httptest.NewRecorder()
	dashboardAPIHandler(response, dashboardRequest(http.MethodGet, "/api/v1/memories", memoryOwnerOne))
	if response.Code != http.StatusOK {
		t.Fatalf("unexpected status %d: %s", response.Code, response.Body.String())
	}
	var payload struct {
		Items []MemoryObservation `json:"items"`
	}
	if err := json.Unmarshal(response.Body.Bytes(), &payload); err != nil {
		t.Fatal(err)
	}
	if len(payload.Items) != 1 || payload.Items[0].Summary != "Observed keys on a desk." {
		t.Fatalf("dashboard leaked or omitted owner data: %#v", payload.Items)
	}
}

func TestDashboardLiveFrameRequiresExplicitCurrentConsent(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	t.Cleanup(session.close)
	session.updateLatestFrame(RawFrame{Width: 1, Height: 1, Pixels: []byte{10, 20, 30}}, time.Now().UTC())

	withoutConsent := httptest.NewRecorder()
	dashboardAPIHandler(withoutConsent, dashboardRequest(
		http.MethodGet,
		"/api/v1/live/frame?sessionId="+session.sessionID,
		memoryOwnerOne,
	))
	if withoutConsent.Code != http.StatusNotFound {
		t.Fatalf("unconsented live frame returned status %d", withoutConsent.Code)
	}

	session.setLiveViewConsent(true)
	withConsent := httptest.NewRecorder()
	dashboardAPIHandler(withConsent, dashboardRequest(
		http.MethodGet,
		"/api/v1/live/frame?sessionId="+session.sessionID,
		memoryOwnerOne,
	))
	if withConsent.Code != http.StatusOK || withConsent.Header().Get("Content-Type") != "image/jpeg" ||
		len(withConsent.Body.Bytes()) == 0 {
		t.Fatalf("consented frame failed: status=%d type=%q bytes=%d", withConsent.Code,
			withConsent.Header().Get("Content-Type"), len(withConsent.Body.Bytes()))
	}
}
