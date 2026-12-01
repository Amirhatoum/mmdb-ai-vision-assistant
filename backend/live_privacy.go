package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"strings"
	"time"
)

// Faces are blurred in every frame a caregiver sees (live stream, single
// frame, dashboard live view). Face boxes come from the AI service's YuNet
// detector, refreshed in the background about four times a second; the
// heads of people found by the object detector are blurred as well, for
// faces YuNet misses (profiles, people facing away). The view fails closed:
// without recent face boxes the whole frame is blurred.

const (
	faceRefreshInterval = 250 * time.Millisecond
	faceBoxesMaxAge     = 2 * time.Second
	personHeadsMaxAge   = 2 * time.Second
)

type liveFaceState struct {
	boxes       []BoundingBox
	at          time.Time
	requestedAt time.Time
	running     bool
}

// faceBoxDetector is replaced in tests.
var faceBoxDetector = requestFaceBoxes

// viewerSafeFrame returns a copy of the frame with faces and heads blurred.
func (s *VisionSession) viewerSafeFrame(frame RawFrame, now time.Time) RawFrame {
	s.refreshFaceBoxes(frame, now)
	s.faceMu.Lock()
	faces := append([]BoundingBox(nil), s.faces.boxes...)
	facesAt := s.faces.at
	s.faceMu.Unlock()

	safe := RawFrame{Width: frame.Width, Height: frame.Height, Pixels: append([]byte(nil), frame.Pixels...)}
	if facesAt.IsZero() || now.Sub(facesAt) > faceBoxesMaxAge {
		pixelateRegion(safe, BoundingBox{Left: 0, Top: 0, Right: 1, Bottom: 1}, 24)
		return safe
	}
	for _, face := range faces {
		pixelateRegion(safe, expandBox(face, 0.35), 0)
	}
	s.stateMu.RLock()
	detections, detectedAt := s.latestDetections, s.latestDetectionAt
	s.stateMu.RUnlock()
	if !detectedAt.IsZero() && now.Sub(detectedAt) <= personHeadsMaxAge {
		for _, item := range detections.Objects {
			if !strings.EqualFold(item.Name, "person") || item.Box == nil || item.Confidence < 0.35 {
				continue
			}
			box := *item.Box
			if boxHoldsFace(box, faces) {
				continue // its face is already blurred
			}
			pixelateRegion(safe, expandBox(headOfPerson(box, frame), 0.1), 0)
		}
	}
	return safe
}

// headOfPerson is where the head is in a person box: the middle half of its
// width at the top, about as tall as wide (at most a quarter of the box), so
// only the face area is hidden, not the whole person.
func headOfPerson(box BoundingBox, frame RawFrame) BoundingBox {
	width := (box.Right - box.Left) * 0.5
	height := (box.Bottom - box.Top) * 0.25
	if frame.Width > 0 && frame.Height > 0 {
		// About 1.3 times as tall as wide, in pixels.
		square := width * 1.3 * float64(frame.Width) / float64(frame.Height)
		if square < height {
			height = square
		}
	}
	left := box.Left + (box.Right-box.Left-width)/2
	return BoundingBox{Left: left, Top: box.Top, Right: left + width, Bottom: box.Top + height}
}

func boxHoldsFace(box BoundingBox, faces []BoundingBox) bool {
	for _, face := range faces {
		x, y := (face.Left+face.Right)/2, (face.Top+face.Bottom)/2
		if x >= box.Left && x <= box.Right && y >= box.Top && y <= box.Bottom {
			return true
		}
	}
	return false
}

func (s *VisionSession) refreshFaceBoxes(frame RawFrame, now time.Time) {
	s.faceMu.Lock()
	if s.faces.running || now.Sub(s.faces.requestedAt) < faceRefreshInterval {
		s.faceMu.Unlock()
		return
	}
	s.faces.running = true
	s.faces.requestedAt = now
	s.faceMu.Unlock()
	go func() {
		ctx, cancel := context.WithTimeout(s.ctx, 3*time.Second)
		defer cancel()
		boxes, err := faceBoxDetector(ctx, frame)
		s.faceMu.Lock()
		defer s.faceMu.Unlock()
		s.faces.running = false
		if err != nil {
			return
		}
		s.faces.boxes = boxes
		s.faces.at = time.Now().UTC()
	}()
}

func expandBox(box BoundingBox, ratio float64) BoundingBox {
	width, height := box.Right-box.Left, box.Bottom-box.Top
	return BoundingBox{
		Left:   clamp01(box.Left - width*ratio),
		Top:    clamp01(box.Top - height*ratio),
		Right:  clamp01(box.Right + width*ratio),
		Bottom: clamp01(box.Bottom + height*ratio),
	}
}

func clamp01(value float64) float64 {
	if value < 0 {
		return 0
	}
	if value > 1 {
		return 1
	}
	return value
}

// pixelateRegion replaces the region with coarse blocks (block 0 = about a
// tenth of the region, at least 6 px) so a face cannot be recognised.
func pixelateRegion(frame RawFrame, box BoundingBox, block int) {
	left, top := int(box.Left*float64(frame.Width)), int(box.Top*float64(frame.Height))
	right, bottom := int(box.Right*float64(frame.Width)+0.999), int(box.Bottom*float64(frame.Height)+0.999)
	if right > frame.Width {
		right = frame.Width
	}
	if bottom > frame.Height {
		bottom = frame.Height
	}
	if right-left < 2 || bottom-top < 2 || len(frame.Pixels) != frame.Width*frame.Height*3 {
		return
	}
	if block <= 0 {
		block = (right - left) / 6
		if (bottom-top)/6 > block {
			block = (bottom - top) / 6
		}
		if block < 6 {
			block = 6
		}
	}
	for y0 := top; y0 < bottom; y0 += block {
		for x0 := left; x0 < right; x0 += block {
			y1, x1 := min(y0+block, bottom), min(x0+block, right)
			var sum [3]int
			count := 0
			for y := y0; y < y1; y++ {
				row := y * frame.Width * 3
				for x := x0; x < x1; x++ {
					offset := row + x*3
					sum[0] += int(frame.Pixels[offset])
					sum[1] += int(frame.Pixels[offset+1])
					sum[2] += int(frame.Pixels[offset+2])
					count++
				}
			}
			if count == 0 {
				continue
			}
			for y := y0; y < y1; y++ {
				row := y * frame.Width * 3
				for x := x0; x < x1; x++ {
					offset := row + x*3
					frame.Pixels[offset] = byte(sum[0] / count)
					frame.Pixels[offset+1] = byte(sum[1] / count)
					frame.Pixels[offset+2] = byte(sum[2] / count)
				}
			}
		}
	}
}

func requestFaceBoxes(ctx context.Context, frame RawFrame) ([]BoundingBox, error) {
	jpegData, err := encodeSelectedFrame(frame)
	if err != nil {
		return nil, err
	}
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	header := make(textproto.MIMEHeader)
	header.Set("Content-Disposition", `form-data; name="file"; filename="live.jpg"`)
	header.Set("Content-Type", "image/jpeg")
	part, err := writer.CreatePart(header)
	if err != nil {
		return nil, err
	}
	if _, err := part.Write(jpegData); err != nil {
		return nil, err
	}
	if err := writer.Close(); err != nil {
		return nil, err
	}
	// AI_FACES_URL: the vision lane (live view must not wait behind OCR);
	// otherwise next to the photo redaction service.
	endpoint := strings.TrimSpace(os.Getenv("AI_FACES_URL"))
	if endpoint == "" {
		endpoint = strings.TrimSpace(os.Getenv("AI_PRIVACY_URL"))
		if endpoint == "" {
			endpoint = "http://127.0.0.1:8000/privacy/redact"
		}
		endpoint = strings.TrimSuffix(endpoint, "/redact") + "/faces"
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, &body)
	if err != nil {
		return nil, err
	}
	request.Header.Set("Content-Type", writer.FormDataContentType())
	request.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	response, err := faceHTTP.Do(request)
	if err != nil {
		return nil, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, remoteServiceError(response, "Face detection")
	}
	var result struct {
		Faces []BoundingBox `json:"faces"`
	}
	if err := json.NewDecoder(io.LimitReader(response.Body, 64*1024)).Decode(&result); err != nil {
		return nil, err
	}
	if len(result.Faces) > 50 {
		return nil, errors.New("too many face boxes")
	}
	for _, face := range result.Faces {
		if face.Left < 0 || face.Top < 0 || face.Right > 1 || face.Bottom > 1 ||
			face.Left >= face.Right || face.Top >= face.Bottom {
			return nil, errors.New("invalid face box")
		}
	}
	return result.Faces, nil
}

var faceHTTP = &http.Client{
	// The live view keeps its own 3 s deadline; a Gemini question may wait
	// a little longer for the face check rather than fail and ask again.
	Timeout: 5 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	},
}
