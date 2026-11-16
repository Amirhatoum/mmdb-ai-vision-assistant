package main

import (
	"context"
	"errors"
	"testing"
)

func TestOCRFailureMessageClassifiesDeadline(t *testing.T) {
	message := ocrFailureMessage(context.DeadlineExceeded)
	if message != "Text recognition timed out. Please try again." {
		t.Fatalf("unexpected timeout message: %q", message)
	}
}

func TestOCRFailureMessageKeepsServiceFailureDistinct(t *testing.T) {
	message := ocrFailureMessage(errors.New("service unavailable"))
	if message != "Text recognition unavailable. Please try again." {
		t.Fatalf("unexpected service failure message: %q", message)
	}
}

func TestOCRInProgressTracksExistingSlot(t *testing.T) {
	session := newVisionSession("00000000-0000-0000-0000-000000000001")
	defer session.close()

	if session.ocrInProgress() {
		t.Fatal("new session unexpectedly reports OCR in progress")
	}

	session.ocrSlots <- struct{}{}
	if !session.ocrInProgress() {
		t.Fatal("occupied OCR slot was not reported")
	}

	<-session.ocrSlots
	if session.ocrInProgress() {
		t.Fatal("released OCR slot still reports OCR in progress")
	}
}
