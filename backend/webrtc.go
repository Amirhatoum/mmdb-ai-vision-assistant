package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"sync"
	"time"

	"github.com/pion/webrtc/v4"
)

var (
	peers   = make(map[*webrtc.PeerConnection]struct{})
	peersMu sync.Mutex
)

type VisionSession struct {
	ctx       context.Context
	cancel    context.CancelFunc
	closeOnce sync.Once
	sessionID string
	startedAt time.Time

	mu      sync.Mutex
	channel *webrtc.DataChannel

	ocrRequests           chan string
	ocrSlots              chan struct{}
	assistantSlots        chan struct{}
	memorySlots           chan struct{}
	memoryRequestSlots    chan struct{}
	userID                string
	memoryEnabled         bool
	memorySemanticConsent bool
	memoryMediaConsent    bool
	memoryLocationConsent bool
	liveViewConsent       bool

	stateMu                    sync.RWMutex
	latestFrame                RawFrame
	latestFrameAt              time.Time
	latestDetections           DetectionResult
	latestDetectionAt          time.Time
	latestDetectionProcessedAt time.Time
	latestScene                *SceneObservation
	latestSceneAt              time.Time
	latestOCRText              string
	latestOCRAt                time.Time

	signMu          sync.Mutex
	signsEnabled    bool
	signConfirm     *signConfirmer
	lastSignScanAt  time.Time
	signScanRunning bool

	faceMu sync.Mutex
	faces  liveFaceState

	sightingMu        sync.Mutex
	sightings         map[string]objectSighting
	vlmMentions       map[string]vlmMention // object class -> latest Gemini sentence naming it
	lastAutoMemoryAt  time.Time
	lastAutoMemoryKey string
	locationHint      *memoryLocationInput
	locationHintAt    time.Time

	obstacleMu sync.Mutex
	obstacles  *obstacleAnnouncer
	closeView  closeViewState
}

func newVisionSession(userID string) *VisionSession {
	ctx, cancel := context.WithCancel(context.Background())
	sessionID, _ := newMemoryID()
	session := &VisionSession{
		ctx:                ctx,
		cancel:             cancel,
		sessionID:          sessionID,
		startedAt:          time.Now().UTC(),
		ocrRequests:        make(chan string, 1),
		ocrSlots:           make(chan struct{}, 1),
		assistantSlots:     make(chan struct{}, 1),
		memorySlots:        make(chan struct{}, 1),
		memoryRequestSlots: make(chan struct{}, 1),
		userID:             userID,
	}
	registerVisionSession(session)
	return session
}

func (s *VisionSession) updateLatestFrame(frame RawFrame, capturedAt time.Time) {
	s.stateMu.Lock()
	s.latestFrame = frame
	s.latestFrameAt = capturedAt
	s.stateMu.Unlock()
	s.warmUpOnFirstFrame(frame)
}

func (s *VisionSession) assistantSnapshot() assistantSnapshot {
	s.stateMu.RLock()
	defer s.stateMu.RUnlock()
	return assistantSnapshot{
		frame:        s.latestFrame,
		frameAt:      s.latestFrameAt,
		detections:   s.latestDetections,
		detectionsAt: s.latestDetectionAt,
		scene:        s.latestScene,
		sceneAt:      s.latestSceneAt,
		ocrText:      s.latestOCRText,
		ocrAt:        s.latestOCRAt,
	}
}

func (s *VisionSession) close() {
	s.closeOnce.Do(func() {
		s.cancel()
		unregisterVisionSession(s)
	})
}

func (s *VisionSession) send(message any) error {
	if s.ctx.Err() != nil {
		return context.Canceled
	}

	data, err := json.Marshal(message)
	if err != nil {
		return err
	}

	if len(data) > 12000 {
		return errors.New("vision message exceeds size limit")
	}

	s.mu.Lock()
	defer s.mu.Unlock()

	if s.channel == nil ||
		s.channel.ReadyState() != webrtc.DataChannelStateOpen {
		return errors.New("vision data channel is not open")
	}

	return s.channel.SendText(string(data))
}

func (s *VisionSession) publishDetections(
	result DetectionResult,
	capturedAt, processedAt time.Time,
) {
	s.stateMu.Lock()
	s.latestDetections = result
	s.latestDetectionAt = capturedAt
	s.latestDetectionProcessedAt = processedAt
	s.stateMu.Unlock()
	s.recordSightings(result, capturedAt)
	// Automatic memories are throttled (scene changes only, at most every
	// 30 s) and saved in the background, so the live pipeline never waits.
	s.maybeAutoRemember(result, capturedAt)
	s.maybeAnnounceObstacle(result, capturedAt)
	objects := result.Objects
	if objects == nil {
		objects = []Detection{}
	}

	err := s.send(struct {
		Type               string              `json:"type"`
		Version            int                 `json:"version"`
		CapturedAt         string              `json:"capturedAt"`
		ProcessedAt        string              `json:"processedAt"`
		Objects            []Detection         `json:"objects"`
		GroundSegmentation *GroundSegmentation `json:"groundSegmentation,omitempty"`
	}{
		Type:               "vision.detections",
		Version:            1,
		CapturedAt:         capturedAt.Format(time.RFC3339Nano),
		ProcessedAt:        processedAt.Format(time.RFC3339Nano),
		Objects:            objects,
		GroundSegmentation: result.GroundSegmentation,
	})

	if err == nil {
		fmt.Printf(
			"Sent %d detections to Flutter\n",
			len(objects),
		)
	} else if s.ctx.Err() == nil {
		fmt.Println("Cannot send detections to Flutter:", err)
	}
}

func (s *VisionSession) publishSceneObservation(
	result SceneObservation,
	capturedAt, processedAt time.Time,
) {
	copyResult := result
	s.stateMu.Lock()
	s.latestScene = &copyResult
	s.latestSceneAt = capturedAt
	s.stateMu.Unlock()
	err := s.send(struct {
		Type        string `json:"type"`
		Version     int    `json:"version"`
		CapturedAt  string `json:"capturedAt"`
		ProcessedAt string `json:"processedAt"`
		SceneObservation
	}{
		Type:             "vision.scene_observation",
		Version:          1,
		CapturedAt:       capturedAt.Format(time.RFC3339Nano),
		ProcessedAt:      processedAt.Format(time.RFC3339Nano),
		SceneObservation: result,
	})

	if err == nil {
		fmt.Println("Sent structured scene observation to Flutter")
	}
}

func (s *VisionSession) requestOCR(id string) error {
	if s.ctx.Err() != nil {
		return context.Canceled
	}

	if len(id) == 0 || len(id) > 64 {
		return errors.New("invalid request ID")
	}

	for _, c := range id {
		if !((c >= 'a' && c <= 'z') ||
			(c >= 'A' && c <= 'Z') ||
			(c >= '0' && c <= '9') ||
			c == '-' || c == '_') {
			return errors.New("invalid request ID")
		}
	}

	select {
	case s.ocrRequests <- id:
		return nil
	default:
		return errors.New(
			"an OCR request is already pending",
		)
	}
}

func (s *VisionSession) ocrInProgress() bool {
	return len(s.ocrSlots) > 0
}

func ocrFailureMessage(err error) string {
	if errors.Is(err, context.DeadlineExceeded) {
		return "Text recognition timed out. Please try again."
	}

	return "Text recognition unavailable. Please try again."
}

func (s *VisionSession) maybeRunOCR(frame RawFrame) {
	if s.ctx.Err() != nil {
		return
	}

	select {
	case s.ocrSlots <- struct{}{}:
	default:
		return
	}

	select {
	case id := <-s.ocrRequests:
		go func() {
			defer func() {
				<-s.ocrSlots
			}()

			ctx, cancel := context.WithTimeout(
				s.ctx,
				20*time.Second,
			)
			defer cancel()

			startedAt := time.Now()
			fmt.Println("OCR analyzing live camera frame")

			result, err := recognizeFrameText(ctx, frame)

			if s.ctx.Err() != nil {
				return
			}

			if err != nil {
				fmt.Println("OCR inference error:", err)

				_ = s.send(map[string]any{
					"type":      "vision.ocr_error",
					"version":   1,
					"requestId": id,
					"message":   ocrFailureMessage(err),
				})
				return
			}

			s.stateMu.Lock()
			s.latestOCRText = result.Text
			s.latestOCRAt = time.Now().UTC()
			s.stateMu.Unlock()
			s.maybeRememberOCR(result.Text, time.Now().UTC())

			err = s.send(map[string]any{
				"type":         "vision.ocr_result",
				"version":      1,
				"requestId":    id,
				"text":         result.Text,
				"enhanced":     result.Enhanced,
				"processingMs": result.ProcessingMs,
				"processedAt": time.Now().UTC().Format(
					time.RFC3339Nano,
				),
			})

			if err != nil {
				fmt.Println(
					"Cannot return OCR result:",
					err,
				)
			}

			fmt.Printf(
				"OCR finished: %d characters, AI processing=%dms, total=%s\n",
				len([]rune(result.Text)),
				result.ProcessingMs,
				time.Since(startedAt).Round(time.Millisecond),
			)
		}()

	default:
		<-s.ocrSlots
	}
}

func webrtcOfferHandler(
	w http.ResponseWriter,
	r *http.Request,
) {
	if r.Method != http.MethodPost {
		http.Error(
			w,
			"Only POST allowed",
			http.StatusMethodNotAllowed,
		)
		return
	}

	var offer webrtc.SessionDescription

	r.Body = http.MaxBytesReader(
		w,
		r.Body,
		128*1024,
	)

	if err := json.NewDecoder(r.Body).Decode(&offer); err != nil {
		http.Error(
			w,
			"Invalid WebRTC offer",
			http.StatusBadRequest,
		)
		return
	}

	if offer.Type != webrtc.SDPTypeOffer ||
		offer.SDP == "" {
		http.Error(
			w,
			"Expected SDP offer",
			http.StatusBadRequest,
		)
		return
	}

	peersMu.Lock()
	atCapacity := len(peers) >= maxPeerConnections
	peersMu.Unlock()
	if atCapacity {
		http.Error(w, "WebRTC capacity reached", http.StatusServiceUnavailable)
		return
	}

	pc, err := webrtc.NewPeerConnection(
		peerConnectionConfiguration(),
	)
	if err != nil {
		http.Error(
			w,
			"Cannot create peer connection",
			http.StatusInternalServerError,
		)
		return
	}

	userID, _ := r.Context().Value(userIDContextKey).(string)
	if !validUUID(userID) {
		_ = pc.Close()
		http.Error(w, "Authenticated user is unavailable", http.StatusUnauthorized)
		return
	}
	session := newVisionSession(userID)

	peersMu.Lock()
	if len(peers) >= maxPeerConnections {
		peersMu.Unlock()
		session.close()
		_ = pc.Close()
		http.Error(w, "WebRTC capacity reached", http.StatusServiceUnavailable)
		return
	}
	peers[pc] = struct{}{}
	peersMu.Unlock()

	var closeOnce sync.Once

	closePeer := func() {
		closeOnce.Do(func() {
			session.close()

			peersMu.Lock()
			delete(peers, pc)
			peersMu.Unlock()

			_ = pc.Close()
		})
	}

	pc.OnConnectionStateChange(
		func(state webrtc.PeerConnectionState) {
			fmt.Println("WebRTC state:", state.String())

			if state == webrtc.PeerConnectionStateFailed ||
				state == webrtc.PeerConnectionStateDisconnected ||
				state == webrtc.PeerConnectionStateClosed {
				closePeer()
			}
		},
	)

	pc.OnDataChannel(func(dc *webrtc.DataChannel) {
		if dc.Label() != "detections" {
			_ = dc.Close()
			return
		}

		fmt.Println("Detection data channel received")

		session.mu.Lock()
		session.channel = dc
		session.mu.Unlock()

		dc.OnOpen(func() {
			fmt.Println("Detection data channel opened")

			err := session.send(map[string]any{
				"type":    "vision.ready",
				"version": 1,
				"message": "Go vision channel connected",
			})

			if err != nil {
				fmt.Println(
					"Cannot send ready message:",
					err,
				)
			}
		})

		dc.OnMessage(
			func(msg webrtc.DataChannelMessage) {
				if !msg.IsString ||
					len(msg.Data) > 8192 {
					return
				}

				var command struct {
					Type              string                 `json:"type"`
					Version           int                    `json:"version"`
					RequestID         string                 `json:"requestId"`
					Question          string                 `json:"question"`
					Language          string                 `json:"language"`
					AllowCloud        bool                   `json:"allowCloud"`
					Context           []AssistantContextTurn `json:"context"`
					MemoryEnabled     bool                   `json:"memoryEnabled"`
					SemanticConsent   bool                   `json:"semanticConsent"`
					MediaConsent      bool                   `json:"mediaConsent"`
					LocationConsent   bool                   `json:"locationConsent"`
					LiveViewConsent   bool                   `json:"liveViewConsent"`
					Query             string                 `json:"query"`
					MemoryID          string                 `json:"memoryId"`
					LocationRequested bool                   `json:"locationRequested"`
					SignsEnabled      bool                   `json:"signsEnabled"`
					CooldownSeconds   int                    `json:"cooldownSeconds"`
					Location          *memoryLocationInput   `json:"location"`
				}

				if err := json.Unmarshal(
					msg.Data,
					&command,
				); err != nil {
					return
				}

				if command.Version != 1 {
					return
				}

				switch command.Type {
				case "vision.read_text":
					if err := session.requestOCR(command.RequestID); err != nil {
						_ = session.send(map[string]any{
							"type": "vision.ocr_error", "version": 1,
							"requestId": command.RequestID,
							"message":   "Another text request is pending or the request is invalid.",
						})
					}
				case "assistant.ask":
					err := session.requestAssistant(AssistantQuery{
						RequestID:  command.RequestID,
						Question:   command.Question,
						Language:   command.Language,
						AllowCloud: command.AllowCloud,
						Context:    command.Context,
						Location:   assistantLocationFrom(command.Location),
					})
					if err != nil {
						_ = session.send(map[string]any{
							"type":      "assistant.error",
							"version":   1,
							"requestId": command.RequestID,
							"message":   "Another question is pending or the request is invalid.",
						})
					}
				case "assistant.prefetch":
					// The user started asking: describe the picture now.
					session.startVLMPrefetch(command.Language, command.AllowCloud, time.Now().UTC())
				case "memory.configure":
					if !validAssistantID(command.RequestID) {
						_ = session.sendMemoryError(command.RequestID, "The memory configuration request is invalid.")
						break
					}
					session.configureMemory(
						command.MemoryEnabled,
						command.SemanticConsent,
						command.MediaConsent,
						command.LocationConsent,
					)
					_ = session.send(map[string]any{
						"type":                  "memory.configured",
						"version":               1,
						"requestId":             command.RequestID,
						"enabled":               command.MemoryEnabled,
						"semanticConsent":       command.MemoryEnabled && command.SemanticConsent,
						"semanticServerEnabled": memoryEmbeddingsEnabled(),
						"semanticProvider":      memoryEmbeddingProvider(),
						"mediaConsent":          command.MemoryEnabled && command.MediaConsent && protectedMemoryMediaEnabled(),
						"mediaServerEnabled":    protectedMemoryMediaEnabled(),
						"locationConsent":       command.MemoryEnabled && command.LocationConsent,
						"storage":               memoryStoreStatus(),
					})
				case "dashboard.live.configure":
					if !validAssistantID(command.RequestID) {
						break
					}
					session.setLiveViewConsent(command.LiveViewConsent)
					_ = session.send(map[string]any{
						"type": "dashboard.live.configured", "version": 1,
						"requestId": command.RequestID,
						"enabled":   command.LiveViewConsent,
					})
				case "signs.configure":
					session.configureSigns(command.SignsEnabled, command.CooldownSeconds)
					_ = session.send(map[string]any{
						"type": "signs.configured", "version": 1,
						"enabled": command.SignsEnabled,
					})
				case "memory.search":
					if err := session.requestMemorySearch(
						command.RequestID, command.Query, command.Language,
						command.SemanticConsent,
					); err != nil {
						_ = session.sendMemoryError(command.RequestID, "Another memory request is pending or the request is invalid.")
					}
				case "memory.remember":
					if err := session.requestMemoryRemember(
						command.RequestID, command.LocationRequested, command.Location,
					); err != nil {
						_ = session.sendMemoryError(command.RequestID, "Memory must be enabled and a current observation must be available.")
					}
				case "memory.delete":
					if err := session.requestMemoryDelete(command.RequestID, command.MemoryID); err != nil {
						_ = session.sendMemoryError(command.RequestID, "Another memory request is pending or the deletion request is invalid.")
					}
				case "memory.location.delete":
					if err := session.requestMemoryLocationDelete(command.RequestID, command.MemoryID); err != nil {
						_ = session.sendMemoryError(command.RequestID, "Another memory request is pending or the location deletion request is invalid.")
					}
				case "memory.location_hint":
					_ = session.setLocationHint(command.Location, time.Now().UTC())
				case "memory.clear":
					if err := session.requestMemoryClear(command.RequestID); err != nil {
						_ = session.sendMemoryError(command.RequestID, "Another memory request is pending or the request is invalid.")
					}
				}
			},
		)

		dc.OnClose(func() {
			fmt.Println("Detection data channel closed")

			session.mu.Lock()
			if session.channel == dc {
				session.channel = nil
			}
			session.mu.Unlock()
		})
	})

	pc.OnTrack(func(
		track *webrtc.TrackRemote,
		receiver *webrtc.RTPReceiver,
	) {
		if track.Kind() != webrtc.RTPCodecTypeVideo {
			fmt.Println("Ignoring non-video WebRTC track:", track.Kind().String())
			return
		}
		fmt.Println("Video track received!")
		fmt.Println("Track ID:", track.ID())
		fmt.Println(
			"Codec:",
			track.Codec().MimeType,
		)

		go processVideoTrack(track, session)
	})

	if err := pc.SetRemoteDescription(offer); err != nil {
		closePeer()
		http.Error(
			w,
			"Invalid remote description",
			http.StatusBadRequest,
		)
		return
	}

	answer, err := pc.CreateAnswer(nil)
	if err != nil {
		closePeer()
		http.Error(
			w,
			"Cannot create answer",
			http.StatusInternalServerError,
		)
		return
	}

	gatheringComplete :=
		webrtc.GatheringCompletePromise(pc)

	if err := pc.SetLocalDescription(answer); err != nil {
		closePeer()
		http.Error(
			w,
			"Cannot set local description",
			http.StatusInternalServerError,
		)
		return
	}

	select {
	case <-gatheringComplete:
	case <-time.After(15 * time.Second):
		closePeer()
		http.Error(
			w,
			"WebRTC ICE gathering timed out",
			http.StatusGatewayTimeout,
		)
		return
	case <-r.Context().Done():
		closePeer()
		return
	}

	w.Header().Set(
		"Content-Type",
		"application/json",
	)

	if err := json.NewEncoder(w).Encode(
		pc.LocalDescription(),
	); err != nil {
		fmt.Println(
			"Failed to send WebRTC answer:",
			err,
		)
		closePeer()
	}
}
