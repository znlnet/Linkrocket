package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
)

// Accept node share links, never an arbitrary sing-box/Xray configuration.
// Hiddify runs in a private import directory, with no arguments containing
// secrets. The subscription cannot supply DNS, listeners or routing rules.
var shareTypes = map[string]string{
	"vless": "vless", "vmess": "vmess", "ss": "shadowsocks", "trojan": "trojan",
	"socks": "socks", "socks5": "socks", "http": "http", "https": "http",
	"hy": "hysteria", "hysteria": "hysteria", "hysteria2": "hysteria2", "hy2": "hysteria2",
	"tuic": "tuic", "ssh": "ssh", "anytls": "anytls", "naive+https": "naive", "naive+quic": "naive",
	"wg": "wireguard", "wireguard": "wireguard", "awg": "wireguard", "mieru": "mieru",
	"tor": "tor", "psiphon": "psiphon",
}

func schemeOf(line string) string {
	scheme, _, ok := strings.Cut(line, "://")
	if !ok {
		return ""
	}
	return strings.ToLower(scheme)
}
func subscriptionURL(text string) bool {
	if strings.ContainsAny(text, "\n\r") || schemeOf(text) != "https" {
		return false
	}
	u, err := url.Parse(text)
	return err == nil && u.User == nil
}

func shareLine(line string) string {
	scheme := schemeOf(line)
	if len(line) > 65536 || shareTypes[scheme] == "" || strings.ContainsAny(line, "\x00\r\n") {
		return ""
	}
	body := strings.TrimSpace(line[len(scheme)+3:])
	if body == "" {
		return ""
	}
	if scheme == "socks5" || scheme == "hy" {
		scheme = shareTypes[scheme]
	}
	line = scheme + "://" + body
	switch scheme {
	case "vmess":
		if !strings.Contains(body, "@") {
			encoded, _, _ := strings.Cut(body, "#")
			if decoded, ok := decodeText(encoded); !ok || (!json.Valid([]byte(decoded)) && !strings.Contains(decoded, "@")) {
				return ""
			}
		}
	case "http", "https":
		// Do not interpret links to web pages or nested subscriptions as proxies.
		u, err := url.Parse(line)
		if err != nil || u.User == nil || u.Port() == "" || u.Hostname() == "" || u.Path != "" || u.RawQuery != "" {
			return ""
		}
	case "vless":
		head, fragment, hasTag := strings.Cut(line, "#")
		if hasTag {
			if _, err := url.PathUnescape(fragment); err != nil {
				line = head + "#" + url.PathEscape(fragment)
			}
		}
		u, err := url.Parse(line)
		if err != nil || u.User == nil || u.User.Username() == "" || u.Hostname() == "" {
			return ""
		}
		port, _ := strconv.Atoi(u.Port())
		if port < 1 || port > 65535 {
			return ""
		}
		return normalizeTLSName(line, u)
	}
	return line
}

func (n Node) kind() string {
	if n.Protocol == "" {
		return "vless"
	} // existing profiles
	return n.Protocol
}
func (n Node) tcp() bool {
	switch n.kind() {
	case "hysteria", "hysteria2", "tuic", "wireguard", "awg", "tor", "psiphon", "naive+quic":
		return false
	}
	return n.Host != "" && n.Port != ""
}

func (t Tools) parseBatch(ctx context.Context, dir string, lines []string, xray bool) ([]Node, error) {
	if len(lines) == 0 {
		return nil, nil
	}
	if os.WriteFile(filepath.Join(dir, "nodes.txt"), []byte(strings.Join(lines, "\n")), 0600) != nil {
		return nil, invalid
	}
	result := filepath.Join(dir, "outbounds.json")
	if os.WriteFile(result, nil, 0600) != nil {
		return nil, invalid
	}
	args := []string{"parse", "--output", "outbounds.json", "nodes.txt"}
	if xray {
		args = append(args, "--xray")
	}
	cmd := exec.CommandContext(ctx, t.Parser, args...)
	cmd.Dir = dir
	prepare(cmd)
	if cmd.Run() != nil {
		return nil, errors.New("Hiddify 解析失败，请检查链接和组件")
	}
	data, err := os.ReadFile(result)
	var doc struct{ Outbounds, Endpoints []json.RawMessage }
	if err != nil || json.Unmarshal(data, &doc) != nil {
		return nil, invalid
	}
	var nodes []Node
	for _, b := range append(doc.Outbounds, doc.Endpoints...) {
		var ob struct {
			Protocol, Type, Tag, Server, UUID, Password, Username, PrivateKey string
			Port                                                              int `json:"server_port"`
			Settings                                                          struct {
				Address, ID string
				Port        int
			}
			Peers []struct {
				Address string
				Port    int
			}
			PortBindings []struct {
				Port     int
				Protocol string
			}
			TLS  struct{ Enabled bool }
			Quic bool
		}
		if json.Unmarshal(b, &ob) != nil {
			continue
		}
		kind, host, port := ob.Type, ob.Server, ob.Port
		if xray {
			if ob.Protocol != "vless" || ob.Settings.ID == "" {
				continue
			}
			kind, host, port = "vless", ob.Settings.Address, ob.Settings.Port
		} else {
			if i := strings.LastIndex(ob.Tag, " § "); i >= 0 {
				if idx, e := strconv.Atoi(ob.Tag[i+len(" § "):]); e == nil {
					ob.Tag = ob.Tag[:i]
					if idx >= 0 && idx < len(lines) && schemeOf(lines[idx]) == "awg" && kind == "wireguard" {
						kind = "awg"
					}
				}
			}
			switch kind {
			case "wireguard", "awg":
				if len(ob.Peers) != 1 {
					continue
				}
				host, port = ob.Peers[0].Address, ob.Peers[0].Port
			case "mieru":
				if len(ob.PortBindings) == 0 {
					continue
				}
				port = ob.PortBindings[0].Port
			case "naive":
				if ob.Quic {
					kind = "naive+quic"
				}
			case "http":
				if ob.TLS.Enabled {
					kind = "https"
				}
			case "shadowsocks", "vmess", "trojan", "tuic", "hysteria", "hysteria2", "socks", "ssh", "anytls", "tor", "psiphon":
			default:
				continue
			}
		}
		if kind != "tor" && kind != "psiphon" && (host == "" || port < 1 || port > 65535 || strings.ContainsAny(host, "/\\@ \t\n\r\x00")) {
			continue
		}
		host = strings.TrimSuffix(strings.TrimPrefix(host, "["), "]")
		if strings.Contains(host, ":") && net.ParseIP(host) == nil {
			continue
		}
		label := displayName(ob.Tag, host)
		for _, secret := range []string{ob.Settings.ID, ob.UUID, ob.Password, ob.Username, ob.PrivateKey} {
			if secret != "" && strings.Contains(label, secret) {
				label = ""
			}
		}
		if label == "" {
			label = strings.ToUpper(kind)
		}
		nodes = append(nodes, Node{Name: label, Protocol: kind, Host: host, Port: strconv.Itoa(port), Raw: b})
	}
	if len(nodes) == 0 || len(nodes) > maxNodes {
		return nil, invalid
	}
	return nodes, nil
}

func (t Tools) parseNodes(ctx context.Context, dir string, raw []byte, remote bool) ([]Node, error) {
	var classic, other []string
	for line := range strings.SplitSeq(string(raw), "\n") {
		if schemeOf(line) == "vless" {
			classic = append(classic, line)
		} else {
			other = append(other, line)
		}
	}
	nodes, err := t.parseBatch(ctx, dir, classic, true)
	if err != nil && !remote {
		return nil, err
	}
	more, err := t.parseBatch(ctx, dir, other, false)
	if err != nil && !remote {
		return nil, err
	}
	nodes = append(nodes, more...)
	if len(nodes) == 0 || len(nodes) > maxNodes {
		return nil, invalid
	}
	if !remote && len(nodes) != len(classic)+len(other) {
		return nil, errors.New("部分节点未能解析，请检查链接或分别导入")
	}
	used := map[string]bool{}
	for i, n := range nodes {
		label := n.Name
		for j := 2; used[label]; j++ {
			label = fmt.Sprintf("%s · %d", n.Name, j)
		}
		nodes[i].Name = label
		used[label] = true
	}
	return nodes, nil
}
