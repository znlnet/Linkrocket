//go:build darwin || linux

package main

import (
	"archive/zip"
	"context"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
)

var (
	errBundle   = errors.New("安装包结构、版本或签名不符合要求，旧版未改动。")
	errLocation = errors.New("无法在当前位置安全更新。请将 Linkrocket 移到可写的「应用程序」目录再试。")
)

type preparedUpdate struct {
	cancel  func()
	install func()
}

type updateEvent struct {
	line  string
	ready *preparedUpdate
}

// Nothing in a release can select the installation location or a command.
// Only the regular files written by macos/split.py belong in this bundle.
var updateBinaries = []string{
	"MacOS/Linkrocket", "Helpers/controller", "Helpers/parser", "Helpers/xray",
	"Frameworks/hiddify-core.dylib",
}

func unpackUpdate(ctx context.Context, archive, dir string, mark func(string) error) error {
	z, err := zip.OpenReader(archive)
	if err != nil {
		return errBundle
	}
	defer z.Close()
	if len(z.File) > 256 {
		return errBundle
	}
	root, err := os.OpenRoot(dir)
	if err != nil {
		return errLocation
	}
	defer root.Close()
	const prefix = "Linkrocket.app/Contents/"
	seen := map[string]bool{}
	budget := uint64(512 << 20)
	for _, file := range z.File {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		key := strings.ToLower(file.Name)
		if !fs.ValidPath(file.Name) || strings.ContainsAny(file.Name, "\\:\x00") || !file.Mode().IsRegular() || seen[key] || file.UncompressedSize64 > budget {
			return errBundle
		}
		budget -= file.UncompressedSize64
		seen[key] = true
		if file.Name == "使用说明.txt" {
			continue
		}
		name, ok := strings.CutPrefix(file.Name, prefix)
		if !ok {
			return errBundle
		}
		executable := false
		for _, b := range updateBinaries {
			if b == name {
				executable = true
			}
		}
		if !executable && name != "Info.plist" && name != "_CodeSignature/CodeResources" && !strings.HasPrefix(name, "Resources/") {
			return errBundle
		}
		mode := os.FileMode(0644)
		if executable {
			mode = 0755
		}
		if root.MkdirAll(filepath.Dir(file.Name), 0755) != nil {
			return errLocation
		}
		in, e := file.Open()
		if e != nil {
			return errBundle
		}
		out, e := root.OpenFile(file.Name, os.O_CREATE|os.O_EXCL|os.O_WRONLY, mode)
		if e != nil {
			in.Close()
			return errLocation
		}
		n, e := io.Copy(out, io.LimitReader(in, int64(file.UncompressedSize64)+1))
		in.Close()
		closed := out.Close()
		if e != nil || uint64(n) != file.UncompressedSize64 || closed != nil {
			return errBundle
		}
		if executable && mark(filepath.Join(dir, file.Name)) != nil {
			return errLocation
		}
	}
	for _, n := range append([]string{"Info.plist", "_CodeSignature/CodeResources", "Resources/routing.json"}, updateBinaries...) {
		if !seen[strings.ToLower(prefix+n)] {
			return errBundle
		}
	}
	// Preserve normal downloaded-app checks on the extracted app as well as its ZIP.
	if mark(filepath.Join(dir, "Linkrocket.app")) != nil {
		return errLocation
	}
	return nil
}

// A single filesystem exchange leaves the previous bundle intact until the
// replacement has actually launched. Never delete a changed path or the sole
// surviving backup. The directory containing it is private to this attempt.
type bundleSwap struct {
	live, staged          string
	previous, replacement os.FileInfo
}

func sameBundle(path string, expected os.FileInfo) bool {
	st, e := os.Lstat(path)
	return e == nil && st.IsDir() && expected != nil && os.SameFile(st, expected)
}
func (b bundleSwap) exchange(from, to os.FileInfo) bool {
	return sameBundle(b.live, from) && sameBundle(b.staged, to) && swapApps(b.live, b.staged) == nil
}
func (b bundleSwap) discard(expected os.FileInfo) {
	if sameBundle(b.staged, expected) {
		os.RemoveAll(b.staged)
		os.Remove(filepath.Dir(b.staged))
	}
}

type restartState int

const (
	restartFailed restartState = iota
	restartReady
	restartUncertain
)

func (b bundleSwap) replace(start func() restartState, restore func(), preserve func()) {
	if !b.exchange(b.previous, b.replacement) {
		b.discard(b.replacement)
		if sameBundle(b.live, b.previous) {
			restore()
		}
		return
	}
	switch start() {
	case restartReady:
		b.discard(b.previous)
	case restartFailed:
		if b.exchange(b.replacement, b.previous) {
			b.discard(b.replacement)
			restore()
			return
		}
		preserve()
	default:
		// A running instance may still be starting. Do not overwrite it.
		preserve()
	}
}
