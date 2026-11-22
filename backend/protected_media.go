package main

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/jpeg"
	"os"
	"path/filepath"
	"strings"
)

func protectedMediaRoot() (string, error) {
	root := strings.TrimSpace(os.Getenv("MMDB_PROTECTED_MEDIA_DIR"))
	if root == "" {
		config, err := os.UserConfigDir()
		if err != nil {
			return "", err
		}
		root = filepath.Join(config, "MMDBVision", "protected-media")
	}
	return filepath.Abs(root)
}

func protectedMediaPath(key string) (string, error) {
	if key == "" || filepath.IsAbs(key) || strings.Contains(key, "..") {
		return "", errors.New("invalid protected media key")
	}
	root, err := protectedMediaRoot()
	if err != nil {
		return "", err
	}
	path, err := filepath.Abs(filepath.Join(root, filepath.FromSlash(key)))
	if err != nil {
		return "", err
	}
	prefix := root + string(os.PathSeparator)
	if !strings.HasPrefix(path, prefix) {
		return "", errors.New("protected media path escapes configured root")
	}
	return path, nil
}

func persistProtectedMedia(observation MemoryObservation) (MemoryObservation, bool, error) {
	if len(observation.ProtectedMedia) == 0 {
		return observation, false, nil
	}
	if _, err := jpeg.DecodeConfig(bytes.NewReader(observation.ProtectedMedia)); err != nil {
		return observation, false, errors.New("protected media is not a valid JPEG")
	}
	key := observation.OwnerID + "/" + observation.ID + ".jpg"
	path, err := protectedMediaPath(key)
	if err != nil {
		return observation, false, err
	}
	if err := os.MkdirAll(filepath.Dir(path), 0700); err != nil {
		return observation, false, err
	}
	temporary, err := os.CreateTemp(filepath.Dir(path), ".protected-*.tmp")
	if err != nil {
		return observation, false, err
	}
	temporaryPath := temporary.Name()
	cleanup := true
	defer func() {
		_ = temporary.Close()
		if cleanup {
			_ = os.Remove(temporaryPath)
		}
	}()
	if err := temporary.Chmod(0600); err != nil {
		return observation, false, err
	}
	if _, err := temporary.Write(observation.ProtectedMedia); err != nil {
		return observation, false, err
	}
	if err := temporary.Sync(); err != nil {
		return observation, false, err
	}
	if err := temporary.Close(); err != nil {
		return observation, false, err
	}
	if err := os.Rename(temporaryPath, path); err != nil {
		return observation, false, err
	}
	cleanup = false
	observation.MediaStorageKey = filepath.ToSlash(key)
	observation.ProtectedMedia = nil
	return observation, true, nil
}

func removeProtectedMedia(key string) {
	if key == "" {
		return
	}
	path, err := protectedMediaPath(key)
	if err == nil {
		_ = os.Remove(path)
	}
}

func removeProtectedMediaKeys(keys []string) {
	for _, key := range keys {
		removeProtectedMedia(key)
	}
}

func readProtectedMedia(key string) ([]byte, error) {
	path, err := protectedMediaPath(key)
	if err != nil {
		return nil, err
	}
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	if len(data) == 0 || len(data) > 5*1024*1024 {
		return nil, fmt.Errorf("protected media has invalid size: %d", len(data))
	}
	if _, err := jpeg.DecodeConfig(bytes.NewReader(data)); err != nil {
		return nil, errors.New("protected media is corrupt")
	}
	return data, nil
}

func protectedMediaThumbnail(data []byte) ([]byte, error) {
	source, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, errors.New("protected media is corrupt")
	}
	bounds := source.Bounds()
	width, height := bounds.Dx(), bounds.Dy()
	if width < 1 || height < 1 {
		return nil, errors.New("protected media dimensions are invalid")
	}
	const maximumWidth = 320
	const maximumHeight = 240
	scale := 1.0
	if width > maximumWidth {
		scale = float64(maximumWidth) / float64(width)
	}
	if candidate := float64(maximumHeight) / float64(height); candidate < scale {
		scale = candidate
	}
	targetWidth := max(1, int(float64(width)*scale))
	targetHeight := max(1, int(float64(height)*scale))
	thumbnail := image.NewRGBA(image.Rect(0, 0, targetWidth, targetHeight))
	for y := range targetHeight {
		sourceY := bounds.Min.Y + y*height/targetHeight
		for x := range targetWidth {
			sourceX := bounds.Min.X + x*width/targetWidth
			thumbnail.Set(x, y, source.At(sourceX, sourceY))
		}
	}
	var encoded bytes.Buffer
	if err := jpeg.Encode(&encoded, thumbnail, &jpeg.Options{Quality: 78}); err != nil {
		return nil, errors.New("protected media thumbnail encoding failed")
	}
	return encoded.Bytes(), nil
}
