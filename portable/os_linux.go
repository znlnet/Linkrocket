// Linux test harness only. No user configuration is shared with the Windows build.
package main

import (
	"context"
	"errors"
	"fmt"
	"os"
	"os/exec"

	"golang.org/x/sys/unix"
)

func platform() (Tools, error) {
	return Tools{os.Getenv("LINKROCKET_TEST_DATA"), os.Getenv("LINKROCKET_PARSER"), os.Getenv("LINKROCKET_ENGINE"), os.Getenv("LINKROCKET_ASSETS")}, nil
}
func openUI(url string) error                  { fmt.Println(url); return nil }
func openProxyBrowser(dir string) error        { return errors.New("仅 Windows 便携版支持此操作") }
func prepare(cmd *exec.Cmd)                    {}
func protect(in []byte) ([]byte, error)        { return in, nil }
func unprotect(in []byte) ([]byte, error)      { return in, nil }
func showError(msg string)                     { fmt.Fprintln(os.Stderr, msg) }
func watchChild(cmd *exec.Cmd) (func(), error) { return func() {}, nil }

func markUpdate(string) error { return errors.New("macOS only") }

// Linux only exercises the same atomic exchange in isolated tests.
func swapApps(a, b string) error {
	return unix.Renameat2(unix.AT_FDCWD, a, unix.AT_FDCWD, b, unix.RENAME_EXCHANGE)
}
func prepareUpdate(context.Context, string, string, string) (*preparedUpdate, error) {
	return nil, errLocation
}
func confirmRestart(string, string)    {}
func updateRollbackNotice(string) bool { return false }
