package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"io"
	"math"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"strings"
	"time"
)

type Detection struct {
	Name              string       `json:"name"`
	Confidence        float64      `json:"confidence"`
	Source            string       `json:"source"`
	Kind              string       `json:"kind"`
	SpatialPosition   string       `json:"spatialPosition"`
	RelativeProximity string       `json:"relativeProximity"`
	VisualPriority    string       `json:"visualPriority"`
	Box               *BoundingBox `json:"box,omitempty"`
	// DistanceM: monocular metric-depth estimate in meters (only when the
	// metric depth model ran on this frame).
	DistanceM *float64 `json:"distanceM,omitempty"`
}

// DepthSummary: nearest surface ahead and on each side, in meters, from the
// metric depth model. AheadSurface near 1 means one flat surface (a wall or
// closed door) fills the view ahead.
type DepthSummary struct {
	Unit         string  `json:"unit"`
	AheadM       float64 `json:"aheadM"`
	AheadSurface float64 `json:"aheadSurface"`
	// AheadVertical: the surface keeps its depth from top to bottom (a wall
	// or door), unlike floor, which gets farther towards the top.
	AheadVertical bool `json:"aheadVertical"`
	// Wall*: the same test on the upper view only, which sees a wall from
	// about 2 m while the floor still fills the lower view.
	WallM        float64  `json:"wallM"`
	WallSurface  float64  `json:"wallSurface"`
	WallVertical bool     `json:"wallVertical"`
	LeftM        *float64 `json:"leftM"`
	RightM       *float64 `json:"rightM"`
}

type BoundingBox struct {
	Left   float64 `json:"left"`
	Top    float64 `json:"top"`
	Right  float64 `json:"right"`
	Bottom float64 `json:"bottom"`
}

type GroundSurfaceRegion struct {
	Name                string  `json:"name"`
	Confidence          float64 `json:"confidence"`
	ConfidenceAvailable bool    `json:"confidenceAvailable"`
	Coverage            float64 `json:"coverage"`
	CenterCoverage      float64 `json:"centerCoverage"`
}

type GroundSegmentation struct {
	Status             string                `json:"status"`
	Source             string                `json:"source"`
	CenterPathCoverage float64               `json:"centerPathCoverage"`
	Regions            []GroundSurfaceRegion `json:"regions"`
}

type DetectionResult struct {
	Objects            []Detection         `json:"objects"`
	ProcessingMS       int                 `json:"processingMs"`
	Profile            string              `json:"profile"`
	ComponentsUsed     []string            `json:"componentsUsed"`
	DistanceUnit       string              `json:"distanceUnit"`
	GroundSegmentation *GroundSegmentation `json:"groundSegmentation,omitempty"`
	Depth              *DepthSummary       `json:"depth,omitempty"`
}

func validDistance(value *float64) bool {
	return value == nil || (!math.IsNaN(*value) && !math.IsInf(*value, 0) && *value >= 0 && *value <= 100)
}

func validateDetectionResult(result *DetectionResult) error {
	if result == nil || len(result.Objects) > 100 {
		return errors.New("invalid detection result size")
	}
	if result.ProcessingMS < 0 || result.ProcessingMS > 120000 || len(result.Profile) > 50 {
		return errors.New("invalid detection processing metadata")
	}
	if result.DistanceUnit != "" && result.DistanceUnit != "relative-only" && result.DistanceUnit != "meters" {
		return errors.New("unsupported detection distance unit")
	}
	if len(result.ComponentsUsed) > 10 {
		return errors.New("too many detection components")
	}
	for _, component := range result.ComponentsUsed {
		if component == "" || len(component) > 50 {
			return errors.New("invalid detection component")
		}
	}
	if depth := result.Depth; depth != nil {
		ahead := depth.AheadM
		if depth.Unit != "meters" || !validDistance(&ahead) || !validDistance(depth.LeftM) ||
			!validDistance(depth.RightM) || math.IsNaN(depth.AheadSurface) ||
			depth.AheadSurface < 0 || depth.AheadSurface > 1 {
			return errors.New("invalid depth summary")
		}
	}
	if ground := result.GroundSegmentation; ground != nil {
		ground.Source = strings.TrimSpace(ground.Source)
		if !containsString([]string{"observed", "no-supported-surface"}, ground.Status) ||
			ground.Source == "" || len(ground.Source) > 100 || len(ground.Regions) > 10 ||
			math.IsNaN(ground.CenterPathCoverage) || math.IsInf(ground.CenterPathCoverage, 0) ||
			ground.CenterPathCoverage < 0 || ground.CenterPathCoverage > 1 {
			return errors.New("invalid ground segmentation")
		}
		for index := range ground.Regions {
			region := &ground.Regions[index]
			region.Name = strings.TrimSpace(region.Name)
			if region.Name == "" || len(region.Name) > 100 ||
				math.IsNaN(region.Confidence) || math.IsInf(region.Confidence, 0) ||
				math.IsNaN(region.Coverage) || math.IsInf(region.Coverage, 0) ||
				math.IsNaN(region.CenterCoverage) || math.IsInf(region.CenterCoverage, 0) ||
				region.Confidence < 0 || region.Confidence > 1 ||
				(!region.ConfidenceAvailable && region.Confidence != 0) ||
				region.Coverage < 0 || region.Coverage > 1 ||
				region.CenterCoverage < 0 || region.CenterCoverage > 1 {
				return errors.New("invalid ground segmentation region")
			}
		}
	}
	for index := range result.Objects {
		object := &result.Objects[index]
		object.Name = strings.TrimSpace(object.Name)
		object.Source = strings.TrimSpace(object.Source)
		if object.Name == "" || len(object.Name) > 100 || len(object.Source) > 100 ||
			math.IsNaN(object.Confidence) || math.IsInf(object.Confidence, 0) ||
			object.Confidence < 0 || object.Confidence > 1 {
			return errors.New("invalid detection object")
		}
		if object.Kind == "" {
			object.Kind = "object"
		}
		if object.SpatialPosition == "" {
			object.SpatialPosition = "unknown"
		}
		if object.RelativeProximity == "" {
			object.RelativeProximity = "unknown"
		}
		if object.VisualPriority == "" {
			object.VisualPriority = "low"
		}
		if !containsString([]string{"object", "hazard", "traffic-sign"}, object.Kind) ||
			!containsString([]string{"left", "center", "right", "unknown"}, object.SpatialPosition) ||
			!containsString([]string{"near", "mid", "far", "unknown"}, object.RelativeProximity) ||
			!containsString([]string{"low", "medium", "high"}, object.VisualPriority) {
			return errors.New("unsupported detection metadata")
		}
		if !validDistance(object.DistanceM) {
			return errors.New("invalid detection distance")
		}
		if object.Box != nil && (object.Box.Left < 0 || object.Box.Top < 0 ||
			object.Box.Right > 1 || object.Box.Bottom > 1 ||
			object.Box.Left >= object.Box.Right || object.Box.Top >= object.Box.Bottom) {
			return errors.New("invalid detection bounding box")
		}
	}
	return nil
}

func containsString(values []string, target string) bool {
	for _, value := range values {
		if value == target {
			return true
		}
	}
	return false
}

type DetectionPublisher func(
	result DetectionResult,
	capturedAt time.Time,
	processedAt time.Time,
)

type queuedFrame struct {
	frame      RawFrame
	capturedAt time.Time
}

type AIPipeline struct {
	frames  chan queuedFrame
	ctx     context.Context
	cancel  context.CancelFunc
	done    chan struct{}
	client  *http.Client
	url     string
	publish DetectionPublisher
}

func NewAIPipeline(publish DetectionPublisher) *AIPipeline {
	ctx, cancel := context.WithCancel(context.Background())

	url := strings.TrimSpace(os.Getenv("AI_DETECT_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/detect"
	}

	p := &AIPipeline{
		frames:  make(chan queuedFrame, 1),
		ctx:     ctx,
		cancel:  cancel,
		done:    make(chan struct{}),
		publish: publish,
		client: &http.Client{
			Timeout: 10 * time.Second,
			CheckRedirect: func(
				req *http.Request,
				via []*http.Request,
			) error {
				return http.ErrUseLastResponse
			},
		},
		url: url,
	}

	go p.run()
	return p
}

func (p *AIPipeline) Stop() {
	p.cancel()
	<-p.done
}

func (p *AIPipeline) Submit(frame RawFrame) {
	if p.ctx.Err() != nil {
		return
	}

	item := queuedFrame{
		frame:      frame,
		capturedAt: time.Now().UTC(),
	}

	select {
	case p.frames <- item:
		return
	default:
	}

	// Replace the older pending frame.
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

// BGRImage allows Go's JPEG encoder to read FFmpeg BGR pixels
// without first allocating a second full-resolution RGBA image.
type BGRImage struct {
	frame RawFrame
}

func (img BGRImage) ColorModel() color.Model {
	return color.RGBAModel
}

func (img BGRImage) Bounds() image.Rectangle {
	return image.Rect(0, 0, img.frame.Width, img.frame.Height)
}

func (img BGRImage) At(x, y int) color.Color {
	if x < 0 || y < 0 ||
		x >= img.frame.Width || y >= img.frame.Height {
		return color.RGBA{}
	}

	i := (y*img.frame.Width + x) * 3

	return color.RGBA{
		R: img.frame.Pixels[i+2],
		G: img.frame.Pixels[i+1],
		B: img.frame.Pixels[i],
		A: 255,
	}
}

func encodeSelectedFrame(frame RawFrame) ([]byte, error) {
	if frame.Width <= 0 ||
		frame.Height <= 0 ||
		frame.Width > maxVideoWidth ||
		frame.Height > maxVideoHeight ||
		len(frame.Pixels) != frame.Width*frame.Height*3 {
		return nil, errors.New("invalid raw frame")
	}

	var output bytes.Buffer

	err := jpeg.Encode(
		&output,
		BGRImage{frame: frame},
		&jpeg.Options{Quality: 85},
	)
	if err != nil {
		return nil, err
	}

	if output.Len() > 5<<20 {
		return nil, errors.New("JPEG exceeds 5 MiB")
	}

	return output.Bytes(), nil
}

func (p *AIPipeline) detect(
	frame RawFrame,
) (DetectionResult, error) {
	var result DetectionResult

	jpegData, err := encodeSelectedFrame(frame)
	if err != nil {
		return result, err
	}

	var body bytes.Buffer
	writer := multipart.NewWriter(&body)

	header := make(textproto.MIMEHeader)
	header.Set(
		"Content-Disposition",
		`form-data; name="file"; filename="frame.jpg"`,
	)
	header.Set("Content-Type", "image/jpeg")

	part, err := writer.CreatePart(header)
	if err != nil {
		return result, err
	}

	if _, err := part.Write(jpegData); err != nil {
		return result, err
	}

	if err := writer.Close(); err != nil {
		return result, err
	}

	req, err := http.NewRequestWithContext(
		p.ctx,
		http.MethodPost,
		p.url,
		&body,
	)
	if err != nil {
		return result, err
	}

	req.Header.Set("Content-Type", writer.FormDataContentType())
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
		return result, remoteServiceError(response, "Python AI")
	}

	// Allow one extra byte to detect an oversized response.
	const maxResponse = 1 << 20
	data, err := io.ReadAll(
		io.LimitReader(response.Body, maxResponse+1),
	)
	if err != nil {
		return result, err
	}

	if len(data) > maxResponse {
		return result, errors.New("AI response exceeds 1 MiB")
	}

	if err := json.Unmarshal(data, &result); err != nil {
		return result, err
	}
	if err := validateDetectionResult(&result); err != nil {
		return result, err
	}

	return result, nil
}

func remoteServiceError(response *http.Response, service string) error {
	const maxErrorBody = 4096

	data, _ := io.ReadAll(io.LimitReader(response.Body, maxErrorBody))
	var payload struct {
		Detail string `json:"detail"`
	}
	detail := ""
	if json.Unmarshal(data, &payload) == nil {
		detail = strings.TrimSpace(payload.Detail)
	}
	if len(detail) > 500 {
		detail = detail[:500]
	}
	if detail == "" {
		detail = http.StatusText(response.StatusCode)
	}

	return fmt.Errorf(
		"%s returned HTTP %d: %s",
		service,
		response.StatusCode,
		detail,
	)
}

func (p *AIPipeline) run() {
	defer close(p.done)

	fmt.Println("AI inference worker started")
	defer fmt.Println("AI inference worker stopped")

	for {
		select {
		case <-p.ctx.Done():
			return

		case item := <-p.frames:
			if p.ctx.Err() != nil {
				return
			}

			start := time.Now()
			result, err := p.detect(item.frame)

			if err != nil {
				if p.ctx.Err() != nil {
					return
				}
				fmt.Println("Perception inference error:", err)
				continue
			}

			processedAt := time.Now().UTC()
			elapsed := time.Since(start)

			fmt.Printf(
				"Perception recognized %d objects in %s (AI=%dms profile=%s)\n",
				len(result.Objects),
				elapsed.Round(time.Millisecond),
				result.ProcessingMS,
				result.Profile,
			)
			if depth := result.Depth; depth != nil && (depth.AheadM <= 2.5 || depth.WallM <= 2.5) {
				// Wall calibration on the phone: what the depth model saw ahead.
				fmt.Printf("  depth ahead=%.2fm surface=%.2f vertical=%t | upper wall=%.2fm surface=%.2f vertical=%t\n",
					depth.AheadM, depth.AheadSurface, depth.AheadVertical,
					depth.WallM, depth.WallSurface, depth.WallVertical)
			}

			for _, object := range result.Objects {
				fmt.Printf(
					"  %s: %.1f%%\n",
					object.Name,
					object.Confidence*100,
				)
			}

			if p.publish != nil && p.ctx.Err() == nil {
				p.publish(
					result,
					item.capturedAt,
					processedAt,
				)
			}
		}
	}
}
