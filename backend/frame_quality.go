package main

import (
	"math"
	"time"
)

// Dark and shaky frames before a camera question is answered.
//
// The 2026-12-01 benchmark (docs/VISION_BENCHMARKS_2026-12-01.md) showed that
// brightening or sharpening a frame barely helps detection, and nothing
// recovers a shaky frame (YOLO11n recall 51% -> 15%). So the frame is
// checked instead of repaired:
//
//   - Darkness from the brightness histogram (mean level). Very dark: say so
//     and ask for light instead of guessing. Dim: answer, but say that things
//     may be missed.
//   - Blur from the Laplacian, measured only on lit frames with some contrast
//     (a dark frame also has few edges), relative to the frame's contrast so
//     a busy scene and a plain one are judged alike. A shaky frame is replaced
//     by a sharper one from the next moment; when none comes, the user is asked
//     to hold the phone still.
//
// Thresholds were set on COCO128 at the check's own 160x120 averaged size:
// a relative sharpness below 12 flags about 1% of normal photos, about 80%
// of out-of-focus ones and about 35% of strongly motion-blurred ones.

const (
	qualityWidth      = 160
	qualityHeight     = 120
	frameTooDarkLevel = 25.0
	frameDimLevel     = 50.0
	frameMinContrast  = 15.0
	frameMinSharpness = 12.0
	sharperFrameWait  = 900 * time.Millisecond
	sharperFramePoll  = 100 * time.Millisecond
)

type frameQuality struct {
	brightness float64
	contrast   float64
	sharpness  float64 // Laplacian variance per contrast variance, x100
}

func (q frameQuality) tooDark() bool { return q.brightness < frameTooDarkLevel }
func (q frameQuality) dim() bool     { return q.brightness < frameDimLevel }

func (q frameQuality) shaky() bool {
	return !q.dim() && q.contrast >= frameMinContrast && q.sharpness < frameMinSharpness
}

// areaGray averages each block of the frame into one gray pixel.
func areaGray(frame RawFrame, width, height int) []float64 {
	gray := make([]float64, width*height)
	blockW, blockH := frame.Width/width, frame.Height/height
	if blockW < 1 || blockH < 1 {
		return nil
	}
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			var sum float64
			for by := 0; by < blockH; by++ {
				row := (y*blockH + by) * frame.Width
				for bx := 0; bx < blockW; bx++ {
					index := (row + x*blockW + bx) * 3
					sum += 0.114*float64(frame.Pixels[index]) + 0.587*float64(frame.Pixels[index+1]) +
						0.299*float64(frame.Pixels[index+2])
				}
			}
			gray[y*width+x] = sum / float64(blockW*blockH)
		}
	}
	return gray
}

func measureFrameQuality(frame RawFrame) (frameQuality, bool) {
	if frame.Width < qualityWidth || frame.Height < qualityHeight ||
		len(frame.Pixels) != frame.Width*frame.Height*3 {
		return frameQuality{}, false
	}
	gray := areaGray(frame, qualityWidth, qualityHeight)
	if gray == nil {
		return frameQuality{}, false
	}
	var sum, squares float64
	for _, value := range gray {
		sum += value
		squares += value * value
	}
	count := float64(len(gray))
	mean := sum / count
	variance := squares/count - mean*mean
	if variance < 0 {
		variance = 0
	}
	var lapSum, lapSquares float64
	lapCount := 0.0
	for y := 1; y < qualityHeight-1; y++ {
		for x := 1; x < qualityWidth-1; x++ {
			i := y*qualityWidth + x
			l := gray[i-qualityWidth] + gray[i+qualityWidth] + gray[i-1] + gray[i+1] - 4*gray[i]
			lapSum += l
			lapSquares += l * l
			lapCount++
		}
	}
	lapMean := lapSum / lapCount
	lapVariance := lapSquares/lapCount - lapMean*lapMean
	sharpness := 0.0
	if variance >= 1 {
		sharpness = lapVariance / variance * 100
	}
	return frameQuality{brightness: mean, contrast: math.Sqrt(variance), sharpness: sharpness}, true
}

// sharperSnapshot waits briefly for a frame that is not shaky. It returns the
// sharpest snapshot seen and whether it passed.
func (s *VisionSession) sharperSnapshot(snapshot assistantSnapshot, quality frameQuality) (assistantSnapshot, frameQuality, bool) {
	best, bestQuality := snapshot, quality
	deadline := time.Now().Add(sharperFrameWait)
	for time.Now().Before(deadline) {
		select {
		case <-s.ctx.Done():
			return best, bestQuality, false
		case <-time.After(sharperFramePoll):
		}
		next := s.assistantSnapshot()
		if !next.frameAt.After(best.frameAt) {
			continue
		}
		nextQuality, ok := measureFrameQuality(next.frame)
		if !ok {
			continue
		}
		if !nextQuality.shaky() && !nextQuality.dim() {
			return next, nextQuality, true
		}
		if nextQuality.sharpness > bestQuality.sharpness {
			best, bestQuality = next, nextQuality
		}
	}
	return best, bestQuality, false
}

func tooDarkAnswer(arabic bool) string {
	if arabic {
		return "العتمة كتير، ما فيني شوف منيح. جرّب ضوّي أو قرّب من الضو."
	}
	return "It's too dark to see clearly. Try turning on a light or moving toward one."
}

func holdStillAnswer(arabic bool) string {
	if arabic {
		return "الصورة عم تهتز، ما فيني شوف منيح. ثبّت التلفون شوي واسألني كمان مرة."
	}
	return "The picture is shaky, so I can't see clearly. Hold the phone still for a second and ask again."
}

// withDimNote tells the user that a dim frame may hide things.
func withDimNote(answer string, arabic bool) string {
	if arabic {
		return "في عتمة، فممكن فوّت أشيا. " + answer
	}
	return "It's dim, so I may miss things. " + answer
}
