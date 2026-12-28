package main

import (
	"context"
	"errors"
	"net"
	"net/http/httptrace"
	"sync"
	"time"
)

// Dial the node directly. DialContext provides ConnectStart after DNS for
// each IP, even when IPv4 and IPv6 race. No HTTP client or proxy is involved.
func directLatency(ctx context.Context, address string) int {
	var starts sync.Map
	trace := &httptrace.ClientTrace{ConnectStart: func(_, ip string) { starts.Store(ip, time.Now()) }}
	d := net.Dialer{Timeout: 2500 * time.Millisecond}
	conn, err := d.DialContext(httptrace.WithClientTrace(ctx, trace), "tcp", address)
	end := time.Now()
	if err != nil {
		if ctx.Err() != nil {
			return 0
		}
		return 65000
	}
	start, ok := starts.Load(conn.RemoteAddr().String())
	conn.Close()
	if !ok {
		return 0
	}
	return max(1, int(end.Sub(start.(time.Time)).Milliseconds()))
}

// Snapshot only endpoints. Never hold the control lock while waiting on a
// network or attach stale results to a replacement node with the same name.
func (a *App) pingCurrent(parent context.Context) error {
	if !a.probing.CompareAndSwap(false, true) {
		return errors.New("正在测速，请稍候")
	}
	defer a.probing.Store(false)
	a.mu.Lock()
	source := a.c.Source
	index := map[string]int{}
	for _, p := range a.c.Profiles {
		if p.ID != source {
			continue
		}
		for _, n := range p.Nodes {
			if !n.tcp() {
				continue
			}
			addr := net.JoinHostPort(n.Host, n.Port)
			if _, seen := index[addr]; !seen {
				index[addr] = len(index)
			}
		}
	}
	a.mu.Unlock()
	if len(index) == 0 {
		return errors.New("当前来源没有可直接测量的 TCP 节点")
	}
	ctx, cancel := context.WithTimeout(parent, 15*time.Second)
	defer cancel()
	results := make([]int, len(index))
	queue := make(chan string, len(index))
	for addr := range index {
		queue <- addr
	}
	close(queue)
	var wg sync.WaitGroup
	for range min(8, len(index)) {
		wg.Go(func() {
			for addr := range queue {
				if ctx.Err() != nil {
					return
				}
				results[index[addr]] = directLatency(ctx, addr)
			}
		})
	}
	wg.Wait()
	if parent.Err() != nil {
		return parent.Err()
	}
	a.mu.Lock()
	defer a.mu.Unlock()
	if source != a.c.Source {
		return nil
	}
	for _, p := range a.c.Profiles {
		if p.ID != source {
			continue
		}
		for i, n := range p.Nodes {
			if !n.tcp() {
				continue
			}
			if j, ok := index[net.JoinHostPort(n.Host, n.Port)]; ok {
				p.Nodes[i].MS = results[j]
			}
		}
	}
	return nil
}
