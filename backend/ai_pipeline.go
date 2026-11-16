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
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"strings"
	"time"
)

type Detection struct {
	Name       string       `json:"name"`
	Confidence float64      `json:"confidence"`
	Source     string       `json:"source"`
	Box        *BoundingBox `json:"box,omitempty"`
}

type BoundingBox struct {
	Left   float64 `json:"left"`
	Top    float64 `json:"top"`
	Right  float64 `json:"right"`
	Bottom float64 `json:"bottom"`
}

type DetectionResult struct {
	Objects []Detection `json:"objects"`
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
				fmt.Println("YOLO inference error:", err)
				continue
			}

			processedAt := time.Now().UTC()
			elapsed := time.Since(start)

			fmt.Printf(
				"YOLO recognized %d objects in %s\n",
				len(result.Objects),
				elapsed.Round(time.Millisecond),
			)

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
