package main

import (
	"context"
	"errors"
	"testing"
	"time"
)

func checkerFrame(width, height int) RawFrame {
	pixels := make([]byte, width*height*3)
	for y := 0; y < height; y++ {
		for x := 0; x < width; x++ {
			value := byte(0)
			if (x+y)%2 == 0 {
				value = 255
			}
			offset := (y*width + x) * 3
			pixels[offset], pixels[offset+1], pixels[offset+2] = value, value, value
		}
	}
	return RawFrame{Width: width, Height: height, Pixels: pixels}
}

// A pixelated area has no checkerboard left: neighbours are equal.
func regionIsFlat(frame RawFrame, x0, y0, x1, y1 int) bool {
	for y := y0; y < y1; y++ {
		for x := x0; x < x1-1; x++ {
			a := frame.Pixels[(y*frame.Width+x)*3]
			b := frame.Pixels[(y*frame.Width+x+1)*3]
			if a != b && (x+1)%6 != 0 {
				return false
			}
		}
	}
	return true
}

func waitForFaces(t *testing.T, session *VisionSession) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		session.faceMu.Lock()
		done := !session.faces.running && !session.faces.requestedAt.IsZero()
		session.faceMu.Unlock()
		if done {
			return
		}
		time.Sleep(10 * time.Millisecond)
	}
	t.Fatal("face refresh did not finish")
}

func TestLiveViewBlursFacesAndFailsClosed(t *testing.T) {
	session := newVisionSession("privacy-test-user")
	defer unregisterVisionSession(session)
	frame := checkerFrame(60, 60)
	previous := faceBoxDetector
	t.Cleanup(func() { faceBoxDetector = previous })

	// Face detection unavailable: the whole frame is blurred.
	faceBoxDetector = func(context.Context, RawFrame) ([]BoundingBox, error) {
		return nil, errors.New("down")
	}
	now := time.Now().UTC()
	safe := session.viewerSafeFrame(frame, now)
	waitForFaces(t, session)
	if !regionIsFlat(safe, 0, 0, 60, 60) {
		t.Fatal("frame without face boxes must be fully blurred")
	}

	// A face in the top-left quarter: only that area is blurred.
	faceBoxDetector = func(context.Context, RawFrame) ([]BoundingBox, error) {
		return []BoundingBox{{Left: 0.1, Top: 0.1, Right: 0.4, Bottom: 0.4}}, nil
	}
	session.faceMu.Lock()
	session.faces.requestedAt = time.Time{}
	session.faceMu.Unlock()
	session.viewerSafeFrame(frame, time.Now().UTC())
	waitForFaces(t, session)
	safe = session.viewerSafeFrame(frame, time.Now().UTC())
	if !regionIsFlat(safe, 8, 8, 22, 22) {
		t.Fatal("face area was not blurred")
	}
	if regionIsFlat(safe, 40, 40, 58, 58) {
		t.Fatal("area without a face must stay sharp")
	}
	if frame.Pixels[(15*60+15)*3] == frame.Pixels[(15*60+16)*3] {
		t.Fatal("the caller's frame must never be modified")
	}

	// A person's head from the object detector is blurred even without a
	// face box.
	session.stateMu.Lock()
	session.latestDetections = DetectionResult{Objects: []Detection{{
		Name: "person", Confidence: 0.8,
		Box: &BoundingBox{Left: 0.6, Top: 0.5, Right: 0.95, Bottom: 1},
	}}}
	session.latestDetectionAt = time.Now().UTC()
	session.stateMu.Unlock()
	safe = session.viewerSafeFrame(frame, time.Now().UTC())
	if !regionIsFlat(safe, 43, 31, 50, 36) {
		t.Fatal("person head was not blurred")
	}
	// Only the head: the rest of the person stays visible.
	if regionIsFlat(safe, 38, 44, 56, 58) {
		t.Fatal("the person's body must not be blurred")
	}
}
