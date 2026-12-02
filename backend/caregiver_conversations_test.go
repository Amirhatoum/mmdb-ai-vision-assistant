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
