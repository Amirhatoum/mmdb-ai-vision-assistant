package main

import (
	"fmt"
	"math"
	"strings"
	"time"
)

// Obstacle warnings from metric depth: "انتبه، في كرسي قدامك على بعد متر
// تقريباً." / "Careful, a wall ahead, about 1 meter."
//
// Distances come from a monocular depth model on the phone's camera frames.
// They are estimates (spoken as "about", rounded to half a meter) and the
// warning is a heads-up, not a guarantee that the way is clear: no warning
// never means "safe". Warnings only cover what is ahead (the middle of the
// frame), are spoken at most every obstacleGlobalGap, and the same obstacle
// is repeated only when it got clearly closer or after obstacleRepeatAfter.

const (
	obstacleObjectRange = 2.0 // meters: objects closer than this ahead
	// Meters: a wall or closed door. Depth comes every 1-1.5 s, so walking
	// fast towards a wall gave only one reading inside 0.6-1.5 m and the
	// two-reading check never passed (TECNO, 2026-12-01); 2 m leaves room
	// for two readings.
	obstacleSurfaceRange = 2.0
	// A steady surface nearer than this is something held up to the camera
	// (a laptop screen, a table edge), not a wall being walked into...
	obstacleSurfaceMinimum = 0.6
	// ...unless the user is walking into it: a surface down to this
	// distance is announced when the previous reading was farther.
	obstacleSurfaceApproachMinimum = 0.4
	obstacleSurfaceShare           = 0.75 // share of the ahead view that is one surface
	obstacleUpperWallShare         = 0.7  // share of the upper view that is one surface
	obstacleGlobalGap              = 4 * time.Second
	obstacleRepeatAfter            = 10 * time.Second
	wallRepeatAfter                = 20 * time.Second
	obstacleCloserBy               = 0.5 // meters
	doorStateMaxAge                = 10 * time.Second
	// A wall must be seen on two depth frames in a row before it is
	// announced: at about the same distance, or nearer by no more than a
	// fast walk covers in the time between them (depth noise jumps more).
	wallConfirmWithin   = 4 * time.Second
	wallConfirmDistance = 0.4
	wallApproachSpeed   = 1.5 // meters per second
)

// Things worth a warning when walking: furniture, people, vehicles, doors.
// Small things in the hand (phone, cup, laptop, remote) never are.
var obstacleClasses = map[string]bool{
	"person": true, "chair": true, "couch": true, "bed": true, "dining table": true,
	"bench": true, "toilet": true, "refrigerator": true, "potted plant": true,
	"suitcase": true, "bicycle": true, "motorcycle": true, "car": true, "bus": true,
	"truck": true, "dog": true, "fire hydrant": true, "stop sign": true,
	"parking meter": true, "door": true, "stairs": true, "cabinet": true,
	"wardrobe": true, "shelf": true, "desk": true, "pillar": true,
	"traffic cone": true, "trash can": true, "washing machine": true,
}

// centerOccupied: a detected thing covers the middle of the view, so a flat
// surface there is that thing (a laptop screen, a table), never a wall.
func centerOccupied(result DetectionResult) bool {
	for _, item := range result.Objects {
		if item.Box == nil || item.Confidence < 0.35 {
			continue
		}
		overlap := math.Min(item.Box.Right, 0.7) - math.Max(item.Box.Left, 0.3)
		if overlap > 0.4*0.25 && item.Box.Bottom > 0.3 {
			return true
		}
	}
	return false
}

type obstacleAnnouncer struct {
	lastAt       time.Time
	lastByKey    map[string]time.Time
	lastDistance map[string]float64
	// The previous wall candidate, for two-frame confirmation.
	wallSeenAt   time.Time
	wallDistance float64
}

type obstacle struct {
	Key       string
	Kind      string // object | wall | door
	Class     string
	DistanceM float64
	Side      string // left | center | right
}

// nearestObstacle picks the closest thing ahead, or ok=false.
func nearestObstacle(result DetectionResult, doorState string) (obstacle, bool) {
	best := obstacle{DistanceM: math.MaxFloat64}
	for _, item := range result.Objects {
		if item.DistanceM == nil || item.Box == nil || item.Confidence < 0.45 ||
			!obstacleClasses[strings.ToLower(item.Name)] {
			continue
		}
		center := (item.Box.Left + item.Box.Right) / 2
		// Ahead: the object overlaps the middle of the view and is not only
		// in the top part of the frame (lamps, signs on the ceiling).
		if item.Box.Right < 0.25 || item.Box.Left > 0.75 || item.Box.Bottom < 0.4 {
			continue
		}
		distance := *item.DistanceM
		if distance > obstacleObjectRange || distance >= best.DistanceM {
			continue
		}
		side := "center"
		if center < 0.4 {
			side = "left"
		} else if center > 0.6 {
			side = "right"
		}
		class := strings.ToLower(item.Name)
		best = obstacle{Key: "object:" + class, Kind: "object", Class: class, DistanceM: distance, Side: side}
	}
	if depth := result.Depth; depth != nil && depth.AheadVertical &&
		depth.AheadM >= obstacleSurfaceApproachMinimum && depth.AheadM <= obstacleSurfaceRange &&
		depth.AheadSurface >= obstacleSurfaceShare && !centerOccupied(result) &&
		depth.AheadM < best.DistanceM-0.2 {
		kind := "wall"
		if doorState == "closed" {
			kind = "door"
		}
		best = obstacle{Key: kind, Kind: kind, DistanceM: depth.AheadM, Side: "center"}
	} else if depth := result.Depth; depth != nil && depth.WallVertical &&
		depth.WallM >= obstacleSurfaceMinimum && depth.WallM <= obstacleSurfaceRange &&
		depth.WallSurface >= obstacleUpperWallShare && !centerOccupied(result) &&
		depth.WallM < best.DistanceM-0.2 {
		// Seen from farther away in the upper view (floor below it).
		kind := "wall"
		if doorState == "closed" {
			kind = "door"
		}
		best = obstacle{Key: kind, Kind: kind, DistanceM: depth.WallM, Side: "center"}
	}
	if best.Key == "" {
		return obstacle{}, false
	}
	return best, true
}

func (a *obstacleAnnouncer) shouldAnnounce(found obstacle, now time.Time) bool {
	if a.lastByKey == nil {
		a.lastByKey = map[string]time.Time{}
		a.lastDistance = map[string]float64{}
	}
	if found.Kind == "wall" || found.Kind == "door" {
		elapsed := now.Sub(a.wallSeenAt)
		closer := a.wallDistance - found.DistanceM
		confirmed := !a.wallSeenAt.IsZero() && elapsed <= wallConfirmWithin &&
			closer >= -wallConfirmDistance &&
			closer <= wallConfirmDistance+wallApproachSpeed*elapsed.Seconds()
		approaching := confirmed && closer >= 0.15
		a.wallSeenAt, a.wallDistance = now, found.DistanceM
		if !confirmed || (found.DistanceM < obstacleSurfaceMinimum && !approaching) {
			return false
		}
	}
	if now.Sub(a.lastAt) < obstacleGlobalGap {
		return false
	}
	repeat := obstacleRepeatAfter
	if found.Kind == "wall" || found.Kind == "door" {
		repeat = wallRepeatAfter
	}
	previous, seen := a.lastByKey[found.Key]
	if seen && now.Sub(previous) < repeat &&
		a.lastDistance[found.Key]-found.DistanceM < obstacleCloserBy {
		return false
	}
	a.lastAt = now
	a.lastByKey[found.Key] = now
	a.lastDistance[found.Key] = found.DistanceM
	return true
}

func obstacleWarning(found obstacle, arabic bool) string {
	distance := found.DistanceM
	place := spokenDistance(&distance, arabic)
	if arabic {
		where := map[string]string{"left": "قدامك عاليسار", "center": "قدامك", "right": "قدامك عاليمين"}[found.Side]
		switch found.Kind {
		case "wall":
			return "انتبه، في حيط " + where + "، " + place + "."
		case "door":
			return "انتبه، في باب مسكّر " + where + "، " + place + "."
		}
		return "انتبه، في " + labelFor(found.Class).arabic + " " + where + "، " + place + "."
	}
	where := map[string]string{"left": "ahead on the left", "center": "ahead", "right": "ahead on the right"}[found.Side]
	switch found.Kind {
	case "wall":
		return "Careful, a wall " + where + ", " + place + "."
	case "door":
		return "Careful, a closed door " + where + ", " + place + "."
	}
	return "Careful, " + englishArticle(labelFor(found.Class).singular) + " " + where + ", " + place + "."
}

// maybeAnnounceObstacle sends one warning for the nearest obstacle ahead.
func (s *VisionSession) maybeAnnounceObstacle(result DetectionResult, capturedAt time.Time) {
	if result.Depth == nil {
		return
	}
	doorState := ""
	snapshot := s.assistantSnapshot()
	if snapshot.scene != nil && capturedAt.Sub(snapshot.sceneAt) <= doorStateMaxAge {
		doorState = snapshot.scene.DoorState
	}
	s.noteDepthAhead(result.Depth.AheadM, capturedAt)
	found, ok := nearestObstacle(result, doorState)
	if !ok {
		return
	}
	s.obstacleMu.Lock()
	if s.obstacles == nil {
		s.obstacles = &obstacleAnnouncer{}
	}
	announce := s.obstacles.shouldAnnounce(found, capturedAt)
	s.obstacleMu.Unlock()
	if !announce {
		return
	}
	fmt.Printf("Obstacle ahead: %s %.1fm %s\n", found.Key, found.DistanceM, found.Side)
	_ = s.send(map[string]any{
		"type":       "vision.obstacle",
		"version":    1,
		"kind":       found.Kind,
		"label":      found.Class,
		"distanceM":  math.Round(found.DistanceM*10) / 10,
		"side":       found.Side,
		"textAr":     obstacleWarning(found, true),
		"textEn":     obstacleWarning(found, false),
		"detectedAt": capturedAt.UTC().Format(time.RFC3339Nano),
	})
}
