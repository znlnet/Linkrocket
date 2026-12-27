package main

import (
	"golang.org/x/sys/unix"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
)

// Only run against a real, freshly built ZIP. Do not launch downloaded code.
func TestUpdateSignedArchive(t *testing.T) {
	archive := os.Getenv("LINKROCKET_TEST_UPDATE_ZIP")
	if archive == "" {
		t.Skip("no packaged app")
	}
	dir := t.TempDir()
	if err := unpackUpdate(t.Context(), archive, dir, markUpdate); err != nil {
		t.Fatal(err)
	}
	app := filepath.Join(dir, "Linkrocket.app")
	if n, e := unix.Getxattr(app, "com.apple.quarantine", nil); e != nil || n == 0 {
		t.Fatal("missing quarantine", e)
	}
	version := strings.TrimSpace(macVersion)
	if !validateBundle(t.Context(), app, version) || validateBundle(t.Context(), app, "0.0.0") {
		t.Fatal("invalid identity or architecture")
	}
	if os.WriteFile(filepath.Join(app, "Contents/Resources/routing.json"), []byte("changed"), 0644) != nil ||
		validateBundle(t.Context(), app, version) {
		t.Fatal("accepted tampered resource")
	}
}

// An isolated, locally built application acknowledges launch. Exercise the
// real swap, lock release, Launch Services and backup removal on the Mac.
func TestUpdateMacRelaunch(t *testing.T) {
	b := testBundles(t)
	root := filepath.Dir(b.live)
	contents := filepath.Join(b.staged, "Contents")
	if os.MkdirAll(filepath.Join(contents, "MacOS"), 0755) != nil {
		t.Fatal("mkdir")
	}
	plist := "<?xml version=\"1.0\"?><plist version=\"1.0\"><dict><key>CFBundleExecutable</key><string>Fixture</string><key>CFBundlePackageType</key><string>APPL</string><key>CFBundleIdentifier</key><string>dev.linkrocket.test." + strings.ReplaceAll(id(), "_", "x") + "</string></dict></plist>"
	if err := os.WriteFile(filepath.Join(contents, "Info.plist"), []byte(plist), 0644); err != nil {
		t.Fatal(err)
	}
	cc := exec.Command("xcrun", "clang", "-x", "objective-c", "-", "-framework", "Foundation", "-o", filepath.Join(contents, "MacOS/Fixture"))
	cc.Stdin = strings.NewReader(`#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <stdio.h>
#include <sys/file.h>
#include <unistd.h>
int main(void) {
 @autoreleasepool {
  NSString *parent=[[[NSBundle mainBundle] bundlePath] stringByDeletingLastPathComponent];
  if (chdir(parent.fileSystemRepresentation)!=0) return 2;
  int fd=open("session.lock",O_RDWR);
  if (fd<0 || flock(fd,LOCK_EX|LOCK_NB)!=0) return 3;
  if (rename(".starting-1.2.3","launched")!=0) return 4;
  return 0;
 }
}`)
	if out, err := cc.CombinedOutput(); err != nil {
		t.Fatalf("fixture %v %s", err, out)
	}
	if out, err := exec.Command("/usr/bin/codesign", "--force", "--sign", "-", b.staged).CombinedOutput(); err != nil {
		t.Fatalf("signing %v %s", err, out)
	}
	lock, err := os.Create(filepath.Join(root, "session.lock"))
	if err != nil {
		t.Fatal(err)
	}
	defer lock.Close()
	if syscall.Flock(int(lock.Fd()), syscall.LOCK_EX|syscall.LOCK_NB) != nil {
		t.Fatal("lock")
	}
	finishUpdate(b, root, "1.2.3", lock)
	if _, e := os.Stat(filepath.Join(root, "launched")); e != nil || !sameBundle(b.live, b.replacement) {
		t.Fatal("new application did not launch", e)
	}
	if _, e := os.Stat(b.staged); !os.IsNotExist(e) {
		t.Fatal("backup still present")
	}
}
