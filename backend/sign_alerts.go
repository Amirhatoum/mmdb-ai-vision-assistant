package main

import (
	"context"
	"fmt"
	"regexp"
	"strings"
	"time"
	"unicode"
)

// Important-sign announcements: camera frame -> PaddleOCR -> normalisation
// -> phrase classification -> temporal confirmation -> one announcement.
//
// Only signs whose meaning is carried by text are supported. Symbol-only
// signs need a validated visual classifier and are not claimed here; this is
// not a comprehensive or safety-certified sign detector.

type signKind string

const (
	signEmergencyExit signKind = "emergency_exit"
	signNoEntry       signKind = "no_entry"
	signExit          signKind = "exit"
	signEntrance      signKind = "entrance"
	signStop          signKind = "stop"
	signCaution       signKind = "caution"
	signNoPedestrians signKind = "no_pedestrians"
	signRoom          signKind = "room"
)

// Ordered by priority: the first matching kind wins, so "emergency exit"
// is not also announced as "exit" and "no entry" never as "entrance".
var signPhrases = []struct {
	kind    signKind
	phrases []string
}{
	{signEmergencyExit, []string{"emergency exit", "fire exit", "مخرج طوارئ", "مخرج الطوارئ", "مخرج طوارى", "مخرج الطوارى", "مخرج النجاه", "مخرج نجاه"}},
	{signNoPedestrians, []string{"no pedestrians", "no pedestrian access", "pedestrians prohibited", "no pedestrian crossing", "ممنوع مرور المشاه", "ممنوع عبور المشاه", "يمنع مرور المشاه", "ممنوع المشاه", "مرور المشاه ممنوع"}},
	{signNoEntry, []string{"no entry", "do not enter", "no admittance", "authorized personnel only", "authorised personnel only", "staff only", "restricted area", "ممنوع الدخول", "الدخول ممنوع", "يمنع الدخول", "ممنوع دخول", "منطقه محظوره", "للموظفين فقط", "دخول ممنوع"}},
	{signExit, []string{"exit", "way out", "خروج", "مخرج", "الخروج", "المخرج"}},
	{signEntrance, []string{"entrance", "entry", "way in", "دخول", "مدخل", "الدخول", "المدخل"}},
	{signStop, []string{"stop", "قف"}},
	{signCaution, []string{"caution", "warning", "danger", "wet floor", "انتبه", "تحذير", "خطر", "احذر", "حذار", "انتباه"}},
}

// normalizeSignText folds Arabic letter variants and diacritics and keeps
// words separated by single spaces, so OCR spelling variations still match.
func normalizeSignText(text string) string {
	replacer := strings.NewReplacer(
		"أ", "ا", "إ", "ا", "آ", "ا", "ٱ", "ا",
		"ة", "ه", "ى", "ي", "ئ", "ي", "ؤ", "و", "ء", "",
		"ـ", "",
		// PaddleOCR's Arabic model often returns Persian letter forms.
		"ک", "ك", "ی", "ي", "ہ", "ه", "ۀ", "ه",
	)
	text = replacer.Replace(strings.ToLower(text))
	var builder strings.Builder
	for _, r := range text {
		switch {
		case r >= 0x064B && r <= 0x065F, r == 0x0670:
			// Arabic diacritics.
		case unicode.IsLetter(r) || unicode.IsDigit(r):
			builder.WriteRune(r)
		default:
			builder.WriteRune(' ')
		}
	}
	return " " + strings.Join(strings.Fields(builder.String()), " ") + " "
}

// signReading is what gets announced: the kind, plus a room number or an
// arrow/word direction when the sign carries one.
type signReading struct {
	Kind      signKind
	Detail    string // room number, e.g. "204"
	Direction string // "left", "right" or "ahead"
}

// key separates readings that must be confirmed and de-duplicated on their
// own (room 204 and room 205 are different signs).
func (r signReading) key() signKind {
	return signKind(string(r.Kind) + "|" + r.Detail + "|" + r.Direction)
}

var roomPattern = regexp.MustCompile(`(?:^| )(?:room|rm|office|lab|hall|classroom|غرفه|الغرفه|مكتب|قاعه|القاعه|مختبر)(?: no| number| رقم)? ([0-9]{1,4}[a-z]?)(?: |$)`)

var arabicDigits = strings.NewReplacer(
	"٠", "0", "١", "1", "٢", "2", "٣", "3", "٤", "4", "٥", "5", "٦", "6", "٧", "7", "٨", "8", "٩", "9",
	// Extended (Persian) digits, which OCR sometimes returns for Arabic signs.
	"۰", "0", "۱", "1", "۲", "2", "۳", "3", "۴", "4", "۵", "5", "۶", "6", "۷", "7", "۸", "8", "۹", "9",
)

// signDirection reads arrows from the raw OCR text and direction words from
// the normalised text. Only one unambiguous direction is reported.
func signDirection(raw, normalized string) string {
	found := map[string]bool{}
	for _, r := range raw {
		switch r {
		case '→', '➡', '⇒', '➔', '⟶':
			found["right"] = true
		case '←', '⬅', '⇐', '⟵':
			found["left"] = true
		case '↑', '⬆', '⇑':
			found["ahead"] = true
		}
	}
	for word, direction := range map[string]string{
		" right ": "right", " يمين ": "right", " اليمين ": "right", " لليمين ": "right",
		" left ": "left", " يسار ": "left", " اليسار ": "left", " لليسار ": "left",
		" straight ahead ": "ahead",
	} {
		if strings.Contains(normalized, word) {
			found[direction] = true
		}
	}
	if len(found) != 1 {
		return ""
	}
	for direction := range found {
		return direction
	}
	return ""
}

// readSign classifies OCR text into an announceable sign reading.
func readSign(text string) (signReading, bool) {
	normalized := normalizeSignText(arabicDigits.Replace(text))
	kind, ok := classifySignNormalized(normalized)
	reading := signReading{Kind: kind}
	if !ok {
		match := roomPattern.FindStringSubmatch(strings.TrimSpace(normalized))
		if match == nil {
			return signReading{}, false
		}
		reading = signReading{Kind: signRoom, Detail: strings.ToUpper(match[1])}
	}
	switch reading.Kind {
	case signExit, signEmergencyExit, signEntrance, signRoom:
		reading.Direction = signDirection(text, normalized)
	}
	return reading, true
}

// classifySign returns the most important sign kind in the OCR text.
func classifySign(text string) (signKind, bool) {
	reading, ok := readSign(text)
	return reading.Kind, ok
}

func classifySignNormalized(normalized string) (signKind, bool) {
	if strings.TrimSpace(normalized) == "" {
		return "", false
	}
	// OCR often inserts a stray letter between words ("ممنوع ا الدخول",
	// "EMERGENCY I EXIT"); without this, "no entry" read as "entrance".
	kept := []string{}
	for _, word := range strings.Fields(normalized) {
		if len([]rune(word)) > 1 {
			kept = append(kept, word)
		}
	}
	compact := " " + strings.Join(kept, " ") + " "
	for _, entry := range signPhrases {
		for _, phrase := range entry.phrases {
			needle := " " + normalizeSignTextPhrase(phrase) + " "
			if strings.Contains(normalized, needle) || strings.Contains(compact, needle) {
				return entry.kind, true
			}
		}
	}
	return "", false
}

func normalizeSignTextPhrase(phrase string) string {
	return strings.TrimSpace(normalizeSignText(phrase))
}

// signConfirmer requires the same sign in two scans close together before
// announcing it, then suppresses repeats of that sign for a cooldown.
type signConfirmer struct {
	confirmWindow time.Duration
	cooldown      time.Duration
	lastSeen      map[signKind]time.Time
	lastAnnounced map[signKind]time.Time
}

func newSignConfirmer(cooldown time.Duration) *signConfirmer {
	if cooldown < 15*time.Second {
		cooldown = 15 * time.Second
	}
	return &signConfirmer{
		confirmWindow: 15 * time.Second,
		cooldown:      cooldown,
		lastSeen:      map[signKind]time.Time{},
		lastAnnounced: map[signKind]time.Time{},
	}
}

// urgentSign: safety signs that are announced at the first clear reading.
// The synthetic evaluation (tools/evaluate_sign_ocr.py, 198 images) had no
// false alarm from a single reading, and waiting for a second scan made
// "stop" and "exit" arrive seconds late. Other signs still need two scans.
func urgentSign(kind signKind) bool {
	base := signKind(strings.SplitN(string(kind), "|", 2)[0])
	switch base {
	case signStop, signNoEntry, signEmergencyExit, signCaution, signNoPedestrians:
		return true
	}
	return false
}

// observe records one scan and returns a kind to announce, if any.
func (c *signConfirmer) observe(kind signKind, found bool, now time.Time) (signKind, bool) {
	if !found {
		return "", false
	}
	previous, seen := c.lastSeen[kind]
	c.lastSeen[kind] = now
	if !urgentSign(kind) && (!seen || now.Sub(previous) > c.confirmWindow) {
		return "", false
	}
	if announced, ok := c.lastAnnounced[kind]; ok && now.Sub(announced) < c.cooldown {
		return "", false
	}
	c.lastAnnounced[kind] = now
	return kind, true
}

// signScanInterval: scans never overlap, so the real rate is also bounded
// by OCR time.
const signScanInterval = 1500 * time.Millisecond

func (s *VisionSession) configureSigns(enabled bool, cooldownSeconds int) {
	if cooldownSeconds <= 0 {
		cooldownSeconds = 60
	}
	if cooldownSeconds > 600 {
		cooldownSeconds = 600
	}
	s.signMu.Lock()
	defer s.signMu.Unlock()
	s.signsEnabled = enabled
	s.signConfirm = newSignConfirmer(time.Duration(cooldownSeconds) * time.Second)
}

// maybeScanSigns runs a background OCR scan every few seconds when the
// user enabled sign announcements. Scans never overlap, never run beside
// an explicit "read this" request or a pending question.
func (s *VisionSession) maybeScanSigns(frame RawFrame) {
	if s.ctx.Err() != nil || len(s.assistantSlots) > 0 {
		return
	}
	now := time.Now()
	s.signMu.Lock()
	if !s.signsEnabled || s.signConfirm == nil || now.Sub(s.lastSignScanAt) < signScanInterval {
		s.signMu.Unlock()
		return
	}
	if s.signScanRunning || s.ocrInProgress() {
		s.signMu.Unlock()
		return
	}
	s.lastSignScanAt = now
	s.signScanRunning = true
	s.signMu.Unlock()

	// A separate guard from the OCR slot: the video decoder pauses object
	// detection while explicit OCR runs, which must not happen every scan.
	go func() {
		defer func() {
			s.signMu.Lock()
			s.signScanRunning = false
			s.signMu.Unlock()
		}()
		ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
		defer cancel()
		result, err := recognizeFrameText(ctx, frame)
		if err != nil || s.ctx.Err() != nil {
			return
		}
		reading, found := readSign(result.Text)
		s.signMu.Lock()
		confirmer := s.signConfirm
		enabled := s.signsEnabled
		var ok bool
		if enabled && confirmer != nil {
			_, ok = confirmer.observe(reading.key(), found, time.Now())
		}
		s.signMu.Unlock()
		if !ok {
			return
		}
		fmt.Printf("Important sign confirmed: %s\n", reading.Kind)
		message := map[string]any{
			"type":       "vision.sign",
			"version":    1,
			"kind":       string(reading.Kind),
			"detectedAt": time.Now().UTC().Format(time.RFC3339Nano),
		}
		if reading.Detail != "" {
			message["detail"] = reading.Detail
		}
		if reading.Direction != "" {
			message["direction"] = reading.Direction
		}
		_ = s.send(message)
	}()
}
