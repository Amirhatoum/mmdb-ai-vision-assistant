package main

import (
	"sort"
	"strings"
	"sync"
	"time"
)

// Gemini descriptions become memories. The continuous detector (COCO) has
// no "plate" and rarely sees a spoon, so on the TECNO "where did I see the
// plate and spoon?" was answered with a memory from two days earlier while
// Gemini had just described both. When memory is on, the objects a Gemini
// answer names are saved like a detector memory ("Observed plate, spoon.")
// with Gemini's sentence as the scene description, under the same consents
// (text embedding, protected photo, location) as every automatic memory.

const vlmMemoryInterval = 20 * time.Second

var (
	vlmMemoryMu   sync.Mutex
	vlmMemoryLast = map[*VisionSession]time.Time{}
)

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
	if len(labels) == 0 {
		return
	}
	if len(labels) > autoMemoryMaximumLabels {
		labels = labels[:autoMemoryMaximumLabels]
	}
	vlmMemoryMu.Lock()
	if now.Sub(vlmMemoryLast[s]) < vlmMemoryInterval {
		vlmMemoryMu.Unlock()
		return
	}
	vlmMemoryLast[s] = now
	vlmMemoryMu.Unlock()

	createdAt := snapshot.frameAt
	if createdAt.IsZero() {
		createdAt = now
	}
	observation := MemoryObservation{
		OwnerID:          s.userID,
		CreatedAt:        createdAt,
		Source:           "gemini:vision",
		ObjectLabels:     labels,
		Summary:          "Observed " + strings.Join(labels, ", ") + ".",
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
	s.rememberObservation(observation, semanticConsent, mediaConsent, frame)
}

func forgetVLMMemory(s *VisionSession) {
	vlmMemoryMu.Lock()
	delete(vlmMemoryLast, s)
	vlmMemoryMu.Unlock()
}
