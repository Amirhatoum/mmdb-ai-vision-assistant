package main

import (
	"strings"
	"testing"
	"time"
)

func float(value float64) *float64 { return &value }

func TestSpokenAgo(t *testing.T) {
	now := time.Date(2026, 11, 28, 12, 0, 0, 0, time.UTC)
	cases := []struct {
		ago    time.Duration
		ar, en string
	}{
		{30 * time.Second, "قبل شوي", "a moment ago"},
		{2 * time.Minute, "قبل دقيقتين", "2 minutes ago"},
		{5 * time.Minute, "قبل 5 دقايق", "5 minutes ago"},
		{25 * time.Minute, "قبل 25 دقيقة", "25 minutes ago"},
		{70 * time.Minute, "قبل ساعة", "an hour ago"},
		{3 * time.Hour, "قبل 3 ساعات", "3 hours ago"},
		{30 * time.Hour, "مبارح", "yesterday"},
		{4 * 24 * time.Hour, "قبل 4 أيام", "4 days ago"},
	}
	for _, c := range cases {
		if got := spokenAgo(now.Add(-c.ago), now, true); got != c.ar {
			t.Errorf("%v ar: %q want %q", c.ago, got, c.ar)
		}
		if got := spokenAgo(now.Add(-c.ago), now, false); got != c.en {
			t.Errorf("%v en: %q want %q", c.ago, got, c.en)
		}
	}
}

func TestRecentSightingAnswersWhereTheObjectWas(t *testing.T) {
	session := newVisionSession("scene-memory-user")
	defer unregisterVisionSession(session)
	now := time.Now().UTC()
	session.recordSightings(DetectionResult{Objects: []Detection{{
		Name: "chair", Confidence: 0.8, Box: &BoundingBox{Left: 0.02, Top: 0.4, Right: 0.25, Bottom: 0.9},
	}}}, now.Add(-40*time.Second))

	// Not in view now: where it was and when.
	answer, ok := session.recentSightingAnswer("وين الكرسي اللي شفتو؟", true, assistantSnapshot{}, now)
	if !ok || answer != "الكرسي كان على يسارك قبل شوي، بس مش ظاهر بالكاميرا هلق." {
		t.Fatalf("arabic recent sighting: ok=%v %q", ok, answer)
	}
	answer, ok = session.recentSightingAnswer("where is the chair I saw?", false, assistantSnapshot{}, now)
	if !ok || !strings.Contains(answer, "was on your left a moment ago") {
		t.Fatalf("english recent sighting: ok=%v %q", ok, answer)
	}

	// In view now: where it is, with the distance when measured.
	snapshot := assistantSnapshot{detectionsAt: now, detections: DetectionResult{Objects: []Detection{{
		Name: "chair", Confidence: 0.9, DistanceM: float(1.1),
		Box: &BoundingBox{Left: 0.4, Top: 0.4, Right: 0.6, Bottom: 0.9},
	}}}}
	answer, ok = session.recentSightingAnswer("وين الكرسي؟", true, snapshot, now)
	if !ok || answer != "الكرسي قدامك هلق، على بعد متر تقريباً." {
		t.Fatalf("visible chair: ok=%v %q", ok, answer)
	}

	// Too old, never seen, or not a where-question: the usual path answers.
	if _, ok := session.recentSightingAnswer("وين الكرسي؟", true, assistantSnapshot{}, now.Add(20*time.Minute)); ok {
		t.Fatal("a sighting older than 15 minutes must not be used")
	}
	if _, ok := session.recentSightingAnswer("وين الطاولة؟", true, assistantSnapshot{}, now); ok {
		t.Fatal("an object never seen has no recent sighting")
	}
	if _, ok := session.recentSightingAnswer("شو قدامي؟", true, assistantSnapshot{}, now); ok {
		t.Fatal("not a where-question")
	}
}

func TestMemoryAnswerSaysWhatWhereAndWhenInArabic(t *testing.T) {
	now := time.Date(2026, 11, 28, 12, 0, 0, 0, time.UTC)
	latitude, longitude := 33.89, 35.48
	result := MemorySearchResult{Items: []MemoryMatch{{Observation: MemoryObservation{
		CreatedAt:      now.Add(-5 * time.Minute),
		Summary:        "Observed person in the center, backpack on the right.",
		ObjectLabels:   []string{"person", "backpack"},
		LocationStatus: "available", Latitude: &latitude, Longitude: &longitude,
	}}}}
	answer := memoryAnswerAt("ar", "وين شفت الشنطة؟", result, now,
		placePhrase(placeName{Road: "شارع بلس", Area: "الحمرا"}, true))
	want := "شفت حقيبة ظهر على يمينك قبل 5 دقايق، قريب من شارع بلس، بالحمرا. يمكن يكون تغيّر من وقتها."
	if answer != want {
		t.Fatalf("arabic memory answer:\n got %q\nwant %q", answer, want)
	}
	if strings.Contains(answer, "Observed") {
		t.Fatal("arabic answer must not read the English summary")
	}
}

func TestAutoMemoryIsThrottledAndChangeBased(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	defer unregisterVisionSession(session)
	store, err := newLocalMemoryStore(t.TempDir() + "/memory.json")
	if err != nil {
		t.Fatal(err)
	}
	previous := activeMemoryStore
	activeMemoryStore = store
	t.Cleanup(func() { activeMemoryStore = previous })
	session.configureMemory(true, false, false, false)

	base := time.Now().UTC()
	chair := DetectionResult{Objects: []Detection{{Name: "chair", Confidence: 0.9, Box: &BoundingBox{Left: 0, Top: 0, Right: 0.3, Bottom: 0.5}}}}
	table := DetectionResult{Objects: []Detection{{Name: "dining table", Confidence: 0.9, Box: &BoundingBox{Left: 0.5, Top: 0.5, Right: 1, Bottom: 1}}}}
	session.maybeAutoRemember(chair, base)
	waitForMemorySlot(t, session)
	session.maybeAutoRemember(table, base.Add(10*time.Second)) // too soon
	waitForMemorySlot(t, session)
	session.maybeAutoRemember(chair, base.Add(40*time.Second)) // same view, not 5 min
	waitForMemorySlot(t, session)
	session.maybeAutoRemember(table, base.Add(45*time.Second)) // changed, 45 s later
	waitForMemorySlot(t, session)
	items, err := store.List(t.Context(), memoryOwnerOne, 10, 0)
	if err != nil || len(items) != 2 {
		t.Fatalf("automatic memories saved = %d (%v), want 2", len(items), err)
	}
}

func waitForMemorySlot(t *testing.T, session *VisionSession) {
	t.Helper()
	deadline := time.Now().Add(2 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case session.memorySlots <- struct{}{}:
			<-session.memorySlots
			return
		default:
			time.Sleep(5 * time.Millisecond)
		}
	}
	t.Fatal("memory save did not finish")
}

func TestObstacleWarningsForObjectsAndWalls(t *testing.T) {
	chairAhead := DetectionResult{
		Objects: []Detection{{Name: "chair", Confidence: 0.8, DistanceM: float(1.0),
			Box: &BoundingBox{Left: 0.35, Top: 0.4, Right: 0.65, Bottom: 0.95}}},
		Depth: &DepthSummary{Unit: "meters", AheadM: 1.0, AheadSurface: 0.2},
	}
	found, ok := nearestObstacle(chairAhead, "")
	if !ok || found.Kind != "object" || found.Side != "center" {
		t.Fatalf("chair ahead: %#v %v", found, ok)
	}
	if text := obstacleWarning(found, true); text != "انتبه، في كرسي قدامك، على بعد متر تقريباً." {
		t.Fatalf("arabic chair warning: %q", text)
	}
	if text := obstacleWarning(found, false); text != "Careful, a chair ahead, about 1 meter away." {
		t.Fatalf("english chair warning: %q", text)
	}

	wall := DetectionResult{Depth: &DepthSummary{Unit: "meters", AheadM: 1.2, AheadSurface: 0.9, AheadVertical: true}}
	floor := DetectionResult{Depth: &DepthSummary{Unit: "meters", AheadM: 0.6, AheadSurface: 0.9}}
	if _, ok := nearestObstacle(floor, ""); ok {
		t.Fatal("floor (not vertical) must never be a wall")
	}
	found, ok = nearestObstacle(wall, "")
	if !ok || found.Kind != "wall" {
		t.Fatalf("wall: %#v %v", found, ok)
	}
	if found, _ = nearestObstacle(wall, "closed"); found.Kind != "door" {
		t.Fatalf("closed door: %#v", found)
	}

	// Far away, off to the side, or a single object sticking out at 1.2 m
	// in an open room: no warning for those.
	far := DetectionResult{Depth: &DepthSummary{Unit: "meters", AheadM: 3.0, AheadSurface: 0.9}}
	side := DetectionResult{Objects: []Detection{{Name: "chair", Confidence: 0.8, DistanceM: float(0.8),
		Box: &BoundingBox{Left: 0.0, Top: 0.4, Right: 0.2, Bottom: 0.9}}}, Depth: &DepthSummary{Unit: "meters", AheadM: 4}}
	for name, result := range map[string]DetectionResult{"far": far, "side": side} {
		if _, ok := nearestObstacle(result, ""); ok {
			t.Fatalf("%s must not warn", name)
		}
	}

	// Repeats: not within the gap, again only when clearly closer.
	announcer := &obstacleAnnouncer{}
	now := time.Now()
	chair := obstacle{Key: "object:chair", DistanceM: 2.0}
	if !announcer.shouldAnnounce(chair, now) {
		t.Fatal("first warning must be spoken")
	}
	chair.DistanceM = 1.9
	if announcer.shouldAnnounce(chair, now.Add(3*time.Second)) {
		t.Fatal("same obstacle at the same distance must not repeat")
	}
	chair.DistanceM = 1.2
	if !announcer.shouldAnnounce(chair, now.Add(6*time.Second)) {
		t.Fatal("an obstacle that got closer must be repeated")
	}
	if announcer.shouldAnnounce(obstacle{Key: "wall", DistanceM: 1}, now.Add(7*time.Second)) {
		t.Fatal("warnings must be at least 2.5 s apart")
	}
}

func TestTooCloseFrames(t *testing.T) {
	dark := RawFrame{Width: 64, Height: 64, Pixels: make([]byte, 64*64*3)}
	if tooClose, isDark := frameTooClose(dark); !tooClose || !isDark {
		t.Fatal("a black frame is too close (covered)")
	}
	flat := RawFrame{Width: 64, Height: 64, Pixels: make([]byte, 64*64*3)}
	for index := range flat.Pixels {
		flat.Pixels[index] = 140
	}
	if tooClose, isDark := frameTooClose(flat); !tooClose || isDark {
		t.Fatal("a featureless bright frame is too close")
	}
	if tooClose, _ := frameTooClose(checkerFrame(64, 64)); tooClose {
		t.Fatal("a detailed frame is not too close")
	}

	session := newVisionSession("close-view-user")
	defer unregisterVisionSession(session)
	start := time.Now().UTC()
	for step := 0; step <= 8; step++ {
		session.observeCloseView(flat, start.Add(time.Duration(step)*300*time.Millisecond))
	}
	if answer, ok := session.tooCloseAnswer(true, start.Add(2400*time.Millisecond)); !ok || !strings.Contains(answer, "قريبة كتير") {
		t.Fatalf("too-close answer: ok=%v %q", ok, answer)
	}
	// A wall measured 2 m away is not "too close" even if featureless.
	session.noteDepthAhead(2.0, start.Add(2500*time.Millisecond))
	session.observeCloseView(flat, start.Add(2700*time.Millisecond))
	if _, ok := session.tooCloseAnswer(true, start.Add(2700*time.Millisecond)); ok {
		t.Fatal("depth says the surface is far: not too close")
	}
}

func TestMetricDepthResultsValidate(t *testing.T) {
	result := DetectionResult{
		DistanceUnit: "meters",
		Objects:      []Detection{{Name: "chair", Confidence: 0.7, DistanceM: float(1.4)}},
		Depth:        &DepthSummary{Unit: "meters", AheadM: 1.4, AheadSurface: 0.3, LeftM: float(2)},
	}
	if err := validateDetectionResult(&result); err != nil {
		t.Fatal(err)
	}
	result.Objects[0].DistanceM = float(-1)
	if err := validateDetectionResult(&result); err == nil {
		t.Fatal("negative distance must be rejected")
	}
}

func TestLocationHintNeedsConsentAndIsFresh(t *testing.T) {
	session := newVisionSession(memoryOwnerOne)
	defer unregisterVisionSession(session)
	now := time.Now().UTC()
	hint := &memoryLocationInput{Latitude: 33.89, Longitude: 35.48, AcquiredAt: now.Add(-time.Minute).Format(time.RFC3339Nano)}
	if err := session.setLocationHint(hint, now); err == nil {
		t.Fatal("a location hint without memory location consent must be refused")
	}
	session.configureMemory(true, false, false, true)
	if err := session.setLocationHint(hint, now); err != nil {
		t.Fatalf("a one-minute-old hint must be accepted: %v", err)
	}
	stale := *hint
	stale.AcquiredAt = now.Add(-5 * time.Minute).Format(time.RFC3339Nano)
	if err := session.setLocationHint(&stale, now); err == nil {
		t.Fatal("a five-minute-old hint must be refused")
	}
	bad := *hint
	bad.Latitude = 123
	if err := session.setLocationHint(&bad, now); err == nil {
		t.Fatal("invalid coordinates must be refused")
	}
}

func TestNoWallForLaptopTableOrThingsInHand(t *testing.T) {
	// Laptop screen held close: flat and vertical, but the laptop is
	// detected in the middle (and it is nearer than a walked-into wall).
	laptop := DetectionResult{
		Objects: []Detection{{Name: "laptop", Confidence: 0.8, DistanceM: float(0.5),
			Box: &BoundingBox{Left: 0.2, Top: 0.2, Right: 0.8, Bottom: 0.9}}},
		Depth: &DepthSummary{Unit: "meters", AheadM: 0.5, AheadSurface: 0.95, AheadVertical: true},
	}
	if found, ok := nearestObstacle(laptop, ""); ok {
		t.Fatalf("laptop screen announced: %#v", found)
	}
	// Same surface at 1 m with a laptop in the middle: still not a wall.
	laptop.Depth.AheadM = 1.0
	if found, ok := nearestObstacle(laptop, ""); ok {
		t.Fatalf("detected laptop in the middle announced as %#v", found)
	}
	// A table close ahead is a table, never a wall.
	table := DetectionResult{
		Objects: []Detection{{Name: "dining table", Confidence: 0.7, DistanceM: float(0.9),
			Box: &BoundingBox{Left: 0.1, Top: 0.5, Right: 0.9, Bottom: 1}}},
		Depth: &DepthSummary{Unit: "meters", AheadM: 0.9, AheadSurface: 0.9, AheadVertical: true},
	}
	if found, ok := nearestObstacle(table, ""); !ok || found.Kind != "object" || found.Class != "dining table" {
		t.Fatalf("table: %#v %v", found, ok)
	}
	// A phone in the hand is not an obstacle.
	phone := DetectionResult{Objects: []Detection{{Name: "cell phone", Confidence: 0.9, DistanceM: float(0.4),
		Box: &BoundingBox{Left: 0.4, Top: 0.5, Right: 0.6, Bottom: 0.8}}}}
	if found, ok := nearestObstacle(phone, ""); ok {
		t.Fatalf("phone announced: %#v", found)
	}
}

func TestWallNeedsTwoFramesInARow(t *testing.T) {
	announcer := &obstacleAnnouncer{}
	now := time.Now()
	wall := obstacle{Key: "wall", Kind: "wall", DistanceM: 1.2}
	if announcer.shouldAnnounce(wall, now) {
		t.Fatal("a wall seen once must not be announced")
	}
	if !announcer.shouldAnnounce(wall, now.Add(1500*time.Millisecond)) {
		t.Fatal("a wall seen twice at the same distance must be announced")
	}
	other := &obstacleAnnouncer{}
	other.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 1.9}, now)
	if other.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.5}, now.Add(300*time.Millisecond)) {
		t.Fatal("a jump no walk can make is depth noise, not a wall")
	}
	farther := &obstacleAnnouncer{}
	farther.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.8}, now)
	if farther.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 1.8}, now.Add(time.Second)) {
		t.Fatal("a surface that jumped away is not confirmed")
	}
}

func TestWallIsAnnouncedWhenWalkingFastTowardsIt(t *testing.T) {
	// Depth every ~1.2 s while walking at ~1 m/s: 1.9 m, then 0.8 m.
	announcer := &obstacleAnnouncer{}
	now := time.Now()
	announcer.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 1.9}, now)
	if !announcer.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.8}, now.Add(1200*time.Millisecond)) {
		t.Fatal("walking fast into a wall must be announced")
	}
	// Still approaching at 0.5 m: announced although a steady 0.5 m
	// surface (a screen held up) is not.
	late := &obstacleAnnouncer{}
	late.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 1.3}, now)
	if !late.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.5}, now.Add(time.Second)) {
		t.Fatal("a wall reached at 0.5 m while approaching must be announced")
	}
	steady := &obstacleAnnouncer{}
	steady.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.5}, now)
	if steady.shouldAnnounce(obstacle{Key: "wall", Kind: "wall", DistanceM: 0.5}, now.Add(time.Second)) {
		t.Fatal("a steady surface at 0.5 m is something held up, not a wall")
	}
	wall := DetectionResult{Depth: &DepthSummary{Unit: "meters", AheadM: 1.9, AheadSurface: 0.9, AheadVertical: true}}
	if _, ok := nearestObstacle(wall, ""); !ok {
		t.Fatal("a wall at 1.9 m is a candidate")
	}
}

func TestArabicQuestionsAboutNewObjectsUseSearch(t *testing.T) {
	target, ok := parseObjectSearchTarget("في دمبل؟")
	if !ok || target.Prompt != "dumbbell" {
		t.Fatalf("dumbbell search: %#v %v", target, ok)
	}
	if _, ok := parseObjectSearchTarget("في حدا قدامي؟"); ok {
		t.Fatal("people are answered by the fast continuous detector")
	}
	if _, ok := parseObjectSearchTarget("في شي قدامي؟"); ok {
		t.Fatal("a general question is not an object search")
	}
}
