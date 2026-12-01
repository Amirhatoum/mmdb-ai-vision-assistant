package main

import (
	"context"
	"encoding/binary"
	"testing"
	"time"
)

func TestWarmUpRunsOnceOnTheFirstRealFrame(t *testing.T) {
	previous := warmUpCall
	t.Cleanup(func() { warmUpCall = previous })
	calls := make(chan RawFrame, 4)
	warmUpCall = func(_ context.Context, frame RawFrame) { calls <- frame }

	session := newVisionSession("warm-up-user")
	defer unregisterVisionSession(session)
	now := time.Now()
	session.updateLatestFrame(RawFrame{Width: 2, Height: 2, Pixels: make([]byte, 12)}, now)
	session.updateLatestFrame(RawFrame{Width: 540, Height: 960}, now)
	session.updateLatestFrame(RawFrame{Width: 540, Height: 960}, now)
	select {
	case frame := <-calls:
		if frame.Width != 540 {
			t.Fatalf("warmed with %dx%d", frame.Width, frame.Height)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("no warm-up")
	}
	select {
	case <-calls:
		t.Fatal("warm-up must run once per assistant session")
	case <-time.After(100 * time.Millisecond):
	}
}

func TestSilentWAVIsAValidOneSecondClip(t *testing.T) {
	wav := silentWAV(time.Second)
	if len(wav) != 44+32000 || string(wav[:4]) != "RIFF" || string(wav[8:12]) != "WAVE" {
		t.Fatalf("header %q length %d", wav[:12], len(wav))
	}
	if rate := binary.LittleEndian.Uint32(wav[24:28]); rate != 16000 {
		t.Fatalf("rate %d", rate)
	}
}
