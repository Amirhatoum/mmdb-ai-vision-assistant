package main

import (
	"context"
	"fmt"
	"strings"
	"sync"
	"time"
)

// Gemini takes 3-4 s per picture, most of it the trip to Google. The phone
// says when the user STARTS asking (assistant.prefetch); the server sends the
// current picture with a "what is in front of me" question right away, while
// the phone is still recording and Whisper is still transcribing. When the
// question turns out to be a description question, the answer is already
// there or nearly done. The picture is sent only after the user started
// asking, with the same consent and face blurring as any cloud question.

const (
	prefetchMaxAge   = 12 * time.Second
	prefetchMinSpace = 3 * time.Second
)

type vlmPrefetch struct {
	language  string
	startedAt time.Time
	frameAt   time.Time
	done      chan struct{}
	answer    AssistantProviderAnswer
	err       error
}

var (
	prefetchMu sync.Mutex
	prefetches = map[*VisionSession]*vlmPrefetch{}
)

// vlmPrefetchCall is replaced in tests.
var vlmPrefetchCall = callQuestionProvider

func (s *VisionSession) startVLMPrefetch(language string, allowCloud bool, now time.Time) bool {
	if !allowCloud || !cloudQuestionsEnabled() {
		return false
	}
	if strings.HasPrefix(strings.ToLower(language), "ar") {
		language = "ar"
	} else {
		language = "en"
	}
	snapshot := s.assistantSnapshot()
	if snapshot.frameAt.IsZero() || now.Sub(snapshot.frameAt) > assistantFrameMaxAge {
		return false
	}
	// A dark or shaky frame is not described ahead: the question waits for a
	// better frame or tells the user (frame_quality.go).
	if quality, ok := measureFrameQuality(snapshot.frame); ok && (quality.tooDark() || quality.shaky()) {
		return false
	}
	prefetchMu.Lock()
	if previous := prefetches[s]; previous != nil && now.Sub(previous.startedAt) < prefetchMinSpace {
		prefetchMu.Unlock()
		return false
	}
	prefetch := &vlmPrefetch{language: language, startedAt: now, frameAt: snapshot.frameAt, done: make(chan struct{})}
	prefetches[s] = prefetch
	prefetchMu.Unlock()

	question := "What is in front of me?"
	if language == "ar" {
		question = "شو في قدامي؟"
	}
	go func() {
		defer close(prefetch.done)
		ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
		defer cancel()
		started := time.Now()
		prefetch.answer, prefetch.err = vlmPrefetchCall(ctx, AssistantQuery{
			RequestID: "prefetch", Question: question, Language: language, AllowCloud: true,
		}, snapshot, time.Now().UTC())
		fmt.Printf("VLM prefetch language=%s ok=%t latency=%s\n",
			language, prefetch.err == nil, time.Since(started).Round(time.Millisecond))
	}()
	return true
}

// takeVLMPrefetch returns the description started for this question, if it
// is recent and in the same language. It is used at most once.
func (s *VisionSession) takeVLMPrefetch(language string, now time.Time) *vlmPrefetch {
	prefetchMu.Lock()
	defer prefetchMu.Unlock()
	prefetch := prefetches[s]
	delete(prefetches, s)
	if prefetch == nil || prefetch.language != language || now.Sub(prefetch.startedAt) > prefetchMaxAge {
		return nil
	}
	return prefetch
}

func forgetVLMPrefetch(s *VisionSession) {
	prefetchMu.Lock()
	delete(prefetches, s)
	prefetchMu.Unlock()
}

// isDescribeQuestion: questions a general description answers ("what's in
// front of me", "what is this", "شو في قدامي", "شو هيدا").
func isDescribeQuestion(question string) bool {
	text := " " + strings.ToLower(strings.Join(strings.Fields(question), " ")) + " "
	for _, phrase := range []string{
		"in front of me", "in front", "front of me", "what is this", "what's this", "what is that",
		"what's that", "what do you see", "what can you see", "what are you seeing",
		"describe", "around me", "what is here", "what's here", "what is there",
		"what's there", "look at this", "what am i looking at", "what am i holding",
		"do you see", "can you see", "see now", "what's around", "anything",
		"tell me what", "what's going on", "what is going on", "what is it",
		"what's it", "look",
		"شو شايف", "شو بتشوف هلق", "شو صاير", "شو عم تشوف",
		"قدامي", "أمامي", "امامي", "شو هيدا", "شو هيدي", "شو هاد", "شو هاي", "شو في",
		"شو بتشوف", "شو شايف", "ماذا ترى", "ما هذا", "ما هذه", "صف ", "وصف", "حولي",
	} {
		if strings.Contains(text, phrase) {
			return true
		}
	}
	return false
}
