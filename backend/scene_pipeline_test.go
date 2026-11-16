package main

import "testing"

func TestValidSceneObservationRejectsUnsafeOrInventedStates(t *testing.T) {
	valid := SceneObservation{
		DoorState: "unclear", PathState: "unclear", DogContext: "unclear",
		Source: "gemini:test",
	}
	if !validSceneObservation(valid) {
		t.Fatal("expected abstaining observation to be valid")
	}

	unsafe := valid
	unsafe.PathState = "safe"
	if validSceneObservation(unsafe) {
		t.Fatal("path state must never accept a safety claim")
	}

	locked := valid
	locked.DoorState = "locked"
	if validSceneObservation(locked) {
		t.Fatal("door state must not equate closed with locked")
	}
}
