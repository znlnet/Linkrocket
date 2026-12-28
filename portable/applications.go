package main

import (
	"context"
	"crypto/sha256"
	"errors"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync"
	"time"
)

// Only the explicit application picker gets local display names and opaque
// identifiers. Neither executable paths nor process names enter visit logs.
type application struct {
	ID    string `json:"id"`
	Name  string `json:"name"`
	Scope string `json:"scope"`
	root  string
}

func applicationList() []application {
	if runtime.GOOS != "darwin" {
		return nil
	}
	roots := map[string]string{"/Applications": "应用程序", "/System/Applications": "系统"}
	if home, err := os.UserHomeDir(); err == nil {
		roots[filepath.Join(home, "Applications")] = "个人"
	}
	return scanApplications(roots)
}

func scanApplications(roots map[string]string) []application {
	seen := map[string]bool{}
	var apps []application
	var read func(string, string, bool)
	read = func(dir, scope string, sub bool) {
		files, _ := os.ReadDir(dir)
		for _, f := range files {
			if !f.IsDir() || strings.HasPrefix(f.Name(), ".") {
				continue
			}
			path := filepath.Join(dir, f.Name())
			if !strings.HasSuffix(f.Name(), ".app") {
				if !sub {
					read(path, scope+" / "+f.Name(), true)
				}
				continue
			}
			if f.Name() == "Linkrocket.app" || seen[path] {
				continue
			}
			if s, err := os.Stat(filepath.Join(path, "Contents", "Info.plist")); err != nil || !s.Mode().IsRegular() {
				continue
			}
			seen[path] = true
			apps = append(apps, application{fmt.Sprintf("%x", sha256.Sum256([]byte(path))), strings.TrimSuffix(f.Name(), ".app"), scope, path})
		}
	}
	for dir, scope := range roots {
		read(dir, scope, false)
	}
	sort.Slice(apps, func(i, j int) bool {
		if apps[i].Name == apps[j].Name {
			return apps[i].Scope < apps[j].Scope
		}
		return strings.ToLower(apps[i].Name) < strings.ToLower(apps[j].Name)
	})
	return apps
}

func selectApplications(ids []string, apps []application) ([]string, error) {
	if len(ids) > 128 {
		return nil, errors.New("最多选择 128 个应用")
	}
	ids = slices.Clone(ids)
	slices.Sort(ids)
	ids = slices.Compact(ids)
	for _, id := range ids {
		if !slices.ContainsFunc(apps, func(app application) bool { return app.ID == id }) {
			return nil, errors.New("应用列表有变化，请重新打开后选择")
		}
	}
	return ids, nil
}

// Read only established clients of our IPv4 loopback proxy, in lsof's
// machine-readable format. Ignore the reverse (server) half of each pair.
func clientPIDs(raw string, bind string) map[string]string {
	owners := map[string]string{}
	pid := ""
	for line := range strings.SplitSeq(raw, "\n") {
		if len(line) < 2 {
			continue
		}
		switch line[0] {
		case 'p':
			pid = ""
			if n, e := strconv.Atoi(line[1:]); e == nil && n > 0 {
				pid = strconv.Itoa(n)
			}
		case 'n':
			from, to, ok := strings.Cut(line[1:], "->")
			if pid != "" && ok && to == bind && from != bind && strings.HasPrefix(from, "127.0.0.1:") {
				owners[from] = pid
			}
		}
	}
	return owners
}

func selectedPIDs(raw string, roots []string) map[string]bool {
	matches := map[string]bool{}
	for line := range strings.SplitSeq(raw, "\n") {
		pid, path, ok := strings.Cut(strings.TrimSpace(line), " ")
		if !ok {
			continue
		}
		path = strings.TrimSpace(path)
		for _, root := range roots {
			if strings.HasPrefix(path, root+"/Contents/") {
				matches[pid] = true
				break
			}
		}
	}
	return matches
}

// Coalesce simultaneous browser sockets into a single lookup. Never cache
// a port-to-app association across batches (ephemeral ports can be reused).
type appMatcher struct {
	roots   []string
	mu      sync.Mutex
	pending map[string]chan bool
}

func (m *appMatcher) match(source string) bool {
	if m == nil {
		return false
	}
	ch := make(chan bool, 1)
	m.mu.Lock()
	if m.pending == nil {
		m.pending = map[string]chan bool{}
		time.AfterFunc(4*time.Millisecond, m.resolve)
	}
	m.pending[source] = ch
	m.mu.Unlock()
	return <-ch
}

func (m *appMatcher) resolve() {
	m.mu.Lock()
	batch := m.pending
	m.pending = nil
	owners, selected := map[string]string{}, map[string]bool{}
	defer func() {
		for addr, ch := range batch {
			ch <- selected[owners[addr]]
		}
		m.mu.Unlock()
	}()
	ctx, cancel := context.WithTimeout(context.Background(), 800*time.Millisecond)
	defer cancel()
	raw, err := exec.CommandContext(ctx, "/usr/sbin/lsof", "-nP", "-a", "-i4TCP@"+proxyAddr, "-sTCP:ESTABLISHED", "-Fpn").Output()
	if err != nil {
		return
	}
	owners = clientPIDs(string(raw), proxyAddr)
	pids := []string{}
	for addr := range batch {
		if pid := owners[addr]; pid != "" && !slices.Contains(pids, pid) {
			pids = append(pids, pid)
		}
	}
	if len(pids) == 0 {
		return
	}
	raw, err = exec.CommandContext(ctx, "/bin/ps", "-ww", "-p", strings.Join(pids, ","), "-o", "pid=,comm=").Output()
	if err == nil {
		selected = selectedPIDs(string(raw), m.roots)
	}
}

// Selected apps share the normal Xray process. Keep LAN and the active
// preset's reject blocks ahead of this inlet's catch-all, without changing
// any of the normal inlet's precedence.
func prioritizeApplications(route object) {
	rules := route["rules"].([]object)
	extra := []object{{"type": "field", "domain": []string{"domain:localhost", "domain:local", "domain:home.arpa", "domain:lan"}, "outboundTag": "direct"}}
	for _, rule := range rules {
		if rule["outboundTag"] == "reject" {
			extra = append(extra, rule)
		}
	}
	extra = append(extra, object{"type": "field", "outboundTag": "selected"})
	for i, r := range extra {
		copy := object{"inboundTag": []string{"application"}}
		for k, v := range r {
			copy[k] = v
		}
		extra[i] = copy
	}
	route["rules"] = slices.Insert(rules, 1, extra...)
}

func (e *Engine) applicationBackend(c net.Conn) string {
	if e.apps.match(c.RemoteAddr().String()) {
		return e.appBackend
	}
	return e.backend
}
