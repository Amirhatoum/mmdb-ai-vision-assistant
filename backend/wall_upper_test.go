package main

import (
	"testing"
	"time"
)

// A wall about 1.8 m ahead with floor in the lower view: only the upper
// view sees it, and after two readings it is announced.
func TestWallSeenEarlyInTheUpperView(t *testing.T) {
	result := func(wall float64) DetectionResult {
		return DetectionResult{Depth: &DepthSummary{Unit: "meters",
			AheadM: 1.0, AheadSurface: 0.3, AheadVertical: false,
			WallM: wall, WallSurface: 0.85, WallVertical: true}}
	}
	found, ok := nearestObstacle(result(1.8), "")
	if !ok || found.Kind != "wall" || found.DistanceM != 1.8 {
		t.Fatalf("upper-view wall: %+v %v", found, ok)
	}
	announcer := &obstacleAnnouncer{}
	now := time.Now()
	if announcer.shouldAnnounce(found, now) {
		t.Fatal("one reading is not yet confirmed")
	}
	second, _ := nearestObstacle(result(1.6), "")
	if !announcer.shouldAnnounce(second, now.Add(700*time.Millisecond)) {
		t.Fatal("the second reading, a little closer, is announced")
	}
	// A far wall (open room) is not announced.
	if found, ok := nearestObstacle(result(4.0), ""); ok && found.Kind == "wall" {
		t.Fatalf("far wall: %+v", found)
	}
	// A patchy upper view is not a wall.
	patchy := result(1.5)
	patchy.Depth.WallSurface = 0.4
	if found, ok := nearestObstacle(patchy, ""); ok && found.Kind == "wall" {
		t.Fatalf("patchy: %+v", found)
	}
}
