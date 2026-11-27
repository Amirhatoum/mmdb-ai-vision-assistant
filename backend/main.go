package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os"
	"os/signal"
	"strings"
	"syscall"
	"time"
)

type HealthResponse struct {
	Status       string `json:"status"`
	Service      string `json:"service"`
	Database     string `json:"database"`
	Memory       string `json:"memory"`
	Conversation string `json:"conversation"`
}

func listenAddress() string {
	if value := strings.TrimSpace(os.Getenv("MMDB_LISTEN_ADDR")); value != "" {
		return value
	}
	return ":8080"
}

func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	checkContext, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	database := databaseStatus(checkContext)
	status := "ok"
	if database == "unavailable" {
		status = "degraded"
	}

	response := HealthResponse{
		Status:       status,
		Service:      "MMDB Vision Backend",
		Database:     database,
		Memory:       memoryStoreStatus(),
		Conversation: conversationStoreStatus(),
	}

	json.NewEncoder(w).Encode(response)
}

func main() {
	if err := validateRuntimeConfiguration(); err != nil {
		fmt.Println("Configuration error:", err)
		return
	}

	databaseContext, databaseCancel := context.WithTimeout(context.Background(), 45*time.Second)
	if err := connectDatabaseWithRetry(
		databaseContext,
		databaseStartupAttempts,
		databaseAttemptTimeout,
		databaseRetryDelay,
		connectDatabase,
	); err != nil {
		fmt.Println(
			"Database unavailable; local memory fallback will be attempted and core vision will continue:",
			err,
		)
	}
	databaseCancel()
	defer closeDatabase()
	if err := initializeMemoryStore(); err != nil {
		fmt.Println("Visual memory unavailable; core vision will continue:", err)
	}
	defer closeMemoryStore()
	if err := initializeConversationStore(); err != nil {
		fmt.Println("Conversation history unavailable; core vision will continue:", err)
	}
	defer closeConversationStore()

	mux := http.NewServeMux()
	mux.HandleFunc("/health", healthHandler)
	registerDashboardSessionRoutes(mux)
	registerAccountAuthRoutes(mux)
	protectedMobilePreflight := requireSecureTransport(
		rateLimit(
			newIPRateLimiter(30, time.Minute),
			requireAuthentication(http.HandlerFunc(mobilePreflightHandler)),
		),
	)
	mux.Handle("/api/v1/mobile/preflight", protectedMobilePreflight)
	mux.Handle("/api/v1/location/name", requireSecureTransport(
		rateLimit(
			newIPRateLimiter(30, time.Minute),
			requireAuthentication(http.HandlerFunc(handlePlaceName)),
		),
	))

	offerHandler := http.HandlerFunc(webrtcOfferHandler)
	protectedOffer := requireSecureTransport(
		rateLimit(
			newIPRateLimiter(20, time.Minute),
			requireAuthentication(
				offerHandler,
			),
		),
	)
	mux.Handle("/webrtc/offer", protectedOffer)
	registerDashboardRoutes(mux)

	server := &http.Server{
		Addr:              listenAddress(),
		Handler:           securityHeaders(mux),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 * 1024,
	}

	fmt.Println("Starting server on", server.Addr)

	stopContext, stop := signal.NotifyContext(
		context.Background(),
		syscall.SIGINT,
		syscall.SIGTERM,
	)
	defer stop()

	go func() {
		<-stopContext.Done()
		shutdownContext, cancel := context.WithTimeout(context.Background(), 10*time.Second)
		defer cancel()
		if err := server.Shutdown(shutdownContext); err != nil {
			fmt.Println("Server shutdown error:", err)
		}
	}()

	if err := server.ListenAndServe(); err != nil && err != http.ErrServerClosed {
		fmt.Println("Server error:", err)
	}
}
