package main

import (
	"testing"
	"time"
)

// A plain, unchanging view (walking toward a wall) still reaches detection
// and depth often enough for the wall warning's two readings within 4 s.
func TestUnchangingViewIsStillMeasuredOften(t *testing.T) {
	if maxSelectionInterval > time.Second {
		t.Fatalf("periodic refresh %s is too slow for wall confirmation", maxSelectionInterval)
	}
	if 2*maxSelectionInterval >= wallConfirmWithin {
		t.Fatal("two readings must fit in the wall confirmation window")
	}
}
