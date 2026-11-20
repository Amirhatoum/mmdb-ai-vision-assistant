package main

import (
	"encoding/json"
	"net/http"
)

const mobileProtocolVersion = 1

type mobilePreflightResponse struct {
	Status              string `json:"status"`
	Service             string `json:"service"`
	SignalingProtocol   int    `json:"signalingProtocol"`
	DataChannelProtocol int    `json:"dataChannelProtocol"`
}

func mobilePreflightHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		w.Header().Set("Allow", http.MethodGet)
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}

	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(http.StatusOK)
	_ = json.NewEncoder(w).Encode(mobilePreflightResponse{
		Status:              "ready",
		Service:             "mmdb-backend",
		SignalingProtocol:   mobileProtocolVersion,
		DataChannelProtocol: mobileProtocolVersion,
	})
}
