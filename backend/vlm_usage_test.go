package main

import (
	"errors"
	"testing"
	"time"
)

func TestVLMUsageStaysUnderTheLimitsAndPausesOn429(t *testing.T) {
	t.Setenv("MMDB_VLM_PER_MINUTE", "3")
	t.Setenv("MMDB_VLM_PER_DAY", "5")
	usage := &vlmUsage{}
	now := time.Date(2026, 12, 2, 13, 30, 0, 0, time.UTC)
	for i := 0; i < 3; i++ {
		if ok, _ := usage.reserve(now); !ok {
			t.Fatalf("call %d should be allowed", i)
		}
	}
	if ok, why := usage.reserve(now); ok || why != "per-minute limit reached" {
		t.Fatalf("fourth call in a minute: %v %q", ok, why)
	}
	now = now.Add(61 * time.Second)
	usage.reserve(now)
	usage.reserve(now)
	if ok, why := usage.reserve(now); ok || why != "daily limit reached" {
		t.Fatalf("sixth call of the day: %v %q", ok, why)
	}
	// A new day starts a new budget.
	now = now.Add(24 * time.Hour)
	if ok, _ := usage.reserve(now); !ok {
		t.Fatal("new day")
	}
	// Google says 429: no calls for a minute, then again.
	usage.record(now, time.Second, errors.New("Question service returned HTTP 429"))
	if ok, why := usage.reserve(now.Add(10 * time.Second)); ok || why != "paused after a rate limit" {
		t.Fatalf("after 429: %v %q", ok, why)
	}
	if ok, _ := usage.reserve(now.Add(61 * time.Second)); !ok {
		t.Fatal("pause should end after a minute")
	}
	status := usage.snapshot(now.Add(61 * time.Second))
	if status["rateLimited"] != 1 || status["callsToday"] != 2 {
		t.Fatalf("status %#v", status)
	}
}
