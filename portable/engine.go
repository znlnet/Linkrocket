package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os"
	"os/exec"
	"sync"
	"sync/atomic"
	"time"
)

const proxyAddr = "127.0.0.1:17890"

func engineConfig(n Node, smart bool, port int) ([]byte, error) {
	var ob object
	if json.Unmarshal(n.Raw, &ob) != nil || ob["protocol"] != "vless" {
		return nil, invalid
	}
	ob["tag"] = "selected"
	rules := []object{{"type": "field", "ip": []string{"geoip:private"}, "outboundTag": "direct"}}
	strategy := "AsIs"
	if smart {
		strategy = "IPIfNonMatch"
		rules = append(rules, object{"type": "field", "domain": []string{"geosite:cn"}, "outboundTag": "direct"}, object{"type": "field", "ip": []string{"geoip:cn"}, "outboundTag": "direct"})
	}
	return json.Marshal(object{
		"log":       object{"loglevel": "none", "access": "none", "error": "none"},
		"inbounds":  []object{{"protocol": "mixed", "listen": "127.0.0.1", "port": port, "settings": object{"udp": false}}},
		"outbounds": []object{ob, {"tag": "direct", "protocol": "freedom"}},
		"routing":   object{"domainStrategy": strategy, "rules": rules},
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

func (t Tools) start(n Node, smart bool) (*Engine, error) {
	front, e := net.Listen("tcp4", proxyAddr)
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
	b, e := engineConfig(n, smart, addr.Port)
	if e != nil {
		return nil, e
	}
	cmd := exec.Command(t.Engine, "run", "-format", "json", "-c", "stdin:")
	cmd.Stdin = bytes.NewReader(b)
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
