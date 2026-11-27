package main

import (
	"context"
	"encoding/json"
	"net/http"
)

// linkCodeProblems maps the database's reason for a refused code to a
// status and a sentence the dashboard or phone can show as it is.
var linkCodeProblems = map[string]struct {
	status  int
	message string
}{
	"invalid": {http.StatusNotFound,
		"This code is not right. Check the 8 letters and numbers and try again."},
	"expired": {http.StatusGone,
		"This code has expired (codes last 30 minutes). Ask for a new code."},
	"used": {http.StatusConflict,
		"This code was already used. Each code works once; ask for a new code."},
	"own_code": {http.StatusConflict,
		"This is your own code. Give it to the other person; you cannot link to yourself."},
	"wrong_direction": {http.StatusConflict,
		"This code is meant for the other screen: a code made on the phone is typed on the dashboard, and a caregiver's code is typed on the phone."},
	"already_linked": {http.StatusConflict,
		"You are already linked to this person, or a request is waiting for their approval."},
}

func writeLinkCodeProblem(ctx context.Context, w http.ResponseWriter, store accountStore, actor, code, expected string) {
	reason, err := store.LinkCodeProblem(ctx, actor, inviteHash(code), expected)
	if err != nil {
		reason = "invalid"
	}
	problem, ok := linkCodeProblems[reason]
	if !ok {
		reason, problem = "invalid", linkCodeProblems["invalid"]
	}
	w.Header().Set("Content-Type", "application/json")
	w.WriteHeader(problem.status)
	_ = json.NewEncoder(w).Encode(map[string]string{"error": problem.message, "reason": reason})
}
