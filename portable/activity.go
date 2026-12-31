package main

import (
	"bytes"
	"net/netip"
	"net/url"
	"strings"
	"sync"
	"time"
)

type Visit struct {
	Blocked bool   `json:"blocked"`
	At      int64  `json:"at"`
	Host    string `json:"host"`
	Via     string `json:"via"` // empty for direct
}

// Never write raw access lines to a file, telemetry, stdout or the UI.
// Recording is session-only. Each engine owns a writer with a fixed node label.
type Activity struct {
	mu          sync.Mutex
	records     [300]Visit
	next, count int
}

func (a *Activity) clear() {
	a.mu.Lock()
	defer a.mu.Unlock()
	clear(a.records[:])
	a.next, a.count = 0, 0
}
func (a *Activity) recent() []Visit {
	a.mu.Lock()
	defer a.mu.Unlock()
	out := make([]Visit, a.count)
	for i := range out {
		out[i] = a.records[(a.next+len(a.records)-i-1)%len(a.records)]
	}
	return out
}
func (a *Activity) record(host, via string, blocked bool) {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.records[a.next] = Visit{blocked, time.Now().UnixMilli(), host, via}
	a.next = (a.next + 1) % len(a.records)
	a.count = min(a.count+1, len(a.records))
}

type accessWriter struct {
	activity *Activity
	labels   map[string]string
	pending  []byte
	skip     bool
}

func (w *accessWriter) Write(p []byte) (int, error) {
	total := len(p)
	for len(p) > 0 {
		part, rest, full := bytes.Cut(p, []byte{'\n'})
		if len(w.pending)+len(part) > 8192 {
			w.skip = true
		}
		if !w.skip {
			w.pending = append(w.pending, part...)
		}
		if !full {
			break
		}
		if !w.skip {
			w.accept(strings.TrimSuffix(string(w.pending), "\r"))
		}
		clear(w.pending)
		w.pending = w.pending[:0]
		w.skip = false
		p = rest
	}
	return total, nil
}
func (w *accessWriter) accept(line string) {
	prefix, tail, ok := strings.Cut(line, " accepted ")
	if !ok || !strings.Contains(prefix, " from ") {
		return
	}
	target, tag, ok := strings.Cut(tail, " [client ")
	if !ok {
		target, tag, ok = strings.Cut(tail, " [application ")
	}
	if !ok || strings.ContainsAny(target, " \t\r\n") {
		return
	}
	via := ""
	arrow, tag, ok := strings.Cut(tag, " ")
	if !ok || (arrow != "->" && arrow != ">>") || !strings.HasSuffix(tag, "]") {
		return
	}
	tag = strings.TrimSuffix(tag, "]")
	blocked := tag == "reject" || tag == "tcp-off"
	if !blocked && tag != "direct" {
		via, ok = w.labels[tag]
		if !ok {
			return
		}
		if via == "" {
			via = "VLESS"
		}
	}
	if strings.HasPrefix(target, "tcp:") || strings.HasPrefix(target, "udp:") {
		target = "//" + target[4:]
	}
	u, err := url.Parse(target)
	if err != nil || u.Host == "" || (u.Scheme != "" && u.Scheme != "http" && u.Scheme != "https") {
		return
	}
	host := strings.TrimSuffix(strings.ToLower(u.Hostname()), ".")
	if ip, err := netip.ParseAddr(host); err == nil && ip.Zone() == "" {
		host = ip.String()
	} else if !domainName(host) {
		return
	}
	w.activity.record(strings.Clone(host), via, blocked)
}
