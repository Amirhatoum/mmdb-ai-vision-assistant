package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sync"
	"time"

	"github.com/jackc/pgx/v5"
)

const maximumConversationTurns = 2000

type ConversationTurn struct {
	ID         string    `json:"id"`
	OwnerID    string    `json:"ownerId"`
	CreatedAt  time.Time `json:"createdAt"`
	Question   string    `json:"question"`
	Answer     string    `json:"answer"`
	Language   string    `json:"language"`
	Source     string    `json:"source"`
	UsedCloud  bool      `json:"usedCloud"`
	CapturedAt time.Time `json:"capturedAt,omitempty"`
}

type ConversationStore interface {
	Save(context.Context, ConversationTurn) error
	List(context.Context, string, int, int) ([]ConversationTurn, error)
	DeleteAll(context.Context, string) (int64, error)
	Status() string
	Close()
}

var activeConversationStore ConversationStore

func initializeConversationStore() error {
	if databasePool != nil {
		activeConversationStore = &postgresConversationStore{}
		return nil
	}
	path := os.Getenv("MMDB_LOCAL_CONVERSATION_PATH")
	if path == "" {
		config, err := os.UserConfigDir()
		if err != nil {
			return fmt.Errorf("resolve local conversation directory: %w", err)
		}
		path = filepath.Join(config, "MMDBVision", "conversation-turns.json")
	}
	store, err := newLocalConversationStore(path)
	if err != nil {
		return err
	}
	activeConversationStore = store
	return nil
}

func closeConversationStore() {
	if activeConversationStore != nil {
		activeConversationStore.Close()
		activeConversationStore = nil
	}
}

func conversationStoreStatus() string {
	if activeConversationStore == nil {
		return "unavailable"
	}
	return activeConversationStore.Status()
}

func prepareConversation(turn ConversationTurn) (ConversationTurn, error) {
	if !validUUID(turn.OwnerID) {
		return turn, errors.New("invalid conversation owner")
	}
	turn.Question = cleanAssistantText(turn.Question, 500)
	turn.Answer = cleanAssistantText(turn.Answer, assistantAnswerLimit)
	turn.Source = cleanAssistantText(turn.Source, 120)
	if turn.Question == "" || turn.Answer == "" || turn.Source == "" {
		return turn, errors.New("conversation question, answer and source are required")
	}
	if turn.Language != "ar" {
		turn.Language = "en"
	}
	if turn.ID == "" {
		id, err := newMemoryID()
		if err != nil {
			return turn, err
		}
		turn.ID = id
	}
	if !validUUID(turn.ID) {
		return turn, errors.New("invalid conversation ID")
	}
	if turn.CreatedAt.IsZero() {
		turn.CreatedAt = time.Now().UTC()
	} else {
		turn.CreatedAt = turn.CreatedAt.UTC()
	}
	turn.CapturedAt = turn.CapturedAt.UTC()
	return turn, nil
}

type localConversationFile struct {
	Version int                `json:"version"`
	Turns   []ConversationTurn `json:"turns"`
}

type localConversationStore struct {
	mu    sync.Mutex
	path  string
	turns []ConversationTurn
}

func newLocalConversationStore(path string) (*localConversationStore, error) {
	full, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	store := &localConversationStore{path: full}
	data, err := os.ReadFile(full)
	if errors.Is(err, os.ErrNotExist) {
		return store, nil
	}
	if err != nil {
		return nil, err
	}
	var file localConversationFile
	if err := json.Unmarshal(data, &file); err != nil || file.Version != 1 || len(file.Turns) > maximumConversationTurns {
		return nil, errors.New("local conversation file is invalid")
	}
	store.turns = file.Turns
	return store, nil
}

func (*localConversationStore) Status() string { return "local-text" }
func (*localConversationStore) Close()         {}

func (s *localConversationStore) persistLocked() error {
	if err := os.MkdirAll(filepath.Dir(s.path), 0700); err != nil {
		return err
	}
	data, err := json.Marshal(localConversationFile{Version: 1, Turns: s.turns})
	if err != nil {
		return err
	}
	temporary, err := os.CreateTemp(filepath.Dir(s.path), ".conversation-turns-*.tmp")
	if err != nil {
		return err
	}
	name := temporary.Name()
	defer os.Remove(name)
	if err := temporary.Chmod(0600); err != nil {
		_ = temporary.Close()
		return err
	}
	if _, err := temporary.Write(data); err != nil {
		_ = temporary.Close()
		return err
	}
	if err := temporary.Sync(); err != nil {
		_ = temporary.Close()
		return err
	}
	if err := temporary.Close(); err != nil {
		return err
	}
	return os.Rename(name, s.path)
}

func (s *localConversationStore) Save(_ context.Context, turn ConversationTurn) error {
	prepared, err := prepareConversation(turn)
	if err != nil {
		return err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	s.turns = append(s.turns, prepared)
	if len(s.turns) > maximumConversationTurns {
		s.turns = s.turns[len(s.turns)-maximumConversationTurns:]
	}
	return s.persistLocked()
}

func (s *localConversationStore) List(_ context.Context, ownerID string, limit, offset int) ([]ConversationTurn, error) {
	if !validUUID(ownerID) {
		return nil, errors.New("invalid conversation owner")
	}
	if limit < 1 || limit > 100 {
		limit = 50
	}
	if offset < 0 {
		offset = 0
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	items := make([]ConversationTurn, 0)
	for index := len(s.turns) - 1; index >= 0; index-- {
		if s.turns[index].OwnerID == ownerID {
			items = append(items, s.turns[index])
		}
	}
	if offset >= len(items) {
		return []ConversationTurn{}, nil
	}
	end := offset + limit
	if end > len(items) {
		end = len(items)
	}
	return append([]ConversationTurn(nil), items[offset:end]...), nil
}

func (s *localConversationStore) DeleteAll(_ context.Context, ownerID string) (int64, error) {
	if !validUUID(ownerID) {
		return 0, errors.New("invalid conversation owner")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	kept := s.turns[:0]
	var deleted int64
	for _, turn := range s.turns {
		if turn.OwnerID == ownerID {
			deleted++
		} else {
			kept = append(kept, turn)
		}
	}
	s.turns = kept
	if deleted > 0 {
		return deleted, s.persistLocked()
	}
	return 0, nil
}

type postgresConversationStore struct{}

func (*postgresConversationStore) Status() string { return "postgres" }
func (*postgresConversationStore) Close()         {}

func (*postgresConversationStore) Save(ctx context.Context, turn ConversationTurn) error {
	prepared, err := prepareConversation(turn)
	if err != nil {
		return err
	}
	var capturedAt any
	if !prepared.CapturedAt.IsZero() {
		capturedAt = prepared.CapturedAt
	}
	return withUserTransaction(ctx, prepared.OwnerID, func(tx pgx.Tx) error {
		_, err := tx.Exec(ctx, `
			INSERT INTO conversation_turns (
				id, owner_id, created_at, question, answer, language,
				source, used_cloud, captured_at
			) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)`,
			prepared.ID, prepared.OwnerID, prepared.CreatedAt, prepared.Question,
			prepared.Answer, prepared.Language, prepared.Source, prepared.UsedCloud,
			capturedAt,
		)
		return err
	})
}

func (*postgresConversationStore) List(ctx context.Context, ownerID string, limit, offset int) ([]ConversationTurn, error) {
	if limit < 1 || limit > 100 {
		limit = 50
	}
	if offset < 0 {
		offset = 0
	}
	items := make([]ConversationTurn, 0, limit)
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		rows, err := tx.Query(ctx, `
			SELECT id::text, owner_id::text, created_at, question, answer,
			       language, source, used_cloud, captured_at
			FROM conversation_turns
			WHERE owner_id = $1
			ORDER BY created_at DESC, id DESC
			LIMIT $2 OFFSET $3`, ownerID, limit, offset)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item ConversationTurn
			var capturedAt *time.Time
			if err := rows.Scan(&item.ID, &item.OwnerID, &item.CreatedAt, &item.Question,
				&item.Answer, &item.Language, &item.Source, &item.UsedCloud,
				&capturedAt); err != nil {
				return err
			}
			if capturedAt != nil {
				item.CapturedAt = capturedAt.UTC()
			}
			items = append(items, item)
		}
		return rows.Err()
	})
	return items, err
}

func (*postgresConversationStore) DeleteAll(ctx context.Context, ownerID string) (int64, error) {
	var deleted int64
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		result, err := tx.Exec(ctx, `DELETE FROM conversation_turns WHERE owner_id = $1`, ownerID)
		if err == nil {
			deleted = result.RowsAffected()
		}
		return err
	})
	return deleted, err
}

func saveConversationTurn(ctx context.Context, turn ConversationTurn) {
	if activeConversationStore == nil {
		return
	}
	if err := activeConversationStore.Save(ctx, turn); err != nil && ctx.Err() == nil {
		fmt.Println("Conversation history save failed:", err)
	}
}
