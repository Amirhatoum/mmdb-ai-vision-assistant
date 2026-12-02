package main

import (
	"context"
	"net/http"
	"path/filepath"
	"testing"
	"time"
)

func TestCaregiverSeesSharedConversationsOnly(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("conv-user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("conv-carer@example.com", "caregiver", "Maya")
	strangerToken, _, _ := server.signup("conv-stranger@example.com", "caregiver", "Sami")

	store, err := newLocalConversationStore(filepath.Join(t.TempDir(), "turns.json"))
	if err != nil {
		t.Fatal(err)
	}
	previous := activeConversationStore
	activeConversationStore = store
	t.Cleanup(func() { activeConversationStore = previous })
	if err := store.Save(context.Background(), ConversationTurn{
		ID: "11111111-1111-4111-8111-111111111111", OwnerID: userID, CreatedAt: time.Now().UTC(),
		Question: "where is the mouse", Answer: "On the table.", Language: "en", Source: "gemini",
	}); err != nil {
		t.Fatal(err)
	}

	_, body := server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", carerToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": body["code"].(string)})
	linkID := body["linkId"].(string)
	path := "/api/v1/account/caregiver/users/" + userID + "/conversations"

	server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken, map[string]bool{"sosAlerts": true})
	if status, _ := server.call(http.MethodGet, path, carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("conversations without permission: %d", status)
	}

	server.call(http.MethodPut, "/api/v1/account/links/"+linkID+"/permissions", userToken,
		map[string]bool{"sosAlerts": true, "shareMemories": true})
	status, body := server.call(http.MethodGet, path, carerToken, nil)
	if status != http.StatusOK {
		t.Fatalf("shared conversations: %d %v", status, body)
	}
	items := body["items"].([]any)
	if len(items) != 1 || items[0].(map[string]any)["answer"] != "On the table." {
		t.Fatalf("items: %v", items)
	}
	if _, leaked := items[0].(map[string]any)["ownerId"]; leaked {
		t.Fatalf("owner id exposed: %v", items[0])
	}
	if status, _ := server.call(http.MethodGet, path, strangerToken, nil); status != http.StatusForbidden {
		t.Fatalf("stranger read conversations: %d", status)
	}
	if status, _ := server.call(http.MethodDelete, path, carerToken, nil); status != http.StatusMethodNotAllowed {
		t.Fatalf("caregiver could delete: %d", status)
	}

	server.call(http.MethodPut, "/api/v1/account/links/"+linkID+"/permissions", userToken, map[string]bool{"sosAlerts": true})
	if status, _ := server.call(http.MethodGet, path, carerToken, nil); status != http.StatusForbidden {
		t.Fatalf("conversations still shown after revoke: %d", status)
	}
}

func TestSharedAnswersCarryTheNearestBlurredPhoto(t *testing.T) {
	server := newAccountTestServer(t)
	userToken, userID, _ := server.signup("photo-user@example.com", "user", "Rana")
	carerToken, _, _ := server.signup("photo-carer@example.com", "caregiver", "Maya")

	frameAt := time.Now().UTC().Add(-10 * time.Minute).Truncate(time.Second)
	conversations, err := newLocalConversationStore(filepath.Join(t.TempDir(), "turns.json"))
	if err != nil {
		t.Fatal(err)
	}
	memories, err := newLocalMemoryStore(filepath.Join(t.TempDir(), "memories.json"))
	if err != nil {
		t.Fatal(err)
	}
	previousConversations, previousMemories := activeConversationStore, activeMemoryStore
	activeConversationStore, activeMemoryStore = conversations, memories
	t.Cleanup(func() { activeConversationStore, activeMemoryStore = previousConversations, previousMemories })

	for _, turn := range []ConversationTurn{
		{ID: "11111111-1111-4111-8111-111111111111", OwnerID: userID, CreatedAt: frameAt.Add(2 * time.Second),
			Question: "what is on the table", Answer: "A plate and a spoon.", Language: "en", Source: "gemini", CapturedAt: frameAt},
		{ID: "22222222-2222-4222-8222-222222222222", OwnerID: userID, CreatedAt: frameAt.Add(-time.Hour),
			Question: "what time is it", Answer: "It is ten.", Language: "en", Source: "local:time", CapturedAt: frameAt.Add(-time.Hour)},
	} {
		if err := conversations.Save(context.Background(), turn); err != nil {
			t.Fatal(err)
		}
	}
	for _, photo := range []MemoryObservation{
		{OwnerID: userID, Summary: "Observed plate.", Source: "test", CreatedAt: frameAt.Add(3 * time.Second),
			MediaStorageKey: "near.jpg", MediaContentType: "image/jpeg", FaceRedactedAt: frameAt, RedactionVersion: "yunet"},
		{OwnerID: userID, Summary: "Observed chair.", Source: "test", CreatedAt: frameAt.Add(5 * time.Minute),
			MediaStorageKey: "far.jpg", MediaContentType: "image/jpeg", FaceRedactedAt: frameAt, RedactionVersion: "yunet"},
	} {
		if _, err := memories.Save(context.Background(), photo); err != nil {
			t.Fatal(err)
		}
	}
	listed, _ := memories.List(context.Background(), userID, 10, 0)
	nearID := ""
	for _, item := range listed {
		if item.Summary == "Observed plate." {
			nearID = item.ID
		}
	}
	if nearID == "" || listed[0].MediaStorageKey == "" {
		t.Fatalf("photo fixture not stored: %#v", listed)
	}

	_, body := server.call(http.MethodPost, "/api/v1/account/links/caregiver-code", carerToken, nil)
	_, body = server.call(http.MethodPost, "/api/v1/account/links/redeem", userToken, map[string]string{"code": body["code"].(string)})
	linkID := body["linkId"].(string)
	path := "/api/v1/account/caregiver/users/" + userID + "/conversations"

	// Memories without photos: answers only.
	server.call(http.MethodPost, "/api/v1/account/links/"+linkID+"/approve", userToken, map[string]bool{"shareMemories": true})
	_, body = server.call(http.MethodGet, path, carerToken, nil)
	for _, item := range body["items"].([]any) {
		if _, shown := item.(map[string]any)["photoPath"]; shown {
			t.Fatalf("photo shown without the photos permission: %v", item)
		}
	}

	server.call(http.MethodPut, "/api/v1/account/links/"+linkID+"/permissions", userToken,
		map[string]bool{"shareMemories": true, "sharePhotos": true})
	_, body = server.call(http.MethodGet, path, carerToken, nil)
	byQuestion := map[string]map[string]any{}
	for _, item := range body["items"].([]any) {
		entry := item.(map[string]any)
		byQuestion[entry["question"].(string)] = entry
	}
	table := byQuestion["what is on the table"]
	if table["photoPath"] != "/api/v1/account/caregiver/users/"+userID+"/memories/"+nearID+"/media" || table["photoOffsetSeconds"] != float64(3) {
		t.Fatalf("nearest photo not attached: %v", table)
	}
	if _, shown := byQuestion["what time is it"]["photoPath"]; shown {
		t.Fatalf("photo attached beyond the window: %v", byQuestion["what time is it"])
	}
}
