package main

import "testing"

// The phone sends "what's written on the door?" as a camera question so
// Gemini reads that one thing; it must reach the camera path, never the
// text-only general assistant.
func TestReadingQuestionAboutOneThingIsVisual(t *testing.T) {
	for _, question := range []string{
		"شو مكتوب على الباب؟",
		"إيه، شو مكتوب عالباب؟",
		"Read the number on the door",
		"What does the text on this bottle say?",
	} {
		if got := classifyQuestion(question); got != intentVisual {
			t.Errorf("%q routed to %q", question, got)
		}
	}
}
