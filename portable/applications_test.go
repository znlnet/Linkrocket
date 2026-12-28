package main

import (
	"encoding/json"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
)

func TestApplications(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "Test Browser.app", "Contents")
	if err := os.MkdirAll(path, 0700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(path, "Info.plist"), []byte("plist"), 0600); err != nil {
		t.Fatal(err)
	}
	apps := scanApplications(map[string]string{dir: "test"})
	if len(apps) != 1 || apps[0].Name != "Test Browser" {
		t.Fatal("picker")
	}
	a := apps[0]
	if _, err := selectApplications([]string{dir}, apps); err == nil {
		t.Fatal("arbitrary path accepted")
	}
	ids, err := selectApplications([]string{a.ID, a.ID}, apps)
	if err != nil || len(ids) != 1 {
		t.Fatal("selection")
	}
	payload, _ := json.Marshal(apps)
	if strings.Contains(string(payload), dir) {
		t.Fatal("private path in picker")
	}
	owners := clientPIDs("p19\nn127.0.0.1:17890->127.0.0.1:5188\np22\nn127.0.0.1:5188->127.0.0.1:17890\np23\nn127.0.0.1:5189->127.0.0.1:90\n", proxyAddr)
	if len(owners) != 1 || owners["127.0.0.1:5188"] != "22" {
		t.Fatal("socket owner")
	}
	matched := selectedPIDs(" 22 "+path+"/Frameworks/Helper.app/Contents/MacOS/Helper\n23 "+a.root+".copy/Contents/MacOS/fake", []string{a.root})
	if !matched["22"] || matched["23"] {
		t.Fatal("bundle boundary")
	}
	rules := []object{{"outboundTag": "direct", "ip": []string{"geoip:private"}}, {"outboundTag": "direct", "domain": []string{"domain:example.invalid"}}, {"outboundTag": "reject", "domain": []string{"domain:ads.invalid"}}}
	route := object{"rules": rules}
	prioritizeApplications(route)
	all := route["rules"].([]object)
	if len(all) != 6 || all[0]["ip"] == nil || all[1]["outboundTag"] != "direct" || all[2]["outboundTag"] != "reject" || all[3]["outboundTag"] != "selected" || all[4]["outboundTag"] != "direct" || all[5]["inboundTag"] != nil {
		t.Fatal("LAN/ad/priority order or original rules changed")
	}
}

func TestApplicationsMacOwner(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("macOS only")
	}
	socket, err := net.Listen("tcp4", proxyAddr)
	if err != nil {
		t.Fatal(err)
	}
	defer socket.Close()
	c, err := net.Dial("tcp4", proxyAddr)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	other, err := socket.Accept()
	if err != nil {
		t.Fatal(err)
	}
	defer other.Close()
	exe, err := os.Executable()
	if err != nil {
		t.Fatal(err)
	}
	// Run under a disposable app-like executable directory on the Mac runner.
	base, _, ok := strings.Cut(exe, ".app/Contents/")
	if !ok {
		t.Skip("requires app fixture")
	}
	matcher := &appMatcher{roots: []string{base + ".app"}}
	if !matcher.match(other.RemoteAddr().String()) {
		t.Fatal("did not recognize caller's own bundle")
	}
}
