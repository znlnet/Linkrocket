package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"time"
	"unicode"
)

type object = map[string]any
type Node struct {
	Protocol   string `json:",omitempty"`
	Name       string
	Host       string
	Port       string
	Raw        json.RawMessage
	Star       bool
	MS         int  `json:"-"`
	StandardWS bool `json:",omitempty"`
}
type Profile struct {
	ID, Name, URL string
	Hours         int
	Updated       int64
	Nodes         []Node
}
type Config struct {
	// Missing fields in an existing profile retain the original TCP-only mode.
	DisableTCP         bool     `json:",omitempty"`
	UDP                bool     `json:",omitempty"`
	Applications       []string `json:",omitempty"`
	Policy             Policy
	Smart              bool
	Theme, Source, Tag string
	Profiles           []Profile
	LegacyRestored     bool `json:",omitempty"`
}
type Tools struct{ Dir, Parser, Engine, Assets string }

var invalid = errors.New("没有可用的 VLESS 节点，请检查内容")

func id() string {
	var b [24]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err)
	}
	return base64.RawURLEncoding.EncodeToString(b[:])
}
func (c Config) node(profile, tag string) *Node {
	for i := range c.Profiles {
		p := &c.Profiles[i]
		if p.ID != profile {
			continue
		}
		for j := range p.Nodes {
			if p.Nodes[j].Name == tag {
				return &p.Nodes[j]
			}
		}
	}
	return nil
}
func (c *Config) current() *Node { return c.node(c.Source, c.Tag) }
func (c *Config) selectFirst() {
	c.Source, c.Tag = "", ""
	for _, p := range c.Profiles {
		if len(p.Nodes) > 0 {
			c.Source, c.Tag = p.ID, p.Nodes[0].Name
			return
		}
	}
}
func (c Config) clone() Config {
	next := c
	next.Profiles = append([]Profile{}, c.Profiles...)
	for i, p := range next.Profiles {
		next.Profiles[i].Nodes = append([]Node{}, p.Nodes...)
	}
	return next
}
func (c Config) persist(dir string) error {
	data, err := json.Marshal(c)
	if err != nil {
		return err
	}
	data, err = protect(data)
	if err != nil {
		return err
	}
	f, err := os.CreateTemp(dir, "save-*")
	if err != nil {
		return err
	}
	defer os.Remove(f.Name())
	_, err = f.Write(data)
	if err == nil {
		err = f.Sync()
	}
	e := f.Close()
	if err == nil {
		err = e
	}
	if err != nil {
		return err
	}
	return os.Rename(f.Name(), filepath.Join(dir, "profiles.dat"))
}
func load(dir string) (Config, error) {
	c := Config{Smart: true, Theme: "system"}
	data, err := os.ReadFile(filepath.Join(dir, "profiles.dat"))
	if errors.Is(err, os.ErrNotExist) {
		return c, nil
	}
	if err != nil {
		return c, err
	}
	data, err = unprotect(data)
	if err != nil {
		return c, err
	}
	err = json.Unmarshal(data, &c)
	return c, err
}
func publicIP(ip net.IP) bool {
	return ip.IsGlobalUnicast() && !ip.IsPrivate() && !ip.IsLoopback() && !ip.IsLinkLocalUnicast() && !(ip.To4() != nil && ip.To4()[0] == 100 && ip.To4()[1]&192 == 64)
}
func publicDial(ctx context.Context, network, address string) (net.Conn, error) {
	host, port, err := net.SplitHostPort(address)
	if err != nil {
		return nil, err
	}
	ips, err := net.DefaultResolver.LookupIP(ctx, "ip", host)
	if err != nil {
		return nil, err
	}
	for _, ip := range ips {
		if !publicIP(ip) {
			continue
		}
		d := net.Dialer{Timeout: 5 * time.Second}
		conn, e := d.DialContext(ctx, network, net.JoinHostPort(ip.String(), port))
		if e == nil {
			return conn, nil
		}
	}
	return nil, errors.New("订阅主机不可访问")
}
func subscriptionRedirect(req *http.Request, via []*http.Request) error {
	// Go adds the full previous URL (including tokens) on HTTPS redirects.
	req.Header.Del("Referer")
	if len(via) > 4 || req.URL.Scheme != "https" || req.URL.Hostname() == "" || req.URL.User != nil {
		return invalid
	}
	return nil
}

func download(ctx context.Context, link string) ([]byte, error) {
	transport := &http.Transport{DialContext: publicDial, DisableKeepAlives: true}
	return downloadWith(ctx, link, transport)
}

func downloadWith(ctx context.Context, link string, transport http.RoundTripper) ([]byte, error) {
	u, err := url.Parse(link)
	if err != nil || u.Scheme != "https" || u.Hostname() == "" || u.User != nil {
		return nil, errors.New("请使用公网 HTTPS 订阅地址")
	}
	client := &http.Client{Transport: transport, Timeout: 18 * time.Second, CheckRedirect: subscriptionRedirect}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, link, nil)
	if err != nil {
		return nil, errors.New("订阅地址格式无效")
	}
	req.Header.Set("User-Agent", "Linkrocket/0.2 (VLESS)")
	res, err := client.Do(req)
	if err != nil {
		var dns *net.DNSError
		var netErr net.Error
		switch {
		case errors.As(err, &dns):
			return nil, errors.New("无法解析订阅域名，请检查网络或 DNS")
		case errors.As(err, &netErr) && netErr.Timeout():
			return nil, errors.New("订阅下载超时，请稍后重试")
		case errors.Is(err, invalid):
			return nil, errors.New("订阅重定向不安全或次数过多")
		default:
			return nil, errors.New("订阅下载失败，请检查网络、地址和 HTTPS 证书")
		}
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, fmt.Errorf("订阅下载失败（HTTP %d），请检查订阅有效期和访问权限", res.StatusCode)
	}
	b, err := io.ReadAll(io.LimitReader(res.Body, maxSize+1))
	if err != nil {
		return nil, errors.New("未能完整下载订阅，请重试")
	}
	if len(b) > maxSize {
		return nil, errors.New("订阅文件超过 2 MiB")
	}
	return b, nil
}

// When a WebSocket share link has a Host but no explicit SNI, use that
// virtual host for TLS even when the edge address is a DNS alias.
// Normalize only unambiguous TLS links before parsing. Never override sni,
// weaken certificate validation, or use an HTTP Host as a REALITY identity.
func normalizeTLSName(link string, u *url.URL) string {
	q, err := url.ParseQuery(u.RawQuery)
	if err != nil || q.Get("security") != "tls" || q.Has("sni") {
		return link
	}
	name := ""
	for key, values := range q {
		if strings.EqualFold(key, "sni") || strings.EqualFold(key, "serverName") {
			if len(values) != 1 || name != "" {
				return link
			}
			name = values[0]
			if name == "" {
				return link
			}
		}
	}
	if name == "" && q.Get("type") == "ws" && len(q["host"]) == 1 {
		name = q.Get("host")
		if host, port, err := net.SplitHostPort(name); err == nil {
			n, e := strconv.Atoi(port)
			if e != nil || n < 1 || n > 65535 {
				return link
			}
			name = host
		}
	}
	name = strings.ToLower(strings.TrimSuffix(name, "."))
	if !strings.Contains(name, ".") || !domainName(name) || strings.Trim(name, "0123456789.") == "" {
		return link
	}
	// Preserve escaped WebSocket paths, ordering, and the original fragment.
	head, fragment, tag := strings.Cut(link, "#")
	head += "&sni=" + url.QueryEscape(name)
	if tag {
		return head + "#" + fragment
	}
	return head
}
func links(data []byte, remote bool) ([]byte, error) {
	s := trimText(string(data))
	if remote {
		var err error
		s, err = subscriptionText(data)
		if err != nil {
			return nil, err
		}
	}
	scanner := bufio.NewScanner(strings.NewReader(s))
	scanner.Buffer(make([]byte, 4096), maxSize+1)
	var lines []string
	for scanner.Scan() {
		l := trimText(scanner.Text())
		if l == "" {
			continue
		}
		if remote && !strings.Contains(l, "://") {
			if raw, ok := decodeText(l); ok && strings.HasPrefix(strings.ToLower(raw), "vless://") {
				l = raw
			}
		}
		if len(l) > 65536 || !supportedLink(l) || strings.ContainsAny(l, "\x00\r\n") {
			if remote {
				continue
			}
			return nil, invalid
		}
		head, fragment, hasTag := strings.Cut(l, "#")
		l = "vless://" + strings.TrimSpace(head[len("vless://"):])
		if hasTag {
			if _, err := url.PathUnescape(fragment); err != nil {
				fragment = url.PathEscape(fragment)
			}
			l += "#" + fragment
		}
		u, e := url.Parse(l)
		if e != nil || u.Scheme != "vless" || u.User == nil || u.User.Username() == "" || u.Hostname() == "" || u.Port() == "" {
			if remote {
				continue
			}
			return nil, invalid
		}
		port, _ := strconv.Atoi(u.Port())
		if port < 1 || port > 65535 {
			if remote {
				continue
			}
			return nil, invalid
		}
		if len(lines) >= maxNodes {
			return nil, errors.New("单次最多支持 512 个节点")
		}
		lines = append(lines, normalizeTLSName(l, u))
	}
	if scanner.Err() != nil || len(lines) == 0 {
		return nil, invalid
	}
	return []byte(strings.Join(lines, "\n")), nil
}
func clean(s string) string {
	s = strings.Map(func(r rune) rune {
		// Preserve joiners and subdivision flag tags, but never bidi overrides.
		if r == '\u200d' || (r >= 0xe0020 && r <= 0xe007f) {
			return r
		}
		if unicode.IsControl(r) || unicode.In(r, unicode.Cf) {
			return -1
		}
		return r
	}, strings.TrimSpace(s))
	a := []rune(s)
	if len(a) > 96 {
		s = string(a[:96])
	}
	if strings.Contains(s, "://") {
		return ""
	}
	return s
}

// Only pass VLESS lines to Hiddify. Do not import routing, DNS or inbound
// configuration from a subscription. Avoid putting links on a command line.
func (t Tools) parse(ctx context.Context, data []byte, remote bool) ([]Node, error) {
	raw, e := links(data, remote)
	if e != nil {
		return nil, e
	}
	dir, err := os.MkdirTemp(t.Dir, "import-")
	if err != nil {
		return nil, invalid
	}
	defer os.RemoveAll(dir)
	if os.WriteFile(filepath.Join(dir, "nodes.txt"), raw, 0600) != nil {
		return nil, invalid
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	// The core can write log messages (e.g. a WebSocket deprecation
	// warning) to stdout alongside the JSON. Use its dedicated output
	// channel and pre-create the file privately before the core opens it.
	result := filepath.Join(dir, "outbounds.json")
	if err := os.WriteFile(result, nil, 0600); err != nil {
		return nil, errors.New("无法创建临时配置文件，请检查磁盘和账户权限")
	}
	cmd := exec.CommandContext(ctx, t.Parser, "parse", "--xray", "--output", "outbounds.json", "nodes.txt")
	cmd.Dir = dir
	prepare(cmd)
	if err := cmd.Run(); err != nil {
		return nil, errors.New("Hiddify 解析失败，请检查链接和组件")
	}
	out, err := os.ReadFile(result)
	var doc struct{ Outbounds []json.RawMessage }
	if err != nil || json.Unmarshal(out, &doc) != nil {
		return nil, errors.New("无法读取 Hiddify 返回的节点配置")
	}
	var nodes []Node
	used := map[string]bool{}
	for _, b := range doc.Outbounds {
		var ob struct {
			Protocol, Tag string
			Settings      struct {
				Address, ID string
				Port        int
			}
		}
		if json.Unmarshal(b, &ob) != nil || !enabledProtocol(ob.Protocol) || ob.Settings.Address == "" || ob.Settings.ID == "" || ob.Settings.Port < 1 || ob.Settings.Port > 65535 {
			continue
		}
		label := displayName(ob.Tag, ob.Settings.Address)
		if label == "" || strings.Contains(label, ob.Settings.ID) {
			label = "VLESS"
		}
		name := label
		for n := 2; used[name]; n++ {
			name = fmt.Sprintf("%s · %d", label, n)
		}
		used[name] = true
		nodes = append(nodes, Node{Protocol: ob.Protocol, Name: name, Host: ob.Settings.Address, Port: strconv.Itoa(ob.Settings.Port), Raw: b})
	}
	if len(nodes) == 0 {
		return nil, invalid
	}
	return nodes, nil
}
func (t Tools) importProfile(ctx context.Context, p Profile, text string) (Profile, error) {
	data := []byte(text)
	if p.URL != "" {
		b, err := download(ctx, p.URL)
		if err != nil {
			return p, err
		}
		data = b
	}
	nodes, e := t.parse(ctx, data, p.URL != "")
	if e != nil {
		return p, e
	}
	previous := map[string]Node{}
	for _, n := range p.Nodes {
		previous[n.Name] = n
	}
	for i, n := range nodes {
		old := previous[n.Name]
		nodes[i].Star = old.Star
		if old.StandardWS {
			// Persisting the profile compacts RawMessage. Ignore JSON whitespace
			// on refresh but never apply a preference to a different outbound.
			prior, err1 := json.Marshal(old.Raw)
			incoming, err2 := json.Marshal(n.Raw)
			nodes[i].StandardWS = err1 == nil && err2 == nil && bytes.Equal(prior, incoming)
		}
	}
	if p.Name == "" {
		if p.URL != "" {
			p.Name = "个人订阅"
		} else {
			p.Name = nodes[0].Name
		}
	}
	p.Nodes = nodes
	p.Updated = time.Now().Unix()
	return p, nil
}
