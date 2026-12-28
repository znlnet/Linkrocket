package main

import (
	"encoding/json"
	"testing"
)

func TestProtocolAllowlist(t *testing.T) {
	if len(nodeAdapters) != 1 || !enabledProtocol("vless") {
		t.Fatal("unexpected adapters")
	}
	for _, kind := range []string{"vmess", "shadowsocks", "ss", "trojan", "hysteria2", "tuic", "socks", "wireguard", "anytls", "freedom", "http"} {
		other := kind + "://fixture@127.0.0.1:17711#Fixture"
		if _, err := links([]byte(other), false); err == nil {
			t.Fatal("accepted", kind)
		}
		link := testLink("127.0.0.1:17711", "ok")
		if got, err := links([]byte(other+"\n"+link), true); err != nil || string(got) != link {
			t.Fatal("mixed subscription")
		}
		raw, _ := json.Marshal(object{"protocol": kind})
		for _, n := range []Node{{Raw: raw}, {Protocol: kind, Raw: raw}} {
			if _, err := n.outbound("selected"); err == nil {
				t.Fatal("activated", kind)
			}
		}
	}
	n := Node{Raw: json.RawMessage(`{"protocol":"vless"}`)}
	if _, err := n.outbound("selected"); err != nil {
		t.Fatal("legacy profile")
	}
}
