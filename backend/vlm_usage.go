package main

import (
	"fmt"
	"os"
	"strconv"
	"strings"
	"sync"
	"time"
	_ "time/tzdata" // Google's quota day is Pacific time
)

// Gemini usage guard. The demo must never fail because the vision-language
// model ran out of quota: calls are counted per minute and per day and kept
// below the limits (MMDB_VLM_PER_MINUTE, MMDB_VLM_PER_DAY); above them, or
// for a minute after Google answers 429 "too many requests", questions are
// answered by the local detector instead. Counts are in memory (they restart
// with the backend) and shown on the dashboard.

type vlmUsage struct {
	mu            sync.Mutex
	day           string
	today         int
	minute        []time.Time
	failures      int
	rateLimited   int
	pausedUntil   time.Time
	lastLatencyMS int64
	lastError     string
}

var vlmUsageState = &vlmUsage{}

// Google counts requests per day from midnight Pacific time (10:00 in
// Beirut), not UTC. Free tier for gemini-3.5-flash-lite: 15 per minute,
// 500 per day; the defaults stay a little under both.
const (
	vlmDefaultPerMinute = 12
	vlmDefaultPerDay    = 450
)

var googleQuotaZone = func() *time.Location {
	if zone, err := time.LoadLocation("America/Los_Angeles"); err == nil {
		return zone
	}
	return time.FixedZone("PST", -8*60*60)
}()

func vlmLimit(name string, fallback int) int {
	value, err := strconv.Atoi(strings.TrimSpace(os.Getenv(name)))
	if err != nil || value <= 0 {
		return fallback
	}
	return value
}

func (u *vlmUsage) roll(now time.Time) {
	day := now.In(googleQuotaZone).Format("2006-01-02")
	if u.day != day {
		u.day, u.today, u.failures, u.rateLimited = day, 0, 0, 0
	}
	kept := u.minute[:0]
	for _, at := range u.minute {
		if now.Sub(at) < time.Minute {
			kept = append(kept, at)
		}
	}
	u.minute = kept
}

// reserve takes one call from the budget, or says why not.
func (u *vlmUsage) reserve(now time.Time) (bool, string) {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.roll(now)
	switch {
	case now.Before(u.pausedUntil):
		return false, "paused after a rate limit"
	case u.today >= vlmLimit("MMDB_VLM_PER_DAY", vlmDefaultPerDay):
		return false, "daily limit reached"
	case len(u.minute) >= vlmLimit("MMDB_VLM_PER_MINUTE", vlmDefaultPerMinute):
		return false, "per-minute limit reached"
	}
	u.today++
	u.minute = append(u.minute, now)
	return true, ""
}

func (u *vlmUsage) record(now time.Time, latency time.Duration, err error) {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.lastLatencyMS = latency.Milliseconds()
	if err == nil {
		u.lastError = ""
		return
	}
	u.failures++
	u.lastError = cleanAssistantText(err.Error(), 160)
	if strings.Contains(err.Error(), "429") {
		u.rateLimited++
		u.pausedUntil = now.Add(time.Minute)
		fmt.Println("Gemini rate limit reached: local answers for one minute")
	}
}

func (u *vlmUsage) snapshot(now time.Time) map[string]any {
	u.mu.Lock()
	defer u.mu.Unlock()
	u.roll(now)
	status := "ready"
	switch {
	case !cloudQuestionsEnabled():
		status = "off"
	case now.Before(u.pausedUntil):
		status = "paused"
	case u.today >= vlmLimit("MMDB_VLM_PER_DAY", vlmDefaultPerDay):
		status = "daily limit reached"
	}
	return map[string]any{
		"status":        status,
		"callsToday":    u.today,
		"dailyLimit":    vlmLimit("MMDB_VLM_PER_DAY", vlmDefaultPerDay),
		"callsLastMin":  len(u.minute),
		"minuteLimit":   vlmLimit("MMDB_VLM_PER_MINUTE", vlmDefaultPerMinute),
		"failuresToday": u.failures,
		"rateLimited":   u.rateLimited,
		"lastLatencyMs": u.lastLatencyMS,
		"lastError":     u.lastError,
	}
}
