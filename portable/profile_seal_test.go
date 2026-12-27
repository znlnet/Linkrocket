//go:build darwin || linux

package main

import (
	"bytes"
	"crypto/rand"
	"testing"
)

func TestMacProfileStorage(t *testing.T) {
	key := make([]byte, 32)
	rand.Read(key)
	raw := []byte("https://example.invalid/private/profile")
	first, err := sealProfile(key, raw)
	if err != nil {
		t.Fatal(err)
	}
	second, err := sealProfile(key, raw)
	if err != nil || bytes.Equal(first, second) || bytes.Contains(first, raw) {
		t.Fatal("profile was not freshly sealed")
	}
	back, err := readProfile(key, first)
	if err != nil || !bytes.Equal(back, raw) {
		t.Fatal("save/load mismatch")
	}
	if _, err = readProfile(make([]byte, 32), first); err == nil {
		t.Fatal("different account key accepted")
	}
	if _, err = readProfile(key, first[:10]); err == nil {
		t.Fatal("incomplete file accepted")
	}
	if _, err = sealProfile(nil, raw); err == nil {
		t.Fatal("missing key accepted")
	}
}
