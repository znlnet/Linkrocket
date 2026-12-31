//go:build darwin || linux || windows

package main

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"net/url"
	"sync/atomic"
	"testing"
	"time"
)

// Negotiate on the public TCP port and send to the relay returned by Xray.
// A successful handshake alone is insufficient: verify the return datagram.
func checkUDPRelay(t *testing.T, enabled bool) {
	t.Helper()
	ctl, err := net.DialTimeout("tcp4", proxyAddr, 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer ctl.Close()
	ctl.SetDeadline(time.Now().Add(4 * time.Second))
	if _, err = ctl.Write([]byte{5, 1, 0}); err != nil {
		t.Fatal(err)
	}
	var method [2]byte
	if _, err = io.ReadFull(ctl, method[:]); err != nil || method != [2]byte{5, 0} {
		t.Fatal("SOCKS5 greeting", method, err)
	}
	if _, err = ctl.Write([]byte{5, 3, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
		t.Fatal(err)
	}
	var reply [10]byte
	_, err = io.ReadFull(ctl, reply[:])
	if !enabled {
		if err == nil && reply[1] == 0 {
			t.Fatal("UDP enabled unexpectedly")
		}
		return
	}
	if err != nil || !bytes.Equal(reply[:4], []byte{5, 0, 0, 1}) || !net.IP(reply[4:8]).IsLoopback() {
		t.Fatal("UDP associate", reply, err)
	}
	relay := &net.UDPAddr{IP: net.IP(reply[4:8]), Port: int(binary.BigEndian.Uint16(reply[8:]))}
	sock, err := net.DialUDP("udp4", nil, relay)
	if err != nil {
		t.Fatal(err)
	}
	defer sock.Close()
	sock.SetDeadline(time.Now().Add(4 * time.Second))
	const host = "udp.invalid"
	packet := append([]byte{0, 0, 0, 3, byte(len(host))}, host...)
	packet = append(packet, 0x23, 0x45)
	if _, err = sock.Write(append(packet, "ping"...)); err != nil {
		t.Fatal(err)
	}
	var buf [512]byte
	n, err := sock.Read(buf[:])
	if err != nil || !bytes.HasSuffix(buf[:n], []byte("reply:ping")) {
		t.Fatalf("UDP echo: %x %v", buf[:n], err)
	}
}

// Echo one datagram from our fixture's VLESS mux stream. The reply uses
// the same session and UDP destination, without the initial global ID.
func echoXUDP(conn net.Conn) {
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(5 * time.Second))
	var header [21]byte
	if _, err := io.ReadFull(conn, header[:]); err != nil || header[0] != 0 || header[17] != 0 || header[18] != 3 {
		return
	}
	length := int(binary.BigEndian.Uint16(header[19:]))
	if length < 9 || length > 256 {
		return
	}
	meta := make([]byte, length)
	if _, err := io.ReadFull(conn, meta); err != nil || !bytes.Equal(meta[2:9], []byte{1, 1, 2, 0x23, 0x45, 2, 11}) || len(meta) < 20 || string(meta[9:20]) != "udp.invalid" {
		return
	}
	var body [6]byte
	if _, err := io.ReadFull(conn, body[:]); err != nil || string(body[:]) != "\x00\x04ping" {
		return
	}
	meta[2] = 2 // Keep the existing session.
	reply := append([]byte{0, 0, 0, 20}, meta[:20]...)
	conn.Write(append(reply, "\x00\x0areply:ping"...))
}

func TestProxyProtocols(t *testing.T) {
	a := testApp(t)
	if a.status()["tcpProxy"] != true || a.status()["udpProxy"] != false {
		t.Fatal("legacy settings")
	}
	// Terminate VLESS/XUDP locally. No DNS lookup, firewall exemptions or
	// external relay are needed, and a direct route cannot return the reply.
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	go func() {
		for {
			conn, err := listener.Accept()
			if err != nil {
				return
			}
			go echoXUDP(conn)
		}
	}()
	send(t, a, Action{Op: "add", Text: testLink(listener.Addr().String(), "local")})
	send(t, a, Action{Op: "smart", Value: false})
	send(t, a, Action{Op: "start"})
	checkUDPRelay(t, false)
	send(t, a, Action{Op: "setUDP", Value: true})
	checkUDPRelay(t, true)
	var hits atomic.Int32
	web := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) { hits.Add(1); w.WriteHeader(204) }))
	defer web.Close()
	proxy, _ := url.Parse("http://" + proxyAddr)
	client := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: 2 * time.Second}
	get := func() {
		resp, _ := client.Get(web.URL)
		if resp != nil {
			resp.Body.Close()
		}
	}
	get()
	if hits.Load() != 1 {
		t.Fatal("TCP unavailable in dual mode")
	}
	send(t, a, Action{Op: "setTCP", Value: false})
	if a.status()["tcpProxy"] != false || a.status()["udpProxy"] != true {
		t.Fatal("UDP-only status not reported")
	}
	checkUDPRelay(t, true)
	get()
	if hits.Load() != 1 {
		t.Fatal("TCP reached the destination while disabled")
	}
	saved, err := load(a.t.Dir)
	if err != nil || !saved.UDP || !saved.DisableTCP {
		t.Fatal("transport settings lost", err)
	}
	send(t, a, Action{Op: "setUDP", Value: false})
	if a.run != nil || a.standby != nil || a.handle(context.Background(), Action{Op: "start"}) == nil {
		t.Fatal("both off should stop the proxy")
	}
	send(t, a, Action{Op: "setTCP", Value: true})
	send(t, a, Action{Op: "start"})
	checkUDPRelay(t, false)
	get()
	if hits.Load() != 2 {
		t.Fatal("TCP did not resume")
	}
}
