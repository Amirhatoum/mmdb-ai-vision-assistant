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
	}
	for text, want := range cases {
		got, ok := classifySign(text)
		if !ok || got != want {
			t.Errorf("%q: got %q,%v want %q", text, got, ok, want)
		}
	}
	for _, text := range []string{"", "Room 204", "موقف سيارات", "existing customers", "stopwatch", "Coffee shop"} {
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
	other.observe(signStop, true, start)
	if _, ok := other.observe(signStop, true, start.Add(30*time.Second)); ok {
		t.Fatal("readings 30 s apart must not confirm")
	}
}
