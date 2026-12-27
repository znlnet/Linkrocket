//go:build darwin || linux

package main

import (
	"bufio"
	"context"
	"io"
	"testing"
	"time"
)

func TestUpdateManualOnly(t *testing.T) {
	a := &App{macVersion: "0.2.8", updates: make(chan struct{}, 1)}
	for i := 0; i < 5; i++ {
		if err := a.handle(t.Context(), Action{Op: "state"}); err != nil || len(a.updates) != 0 || a.status()["macVersion"] != "0.2.8" {
			t.Fatal("unexpected background check")
		}
	}
	if a.handle(t.Context(), Action{Op: "checkUpdate", Text: "https://invalid.example/"}) != nil {
		t.Fatal("check")
	}
	if a.handle(t.Context(), Action{Op: "checkUpdate"}) == nil {
		t.Fatal("duplicate queued")
	}
	in, host := io.Pipe()
	reply, out := io.Pipe()
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	defer host.Close()
	defer reply.Close()
	go func() { defer out.Close(); defer in.Close(); a.serveMacMenu(ctx, in, out, "") }()
	reader := bufio.NewReader(reply)
	for _, expect := range []string{"@0\n", "^U\n"} {
		if got, e := reader.ReadString('\n'); e != nil || got != expect {
			t.Fatal("wrong host request", got, e)
		}
	}
}
