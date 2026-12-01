package main

import (
	"math"
	"time"
)

// "Too close" warnings: when the camera is pressed against something (or
// covered), frames are dark or a blurry, featureless blob and nothing can
// be identified. After closeViewMinimum of such frames the phone says
// "الكاميرا قريبة كتير، ما فيني شوف شو قدامك" once (repeated at most every
// closeViewRepeat), and questions get the same answer instead of "I see
// nothing".
//
// A plain wall far away can also look featureless; when metric depth saw
// more than closeViewDepthLimit ahead in the last few seconds the warning is
// not given.

const (
	closeViewMinimum      = 1500 * time.Millisecond
	closeViewRepeat       = 20 * time.Second
	closeViewCheckEvery   = 250 * time.Millisecond
	closeViewDarkLevel    = 18.0
	closeViewFlatSharp    = 6.0
	closeViewFlatContrast = 12.0
	closeViewDepthLimit   = 0.8
	closeViewDepthMaxAge  = 3 * time.Second
)

type closeViewState struct {
	checkedAt   time.Time
	since       time.Time // start of the current too-close stretch
	dark        bool
	announcedAt time.Time
	depthAheadM float64
	depthAt     time.Time
}

func grayContrast(gray []uint8, mean float64) float64 {
	var sum float64
	for _, pixel := range gray {
		difference := float64(pixel) - mean
		sum += difference * difference
	}
	return math.Sqrt(sum / float64(len(gray)))
}

// frameTooClose: (tooClose, dark) for one frame.
func frameTooClose(frame RawFrame) (bool, bool) {
	if frame.Width <= 0 || frame.Height <= 0 || len(frame.Pixels) != frame.Width*frame.Height*3 {
		return false, false
	}
	gray := sampleGray(frame)
	brightness := calculateBrightness(gray)
	if brightness < closeViewDarkLevel {
		return true, true
	}
	return calculateSharpness(gray) < closeViewFlatSharp &&
		grayContrast(gray, brightness) < closeViewFlatContrast, false
}

func (s *VisionSession) noteDepthAhead(aheadM float64, at time.Time) {
	s.obstacleMu.Lock()
	s.closeView.depthAheadM = aheadM
	s.closeView.depthAt = at
	s.obstacleMu.Unlock()
}

// observeCloseView runs on decoded frames (a few times a second).
func (s *VisionSession) observeCloseView(frame RawFrame, now time.Time) {
	s.obstacleMu.Lock()
	state := &s.closeView
	if now.Sub(state.checkedAt) < closeViewCheckEvery {
		s.obstacleMu.Unlock()
		return
	}
	state.checkedAt = now
	s.obstacleMu.Unlock()

	tooClose, dark := frameTooClose(frame)

	s.obstacleMu.Lock()
	defer s.obstacleMu.Unlock()
	if tooClose && !dark && !state.depthAt.IsZero() && now.Sub(state.depthAt) <= closeViewDepthMaxAge &&
		state.depthAheadM > closeViewDepthLimit {
		tooClose = false
	}
	if !tooClose {
		state.since = time.Time{}
		return
	}
	if state.since.IsZero() {
		state.since = now
	}
	state.dark = dark
	if now.Sub(state.since) < closeViewMinimum || now.Sub(state.announcedAt) < closeViewRepeat {
		return
	}
	state.announcedAt = now
	go func() {
		_ = s.send(map[string]any{
			"type":    "vision.too_close",
			"version": 1,
			"dark":    dark,
			"textAr":  tooCloseText(true, dark),
			"textEn":  tooCloseText(false, dark),
		})
	}()
}

func tooCloseText(arabic, dark bool) string {
	if arabic {
		if dark {
			return "الصورة معتمة كتير، يمكن الكاميرا مغطاية. ما فيني شوف شو قدامك."
		}
		return "الكاميرا قريبة كتير من شي، ما فيني إعرف شو قدامك. بعّد التلفون شوي."
	}
	if dark {
		return "The picture is very dark, the camera may be covered. I cannot see what is in front of you."
	}
	return "The camera is too close to something, I cannot identify what is in front of you. Move the phone back a little."
}

// tooCloseAnswer: the answer to any camera question while the view is too
// close (ok=false otherwise).
func (s *VisionSession) tooCloseAnswer(arabic bool, now time.Time) (string, bool) {
	s.obstacleMu.Lock()
	since, dark := s.closeView.since, s.closeView.dark
	s.obstacleMu.Unlock()
	if since.IsZero() || now.Sub(since) < 700*time.Millisecond {
		return "", false
	}
	return tooCloseText(arabic, dark), true
}
