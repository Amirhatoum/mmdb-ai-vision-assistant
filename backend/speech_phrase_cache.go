package main

import (
	"os"
	"path/filepath"
	"strings"
)

// Persistent cache for fixed system phrases (obstacle warnings, signs,
// status lines). With a 10,000-credit monthly ElevenLabs plan, saying
// "Careful, a wall ahead, about 1 meter away." must cost credits once, not
// every time. Only requests the phone marks cacheable are stored, and only
// short ones; answers to questions are never written to disk.

const (
	phraseCacheMaxFiles = 3000
	phraseCacheMaxBytes = 400 * 1024
)

func phraseCacheDir() string {
	return strings.TrimSpace(os.Getenv("MMDB_SPEECH_CACHE_DIR"))
}

func validCacheKey(key string) bool {
	if len(key) != 64 {
		return false
	}
	for _, r := range key {
		if !strings.ContainsRune("0123456789abcdef", r) {
			return false
		}
	}
	return true
}

func readPhraseCache(key string) ([]byte, bool) {
	dir := phraseCacheDir()
	if dir == "" || !validCacheKey(key) {
		return nil, false
	}
	data, err := os.ReadFile(filepath.Join(dir, key+".mp3"))
	if err != nil || len(data) == 0 || len(data) > phraseCacheMaxBytes {
		return nil, false
	}
	return data, true
}

func writePhraseCache(key string, audio []byte) {
	dir := phraseCacheDir()
	if dir == "" || !validCacheKey(key) || len(audio) == 0 || len(audio) > phraseCacheMaxBytes {
		return
	}
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return
	}
	if entries, err := os.ReadDir(dir); err != nil || len(entries) >= phraseCacheMaxFiles {
		return
	}
	temporary := filepath.Join(dir, key+".tmp")
	if err := os.WriteFile(temporary, audio, 0o600); err != nil {
		return
	}
	_ = os.Rename(temporary, filepath.Join(dir, key+".mp3"))
}
