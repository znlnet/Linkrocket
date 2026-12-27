package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

const proxyAddr = "127.0.0.1:17890"

// Xray uses a classic HTTP/1.1 Upgrade for WebSocket. Offering h2 on
// this connection lets a CDN select HTTP/2 before receiving that Upgrade.
// Only change the disposable runtime copy, including policy-group outbounds.
func webSocketTLS(outbound object, standard bool) {
	stream, _ := outbound["streamSettings"].(object)
	if stream["network"] != "ws" || stream["security"] != "tls" {
		return
	}
	tls, _ := stream["tlsSettings"].(object)
	if tls == nil {
		tls = object{}
		stream["tlsSettings"] = tls
	}
	tls["alpn"] = []string{"http/1.1"}
	if standard {
		stripEarlyData(stream)
	}
}

// Strip only the Xray early-data option. Do not re-encode paths or signed
// query parameters, change the destination, or enable a direct outbound.
func stripEarlyData(stream object) bool {
	if stream["network"] != "ws" || stream["security"] != "tls" {
		return false
	}
	ws, _ := stream["wsSettings"].(object)
	path, _ := ws["path"].(string)
	base, query, ok := strings.Cut(path, "?")
	if !ok {
		return false
	}
	parts := strings.Split(query, "&")
	found := -1
	for i, field := range parts {
		key, value, hasValue := strings.Cut(field, "=")
		if key != "ed" {
			continue
		}
		size, err := strconv.ParseUint(value, 10, 32)
		if found >= 0 || !hasValue || err != nil || size == 0 {
			return false
		}
		found = i
	}
	if found < 0 {
		return false
	}
	parts = append(parts[:found], parts[found+1:]...)
	if len(parts) > 0 {
		base += "?" + strings.Join(parts, "&")
	}
	ws["path"] = base
	return true
}

func engineConfig(n Node, c Config, port int, capture bool, book *preset, labels map[string]string) ([]byte, error) {
	return buildConfig(n, c, port, capture, book, labels, false)
}
func buildConfig(n Node, c Config, port int, capture bool, book *preset, labels map[string]string, diagnostic bool) ([]byte, error) {
	var ob object
	if json.Unmarshal(n.Raw, &ob) != nil || ob["protocol"] != "vless" {
		return nil, invalid
	}
	webSocketTLS(ob, n.StandardWS)
	ob["tag"] = "selected"
	choices := map[string]string{}
	outbounds := []object{ob, {"tag": "direct", "protocol": "freedom"}}
	if c.Smart && book != nil {
		if err := c.Policy.validate(book); err != nil {
			return nil, err
		}
		prof := book.Profiles[c.Policy.profile()]
		// Xray sends unmatched requests to its first outbound after IPIfNonMatch.
		if prof.Final == "direct" {
			outbounds[0], outbounds[1] = outbounds[1], outbounds[0]
		}
		for _, r := range prof.Rules {
			if r.Dest == "reject" {
				outbounds = append(outbounds, object{"tag": "reject", "protocol": "blackhole"})
				break
			}
		}
		if c.Policy.profile() == "lazy_group" {
			for group, def := range book.Groups {
				dest := c.Policy.Groups[group]
				if dest == "" {
					dest = def
				}
				if dest == "direct" || dest == "proxy" {
					choices[group] = dest
					continue
				}
				choices[group] = "proxy"
				node := groupNode(c, dest)
				if node == nil {
					continue
				}
				var extra object
				if json.Unmarshal(node.Raw, &extra) != nil || extra["protocol"] != "vless" {
					return nil, invalid
				}
				tag := fmt.Sprintf("group%d", len(outbounds))
				webSocketTLS(extra, node.StandardWS)
				extra["tag"] = tag
				choices[group] = tag
				labels[tag] = displayName(node.Name, node.Host)
				outbounds = append(outbounds, extra)
			}
		}
	}
	route, err := routing(c.Smart, c.Policy, book, choices)
	if err != nil {
		return nil, err
	}
	log := object{"loglevel": "none", "error": "none", "access": "none"}
	if capture {
		log = object{"loglevel": "warning", "access": "", "error": "none", "dnsLog": false}
	}
	if diagnostic {
		// Dedicated loopback instance. A test must never pass through a direct
		// rule (including private DNS answers), a policy group, or another node.
		outbounds = []object{ob}
		route = object{"domainStrategy": "AsIs", "rules": []object{}}
		log = object{"loglevel": "info", "access": "none", "error": "", "dnsLog": false}
	}
	return json.Marshal(object{
		"log":       log,
		"inbounds":  []object{{"tag": "client", "protocol": "mixed", "listen": "127.0.0.1", "port": port, "settings": object{"udp": false}}},
		"outbounds": outbounds,
		"routing":   route,
	})
}

type flow struct {
	net.Conn
	count *atomic.Int64
}

func (f flow) Write(b []byte) (int, error) {
	n, e := f.Conn.Write(b)
	f.count.Add(int64(n))
	return n, e
}

type Engine struct {
	process  *exec.Cmd
	done     chan struct{}
	front    net.Listener
	backend  string
	active   sync.Map
	up, down atomic.Int64
	start    time.Time
}

func (a *App) startEngine(c Config) (*Engine, error) {
	return a.startOn(c, proxyAddr, nil, false)
}

func (a *App) startOn(c Config, bind string, diagnostics io.Writer, directOnly bool) (*Engine, error) {
	t := a.t
	node := c.current()
	if node == nil {
		return nil, invalid
	}
	n := *node
	front, e := net.Listen("tcp4", bind)
	if e != nil {
		return nil, errors.New("本机 17890 端口已被占用，请关闭其他代理实例")
	}
	failed := true
	defer func() {
		if failed {
			front.Close()
		}
	}()
	inner, e := net.Listen("tcp4", "127.0.0.1:0")
	if e != nil {
		return nil, errors.New("无法分配本机端口")
	}
	addr := inner.Addr().(*net.TCPAddr)
	inner.Close()
	labels := map[string]string{"selected": displayName(n.Name, n.Host)}
	var b []byte
	if directOnly {
		// Explicit session hold uses no subscription, no node and no access logs.
		b, e = json.Marshal(object{
			"log":       object{"loglevel": "none", "access": "none", "error": "none"},
			"inbounds":  []object{{"protocol": "mixed", "listen": "127.0.0.1", "port": addr.Port, "settings": object{"udp": false}}},
			"outbounds": []object{{"protocol": "freedom", "tag": "direct"}},
		})
	} else {
		b, e = buildConfig(n, c, addr.Port, a.recording, a.book, labels, diagnostics != nil)
	}
	if e != nil {
		return nil, e
	}
	cmd := exec.Command(t.Engine, "run", "-format", "json", "-c", "stdin:")
	cmd.Stdin = bytes.NewReader(b)
	if diagnostics != nil {
		cmd.Stdout = diagnostics
		cmd.Stderr = diagnostics
	} else if a.recording && !directOnly {
		cmd.Stdout = &accessWriter{activity: &a.activity, labels: labels}
	}
	cmd.Dir = t.Assets
	cmd.Env = append(os.Environ(), "XRAY_LOCATION_ASSET="+t.Assets)
	prepare(cmd)
	if e = cmd.Start(); e != nil {
		return nil, errors.New("不能启动 Xray，请检查程序文件是否齐全")
	}
	release, guardErr := watchChild(cmd)
	if guardErr != nil {
		cmd.Process.Kill()
		cmd.Wait()
		return nil, errors.New("无法托管代理进程，已关闭本机代理")
	}
	eng := &Engine{process: cmd, front: front, backend: addr.String(), done: make(chan struct{}), start: time.Now()}
	go func() { cmd.Wait(); release(); front.Close(); eng.closeClients(); close(eng.done) }()
	for i := 0; i < 120; i++ {
		select {
		case <-eng.done:
			return nil, errors.New("核心拒绝了配置，请检查节点参数和规则文件")
		case <-time.After(50 * time.Millisecond):
		}
		c, err := net.DialTimeout("tcp4", eng.backend, 100*time.Millisecond)
		if err == nil {
			c.SetDeadline(time.Now().Add(time.Second))
			_, err = c.Write([]byte{5, 1, 0})
			var buf [2]byte
			if err == nil {
				_, err = io.ReadFull(c, buf[:])
			}
			c.Close()
			if err == nil && buf == [2]byte{5, 0} {
				failed = false
				go eng.serve()
				return eng, nil
			}
		}
	}
	eng.stop()
	return nil, errors.New("本地代理未能就绪")
}
func (e *Engine) closeClients() {
	e.active.Range(func(k, v any) bool { k.(net.Conn).Close(); return true })
}
func (e *Engine) serve() {
	for {
		c, err := e.front.Accept()
		if err != nil {
			return
		}
		e.active.Store(c, true)
		go func() {
			defer e.active.Delete(c)
			defer c.Close()
			select {
			case <-e.done:
				return
			default:
			}
			target, err := net.DialTimeout("tcp4", e.backend, 2*time.Second)
			if err != nil {
				return
			}
			defer target.Close()
			go func() { io.Copy(flow{target, &e.up}, c); target.(*net.TCPConn).CloseWrite() }()
			io.Copy(flow{c, &e.down}, target)
		}()
	}
}
func (e *Engine) stop() {
	if e == nil {
		return
	}
	e.front.Close()
	e.closeClients()
	select {
	case <-e.done:
		return
	default:
	}
	e.process.Process.Kill()
	<-e.done
}
func latency(ctx context.Context, n Node) int {
	at := time.Now()
	d := net.Dialer{Timeout: 2500 * time.Millisecond}
	conn, err := d.DialContext(ctx, "tcp", net.JoinHostPort(n.Host, n.Port))
	if err != nil {
		return 65000
	}
	conn.Close()
	return max(1, int(time.Since(at).Milliseconds()))
}
func pingProfile(c *Config) {
	ctx, cancel := context.WithTimeout(context.Background(), 9*time.Second)
	defer cancel()
	for i, p := range c.Profiles {
		if p.ID != c.Source {
			continue
		}
		tokens := make(chan struct{}, 8)
		var wg sync.WaitGroup
		for j := range p.Nodes {
			tokens <- struct{}{}
			wg.Add(1)
			go func(n *Node) { defer wg.Done(); defer func() { <-tokens }(); n.MS = latency(ctx, *n) }(&c.Profiles[i].Nodes[j])
		}
		wg.Wait()
	}
}
