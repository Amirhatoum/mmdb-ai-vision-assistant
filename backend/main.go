package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"mime/multipart"
	"net/http"
	"net/textproto"
	"time"
)

type HealthResponse struct {
	Status  string `json:"status"`
	Service string `json:"service"`
}

func healthHandler(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Content-Type", "application/json")

	response := HealthResponse{
		Status:  "ok",
		Service: "MMDB Vision Backend",
	}

	json.NewEncoder(w).Encode(response)
}

func uploadFrameHandler(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodPost {
		http.Error(w, "Only POST allowed", http.StatusMethodNotAllowed)
		return
	}

	// Read the JPEG received from Flutter.
	const maxSize = 5 << 20
	r.Body = http.MaxBytesReader(w, r.Body, maxSize)

	imageData, err := io.ReadAll(r.Body)
	if err != nil || len(imageData) == 0 {
		http.Error(w, "Invalid image size", http.StatusBadRequest)
		return
	}

	if http.DetectContentType(imageData) != "image/jpeg" {
		http.Error(w, "Expected JPEG image", http.StatusUnsupportedMediaType)
		return
	}

	// Build the multipart upload that FastAPI expects.
	var body bytes.Buffer
	writer := multipart.NewWriter(&body)

	header := make(textproto.MIMEHeader)

	header.Set("Content-Disposition", `form-data; name="file"; filename="frame.jpg"`)
	header.Set("Content-Type", "image/jpeg")

	file, err := writer.CreatePart(header)
	if err != nil {
		http.Error(w, "Cannot prepare upload", http.StatusInternalServerError)
		return
	}

	if _, err := file.Write(imageData); err != nil {
		http.Error(w, "Cannot write image", http.StatusInternalServerError)
		return
	}

	if err := writer.Close(); err != nil {
		http.Error(w, "Cannot complete upload", http.StatusInternalServerError)
		return
	}

	// Send the image from Go to Python.
	request, err := http.NewRequestWithContext(
		r.Context(),
		http.MethodPost,
		"http://127.0.0.1:8000/detect",
		&body,
	)
	if err != nil {
		http.Error(w, "Cannot create request", http.StatusInternalServerError)
		return
	}

	request.Header.Set("Content-Type", writer.FormDataContentType())

	client := &http.Client{Timeout: 30 * time.Second}
	response, err := client.Do(request)

	if err != nil {
		http.Error(w, "Python AI service unavailable", http.StatusBadGateway)
		return
	}
	defer response.Body.Close()

	if response.StatusCode != http.StatusOK {
		http.Error(w, "AI detection failed", http.StatusBadGateway)
		return
	}

	// Return the Python JSON response to Flutter.
	w.Header().Set("Content-Type", "application/json")

	if _, err := io.Copy(w, io.LimitReader(response.Body, 1<<20)); err != nil {
		fmt.Println("Failed to forward response:", err)
	}
}

func main() {
	http.HandleFunc("/health", healthHandler)
	http.HandleFunc("/upload-frame", uploadFrameHandler)

	fmt.Println("Starting server on port 8080...")

	err := http.ListenAndServe(":8080", nil)

	if err != nil {
		fmt.Println("Server error:", err)
	}
}
