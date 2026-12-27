package main

import (
	"context"
	_ "embed"
	"errors"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path/filepath"
	"runtime"
	"strings"
	"time"
)

//go:embed ui.html
var ui []byte

//go:embed macos/VERSION
var macVersion string

// The macOS window owns a private pipe. Other platforms use browser heartbeats.
var windowClosed <-chan func()
var startMenu func(context.Context, *App)

func main() {
	if e := launch(); e != nil {
		showError(e.Error())
	}
}
func launch() error {
	// The optional macOS handoff runs last, after the server and proxies stop.
	var handoff func()
	defer func() {
		if handoff != nil {
			handoff()
		}
	}()
	t, err := platform()
	if err != nil {
		return err
	}
	if err = os.MkdirAll(t.Dir, 0700); err != nil {
		return errors.New("无法创建本地配置目录")
	}
	for _, f := range []string{t.Parser, t.Engine, filepath.Join(t.Assets, "geoip.dat"), filepath.Join(t.Assets, "geosite.dat")} {
		if st, e := os.Stat(f); e != nil || !st.Mode().IsRegular() {
			return errors.New("缺少核心或规则数据，请解压整个 Linkrocket 文件夹后运行")
		}
	}
	c, err := load(t.Dir)
	if err != nil {
		return errors.New("无法读取本机配置。请使用原来的账户，或先备份配置再重试")
	}
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		return errors.New("无法打开本机控制界面")
	}
	a := &App{t: t, c: c}
	if runtime.GOOS == "darwin" {
		a.macVersion = strings.TrimSpace(macVersion)
		a.updates = make(chan bool, 1)
		a.book, err = readPreset(filepath.Join(t.Assets, "routing.json"))
		if err != nil {
			ln.Close()
			return err
		}
	}
	addr := ln.Addr().String()
	key := id()
	h := &http.Server{Handler: a.handler(addr, key, ui), ReadHeaderTimeout: 5 * time.Second, ReadTimeout: 15 * time.Second, WriteTimeout: 55 * time.Second, MaxHeaderBytes: 16384}
	ctx, cancel := signal.NotifyContext(context.Background(), os.Interrupt)
	defer cancel()
	a.lastPing.Store(time.Now().Unix())
	go h.Serve(ln)
	defer h.Close()
	go a.schedule(ctx)
	if err := openUI("http://" + addr + "/#" + key); err != nil {
		return err
	}
	if startMenu != nil {
		startMenu(ctx, a)
	}
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	defer func() { cancel(); h.Close(); a.mu.Lock(); a.stop(); a.mu.Unlock() }()
	for {
		select {
		case <-ctx.Done():
			return nil
		case handoff = <-windowClosed:
			return nil
		case now := <-tick.C:
			if windowClosed != nil {
				continue
			}
			idle := a.idleSince.Load()
			if (idle != 0 && now.Unix()-idle > 6) || now.Unix()-a.lastPing.Load() > 240 {
				return nil
			}
		}
	}
}
