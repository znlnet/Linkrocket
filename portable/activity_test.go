package main

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"
)

func TestActivitySafety(t *testing.T) {
	var a Activity
	w := accessWriter{activity: &a, labels: map[string]string{"selected": "Tokyo", "group3": "Osaka"}}
	for _, line := range []string{
		" from udp:127.0.0.1:123 accepted udp:video.invalid:443 [application >> selected]",
		" from 127.0.0.1:123 accepted http://u:secret@example.com:99/token?q=private [client -> selected]",
		" from 127.0.0.1:123 accepted //service.example:443 [client -> group3]",
		" from 127.0.0.1:123 accepted tcp:[::1]:443 [client -> direct]",
		" from 127.0.0.1:123 accepted //ad.example:80 [client -> reject]",
		" from 127.0.0.1:123 accepted //bad.example:443 [client -> unknown]",
		strings.Repeat("a", 9000) + " from 1 accepted //example.org:443 [client -> direct]",
	} {
		for _, b := range []byte(line + "\n") {
			w.Write([]byte{b})
		}
	}
	got := a.recent()
	if len(got) != 5 || got[4].Host != "video.invalid" || got[4].Via != "Tokyo" || got[3].Host != "example.com" || got[2].Via != "Osaka" || got[1].Host != "::1" || !got[0].Blocked {
		t.Fatal(got)
	}
	for i := 0; i < 305; i++ {
		a.record(fmt.Sprint(i), "", false)
	}
	got = a.recent()
	if len(got) != 300 || got[299].Host != "5" || got[0].Host != "304" {
		t.Error("ring bounds")
	}
	a.clear()
	if len(a.recent()) != 0 {
		t.Fatal("clear")
	}
}
func TestCustomRoutes(t *testing.T) {
	a := testApp(t)
	for _, bad := range []string{"foo/bar", "https://host.invalid", "service.invalid?key=x", "*.", "a,,b", "10.1.0.0/129", "1.2.3.600", "geoip:cn"} {
		if _, ok := canonicalMatch(bad); ok {
			t.Fatalf("accepted %s", bad)
		}
	}
	p := &Policy{Rules: []Route{{"*.EXAMPLE.invalid", true}, {"192.0.2.15/24", false}, {"2001:db8::1", true}}}
	send(t, a, Action{Op: "policy", Policy: p})
	c, e := load(a.t.Dir)
	if e != nil || c.Policy.Rules[0].Match != "example.invalid" || c.Policy.Rules[1].Match != "192.0.2.0/24" {
		t.Fatal("save failed", e)
	}
	p.Rules = append(p.Rules, Route{"example.invalid", false})
	if a.handle(context.Background(), Action{Op: "policy", Policy: p}) == nil {
		t.Error("accepted duplicate")
	}
	r, _ := routing(false, c.Policy, nil, nil)
	if len(r["rules"].([]object)) != 1 {
		t.Error("global respected custom rules")
	}
}

func TestOfflinePresets(t *testing.T) {
	path := os.Getenv("LINKROCKET_PRESET")
	if path == "" {
		t.Skip("set LINKROCKET_PRESET to compiled routing.json")
	}
	book, e := readPreset(path)
	if e != nil {
		t.Fatal(e)
	}
	a := testApp(t)
	a.book = book
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "Tokyo") + "\n" + testLink("127.0.0.1:55557", "Berlin")})
	send(t, a, Action{Op: "record", Value: true})
	send(t, a, Action{Op: "start"})
	key, _ := json.Marshal([]string{a.c.Source, "Berlin"})
	for k, p := range book.Profiles {
		for _, enabled := range []bool{false, true} {
			t.Run(fmt.Sprintf("%s/enhanced=%t", k, enabled), func(t *testing.T) {
				policy := &Policy{Preset: k, Enhanced: enabled, Groups: map[string]string{"AI": string(key), "YOUTUBE": "direct"}}
				if e := a.handle(context.Background(), Action{Op: "policy", Policy: policy}); e != nil {
					t.Fatal(e)
				}
				if a.run == nil || a.status()["enhanced"] != enabled {
					t.Fatal("running policy does not match status")
				}
				var parsed struct {
					Outbounds []struct{ Tag string }
					Routing   struct {
						DomainStrategy string
						Rules          []json.RawMessage
					}
				}
				b, err := engineConfig(*a.c.current(), a.c, 19898, true, book, map[string]string{})
				if err != nil || json.Unmarshal(b, &parsed) != nil || (parsed.Outbounds[0].Tag == "direct") != (p.Final == "direct") {
					t.Fatal("default route", err)
				}
				if (parsed.Routing.DomainStrategy == "IPOnDemand") != enabled || len(parsed.Routing.Rules) != 1+len(p.Rules)+map[bool]int{true: 2}[enabled] {
					t.Fatal("unexpected policy layers")
				}
				if k == "lazy_group" && len(parsed.Outbounds) != 3 {
					t.Error("missing bound node")
				}
			})
		}
	}
	send(t, a, Action{Op: "policy", Policy: &Policy{Rules: []Route{{"local.invalid", true}}}})
	proxy, _ := url.Parse("http://" + proxyAddr)
	cl := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: time.Second * 2}
	fixture := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(http.StatusNoContent) }))
	defer fixture.Close()
	resp, e := cl.Get(fixture.URL + "/private?token=hidden")
	if e != nil {
		t.Fatal(e)
	}
	resp.Body.Close()
	if resp.StatusCode != 204 {
		t.Fatal("direct failed")
	}
	// Reserved local test outbound. Reject must terminate without forwarding.
	resp, _ = cl.Get("http://ad.12306.cn/secret?token=hidden")
	if resp != nil {
		resp.Body.Close()
	}
	time.Sleep(150 * time.Millisecond)
	rows := a.activity.recent()
	if len(rows) != 2 || !rows[0].Blocked || rows[1].Host != "127.0.0.1" || rows[1].Via != "" {
		t.Fatalf("bad log %+v", rows)
	}
	send(t, a, Action{Op: "record", Value: false})
	if a.recording || len(a.activity.recent()) != 0 || a.run == nil {
		t.Error("record off")
	}
}
