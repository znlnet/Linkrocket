package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"slices"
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
	return buildConfig(n, c, port, capture, book, labels, false, 0)
}
func buildConfig(n Node, c Config, port int, capture bool, book *preset, labels map[string]string, diagnostic bool, appPort int) ([]byte, error) {
	ob, err := n.outbound("selected")
	if err != nil {
		return nil, err
	}
	choices := map[string]string{}
	outbounds := []object{ob, {"tag": "direct", "protocol": "freedom"}}
	if c.Smart && book != nil {
		if err := c.Policy.validate(book); err != nil {
			return nil, err
		}
		prof := book.Profiles[c.Policy.profile()]
		// Xray sends unmatched requests to its first outbound.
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
				tag := fmt.Sprintf("group%d", len(outbounds))
				extra, err := node.outbound(tag)
				if err != nil {
					return nil, err
				}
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
	inbound := func(tag string, p int) object {
		// SOCKS5 UDP ASSOCIATE returns this inlet's relay address. Keep both
		// the control connection and the advertised UDP relay on loopback.
		return object{"tag": tag, "protocol": "mixed", "listen": "127.0.0.1", "port": p,
			"settings": object{"udp": c.UDP && !diagnostic, "ip": "127.0.0.1"}}
	}
	inbounds := []object{inbound("client", port)}
	if !diagnostic && c.Smart && appPort > 0 {
		inbounds = append(inbounds, inbound("application", appPort))
		prioritizeApplications(route)
	}
	if !diagnostic && c.Smart && c.Policy.Enhanced {
		if err := enhanceRouting(route, book); err != nil {
			return nil, err
		}
	}
	if !diagnostic && c.DisableTCP {
		// UDP still needs a TCP control socket. Deny TCP payloads before
		// application, LAN, custom and default routes can select an outbound.
		outbounds = append(outbounds, object{"tag": "tcp-off", "protocol": "blackhole"})
		route["rules"] = slices.Insert(route["rules"].([]object), 0, object{
			"type": "field", "network": "tcp", "outboundTag": "tcp-off",
		})
	}
	return json.Marshal(object{
		"log":       log,
		"inbounds":  inbounds,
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
	process    *exec.Cmd
	done       chan struct{}
	front      net.Listener
	backend    string
	appBackend string
	apps       *appMatcher
	active     sync.Map
	up, down   atomic.Int64
	start      time.Time
}

func (a *App) startEngine(c Config) (*Engine, error) {
	if c.DisableTCP && !c.UDP {
		return nil, errors.New("请先在设置中开启 TCP 或 UDP 代理")
	}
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
	var apps *appMatcher
	var appPort int
	var appBackend string
	if !directOnly && diagnostics == nil && c.Smart && len(c.Applications) > 0 && bind == proxyAddr {
		var roots []string
		for _, app := range applicationList() {
			if slices.Contains(c.Applications, app.ID) {
				roots = append(roots, app.root)
			}
		}
		if len(roots) > 0 {
			second, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				inner.Close()
				return nil, errors.New("无法分配应用分流端口")
			}
			appBackend = second.Addr().String()
			appPort = second.Addr().(*net.TCPAddr).Port
			apps = &appMatcher{roots: roots}
			second.Close()
		}
	}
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
		b, e = buildConfig(n, c, addr.Port, a.recording, a.book, labels, diagnostics != nil, appPort)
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
	eng := &Engine{apps: apps, appBackend: appBackend, process: cmd, front: front, backend: addr.String(), done: make(chan struct{}), start: time.Now()}
	go func() {
		cmd.Wait()
		release()
		front.Close()
		eng.closeClients()
		close(eng.done)
	}()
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
			target, err := net.DialTimeout("tcp4", e.applicationBackend(c), 2*time.Second)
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
