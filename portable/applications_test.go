package main

import (
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"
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
	// ps reports macOS bundle paths even when the fixture is built on Windows.
	root := filepath.ToSlash(a.root)
	matched := selectedPIDs(" 22 "+filepath.ToSlash(path)+"/Frameworks/Helper.app/Contents/MacOS/Helper\n23 "+root+".copy/Contents/MacOS/fake", []string{root})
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

// In the Mac CI job this test executable lives inside a synthetic user .app.
// No actual user applications, system preferences or remote hosts are needed.
func checkAppRouting(t *testing.T, a *App) {
	exe, _ := os.Executable()
	home, _, fixture := strings.Cut(exe, "/Applications/Fixture Browser.app/Contents/")
	if runtime.GOOS != "darwin" || !fixture {
		return
	}
	t.Setenv("HOME", home)
	a.macVersion = "test"
	var ids []string
	for _, app := range applicationList() {
		if app.Name == "Fixture Browser" && app.Scope == "个人" {
			ids = append(ids, app.ID)
		}
	}
	if len(ids) != 1 {
		t.Fatal("test bundle missing")
	}
	a.book = &preset{
		Profiles: map[string]routingProfile{"sr_cnip_ad": {Final: "direct", Rules: []ruleBlock{{Kind: "domain", Key: "ads", Dest: "reject"}}}},
		Sets:     map[string]json.RawMessage{"ads": json.RawMessage(`["domain:ads.invalid"]`)},
	}
	a.c.Policy = Policy{Rules: []Route{{"check.invalid", true}}}
	send(t, a, Action{Op: "setApplications", Applications: ids})
	if a.run.apps == nil {
		t.Fatal("missing application matcher")
	}
	proxy, _ := url.Parse("http://" + proxyAddr)
	client := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: 4 * time.Second}
	local := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(204) }))
	defer local.Close()
	a.activity.clear()
	for _, req := range []struct {
		url  string
		code int
	}{{"http://check.invalid/", 403}, {local.URL, 204}, {"http://ads.invalid/", 0}} {
		r, err := client.Get(req.url)
		if r != nil {
			r.Body.Close()
		}
		if req.code != 0 && (err != nil || r.StatusCode != req.code) {
			t.Fatalf("unexpected route for %s (%v)", req.url, err)
		}
	}
	time.Sleep(150 * time.Millisecond)
	visits := a.activity.recent()
	if len(visits) != 3 || !visits[0].Blocked || visits[1].Via != "" || visits[2].Via != "test" {
		t.Fatalf("incorrect app routes %+v", visits)
	}
	send(t, a, Action{Op: "setApplications"})
	if a.run.apps != nil {
		t.Fatal("application matching still enabled")
	}
	t.Log("app overrides direct rule; LAN stays direct and ads remain blocked")
}
