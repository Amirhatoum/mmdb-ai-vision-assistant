package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
)

const defaultSceneInterval = 5 * time.Second

var (
	validDoorStates = map[string]bool{
		"open": true, "closed": true, "partially_open": true,
		"unclear": true, "no_door": true,
	}
	validPathStates = map[string]bool{
		"blocked": true, "not_blocked": true, "unclear": true,
	}
	validDogContexts = map[string]bool{
		"real_dog": true, "depiction": true, "unclear": true, "no_dog": true,
	}
)

type SceneObservation struct {
	DoorState           string `json:"doorState"`
	DoorEvidence        string `json:"doorEvidence"`
	PathState           string `json:"pathState"`
	PathEvidence        string `json:"pathEvidence"`
	DogContext          string `json:"dogContext"`
	RoadClosureSignText string `json:"roadClosureSignText"`
	Source              string `json:"source"`
}

type ScenePublisher func(
	result SceneObservation,
	capturedAt time.Time,
	processedAt time.Time,
)

type ScenePipeline struct {
	enabled  bool
	frames   chan queuedFrame
	ctx      context.Context
	cancel   context.CancelFunc
	done     chan struct{}
	client   *http.Client
	url      string
	interval time.Duration
	publish  ScenePublisher

	mu            sync.Mutex
	lastSubmitted time.Time
}

func sceneAnalysisEnabled() bool {
	value, err := strconv.ParseBool(
		strings.TrimSpace(os.Getenv("MMDB_SCENE_ANALYSIS_ENABLED")),
	)
	return err == nil && value
}

func sceneInterval() time.Duration {
	seconds, err := strconv.Atoi(
		strings.TrimSpace(os.Getenv("MMDB_SCENE_INTERVAL_SECONDS")),
	)
	if err != nil || seconds < 3 || seconds > 60 {
		return defaultSceneInterval
	}
	return time.Duration(seconds) * time.Second
}

func NewScenePipeline(
	parent context.Context,
	publish ScenePublisher,
) *ScenePipeline {
	ctx, cancel := context.WithCancel(parent)
	url := strings.TrimSpace(os.Getenv("AI_SCENE_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/vision/scene"
	}

	p := &ScenePipeline{
		enabled:  sceneAnalysisEnabled(),
		frames:   make(chan queuedFrame, 1),
		ctx:      ctx,
		cancel:   cancel,
		done:     make(chan struct{}),
		url:      url,
		interval: sceneInterval(),
		publish:  publish,
		client: &http.Client{
			Timeout: 18 * time.Second,
			CheckRedirect: func(*http.Request, []*http.Request) error {
				return http.ErrUseLastResponse
			},
		},
	}

	if !p.enabled {
		close(p.done)
		return p
	}

	fmt.Printf("Structured scene analysis enabled (interval %s)\n", p.interval)
	go p.run()
	return p
}

func (p *ScenePipeline) Stop() {
	p.cancel()
	<-p.done
}

func (p *ScenePipeline) Submit(frame RawFrame) {
	if !p.enabled || p.ctx.Err() != nil {
		return
	}

	now := time.Now()
	p.mu.Lock()
	if !p.lastSubmitted.IsZero() && now.Sub(p.lastSubmitted) < p.interval {
		p.mu.Unlock()
		return
	}
	p.lastSubmitted = now
	p.mu.Unlock()

	item := queuedFrame{frame: frame, capturedAt: now.UTC()}
	select {
	case p.frames <- item:
	default:
		// One request may run and one recent frame may wait; older work is dropped.
		select {
		case <-p.frames:
		default:
		}
		select {
		case p.frames <- item:
		case <-p.ctx.Done():
		default:
		}
	}
}

func validSceneObservation(result SceneObservation) bool {
	return validDoorStates[result.DoorState] &&
		validPathStates[result.PathState] &&
		validDogContexts[result.DogContext] &&
		len(result.DoorEvidence) <= 240 &&
		len(result.PathEvidence) <= 240 &&
		len(result.RoadClosureSignText) <= 120 &&
		len(result.Source) > 0 && len(result.Source) <= 120
}

func (p *ScenePipeline) analyze(jpegData []byte) (SceneObservation, error) {
	var result SceneObservation
	req, err := http.NewRequestWithContext(
		p.ctx, http.MethodPost, p.url, bytes.NewReader(jpegData),
	)
	if err != nil {
		return result, err
	}
	req.Header.Set("Content-Type", "image/jpeg")
	req.Header.Set(
		"Authorization",
		"Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")),
	)

	response, err := p.client.Do(req)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, fmt.Errorf(
			"Python scene service returned HTTP %d", response.StatusCode,
		)
	}

	const maxResponse = 64 * 1024
	data, err := io.ReadAll(io.LimitReader(response.Body, maxResponse+1))
	if err != nil {
		return result, err
	}
	if len(data) > maxResponse {
		return result, errors.New("scene response exceeds 64 KiB")
	}
	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	if !validSceneObservation(result) {
		return SceneObservation{}, errors.New("invalid structured scene response")
	}
	return result, nil
}

func (p *ScenePipeline) run() {
	defer close(p.done)
	fmt.Println("Scene inference worker started")
	defer fmt.Println("Scene inference worker stopped")

	for {
		select {
		case <-p.ctx.Done():
			return
		case item := <-p.frames:
			jpegData, err := encodeSelectedFrame(item.frame)
			if err != nil {
				fmt.Println("Scene frame encoding error:", err)
				continue
			}
			result, err := p.analyze(jpegData)
			if err != nil {
				if p.ctx.Err() != nil {
					return
				}
				fmt.Println("Scene analysis unavailable:", err)
				continue
			}
			if p.publish != nil && p.ctx.Err() == nil {
				p.publish(result, item.capturedAt, time.Now().UTC())
			}
		}
	}
}
