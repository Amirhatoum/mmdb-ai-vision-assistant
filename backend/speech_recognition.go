package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"strings"
	"time"
)

const maximumTranscriptionBytes = 2 * 1024 * 1024

type transcriptionResponse struct {
	Text            string `json:"text"`
	Language        string `json:"language"`
	ProcessingMs    int    `json:"processingMs"`
	AudioDurationMs int    `json:"audioDurationMs"`
	Provider        string `json:"provider"`
	Model           string `json:"model"`
}

var transcriptionHTTPClient = &http.Client{
	Timeout: 55 * time.Second,
	CheckRedirect: func(*http.Request, []*http.Request) error {
		return http.ErrUseLastResponse
	},
}

func requestSpeechTranscription(
	ctx context.Context,
	audio []byte,
	language string,
	speechContext string,
) (transcriptionResponse, error) {
	var result transcriptionResponse
	endpoint := strings.TrimSpace(os.Getenv("AI_SPEECH_URL"))
	if endpoint == "" {
		endpoint = "http://127.0.0.1:8000/speech/transcribe"
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(audio))
	if err != nil {
		return result, err
	}
	req.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	req.Header.Set("Content-Type", "audio/wav")
	req.Header.Set("Accept", "application/json")
	req.Header.Set("X-MMDB-Speech-Language", language)
	req.Header.Set("X-MMDB-Speech-Context", speechContext)

	response, err := transcriptionHTTPClient.Do(req)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "speech recognition service")
	}
	body, err := io.ReadAll(io.LimitReader(response.Body, 64*1024+1))
	if err != nil {
		return result, err
	}
	if len(body) > 64*1024 {
		return result, errors.New("speech recognition response is too large")
	}
	if err := json.Unmarshal(body, &result); err != nil {
		return result, err
	}
	result.Text = strings.Join(strings.Fields(result.Text), " ")
	if len([]rune(result.Text)) > 1800 ||
		(result.Language != "en" && result.Language != "ar" && result.Language != "auto") ||
		result.Provider != "whisper.cpp" ||
		result.ProcessingMs < 0 ||
		result.AudioDurationMs < 200 ||
		result.AudioDurationMs > 30000 {
		return transcriptionResponse{}, errors.New("speech recognition response is invalid")
	}
	return result, nil
}

func handleSpeechTranscription(w http.ResponseWriter, r *http.Request) {
	if !methodAllowed(w, r, http.MethodPost) {
		return
	}
	contentType := strings.TrimSpace(strings.Split(r.Header.Get("Content-Type"), ";")[0])
	if contentType != "audio/wav" && contentType != "audio/x-wav" {
		writeJSONError(w, http.StatusUnsupportedMediaType, "only PCM WAV audio is supported")
		return
	}
	language := strings.ToLower(strings.TrimSpace(r.Header.Get("X-MMDB-Speech-Language")))
	if language == "" {
		language = "auto"
	}
	if language != "en" && language != "ar" && language != "auto" {
		writeJSONError(w, http.StatusBadRequest, "speech language must be en, ar, or auto")
		return
	}
	speechContext := strings.ToLower(strings.TrimSpace(r.Header.Get("X-MMDB-Speech-Context")))
	if speechContext == "" {
		speechContext = "question"
	}
	if speechContext != "question" && speechContext != "wake" {
		writeJSONError(w, http.StatusBadRequest, "speech context must be question or wake")
		return
	}
	r.Body = http.MaxBytesReader(w, r.Body, maximumTranscriptionBytes)
	audio, err := io.ReadAll(r.Body)
	if err != nil {
		writeJSONError(w, http.StatusRequestEntityTooLarge, "audio must not exceed 2 MiB")
		return
	}
	if len(audio) == 0 {
		writeJSONError(w, http.StatusBadRequest, "audio is empty")
		return
	}

	ctx, cancel := context.WithTimeout(r.Context(), 55*time.Second)
	defer cancel()
	if useCloudSpeech(r, speechContext) {
		started := time.Now()
		result, err := elevenLabsTranscribe(ctx, audio, language)
		fmt.Printf("Speech via ElevenLabs language=%s ok=%t took=%s\n", language, err == nil, time.Since(started).Round(time.Millisecond))
		if err == nil {
			writeDashboardJSON(w, http.StatusOK, result)
			return
		}
		fmt.Printf("ElevenLabs speech-to-text failed, using Whisper: %s\n", cleanAssistantText(err.Error(), 160))
	}
	result, err := requestSpeechTranscription(ctx, audio, language, speechContext)
	if err != nil {
		writeJSONError(w, http.StatusServiceUnavailable, "offline speech recognition is unavailable")
		return
	}
	writeDashboardJSON(w, http.StatusOK, result)
}
