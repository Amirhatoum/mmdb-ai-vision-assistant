package main

import (
	"context"
	"path/filepath"
	"testing"
	"time"
)

func TestLocalConversationStorePersistsAndIsolatesUsers(t *testing.T) {
	path := filepath.Join(t.TempDir(), "conversations.json")
	store, err := newLocalConversationStore(path)
	if err != nil {
		t.Fatal(err)
	}
	for _, turn := range []ConversationTurn{
		{
			OwnerID: memoryOwnerOne, Question: "What is ahead?",
			Answer: "A chair is in the center.", Language: "en", Source: "local:yolo",
		},
		{
			OwnerID: memoryOwnerTwo, Question: "Read the sign",
			Answer: "The sign says exit.", Language: "en", Source: "local:ocr",
		},
	} {
		if err := store.Save(context.Background(), turn); err != nil {
			t.Fatal(err)
		}
	}

	reopened, err := newLocalConversationStore(path)
	if err != nil {
		t.Fatal(err)
	}
	items, err := reopened.List(context.Background(), memoryOwnerOne, 10, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(items) != 1 || items[0].Question != "What is ahead?" ||
		items[0].OwnerID != memoryOwnerOne {
		t.Fatalf("unexpected isolated history: %#v", items)
	}
	deleted, err := reopened.DeleteAll(context.Background(), memoryOwnerOne)
	if err != nil || deleted != 1 {
		t.Fatalf("delete failed: deleted=%d err=%v", deleted, err)
	}
	other, err := reopened.List(context.Background(), memoryOwnerTwo, 10, 0)
	if err != nil || len(other) != 1 {
		t.Fatalf("other owner history was affected: %#v err=%v", other, err)
	}
}

func TestPrepareConversationNormalizesLanguageAndTime(t *testing.T) {
	turn, err := prepareConversation(ConversationTurn{
		OwnerID: memoryOwnerOne, Question: "  what   is ahead ",
		Answer: " a chair ", Language: "fr", Source: "local:yolo",
	})
	if err != nil {
		t.Fatal(err)
	}
	if turn.Language != "en" || turn.Question != "what is ahead" ||
		turn.Answer != "a chair" || time.Since(turn.CreatedAt) > time.Second {
		t.Fatalf("unexpected prepared turn: %#v", turn)
	}
}
