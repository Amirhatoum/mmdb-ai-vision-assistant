package main

import (
	"context"
	"testing"
	"time"
)

func TestVLMPrefetchStartsWhileTheUserSpeaksAndIsUsedOnce(t *testing.T) {
	t.Setenv("MMDB_VLM_ENABLED", "true")
	session := newVisionSession("prefetch-user")
	defer unregisterVisionSession(session)
	previous := vlmPrefetchCall
	t.Cleanup(func() { vlmPrefetchCall = previous })
	calls := 0
	vlmPrefetchCall = func(_ context.Context, query AssistantQuery, _ assistantSnapshot, _ time.Time) (AssistantProviderAnswer, error) {
		calls++
		if query.Question != "شو في قدامي؟" || query.Language != "ar" {
			t.Errorf("prefetch question %q %q", query.Question, query.Language)
		}
		return AssistantProviderAnswer{Answer: "في كرسي قدامك.", Source: "gemini:test"}, nil
	}

	now := time.Now().UTC()
	if session.startVLMPrefetch("ar", true, now) {
		t.Fatal("no fresh camera frame: nothing may be sent")
	}
	session.updateLatestFrame(RawFrame{Width: 2, Height: 2, Pixels: make([]byte, 12)}, now)
	if session.startVLMPrefetch("ar", false, now) {
		t.Fatal("without the user's cloud consent nothing may be sent")
	}
	if !session.startVLMPrefetch("ar", true, now) {
		t.Fatal("prefetch should start")
	}
	if session.startVLMPrefetch("ar", true, now.Add(time.Second)) {
		t.Fatal("one prefetch per question, not per noise")
	}
	prefetchMu.Lock()
	first := prefetches[session]
	prefetchMu.Unlock()
	if session.takeVLMPrefetch("en", now) != nil {
		t.Fatal("an Arabic description is not used for an English question")
	}
	<-first.done

	if !session.startVLMPrefetch("ar", true, now.Add(5*time.Second)) {
		t.Fatal("a new question may start a new prefetch")
	}
	prefetch := session.takeVLMPrefetch("ar", now.Add(6*time.Second))
	if prefetch == nil {
		t.Fatal("the prefetch should be available to the question")
	}
	<-prefetch.done
	if prefetch.err != nil || prefetch.answer.Answer != "في كرسي قدامك." {
		t.Fatalf("prefetch result %#v %v", prefetch.answer, prefetch.err)
	}
	if session.takeVLMPrefetch("ar", now.Add(6*time.Second)) != nil {
		t.Fatal("used once")
	}
	if calls != 2 {
		t.Fatalf("calls = %d", calls)
	}
}

func TestDescribeQuestions(t *testing.T) {
	for _, question := range []string{
		"What is in front of me?", "What's this?", "What do you see?", "Describe the room",
		"شو في قدامي؟", "شو هيدا؟", "ماذا ترى؟",
	} {
		if !isDescribeQuestion(question) {
			t.Errorf("describe: %q", question)
		}
	}
	for _, question := range []string{"What does the sign say?", "How far is the door?"} {
		if isDescribeQuestion(question) {
			t.Errorf("not describe: %q", question)
		}
	}
}
