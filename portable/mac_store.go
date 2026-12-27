//go:build darwin || linux

package main

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"syscall"
)

// Refuse a shared directory, symlink, foreign owner or group/world access.
// No Keychain calls or permission changes are needed for a normal launch.
func privatePath(info os.FileInfo, directory bool) bool {
	st, ok := info.Sys().(*syscall.Stat_t)
	return ok && st.Uid == uint32(os.Geteuid()) && info.Mode().Perm()&0077 == 0 &&
		((directory && info.IsDir()) || (!directory && info.Mode().IsRegular() && st.Nlink == 1))
}

func localProfileKey(dir string) (key [32]byte, err error) {
	if err = os.Mkdir(dir, 0700); err != nil && !errors.Is(err, os.ErrExist) {
		return key, err
	}
	info, err := os.Lstat(dir)
	if err != nil || !privatePath(info, true) {
		return key, errors.New("配置目录不属于当前用户或权限不安全")
	}
	name := filepath.Join(dir, "profile.key")
	f, err := os.OpenFile(name, os.O_RDONLY|syscall.O_NOFOLLOW|syscall.O_NONBLOCK, 0)
	if err == nil {
		defer f.Close()
		info, err := f.Stat()
		if err != nil || !privatePath(info, false) || info.Size() != int64(len(key)) {
			return key, errors.New("配置密钥文件或权限异常")
		}
		_, err = io.ReadFull(f, key[:])
		return key, err
	}
	if !errors.Is(err, os.ErrNotExist) {
		return key, err
	}
	if _, e := os.Lstat(filepath.Join(dir, "profiles.dat")); !errors.Is(e, os.ErrNotExist) {
		return key, errors.New("已有配置缺少密钥，请恢复本机配置备份")
	}

	// Publish a complete, owner-only key without overwriting an existing one.
	if _, err = rand.Read(key[:]); err != nil {
		return key, err
	}
	tmp, err := os.CreateTemp(dir, ".key-*")
	if err != nil {
		return key, err
	}
	defer os.Remove(tmp.Name())
	if _, err = tmp.Write(key[:]); err == nil {
		err = tmp.Sync()
	}
	if e := tmp.Close(); err == nil {
		err = e
	}
	if err == nil {
		err = os.Link(tmp.Name(), name)
	}
	return key, err
}

// Only invoked by the explicit native restore action. The old encrypted file
// and its Keychain item remain untouched, even if writing the new store fails.
func (a *App) restoreMacProfiles(path string, key []byte) error {
	if a.c.LegacyRestored {
		return errors.New("旧版配置已恢复")
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return errors.New("无法读取旧版配置")
	}
	raw, err := readProfile(key, b)
	if err != nil {
		return errors.New("旧版配置解密失败，现有配置保持不变")
	}
	defer clear(raw)
	var old Config
	if json.Unmarshal(raw, &old) != nil || len(old.Profiles) == 0 {
		return errors.New("旧版没有可恢复的节点")
	}
	next := a.c.clone()
	if len(next.Profiles) == 0 {
		next = old
		if next.current() == nil {
			next.selectFirst()
		}
	} else {
		for _, p := range old.Profiles {
			exists := false
			for _, saved := range next.Profiles {
				if p.ID == saved.ID || (p.URL != "" && p.URL == saved.URL) {
					exists = true
					break
				}
			}
			if !exists {
				next.Profiles = append(next.Profiles, p)
			}
		}
	}
	if len(next.Profiles) > 100 {
		return errors.New("合并后超过 100 个来源，现有配置保持不变")
	}
	next.LegacyRestored = true
	if err := next.persist(a.t.Dir); err != nil {
		return errors.New("无法保存恢复的配置，请检查磁盘和账户权限")
	}
	a.c = next
	a.menuRevision++
	return nil
}

// The old parser uses an owner-only temporary directory. If an abrupt quit
// interrupted cleanup, remove just its known files on next launch, under
// the session lock. Never follow symlinks or recursively delete directories.
func cleanupMacImports(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, e := range entries {
		suffix, ok := strings.CutPrefix(e.Name(), "import-")
		if !ok || !e.IsDir() {
			continue
		}
		if _, err := strconv.ParseUint(suffix, 10, 32); err != nil {
			continue
		}
		folder := filepath.Join(dir, e.Name())
		info, err := os.Lstat(folder)
		if err != nil || !privatePath(info, true) {
			continue
		}
		for _, name := range []string{"nodes.txt", "outbounds.json"} {
			path := filepath.Join(folder, name)
			if f, err := os.Lstat(path); err == nil && privatePath(f, false) {
				_ = os.Remove(path)
			}
		}
		_ = os.Remove(folder)
	}
}
