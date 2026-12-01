package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"fmt"
	"sync"
	"time"
)

// The first question after the computer was idle took 11.3 s to transcribe
// (later ones 2.5-3 s) and its Gemini picture was refused because the face
// check timed out: Docker's VM drops cached model files when idle, so the
// first request reads them from disk again. When the assistant starts, the
// first camera picture triggers one silent transcription and one face check,
// so the user's first question finds everything loaded.

var (
	warmUpMu   sync.Mutex
	warmedUp   = map[*VisionSession]bool{}
	warmUpCall = warmUpServices
)

func (s *VisionSession) warmUpOnFirstFrame(frame RawFrame) {
	if frame.Width < 64 || frame.Height < 64 {
		return
	}
	warmUpMu.Lock()
	done := warmedUp[s]
	warmedUp[s] = true
	warmUpMu.Unlock()
	if !done {
		go warmUpCall(s.ctx, frame)
	}
}

func forgetWarmUp(s *VisionSession) {
	warmUpMu.Lock()
	delete(warmedUp, s)
	warmUpMu.Unlock()
}

func warmUpServices(parent context.Context, frame RawFrame) {
	var wait sync.WaitGroup
	wait.Add(2)
	go func() {
		defer wait.Done()
		ctx, cancel := context.WithTimeout(parent, 30*time.Second)
		defer cancel()
		started := time.Now()
		_, err := requestSpeechTranscription(ctx, silentWAV(time.Second), "en", "question")
		fmt.Printf("Warm-up speech ok=%t took=%s\n", err == nil, time.Since(started).Round(time.Millisecond))
	}()
	go func() {
		defer wait.Done()
		ctx, cancel := context.WithTimeout(parent, 10*time.Second)
		defer cancel()
		started := time.Now()
		_, err := faceBoxDetector(ctx, frame)
		fmt.Printf("Warm-up face check ok=%t took=%s\n", err == nil, time.Since(started).Round(time.Millisecond))
	}()
	wait.Wait()
}

// silentWAV returns 16 kHz mono 16-bit silence.
func silentWAV(length time.Duration) []byte {
	samples := int(length.Seconds() * 16000)
	var out bytes.Buffer
	write := func(v any) { _ = binary.Write(&out, binary.LittleEndian, v) }
	out.WriteString("RIFF")
	write(uint32(36 + samples*2))
	out.WriteString("WAVEfmt ")
	write(uint32(16))
	write(uint16(1))
	write(uint16(1))
	write(uint32(16000))
	write(uint32(32000))
	write(uint16(2))
	write(uint16(16))
	out.WriteString("data")
	write(uint32(samples * 2))
	out.Write(make([]byte, samples*2))
	return out.Bytes()
}
