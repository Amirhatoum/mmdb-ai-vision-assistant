package main

import (
	"testing"
	"time"
)

func TestSignClassificationArabicEnglishAndPriority(t *testing.T) {
	cases := map[string]signKind{
		"EMERGENCY EXIT":            signEmergencyExit,
		"مخرج طوارئ":                signEmergencyExit,
		"مَخْرَج الطَّوارِئ ←":      signEmergencyExit,
		"EXIT →":                    signExit,
		"خروج":                      signExit,
		"Entrance / مدخل":           signEntrance,
		"NO ENTRY":                  signNoEntry,
		"ممنوع الدخول":              signNoEntry,
		"Authorized Personnel Only": signNoEntry,
		"STOP":                      signStop,
		"قف":                        signStop,
		"CAUTION wet floor":         signCaution,
		"تحذير":                     signCaution,
		"إنتبه":                     signCaution,
		"ممنوع ا الدخول":            signNoEntry,
		"EMERGENCY I EXIT":          signEmergencyExit,
		"NO PEDESTRIANS":            signNoPedestrians,
		"ممنوع مرور المشاة":         signNoPedestrians,
		"Room 204":                  signRoom,
		"غرفة ٢٠٤":                  signRoom,
	}
	for text, want := range cases {
		got, ok := classifySign(text)
		if !ok || got != want {
			t.Errorf("%q: got %q,%v want %q", text, got, ok, want)
		}
	}
	for _, text := range []string{"", "Room service menu", "موقف سيارات", "204", "existing customers", "stopwatch", "Coffee shop"} {
		if kind, ok := classifySign(text); ok {
			t.Errorf("%q should not be a sign, got %q", text, kind)
		}
	}
}

func TestSignNeedsTwoScansAndIsNotRepeated(t *testing.T) {
	confirmer := newSignConfirmer(60 * time.Second)
	start := time.Now()
	if _, ok := confirmer.observe(signExit, true, start); ok {
		t.Fatal("single reading must not be announced")
	}
	if kind, ok := confirmer.observe(signExit, true, start.Add(4*time.Second)); !ok || kind != signExit {
		t.Fatal("second reading should confirm")
	}
	repeats := 0
	for i := 2; i <= 17; i++ { // still visible, scanned every 4 s up to 68 s
		if _, ok := confirmer.observe(signExit, true, start.Add(time.Duration(i*4)*time.Second)); ok {
			if i*4 < 64 {
				t.Fatalf("repeated within cooldown at %ds", i*4)
			}
			repeats++
		}
	}
	if repeats != 1 {
		t.Fatalf("expected one repeat after the cooldown, got %d", repeats)
	}
	// Readings far apart are not confirmation.
	other := newSignConfirmer(60 * time.Second)
	other.observe(signEntrance, true, start)
	if _, ok := other.observe(signEntrance, true, start.Add(30*time.Second)); ok {
		t.Fatal("readings 30 s apart must not confirm")
	}
}

func TestSignReadingCarriesRoomNumberAndDirection(t *testing.T) {
	cases := []struct {
		text      string
		kind      signKind
		detail    string
		direction string
	}{
		{"EXIT →", signExit, "", "right"},
		{"← مخرج", signExit, "", "left"},
		{"مخرج طوارئ لليسار", signEmergencyExit, "", "left"},
		{"Room 204", signRoom, "204", ""},
		{"OFFICE 12B ←", signRoom, "12B", "left"},
		{"غرفة رقم ١٠٥", signRoom, "105", ""},
		{"EXIT ← →", signExit, "", ""}, // ambiguous: no direction claimed
		{"STOP →", signStop, "", ""},   // direction only for wayfinding signs
	}
	for _, item := range cases {
		reading, ok := readSign(item.text)
		if !ok || reading.Kind != item.kind || reading.Detail != item.detail || reading.Direction != item.direction {
			t.Errorf("%q: got %+v,%v want %s/%s/%s", item.text, reading, ok, item.kind, item.detail, item.direction)
		}
	}
	// Different rooms are confirmed and de-duplicated separately.
	confirmer := newSignConfirmer(60 * time.Second)
	start := time.Now()
	room204, _ := readSign("Room 204")
	room205, _ := readSign("Room 205")
	confirmer.observe(room204.key(), true, start)
	if _, ok := confirmer.observe(room205.key(), true, start.Add(4*time.Second)); ok {
		t.Fatal("room 205 must not confirm room 204")
	}
	if _, ok := confirmer.observe(room204.key(), true, start.Add(8*time.Second)); !ok {
		t.Fatal("second reading of room 204 should confirm")
	}
}

func TestArabicSignsWithPersianOCRFormsAndArabicDigits(t *testing.T) {
	for text, want := range map[string]string{
		"مکتب ۱۲":  "12",
		"غرفة ٢٠٤": "204",
		"قاعة 3":   "3",
	} {
		reading, ok := readSign(text)
		if !ok || reading.Kind != signRoom || reading.Detail != want {
			t.Fatalf("%q -> %+v %v, want room %s", text, reading, ok, want)
		}
	}
	for text, want := range map[string]signKind{
		"خروج":              signExit,
		"مخرج طوارئ":        signEmergencyExit,
		"مدخل":              signEntrance,
		"ممنوع الدخول":      signNoEntry,
		"قف":                signStop,
		"انتبه":             signCaution,
		"ممنوع مرور المشاة": signNoPedestrians,
		"EXIT خروج":         signExit,
	} {
		if kind, ok := classifySign(text); !ok || kind != want {
			t.Fatalf("%q -> %v %v, want %v", text, kind, ok, want)
		}
	}
}

func TestUrgentSignsAreAnnouncedAtFirstReadingOnce(t *testing.T) {
	confirmer := newSignConfirmer(60 * time.Second)
	start := time.Now()
	for _, kind := range []signKind{signStop, signNoEntry, signEmergencyExit} {
		reading := signReading{Kind: kind}
		if _, ok := confirmer.observe(reading.key(), true, start); !ok {
			t.Fatalf("%s not announced at first reading", kind)
		}
		if _, ok := confirmer.observe(reading.key(), true, start.Add(2*time.Second)); ok {
			t.Fatalf("%s repeated within the cooldown", kind)
		}
	}
	exit := signReading{Kind: signExit}
	if _, ok := confirmer.observe(exit.key(), true, start); ok {
		t.Fatal("plain exit should still need a second reading")
	}
}
