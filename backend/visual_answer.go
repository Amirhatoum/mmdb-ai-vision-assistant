package main

import (
	"strings"
	"time"
)

// Gemini is the primary engine for visual questions (when the user allows
// cloud image questions); the local detectors provide its evidence and the
// safety rules around it:
//
//   - An obstacle confirmed by detection and depth within immediateHazardRange
//     ahead is said first, before Gemini's description: the description never
//     replaces a confirmed hazard.
//   - When Gemini was expected but could not answer (error, timeout, usage
//     limit), the local answer says so out loud: a blind user cannot see the
//     on-screen notice.

const (
	immediateHazardRange = 1.0 // meters ahead
	immediateHazardAge   = 2 * time.Second
)

// immediateHazard returns a confirmed obstacle close ahead in the latest
// detections, if they are fresh.
func immediateHazard(snapshot assistantSnapshot, now time.Time) (obstacle, bool) {
	if snapshot.detectionsAt.IsZero() || now.Sub(snapshot.detectionsAt) > immediateHazardAge {
		return obstacle{}, false
	}
	doorState := ""
	if snapshot.scene != nil && now.Sub(snapshot.sceneAt) <= doorStateMaxAge {
		doorState = snapshot.scene.DoorState
	}
	found, ok := nearestObstacle(snapshot.detections, doorState)
	if !ok || found.DistanceM > immediateHazardRange {
		return obstacle{}, false
	}
	return found, true
}

// withHazardFirst puts the confirmed close obstacle before the answer.
func withHazardFirst(answer string, hazard obstacle, arabic bool) string {
	warning := obstacleWarning(hazard, arabic)
	if warning == "" || strings.HasPrefix(answer, warning) {
		return answer
	}
	return warning + " " + answer
}

// limitedLocalAnswer tells the user that the detailed (Gemini) description
// was not available and this answer comes from the quick local detector.
func limitedLocalAnswer(answer string, arabic bool) string {
	if arabic {
		return "ما قدرت جيب الوصف المفصّل هلق. من الكاشف السريع بس: " + answer
	}
	return "I couldn't get the detailed description right now. From the quick detector only: " + answer
}
