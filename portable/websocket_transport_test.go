//go:build linux || darwin

package main

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"encoding/json"
	"encoding/pem"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

// A TLS reverse proxy which only supports a standard WebSocket upgrade.
// No real node, site, DNS request, or user certificate is involved.
func TestWebSocketTLSStandardHandshake(t *testing.T) {
	a := testApp(t)
	site := httptest.NewTLSServer(http.NotFoundHandler())
	defer site.Close()
	// Terminate the synthetic destination in-process, with no Internet routes.
	target := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Method != "CONNECT" || r.Host != "probe.invalid:443" {
			t.Error("unexpected destination")
			return
		}
		stream, _, err := w.(http.Hijacker).Hijack()
		if err != nil {
			t.Error(err)
			return
		}
		defer stream.Close()
		stream.SetDeadline(time.Now().Add(6 * time.Second))
		io.WriteString(stream, "HTTP/1.1 200 Connection established\r\n\r\n")
		server := tls.Server(stream, site.TLS.Clone())
		req, err := http.ReadRequest(bufio.NewReader(server))
		if err != nil || req.Host != "probe.invalid" || req.URL.Path != "/test" {
			t.Error("unexpected TLS request", err)
			return
		}
		req.Body.Close()
		io.WriteString(server, "HTTP/1.1 204 No Content\r\nConnection: close\r\n\r\n")
		server.Close()
	}))
	defer target.Close()
	dest := target.Listener.Addr().(*net.TCPAddr)
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	listen := listener.Addr().(*net.TCPAddr)
	listener.Close()
	server := object{
		"log": object{"loglevel": "warning"},
		"inbounds": []object{{"protocol": "vless", "listen": "127.0.0.1", "port": listen.Port,
			"settings":       object{"clients": []object{{"id": uuid}}, "decryption": "none"},
			"streamSettings": object{"network": "ws", "wsSettings": object{"path": "/fixture", "host": "example.com"}}}},
		"outbounds": []object{{"protocol": "http", "settings": object{"address": "127.0.0.1", "port": dest.Port}}},
	}
	cfg, _ := json.Marshal(server)
	cmd := exec.Command(a.t.Engine, "run", "-c", "stdin:", "-format", "json")
	cmd.Stdin = bytes.NewReader(cfg)
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() { cmd.Process.Kill(); cmd.Wait() }()
	upstream := &url.URL{Scheme: "http", Host: listen.String()}
	proxy := httputil.NewSingleHostReverseProxy(upstream)
	proxy.Transport = &http.Transport{}
	var early, normal atomic.Int32
	edge := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.TLS.NegotiatedProtocol != "http/1.1" || r.TLS.ServerName != "example.com" || r.Host != "example.com" || r.URL.Path != "/fixture" || r.URL.Query().Get("key") != "test" {
			t.Error("incorrect ALPN, SNI, Host or path", r.TLS.NegotiatedProtocol, r.Proto, r.TLS.ServerName, r.Host, r.URL.Path)
			http.Error(w, "bad request", 400)
			return
		}
		if r.Header.Get("Sec-WebSocket-Protocol") != "" {
			early.Add(1)
			c, _, err := w.(http.Hijacker).Hijack()
			if err == nil {
				c.Close()
			}
			return
		}
		normal.Add(1)
		proxy.ServeHTTP(w, r)
	}))
	edge.EnableHTTP2 = true
	edge.TLS = &tls.Config{NextProtos: []string{"h2", "http/1.1"}, MinVersion: tls.VersionTLS12}
	edge.StartTLS()
	defer edge.Close()
	link := "vless://" + uuid + "@" + edge.Listener.Addr().String() + "?type=ws&security=tls&host=example.com&fp=chrome&alpn=h2%2Chttp%2F1.1&path=%2Ffixture%3Fkey%3Dtest%26ed%3D2048&encryption=none#Edge"
	send(t, a, Action{Op: "add", Text: link})
	n := a.c.current()
	var ob object
	if json.Unmarshal(n.Raw, &ob) != nil {
		t.Fatal("no outbound")
	}
	cert := filepath.Join(t.TempDir(), "fixture.crt")
	if err = os.WriteFile(cert, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: edge.Certificate().Raw}), 0600); err != nil {
		t.Fatal(err)
	}
	tlsOpts := ob["streamSettings"].(object)["tlsSettings"].(object)
	tlsOpts["certificates"] = []object{{"usage": "verify", "certificateFile": cert}}
	tlsOpts["disableSystemRoot"] = true
	n.Raw, _ = json.Marshal(ob)
	trust := site.Client().Transport.(*http.Transport).TLSClientConfig.Clone()
	trust.ServerName = "example.com"
	endpoint := "https://probe.invalid/test"
	// Verify an ordinary WebSocket endpoint succeeds on the first try,
	// even if the supplied ALPN advertises HTTP/2 first.
	plain := *n
	ob["streamSettings"].(object)["wsSettings"].(object)["path"] = "/fixture?key=test"
	plain.Raw, _ = json.Marshal(ob)
	first, changed, err := probeTransport(t.Context(), a.t, plain, endpoint, trust)
	if err != nil || changed || !strings.Contains(first, "HTTP 204") || normal.Load() != 1 {
		t.Fatalf("classic upgrade failed: %v", err)
	}
	normal.Store(0)
	original := string(n.Raw)
	notice, standard, err := probeTransport(t.Context(), a.t, *n, endpoint, trust)
	if err != nil || !standard || !strings.Contains(notice, "HTTP 204") || early.Load() == 0 || normal.Load() != 1 {
		t.Fatalf("standard WS failed: %v / %v, early=%d, standard=%d", err, notice, early.Load(), normal.Load())
	}
	if n.StandardWS || original != string(n.Raw) {
		t.Fatal("probe mutated the input")
	}
	if err = a.rememberStandardWS(); err != nil {
		t.Fatal(err)
	}
	saved, err := load(a.t.Dir)
	if err != nil || saved.current() == nil || !saved.current().StandardWS {
		t.Fatal("missing verified preference")
	}
	a.c = saved
	before := early.Load()
	send(t, a, Action{Op: "smart", Value: false})
	send(t, a, Action{Op: "start"})
	for _, scheme := range []string{"http", "socks5"} {
		local, _ := url.Parse(scheme + "://" + proxyAddr)
		cl := &http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(local), TLSClientConfig: trust, DisableKeepAlives: true}, Timeout: 6 * time.Second}
		resp, e := cl.Get(endpoint)
		if e != nil {
			t.Fatal(e)
		}
		resp.Body.Close()
		if resp.StatusCode != 204 {
			t.Fatal("unexpected response", resp.StatusCode)
		}
	}
	if normal.Load() != 3 || early.Load() != before {
		t.Fatal("saved preference not used for real traffic")
	}

}
