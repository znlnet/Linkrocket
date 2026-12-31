package main

import (
	"context"
	"crypto/subtle"
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

type Action struct {
	Applications            []string
	Op, ID, Tag, Text, Name string
	Hours                   int
	Policy                  *Policy
	Value                   bool
}
type App struct {
	macVersion   string
	updates      chan struct{}
	systemProxy  string
	hold         bool
	standby      *Engine
	book         *preset
	activity     Activity
	recording    bool
	mu           sync.Mutex
	t            Tools
	c            Config
	run          *Engine
	warning      string
	menuRevision uint64
	probing      atomic.Bool
	lastPing     atomic.Int64
	idleSince    atomic.Int64
}

func (a *App) stop() {
	a.run.stop()
	a.run = nil
	a.standby.stop()
	a.standby = nil
}
func (a *App) status() object {
	items := []object{}
	for _, p := range a.c.Profiles {
		ns := []object{}
		for _, n := range p.Nodes {
			ns = append(ns, object{"protocol": n.kind(), "tag": n.Name, "star": n.Star, "ms": n.MS})
		}
		items = append(items, object{"id": p.ID, "title": p.Name, "remote": p.URL != "", "nodes": ns})
	}
	mode := a.systemProxy
	if a.standby != nil {
		mode = "paused"
	} else if a.hold && a.run != nil && mode == "active" {
		mode = "held"
	}
	s := object{"systemProxy": mode, "profiles": items, "smart": a.c.Smart, "theme": a.c.Theme, "source": a.c.Source, "tag": a.c.Tag, "port": proxyAddr, "running": a.run != nil}
	// Keep the regular dashboard poll independent of the detailed activity
	// and policy RPC. Never include custom hosts, bindings or access logs.
	s["routingPreset"], s["routingTitle"] = "region", "区域分流"
	s["customCount"] = len(a.c.Policy.Rules)
	s["enhanced"] = a.c.Policy.Enhanced
	if a.book != nil {
		id := a.c.Policy.profile()
		s["routingPreset"], s["routingTitle"] = id, a.book.Profiles[id].Title
	}
	if a.updates != nil {
		s["macVersion"] = a.macVersion
	}
	s["tcpProxy"], s["udpProxy"] = !a.c.DisableTCP, a.c.UDP
	if a.run != nil {
		s["since"] = a.run.start.UnixMilli()
		s["upload"] = a.run.up.Load()
		s["download"] = a.run.down.Load()
	}
	return s
}
func (a *App) handle(ctx context.Context, r Action) error {
	if a.standby != nil {
		select {
		case <-a.standby.done:
			a.stop()
			a.hold = false
			a.warning = "本地直连服务已退出，请检查系统代理是否恢复"
		default:
		}
	}
	if a.run != nil {
		select {
		case <-a.run.done:
			a.stop()
			a.warning = "核心已退出，本机代理已关闭"
		default:
		}
	}
	if r.Op == "activity" || r.Op == "state" {
		return nil
	}
	if r.Op == "checkUpdate" {
		if a.updates == nil {
			return errors.New("此版本暂不支持检查更新")
		}
		select {
		case a.updates <- struct{}{}:
			return nil
		default:
			return errors.New("正在检查更新，请稍候。")
		}
	}
	if r.Op == "stop" {
		// A repeated stop from an out-of-date window is still just a pause.
		if a.standby != nil {
			return nil
		}
		// Only an explicit disconnect may enter direct standby. A failure,
		// quit, removal, or engine crash must never trigger this fallback.
		standby := !a.c.DisableTCP && a.hold && a.systemProxy == "active" && a.run != nil
		a.stop()
		if standby {
			run, err := a.startOn(a.c, proxyAddr, nil, true)
			if err != nil {
				a.hold = false
				return errors.New("无法切换至直连，已停止代理，请检查系统代理恢复状态")
			}
			a.standby = run
		}
		return nil
	}
	if r.Op == "browser" {
		if a.c.DisableTCP {
			return errors.New("请先在设置中开启 TCP 代理")
		}
		if a.run == nil {
			return errors.New("请先启动本机代理")
		}
		return openProxyBrowser(a.t.Dir)
	}
	if r.Op == "start" {
		if a.run != nil {
			return nil
		}
		n := a.c.current()
		if n == nil {
			return invalid
		}
		a.standby.stop()
		a.standby = nil
		run, e := a.startEngine(a.c)
		if e != nil {
			a.hold = false
			return e
		}
		a.run = run
		return nil
	}
	if r.Op == "clear" {
		a.activity.clear()
		return nil
	}
	if r.Op == "record" {
		if a.recording == r.Value {
			return nil
		}
		running := a.run != nil
		if running {
			a.stop()
		}
		a.recording = r.Value
		if !a.recording {
			a.activity.clear()
		}
		if running {
			run, err := a.startEngine(a.c)
			if err != nil {
				a.recording = false
				a.activity.clear()
				a.run, _ = a.startEngine(a.c)
				return errors.New("切换日志失败，记录已关闭，请检查本地代理状态")
			}
			a.run = run
		}
		return nil
	}
	next := a.c.clone()
	restart, disconnect := false, false
	switch r.Op {
	case "setTCP", "setUDP":
		if r.Op == "setTCP" {
			next.DisableTCP = !r.Value
		} else {
			next.UDP = r.Value
		}
		if next.DisableTCP == a.c.DisableTCP && next.UDP == a.c.UDP {
			return nil
		}
		disconnect = next.DisableTCP && (!next.UDP || a.standby != nil)
		restart = !disconnect && a.run != nil
	case "add":
		if len(next.Profiles) >= 100 {
			return errors.New("节点来源已达上限")
		}
		p := Profile{ID: id(), Name: displayName(r.Name, ""), Hours: r.Hours}
		if strings.HasPrefix(strings.ToLower(r.Text), "https://") {
			p.URL = r.Text
			if p.Hours < 0 || p.Hours > 720 {
				return invalid
			}
			for _, old := range next.Profiles {
				if old.URL == p.URL {
					return errors.New("这个订阅已存在，请在设置中更新")
				}
			}
		}
		p, e := a.t.importProfile(ctx, p, r.Text)
		if e != nil {
			return e
		}
		next.Profiles = append([]Profile{p}, next.Profiles...)
		if a.run == nil {
			next.selectFirst()
		}
	case "select":
		if next.node(r.ID, r.Tag) == nil {
			return invalid
		}
		restart = r.ID != next.Source || r.Tag != next.Tag
		next.Source, next.Tag = r.ID, r.Tag
	case "setApplications":
		if a.macVersion == "" {
			return invalid
		}
		ids, err := selectApplications(r.Applications, applicationList())
		if err != nil {
			return err
		}
		next.Applications = ids
		restart = next.Smart
	case "policy":
		if r.Policy == nil {
			return invalid
		}
		p, err := r.Policy.normalized()
		if err != nil {
			return err
		}
		if err = p.validate(a.book); err != nil {
			return err
		}
		next.Policy = p
		restart = next.Smart
	case "smart":
		restart = r.Value != next.Smart
		next.Smart = r.Value
	case "favorite":
		n := next.node(r.ID, r.Tag)
		if n == nil {
			return invalid
		}
		n.Star = !n.Star
	case "theme":
		if r.Text != "dark" && r.Text != "light" && r.Text != "system" {
			return invalid
		}
		next.Theme = r.Text
	case "remove", "refresh":
		i := -1
		for j, p := range next.Profiles {
			if p.ID == r.ID {
				i = j
				break
			}
		}
		if i < 0 {
			return invalid
		}
		if r.Op == "remove" {
			next.Profiles = append(next.Profiles[:i], next.Profiles[i+1:]...)
			if next.Source == r.ID {
				disconnect = true
				next.selectFirst()
			}
		} else {
			p := next.Profiles[i]
			if p.URL == "" {
				return invalid
			}
			updated, e := a.t.importProfile(ctx, p, "")
			if e != nil {
				return e
			}
			next.Profiles[i] = updated
			if r.ID == next.Source {
				if next.current() == nil {
					next.Tag = updated.Nodes[0].Name
					disconnect = true
				} else {
					restart = string(a.c.current().Raw) != string(next.current().Raw)
				}
			}
		}
	default:
		return invalid
	}
	if (r.Op == "refresh" || r.Op == "remove") && next.Policy.profile() == "lazy_group" && next.Smart && !disconnect {
		for _, dest := range next.Policy.Groups {
			if n := groupNode(a.c, dest); n != nil {
				after := groupNode(next, dest)
				if after == nil || string(n.Raw) != string(after.Raw) {
					restart = true
				}
			}
		}
	}
	if e := ctx.Err(); e != nil {
		return errors.New("操作已取消")
	}
	if restart && a.run != nil {
		a.stop()
		eng, e := a.startEngine(next)
		if e != nil {
			a.run, _ = a.startEngine(a.c)
			if a.run == nil {
				return errors.New("新旧配置均无法启动，代理已关闭")
			}
			return errors.New("新配置启动失败，已恢复原连接")
		}
		a.run = eng
	}
	if e := next.persist(a.t.Dir); e != nil {
		if restart {
			a.stop()
		}
		return errors.New("无法保存配置，请检查磁盘和账户权限")
	}
	if disconnect {
		a.stop()
	}
	a.c = next
	if next.DisableTCP {
		a.hold = false
		if a.systemProxy == "active" {
			a.systemProxy = "local"
		}
	}
	switch r.Op {
	case "add", "select", "refresh", "remove", "favorite":
		a.menuRevision++
	}
	return nil
}
func (a *App) handler(address, key string, html []byte) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Cache-Control", "no-store")
		w.Header().Set("X-Content-Type-Options", "nosniff")
		w.Header().Set("Referrer-Policy", "no-referrer")
		w.Header().Set("X-Frame-Options", "DENY")
		w.Header().Set("Content-Security-Policy", "default-src 'self' data: blob:; script-src 'self' 'unsafe-inline' 'unsafe-eval' blob:; style-src 'self' 'unsafe-inline'; connect-src 'self' data: blob:; frame-ancestors 'none'; base-uri 'none'; form-action 'none'")
		if r.Host != address {
			http.Error(w, "forbidden", 403)
			return
		}
		if r.URL.Path == "/" && r.Method == "GET" {
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
			w.Write(html)
			return
		}
		if r.URL.Path != "/rpc" || r.Method != "POST" || r.Header.Get("Origin") != "http://"+address || subtle.ConstantTimeCompare([]byte(r.Header.Get("Authorization")), []byte("Bearer "+key)) != 1 {
			http.Error(w, "forbidden", 403)
			return
		}
		var req Action
		if json.NewDecoder(http.MaxBytesReader(w, r.Body, 3<<20)).Decode(&req) != nil {
			http.Error(w, "invalid", 400)
			return
		}
		if req.Op == "leave" {
			a.idleSince.Store(time.Now().Unix())
			w.WriteHeader(204)
			return
		}
		a.idleSince.Store(0)
		a.lastPing.Store(time.Now().Unix())
		if req.Op == "applications" && a.macVersion != "" {
			apps := applicationList()
			a.mu.Lock()
			reply := object{"items": apps, "selected": a.c.Applications}
			a.mu.Unlock()
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			json.NewEncoder(w).Encode(reply)
			return
		}
		if req.Op == "ping" {
			reply := object{}
			if err := a.pingCurrent(r.Context()); err != nil {
				reply["error"] = err.Error()
			}
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			json.NewEncoder(w).Encode(reply)
			return
		}
		a.mu.Lock()
		if req.Op == "address" {
			response := object{"error": "找不到订阅，请刷新列表"}
			for _, p := range a.c.Profiles {
				if req.ID == p.ID && p.URL != "" {
					response = object{"address": p.URL}
					break
				}
			}
			a.mu.Unlock()
			w.Header().Set("Content-Type", "application/json; charset=utf-8")
			json.NewEncoder(w).Encode(response)
			return
		}
		err := a.handle(r.Context(), req)
		var state object
		switch req.Op {
		case "activity", "record", "clear", "policy":
			state = object{"visits": a.activity.recent(), "recording": a.recording, "policy": a.c.Policy, "preset": a.book.metadata(), "running": a.run != nil, "smart": a.c.Smart}
		default:
			state = a.status()
		}
		if err != nil {
			state["error"] = err.Error()
		} else if a.warning != "" {
			state["notice"] = a.warning
			a.warning = ""
		}
		a.mu.Unlock()
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		json.NewEncoder(w).Encode(state)
	})
}
func (a *App) schedule(ctx context.Context) {
	ticker := time.NewTicker(time.Minute)
	defer ticker.Stop()
	retry := map[string]int64{}
	for {
		select {
		case <-ctx.Done():
			return
		case now := <-ticker.C:
			a.mu.Lock()
			for _, p := range a.c.Profiles {
				if p.URL == "" || p.Hours <= 0 || now.Unix() < p.Updated+int64(p.Hours)*3600 || now.Unix() < retry[p.ID] {
					continue
				}
				retry[p.ID] = now.Unix() + 900
				if err := a.handle(ctx, Action{Op: "refresh", ID: p.ID}); err != nil {
					a.warning = "自动更新未成功，请在设置中检查订阅"
				}
				break
			}
			a.mu.Unlock()
		}
	}
}
