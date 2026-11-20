package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgxpool"
)

var databasePool *pgxpool.Pool

const (
	databaseStartupAttempts = 8
	databaseAttemptTimeout  = 5 * time.Second
	databaseRetryDelay      = 1500 * time.Millisecond
)

type databaseConnector func(context.Context) error

func connectDatabaseWithRetry(
	ctx context.Context,
	attempts int,
	attemptTimeout time.Duration,
	retryDelay time.Duration,
	connect databaseConnector,
) error {
	if attempts < 1 {
		attempts = 1
	}
	if attemptTimeout <= 0 {
		attemptTimeout = databaseAttemptTimeout
	}
	if retryDelay < 0 {
		retryDelay = 0
	}

	var lastErr error
	for attempt := 1; attempt <= attempts; attempt++ {
		if err := ctx.Err(); err != nil {
			return err
		}
		attemptContext, cancel := context.WithTimeout(ctx, attemptTimeout)
		lastErr = connect(attemptContext)
		cancel()
		if lastErr == nil {
			return nil
		}
		if attempt == attempts {
			break
		}

		timer := time.NewTimer(retryDelay)
		select {
		case <-ctx.Done():
			if !timer.Stop() {
				select {
				case <-timer.C:
				default:
				}
			}
			return ctx.Err()
		case <-timer.C:
		}
	}
	return fmt.Errorf("connect to database after %d attempts: %w", attempts, lastErr)
}

func connectDatabase(ctx context.Context) error {
	databaseURL := strings.TrimSpace(os.Getenv("DATABASE_URL"))
	if databaseURL == "" && strings.TrimSpace(os.Getenv("PGHOST")) == "" {
		return nil
	}

	configuration, err := pgxpool.ParseConfig(databaseURL)
	if err != nil {
		return fmt.Errorf("parse DATABASE_URL: %w", err)
	}
	configuration.MaxConns = int32(
		integerEnvironment("MMDB_DB_MAX_CONNECTIONS", 8, 1, 100),
	)
	configuration.MinConns = 1
	configuration.MaxConnLifetime = 30 * time.Minute
	configuration.MaxConnIdleTime = 5 * time.Minute
	configuration.HealthCheckPeriod = 30 * time.Second

	pool, err := pgxpool.NewWithConfig(ctx, configuration)
	if err != nil {
		return fmt.Errorf("create database pool: %w", err)
	}
	if err := pool.Ping(ctx); err != nil {
		pool.Close()
		return fmt.Errorf("connect to database: %w", err)
	}

	databasePool = pool
	return nil
}

func closeDatabase() {
	if databasePool != nil {
		databasePool.Close()
		databasePool = nil
	}
}

func databaseConfigured() bool {
	return strings.TrimSpace(os.Getenv("DATABASE_URL")) != "" ||
		strings.TrimSpace(os.Getenv("PGHOST")) != ""
}

func databaseStatus(ctx context.Context) string {
	if databasePool == nil {
		if databaseConfigured() {
			return "unavailable"
		}
		return "disabled"
	}
	if databasePool.Ping(ctx) != nil {
		return "unavailable"
	}
	return "ready"
}

// withUserTransaction is the only supported path for user-owned database
// operations. set_config(..., true) applies the validated JWT subject only to
// this transaction, and PostgreSQL RLS uses it to isolate visual memories.
func withUserTransaction(
	ctx context.Context,
	userID string,
	operation func(pgx.Tx) error,
) error {
	if databasePool == nil {
		return errors.New("database is not configured")
	}
	if !validUUID(userID) {
		return errors.New("invalid authenticated user ID")
	}

	transaction, err := databasePool.BeginTx(ctx, pgx.TxOptions{})
	if err != nil {
		return err
	}
	defer func() {
		_ = transaction.Rollback(ctx)
	}()

	if _, err := transaction.Exec(
		ctx,
		"SELECT set_config('app.current_user_id', $1, true)",
		userID,
	); err != nil {
		return fmt.Errorf("set database user context: %w", err)
	}

	if err := operation(transaction); err != nil {
		return err
	}
	return transaction.Commit(ctx)
}
