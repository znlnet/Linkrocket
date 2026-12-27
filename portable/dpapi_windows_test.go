package main

import (
	"bytes"
	"testing"
)

func TestAccountStore(t *testing.T) {
	clear := []byte("example.invalid-test")
	cipher, err := protect(clear)
	if err != nil || bytes.Contains(cipher, clear) {
		t.Fatal("configuration was not protected", err)
	}
	decoded, err := unprotect(cipher)
	if err != nil || !bytes.Equal(decoded, clear) {
		t.Fatal("cannot load configuration", err)
	}
}
