package main

import (
	"context"
	"errors"
	"strings"
	"testing"
	"time"
)

func TestConnectDatabaseWithRetryRecoversWithinBound(t *testing.T) {
	attempts := 0
	err := connectDatabaseWithRetry(
		context.Background(),
		4,
		time.Second,
		0,
		func(context.Context) error {
			attempts++
			if attempts < 3 {
				return errors.New("database is starting")
			}
			return nil
		},
	)
	if err != nil {
		t.Fatalf("expected retry recovery, got %v", err)
	}
	if attempts != 3 {
		t.Fatalf("expected 3 attempts, got %d", attempts)
	}
}

func TestConnectDatabaseWithRetryReturnsLastFailure(t *testing.T) {
	attempts := 0
	err := connectDatabaseWithRetry(
		context.Background(),
		3,
		time.Second,
		0,
		func(context.Context) error {
			attempts++
			return errors.New("connection refused")
		},
	)
	if err == nil || !strings.Contains(err.Error(), "after 3 attempts") ||
		!strings.Contains(err.Error(), "connection refused") {
		t.Fatalf("unexpected retry failure: %v", err)
	}
	if attempts != 3 {
		t.Fatalf("expected exactly 3 attempts, got %d", attempts)
	}
}

func TestConnectDatabaseWithRetryStopsOnCancellation(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	attempts := 0
	err := connectDatabaseWithRetry(
		ctx,
		5,
		time.Second,
		time.Minute,
		func(context.Context) error {
			attempts++
			cancel()
			return errors.New("database is starting")
		},
	)
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("expected cancellation, got %v", err)
	}
	if attempts != 1 {
		t.Fatalf("expected cancellation after one attempt, got %d", attempts)
	}
}
