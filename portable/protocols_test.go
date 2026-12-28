package main

import (
	"bufio"
	"bytes"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os/exec"
	"runtime"
	"strings"
	"testing"
	"time"
)

func TestProtocolImport(t *testing.T) {
	a := testApp(t)
	vm := base64.StdEncoding.EncodeToString([]byte(`{"v":"2","ps":"vm","add":"127.0.0.1","port":"17711","id":"` + uuid + `","aid":"0","scy":"auto","net":"tcp","type":"none","tls":""}`))
	lines := []string{
		testLink("127.0.0.1:17711", "legacy"),
		"vmess://" + vm,
		"ss://YWVzLTEyOC1nY206dGVzdDEyMw==@127.0.0.1:17711#SS",
		"trojan://test123@127.0.0.1:17711?sni=example.invalid#TR",
		"tuic://" + uuid + ":fixture@127.0.0.1:17711?sni=example.invalid#tuic",
		"hy2://test123@127.0.0.1:17711?sni=example.invalid#hy2",
		"hy://127.0.0.1:17711?auth=test123&peer=example.invalid&upmbps=100&downmbps=200#hy",
		"socks5://user:pass@127.0.0.1:17711#socks",
		"http://user:pass@127.0.0.1:17711#http",
		"https://user:pass@127.0.0.1:17711#https",
		"anytls://test123@127.0.0.1:17711?sni=example.invalid#AT",
		"naive+https://user:pass@127.0.0.1:17711#naive",
		"mieru://user:pass@127.0.0.1:17711?protocol=TCP&port=17711#M",
		"wg://QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE=@127.0.0.1:17711?publickey=QUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUFBQUE=&address=172.16.0.2/32#WG",
	}
	input := base64.StdEncoding.EncodeToString([]byte(strings.Join(lines, "\n") + "\nhttps://example.invalid/nested"))
	nodes, err := a.t.parse(t.Context(), []byte(input), true)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]bool{}
	for _, n := range nodes {
		got[n.kind()] = true
		if n.Host != "127.0.0.1" || n.Port != "17711" {
			t.Fatalf("bad endpoint for %s", n.kind())
		}
		if n.kind() == "tuic" && n.tcp() {
			t.Fatal("TUIC is UDP")
		}
		plan := new(launchPlan)
		b, e := buildConfig(n, Config{}, 19000, false, nil, map[string]string{}, false, plan)
		plan.close()
		if e != nil {
			t.Fatal(n.kind(), e)
		}
		if n.kind() != "vless" && (!strings.Contains(string(b), `"protocol":"socks"`) || strings.Contains(string(b), "test123")) {
			t.Fatal("incorrect bridge")
		}
	}
	for _, kind := range strings.Fields("vless vmess shadowsocks trojan tuic hysteria2 hysteria socks http https anytls naive mieru wireguard") {
		if !got[kind] {
			t.Errorf("%s missing", kind)
		}
	}
	a.c.Profiles = []Profile{{Nodes: nodes}}
	payload, _ := json.Marshal(a.status())
	for _, secret := range []string{uuid, "test123", "17711", "QUFBQU", "user:pass", "example.invalid"} {
		if strings.Contains(string(payload), secret) {
			t.Fatal("credential or endpoint leaked")
		}
	}
}

func TestProtocolMacBridge(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("requires system interface monitor")
	}
	a := testApp(t)
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	stage := make(chan string, 10)
	defer func() {
		for len(stage) > 0 {
			t.Log(<-stage)
		}
	}()
	go func() {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		stage <- "HTTP fixture accepted TCP"
		defer c.Close()
		c.SetDeadline(time.Now().Add(5 * time.Second))
		r := bufio.NewReader(c)
		req, e := http.ReadRequest(r)
		if e != nil {
			stage <- "missing HTTP CONNECT"
			return
		}
		stage <- fmt.Sprintf("method=%s host=%s auth=%v", req.Method, req.Host, req.Header.Get("Proxy-Authorization") == "Basic dXNlcjpwYXNz")
		if req.Method != "CONNECT" || req.Host != "check.invalid:443" || req.Header.Get("Proxy-Authorization") != "Basic dXNlcjpwYXNz" {
			return
		}
		io.WriteString(c, "HTTP/1.1 200 Connection established\r\n\r\n")
		if _, e = http.ReadRequest(r); e != nil {
			return
		}
		io.WriteString(c, "HTTP/1.1 200 OK\r\nContent-Length: 7\r\nConnection: close\r\n\r\nfixture")
	}()
	a.c.Smart = false
	send(t, a, Action{Op: "add", Text: "http://user:pass@" + ln.Addr().String() + "#Fixture"})
	send(t, a, Action{Op: "start"})
	proxy, _ := url.Parse("socks5://" + proxyAddr)
	client := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy)}, Timeout: 6 * time.Second}
	r, err := client.Get("http://check.invalid:443/")
	if err != nil {
		t.Fatal(err)
	}
	defer r.Body.Close()
	b, _ := io.ReadAll(r.Body)
	if string(b) != "fixture" {
		t.Fatalf("mixed -> Xray -> Hiddify -> fixture failed (%d)", r.StatusCode)
	}
}

// Verify Xray's current flat SOCKS outbound independently of the Hiddify runtime.
func TestProtocolBridgeConfig(t *testing.T) {
	a := testApp(t)
	nodes, err := a.t.parse(t.Context(), []byte("socks://user:pass@127.0.0.1:12345#Test"), false)
	if err != nil {
		t.Fatal(err)
	}
	plan := new(launchPlan)
	defer plan.close()
	payload, err := buildConfig(nodes[0], Config{Smart: true}, 18888, false, nil, map[string]string{}, false, plan)
	if err != nil {
		t.Fatal(err)
	}
	cmd := exec.Command(a.t.Engine, "run", "-test", "-format", "json", "-c", "stdin:")
	cmd.Dir = a.t.Assets
	cmd.Stdin = bytes.NewReader(payload)
	if cmd.Run() != nil {
		t.Fatal("invalid bridge settings")
	}
}
