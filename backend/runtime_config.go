package main

import (
	"errors"
	"os"
	"strconv"
	"strings"

	"github.com/pion/webrtc/v4"
)

func validateRuntimeConfiguration() error {
	if len(os.Getenv("MMDB_JWT_SECRET")) < 32 {
		return errors.New("MMDB_JWT_SECRET must contain at least 32 characters")
	}
	if len(os.Getenv("AI_SERVICE_TOKEN")) < 32 {
		return errors.New("AI_SERVICE_TOKEN must contain at least 32 characters")
	}
	return nil
}

func integerEnvironment(name string, fallback, minimum, maximum int) int {
	value, err := strconv.Atoi(strings.TrimSpace(os.Getenv(name)))
	if err != nil || value < minimum || value > maximum {
		return fallback
	}
	return value
}

var (
	decoderSlots       = make(chan struct{}, integerEnvironment("MMDB_MAX_DECODERS", 2, 1, 64))
	maxPeerConnections = integerEnvironment("MMDB_MAX_PEERS", 8, 1, 1024)
)

func peerConnectionConfiguration() webrtc.Configuration {
	rawURLs := strings.Split(os.Getenv("MMDB_ICE_URLS"), ",")
	urls := make([]string, 0, len(rawURLs))
	for _, rawURL := range rawURLs {
		if value := strings.TrimSpace(rawURL); value != "" {
			urls = append(urls, value)
		}
	}

	configuration := webrtc.Configuration{}
	if len(urls) > 0 {
		configuration.ICEServers = []webrtc.ICEServer{{
			URLs:       urls,
			Username:   strings.TrimSpace(os.Getenv("MMDB_ICE_USERNAME")),
			Credential: strings.TrimSpace(os.Getenv("MMDB_ICE_CREDENTIAL")),
		}}
	}
	return configuration
}
