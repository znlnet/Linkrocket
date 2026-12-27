package main

import (
	"errors"
	"golang.org/x/sys/windows"
	"os"
	"os/exec"
	"path/filepath"
	"syscall"
	"unsafe"
)

var mutex windows.Handle

func platform() (Tools, error) {
	var t Tools
	bin, err := os.Executable()
	if err != nil {
		return t, err
	}
	local, err := os.UserCacheDir()
	if err != nil {
		return t, err
	}
	name, _ := windows.UTF16PtrFromString("Local\\LinkrocketPortableV02")
	mutex, err = windows.CreateMutex(nil, false, name)
	if err != nil {
		return t, errors.New("Linkrocket 已运行，请切换到原窗口。关闭窗口后重新打开需等待几秒")
	}
	dir := filepath.Join(filepath.Dir(bin), "core")
	return Tools{filepath.Join(local, "Linkrocket", "Portable"), filepath.Join(dir, "HiddifyCore.exe"), filepath.Join(dir, "xray.exe"), dir}, nil
}
func prepare(cmd *exec.Cmd) { cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true} }
func crypt(b []byte, seal bool) ([]byte, error) {
	if len(b) == 0 {
		return nil, errors.New("empty store")
	}
	in := windows.DataBlob{Size: uint32(len(b)), Data: &b[0]}
	var out windows.DataBlob
	var e error
	if seal {
		e = windows.CryptProtectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	} else {
		e = windows.CryptUnprotectData(&in, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &out)
	}
	if e != nil {
		return nil, e
	}
	defer windows.LocalFree(windows.Handle(unsafe.Pointer(out.Data)))
	return append([]byte(nil), unsafe.Slice(out.Data, out.Size)...), nil
}
func protect(in []byte) ([]byte, error)   { return crypt(in, true) }
func unprotect(in []byte) ([]byte, error) { return crypt(in, false) }
func showError(s string) {
	m, _ := windows.UTF16PtrFromString(s)
	title, _ := windows.UTF16PtrFromString("Linkrocket")
	windows.MessageBox(0, m, title, windows.MB_OK|windows.MB_ICONINFORMATION)
}
func browser(args ...string) error {
	for _, rel := range []string{"Microsoft/Edge/Application/msedge.exe", "Google/Chrome/Application/chrome.exe"} {
		for _, v := range []string{"ProgramFiles(x86)", "ProgramFiles", "LOCALAPPDATA"} {
			root := os.Getenv(v)
			if !filepath.IsAbs(root) {
				continue
			}
			bin := filepath.Join(root, filepath.FromSlash(rel))
			if _, e := os.Stat(bin); e != nil {
				continue
			}
			cmd := exec.Command(bin, args...)
			if cmd.Start() == nil {
				go cmd.Wait()
				return nil
			}
		}
	}
	return errors.New("未找到 Edge 或 Chrome")
}
func openUI(url string) error { return browser("--app="+url, "--window-size=1120,870") }
func openProxyBrowser(dir string) error {
	return browser("--user-data-dir="+filepath.Join(dir, "Browser"), "--no-first-run", "--no-default-browser-check", "--proxy-server=http://"+proxyAddr, "--new-window", "about:blank")
}

// Tie only the proxy subprocess to this instance. A controller crash must not
// leave the internal listener alive. No browser is placed in this job.
func watchChild(cmd *exec.Cmd) (func(), error) {
	job, err := windows.CreateJobObject(nil, nil)
	if err != nil {
		return nil, err
	}
	release := func() { windows.CloseHandle(job) }
	info := windows.JOBOBJECT_EXTENDED_LIMIT_INFORMATION{}
	info.BasicLimitInformation.LimitFlags = windows.JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
	if _, err = windows.SetInformationJobObject(job, windows.JobObjectExtendedLimitInformation, uintptr(unsafe.Pointer(&info)), uint32(unsafe.Sizeof(info))); err != nil {
		release()
		return nil, err
	}
	proc, err := windows.OpenProcess(windows.PROCESS_SET_QUOTA|windows.PROCESS_TERMINATE, false, uint32(cmd.Process.Pid))
	if err != nil {
		release()
		return nil, err
	}
	defer windows.CloseHandle(proc)
	if err = windows.AssignProcessToJobObject(job, proc); err != nil {
		release()
		return nil, err
	}
	return release, nil
}
