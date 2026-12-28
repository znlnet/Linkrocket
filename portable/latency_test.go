package main

import (
	"context"
	"io"
	"net"
	"testing"
	"time"
)

func TestDirectProbe(t *testing.T) {
	listen := func() *net.TCPListener {
		l, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { l.Close() })
		return l
	}
	trap, node := listen(), listen()
	for _, k := range []string{"HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY", "http_proxy", "https_proxy", "all_proxy"} {
		t.Setenv(k, "http://"+trap.Addr().String())
	}
	host, port, _ := net.SplitHostPort(node.Addr().String())
	n := Node{Host: host, Port: port}
	a := &App{c: Config{Source: "active", Profiles: []Profile{{ID: "active", Nodes: []Node{n, n}}, {ID: "other", Nodes: []Node{n}}}}}
	for _, state := range []string{"idle", "global", "smart", "paused"} {
		a.c.Smart = state == "smart"
		a.run = nil
		if state == "global" || state == "smart" {
			a.run = &Engine{backend: trap.Addr().String()}
		}
		if state == "paused" {
			a.standby = &Engine{backend: trap.Addr().String()}
		}
		if err := a.pingCurrent(t.Context()); err != nil {
			t.Fatal(err)
		}
		nodes := a.c.Profiles[0].Nodes
		if nodes[0].MS < 1 || nodes[0].MS >= 65000 || nodes[1].MS != nodes[0].MS || a.c.Profiles[1].Nodes[0].MS != 0 {
			t.Fatalf("unexpected delay in %s", state)
		}
		node.SetDeadline(time.Now().Add(time.Second))
		c, err := node.Accept()
		if err != nil {
			t.Fatal(err)
		}
		c.SetReadDeadline(time.Now().Add(time.Second))
		data, err := io.ReadAll(c)
		c.Close()
		if err != nil || len(data) != 0 {
			t.Fatal("probe sent application data")
		}
	}
	for _, l := range []*net.TCPListener{node, trap} {
		l.SetDeadline(time.Now().Add(40 * time.Millisecond))
		if c, err := l.Accept(); err == nil {
			c.Close()
			t.Fatal("duplicate or proxied probe")
		}
	}
	ctx, cancel := context.WithCancel(t.Context())
	cancel()
	if directLatency(ctx, node.Addr().String()) != 0 {
		t.Fatal("cancelled probe must stay unmeasured")
	}
	node.Close()
	if directLatency(t.Context(), node.Addr().String()) != 65000 {
		t.Fatal("closed port must fail")
	}
}
