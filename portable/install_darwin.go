package main

import (
	"context"
	"debug/macho"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

func swapApps(a, b string) error { return unix.RenamexNp(a, b, unix.RENAME_SWAP) }

func bundleInfo(ctx context.Context, app, version string) bool {
	for key, want := range map[string]string{
		"CFBundleIdentifier": "dev.linkrocket.portable", "CFBundleExecutable": "Linkrocket",
		"CFBundleShortVersionString": version, "CFBundlePackageType": "APPL",
	} {
		out, err := exec.CommandContext(ctx, "/usr/bin/plutil", "-extract", key, "raw", "-o", "-", filepath.Join(app, "Contents/Info.plist")).Output()
		if err != nil || strings.TrimSuffix(string(out), "\n") != want {
			return false
		}
	}
	return true
}

func validateBundle(ctx context.Context, app, version string) bool {
	if !bundleInfo(ctx, app, version) {
		return false
	}
	cpu := map[string]macho.Cpu{"arm64": macho.CpuArm64, "amd64": macho.CpuAmd64}[runtime.GOARCH]
	for _, name := range updateBinaries {
		file := filepath.Join(app, "Contents", name)
		info, err := os.Lstat(file)
		if err != nil || !info.Mode().IsRegular() || info.Mode().Perm()&0100 == 0 {
			return false
		}
		bin, err := macho.Open(file)
		if err != nil {
			return false
		}
		bin.Close()
		if bin.Cpu != cpu {
			return false
		}
	}
	return exec.CommandContext(ctx, "/usr/bin/codesign", "--verify", "--deep", "--strict", app).Run() == nil
}

// Resolve only the bundle containing this running controller. The caller cannot
// pass a destination over HTTP, the menu pipe, command-line arguments or a ZIP.
func prepareUpdate(ctx context.Context, archive, next, local string) (*preparedUpdate, error) {
	exe, err := os.Executable()
	if err != nil || !filepath.IsAbs(exe) || strings.Contains(exe, "/AppTranslocation/") {
		return nil, errLocation
	}
	live := filepath.Dir(filepath.Dir(filepath.Dir(exe)))
	if filepath.Ext(live) != ".app" || filepath.Join(live, "Contents/Helpers/controller") != exe {
		return nil, errLocation
	}
	old, err := os.Lstat(live)
	if err != nil || !old.IsDir() || old.Sys().(*syscall.Stat_t).Uid != uint32(os.Geteuid()) || os.Geteuid() == 0 {
		return nil, errLocation
	}
	ctx, cancel := context.WithTimeout(ctx, 2*time.Minute)
	defer cancel()
	if !bundleInfo(ctx, live, strings.TrimSpace(macVersion)) {
		return nil, errLocation
	}
	dir, err := os.MkdirTemp(filepath.Dir(live), ".Linkrocket-update-")
	if err != nil {
		return nil, errLocation
	}
	keep := false
	defer func() {
		if !keep {
			os.RemoveAll(dir)
		}
	}()
	if err = unpackUpdate(ctx, archive, dir, markUpdate); err != nil {
		return nil, err
	}
	staged := filepath.Join(dir, "Linkrocket.app")
	replacement, err := os.Lstat(staged)
	if err != nil || !replacement.IsDir() || !validateBundle(ctx, staged, next) {
		return nil, errBundle
	}
	b := bundleSwap{live, staged, old, replacement}
	parent := os.Getppid()
	if parent <= 1 || profileLock == nil {
		return nil, errLocation
	}
	keep = true
	return &preparedUpdate{cancel: func() { b.discard(replacement) }, install: func() {
		// The AppKit parent relinquished the proxy and acknowledged the handoff.
		// The main HTTP server and proxy core have also been shut down by now.
		deadline := time.Now().Add(20 * time.Second)
		for os.Getppid() == parent {
			if time.Now().After(deadline) {
				b.discard(replacement)
				return
			}
			time.Sleep(50 * time.Millisecond)
		}
		finishUpdate(b, local, next, profileLock)
	}}, nil
}

func openApp(path string) error {
	ctx, cancel := context.WithTimeout(context.Background(), 90*time.Second)
	defer cancel()
	// Always let Launch Services apply the Mac's ordinary security policy.
	return exec.CommandContext(ctx, "/usr/bin/open", path).Run()
}

func restartTicket(dir, version string) string { return filepath.Join(dir, ".starting-"+version) }
func confirmRestart(dir, version string) {
	if _, ok := versionNumber(version); ok && dir != "" {
		os.Remove(restartTicket(dir, version))
	}
}
func updateRollbackNotice(dir string) bool {
	return dir != "" && os.Remove(filepath.Join(dir, ".update-restored")) == nil
}

func finishUpdate(b bundleSwap, local, next string, lock *os.File) {
	ticket := restartTicket(local, next)
	// This file holds no paths or profile data. The new controller removes it
	// only after loading its configuration and hearing from its own AppKit host.
	os.Remove(ticket)
	f, err := os.OpenFile(ticket, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err == nil {
		err = f.Close()
	}
	defer os.Remove(ticket)
	unlock := func() { syscall.Flock(int(lock.Fd()), syscall.LOCK_UN) }
	restore := func() {
		if notice, e := os.OpenFile(filepath.Join(local, ".update-restored"), os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600); e == nil {
			notice.Close()
		}
		unlock()
		if openApp(b.live) != nil {
			exec.Command("/usr/bin/open", "-R", b.live).Run()
		}
	}
	if err != nil {
		b.discard(b.replacement)
		if sameBundle(b.live, b.previous) {
			restore()
		}
		return
	}
	b.replace(func() restartState {
		unlock()
		if openApp(b.live) == nil {
			deadline := time.Now().Add(45 * time.Second)
			for time.Now().Before(deadline) {
				if _, e := os.Lstat(ticket); os.IsNotExist(e) {
					return restartReady
				}
				time.Sleep(150 * time.Millisecond)
			}
		}
		// Do not restore on top of a still-running process, even if it is slow.
		if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
			return restartUncertain
		}
		return restartFailed
	}, restore, func() {
		unlock()
		if sameBundle(b.staged, b.previous) {
			exec.Command("/usr/bin/open", "-R", b.staged).Run()
		}
	})
}
