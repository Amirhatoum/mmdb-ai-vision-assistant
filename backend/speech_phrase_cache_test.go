package main

import (
	"strings"
	"testing"
)

func TestPhraseCacheStoresOnlyValidKeys(t *testing.T) {
	t.Setenv("MMDB_SPEECH_CACHE_DIR", t.TempDir())
	key := strings.Repeat("ab", 32)
	if _, ok := readPhraseCache(key); ok {
		t.Fatal("empty cache returned audio")
	}
	writePhraseCache(key, []byte("ID3audio"))
	if audio, ok := readPhraseCache(key); !ok || string(audio) != "ID3audio" {
		t.Fatalf("cached phrase not read back: %q %v", audio, ok)
	}
	writePhraseCache("../escape", []byte("x"))
	if _, ok := readPhraseCache("../escape"); ok {
		t.Fatal("invalid key must never be used as a path")
	}
	t.Setenv("MMDB_SPEECH_CACHE_DIR", "")
	if _, ok := readPhraseCache(key); ok {
		t.Fatal("cache must be off without a directory")
	}
}
