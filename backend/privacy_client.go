package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"os"
	"strconv"
	"strings"
	"time"
)

type protectedFrame struct {
	JPEG             []byte
	RedactionVersion string
	RedactedAt       time.Time
}

func protectedMemoryMediaEnabled() bool {
	enabled, err := strconv.ParseBool(strings.TrimSpace(os.Getenv("MMDB_MEMORY_MEDIA_ENABLED")))
	return err == nil && enabled
}

func protectMemoryFrame(ctx context.Context, frame RawFrame) (protectedFrame, error) {
	var result protectedFrame
	jpegData, err := encodeSelectedFrame(frame)
	if err != nil {
		return result, err
	}
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)
	header := make(textproto.MIMEHeader)
	header.Set("Content-Disposition", `form-data; name="file"; filename="memory.jpg"`)
	header.Set("Content-Type", "image/jpeg")
	part, err := writer.CreatePart(header)
	if err != nil {
		return result, err
	}
	if _, err := part.Write(jpegData); err != nil {
		return result, err
	}
	if err := writer.Close(); err != nil {
		return result, err
	}
	endpoint := strings.TrimSpace(os.Getenv("AI_PRIVACY_URL"))
	if endpoint == "" {
		endpoint = "http://127.0.0.1:8000/privacy/redact"
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, &body)
	if err != nil {
		return result, err
	}
	request.Header.Set("Content-Type", writer.FormDataContentType())
	request.Header.Set("Accept", "image/jpeg")
	request.Header.Set("Authorization", "Bearer "+strings.TrimSpace(os.Getenv("AI_SERVICE_TOKEN")))
	client := &http.Client{
		Timeout: 25 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	response, err := client.Do(request)
	if err != nil {
		return result, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return result, remoteServiceError(response, "Privacy service")
	}
	if !strings.HasPrefix(response.Header.Get("Content-Type"), "image/jpeg") {
		return result, errors.New("privacy service returned an invalid content type")
	}
	version := cleanAssistantText(response.Header.Get("X-MMDB-Privacy-Version"), 120)
	if version == "" {
		return result, errors.New("privacy service omitted its redaction version")
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 5*1024*1024+1))
	if err != nil {
		return result, err
	}
	if len(data) == 0 || len(data) > 5*1024*1024 {
		return result, errors.New("privacy service returned an invalid image size")
	}
	return protectedFrame{
		JPEG: data, RedactionVersion: version, RedactedAt: time.Now().UTC(),
	}, nil
}
