//go:build darwin || linux

package main

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"
)

// Only run after an explicit menu action, never on startup or in background.
// Nothing from a subscription can change the request target or headers.
const checkURL = "https://www.apple.com/library/test/success.html"

// Keep fixed classifications only. Xray diagnostics may contain credentials,
// IPs, TLS names and request paths. Do not forward raw text to any other log.
type problemClass struct {
	pending []byte
	code    string
	drop    bool
}

func (p *problemClass) Write(data []byte) (int, error) {
	size := len(data)
	for len(data) > 0 {
		line, tail, ok := bytes.Cut(data, []byte{'\n'})
		if len(line)+len(p.pending) > 8192 {
			p.drop = true
		}
		if !p.drop {
			p.pending = append(p.pending, line...)
		}
		if !ok {
			break
		}
		if !p.drop {
			s := strings.ToLower(string(p.pending))
			switch {
			case strings.Contains(s, "x509:") || strings.Contains(s, "certificate verification failed"):
				p.code = "D4  节点证书校验失败，请检查设备时间、证书和 TLS 服务器名称（SNI）。"
			case strings.Contains(s, "bad handshake") || strings.Contains(s, "unexpected http response status"):
				p.code = "D5  传输握手失败，请核对 WS Host、路径及服务端响应。"
			case strings.Contains(s, "reality:") && strings.Contains(s, "invalid"):
				p.code = "D6  REALITY 校验失败，请核对服务器名称、公钥和短 ID。"
			case strings.Contains(s, "no such host"):
				p.code = "D2  无法解析节点域名，请检查本机 DNS 或更新订阅。"
			case strings.Contains(s, "connection refused") && p.code == "":
				p.code = "D3  节点拒绝连接，请检查端口或更换节点。"
			}
		}
		clear(p.pending)
		p.pending = p.pending[:0]
		p.drop = false
		data = tail
	}
	return size, nil
}

func transportName(n Node) string {
	if n.kind() != "vless" {
		return strings.ToUpper(n.kind())
	}
	var ob struct {
		StreamSettings struct{ Network, Security string }
	}
	if json.Unmarshal(n.Raw, &ob) != nil {
		return "VLESS"
	}
	x := ob.StreamSettings
	label := map[string]string{"raw": "TCP", "tcp": "TCP", "ws": "WebSocket", "grpc": "gRPC", "xhttp": "XHTTP", "httpupgrade": "HTTPUpgrade"}[x.Network]
	if label == "" {
		label = "VLESS"
	}
	if x.Security == "tls" || x.Security == "reality" {
		label += " + " + strings.ToUpper(x.Security)
	}
	return label
}

func checkNode(parent context.Context, t Tools, n Node, endpoint string, trust *tls.Config) (string, error) {
	ctx, cancel := context.WithTimeout(parent, 15*time.Second)
	defer cancel()
	if n.tcp() {
		dialer := net.Dialer{Timeout: 4 * time.Second}
		conn, err := dialer.DialContext(ctx, "tcp", net.JoinHostPort(n.Host, n.Port))
		if err != nil {
			var dns *net.DNSError
			if errors.As(err, &dns) {
				return "", errors.New("D2  节点域名解析失败，请检查 DNS 或更新订阅。")
			}
			return "", errors.New("D3  无法连到节点端口，请检查当前网络、端口或更换节点。")
		}
		conn.Close()
	}
	// This server deliberately never uses the normal port, user rules, logs
	// or system settings. Its only outbound is the selected node.
	var log problemClass
	c := Config{Profiles: []Profile{{ID: "probe", Nodes: []Node{n}}}, Source: "probe", Tag: n.Name}
	a := App{t: t}
	e, err := a.startOn(c, "127.0.0.1:0", &log, false)
	if err != nil {
		return "", errors.New("D1  本机核心无法加载此节点，请更新订阅并核对传输类型。")
	}
	proxy := &url.URL{Scheme: "http", Host: e.front.Addr().String()}
	tr := &http.Transport{Proxy: http.ProxyURL(proxy), TLSClientConfig: trust, DisableKeepAlives: true, DisableCompression: true, MaxResponseHeaderBytes: 32 << 10}
	start := time.Now()
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err == nil && req.URL.Scheme == "https" {
		req.Header.Set("User-Agent", "Linkrocket-Connectivity")
		var resp *http.Response
		// RoundTrip does not follow redirects, read cookies, or use system proxies.
		resp, err = tr.RoundTrip(req)
		if resp != nil {
			resp.Body.Close()
		}
		if err == nil && (resp == nil || resp.TLS == nil || len(resp.TLS.VerifiedChains) == 0) {
			err = errors.New("TLS")
		}
		if err == nil {
			e.stop()
			clear(log.pending)
			return fmt.Sprintf("D0  节点已完成 HTTPS 请求（HTTP %d，%d ms）。仅证明此节点能访问测试站。若其他站点失败，请排查目标网站或分流规则。", resp.StatusCode, time.Since(start).Milliseconds()), nil
		}
	}
	tr.CloseIdleConnections()
	e.stop() // wait for both command output streams before reading a code
	clear(log.pending)
	if log.code != "" {
		return "", errors.New(log.code)
	}
	var cert *tls.CertificateVerificationError
	if errors.As(err, &cert) {
		return "", errors.New("D7  测试网站的证书不可信，请检查系统时间和当前网络。")
	}
	if errors.Is(err, context.DeadlineExceeded) {
		return "", errors.New("D8  节点端口可达，代理 HTTPS 请求超时。请更换节点对比，测试站本身也可能不可达。")
	}
	return "", errors.New("D9  未收到有效 HTTPS 响应。请核对协议与认证参数、订阅有效期，或更换节点对比。")
}

// This is only called from the user-confirmed menu diagnostic. An incompatible
// WebSocket early-data upgrade can look exactly like a generic D9 failure.
func probeTransport(ctx context.Context, t Tools, n Node, endpoint string, trust *tls.Config) (string, bool, error) {
	notice, err := checkNode(ctx, t, n, endpoint, trust)
	if err == nil || n.StandardWS || ctx.Err() != nil {
		return notice, false, err
	}
	code, _, _ := strings.Cut(err.Error(), " ")
	if code != "D5" && code != "D8" && code != "D9" {
		return "", false, err
	}
	var ob struct{ StreamSettings object }
	if json.Unmarshal(n.Raw, &ob) != nil || !stripEarlyData(ob.StreamSettings) {
		return "", false, err
	}
	n.StandardWS = true
	second, failure := checkNode(ctx, t, n, endpoint, trust)
	if failure != nil {
		return "", false, fmt.Errorf("%w 普通 WebSocket 握手也未通过，原配置已保留。", err)
	}
	return second, true, nil
}

// The caller holds App.mu and checks the source, tag and original outbound
// again after both probes. Never restart the active connection from a test.
func (a *App) rememberStandardWS() error {
	next := a.c.clone()
	node := next.current()
	if node == nil {
		return invalid
	}
	node.StandardWS = true
	if err := next.persist(a.t.Dir); err != nil {
		return errors.New("普通握手已通过，但偏好保存失败，请检查本地存储。")
	}
	a.c = next
	return nil
}
