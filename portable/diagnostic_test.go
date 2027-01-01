//go:build darwin || linux

package main

import (
	"bufio"
	"context"
	"crypto/tls"
	"encoding/json"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestWebSocketEdgeSNI(t *testing.T) {
	a := testApp(t)
	for _, tc := range []struct{ server, query, want string }{
		{"192.0.2.1", "host=cdn.example.com", "cdn.example.com"},
		{"[2001:db8::1]", "host=cdn.example.com%3A443", "cdn.example.com"},
		{"192.0.2.1", "host=cdn.example.com&sni=tls.example.net", "tls.example.net"},
		{"origin.example.net", "host=cdn.example.com", "cdn.example.com"},
		{"origin.example.net", "host=cdn.example.com&sni=origin.example.net", "origin.example.net"},
		{"192.0.2.1", "host=cdn.example.com&serverName=explicit.example.org", "explicit.example.org"},
	} {
		v := "vless://" + uuid + "@" + tc.server + ":443?type=ws&security=tls&" + tc.query + "&path=%2Fvless%3Fed%3D2048#WS"
		nodes, err := a.t.parse(context.Background(), []byte(v), true)
		if err != nil || len(nodes) != 1 {
			t.Fatalf("parse: %v", err)
		}
		var raw struct {
			StreamSettings struct {
				TLSSettings struct{ ServerName string }
				WSSettings  struct{ Path string }
			}
		}
		if json.Unmarshal(nodes[0].Raw, &raw) != nil || raw.StreamSettings.TLSSettings.ServerName != tc.want || raw.StreamSettings.WSSettings.Path != "/vless?ed=2048" {
			t.Errorf("want %q, got %q", tc.want, raw.StreamSettings.TLSSettings.ServerName)
		}
	}
}

func TestProbeNodeNoDirect(t *testing.T) {
	a := testApp(t)
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := l.Addr().String()
	l.Close()
	send(t, a, Action{Op: "add", Text: testLink(addr, "test")})
	n := *a.c.current()
	_, err = checkNode(context.Background(), a.t, n, "https://probe.invalid", nil)
	if err == nil || !strings.HasPrefix(err.Error(), "D3") {
		t.Fatal(err)
	}
	b, err := buildConfig(n, a.c, 19000, false, nil, map[string]string{}, true, 0)
	var cfg struct {
		Outbounds []struct{ Protocol string }
		Routing   struct{ Rules []any }
	}
	if err != nil || json.Unmarshal(b, &cfg) != nil || len(cfg.Outbounds) != 1 || cfg.Outbounds[0].Protocol != "vless" || len(cfg.Routing.Rules) != 0 {
		t.Fatal("a probe must use only the selected VLESS outbound")
	}
}
func TestProbeClasses(t *testing.T) {
	for word, want := range map[string]string{"websocket: bad handshake": "D5", "x509: bad server private.invalid": "D4", "reality: invalid server": "D6", "unknown": "", "dial tcp: lookup secret.example: no such host": "D2"} {
		var log problemClass
		for _, b := range []byte(strings.Repeat("a", 9000) + "x509: rejected\n" + "https://private.invalid/credential " + word + "\n") {
			log.Write([]byte{b})
		}
		if !strings.HasPrefix(log.code, want) || (want == "" && log.code != "") || strings.Contains(log.code, "private") || strings.Contains(log.code, "credential") {
			t.Fatal("diagnostic redaction or classification failed")
		}
	}
}
func TestProbeTLS(t *testing.T) {
	a := testApp(t)
	site := httptest.NewTLSServer(http.NotFoundHandler())
	defer site.Close()
	sock, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer sock.Close()
	sock.(*net.TCPListener).SetDeadline(time.Now().Add(time.Second * 10))
	send(t, a, Action{Op: "add", Text: testLink(sock.Addr().String(), "Test")})
	send(t, a, Action{Op: "start"})
	before := a.run
	ok := make(chan bool, 1)
	go func() {
		pre, e := sock.Accept()
		if e != nil {
			ok <- false
			return
		}
		pre.Close()
		c, e := sock.Accept()
		if e != nil {
			ok <- false
			return
		}
		defer c.Close()
		c.SetDeadline(time.Now().Add(time.Second * 4))
		var header [23]byte
		if _, e = io.ReadFull(c, header[:]); e != nil || header[21] != 2 {
			ok <- false
			return
		}
		host := make([]byte, int(header[22]))
		if _, e = io.ReadFull(c, host); e != nil || string(host) != "probe.invalid" {
			ok <- false
			return
		}
		c.Write([]byte{0, 0})
		server := tls.Server(c, site.TLS.Clone())
		r, e := http.ReadRequest(bufio.NewReader(server))
		if e != nil || r.Host != "probe.invalid" || len(r.Cookies()) != 0 || r.Header.Get("Authorization") != "" {
			ok <- false
			return
		}
		r.Body.Close()
		_, e = io.WriteString(server, "HTTP/1.1 302 Found\r\nContent-Length: 0\r\nLocation: https://secret.invalid\r\nConnection: close\r\n\r\n")
		server.Close()
		ok <- e == nil
	}()
	trust := site.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	trust.ServerName = "example.com"
	msg, e := checkNode(context.Background(), a.t, *a.c.current(), "https://probe.invalid/check", trust)
	if e != nil || !strings.HasPrefix(msg, "D0") || !strings.Contains(msg, "302") || !<-ok {
		t.Fatal("probe did not verify", msg, e)
	}
	if a.run != before || !a.c.Smart || len(a.activity.recent()) != 0 {
		t.Fatal("diagnostics changed live state")
	}
}

func TestExplicitHoldAndRelease(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "test")})
	send(t, a, Action{Op: "start"})
	menu := func(op byte) error { return a.menuAction(context.Background(), &menuCommand{op: op}, "") }
	if !a.macProxyFeedback('n') || a.hold {
		t.Fatal("cannot hold a local-only session")
	}
	if !a.macProxyFeedback('h') || a.status()["systemProxy"] != "held" {
		t.Fatal("missing confirmation")
	}
	for i := 0; i < 2; i++ {
		send(t, a, Action{Op: "stop"})
		if a.status()["systemProxy"] != "paused" || a.run != nil || a.menuFlags(false)&menuPaused == 0 {
			t.Fatal("standby not signalled")
		}
		before := a.standby
		if menu('D') != nil || a.standby != before {
			t.Fatal("stale stop should not release or restart standby")
		}
		send(t, a, Action{Op: "record", Value: true})
		if a.standby == nil {
			t.Fatal("logging stopped direct service")
		}
		test := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { w.WriteHeader(204) }))
		proxy, _ := url.Parse("http://" + proxyAddr)
		cl := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: 4 * time.Second}
		resp, err := cl.Get(test.URL)
		test.Close()
		if err != nil || resp.StatusCode != 204 {
			t.Fatal("direct standby not working", err)
		}
		resp.Body.Close()
		if len(a.activity.recent()) > 0 {
			t.Fatal("standby logged activity")
		}
		if i == 0 {
			send(t, a, Action{Op: "start"})
			if a.standby != nil || a.run == nil {
				t.Fatal("did not resume")
			}
		}
	}
	if menu('X') != nil || a.standby != nil || a.hold {
		t.Fatal("not released")
	}
	l, err := net.Listen("tcp4", proxyAddr)
	if err != nil {
		t.Fatal("port still used")
	}
	l.Close()
}

func TestNoFallbackOnEngineExit(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "offline")})
	send(t, a, Action{Op: "start"})
	a.macProxyFeedback('h')
	if err := a.run.process.Process.Kill(); err != nil {
		t.Fatal(err)
	}
	<-a.run.done
	send(t, a, Action{Op: "state"})
	if a.run != nil || a.standby != nil || a.menuFlags(false)&(menuHold|menuPaused|menuRunning) != 0 {
		t.Fatal("unexpected direct fallback after core crash")
	}
}
func TestBrowserFailureDoesNotStartSystemProxy(t *testing.T) {
	if runtime.GOOS != "linux" {
		t.Skip("Linux fake browser")
	}
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "test")})
	if a.menuAction(context.Background(), &menuCommand{op: 'W'}, "") == nil || a.run != nil || a.standby != nil {
		t.Fatal("browser failure left a listener")
	}
}

func TestWebSocketSettingsScope(t *testing.T) {
	for _, pair := range []struct{ network, security string }{
		{"ws", "tls"}, {"ws", "none"}, {"grpc", "tls"}, {"tcp", "reality"}, {"xhttp", "tls"},
	} {
		tls := object{"alpn": []string{"h2", "http/1.1"}, "serverName": "other.invalid", "fingerprint": "chrome", "allowInsecure": false}
		ws := object{"path": "/ws?one=%2F&ed=2048&sig=two%20words", "host": "service.invalid"}
		ob := object{"streamSettings": object{"network": pair.network, "security": pair.security, "tlsSettings": tls, "wsSettings": ws}}
		before, _ := json.Marshal(ob)
		webSocketTLS(ob, true)
		after, _ := json.Marshal(ob)
		if pair.network == "ws" && pair.security == "tls" {
			if strings.Join(tls["alpn"].([]string), ",") != "http/1.1" || tls["serverName"] != "other.invalid" || tls["allowInsecure"] != false || tls["fingerprint"] != "chrome" || ws["path"] != "/ws?one=%2F&sig=two%20words" || ws["host"] != "service.invalid" {
				t.Error("lost TLS or request settings")
			}
		} else if string(before) != string(after) {
			t.Error("unrelated transport changed")
		}
	}
	for _, path := range []string{"/ignore", "/x?ed=0", "/x?ed=bad", "/x?ed=3&ed=4", "/ws?foo=ed=5"} {
		ws := object{"path": path}
		if stripEarlyData(object{"network": "ws", "security": "tls", "wsSettings": ws}) || ws["path"] != path {
			t.Error("unexpected early data change", path)
		}
	}
}

func TestUDPOnlyMenu(t *testing.T) {
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "test")})
	send(t, a, Action{Op: "setUDP", Value: true})
	send(t, a, Action{Op: "start"})
	if !a.macProxyFeedback('h') || !a.hold {
		t.Fatal("system proxy was not held before switching")
	}
	send(t, a, Action{Op: "setTCP", Value: false})
	if a.hold || a.menuFlags(false)&menuNoTCP == 0 || a.systemProxy != "local" {
		t.Fatal("web proxy still requested")
	}
}
