//go:build darwin || linux

package main

import (
	"archive/zip"
	"context"
	"os"
	"path/filepath"
	"testing"
)

func updateArchive(t *testing.T, extra string, mode os.FileMode) string {
	t.Helper()
	archive := filepath.Join(t.TempDir(), "update.zip")
	f, err := os.Create(archive)
	if err != nil {
		t.Fatal(err)
	}
	w := zip.NewWriter(f)
	put := func(name string, mode os.FileMode) {
		h := &zip.FileHeader{Name: name}
		h.SetMode(mode)
		entry, e := w.CreateHeader(h)
		if e != nil {
			t.Fatal(e)
		}
		if _, e = entry.Write([]byte("test")); e != nil {
			t.Fatal(e)
		}
	}
	for _, name := range append([]string{"Info.plist", "_CodeSignature/CodeResources", "Resources/routing.json"}, updateBinaries...) {
		put("Linkrocket.app/Contents/"+name, 0777)
	}
	if extra != "" {
		put(extra, mode)
	}
	if w.Close() != nil || f.Close() != nil {
		t.Fatal("archive")
	}
	return archive
}
func TestUpdateUnpack(t *testing.T) {
	archive := updateArchive(t, "使用说明.txt", 0644)
	dir := t.TempDir()
	marks := make(map[string]bool)
	if err := unpackUpdate(t.Context(), archive, dir, func(s string) error { marks[s] = true; return nil }); err != nil {
		t.Fatal(err)
	}
	app := filepath.Join(dir, "Linkrocket.app")
	if !marks[app] || len(marks) != len(updateBinaries)+1 {
		t.Fatal("missing quarantine")
	}
	for _, name := range updateBinaries {
		file := filepath.Join(app, "Contents", name)
		st, err := os.Stat(file)
		if err != nil || !marks[file] || st.Mode().Perm()&0100 == 0 {
			t.Fatal(name, err)
		}
	}
	info, err := os.Stat(filepath.Join(app, "Contents/Info.plist"))
	if err != nil || info.Mode().Perm()&0111 != 0 {
		t.Fatal("unexpected executable")
	}
	if err = unpackUpdate(t.Context(), archive, t.TempDir(), func(string) error { return os.ErrPermission }); err == nil {
		t.Fatal("accepted missing quarantine")
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if unpackUpdate(ctx, archive, t.TempDir(), func(string) error { return nil }) == nil {
		t.Fatal("cancelled")
	}
}
func TestUpdateRejectUnsafeZip(t *testing.T) {
	for _, bad := range []string{"../outside", "/tmp/outside", "Other.app/Contents/Info.plist", "Linkrocket.app/Contents/Helpers/new", "Linkrocket.app/Contents/Resources/../overlap", "Linkrocket.app/Contents/Info.plist", "Linkrocket.app/Contents/Resources/ROUTING.json", "Linkrocket.app/Contents/Resources/link"} {
		mode := os.FileMode(0644)
		if filepath.Base(bad) == "link" {
			mode |= os.ModeSymlink
		}
		if unpackUpdate(t.Context(), updateArchive(t, bad, mode), t.TempDir(), func(string) error { return nil }) == nil {
			t.Fatal("accepted", bad)
		}
	}
}
func testBundles(t *testing.T) bundleSwap {
	t.Helper()
	dir := t.TempDir()
	live := filepath.Join(dir, "Linkrocket Test.app")
	staged := filepath.Join(dir, ".stage", "Linkrocket.app")
	if os.Mkdir(live, 0700) != nil || os.MkdirAll(staged, 0700) != nil {
		t.Fatal("directory")
	}
	old, _ := os.Stat(live)
	next, _ := os.Stat(staged)
	return bundleSwap{live, staged, old, next}
}
func TestUpdateExchange(t *testing.T) {
	for _, state := range []restartState{restartReady, restartFailed, restartUncertain} {
		b := testBundles(t)
		var opened, restored, preserved bool
		b.replace(func() restartState {
			opened = true
			if !sameBundle(b.live, b.replacement) || !sameBundle(b.staged, b.previous) {
				t.Fatal("missing backup at launch")
			}
			return state
		}, func() { restored = true }, func() { preserved = true })
		if !opened || restored != (state == restartFailed) || preserved != (state == restartUncertain) {
			t.Fatal("wrong restart", state)
		}
		if restored != sameBundle(b.live, b.previous) || !restored != sameBundle(b.live, b.replacement) {
			t.Fatal("wrong live bundle")
		}
		if preserved {
			if !sameBundle(b.staged, b.previous) {
				t.Fatal("backup deleted")
			}
		} else if _, err := os.Lstat(b.staged); !os.IsNotExist(err) {
			t.Fatal("leftover app")
		}
	}
}
func TestUpdateChangedDestination(t *testing.T) {
	b := testBundles(t)
	if os.Rename(b.live, b.live+".orig") != nil || os.Symlink(b.live+".orig", b.live) != nil {
		t.Fatal("setup")
	}
	b.replace(func() restartState { t.Fatal("ran foreign app"); return restartFailed }, func() { t.Fatal("restored over changed path") }, func() {})
	if !sameBundle(b.live+".orig", b.previous) {
		t.Fatal("old app removed")
	}
	b = testBundles(t)
	var kept bool
	b.replace(func() restartState {
		if os.Rename(b.live, b.live+".other") != nil || os.Mkdir(b.live, 0700) != nil {
			t.Fatal("setup")
		}
		return restartFailed
	}, func() { t.Fatal("restored over other application") }, func() { kept = true })
	if !kept || !sameBundle(b.staged, b.previous) {
		t.Fatal("old app lost")
	}
}
