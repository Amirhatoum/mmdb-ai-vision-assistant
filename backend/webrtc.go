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
	ctx    context.Context
	cancel context.CancelFunc

	mu      sync.Mutex
	channel *webrtc.DataChannel

	ocrRequests chan string
	ocrSlots    chan struct{}
}

func newVisionSession() *VisionSession {
	ctx, cancel := context.WithCancel(context.Background())

	return &VisionSession{
		ctx:         ctx,
		cancel:      cancel,
		ocrRequests: make(chan string, 1),
		ocrSlots:    make(chan struct{}, 1),
	}
}

func (s *VisionSession) close() {
	s.cancel()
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
	objects := result.Objects
	if objects == nil {
		objects = []Detection{}
	}

	err := s.send(struct {
		Type        string      `json:"type"`
		Version     int         `json:"version"`
		CapturedAt  string      `json:"capturedAt"`
		ProcessedAt string      `json:"processedAt"`
		Objects     []Detection `json:"objects"`
	}{
		Type:        "vision.detections",
		Version:     1,
		CapturedAt:  capturedAt.Format(time.RFC3339Nano),
		ProcessedAt: processedAt.Format(time.RFC3339Nano),
		Objects:     objects,
	})

	if err == nil {
		fmt.Printf(
			"Sent %d detections to Flutter\n",
			len(objects),
		)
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
					"message":   "Text recognition unavailable. Please try again.",
				})
				return
			}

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
				"OCR finished: %d characters\n",
				len([]rune(result.Text)),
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

	session := newVisionSession()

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
					len(msg.Data) > 1024 {
					return
				}

				var command struct {
					Type      string `json:"type"`
					Version   int    `json:"version"`
					RequestID string `json:"requestId"`
				}

				if err := json.Unmarshal(
					msg.Data,
					&command,
				); err != nil {
					return
				}

				if command.Type != "vision.read_text" ||
					command.Version != 1 {
					return
				}

				if err := session.requestOCR(
					command.RequestID,
				); err != nil {
					_ = session.send(map[string]any{
						"type":      "vision.ocr_error",
						"version":   1,
						"requestId": command.RequestID,
						"message":   "Another text request is pending or the request is invalid.",
					})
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

	<-gatheringComplete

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
