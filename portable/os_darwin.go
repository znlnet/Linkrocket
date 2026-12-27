package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

var profileKey [32]byte
var profileLock *os.File

func platform() (Tools, error) {
	var t Tools
	exe, err := os.Executable()
	if err != nil {
		return t, errors.New("找不到 Linkrocket 应用")
	}
	home, err := os.UserConfigDir()
	if err != nil {
		return t, errors.New("找不到应用数据目录")
	}
	dir := filepath.Join(home, "Linkrocket", "Portable")
	if err = os.MkdirAll(dir, 0700); err != nil {
		return t, errors.New("无法创建本机配置目录")
	}
	profileLock, err = os.OpenFile(filepath.Join(dir, "session.lock"), os.O_CREATE|os.O_RDWR, 0600)
	if err != nil || syscall.Flock(int(profileLock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		return t, errors.New("已有 Linkrocket 窗口，或配置目录不可用")
	}
	// Keep the shared session lock and old profiles.dat in their original
	// location. The local store never opens the legacy file on launch.
	legacy := filepath.Join(dir, "profiles.dat")
	dir = filepath.Join(dir, "Local")
	profileKey, err = localProfileKey(dir)
	if err != nil {
		return t, errors.New("无法安全打开本机密钥，请检查 Local 目录权限和配置备份")
	}
	cleanupMacImports(dir)
	done := make(chan struct{})
	windowClosed = done
	startMenu = func(ctx context.Context, a *App) {
		go func() {
			defer close(done)
			a.serveMacMenu(ctx, os.Stdin, os.Stdout, legacy)
		}()
	}
	helpers := filepath.Dir(exe)
	return Tools{dir, filepath.Join(helpers, "parser"), filepath.Join(helpers, "xray"), filepath.Join(filepath.Dir(helpers), "Resources")}, nil
}

func protect(b []byte) ([]byte, error)   { return sealProfile(profileKey[:], b) }
func unprotect(b []byte) ([]byte, error) { return readProfile(profileKey[:], b) }
func openUI(url string) error {
	_, err := fmt.Fprintln(os.Stdout, url)
	return err
}
func showError(msg string)  { fmt.Fprintln(os.Stdout, "!"+msg) }
func prepare(cmd *exec.Cmd) {}

// The native host owns a process group for the controller and its helpers.
func watchChild(cmd *exec.Cmd) (func(), error) { return func() {}, nil }

func openProxyBrowser(dir string) error {
	home, _ := os.UserHomeDir()
	for _, base := range []string{"/Applications", filepath.Join(home, "Applications")} {
		for _, name := range []string{"Google Chrome", "Microsoft Edge", "Brave Browser", "Chromium"} {
			binary := filepath.Join(base, name+".app", "Contents", "MacOS", name)
			if st, err := os.Stat(binary); err != nil || !st.Mode().IsRegular() {
				continue
			}
			cmd := exec.Command(binary, "--user-data-dir="+filepath.Join(filepath.Dir(dir), "BrowserSOCKS"), "--no-first-run", "--no-default-browser-check", "--disable-quic", "--proxy-server=socks5://"+proxyAddr, "--new-window", "about:blank")
			cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
			if err := cmd.Start(); err == nil {
				go cmd.Wait()
				return nil
			}
		}
	}
	return errors.New("未找到 Chrome 或 Edge，可在其他应用中设置 127.0.0.1:17890")
}

func markUpdate(path string) error {
	// Keep Gatekeeper's normal downloaded-file checks on manual extraction.
	value := fmt.Sprintf("0081;%x;Linkrocket;", time.Now().Unix())
	return unix.Setxattr(path, "com.apple.quarantine", []byte(value), 0)
}
func revealUpdate(path string) error { return exec.Command("/usr/bin/open", "-R", path).Run() }
