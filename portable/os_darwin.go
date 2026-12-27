package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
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
	// Hand-off through an anonymous pipe only. No keys in arguments or environment.
	if _, err = io.ReadFull(os.Stdin, profileKey[:]); err != nil {
		return t, errors.New("无法从主窗口读取配置密钥")
	}
	done := make(chan struct{})
	windowClosed = done
	go func() { io.Copy(io.Discard, os.Stdin); close(done) }()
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
			cmd := exec.Command(binary, "--user-data-dir="+filepath.Join(dir, "Browser"), "--no-first-run", "--no-default-browser-check", "--proxy-server=http://"+proxyAddr, "--new-window", "about:blank")
			cmd.SysProcAttr = &syscall.SysProcAttr{Setpgid: true}
			if err := cmd.Start(); err == nil {
				go cmd.Wait()
				return nil
			}
		}
	}
	return errors.New("未找到 Chrome 或 Edge，可在其他应用中设置 127.0.0.1:17890")
}
