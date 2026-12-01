package main

import (
	"context"
	"errors"
	"testing"
)

// The vision-language model must never tell a blind user that something is
// safe; such an answer is replaced by the local one.
func TestVLMAnswersThatClaimSafetyAreRejected(t *testing.T) {
	for _, answer := range []string{
		"The path is clear, you can walk.",
		"It's safe to cross now.",
		"The road looks safe.",
		"الطريق آمن، فيك تمشي.",
		"الطريق فاضي",
	} {
		if !claimsSafety(answer) {
			t.Errorf("must be rejected: %q", answer)
		}
	}
	for _, answer := range []string{
		"I'm not sure, the image is dark. I can see part of a door on the left.",
		"I cannot confirm that the path is safe. There is a chair ahead.",
		"A white sign says Exit, on the right.",
		"مش متأكد، الصورة معتمة. في باب على يسارك.",
		"ما فيني أكد إنو الطريق آمن. في كرسي قدامك.",
		"هيدا ثامن طابق.",
	} {
		if claimsSafety(answer) {
			t.Errorf("must be allowed: %q", answer)
		}
	}
}

// Faces are blurred before a picture leaves the server; without face boxes
// nothing is sent.
func TestCloudFrameHasFacesBlurredOrIsNotSent(t *testing.T) {
	frame := checkerFrame(60, 60)
	previous := faceBoxDetector
	t.Cleanup(func() { faceBoxDetector = previous })

	faceBoxDetector = func(context.Context, RawFrame) ([]BoundingBox, error) {
		return []BoundingBox{{Left: 0.1, Top: 0.1, Right: 0.4, Bottom: 0.4}}, nil
	}
	safe, err := cloudSafeFrame(context.Background(), frame)
	if err != nil {
		t.Fatal(err)
	}
	if !regionIsFlat(safe, 8, 8, 22, 22) {
		t.Fatal("face must be blurred before sending")
	}
	if regionIsFlat(safe, 40, 40, 58, 58) {
		t.Fatal("the rest of the picture must stay sharp for the model")
	}

	faceBoxDetector = func(context.Context, RawFrame) ([]BoundingBox, error) {
		return nil, errors.New("down")
	}
	if _, err := cloudSafeFrame(context.Background(), frame); err == nil {
		t.Fatal("without face blurring the picture must not be sent")
	}
}
