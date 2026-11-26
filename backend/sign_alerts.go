package main

import (
	"context"
	"fmt"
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
)

// Ordered by priority: the first matching kind wins, so "emergency exit"
// is not also announced as "exit" and "no entry" never as "entrance".
var signPhrases = []struct {
	kind    signKind
	phrases []string
}{
	{signEmergencyExit, []string{"emergency exit", "fire exit", "مخرج طوارئ", "مخرج الطوارئ", "مخرج طوارى", "مخرج الطوارى", "مخرج النجاه", "مخرج نجاه"}},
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

// classifySign returns the most important sign kind in the OCR text.
func classifySign(text string) (signKind, bool) {
	normalized := normalizeSignText(text)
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

// observe records one scan and returns a kind to announce, if any.
func (c *signConfirmer) observe(kind signKind, found bool, now time.Time) (signKind, bool) {
	if !found {
		return "", false
	}
	previous, seen := c.lastSeen[kind]
	c.lastSeen[kind] = now
	if !seen || now.Sub(previous) > c.confirmWindow {
		return "", false
	}
	if announced, ok := c.lastAnnounced[kind]; ok && now.Sub(announced) < c.cooldown {
		return "", false
	}
	c.lastAnnounced[kind] = now
	return kind, true
}

const signScanInterval = 4 * time.Second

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
		kind, found := classifySign(result.Text)
		s.signMu.Lock()
		confirmer := s.signConfirm
		enabled := s.signsEnabled
		var announce signKind
		var ok bool
		if enabled && confirmer != nil {
			announce, ok = confirmer.observe(kind, found, time.Now())
		}
		s.signMu.Unlock()
		if !ok {
			return
		}
		fmt.Printf("Important sign confirmed: %s\n", announce)
		_ = s.send(map[string]any{
			"type":       "vision.sign",
			"version":    1,
			"kind":       string(announce),
			"detectedAt": time.Now().UTC().Format(time.RFC3339Nano),
		})
	}()
}
