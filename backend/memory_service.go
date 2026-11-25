package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net/http"
	"os"
	"strconv"
	"strings"
	"time"
)

type embeddingResponse struct {
	Values     []float64 `json:"values"`
	Model      string    `json:"model"`
	Dimensions int       `json:"dimensions"`
}

type memoryLocationInput struct {
	Latitude       float64  `json:"latitude"`
	Longitude      float64  `json:"longitude"`
	AccuracyMeters *float64 `json:"accuracyMeters"`
	AcquiredAt     string   `json:"acquiredAt"`
}

const memoryLocationMaximumAge = 30 * time.Second

func applyRequestedMemoryLocation(
	observation *MemoryObservation,
	requested bool,
	consented bool,
	location *memoryLocationInput,
	now time.Time,
) error {
	observation.LocationStatus = "not_requested"
	if !requested {
		if location != nil {
			return errors.New("memory location was provided without a request")
		}
		return nil
	}
	if !consented {
		return errors.New("memory location consent is not active")
	}
	if location == nil {
		observation.LocationStatus = "unavailable"
		return nil
	}
	if math.IsNaN(location.Latitude) || math.IsInf(location.Latitude, 0) ||
		location.Latitude < -90 || location.Latitude > 90 ||
		math.IsNaN(location.Longitude) || math.IsInf(location.Longitude, 0) ||
		location.Longitude < -180 || location.Longitude > 180 {
		return errors.New("memory location coordinates are invalid")
	}
	if location.AccuracyMeters != nil &&
		(math.IsNaN(*location.AccuracyMeters) || math.IsInf(*location.AccuracyMeters, 0) ||
			*location.AccuracyMeters < 0 || *location.AccuracyMeters > 100000) {
		return errors.New("memory location accuracy is invalid")
	}
	acquiredAt, err := time.Parse(time.RFC3339Nano, location.AcquiredAt)
	if err != nil {
		return errors.New("memory location acquisition time is invalid")
	}
	acquiredAt = acquiredAt.UTC()
	age := now.UTC().Sub(acquiredAt)
	if age > memoryLocationMaximumAge || age < -2*time.Second {
		return errors.New("memory location is stale")
	}
	if !observation.CreatedAt.IsZero() &&
		observation.CreatedAt.UTC().Sub(acquiredAt).Abs() > memoryLocationMaximumAge {
		return errors.New("memory location does not match the observation time")
	}
	latitude, longitude := location.Latitude, location.Longitude
	observation.Latitude = &latitude
	observation.Longitude = &longitude
	if location.AccuracyMeters != nil {
		accuracy := *location.AccuracyMeters
		observation.AccuracyMeters = &accuracy
	}
	observation.LocationAcquiredAt = &acquiredAt
	observation.LocationStatus = "available"
	return nil
}

func memoryLocationFields(observation MemoryObservation) map[string]any {
	fields := map[string]any{"locationStatus": observation.LocationStatus}
	if observation.LocationStatus == "available" && observation.Latitude != nil &&
		observation.Longitude != nil && observation.LocationAcquiredAt != nil {
		fields["latitude"] = *observation.Latitude
		fields["longitude"] = *observation.Longitude
		fields["locationAcquiredAt"] = observation.LocationAcquiredAt.UTC().Format(time.RFC3339Nano)
		if observation.AccuracyMeters != nil {
			fields["accuracyMeters"] = *observation.AccuracyMeters
		}
	}
	return fields
}

func memoryEmbeddingsEnabled() bool {
	enabled, err := strconv.ParseBool(
		strings.TrimSpace(os.Getenv("MMDB_EMBEDDINGS_ENABLED")),
	)
	return err == nil && enabled
}

func memoryEmbeddingProvider() string {
	provider := strings.ToLower(strings.TrimSpace(os.Getenv("MMDB_EMBEDDING_PROVIDER")))
	if provider == "gemini" {
		return "gemini"
	}
	return "local"
}

func requestMemoryEmbedding(
	ctx context.Context,
	text string,
	purpose string,
) (embeddingResponse, error) {
	var result embeddingResponse
	if !memoryEmbeddingsEnabled() {
		return result, errors.New("memory embeddings are disabled")
	}
	payload, err := json.Marshal(map[string]string{
		"text": text, "purpose": purpose,
	})
	if err != nil {
		return result, err
	}
	url := strings.TrimSpace(os.Getenv("AI_EMBEDDING_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/embeddings/text"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, url, bytes.NewReader(payload))
	if err != nil {
		return result, err
	}
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout: 18 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(req)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "Embedding service")
	}
	const maxResponse = 256 * 1024
	data, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
	if err != nil {
		return result, err
	}
	if len(data) > maxResponse {
		return result, errors.New("embedding response is too large")
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	if result.Dimensions != 768 || len(result.Values) != 768 || result.Model == "" {
		return embeddingResponse{}, errors.New("embedding response is invalid")
	}
	return result, nil
}

func detectionMemoryObservation(
	ownerID string,
	result DetectionResult,
	capturedAt time.Time,
) (MemoryObservation, bool) {
	items := make([]Detection, 0, 8)
	labels := make([]string, 0, 8)
	seen := make(map[string]bool)
	for _, item := range result.Objects {
		if item.Confidence < 0.6 {
			continue
		}
		key := strings.ToLower(item.Name)
		if seen[key] {
			continue
		}
		seen[key] = true
		items = append(items, item)
		labels = append(labels, key)
		if len(items) == 8 {
			break
		}
	}
	if len(items) == 0 {
		return MemoryObservation{}, false
	}
	descriptions := make([]string, 0, len(items))
	for _, item := range items {
		descriptions = append(
			descriptions,
			item.Name+directionForBox(item.Box, false),
		)
	}
	return MemoryObservation{
		OwnerID:      ownerID,
		CreatedAt:    capturedAt,
		Summary:      "Observed " + strings.Join(descriptions, ", ") + ".",
		ObjectLabels: labels,
		Source:       "local:yolo",
	}, true
}

func (s *VisionSession) configureMemory(
	enabled, semanticConsent, mediaConsent, locationConsent bool,
) {
	s.stateMu.Lock()
	s.memoryEnabled = enabled
	s.memorySemanticConsent = enabled && semanticConsent
	s.memoryMediaConsent = enabled && mediaConsent && protectedMemoryMediaEnabled()
	s.memoryLocationConsent = enabled && locationConsent
	s.stateMu.Unlock()
}

func (s *VisionSession) memoryPreferences() (bool, bool, bool, bool) {
	s.stateMu.RLock()
	defer s.stateMu.RUnlock()
	return s.memoryEnabled, s.memorySemanticConsent, s.memoryMediaConsent,
		s.memoryLocationConsent
}

func (s *VisionSession) maybeRememberDetections(
	result DetectionResult,
	capturedAt time.Time,
) {
	enabled, semanticConsent, mediaConsent, _ := s.memoryPreferences()
	if !enabled || activeMemoryStore == nil {
		return
	}
	observation, meaningful := detectionMemoryObservation(s.userID, result, capturedAt)
	if !meaningful {
		return
	}
	snapshot := s.assistantSnapshot()
	var frame *RawFrame
	if mediaConsent && !snapshot.frameAt.IsZero() &&
		capturedAt.Sub(snapshot.frameAt).Abs() <= 5*time.Second {
		frameCopy := snapshot.frame
		frame = &frameCopy
	}
	s.rememberObservation(observation, semanticConsent, mediaConsent, frame)
}

func (s *VisionSession) maybeRememberOCR(text string, capturedAt time.Time) {
	enabled, semanticConsent, mediaConsent, _ := s.memoryPreferences()
	text = cleanAssistantText(text, 1800)
	if !enabled || activeMemoryStore == nil || len([]rune(text)) < 3 {
		return
	}
	snapshot := s.assistantSnapshot()
	labels := make([]string, 0)
	for _, item := range freshDetections(snapshot, time.Now().UTC()) {
		labels = append(labels, strings.ToLower(item.Name))
	}
	var frame *RawFrame
	if mediaConsent && !snapshot.frameAt.IsZero() &&
		capturedAt.Sub(snapshot.frameAt).Abs() <= 5*time.Second {
		frameCopy := snapshot.frame
		frame = &frameCopy
	}
	s.rememberObservation(MemoryObservation{
		OwnerID:       s.userID,
		CreatedAt:     capturedAt,
		Summary:       "Read visible text: " + text,
		ObjectLabels:  labels,
		ExtractedText: text,
		Source:        "local:ocr",
	}, semanticConsent, mediaConsent, frame)
}

func (s *VisionSession) rememberObservation(
	observation MemoryObservation,
	semanticConsent bool,
	mediaConsent bool,
	frame *RawFrame,
) {
	select {
	case s.memorySlots <- struct{}{}:
	default:
		return
	}
	go func() {
		defer func() { <-s.memorySlots }()
		ctx, cancel := context.WithTimeout(s.ctx, 20*time.Second)
		defer cancel()
		observation, saved, err := s.enrichAndSaveMemory(
			ctx, observation, semanticConsent, mediaConsent, frame,
		)
		if err != nil {
			if s.ctx.Err() == nil {
				fmt.Println("Visual memory save failed:", err)
			}
			return
		}
		if saved {
			fmt.Printf("Saved visual memory source=%s mode=%s\n", observation.Source, activeMemoryStore.Status())
			_ = s.send(map[string]any{
				"type":           "memory.observation_saved",
				"version":        1,
				"createdAt":      observation.CreatedAt.UTC().Format(time.RFC3339Nano),
				"summary":        observation.Summary,
				"source":         observation.Source,
				"storage":        activeMemoryStore.Status(),
				"mediaProtected": saved && observation.RedactionVersion != "",
			})
		}
	}()
}

func (s *VisionSession) enrichAndSaveMemory(
	ctx context.Context,
	observation MemoryObservation,
	semanticConsent bool,
	mediaConsent bool,
	frame *RawFrame,
) (MemoryObservation, bool, error) {
	if mediaConsent && frame != nil {
		protected, err := protectMemoryFrame(ctx, *frame)
		if err == nil {
			observation.ProtectedMedia = protected.JPEG
			observation.MediaContentType = "image/jpeg"
			observation.FaceRedactedAt = protected.RedactedAt
			observation.RedactionVersion = protected.RedactionVersion
		} else if s.ctx.Err() == nil {
			fmt.Println("Privacy processing failed closed; no image persisted:", err)
		}
	}
	if semanticConsent && memoryEmbeddingsEnabled() {
		embedding, err := requestMemoryEmbedding(ctx, observation.Summary, "document")
		if err == nil {
			observation.Embedding = embedding.Values
			observation.EmbeddingModel = embedding.Model
		} else if s.ctx.Err() == nil {
			fmt.Println("Memory embedding unavailable; storing text metadata:", err)
		}
	}
	saved, err := activeMemoryStore.Save(ctx, observation)
	return observation, saved, err
}

func currentMemoryObservation(
	ownerID string,
	snapshot assistantSnapshot,
	now time.Time,
) (MemoryObservation, *RawFrame, error) {
	if snapshot.frameAt.IsZero() ||
		now.Sub(snapshot.frameAt) > assistantFrameMaxAge ||
		snapshot.frameAt.After(now.Add(2*time.Second)) {
		return MemoryObservation{}, nil, errors.New("a fresh camera frame is unavailable")
	}
	parts := make([]string, 0, 3)
	labels := make([]string, 0, 8)
	detectionDescriptions := make([]string, 0, 8)
	for _, item := range freshDetections(snapshot, now) {
		labels = append(labels, strings.ToLower(item.Name))
		detectionDescriptions = append(
			detectionDescriptions,
			item.Name+directionForBox(item.Box, false),
		)
	}
	if len(detectionDescriptions) > 0 {
		parts = append(parts, "Observed "+strings.Join(detectionDescriptions, ", ")+".")
	}
	extractedText := ""
	if snapshot.ocrText != "" && now.Sub(snapshot.ocrAt) <= 30*time.Second {
		extractedText = cleanAssistantText(snapshot.ocrText, 1800)
		parts = append(parts, "Visible text: "+extractedText+".")
	}
	sceneDescription := ""
	if snapshot.scene != nil && now.Sub(snapshot.sceneAt) <= 10*time.Second {
		sceneDescription = fmt.Sprintf(
			"Door %s; path %s; dog context %s.",
			snapshot.scene.DoorState,
			snapshot.scene.PathState,
			snapshot.scene.DogContext,
		)
		parts = append(parts, sceneDescription)
	}
	if len(parts) == 0 {
		return MemoryObservation{}, nil, errors.New("no current observation is available")
	}
	frame := snapshot.frame
	return MemoryObservation{
		OwnerID:          ownerID,
		CreatedAt:        snapshot.frameAt,
		Summary:          strings.Join(parts, " "),
		ObjectLabels:     labels,
		ExtractedText:    extractedText,
		SceneDescription: sceneDescription,
		Source:           "manual:assistant",
	}, &frame, nil
}

func (s *VisionSession) requestMemoryRemember(
	requestID string,
	locationRequested bool,
	location *memoryLocationInput,
) error {
	if !validAssistantID(requestID) {
		return errors.New("invalid request ID")
	}
	enabled, semanticConsent, mediaConsent, locationConsent := s.memoryPreferences()
	if !enabled || activeMemoryStore == nil {
		return errors.New("visual memory is disabled")
	}
	if !locationRequested && location != nil {
		return errors.New("memory location was not requested")
	}
	if locationRequested && !locationConsent {
		return errors.New("memory location consent is not active")
	}
	select {
	case s.memoryRequestSlots <- struct{}{}:
		go func() {
			defer func() { <-s.memoryRequestSlots }()
			ctx, cancel := context.WithTimeout(s.ctx, 20*time.Second)
			defer cancel()
			observation, frame, err := currentMemoryObservation(
				s.userID, s.assistantSnapshot(), time.Now().UTC(),
			)
			if err != nil {
				_ = s.sendMemoryError(requestID, "A fresh observation is unavailable. Hold the phone steady and try again.")
				return
			}
			if err := applyRequestedMemoryLocation(
				&observation, locationRequested, locationConsent, location, time.Now().UTC(),
			); err != nil {
				_ = s.sendMemoryError(requestID, "The location was invalid or stale. Request a fresh location and try again.")
				return
			}
			observation, saved, err := s.enrichAndSaveMemory(
				ctx, observation, semanticConsent, mediaConsent, frame,
			)
			if err != nil {
				_ = s.sendMemoryError(requestID, "Could not save the current observation.")
				return
			}
			response := map[string]any{
				"type": "memory.remember_result", "version": 1,
				"requestId": requestID, "saved": saved,
				"createdAt": observation.CreatedAt.UTC().Format(time.RFC3339Nano),
				"summary":   observation.Summary, "source": observation.Source,
				"storage":        activeMemoryStore.Status(),
				"mediaProtected": saved && observation.RedactionVersion != "",
			}
			for key, value := range memoryLocationFields(observation) {
				response[key] = value
			}
			_ = s.send(response)
		}()
		return nil
	default:
		return errors.New("a memory request is already pending")
	}
}

func memoryQuestionAsksLocation(query string) bool {
	query = strings.ToLower(query)
	for _, phrase := range []string{
		"where", "location", "place", "taken", "coordinates",
		"وين", "أين", "المكان", "موقع", "إحداثيات", "اتصورت", "التقطت",
	} {
		if strings.Contains(query, phrase) {
			return true
		}
	}
	return false
}

func memoryAnswer(language, query string, result MemorySearchResult) string {
	arabic := strings.HasPrefix(language, "ar")
	if len(result.Items) == 0 {
		if arabic {
			return "لم أجد ذكرى بصرية سابقة مرتبطة بهذا السؤال."
		}
		return "I found no relevant past visual memory for that question."
	}
	item := result.Items[0].Observation
	when := item.CreatedAt.UTC().Format("2006-01-02 15:04 UTC")
	if memoryQuestionAsksLocation(query) {
		if item.LocationStatus != "available" || item.Latitude == nil ||
			item.Longitude == nil || item.LocationAcquiredAt == nil {
			if arabic {
				return fmt.Sprintf("وجدت الذاكرة من %s، لكن لم يُحفَظ موقع معها.", when)
			}
			return fmt.Sprintf("I found the memory from %s, but no location was saved with it.", when)
		}
		accuracy := ""
		if item.AccuracyMeters != nil {
			if arabic {
				accuracy = fmt.Sprintf("، بدقة تقديرية %.0f متر", *item.AccuracyMeters)
			} else {
				accuracy = fmt.Sprintf(", with estimated accuracy %.0f meters", *item.AccuracyMeters)
			}
		}
		if arabic {
			return fmt.Sprintf(
				"وجدت الذاكرة من %s. الموقع المحفوظ هو %.5f، %.5f%s. هذه إحداثيات محفوظة وليست دليلاً أن الشيء ما زال هناك.",
				when, *item.Latitude, *item.Longitude, accuracy,
			)
		}
		return fmt.Sprintf(
			"I found the memory from %s. Its saved location is %.5f, %.5f%s. These are stored coordinates and do not mean the item is still there.",
			when, *item.Latitude, *item.Longitude, accuracy,
		)
	}
	if arabic {
		return fmt.Sprintf(
			"في %s، سُجلت الملاحظة التالية: %s هذه ملاحظة سابقة ولا تعني أن الشيء ما زال هناك.",
			when,
			item.Summary,
		)
	}
	return fmt.Sprintf(
		"At %s, I recorded: %s This is a past observation and does not mean it is still there.",
		when,
		item.Summary,
	)
}

func (s *VisionSession) requestMemorySearch(
	requestID, query, language string,
	semanticConsent bool,
) error {
	if !validAssistantID(requestID) {
		return errors.New("invalid request ID")
	}
	query = cleanAssistantText(query, 500)
	if len([]rune(query)) < 2 {
		return errors.New("memory query is required")
	}
	select {
	case s.memoryRequestSlots <- struct{}{}:
		go s.runMemorySearch(requestID, query, language, semanticConsent)
		return nil
	default:
		return errors.New("a memory request is already pending")
	}
}

func (s *VisionSession) runMemorySearch(
	requestID, query, language string,
	semanticConsent bool,
) {
	defer func() { <-s.memoryRequestSlots }()
	if activeMemoryStore == nil {
		_ = s.sendMemoryError(requestID, "Visual memory is unavailable.")
		return
	}
	ctx, cancel := context.WithTimeout(s.ctx, 20*time.Second)
	defer cancel()
	var vector []float64
	model := ""
	_, sessionConsent, _, _ := s.memoryPreferences()
	if semanticConsent && sessionConsent && memoryEmbeddingsEnabled() {
		embedding, err := requestMemoryEmbedding(ctx, expandMemoryQuery(query), "query")
		if err == nil {
			vector = embedding.Values
			model = embedding.Model
		} else if s.ctx.Err() == nil {
			fmt.Println("Memory query embedding unavailable; using text search:", err)
		}
	}
	result, err := activeMemoryStore.Search(ctx, s.userID, query, vector, model, 5)
	if err != nil {
		_ = s.sendMemoryError(requestID, "Visual memory search is unavailable.")
		return
	}
	items := make([]map[string]any, 0, len(result.Items))
	for _, match := range result.Items {
		item := map[string]any{
			"id":           match.Observation.ID,
			"createdAt":    match.Observation.CreatedAt.Format(time.RFC3339Nano),
			"summary":      match.Observation.Summary,
			"objectLabels": match.Observation.ObjectLabels,
			"source":       match.Observation.Source,
			"score":        match.Score,
		}
		for key, value := range memoryLocationFields(match.Observation) {
			item[key] = value
		}
		items = append(items, item)
	}
	answer := memoryAnswer(language, query, result)
	_ = s.send(map[string]any{
		"type": "memory.search_result", "version": 1,
		"requestId": requestID, "mode": result.Mode,
		"answer": answer, "items": items,
	})
	languageCode := "en"
	if strings.HasPrefix(language, "ar") {
		languageCode = "ar"
	}
	saveConversationTurn(s.ctx, ConversationTurn{
		OwnerID:  s.userID,
		Question: query,
		Answer:   answer,
		Language: languageCode,
		Source:   "memory:" + result.Mode,
	})
}

func (s *VisionSession) requestMemoryClear(requestID string) error {
	if !validAssistantID(requestID) {
		return errors.New("invalid request ID")
	}
	select {
	case s.memoryRequestSlots <- struct{}{}:
		go func() {
			defer func() { <-s.memoryRequestSlots }()
			if activeMemoryStore == nil {
				_ = s.sendMemoryError(requestID, "Visual memory is unavailable.")
				return
			}
			ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
			defer cancel()
			deleted, err := activeMemoryStore.DeleteAll(ctx, s.userID)
			if err != nil {
				_ = s.sendMemoryError(requestID, "Could not clear visual memories.")
				return
			}
			_ = s.send(map[string]any{
				"type": "memory.clear_result", "version": 1,
				"requestId": requestID, "deleted": deleted,
			})
		}()
		return nil
	default:
		return errors.New("a memory request is already pending")
	}
}

func (s *VisionSession) requestMemoryDelete(requestID, memoryID string) error {
	if !validAssistantID(requestID) || !validUUID(memoryID) {
		return errors.New("invalid memory deletion request")
	}
	select {
	case s.memoryRequestSlots <- struct{}{}:
		go func() {
			defer func() { <-s.memoryRequestSlots }()
			if activeMemoryStore == nil {
				_ = s.sendMemoryError(requestID, "Visual memory is unavailable.")
				return
			}
			ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
			defer cancel()
			deleted, err := activeMemoryStore.Delete(ctx, s.userID, memoryID)
			if err != nil {
				_ = s.sendMemoryError(requestID, "Could not delete the selected visual memory.")
				return
			}
			_ = s.send(map[string]any{
				"type": "memory.delete_result", "version": 1,
				"requestId": requestID, "memoryId": memoryID, "deleted": deleted,
			})
		}()
		return nil
	default:
		return errors.New("a memory request is already pending")
	}
}

func (s *VisionSession) requestMemoryLocationDelete(requestID, memoryID string) error {
	if !validAssistantID(requestID) || !validUUID(memoryID) {
		return errors.New("invalid memory location deletion request")
	}
	select {
	case s.memoryRequestSlots <- struct{}{}:
		go func() {
			defer func() { <-s.memoryRequestSlots }()
			if activeMemoryStore == nil {
				_ = s.sendMemoryError(requestID, "Visual memory is unavailable.")
				return
			}
			ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
			defer cancel()
			deleted, err := activeMemoryStore.DeleteLocation(ctx, s.userID, memoryID)
			if err != nil {
				_ = s.sendMemoryError(requestID, "Could not delete the saved memory location.")
				return
			}
			_ = s.send(map[string]any{
				"type": "memory.location.delete_result", "version": 1,
				"requestId": requestID, "memoryId": memoryID, "deleted": deleted,
			})
		}()
		return nil
	default:
		return errors.New("a memory request is already pending")
	}
}

func (s *VisionSession) sendMemoryError(requestID, message string) error {
	return s.send(map[string]any{
		"type": "memory.error", "version": 1,
		"requestId": requestID, "message": message,
	})
}
