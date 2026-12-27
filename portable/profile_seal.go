//go:build darwin || linux

package main

import (
	"crypto/aes"
	"crypto/cipher"
	"errors"
)

// macOS keeps the random profile key in the login keychain. The nonce is
// generated and prefixed by the standard library on each individual save.
func profileCipher(key []byte) (cipher.AEAD, error) {
	if len(key) != 32 {
		return nil, errors.New("profile key unavailable")
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		return nil, err
	}
	return cipher.NewGCMWithRandomNonce(block)
}
func sealProfile(key, clear []byte) ([]byte, error) {
	box, err := profileCipher(key)
	if err != nil {
		return nil, err
	}
	return box.Seal(nil, nil, clear, []byte("Linkrocket.mac.profiles.v1")), nil
}
func readProfile(key, sealed []byte) ([]byte, error) {
	box, err := profileCipher(key)
	if err != nil {
		return nil, err
	}
	return box.Open(nil, nil, sealed, []byte("Linkrocket.mac.profiles.v1"))
}
