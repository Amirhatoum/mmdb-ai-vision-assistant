package main

import (
	"math"
	"time"
)

const (
	sampleWidth  = 64
	sampleHeight = 64

	minSelectionInterval = 500 * time.Millisecond
	// A frame goes to detection and depth at least this often, changed or
	// not. At 5 s a plain wall (little scene change) was measured about once
	// per approach, never twice, so the wall warning (two readings within
	// 4 s) never fired on the TECNO while textured chairs did. The detector
	// queue keeps only the newest frame, so a slow model is never flooded.
	maxSelectionInterval = 700 * time.Millisecond

	minSharpness  = 20.0
	minBrightness = 35.0
	maxBrightness = 220.0
	minNovelty    = 12.0
)

// FrameMetrics describes the quality and change
// measurements for one decoded image.
type FrameMetrics struct {
	Sharpness  float64
	Brightness float64
	Novelty    float64
	Reason     string
}

// FrameSelector maintains state for one video stream.
// It must be used by only one reader goroutine at a time.
type FrameSelector struct {
	previous     []uint8
	lastSelected time.Time
}

func NewFrameSelector() *FrameSelector {
	return &FrameSelector{}
}

// sampleGray creates a small grayscale representation
// of the original BGR frame without resizing the full image.
func sampleGray(frame RawFrame) []uint8 {
	gray := make([]uint8, sampleWidth*sampleHeight)

	for y := 0; y < sampleHeight; y++ {
		sourceY := y * frame.Height / sampleHeight

		for x := 0; x < sampleWidth; x++ {
			sourceX := x * frame.Width / sampleWidth
			index := (sourceY*frame.Width + sourceX) * 3

			b := float64(frame.Pixels[index])
			g := float64(frame.Pixels[index+1])
			r := float64(frame.Pixels[index+2])

			value := 0.114*b + 0.587*g + 0.299*r

			gray[y*sampleWidth+x] = uint8(value)
		}
	}

	return gray
}

// calculateBrightness returns average grayscale intensity.
func calculateBrightness(gray []uint8) float64 {
	var sum float64

	for _, pixel := range gray {
		sum += float64(pixel)
	}

	return sum / float64(len(gray))
}

// calculateSharpness estimates image detail using
// the variance of a discrete Laplacian.
func calculateSharpness(gray []uint8) float64 {
	var sum float64
	var sumSquares float64
	var count float64

	for y := 1; y < sampleHeight-1; y++ {
		for x := 1; x < sampleWidth-1; x++ {
			i := y*sampleWidth + x

			center := float64(gray[i])
			top := float64(gray[i-sampleWidth])
			bottom := float64(gray[i+sampleWidth])
			left := float64(gray[i-1])
			right := float64(gray[i+1])

			laplacian := top + bottom + left + right - 4*center

			sum += laplacian
			sumSquares += laplacian * laplacian
			count++
		}
	}

	mean := sum / count
	variance := sumSquares/count - mean*mean

	return math.Max(variance, 0)
}

// calculateNovelty measures average pixel difference
// between the current and previous sampled images.
func calculateNovelty(current, previous []uint8) float64 {
	if len(previous) != len(current) {
		return 255
	}

	var difference float64

	for i := range current {
		difference += math.Abs(
			float64(current[i]) - float64(previous[i]),
		)
	}

	return difference / float64(len(current))
}

// Select evaluates one decoded frame and decides
// whether it should proceed to expensive AI processing.
func (s *FrameSelector) Select(
	frame RawFrame,
) (bool, FrameMetrics) {
	metrics := FrameMetrics{}

	if frame.Width <= 0 ||
		frame.Height <= 0 ||
		len(frame.Pixels) != frame.Width*frame.Height*3 {
		metrics.Reason = "invalid frame"
		return false, metrics
	}

	gray := sampleGray(frame)

	metrics.Brightness = calculateBrightness(gray)
	metrics.Sharpness = calculateSharpness(gray)
	metrics.Novelty = calculateNovelty(gray, s.previous)

	// Keep the latest sampled scene for change detection.
	s.previous = gray

	now := time.Now()

	if s.lastSelected.IsZero() {
		s.lastSelected = now
		metrics.Reason = "first frame"
		return true, metrics
	}

	elapsed := now.Sub(s.lastSelected)

	if elapsed < minSelectionInterval {
		metrics.Reason = "rate limited"
		return false, metrics
	}

	// Periodic fallback avoids ignoring static scenes forever.
	if elapsed >= maxSelectionInterval {
		s.lastSelected = now
		metrics.Reason = "periodic refresh"
		return true, metrics
	}

	brightnessOK := metrics.Brightness >= minBrightness &&
		metrics.Brightness <= maxBrightness

	sharpnessOK := metrics.Sharpness >= minSharpness
	sceneChanged := metrics.Novelty >= minNovelty

	if brightnessOK && sharpnessOK && sceneChanged {
		s.lastSelected = now
		metrics.Reason = "informative scene change"
		return true, metrics
	}

	metrics.Reason = "low quality or similar scene"
	return false, metrics
}
