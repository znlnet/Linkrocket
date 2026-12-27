//go:build darwin || linux

package main

import (
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestMacLocalKey(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "Local")
	first, err := localProfileKey(dir)
	if err != nil || first == [32]byte{} {
		t.Fatal("new private store failed", err)
	}
	path := filepath.Join(dir, "profile.key")
	for p, mode := range map[string]os.FileMode{dir: 0700, path: 0600} {
		if info, err := os.Stat(p); err != nil || info.Mode().Perm() != mode {
			t.Fatal("incorrect permissions", p)
		}
	}
	second, err := localProfileKey(dir)
	if err != nil || first != second {
		t.Fatal("key changed on relaunch")
	}
	if err := os.Chmod(path, 0644); err != nil {
		t.Fatal(err)
	}
	if _, err := localProfileKey(dir); err == nil {
		t.Fatal("accepted unsafe key permissions")
	}
	if err := os.Remove(path); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "profiles.dat"), []byte("preserve"), 0600); err != nil {
		t.Fatal(err)
	}
	if _, err := localProfileKey(dir); err == nil {
		t.Fatal("regenerated a key for an existing profile")
	}
	if _, err := os.Stat(path); !os.IsNotExist(err) {
		t.Fatal("replaced missing key")
	}
}

func TestMacLocalKeyRejectsLinks(t *testing.T) {
	parent := t.TempDir()
	dir := filepath.Join(parent, "Local")
	if err := os.Symlink(parent, dir); err != nil {
		t.Fatal(err)
	}
	if _, err := localProfileKey(dir); err == nil {
		t.Fatal("accepted linked directory")
	}
	if err := os.Remove(dir); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(dir, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(parent, "other"), make([]byte, 32), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(filepath.Join(parent, "other"), filepath.Join(dir, "profile.key")); err != nil {
		t.Fatal(err)
	}
	if _, err := localProfileKey(dir); err == nil {
		t.Fatal("accepted linked key")
	}
}

func TestMacExplicitRestore(t *testing.T) {
	a := testApp(t)
	legacy := filepath.Join(t.TempDir(), "profiles.dat")
	var key [32]byte
	rand.Read(key[:])
	old := Config{Smart: true, Theme: "dark", Profiles: []Profile{
		{ID: "saved", Name: "private-name", Nodes: []Node{{Name: "fixture"}}},
		{ID: "old", URL: "https://example.invalid/sub", Nodes: []Node{{Name: "original"}}},
	}}
	old.selectFirst()
	raw, _ := json.Marshal(old)
	cipher, err := sealProfile(key[:], raw)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(legacy, cipher, 0600); err != nil {
		t.Fatal(err)
	}
	run := func(data []byte) string {
		var out bytes.Buffer
		a.serveMacMenu(context.Background(), bytes.NewReader(data), &out, legacy)
		if strings.Contains(out.String(), "private-name") || strings.Contains(out.String(), "example.invalid") {
			t.Fatal("profile leaked to native menu")
		}
		return out.String()
	}
	if run(nil) != "@12\n" || len(a.c.Profiles) != 0 {
		t.Fatal("read old profiles on launch")
	}
	if run([]byte("Rshort")) != "@12\n" || len(a.c.Profiles) != 0 {
		t.Fatal("partial command accepted")
	}
	if !strings.Contains(run(append([]byte("R"), make([]byte, 32)...)), "-12 ") || len(a.c.Profiles) != 0 {
		t.Fatal("bad key accepted")
	}
	if !strings.Contains(run(append([]byte("R"), key[:]...)), "+10 ") {
		t.Fatal("restore failed")
	}
	current, err := load(a.t.Dir)
	if err != nil || current.current() == nil || current.Theme != "dark" || !current.LegacyRestored || len(current.Profiles) != 2 {
		t.Fatal("restored profile not saved")
	}
	if run(nil) != "@10\n" || a.restoreMacProfiles(legacy, key[:]) == nil {
		t.Fatal("restored twice")
	}
	b := testApp(t)
	b.c.Profiles = []Profile{{ID: "new", URL: old.Profiles[1].URL, Nodes: []Node{{Name: "active"}}}}
	b.c.selectFirst()
	cmd := &menuCommand{op: 'R', key: key}
	if err := b.menuAction(context.Background(), cmd, legacy); err != nil || cmd.key != [32]byte{} {
		t.Fatal("merge failed")
	}
	if len(b.c.Profiles) != 2 || b.c.current().Name != "active" || b.c.Profiles[1].ID != "saved" {
		t.Fatal("replaced current profile or duplicated subscription")
	}
	if still, err := os.ReadFile(legacy); err != nil || !bytes.Equal(still, cipher) {
		t.Fatal("legacy data changed")
	}
}

func TestMacMenuControls(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "private-node")})
	var out bytes.Buffer
	a.serveMacMenu(context.Background(), strings.NewReader("CD"), &out, filepath.Join(t.TempDir(), "missing"))
	if out.String() != "@10\n=11 \n=10 \n" || a.run != nil {
		t.Fatalf("unexpected start/stop states %q", out.String())
	}
}
