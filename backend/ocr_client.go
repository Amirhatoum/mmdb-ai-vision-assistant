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

type OCRResult struct {
	Text         string `json:"text"`
	Enhanced     bool   `json:"enhanced"`
	ProcessingMs int    `json:"processingMs"`
}

var ocrHTTPClient = &http.Client{
	Timeout: 20 * time.Second,
	CheckRedirect: func(
		*http.Request,
		[]*http.Request,
	) error {
		return http.ErrUseLastResponse
	},
}

func recognizeFrameText(
	ctx context.Context,
	frame RawFrame,
) (OCRResult, error) {
	var result OCRResult

	jpegData, err := encodeSelectedFrame(frame)
	if err != nil {
		return result, err
	}

	url := strings.TrimSpace(os.Getenv("AI_OCR_URL"))
	if url == "" {
		url = "http://127.0.0.1:8000/vision/ocr"
	}

	req, err := http.NewRequestWithContext(
		ctx,
		http.MethodPost,
		url,
		bytes.NewReader(jpegData),
	)
	if err != nil {
		return result, err
	}

	req.Header.Set("Content-Type", "image/jpeg")
	req.Header.Set("Accept", "application/json")
	req.Header.Set(
		"Authorization",
		"Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")),
	)

	resp, err := ocrHTTPClient.Do(req)
	if err != nil {
		return result, err
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		return result, fmt.Errorf(
			"OCR service returned HTTP %d",
			resp.StatusCode,
		)
	}

	const maxResponse = 1 << 20

	body, err := io.ReadAll(
		io.LimitReader(resp.Body, maxResponse+1),
	)
	if err != nil {
		return result, err
	}
	if len(body) > maxResponse {
		return result, errors.New("OCR response is too large")
	}

	if err := json.Unmarshal(body, &result); err != nil {
		return result, err
	}

	// Keep WebRTC messages small. Only text is returned.
	runes := []rune(strings.TrimSpace(result.Text))
	if len(runes) > 1800 {
		runes = runes[:1800]
	}

	result.Text = string(runes)

	return result, nil
}
