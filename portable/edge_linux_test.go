package main

import (
	"bytes"
	"context"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"testing"
	"time"
)

// The client is the bundled version of Xray. Its isolated Linux subprocess
// trusts only the local httptest certificate. No external DNS or site is used.
func TestEdgeWebSocketTLS(t *testing.T) {
	a := testApp(t)
	tmp := httptest.NewTLSServer(http.NotFoundHandler())
	cert := tmp.TLS.Certificates[0]
	tmp.Close()
	raw, err := x509.MarshalPKCS8PrivateKey(cert.PrivateKey)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	pub := filepath.Join(dir, "test.crt")
	key := filepath.Join(dir, "test.key")
	if os.WriteFile(pub, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: cert.Certificate[0]}), 0600) != nil || os.WriteFile(key, pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: raw}), 0600) != nil {
		t.Fatal("test PKI")
	}
	// A test-only trust anchor, scoped to these two fake outbound objects.
	trust := func(n *Node) {
		var ob object
		if json.Unmarshal(n.Raw, &ob) != nil {
			t.Fatal("outbound")
		}
		opt := ob["streamSettings"].(map[string]any)["tlsSettings"].(map[string]any)
		opt["certificates"] = []object{{"usage": "verify", "certificateFile": pub}}
		opt["disableSystemRoot"] = true
		n.Raw, _ = json.Marshal(ob)
	}
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := listener.Addr().(*net.TCPAddr).Port
	listener.Close()
	server := object{
		"log": object{"loglevel": "warning"},
		"inbounds": []object{{"protocol": "vless", "listen": "127.0.0.1", "port": port,
			"settings":       object{"clients": []object{{"id": uuid}}, "decryption": "none"},
			"streamSettings": object{"network": "ws", "security": "tls", "wsSettings": object{"path": "/fixture", "host": "example.com"}, "tlsSettings": object{"certificates": []object{{"certificateFile": pub, "keyFile": key}}, "alpn": []string{"http/1.1"}}}}},
		"outbounds": []object{{"protocol": "blackhole", "settings": object{"response": object{"type": "http"}}}},
	}
	cfg, _ := json.Marshal(server)
	cmd := exec.Command(a.t.Engine, "run", "-c", "stdin:", "-format", "json")
	cmd.Stdin = bytes.NewReader(cfg)
	var logs bytes.Buffer
	cmd.Stdout = &logs
	cmd.Stderr = &logs
	if err = cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		cmd.Process.Kill()
		cmd.Wait()
		if t.Failed() {
			t.Log(logs.String())
		}
	}()
	addr := "127.0.0.1:" + strconv.Itoa(port)
	link := "vless://" + uuid + "@" + addr + "?type=ws&security=tls&path=%2Ffixture&host=example.com&encryption=none#Fixture"
	send(t, a, Action{Op: "add", Text: link})
	send(t, a, Action{Op: "smart", Value: false})
	trust(a.c.current())
	send(t, a, Action{Op: "start"})
	for _, scheme := range []string{"http", "socks5"} {
		proxy, _ := url.Parse(scheme + "://" + proxyAddr)
		cl := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: time.Second * 6}
		resp, e := cl.Get("http://fixture.invalid/")
		if e != nil {
			t.Fatal(scheme, e)
		}
		io.Copy(io.Discard, resp.Body)
		resp.Body.Close()
		if resp.StatusCode != 403 {
			t.Fatal(scheme, resp.StatusCode)
		}
	}
	// A mismatched explicit TLS identity must still be rejected.
	invalid, err := a.t.parse(context.Background(), []byte(strings.Replace(link, "#Fixture", "&sni=bad.invalid#Other", 1)), true)
	if err != nil {
		t.Fatal(err)
	}
	trust(&invalid[0])
	_, err = checkNode(context.Background(), a.t, invalid[0], "https://probe.invalid", nil)
	if err == nil || !strings.Contains(err.Error(), "D4") {
		t.Fatal("expected a certificate error", err)
	}
}
