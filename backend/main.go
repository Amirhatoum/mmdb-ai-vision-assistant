package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"os/signal"
	"syscall"
	"time"
)

type HealthResponse struct {
	Status  string `json:"status"`
	Service string `json:"service"`
}

func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")
	checkContext, cancel := context.WithTimeout(r.Context(), 2*time.Second)
	defer cancel()
	if !databaseHealthy(checkContext) {
		w.WriteHeader(http.StatusServiceUnavailable)
		_ = json.NewEncoder(w).Encode(map[string]string{
			"status":   "unavailable",
			"service":  "MMDB Vision Backend",
			"database": "unavailable",
		})
		return
	}

	response := HealthResponse{
		Status:  "ok",
		Service: "MMDB Vision Backend",
	}

	json.NewEncoder(w).Encode(response)
}

func main() {
	if err := validateRuntimeConfiguration(); err != nil {
		fmt.Println("Configuration error:", err)
		return
	}

	databaseContext, databaseCancel := context.WithTimeout(context.Background(), 15*time.Second)
	if err := connectDatabase(databaseContext); err != nil {
		databaseCancel()
		fmt.Println("Database startup error:", err)
		return
	}
	databaseCancel()
	defer closeDatabase()

	mux := http.NewServeMux()
	mux.HandleFunc("/health", healthHandler)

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

	server := &http.Server{
		Addr:              ":8080",
		Handler:           securityHeaders(mux),
		ReadHeaderTimeout: 5 * time.Second,
		ReadTimeout:       15 * time.Second,
		WriteTimeout:      30 * time.Second,
		IdleTimeout:       60 * time.Second,
		MaxHeaderBytes:    16 * 1024,
	}

	fmt.Println("Starting server on port 8080...")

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
