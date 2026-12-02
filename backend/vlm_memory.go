package main

import (
	"sort"
	"strings"
	"time"
)

// Gemini descriptions become memories. The continuous detector (COCO) has
// no "plate" and rarely sees a spoon, so on the TECNO "where did I see the
// plate and spoon?" was answered with a memory from two days earlier while
// Gemini had just described both. When memory is on, the objects a Gemini
// answer names are saved like a detector memory ("Observed plate, spoon.")
// with Gemini's sentence as the scene description, under the same consents
// (text embedding, protected photo, location) as every automatic memory.
//
// Every confident answer is saved with the exact face-blurred frame Gemini
// looked at, also when it names no known object ("an armchair with a leopard
// pattern"): the caregiver's question list showed a photo from seconds
// earlier, of something else, because these answers were skipped. The same
// description within 10 minutes is still skipped as a duplicate.

// objectsNamedIn returns the object classes an answer mentions, in English
// or Arabic ("في صحن وملعقة على الطاولة" -> dining table, plate, spoon).
func objectsNamedIn(answer string) []string {
	seen := map[string]bool{}
	classes := []string{}
	for _, token := range questionTokens(answer) {
		candidates := []string{token, stripArabicDefinite(token)}
		// "وملعقة", "بصحن": a joined "and" or "in".
		if trimmed := strings.TrimLeft(token, "وب"); trimmed != token && len([]rune(trimmed)) > 2 {
			candidates = append(candidates, trimmed, stripArabicDefinite(trimmed))
		}
		for _, candidate := range candidates {
			class, ok := questionObjectTerms[candidate]
			if !ok {
				if _, known := cocoLabels[candidate]; known {
					class, ok = candidate, true
				}
			}
			if ok && class != "person" && !seen[class] {
				seen[class] = true
				classes = append(classes, class)
			}
		}
	}
	sort.Strings(classes)
	return classes
}

func vlmAnswerIsUnsure(answer string) bool {
	lower := strings.ToLower(answer)
	return strings.HasPrefix(lower, "i'm not sure") || strings.HasPrefix(lower, "i am not sure") ||
		strings.HasPrefix(answer, "مش متأكد") || strings.HasPrefix(answer, "لست متأكد")
}

func (s *VisionSession) rememberVLMAnswer(answer string, snapshot assistantSnapshot, now time.Time) {
	enabled, semanticConsent, mediaConsent, locationConsent := s.memoryPreferences()
	if !enabled || activeMemoryStore == nil || vlmAnswerIsUnsure(answer) {
		return
	}
	labels := objectsNamedIn(answer)
	if len(labels) > autoMemoryMaximumLabels {
		labels = labels[:autoMemoryMaximumLabels]
	}
	summary := cleanAssistantText(answer, 160)
	if len(labels) > 0 {
		summary = "Observed " + strings.Join(labels, ", ") + "."
	}
	if summary == "" {
		return
	}

	createdAt := snapshot.frameAt
	if createdAt.IsZero() {
		createdAt = now
	}
	observation := MemoryObservation{
		OwnerID:          s.userID,
		CreatedAt:        createdAt,
		Source:           "gemini:vision",
		ObjectLabels:     labels,
		Summary:          summary,
		SceneDescription: cleanAssistantText(answer, 500),
		LocationStatus:   "not_requested",
	}
	s.sightingMu.Lock()
	hint, hintAt := s.locationHint, s.locationHintAt
	s.sightingMu.Unlock()
	if locationConsent && hint != nil && createdAt.Sub(hintAt) <= locationHintMaximumAge {
		latitude, longitude := hint.Latitude, hint.Longitude
		acquired := hintAt
		observation.Latitude, observation.Longitude = &latitude, &longitude
		observation.AccuracyMeters = hint.AccuracyMeters
		observation.LocationAcquiredAt = &acquired
		observation.LocationStatus = "available"
	}
	var frame *RawFrame
	if mediaConsent && !snapshot.frameAt.IsZero() {
		frameCopy := snapshot.frame
		frame = &frameCopy
	}
	s.rememberObservationWaiting(observation, semanticConsent, mediaConsent, frame)
}

// forgetVLMMemory is kept for session cleanup; nothing is held per session.
func forgetVLMMemory(*VisionSession) {}
