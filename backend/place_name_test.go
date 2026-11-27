package main

import (
	"strings"
	"testing"
)

func TestPlaceNameIsSpokenNotCoordinates(t *testing.T) {
	place, err := parseNominatim([]byte(`{"display_name":"x","address":{"road":"Hamra Street","suburb":"Hamra","city":"Beirut","country":"Lebanon"}}`))
	if err != nil {
		t.Fatal(err)
	}
	if got := spokenPlace(place, 20, false); got != "You are near Hamra Street, in Hamra, Beirut." {
		t.Fatalf("english: %q", got)
	}
	ar := spokenPlace(placeName{Road: "شارع الحمرا", Area: "الحمرا", City: "بيروت"}, 300, true)
	if !strings.HasPrefix(ar, "إنت قريب من شارع الحمرا، بالحمرا، بيروت.") || !strings.Contains(ar, "تقريبي") {
		t.Fatalf("arabic: %q", ar)
	}
	if _, err := parseNominatim([]byte(`{"address":{}}`)); err == nil {
		t.Fatal("empty address must be an error, never a guess")
	}
}
