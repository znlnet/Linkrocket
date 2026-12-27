//go:build darwin || linux

package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/json"
	"io"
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
	if !strings.HasSuffix(run(nil), "@10\n") || a.restoreMacProfiles(legacy, key[:]) == nil {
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
	if !strings.HasSuffix(out.String(), "@10\n=11 \n=10 \n") || a.run != nil {
		t.Fatalf("unexpected start/stop states %q", out.String())
	}
}

func TestMenuSelectionAndModes(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "Tokyo")})
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55556", "Tokyo")})
	current := a.c.Source
	a.c.Profiles[0].URL = "https://example.invalid/private-subscription"
	var menu nodeMenu
	rows := menu.snapshot(a)
	if strings.Contains(rows, uuid) || strings.Contains(rows, "127.0.0.1") || strings.Contains(rows, "private-subscription") || !strings.Contains(rows, "Tokyo · 2") || strings.Count(rows, ">1") != 1 {
		t.Fatal("unexpected node labels")
	}
	token := ""
	for k, action := range menu.actions {
		if action.ID != current {
			token = k
		}
	}
	if len(token) != 32 {
		t.Fatal("missing menu choice")
	}
	ctx := context.Background()
	send(t, a, Action{Op: "start"})
	if err := menu.selectNode(ctx, a, token); err != nil || a.c.Source == current || a.run == nil {
		t.Fatal("live switch failed", err)
	}
	if menu.selectNode(ctx, a, token) == nil {
		t.Fatal("accepted an old menu after a change")
	}
	if err := a.menuAction(ctx, &menuCommand{op: 'G'}, ""); err != nil || a.c.Smart || a.run == nil {
		t.Fatal("global", err)
	}
	if err := a.menuAction(ctx, &menuCommand{op: 'S'}, ""); err != nil || !a.c.Smart || a.run == nil {
		t.Fatal("smart", err)
	}
	config, err := load(a.t.Dir)
	if err != nil || !config.Smart || config.Source != a.c.Source {
		t.Fatal("not persisted")
	}
}

func TestMenuWire(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "Tokyo") + "\n" + testLink("127.0.0.1:55556", "Berlin")})
	in, sendCommand := io.Pipe()
	out, reply := io.Pipe()
	defer in.Close()
	defer out.Close()
	done := make(chan struct{})
	go func() { defer close(done); defer reply.Close(); a.serveMacMenu(context.Background(), in, reply, "") }()
	reader := bufio.NewReader(out)
	read := func() string {
		s, e := reader.ReadString('\n')
		if e != nil {
			t.Fatal(e)
		}
		return strings.TrimSpace(s)
	}
	if read() != "#" || !strings.HasPrefix(read(), ">1") {
		t.Fatal("initial menu")
	}
	row := read()
	if len(row) < 34 || row[34:] != "Berlin" || read() != "." || read() != "@10" {
		t.Fatal("menu frame")
	}
	sendCommand.Write([]byte("N" + row[2:34]))
	if read() != "=10" || read() != "#" || !strings.HasPrefix(read(), ">0") || !strings.HasPrefix(read(), ">1") || read() != "." {
		t.Fatal("selection not updated")
	}
	sendCommand.Write([]byte("G"))
	if read() != "=2" {
		t.Fatal("global status")
	}
	sendCommand.Close()
	<-done
	if a.c.Tag != "Berlin" || a.c.Smart || a.run != nil {
		t.Fatal("selection started or failed")
	}
}

func TestImportCleanup(t *testing.T) {
	dir := t.TempDir()
	leftover, err := os.MkdirTemp(dir, "import-")
	if err != nil {
		t.Fatal(err)
	}
	for _, name := range []string{"nodes.txt", "outbounds.json", "other"} {
		if err := os.WriteFile(filepath.Join(leftover, name), []byte("synthetic"), 0600); err != nil {
			t.Fatal(err)
		}
	}
	outside := t.TempDir()
	if err := os.WriteFile(filepath.Join(outside, "nodes.txt"), []byte("unrelated"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.Symlink(outside, filepath.Join(dir, "import-55")); err != nil {
		t.Fatal(err)
	}
	cleanupMacImports(dir)
	for _, name := range []string{"nodes.txt", "outbounds.json"} {
		if _, err := os.Stat(filepath.Join(leftover, name)); !os.IsNotExist(err) {
			t.Fatal("stale import data remains")
		}
	}
	for _, path := range []string{filepath.Join(leftover, "other"), filepath.Join(outside, "nodes.txt")} {
		if _, err := os.Stat(path); err != nil {
			t.Fatal("unrelated files touched")
		}
	}
}

func TestMacStatusFeedback(t *testing.T) {
	a := testApp(t)
	for op, state := range map[string]string{"y": "active", "n": "local", "a": "auto"} {
		var buf bytes.Buffer
		a.serveMacMenu(context.Background(), strings.NewReader(op), &buf, "")
		if a.status()["systemProxy"] != state || buf.String() != "@8\n" {
			t.Error(op, state, buf.String())
		}
	}
}

func TestMacPausePreferenceAndFullStop(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "local")})
	play := func(cmds string) string {
		var out bytes.Buffer
		a.serveMacMenu(context.Background(), strings.NewReader(cmds), &out, "")
		return out.String()
	}
	// Before Cocoa acknowledges both endpoints, or if the user opted out,
	// stop must release the listener instead of switching it to direct.
	for _, cmds := range []string{"CnD", "CyD", "ChyD"} {
		play(cmds)
		if a.hold || a.run != nil || a.standby != nil {
			t.Fatalf("unexpected hold for %s", cmds)
		}
	}
	// One effective-proxy acknowledgement covers subsequent resume cycles.
	out := play("ChDCD")
	if a.standby == nil || !a.hold || a.run != nil || strings.Count(out, "=58 ") != 2 {
		t.Fatalf("pause did not keep the endpoint: %q", out)
	}
	play("X")
	if a.standby != nil || a.run != nil || a.hold {
		t.Fatal("full disconnect did not release standby")
	}
	play("ChX")
	if a.standby != nil || a.run != nil || a.hold {
		t.Fatal("full disconnect did not release active connection")
	}
	play("ChDn")
	if a.standby != nil || a.run != nil || a.hold {
		t.Fatal("kept a direct listener after system proxy was lost")
	}
}
