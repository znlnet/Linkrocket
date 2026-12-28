package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"io"
	"net"
	"os/exec"
	"strconv"
	"time"
)

// One on-demand Hiddify process handles all non-VLESS routes, including
// policy-group selections. Only freshly generated local credentials are
// visible to Xray. No default direct fallback, remote rules or public API.
type launchPlan struct {
	appPort                               int
	inbounds, outbounds, endpoints, rules []object
	sockets                               []net.Listener
}

func (p *launchPlan) close() {
	for _, l := range p.sockets {
		l.Close()
	}
	p.sockets = nil
}

func (p *launchPlan) outbound(n Node, tag string) (object, error) {
	var ob object
	if json.Unmarshal(n.Raw, &ob) != nil || ob == nil {
		return nil, invalid
	}
	if n.kind() == "vless" {
		if ob["protocol"] != "vless" {
			return nil, invalid
		}
		webSocketTLS(ob, n.StandardWS)
		ob["tag"] = tag
		return ob, nil
	}
	if p == nil {
		return nil, invalid
	}
	switch ob["type"] {
	case "vmess", "shadowsocks", "trojan", "http", "socks", "hysteria", "hysteria2", "anytls", "ssh", "tuic", "wireguard", "naive", "mieru", "tor", "psiphon":
	default:
		return nil, invalid
	}
	for _, key := range []string{"detour", "private_key_path", "certificate_path", "executable_path", "data_directory", "bind_interface", "routing_mark"} {
		if _, ok := ob[key]; ok {
			return nil, invalid
		}
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return nil, errors.New("无法分配本机协议端口")
	}
	p.sockets = append(p.sockets, l)
	port := l.Addr().(*net.TCPAddr).Port
	user, pass := id(), id()
	entry := "in-" + tag
	p.inbounds = append(p.inbounds, object{
		"type": "socks", "tag": entry, "listen": "127.0.0.1", "listen_port": port,
		"users": []object{{"username": user, "password": pass}},
	})
	ob["tag"] = tag
	if ob["type"] == "wireguard" {
		p.endpoints = append(p.endpoints, ob)
	} else {
		p.outbounds = append(p.outbounds, ob)
	}
	p.rules = append(p.rules, object{"inbound": []string{entry}, "action": "route", "outbound": tag})
	return object{"protocol": "socks", "tag": tag, "settings": object{"servers": []object{{
		"address": "127.0.0.1", "port": port, "users": []object{{"user": user, "pass": pass}},
	}}}}, nil
}

func (p *launchPlan) config() ([]byte, error) {
	return json.Marshal(object{
		"log":      object{"disabled": true},
		"inbounds": p.inbounds, "outbounds": p.outbounds, "endpoints": p.endpoints,
		"route": object{"rules": p.rules, "final": p.rules[0]["outbound"]},
	})
}

type bridge struct {
	cmd  *exec.Cmd
	done chan struct{}
}

func (b *bridge) stop() {
	if b == nil {
		return
	}
	b.cmd.Process.Kill()
	<-b.done
}

func (p *launchPlan) start(t Tools) (*bridge, error) {
	if len(p.inbounds) == 0 {
		return nil, nil
	}
	data, err := p.config()
	if err != nil {
		return nil, invalid
	}
	cmd := exec.Command(t.Parser, "srun", "-c", "stdin")
	cmd.Dir = t.Dir
	cmd.Stdin = bytes.NewReader(data)
	prepare(cmd)
	p.close()
	failed := errors.New("Hiddify 核心无法启动此协议，请检查节点参数或更新订阅")
	if cmd.Start() != nil {
		return nil, failed
	}
	release, err := watchChild(cmd)
	if err != nil {
		cmd.Process.Kill()
		cmd.Wait()
		return nil, failed
	}
	b := &bridge{cmd, make(chan struct{})}
	go func() { cmd.Wait(); release(); close(b.done) }()
	// Verify SOCKS authentication is required before exposing the main inlet.
	addr := "127.0.0.1:" + strconv.Itoa(p.inbounds[0]["listen_port"].(int))
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		select {
		case <-b.done:
			return nil, failed
		case <-time.After(40 * time.Millisecond):
		}
		c, err := net.DialTimeout("tcp4", addr, 100*time.Millisecond)
		if err != nil {
			continue
		}
		c.SetDeadline(time.Now().Add(time.Second))
		_, err = c.Write([]byte{5, 1, 2})
		var resp [2]byte
		if err == nil {
			_, err = io.ReadFull(c, resp[:])
		}
		c.Close()
		if err == nil && resp == [2]byte{5, 2} {
			return b, nil
		}
	}
	b.stop()
	return nil, failed
}
