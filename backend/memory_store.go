package main

import (
	"context"
	"crypto/rand"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"math"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/jackc/pgx/v5"
)

const (
	defaultMemoryRetentionDays = 30
	maximumLocalMemories       = 5000
	maximumOwnerMemories       = 1000
)

type MemoryObservation struct {
	ID                 string     `json:"id"`
	OwnerID            string     `json:"ownerId"`
	CreatedAt          time.Time  `json:"createdAt"`
	ExpiresAt          time.Time  `json:"expiresAt"`
	Summary            string     `json:"summary"`
	ObjectLabels       []string   `json:"objectLabels"`
	ExtractedText      string     `json:"extractedText,omitempty"`
	SceneDescription   string     `json:"sceneDescription,omitempty"`
	Source             string     `json:"source"`
	ObservationHash    string     `json:"observationHash"`
	Embedding          []float64  `json:"embedding,omitempty"`
	EmbeddingModel     string     `json:"embeddingModel,omitempty"`
	Latitude           *float64   `json:"latitude,omitempty"`
	Longitude          *float64   `json:"longitude,omitempty"`
	AccuracyMeters     *float64   `json:"accuracyMeters,omitempty"`
	LocationAcquiredAt *time.Time `json:"locationAcquiredAt,omitempty"`
	LocationStatus     string     `json:"locationStatus"`
	MediaStorageKey    string     `json:"mediaStorageKey,omitempty"`
	MediaContentType   string     `json:"mediaContentType,omitempty"`
	FaceRedactedAt     time.Time  `json:"faceRedactedAt,omitempty"`
	RedactionVersion   string     `json:"redactionVersion,omitempty"`
	ProtectedMedia     []byte     `json:"-"`
}

type MemoryMatch struct {
	Observation MemoryObservation `json:"observation"`
	Score       float64           `json:"score"`
}

type MemorySearchResult struct {
	Mode  string        `json:"mode"`
	Items []MemoryMatch `json:"items"`
}

type MemoryStore interface {
	Save(context.Context, MemoryObservation) (bool, error)
	List(context.Context, string, int, int) ([]MemoryObservation, error)
	Get(context.Context, string, string) (MemoryObservation, bool, error)
	Search(context.Context, string, string, []float64, string, int) (MemorySearchResult, error)
	Delete(context.Context, string, string) (bool, error)
	DeleteMedia(context.Context, string, string) (bool, error)
	DeleteLocation(context.Context, string, string) (bool, error)
	DeleteAll(context.Context, string) (int64, error)
	Status() string
	Close()
}

var activeMemoryStore MemoryStore

func memoryRetention() time.Duration {
	days := integerEnvironment(
		"MMDB_MEMORY_RETENTION_DAYS",
		defaultMemoryRetentionDays,
		1,
		365,
	)
	return time.Duration(days) * 24 * time.Hour
}

func initializeMemoryStore() error {
	if databasePool != nil {
		activeMemoryStore = &postgresMemoryStore{}
		return nil
	}

	path := strings.TrimSpace(os.Getenv("MMDB_LOCAL_MEMORY_PATH"))
	if path == "" {
		config, err := os.UserConfigDir()
		if err != nil {
			return fmt.Errorf("resolve local memory directory: %w", err)
		}
		path = filepath.Join(config, "MMDBVision", "visual-observations.json")
	}
	store, err := newLocalMemoryStore(path)
	if err != nil {
		return err
	}
	activeMemoryStore = store
	return nil
}

func closeMemoryStore() {
	if activeMemoryStore != nil {
		activeMemoryStore.Close()
		activeMemoryStore = nil
	}
}

func memoryStoreStatus() string {
	if activeMemoryStore == nil {
		return "unavailable"
	}
	return activeMemoryStore.Status()
}

func newMemoryID() (string, error) {
	data := make([]byte, 16)
	if _, err := rand.Read(data); err != nil {
		return "", err
	}
	data[6] = (data[6] & 0x0f) | 0x40
	data[8] = (data[8] & 0x3f) | 0x80
	return fmt.Sprintf(
		"%x-%x-%x-%x-%x",
		data[0:4], data[4:6], data[6:8], data[8:10], data[10:16],
	), nil
}

func prepareMemory(observation MemoryObservation) (MemoryObservation, error) {
	if !validUUID(observation.OwnerID) {
		return observation, errors.New("invalid memory owner")
	}
	observation.Summary = cleanAssistantText(observation.Summary, 1200)
	observation.ExtractedText = cleanAssistantText(observation.ExtractedText, 1800)
	observation.SceneDescription = cleanAssistantText(observation.SceneDescription, 1200)
	observation.Source = cleanAssistantText(observation.Source, 120)
	if observation.Summary == "" || observation.Source == "" {
		return observation, errors.New("memory summary and source are required")
	}
	labels := make([]string, 0, len(observation.ObjectLabels))
	seen := make(map[string]bool)
	for _, label := range observation.ObjectLabels {
		label = strings.ToLower(cleanAssistantText(label, 100))
		if label != "" && !seen[label] && len(labels) < 50 {
			seen[label] = true
			labels = append(labels, label)
		}
	}
	observation.ObjectLabels = labels
	if observation.ID == "" {
		id, err := newMemoryID()
		if err != nil {
			return observation, err
		}
		observation.ID = id
	}
	if !validUUID(observation.ID) {
		return observation, errors.New("invalid memory ID")
	}
	if observation.CreatedAt.IsZero() {
		observation.CreatedAt = time.Now().UTC()
	} else {
		observation.CreatedAt = observation.CreatedAt.UTC()
	}
	if observation.ExpiresAt.IsZero() {
		observation.ExpiresAt = observation.CreatedAt.Add(memoryRetention())
	} else {
		observation.ExpiresAt = observation.ExpiresAt.UTC()
	}
	if len(observation.Embedding) != 0 && len(observation.Embedding) != 768 {
		return observation, errors.New("memory embedding must contain 768 values")
	}
	for _, value := range observation.Embedding {
		if math.IsNaN(value) || math.IsInf(value, 0) {
			return observation, errors.New("memory embedding contains an invalid value")
		}
	}
	if len(observation.Embedding) == 0 {
		observation.EmbeddingModel = ""
	} else if observation.EmbeddingModel == "" {
		return observation, errors.New("embedding model is required")
	}
	if observation.LocationStatus == "" {
		observation.LocationStatus = "not_requested"
	}
	switch observation.LocationStatus {
	case "available":
		if observation.Latitude == nil || observation.Longitude == nil ||
			observation.LocationAcquiredAt == nil {
			return observation, errors.New("available memory location is incomplete")
		}
		if math.IsNaN(*observation.Latitude) || math.IsInf(*observation.Latitude, 0) ||
			*observation.Latitude < -90 || *observation.Latitude > 90 ||
			math.IsNaN(*observation.Longitude) || math.IsInf(*observation.Longitude, 0) ||
			*observation.Longitude < -180 || *observation.Longitude > 180 {
			return observation, errors.New("memory location coordinates are invalid")
		}
		if observation.AccuracyMeters != nil &&
			(math.IsNaN(*observation.AccuracyMeters) || math.IsInf(*observation.AccuracyMeters, 0) ||
				*observation.AccuracyMeters < 0 || *observation.AccuracyMeters > 100000) {
			return observation, errors.New("memory location accuracy is invalid")
		}
		acquiredAt := observation.LocationAcquiredAt.UTC()
		observation.LocationAcquiredAt = &acquiredAt
	case "not_requested", "unavailable", "deleted":
		if observation.Latitude != nil || observation.Longitude != nil ||
			observation.AccuracyMeters != nil || observation.LocationAcquiredAt != nil {
			return observation, errors.New("memory location metadata conflicts with its status")
		}
	default:
		return observation, errors.New("memory location status is invalid")
	}
	if len(observation.ProtectedMedia) > 5*1024*1024 {
		return observation, errors.New("protected memory image exceeds 5 MiB")
	}
	if len(observation.ProtectedMedia) > 0 {
		if observation.MediaContentType != "image/jpeg" ||
			observation.FaceRedactedAt.IsZero() || observation.RedactionVersion == "" {
			return observation, errors.New("protected memory image is missing privacy metadata")
		}
	}
	if observation.MediaStorageKey != "" &&
		(observation.MediaContentType != "image/jpeg" ||
			observation.FaceRedactedAt.IsZero() || observation.RedactionVersion == "") {
		return observation, errors.New("stored memory image is missing privacy metadata")
	}
	hashInput := strings.ToLower(strings.Join([]string{
		observation.Source,
		observation.Summary,
		strings.Join(observation.ObjectLabels, ","),
		observation.ExtractedText,
		observation.SceneDescription,
	}, "|"))
	digest := sha256.Sum256([]byte(hashInput))
	observation.ObservationHash = hex.EncodeToString(digest[:])
	return observation, nil
}

type localMemoryFile struct {
	Version      int                 `json:"version"`
	Observations []MemoryObservation `json:"observations"`
}

type localMemoryStore struct {
	mu           sync.Mutex
	path         string
	observations []MemoryObservation
}

func newLocalMemoryStore(path string) (*localMemoryStore, error) {
	full, err := filepath.Abs(path)
	if err != nil {
		return nil, err
	}
	store := &localMemoryStore{path: full}
	if err := store.load(); err != nil {
		return nil, err
	}
	return store, nil
}

func (s *localMemoryStore) Status() string { return "local-text" }
func (s *localMemoryStore) Close()         {}

func (s *localMemoryStore) load() error {
	data, err := os.ReadFile(s.path)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	if err != nil {
		return fmt.Errorf("read local memory: %w", err)
	}
	if len(data) > 25*1024*1024 {
		return errors.New("local memory file exceeds 25 MiB")
	}
	var file localMemoryFile
	if err := json.Unmarshal(data, &file); err != nil {
		return fmt.Errorf("parse local memory: %w", err)
	}
	if file.Version != 1 || len(file.Observations) > maximumLocalMemories {
		return errors.New("local memory file is invalid")
	}
	now := time.Now().UTC()
	loaded := len(file.Observations)
	expiredMediaKeys := make([]string, 0)
	for _, item := range file.Observations {
		if validUUID(item.OwnerID) && item.ExpiresAt.After(now) {
			if item.LocationStatus == "" {
				item.LocationStatus = "not_requested"
			}
			s.observations = append(s.observations, item)
		} else {
			expiredMediaKeys = append(expiredMediaKeys, item.MediaStorageKey)
		}
	}
	if len(s.observations) != loaded {
		if err := s.persistLocked(); err != nil {
			return err
		}
		removeProtectedMediaKeys(expiredMediaKeys)
	}
	return nil
}

func (s *localMemoryStore) persistLocked() error {
	directory := filepath.Dir(s.path)
	if err := os.MkdirAll(directory, 0700); err != nil {
		return err
	}
	data, err := json.Marshal(localMemoryFile{
		Version: 1, Observations: s.observations,
	})
	if err != nil {
		return err
	}
	temporary, err := os.CreateTemp(directory, ".visual-observations-*.tmp")
	if err != nil {
		return err
	}
	temporaryPath := temporary.Name()
	cleanup := true
	defer func() {
		_ = temporary.Close()
		if cleanup {
			_ = os.Remove(temporaryPath)
		}
	}()
	if err := temporary.Chmod(0600); err != nil {
		return err
	}
	if _, err := temporary.Write(data); err != nil {
		return err
	}
	if err := temporary.Sync(); err != nil {
		return err
	}
	if err := temporary.Close(); err != nil {
		return err
	}
	if err := os.Rename(temporaryPath, s.path); err != nil {
		return err
	}
	cleanup = false
	return nil
}

func (s *localMemoryStore) purgeExpiredLocked(now time.Time) []string {
	kept := s.observations[:0]
	mediaKeys := make([]string, 0)
	for _, item := range s.observations {
		if item.ExpiresAt.After(now) {
			kept = append(kept, item)
		} else {
			mediaKeys = append(mediaKeys, item.MediaStorageKey)
		}
	}
	s.observations = kept
	return mediaKeys
}

func (s *localMemoryStore) Save(
	_ context.Context,
	observation MemoryObservation,
) (bool, error) {
	prepared, err := prepareMemory(observation)
	if err != nil {
		return false, err
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	original := append([]MemoryObservation(nil), s.observations...)
	now := time.Now().UTC()
	removedMediaKeys := s.purgeExpiredLocked(now)
	ownerCount := 0
	for _, item := range s.observations {
		if item.OwnerID == prepared.OwnerID {
			ownerCount++
			if item.ObservationHash == prepared.ObservationHash &&
				now.Sub(item.CreatedAt) < 10*time.Minute {
				if len(removedMediaKeys) > 0 {
					if err := s.persistLocked(); err != nil {
						s.observations = original
						return false, err
					}
					removeProtectedMediaKeys(removedMediaKeys)
				}
				return false, nil
			}
		}
	}
	if ownerCount >= maximumOwnerMemories {
		for index, item := range s.observations {
			if item.OwnerID == prepared.OwnerID {
				removedMediaKeys = append(removedMediaKeys, item.MediaStorageKey)
				s.observations = append(s.observations[:index], s.observations[index+1:]...)
				break
			}
		}
	}
	prepared, mediaCreated, err := persistProtectedMedia(prepared)
	if err != nil {
		return false, err
	}
	s.observations = append(s.observations, prepared)
	if len(s.observations) > maximumLocalMemories {
		for _, item := range s.observations[:len(s.observations)-maximumLocalMemories] {
			removedMediaKeys = append(removedMediaKeys, item.MediaStorageKey)
		}
		s.observations = s.observations[len(s.observations)-maximumLocalMemories:]
	}
	if err := s.persistLocked(); err != nil {
		s.observations = original
		if mediaCreated {
			removeProtectedMedia(prepared.MediaStorageKey)
		}
		return false, err
	}
	removeProtectedMediaKeys(removedMediaKeys)
	return true, nil
}

func memoryTokens(value string) map[string]bool {
	value = strings.ToLower(value)
	words := strings.FieldsFunc(value, func(r rune) bool {
		return !unicode.IsLetter(r) && !unicode.IsDigit(r)
	})
	result := make(map[string]bool)
	aliases := map[string][]string{
		"bag": {"backpack"}, "backpack": {"bag"},
		"حقيبة": {"backpack", "bag"}, "شنطة": {"backpack", "bag"},
	}
	for _, word := range words {
		if len([]rune(word)) < 2 {
			continue
		}
		result[word] = true
		for _, alias := range aliases[word] {
			result[alias] = true
		}
	}
	return result
}

func lexicalMemoryScore(query string, item MemoryObservation) float64 {
	queryTokens := memoryTokens(query)
	if len(queryTokens) == 0 {
		return 0
	}
	document := strings.Join([]string{
		item.Summary,
		strings.Join(item.ObjectLabels, " "),
		item.ExtractedText,
		item.SceneDescription,
	}, " ")
	documentTokens := memoryTokens(document)
	matches := 0
	for token := range queryTokens {
		if documentTokens[token] {
			matches++
		}
	}
	return float64(matches) / float64(len(queryTokens))
}

func cosineSimilarity(left, right []float64) float64 {
	if len(left) == 0 || len(left) != len(right) {
		return 0
	}
	dot, leftNorm, rightNorm := 0.0, 0.0, 0.0
	for index := range left {
		dot += left[index] * right[index]
		leftNorm += left[index] * left[index]
		rightNorm += right[index] * right[index]
	}
	if leftNorm == 0 || rightNorm == 0 {
		return 0
	}
	return dot / (math.Sqrt(leftNorm) * math.Sqrt(rightNorm))
}

func rankMemoryItems(
	items []MemoryObservation,
	query string,
	embedding []float64,
	embeddingModel string,
	limit int,
) MemorySearchResult {
	if limit < 1 || limit > 20 {
		limit = 5
	}
	semanticAvailable := false
	if len(embedding) == 768 && embeddingModel != "" {
		for _, item := range items {
			if item.EmbeddingModel == embeddingModel && len(item.Embedding) == len(embedding) {
				semanticAvailable = true
				break
			}
		}
	}
	mode := "text"
	results := make([]MemoryMatch, 0, len(items))
	for _, item := range items {
		var score float64
		if semanticAvailable {
			// A semantic result set must contain only observations scored with
			// compatible real vectors. Mixing lexical-only records into this
			// branch would make the "semantic" label misleading.
			mode = "semantic"
			if item.EmbeddingModel != embeddingModel ||
				len(item.Embedding) != len(embedding) {
				continue
			}
			score = cosineSimilarity(embedding, item.Embedding)
		} else {
			score = lexicalMemoryScore(query, item)
			if score <= 0 {
				continue
			}
		}
		results = append(results, MemoryMatch{Observation: item, Score: score})
	}
	sort.SliceStable(results, func(i, j int) bool {
		if math.Abs(results[i].Score-results[j].Score) < 0.0001 {
			return results[i].Observation.CreatedAt.After(results[j].Observation.CreatedAt)
		}
		return results[i].Score > results[j].Score
	})
	if mode == "semantic" {
		results = relevantSemanticMatches(query, results, limit)
	}
	if len(results) > limit {
		results = results[:limit]
	}
	return MemorySearchResult{Mode: mode, Items: results}
}

func (s *localMemoryStore) Search(
	_ context.Context,
	ownerID string,
	query string,
	embedding []float64,
	embeddingModel string,
	limit int,
) (MemorySearchResult, error) {
	if !validUUID(ownerID) {
		return MemorySearchResult{}, errors.New("invalid memory owner")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	original := append([]MemoryObservation(nil), s.observations...)
	removedMediaKeys := s.purgeExpiredLocked(time.Now().UTC())
	if len(removedMediaKeys) > 0 {
		if err := s.persistLocked(); err != nil {
			s.observations = original
			return MemorySearchResult{}, err
		}
		removeProtectedMediaKeys(removedMediaKeys)
	}
	items := make([]MemoryObservation, 0)
	for _, item := range s.observations {
		if item.OwnerID == ownerID {
			items = append(items, item)
		}
	}
	return rankMemoryItems(items, query, embedding, embeddingModel, limit), nil
}

func (s *localMemoryStore) List(
	_ context.Context,
	ownerID string,
	limit int,
	offset int,
) ([]MemoryObservation, error) {
	if !validUUID(ownerID) {
		return nil, errors.New("invalid memory owner")
	}
	if limit < 1 || limit > 100 {
		limit = 50
	}
	if offset < 0 || offset > maximumOwnerMemories {
		offset = 0
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	original := append([]MemoryObservation(nil), s.observations...)
	removedMediaKeys := s.purgeExpiredLocked(time.Now().UTC())
	if len(removedMediaKeys) > 0 {
		if err := s.persistLocked(); err != nil {
			s.observations = original
			return nil, err
		}
		removeProtectedMediaKeys(removedMediaKeys)
	}
	items := make([]MemoryObservation, 0)
	for index := len(s.observations) - 1; index >= 0; index-- {
		item := s.observations[index]
		if item.OwnerID == ownerID {
			items = append(items, item)
		}
	}
	if offset >= len(items) {
		return []MemoryObservation{}, nil
	}
	end := offset + limit
	if end > len(items) {
		end = len(items)
	}
	return append([]MemoryObservation(nil), items[offset:end]...), nil
}

func (s *localMemoryStore) Get(
	_ context.Context,
	ownerID string,
	memoryID string,
) (MemoryObservation, bool, error) {
	if !validUUID(ownerID) || !validUUID(memoryID) {
		return MemoryObservation{}, false, errors.New("invalid memory owner or ID")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, item := range s.observations {
		if item.OwnerID == ownerID && item.ID == memoryID && item.ExpiresAt.After(time.Now().UTC()) {
			return item, true, nil
		}
	}
	return MemoryObservation{}, false, nil
}

func (s *localMemoryStore) Delete(
	_ context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(ownerID) || !validUUID(memoryID) {
		return false, errors.New("invalid memory owner or ID")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for index, item := range s.observations {
		if item.OwnerID == ownerID && item.ID == memoryID {
			original := append([]MemoryObservation(nil), s.observations...)
			s.observations = append(s.observations[:index], s.observations[index+1:]...)
			if err := s.persistLocked(); err != nil {
				s.observations = original
				return false, err
			}
			removeProtectedMedia(item.MediaStorageKey)
			return true, nil
		}
	}
	return false, nil
}

func (s *localMemoryStore) DeleteLocation(
	_ context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(ownerID) || !validUUID(memoryID) {
		return false, errors.New("invalid memory owner or ID")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for index := range s.observations {
		item := &s.observations[index]
		if item.OwnerID != ownerID || item.ID != memoryID {
			continue
		}
		if item.LocationStatus != "available" && item.LocationStatus != "legacy_unverified" {
			return false, nil
		}
		original := *item
		item.Latitude = nil
		item.Longitude = nil
		item.AccuracyMeters = nil
		item.LocationAcquiredAt = nil
		item.LocationStatus = "deleted"
		if err := s.persistLocked(); err != nil {
			*item = original
			return false, err
		}
		return true, nil
	}
	return false, nil
}

func (s *localMemoryStore) DeleteMedia(
	_ context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(ownerID) || !validUUID(memoryID) {
		return false, errors.New("invalid memory owner or ID")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	for index := range s.observations {
		item := &s.observations[index]
		if item.OwnerID != ownerID || item.ID != memoryID {
			continue
		}
		if item.MediaStorageKey == "" {
			return false, nil
		}
		original := *item
		mediaKey := item.MediaStorageKey
		item.MediaStorageKey = ""
		item.MediaContentType = ""
		item.FaceRedactedAt = time.Time{}
		item.RedactionVersion = ""
		if err := s.persistLocked(); err != nil {
			*item = original
			return false, err
		}
		removeProtectedMedia(mediaKey)
		return true, nil
	}
	return false, nil
}

func (s *localMemoryStore) DeleteAll(
	_ context.Context,
	ownerID string,
) (int64, error) {
	if !validUUID(ownerID) {
		return 0, errors.New("invalid memory owner")
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	original := append([]MemoryObservation(nil), s.observations...)
	kept := s.observations[:0]
	mediaKeys := make([]string, 0)
	var deleted int64
	for _, item := range s.observations {
		if item.OwnerID == ownerID {
			deleted++
			mediaKeys = append(mediaKeys, item.MediaStorageKey)
		} else {
			kept = append(kept, item)
		}
	}
	s.observations = kept
	if deleted > 0 {
		if err := s.persistLocked(); err != nil {
			s.observations = original
			return 0, err
		}
		removeProtectedMediaKeys(mediaKeys)
	}
	return deleted, nil
}

type postgresMemoryStore struct{}

func (*postgresMemoryStore) Status() string { return "postgres-vector" }
func (*postgresMemoryStore) Close()         {}

func embeddingLiteral(values []float64) string {
	if len(values) == 0 {
		return ""
	}
	parts := make([]string, len(values))
	for index, value := range values {
		parts[index] = fmt.Sprintf("%.9g", value)
	}
	return "[" + strings.Join(parts, ",") + "]"
}

type memoryScanner interface {
	Scan(dest ...any) error
}

func scanMemory(scanner memoryScanner, item *MemoryObservation, extras ...any) error {
	var faceRedactedAt *time.Time
	var latitude, longitude, accuracyMeters *float64
	var locationAcquiredAt *time.Time
	destinations := []any{
		&item.ID, &item.OwnerID, &item.CreatedAt, &item.ExpiresAt,
		&item.Summary, &item.ObjectLabels, &item.ExtractedText,
		&item.SceneDescription, &item.Source, &item.ObservationHash,
		&latitude, &longitude, &accuracyMeters, &locationAcquiredAt,
		&item.LocationStatus,
		&item.EmbeddingModel, &item.MediaStorageKey, &item.MediaContentType,
		&faceRedactedAt, &item.RedactionVersion,
	}
	destinations = append(destinations, extras...)
	if err := scanner.Scan(destinations...); err != nil {
		return err
	}
	if faceRedactedAt != nil {
		item.FaceRedactedAt = faceRedactedAt.UTC()
	}
	item.Latitude = latitude
	item.Longitude = longitude
	item.AccuracyMeters = accuracyMeters
	if locationAcquiredAt != nil {
		value := locationAcquiredAt.UTC()
		item.LocationAcquiredAt = &value
	}
	return nil
}

func deleteExpiredPostgresMemories(
	ctx context.Context,
	tx pgx.Tx,
	ownerID string,
) ([]string, error) {
	rows, err := tx.Query(ctx, `
		DELETE FROM visual_memories
		WHERE owner_id = $1 AND expires_at <= now()
		RETURNING COALESCE(media_storage_key, '')`, ownerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	keys := make([]string, 0)
	for rows.Next() {
		var key string
		if err := rows.Scan(&key); err != nil {
			return nil, err
		}
		keys = append(keys, key)
	}
	return keys, rows.Err()
}

func (s *postgresMemoryStore) Save(
	ctx context.Context,
	observation MemoryObservation,
) (bool, error) {
	prepared, err := prepareMemory(observation)
	if err != nil {
		return false, err
	}
	saved := false
	mediaCreated := false
	removedMediaKeys := make([]string, 0)
	err = withUserTransaction(ctx, prepared.OwnerID, func(tx pgx.Tx) error {
		expiredKeys, err := deleteExpiredPostgresMemories(ctx, tx, prepared.OwnerID)
		if err != nil {
			return err
		}
		removedMediaKeys = append(removedMediaKeys, expiredKeys...)
		var duplicate bool
		if err := tx.QueryRow(ctx, `
			SELECT EXISTS (
				SELECT 1 FROM visual_memories
				WHERE owner_id = $1 AND observation_hash = $2
				  AND created_at > now() - interval '10 minutes'
			)`, prepared.OwnerID, prepared.ObservationHash).Scan(&duplicate); err != nil {
			return err
		}
		if duplicate {
			return nil
		}
		prepared, mediaCreated, err = persistProtectedMedia(prepared)
		if err != nil {
			return err
		}
		var faceRedactedAt any
		if !prepared.FaceRedactedAt.IsZero() {
			faceRedactedAt = prepared.FaceRedactedAt
		}
		_, err = tx.Exec(ctx, `
			INSERT INTO visual_memories (
				id, owner_id, created_at, expires_at, summary,
				object_labels, extracted_text, scene_description, source,
				observation_hash, embedding, embedding_model,
				latitude, longitude, accuracy_meters, location_acquired_at,
				location_status,
				media_storage_key, media_content_type, face_redacted_at,
				redaction_version
			) VALUES (
				$1, $2, $3, $4, $5, $6, NULLIF($7, ''), NULLIF($8, ''),
				$9, $10, NULLIF($11, '')::vector, NULLIF($12, ''),
				$13, $14, $15, $16, $17,
				NULLIF($18, ''), NULLIF($19, ''), $20, NULLIF($21, '')
			)`,
			prepared.ID, prepared.OwnerID, prepared.CreatedAt, prepared.ExpiresAt,
			prepared.Summary, prepared.ObjectLabels, prepared.ExtractedText,
			prepared.SceneDescription, prepared.Source, prepared.ObservationHash,
			embeddingLiteral(prepared.Embedding), prepared.EmbeddingModel,
			prepared.Latitude, prepared.Longitude, prepared.AccuracyMeters,
			prepared.LocationAcquiredAt, prepared.LocationStatus,
			prepared.MediaStorageKey, prepared.MediaContentType,
			faceRedactedAt, prepared.RedactionVersion,
		)
		if err == nil {
			rows, queryErr := tx.Query(ctx, `
				WITH excess AS (
					SELECT id
					FROM visual_memories
					WHERE owner_id = $1
					ORDER BY created_at DESC, id DESC
					OFFSET $2
				)
				DELETE FROM visual_memories
				WHERE owner_id = $1 AND id IN (SELECT id FROM excess)
				RETURNING COALESCE(media_storage_key, '')`,
				prepared.OwnerID, maximumOwnerMemories,
			)
			if queryErr != nil {
				return queryErr
			}
			for rows.Next() {
				var key string
				if scanErr := rows.Scan(&key); scanErr != nil {
					rows.Close()
					return scanErr
				}
				removedMediaKeys = append(removedMediaKeys, key)
			}
			rows.Close()
			if rows.Err() != nil {
				return rows.Err()
			}
			saved = true
		}
		return err
	})
	if err != nil && mediaCreated {
		removeProtectedMedia(prepared.MediaStorageKey)
	}
	if err == nil {
		removeProtectedMediaKeys(removedMediaKeys)
	}
	return saved, err
}

func (s *postgresMemoryStore) Search(
	ctx context.Context,
	ownerID string,
	query string,
	embedding []float64,
	embeddingModel string,
	limit int,
) (MemorySearchResult, error) {
	items := make([]MemoryObservation, 0, 200)
	removedMediaKeys := make([]string, 0)
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		expiredKeys, err := deleteExpiredPostgresMemories(ctx, tx, ownerID)
		if err != nil {
			return err
		}
		removedMediaKeys = append(removedMediaKeys, expiredKeys...)
		rows, err := tx.Query(ctx, `
			SELECT id::text, owner_id::text, created_at, expires_at, summary,
			       object_labels, COALESCE(extracted_text, ''),
			       COALESCE(scene_description, ''), source, observation_hash,
			       latitude, longitude, accuracy_meters, location_acquired_at,
			       COALESCE(location_status, 'not_requested'),
			       COALESCE(embedding_model, ''), COALESCE(media_storage_key, ''),
			       COALESCE(media_content_type, ''), face_redacted_at,
			       COALESCE(redaction_version, '')
			FROM visual_memories
			WHERE owner_id = $1 AND expires_at > now()
			ORDER BY created_at DESC
			LIMIT 200`, ownerID)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item MemoryObservation
			if err := scanMemory(rows, &item); err != nil {
				return err
			}
			items = append(items, item)
		}
		return rows.Err()
	})
	if err != nil {
		return MemorySearchResult{}, err
	}
	removeProtectedMediaKeys(removedMediaKeys)

	// pgvector performs the semantic ranking when a query embedding exists.
	if len(embedding) == 768 && embeddingModel != "" {
		matches := make([]MemoryMatch, 0, limit)
		semanticAvailable := false
		err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
			rows, err := tx.Query(ctx, `
				SELECT id::text, owner_id::text, created_at, expires_at, summary,
				       object_labels, COALESCE(extracted_text, ''),
				       COALESCE(scene_description, ''), source, observation_hash,
				       latitude, longitude, accuracy_meters, location_acquired_at,
				       COALESCE(location_status, 'not_requested'),
				       COALESCE(embedding_model, ''), COALESCE(media_storage_key, ''),
				       COALESCE(media_content_type, ''), face_redacted_at,
				       COALESCE(redaction_version, ''),
				       1 - (embedding <=> $2::vector) AS score
				FROM visual_memories
				WHERE owner_id = $1 AND expires_at > now()
				  AND embedding IS NOT NULL AND embedding_model = $3
				ORDER BY embedding <=> $2::vector
				LIMIT $4`, ownerID, embeddingLiteral(embedding), embeddingModel, semanticCandidateLimit(limit))
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var item MemoryObservation
				var score float64
				if err := scanMemory(rows, &item, &score); err != nil {
					return err
				}
				semanticAvailable = true
				matches = append(matches, MemoryMatch{Observation: item, Score: score})
			}
			return rows.Err()
		})
		if err != nil {
			return MemorySearchResult{}, err
		}
		if semanticAvailable {
			return MemorySearchResult{
				Mode:  "semantic",
				Items: relevantSemanticMatches(query, matches, limit),
			}, nil
		}
	}
	return rankMemoryItems(items, query, nil, "", limit), nil
}

func (s *postgresMemoryStore) List(
	ctx context.Context,
	ownerID string,
	limit int,
	offset int,
) ([]MemoryObservation, error) {
	if limit < 1 || limit > 100 {
		limit = 50
	}
	if offset < 0 || offset > maximumOwnerMemories {
		offset = 0
	}
	items := make([]MemoryObservation, 0, limit)
	removedMediaKeys := make([]string, 0)
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		expiredKeys, err := deleteExpiredPostgresMemories(ctx, tx, ownerID)
		if err != nil {
			return err
		}
		removedMediaKeys = append(removedMediaKeys, expiredKeys...)
		rows, err := tx.Query(ctx, `
			SELECT id::text, owner_id::text, created_at, expires_at, summary,
			       object_labels, COALESCE(extracted_text, ''),
			       COALESCE(scene_description, ''), source, observation_hash,
			       latitude, longitude, accuracy_meters, location_acquired_at,
			       COALESCE(location_status, 'not_requested'),
			       COALESCE(embedding_model, ''), COALESCE(media_storage_key, ''),
			       COALESCE(media_content_type, ''), face_redacted_at,
			       COALESCE(redaction_version, '')
			FROM visual_memories
			WHERE owner_id = $1 AND expires_at > now()
			ORDER BY created_at DESC, id DESC
			LIMIT $2 OFFSET $3`, ownerID, limit, offset)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			var item MemoryObservation
			if err := scanMemory(rows, &item); err != nil {
				return err
			}
			items = append(items, item)
		}
		return rows.Err()
	})
	if err == nil {
		removeProtectedMediaKeys(removedMediaKeys)
	}
	return items, err
}

func (s *postgresMemoryStore) Get(
	ctx context.Context,
	ownerID string,
	memoryID string,
) (MemoryObservation, bool, error) {
	if !validUUID(memoryID) {
		return MemoryObservation{}, false, errors.New("invalid memory ID")
	}
	var item MemoryObservation
	found := false
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		row := tx.QueryRow(ctx, `
			SELECT id::text, owner_id::text, created_at, expires_at, summary,
			       object_labels, COALESCE(extracted_text, ''),
			       COALESCE(scene_description, ''), source, observation_hash,
			       latitude, longitude, accuracy_meters, location_acquired_at,
			       COALESCE(location_status, 'not_requested'),
			       COALESCE(embedding_model, ''), COALESCE(media_storage_key, ''),
			       COALESCE(media_content_type, ''), face_redacted_at,
			       COALESCE(redaction_version, '')
			FROM visual_memories
			WHERE owner_id = $1 AND id = $2 AND expires_at > now()`, ownerID, memoryID)
		if err := scanMemory(row, &item); err != nil {
			if errors.Is(err, pgx.ErrNoRows) {
				return nil
			}
			return err
		}
		found = true
		return nil
	})
	return item, found, err
}

func (s *postgresMemoryStore) Delete(
	ctx context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(memoryID) {
		return false, errors.New("invalid memory ID")
	}
	deleted := false
	mediaKey := ""
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		err := tx.QueryRow(
			ctx,
			`DELETE FROM visual_memories
			 WHERE owner_id = $1 AND id = $2
			 RETURNING COALESCE(media_storage_key, '')`,
			ownerID,
			memoryID,
		).Scan(&mediaKey)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		deleted = err == nil
		return err
	})
	if err == nil && deleted {
		removeProtectedMedia(mediaKey)
	}
	return deleted, err
}

func (s *postgresMemoryStore) DeleteLocation(
	ctx context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(memoryID) {
		return false, errors.New("invalid memory ID")
	}
	deleted := false
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		command, err := tx.Exec(ctx, `
			UPDATE visual_memories
			SET latitude = NULL, longitude = NULL, accuracy_meters = NULL,
			    location_acquired_at = NULL, location_status = 'deleted'
			WHERE owner_id = $1 AND id = $2
			  AND location_status IN ('available', 'legacy_unverified')`,
			ownerID, memoryID,
		)
		if err == nil {
			deleted = command.RowsAffected() == 1
		}
		return err
	})
	return deleted, err
}

func (s *postgresMemoryStore) DeleteMedia(
	ctx context.Context,
	ownerID string,
	memoryID string,
) (bool, error) {
	if !validUUID(memoryID) {
		return false, errors.New("invalid memory ID")
	}
	deleted := false
	mediaKey := ""
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		err := tx.QueryRow(ctx, `
			SELECT COALESCE(media_storage_key, '')
			FROM visual_memories
			WHERE owner_id = $1 AND id = $2
			  AND COALESCE(media_storage_key, '') <> ''
			FOR UPDATE`, ownerID, memoryID).Scan(&mediaKey)
		if errors.Is(err, pgx.ErrNoRows) {
			return nil
		}
		if err != nil {
			return err
		}
		command, err := tx.Exec(ctx, `
			UPDATE visual_memories
			SET media_storage_key = NULL, media_content_type = NULL,
			    face_redacted_at = NULL, redaction_version = NULL
			WHERE owner_id = $1 AND id = $2`, ownerID, memoryID)
		if err == nil {
			deleted = command.RowsAffected() == 1
		}
		return err
	})
	if err == nil && deleted {
		removeProtectedMedia(mediaKey)
	}
	return deleted, err
}

func (s *postgresMemoryStore) DeleteAll(
	ctx context.Context,
	ownerID string,
) (int64, error) {
	var deleted int64
	mediaKeys := make([]string, 0)
	err := withUserTransaction(ctx, ownerID, func(tx pgx.Tx) error {
		rows, err := tx.Query(
			ctx,
			`DELETE FROM visual_memories
			 WHERE owner_id = $1
			 RETURNING COALESCE(media_storage_key, '')`,
			ownerID,
		)
		if err != nil {
			return err
		}
		for rows.Next() {
			var key string
			if err := rows.Scan(&key); err != nil {
				rows.Close()
				return err
			}
			mediaKeys = append(mediaKeys, key)
			deleted++
		}
		rows.Close()
		if err := rows.Err(); err != nil {
			return err
		}
		return nil
	})
	if err == nil {
		removeProtectedMediaKeys(mediaKeys)
	}
	return deleted, err
}
