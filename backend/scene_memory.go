package main

import (
	"context"
	"fmt"
	"math"
	"regexp"
	"slices"
	"sort"
	"strings"
	"time"
)

// Scene memory: what the camera saw recently (in this session) and spoken
// memory answers that say where something was and how long ago.
//
// Short term: every detection updates the last sighting of each object
// class (position in the frame, distance when depth was measured). Asking
// "وين الكرسي اللي شفتو؟" answers from it: "الكرسي كان على يسارك قبل شوي،
// بس مش ظاهر بالكاميرا هلق."
//
// Long term: while memory is on, a memory is saved automatically when the
// set of objects in view changes, at most every autoMemoryInterval, with a
// face-blurred photo when photo memories are allowed. Answers name the
// place (from the saved location) and the time ("قبل 5 دقايق").

const (
	sightingMaximumAge      = 15 * time.Minute
	sightingMinimumScore    = 0.5
	autoMemoryInterval      = 30 * time.Second
	autoMemoryRepeatAfter   = 5 * time.Minute
	locationHintMaximumAge  = 2 * time.Minute
	sightingPruneAfter      = 30 * time.Minute
	sightingMaximumClasses  = 80
	autoMemoryMinimumScore  = 0.6
	autoMemoryMaximumLabels = 8
)

type objectSighting struct {
	Class     string
	At        time.Time
	Box       BoundingBox
	DistanceM *float64
}

// recordSightings keeps the latest sighting of each object class.
func (s *VisionSession) recordSightings(result DetectionResult, capturedAt time.Time) {
	s.sightingMu.Lock()
	defer s.sightingMu.Unlock()
	if s.sightings == nil {
		s.sightings = map[string]objectSighting{}
	}
	for _, item := range result.Objects {
		if item.Box == nil || item.Confidence < sightingMinimumScore {
			continue
		}
		class := strings.ToLower(strings.TrimSpace(item.Name))
		if class == "" {
			continue
		}
		s.sightings[class] = objectSighting{Class: class, At: capturedAt, Box: *item.Box, DistanceM: item.DistanceM}
	}
	if len(s.sightings) > sightingMaximumClasses {
		for class, sighting := range s.sightings {
			if capturedAt.Sub(sighting.At) > sightingPruneAfter {
				delete(s.sightings, class)
			}
		}
	}
}

func (s *VisionSession) sighting(class string, now time.Time) (objectSighting, bool) {
	s.sightingMu.Lock()
	defer s.sightingMu.Unlock()
	sighting, ok := s.sightings[class]
	if !ok || now.Sub(sighting.At) > sightingMaximumAge || sighting.At.After(now.Add(2*time.Second)) {
		return objectSighting{}, false
	}
	return sighting, true
}

// asksWhereSomethingIs: "وين الكرسي", "where is my bag", "where did I see".
func asksWhereSomethingIs(question string) bool {
	text := " " + strings.ToLower(question) + " "
	for _, cue := range []string{
		" where ", "where's", " وين ", " وينو ", " وينه ", " وينها ", " أين ", " اين ",
		"شفت", "شفتو", "شفته", "شفتها", "رأيت", " saw ", " seen ",
	} {
		if strings.Contains(text, cue) {
			return true
		}
	}
	return false
}

// sideFor: where a box was in the frame, as said to the user.
func sideFor(box BoundingBox, arabic bool) string {
	center := (box.Left + box.Right) / 2
	switch {
	case center < 1.0/3.0:
		if arabic {
			return "على يسارك"
		}
		return "on your left"
	case center > 2.0/3.0:
		if arabic {
			return "على يمينك"
		}
		return "on your right"
	default:
		if arabic {
			return "قدامك"
		}
		return "in front of you"
	}
}

func spokenDistance(distance *float64, arabic bool) string {
	if distance == nil || *distance <= 0 || *distance > 15 {
		return ""
	}
	meters := math.Round(*distance*2) / 2 // nearest half metre
	if meters < 0.5 {
		meters = 0.5
	}
	if arabic {
		switch meters {
		case 0.5:
			return "على بعد نص متر تقريباً"
		case 1:
			return "على بعد متر تقريباً"
		case 1.5:
			return "على بعد متر ونص تقريباً"
		case 2:
			return "على بعد مترين تقريباً"
		}
		return fmt.Sprintf("على بعد %s متر تقريباً", trimMeters(meters))
	}
	if meters == 1 {
		return "about 1 meter away"
	}
	return fmt.Sprintf("about %s meters away", trimMeters(meters))
}

func trimMeters(value float64) string {
	if value == math.Trunc(value) {
		return fmt.Sprintf("%.0f", value)
	}
	return fmt.Sprintf("%.1f", value)
}

// spokenAgo: "قبل شوي", "قبل 5 دقايق", "مبارح" / "a moment ago", ...
func spokenAgo(then, now time.Time, arabic bool) string {
	elapsed := now.Sub(then)
	if elapsed < 0 {
		elapsed = 0
	}
	minutes := int(elapsed.Minutes())
	hours := int(elapsed.Hours())
	days := int(elapsed.Hours() / 24)
	if arabic {
		switch {
		case elapsed < 90*time.Second:
			return "قبل شوي"
		case minutes < 60:
			switch {
			case minutes <= 1:
				return "قبل دقيقة"
			case minutes == 2:
				return "قبل دقيقتين"
			case minutes <= 10:
				return fmt.Sprintf("قبل %d دقايق", minutes)
			default:
				return fmt.Sprintf("قبل %d دقيقة", minutes)
			}
		case hours < 24:
			switch {
			case hours <= 1:
				return "قبل ساعة"
			case hours == 2:
				return "قبل ساعتين"
			case hours <= 10:
				return fmt.Sprintf("قبل %d ساعات", hours)
			default:
				return fmt.Sprintf("قبل %d ساعة", hours)
			}
		case days <= 1:
			return "مبارح"
		case days == 2:
			return "قبل يومين"
		case days <= 10:
			return fmt.Sprintf("قبل %d أيام", days)
		default:
			return fmt.Sprintf("قبل %d يوم", days)
		}
	}
	switch {
	case elapsed < 90*time.Second:
		return "a moment ago"
	case minutes < 60:
		if minutes <= 1 {
			return "a minute ago"
		}
		return fmt.Sprintf("%d minutes ago", minutes)
	case hours < 24:
		if hours <= 1 {
			return "an hour ago"
		}
		return fmt.Sprintf("%d hours ago", hours)
	case days <= 1:
		return "yesterday"
	default:
		return fmt.Sprintf("%d days ago", days)
	}
}

func definiteArabic(word string) string {
	if strings.HasPrefix(word, "ال") || word == "" {
		return word
	}
	first, rest, _ := strings.Cut(word, " ")
	if rest != "" {
		return "ال" + first + " " + rest
	}
	return "ال" + word
}

func spokenObjectName(class string, arabic bool) string {
	label := labelFor(class)
	if arabic {
		return definiteArabic(label.arabic)
	}
	return "the " + label.singular
}

// recentSightingAnswer answers "where is X" from what the camera saw in
// this session. ok is false when the question names no known object or
// there is no recent sighting (the caller then uses its usual answer).
func (s *VisionSession) recentSightingAnswer(question string, arabic bool, snapshot assistantSnapshot, now time.Time) (string, bool) {
	if !asksWhereSomethingIs(question) {
		return "", false
	}
	for _, class := range queryObjectClasses(question) {
		name := spokenObjectName(class, arabic)
		for _, item := range freshDetections(snapshot, now) {
			if strings.EqualFold(item.Name, class) && item.Box != nil {
				distance := spokenDistance(item.DistanceM, arabic)
				if arabic {
					answer := name + " " + sideFor(*item.Box, true) + " هلق"
					if distance != "" {
						answer += "، " + distance
					}
					return answer + ".", true
				}
				answer := capitalizeFirst(name) + " is " + sideFor(*item.Box, false) + " now"
				if distance != "" {
					answer += ", " + distance
				}
				return answer + ".", true
			}
		}
		mention, described := s.vlmMention(class, now)
		if sighting, ok := s.sighting(class, now); ok {
			ago := spokenAgo(sighting.At, now, arabic)
			var answer string
			if arabic {
				answer = name + " كان " + sideFor(sighting.Box, true) + " " + ago + "، بس مش ظاهر بالكاميرا هلق."
			} else {
				answer = capitalizeFirst(name) + " was " + sideFor(sighting.Box, false) + " " + ago + ", but it is not in the camera view now."
			}
			if described {
				answer += describedThen(mention, arabic)
			}
			return answer, true
		}
		// Seen only by Gemini (the detector has no class for it or missed
		// it): what Gemini said, and when.
		if described {
			ago := spokenAgo(mention.At, now, arabic)
			if arabic {
				return "شفت " + name + " " + ago + ". وصفتو وقتها: " + mention.Sentence, true
			}
			return "I saw the " + name + " " + ago + ". I described it then: " + mention.Sentence, true
		}
	}
	return "", false
}

// vlmMention is the latest Gemini sentence that named an object, kept for
// the session: the detector only knows left/right, Gemini says what the
// object was on or next to ("a mouse on a paper, with a bottle nearby").
type vlmMention struct {
	Sentence string
	At       time.Time
}

func (s *VisionSession) noteVLMMentions(answer string, at time.Time) {
	if vlmAnswerIsUnsure(answer) {
		return
	}
	classes := objectsNamedIn(answer)
	if len(classes) == 0 {
		return
	}
	s.sightingMu.Lock()
	defer s.sightingMu.Unlock()
	if s.vlmMentions == nil {
		s.vlmMentions = map[string]vlmMention{}
	}
	for _, class := range classes {
		s.vlmMentions[class] = vlmMention{Sentence: strings.TrimSpace(answer), At: at}
	}
}

func (s *VisionSession) vlmMention(class string, now time.Time) (vlmMention, bool) {
	s.sightingMu.Lock()
	defer s.sightingMu.Unlock()
	mention, ok := s.vlmMentions[class]
	if !ok || now.Sub(mention.At) > sightingMaximumAge || mention.At.After(now.Add(2*time.Second)) {
		return vlmMention{}, false
	}
	return mention, true
}

func describedThen(mention vlmMention, arabic bool) string {
	if arabic {
		return " وصفتو وقتها: " + mention.Sentence
	}
	return " I described it then: " + mention.Sentence
}

func capitalizeFirst(value string) string {
	if value == "" {
		return value
	}
	return strings.ToUpper(value[:1]) + value[1:]
}

// maybeAutoRemember saves a memory when the objects in view change, at most
// every autoMemoryInterval (the same view is saved again after
// autoMemoryRepeatAfter). The continuous pipeline is never slowed: saving
// runs in the background and is skipped while another save is running.
func (s *VisionSession) maybeAutoRemember(result DetectionResult, capturedAt time.Time) {
	enabled, semanticConsent, mediaConsent, locationConsent := s.memoryPreferences()
	if !enabled || activeMemoryStore == nil {
		return
	}
	labels := []string{}
	seen := map[string]bool{}
	for _, item := range result.Objects {
		name := strings.ToLower(item.Name)
		if item.Confidence < autoMemoryMinimumScore || seen[name] {
			continue
		}
		seen[name] = true
		labels = append(labels, name)
	}
	if len(labels) == 0 {
		return
	}
	sort.Strings(labels)
	if len(labels) > autoMemoryMaximumLabels {
		labels = labels[:autoMemoryMaximumLabels]
	}
	key := strings.Join(labels, ",")
	s.sightingMu.Lock()
	since := capturedAt.Sub(s.lastAutoMemoryAt)
	if since < autoMemoryInterval || (key == s.lastAutoMemoryKey && since < autoMemoryRepeatAfter) {
		s.sightingMu.Unlock()
		return
	}
	s.lastAutoMemoryAt = capturedAt
	s.lastAutoMemoryKey = key
	hint, hintAt := s.locationHint, s.locationHintAt
	s.sightingMu.Unlock()

	snapshot := s.assistantSnapshot()
	frameFresh := !snapshot.frameAt.IsZero() && capturedAt.Sub(snapshot.frameAt).Abs() <= 5*time.Second
	remember := func() {
		s.rememberWithPersonalItems(result, capturedAt, snapshot, frameFresh,
			semanticConsent, mediaConsent, locationConsent, hint, hintAt)
	}
	if frameFresh {
		go remember() // the personal-item search must not hold up detections
	} else {
		remember()
	}
}

// personalItems are small things people lose that the continuous detector
// does not know. They are looked for (open-vocabulary) only on the frame of
// an automatic memory, at most every 30 s, so "where did I leave my keys?"
// can be answered from memory.
var personalItems = []string{"keys", "wallet", "glasses"}

const personalItemMinimumScore = 0.3

// personalItemSearch is replaced in tests.
var personalItemSearch = callObjectSearchTerms

func (s *VisionSession) rememberWithPersonalItems(
	result DetectionResult, capturedAt time.Time, snapshot assistantSnapshot, frameFresh bool,
	semanticConsent, mediaConsent, locationConsent bool, hint *memoryLocationInput, hintAt time.Time,
) {
	observation, meaningful := detectionMemoryObservation(s.userID, result, capturedAt)
	if frameFresh {
		ctx, cancel := context.WithTimeout(s.ctx, 4*time.Second)
		found, err := personalItemSearch(ctx, personalItems, snapshot.frame)
		cancel()
		if err == nil {
			observation, meaningful = addPersonalItems(observation, meaningful, found.Matches, s.userID, capturedAt)
		}
	}
	if !meaningful {
		return
	}
	observation.LocationStatus = "not_requested"
	if locationConsent && hint != nil && capturedAt.Sub(hintAt) <= locationHintMaximumAge {
		latitude, longitude := hint.Latitude, hint.Longitude
		acquired := hintAt
		observation.Latitude, observation.Longitude = &latitude, &longitude
		observation.AccuracyMeters = hint.AccuracyMeters
		observation.LocationAcquiredAt = &acquired
		observation.LocationStatus = "available"
	}
	var frame *RawFrame
	if mediaConsent && frameFresh {
		frameCopy := snapshot.frame
		frame = &frameCopy
	}
	s.rememberObservation(observation, semanticConsent, mediaConsent, frame)
}

// addPersonalItems adds keys, wallet or glasses found on the memory frame
// to an automatic memory ("Observed laptop on the left, keys on the right.").
// Only items are added; a memory with only personal items is kept as well.
func addPersonalItems(
	observation MemoryObservation, meaningful bool, matches []Detection, ownerID string, capturedAt time.Time,
) (MemoryObservation, bool) {
	descriptions := []string{}
	for _, match := range matches {
		name := strings.ToLower(strings.TrimSpace(match.Name))
		if match.Confidence < personalItemMinimumScore || !slices.Contains(personalItems, name) ||
			slices.Contains(observation.ObjectLabels, name) {
			continue
		}
		observation.ObjectLabels = append(observation.ObjectLabels, name)
		descriptions = append(descriptions, name+directionForBox(match.Box, false))
	}
	if len(descriptions) == 0 {
		return observation, meaningful
	}
	if !meaningful {
		observation = MemoryObservation{
			OwnerID: ownerID, CreatedAt: capturedAt, Source: "local:yolo",
			ObjectLabels: observation.ObjectLabels,
			Summary:      "Observed " + strings.Join(descriptions, ", ") + ".",
		}
		return observation, true
	}
	observation.Summary = strings.TrimSuffix(observation.Summary, ".") + ", " +
		strings.Join(descriptions, ", ") + "."
	return observation, true
}

// setLocationHint stores the phone's approximate position for automatic
// memories (sent only when the user allowed memory location).
func (s *VisionSession) setLocationHint(location *memoryLocationInput, now time.Time) error {
	if location == nil {
		return fmt.Errorf("location is required")
	}
	_, _, _, locationConsent := s.memoryPreferences()
	if !locationConsent {
		return fmt.Errorf("memory location consent is not active")
	}
	acquiredAt, err := time.Parse(time.RFC3339Nano, location.AcquiredAt)
	if err != nil {
		return fmt.Errorf("location acquisition time is invalid")
	}
	acquiredAt = acquiredAt.UTC()
	if age := now.Sub(acquiredAt); age > locationHintMaximumAge || age < -2*time.Second {
		return fmt.Errorf("location hint is stale")
	}
	// Coordinate and accuracy checks shared with explicit memory requests
	// (their age limit is checked above instead).
	check := MemoryObservation{}
	if err := applyRequestedMemoryLocation(&check, true, true, location, acquiredAt); err != nil {
		return err
	}
	copied := *location
	s.sightingMu.Lock()
	s.locationHint = &copied
	s.locationHintAt = acquiredAt
	s.sightingMu.Unlock()
	return nil
}

// --- spoken long-term memory answers ---

var observedListPattern = regexp.MustCompile(`Observed (.+?)\.`)

var englishSides = []struct{ suffix, english, arabic string }{
	{" on the left", "on your left", "على يسارك"},
	{" on the right", "on your right", "على يمينك"},
	{" in the center", "in front of you", "قدامك"},
}

type rememberedObject struct {
	class string
	side  string // as stored, e.g. " on the left"
}

func rememberedObjects(summary string) []rememberedObject {
	match := observedListPattern.FindStringSubmatch(summary)
	if match == nil {
		return nil
	}
	objects := []rememberedObject{}
	for _, part := range strings.Split(match[1], ", ") {
		part = strings.TrimSpace(strings.TrimPrefix(strings.TrimPrefix(part, "a "), "an "))
		object := rememberedObject{class: part}
		for _, side := range englishSides {
			if strings.HasSuffix(part, side.suffix) {
				object = rememberedObject{class: strings.TrimSuffix(part, side.suffix), side: side.suffix}
				break
			}
		}
		if object.class != "" {
			objects = append(objects, object)
		}
	}
	return objects
}

func (o rememberedObject) spoken(arabic bool) string {
	label := labelFor(o.class)
	name := englishArticle(label.singular)
	if arabic {
		name = label.arabic
	}
	for _, side := range englishSides {
		if o.side == side.suffix {
			if arabic {
				return name + " " + side.arabic
			}
			return name + " " + side.english
		}
	}
	return name
}

// arabicMemorySummary is the Arabic form of a stored "Observed ..." summary
// for the Arabic dashboard ("شاف: تلفزيون قدامه، ماوس على يمينه."). Empty
// when the summary has no objects.
func arabicMemorySummary(summary string) string {
	objects := rememberedObjects(summary)
	if len(objects) == 0 {
		return ""
	}
	sides := map[string]string{
		" on the left": "على اليسار", " on the right": "على اليمين", " in the center": "بالنص",
	}
	parts := []string{}
	for _, object := range objects {
		part := labelFor(object.class).arabic
		if side := sides[object.side]; side != "" {
			part += " " + side
		}
		parts = append(parts, part)
	}
	return "انشاف: " + strings.Join(parts, "، ") + "."
}

// placePhrase: "قريب من شارع الحمرا، بالحمرا" / "near Hamra Street, in Hamra".
func placePhrase(place placeName, arabic bool) string {
	where := []string{}
	for _, value := range []string{place.Area, place.City} {
		if value != "" {
			where = append(where, value)
		}
	}
	if arabic {
		phrase := ""
		if place.Road != "" {
			phrase = "قريب من " + place.Road
		}
		if len(where) > 0 {
			if phrase != "" {
				phrase += "، "
			}
			phrase += "ب" + strings.Join(where, "، ")
		}
		return phrase
	}
	phrase := ""
	if place.Road != "" {
		phrase = "near " + place.Road
	}
	if len(where) > 0 {
		if phrase != "" {
			phrase += ", "
		}
		phrase += "in " + strings.Join(where, ", ")
	}
	return phrase
}

// memoryAnswerAt builds the spoken answer for the best memory match.
// place is a phrase from placePhrase ("" when unknown).
func memoryAnswerAt(language, query string, result MemorySearchResult, now time.Time, place string) string {
	arabic := strings.HasPrefix(language, "ar")
	if len(result.Items) == 0 {
		if arabic {
			return "ما لقيت شي بالذاكرة عن هالسؤال."
		}
		return "I found nothing in memory about that."
	}
	item := result.Items[0].Observation
	ago := spokenAgo(item.CreatedAt, now, arabic)
	hasLocation := item.LocationStatus == "available" && item.Latitude != nil && item.Longitude != nil

	what := ""
	objects := rememberedObjects(item.Summary)
	wanted := queryObjectClasses(query)
	for _, object := range objects {
		for _, class := range wanted {
			if object.class == class {
				what = object.spoken(arabic)
			}
		}
	}
	if what == "" && len(objects) > 0 {
		parts := []string{}
		for index, object := range objects {
			if index == 3 {
				break
			}
			parts = append(parts, object.spoken(arabic))
		}
		what = joinNatural(parts, arabic)
	}

	var sentence string
	switch {
	case what != "":
		if arabic {
			sentence = "شفت " + what + " " + ago
		} else {
			sentence = "I saw " + what + " " + ago
		}
	case item.ExtractedText != "":
		text := cleanAssistantText(item.ExtractedText, 160)
		if arabic {
			sentence = ago + " قريت: " + text
		} else {
			sentence = capitalizeFirst(ago) + " I read: " + text
		}
	default:
		if arabic {
			sentence = "لقيت ذكرى من " + ago
		} else {
			sentence = "I found a memory from " + ago
		}
	}

	switch {
	case place != "":
		sentence += map[bool]string{true: "، ", false: ", "}[arabic] + place
	case memoryQuestionAsksLocation(query) && !hasLocation:
		if arabic {
			sentence += "، بس ما انحفظ موقع معها"
		} else {
			sentence += ", but no location was saved with it"
		}
	case memoryQuestionAsksLocation(query):
		if arabic {
			sentence += "، والموقع محفوظ بس ما قدرت لاقي اسم المكان هلق"
		} else {
			sentence += ". The location is saved, but I could not find the place name right now"
		}
	}
	if arabic {
		return sentence + ". يمكن يكون تغيّر من وقتها."
	}
	return sentence + ". It may have changed since."
}
