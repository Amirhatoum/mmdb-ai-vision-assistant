package main

import (
	"sort"
	"sync"
	"time"
)

var visionSessions = struct {
	sync.RWMutex
	byOwner map[string]map[*VisionSession]struct{}
}{byOwner: make(map[string]map[*VisionSession]struct{})}

func registerVisionSession(session *VisionSession) {
	visionSessions.Lock()
	defer visionSessions.Unlock()
	owned := visionSessions.byOwner[session.userID]
	if owned == nil {
		owned = make(map[*VisionSession]struct{})
		visionSessions.byOwner[session.userID] = owned
	}
	owned[session] = struct{}{}
}

func unregisterVisionSession(session *VisionSession) {
	forgetVLMPrefetch(session)
	forgetWarmUp(session)
	forgetVLMMemory(session)
	visionSessions.Lock()
	defer visionSessions.Unlock()
	owned := visionSessions.byOwner[session.userID]
	delete(owned, session)
	if len(owned) == 0 {
		delete(visionSessions.byOwner, session.userID)
	}
}

func activeVisionSessions(ownerID string) []*VisionSession {
	visionSessions.RLock()
	items := make([]*VisionSession, 0, len(visionSessions.byOwner[ownerID]))
	for session := range visionSessions.byOwner[ownerID] {
		items = append(items, session)
	}
	visionSessions.RUnlock()
	sort.Slice(items, func(i, j int) bool {
		return items[i].startedAt.After(items[j].startedAt)
	})
	return items
}

func activeVisionSessionCount() int {
	visionSessions.RLock()
	defer visionSessions.RUnlock()
	count := 0
	for _, sessions := range visionSessions.byOwner {
		count += len(sessions)
	}
	return count
}

func (s *VisionSession) setLiveViewConsent(enabled bool) {
	s.stateMu.Lock()
	s.liveViewConsent = enabled
	s.stateMu.Unlock()
}

type dashboardLiveSession struct {
	SessionID            string               `json:"sessionId"`
	StartedAt            time.Time            `json:"startedAt"`
	FrameCapturedAt      *time.Time           `json:"frameCapturedAt,omitempty"`
	DetectionAt          *time.Time           `json:"detectionAt,omitempty"`
	DetectionProcessedAt *time.Time           `json:"detectionProcessedAt,omitempty"`
	AIProcessingMS       int                  `json:"aiProcessingMs"`
	PipelineLatencyMS    int64                `json:"pipelineLatencyMs"`
	LiveViewConsent      bool                 `json:"liveViewConsent"`
	Preferences          dashboardPreferences `json:"preferences"`
	Objects              []Detection          `json:"objects"`
	GroundSegmentation   *GroundSegmentation  `json:"groundSegmentation,omitempty"`
}

type dashboardPreferences struct {
	MemoryEnabled         bool `json:"memoryEnabled"`
	SemanticMemoryConsent bool `json:"semanticMemoryConsent"`
	ProtectedMediaConsent bool `json:"protectedMediaConsent"`
	LocationMemoryConsent bool `json:"locationMemoryConsent"`
}

func (s *VisionSession) dashboardSnapshot() dashboardLiveSession {
	s.stateMu.RLock()
	defer s.stateMu.RUnlock()
	objects := append([]Detection(nil), s.latestDetections.Objects...)
	var ground *GroundSegmentation
	if s.latestDetections.GroundSegmentation != nil {
		copyGround := *s.latestDetections.GroundSegmentation
		copyGround.Regions = append([]GroundSurfaceRegion(nil), copyGround.Regions...)
		ground = &copyGround
	}
	pipelineLatency := int64(0)
	if !s.latestDetectionAt.IsZero() &&
		!s.latestDetectionProcessedAt.Before(s.latestDetectionAt) {
		pipelineLatency = s.latestDetectionProcessedAt.Sub(s.latestDetectionAt).Milliseconds()
	}
	return dashboardLiveSession{
		SessionID:            s.sessionID,
		StartedAt:            s.startedAt,
		FrameCapturedAt:      optionalTimestamp(s.latestFrameAt),
		DetectionAt:          optionalTimestamp(s.latestDetectionAt),
		DetectionProcessedAt: optionalTimestamp(s.latestDetectionProcessedAt),
		AIProcessingMS:       s.latestDetections.ProcessingMS,
		PipelineLatencyMS:    pipelineLatency,
		LiveViewConsent:      s.liveViewConsent,
		Preferences: dashboardPreferences{
			MemoryEnabled:         s.memoryEnabled,
			SemanticMemoryConsent: s.memorySemanticConsent,
			ProtectedMediaConsent: s.memoryMediaConsent,
			LocationMemoryConsent: s.memoryLocationConsent,
		},
		Objects:            objects,
		GroundSegmentation: ground,
	}
}

func optionalTimestamp(value time.Time) *time.Time {
	if value.IsZero() {
		return nil
	}
	copyValue := value
	return &copyValue
}

func (s *VisionSession) consentedFrame() (RawFrame, time.Time, bool) {
	s.stateMu.RLock()
	defer s.stateMu.RUnlock()
	if !s.liveViewConsent || s.latestFrameAt.IsZero() ||
		time.Since(s.latestFrameAt) > 5*time.Second {
		return RawFrame{}, time.Time{}, false
	}
	return s.latestFrame, s.latestFrameAt, true
}
