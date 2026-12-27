//go:build linux || windows || darwin

package main

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"
)

const uuid = "00000000-0000-4000-8000-000000000001"

func testApp(t *testing.T) *App {
	t.Helper()
	tools := Tools{Dir: t.TempDir(), Parser: os.Getenv("LINKROCKET_PARSER"), Engine: os.Getenv("LINKROCKET_ENGINE"), Assets: os.Getenv("LINKROCKET_ASSETS")}
	if tools.Engine == "" || tools.Parser == "" {
		t.Fatal("Set LINKROCKET_ENGINE, LINKROCKET_ASSETS and LINKROCKET_PARSER")
	}
	a := &App{t: tools, c: Config{Smart: true, Theme: "system"}}
	t.Cleanup(a.stop)
	return a
}
func send(t *testing.T, a *App, r Action) {
	t.Helper()
	if e := a.handle(context.Background(), r); e != nil {
		t.Fatalf("%s: %s", r.Op, e)
	}
}
func testLink(addr, tag string) string {
	return "vless://" + uuid + "@" + addr + "?type=tcp&security=none&encryption=none#" + tag
}
func TestLoopbackVLESS(t *testing.T) {
	a := testApp(t)
	sock, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	listen := sock.Addr().(*net.TCPAddr)
	sock.Close()
	// The VLESS server terminates every request itself with a fixed HTTP 403. No outside route.
	server := object{
		"log":       object{"loglevel": "warning"},
		"inbounds":  []object{{"protocol": "vless", "listen": "127.0.0.1", "port": listen.Port, "settings": object{"clients": []object{{"id": uuid}}, "decryption": "none"}}},
		"outbounds": []object{{"protocol": "blackhole", "settings": object{"response": object{"type": "http"}}}},
	}
	raw, _ := json.Marshal(server)
	cmd := exec.Command(a.t.Engine, "run", "-c", "stdin:", "-format", "json")
	cmd.Stdin = bytes.NewReader(raw)
	var out bytes.Buffer
	cmd.Stdout = &out
	cmd.Stderr = &out
	if e := cmd.Start(); e != nil {
		t.Fatal(e)
	}
	defer func() {
		cmd.Process.Kill()
		cmd.Wait()
		if t.Failed() {
			t.Log(out.String())
		}
	}()
	send(t, a, Action{Op: "add", Text: testLink(listen.String(), "test")})
	send(t, a, Action{Op: "start"})
	send(t, a, Action{Op: "ping"})
	if a.c.current().MS < 1 || a.c.current().MS >= 65000 {
		t.Error("TCP latency not measured")
	}
	// Do not issue a DNS lookup for a synthetic test host.
	send(t, a, Action{Op: "smart", Value: false})
	for _, scheme := range []string{"http", "socks5"} {
		proxy, _ := url.Parse(scheme + "://" + proxyAddr)
		tr := &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}
		client := &http.Client{Transport: tr, Timeout: 4 * time.Second}
		res, err := client.Get("http://check.invalid/linkrocket")
		if err != nil {
			t.Fatalf("%s: %v", scheme, err)
		}
		b, _ := io.ReadAll(res.Body)
		res.Body.Close()
		if res.StatusCode != 403 {
			t.Fatalf("%s: %d %q", scheme, res.StatusCode, b)
		}
		t.Log(scheme, "→ VLESS → local fixture: pass")
	}
	if a.run.down.Load() < 1 || a.run.up.Load() < 1 {
		t.Error("no traffic measured")
	}
	send(t, a, Action{Op: "smart", Value: true})
	send(t, a, Action{Op: "stop"})
	ln, err := net.Listen("tcp4", proxyAddr)
	if err != nil {
		t.Fatal("port not released", err)
	}
	ln.Close()
}
func TestImportAndState(t *testing.T) {
	a := testApp(t)
	line := testLink("127.0.0.1:55555", "Tokyo")
	b := base64.StdEncoding.EncodeToString([]byte(line + "\nvmess://invalid\n" + line))
	nodes, e := a.t.parse(context.Background(), []byte(b), true)
	if e != nil || len(nodes) != 2 || nodes[0].Name == nodes[1].Name {
		t.Fatalf("subscription parsing: %d %v", len(nodes), e)
	}
	send(t, a, Action{Op: "add", Text: line})
	one := a.c.Source
	send(t, a, Action{Op: "favorite", ID: one, Tag: a.c.Tag})
	send(t, a, Action{Op: "add", Text: line})
	if a.c.Source == one || a.c.current().Star {
		t.Fatal("same name overwrote node")
	}
	send(t, a, Action{Op: "select", ID: one, Tag: "Tokyo"})
	send(t, a, Action{Op: "theme", Text: "dark"})
	c, err := load(a.t.Dir)
	if err != nil || !c.current().Star || c.Theme != "dark" {
		t.Fatal("save/load", err)
	}
	data, _ := json.Marshal(a.status())
	for _, s := range []string{uuid, "vless://", "55555"} {
		if bytes.Contains(data, []byte(s)) {
			t.Fatal("node secret leaked")
		}
	}
	send(t, a, Action{Op: "remove", ID: one})
	if a.c.Source == one || a.c.current() == nil {
		t.Fatal("removed wrong source")
	}
}
func TestWebSocketImport(t *testing.T) {
	a := testApp(t)
	// Xray emits deprecation warnings on stdout while parsing WebSocket.
	ws := "vless://" + uuid + "@edge.example.com:443?type=ws&security=tls&host=ws.example.com&sni=ws.example.com&alpn=h2%2Chttp%2F1.1&fp=chrome&path=%2Fws#Example"
	for _, tc := range []struct {
		name, input string
		remote      bool
		count       int
	}{
		{"manual", ws, false, 1},
		{"subscription", base64.StdEncoding.EncodeToString([]byte(ws)), true, 1},
		{"mixed", ws + "\r\n" + testLink("127.0.0.1:44443", "Extra"), true, 2},
	} {
		t.Run(tc.name, func(t *testing.T) {
			nodes, err := a.t.parse(context.Background(), []byte(tc.input), tc.remote)
			if err != nil || len(nodes) != tc.count {
				t.Fatalf("import got %d nodes, err %v", len(nodes), err)
			}
			var outbound struct {
				StreamSettings struct {
					Network, Security string
					WSSettings        struct{ Host, Path string }
					TLSSettings       struct{ ServerName string }
				}
			}
			if err := json.Unmarshal(nodes[0].Raw, &outbound); err != nil {
				t.Fatal(err)
			}
			s := outbound.StreamSettings
			if s.Network != "ws" || s.Security != "tls" || s.WSSettings.Host != "ws.example.com" ||
				s.WSSettings.Path != "/ws" || s.TLSSettings.ServerName != "ws.example.com" || nodes[0].Name != "Example" {
				t.Error("WebSocket or TLS parameters changed")
			}
			if files, err := os.ReadDir(a.t.Dir); err != nil || len(files) != 0 {
				t.Fatal("import files were not cleaned up")
			}
		})
	}
}

func TestLocalAccess(t *testing.T) {
	a := testApp(t)
	h := a.handler("127.0.0.1:11111", "only-test", nil)
	for _, tc := range []struct {
		host, origin, key string
		code              int
	}{
		{"127.0.0.1:11111", "http://127.0.0.1:11111", "only-test", 200},
		{"127.0.0.1:11111", "http://127.0.0.1:11111", "", 403},
		{"other.invalid", "http://127.0.0.1:11111", "only-test", 403},
		{"127.0.0.1:11111", "https://other.invalid", "only-test", 403},
	} {
		req := httptest.NewRequest("POST", "http://"+tc.host+"/rpc", strings.NewReader(`{"op":"state"}`))
		req.Header.Set("Origin", tc.origin)
		req.Header.Set("Authorization", "Bearer "+tc.key)
		w := httptest.NewRecorder()
		h.ServeHTTP(w, req)
		if w.Code != tc.code {
			t.Errorf("want %d, got %d", tc.code, w.Code)
		}
	}
}
func TestInvalidRefreshRetainsNodes(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:44443", "old")})
	a.c.Profiles[0].URL = "https://127.0.0.1/bad"
	if err := a.handle(context.Background(), Action{Op: "refresh", ID: a.c.Source}); err == nil || a.c.current().Name != "old" {
		t.Fatal("unexpected update")
	}
	for _, ip := range []string{"127.0.0.1", "::1", "10.0.0.1", "169.254.169.254", "169.254.1.1", "100.64.0.1"} {
		if publicIP(net.ParseIP(ip)) {
			t.Error("not public", ip)
		}
	}
	files, _ := os.ReadDir(a.t.Dir)
	if len(files) != 1 {
		t.Error("unnecessary working files")
	}
}
func TestPortAlreadyTaken(t *testing.T) {
	a := testApp(t)
	ln, err := net.Listen("tcp", proxyAddr)
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:44443", "test")})
	if a.handle(context.Background(), Action{Op: "start"}) == nil || a.run != nil {
		t.Fatal("should reject occupied port")
	}
}
