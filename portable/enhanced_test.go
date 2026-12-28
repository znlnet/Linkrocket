package main

import (
	"bytes"
	"encoding/json"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"strings"
	"testing"
	"time"
)

func fixtureBook() *preset {
	return &preset{
		Profiles: map[string]routingProfile{"sr_cnip_ad": {Final: "direct", Rules: []ruleBlock{
			{"ip", "ip", "direct"}, {"domain", "ads", "reject"}, {"domain", "existing", "proxy"},
		}}},
		Sets: map[string]json.RawMessage{
			"ads":      json.RawMessage(`["domain:ad.invalid"]`),
			"existing": json.RawMessage(`["domain:existing.invalid"]`),
			"ip":       json.RawMessage(`["11.22.33.44/32"]`),
		},
		Enhanced: []supplementalBlock{
			{"domain", "direct", json.RawMessage(`["domain:cn.invalid","domain:both.invalid","domain:existing.invalid","domain:custom.invalid"]`)},
			{"domain", "proxy", json.RawMessage(`["domain:gfw.invalid","domain:both.invalid","domain:ip.invalid","domain:ad.invalid"]`)},
		},
	}
}

func TestEnhancedModes(t *testing.T) {
	p := Policy{Enhanced: true}
	if p.validate(nil) == nil || p.validate(&preset{}) == nil {
		t.Fatal("missing lists accepted")
	}
	a := testApp(t)
	send(t, a, Action{Op: "add", Text: testLink("127.0.0.1:55555", "test")})
	a.c.Policy = p
	for _, mode := range []struct {
		smart, diagnostic bool
		port              int
	}{
		{false, false, 0}, {true, true, 0}, {true, false, 12345},
	} {
		a.c.Smart = mode.smart
		b, err := buildConfig(*a.c.current(), a.c, 12344, false, fixtureBook(), map[string]string{}, mode.diagnostic, mode.port)
		if err != nil {
			t.Fatal(err)
		}
		if strings.Contains(string(b), "gfw.invalid") != (mode.smart && !mode.diagnostic) {
			t.Fatal("wrong enhancement mode")
		}
		if mode.port > 0 {
			app := bytes.Index(b, []byte(`"inboundTag":["application"],"outboundTag":"selected"`))
			if app < 0 || app >= bytes.Index(b, []byte("gfw.invalid")) {
				t.Fatal("application priority lost")
			}
		}
	}
}

// Use static DNS answers and blackhole outputs so the real Xray router
// makes each decision locally, even for simulated public IPs and ads.
func TestEnhancedDecisions(t *testing.T) {
	a := testApp(t)
	book := fixtureBook()
	policy := Policy{Enhanced: true, Rules: []Route{{"custom.invalid", false}}}
	route, err := routing(true, policy, book, nil)
	if err != nil {
		t.Fatal(err)
	}
	if err = enhanceRouting(route, book); err != nil {
		t.Fatal(err)
	}
	sock, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	addr := sock.Addr().(*net.TCPAddr)
	sock.Close()
	hosts := object{}
	cases := []struct{ host, tag string }{
		{"cn.invalid", "direct"}, {"gfw.invalid", "selected"}, {"both.invalid", "direct"},
		{"custom.invalid", "selected"}, {"existing.invalid", "selected"}, {"ad.invalid", "reject"},
		{"ip.invalid", "direct"}, {"other.invalid", "direct"},
	}
	for _, c := range cases {
		hosts["full:"+c.host] = "11.22.33.45"
	}
	hosts["full:ip.invalid"] = "11.22.33.44"
	outputs := []object{}
	for _, tag := range []string{"direct", "selected", "reject"} {
		outputs = append(outputs, object{"tag": tag, "protocol": "blackhole", "settings": object{"response": object{"type": "http"}}})
	}
	config, _ := json.Marshal(object{
		"routing": route, "dns": object{"hosts": hosts, "servers": []string{"127.0.0.1"}},
		"outbounds": outputs, "log": object{"loglevel": "warning", "access": ""},
		"inbounds": []object{{"tag": "client", "protocol": "mixed", "listen": "127.0.0.1", "port": addr.Port}},
	})
	cmd := exec.Command(a.t.Engine, "run", "-format", "json", "-c", "stdin:")
	cmd.Env = append(os.Environ(), "XRAY_LOCATION_ASSET="+a.t.Assets)
	cmd.Stdin = bytes.NewReader(config)
	var logs bytes.Buffer
	cmd.Stdout = &logs
	cmd.Stderr = &logs
	if err := cmd.Start(); err != nil {
		t.Fatal(err)
	}
	defer func() {
		cmd.Process.Kill()
		cmd.Wait()
		text := logs.String()
		for _, c := range cases {
			arrow := " -> "
			if c.host == "other.invalid" {
				arrow = " >> "
			}
			if !strings.Contains(text, "http://"+c.host+"/ [client"+arrow+c.tag+"]") {
				t.Errorf("unexpected route for %s, want %s", c.host, c.tag)
			}
		}
		if t.Failed() {
			t.Log(text)
		}
	}()
	for i := 0; i < 100; i++ {
		conn, e := net.DialTimeout("tcp4", addr.String(), 100*time.Millisecond)
		if e == nil {
			conn.Close()
			break
		}
		time.Sleep(25 * time.Millisecond)
	}
	proxy, _ := url.Parse("http://" + addr.String())
	client := http.Client{Transport: &http.Transport{Proxy: http.ProxyURL(proxy), DisableKeepAlives: true}, Timeout: 3 * time.Second}
	for _, c := range cases {
		res, err := client.Get("http://" + c.host + "/")
		if err != nil {
			t.Fatal(err)
		}
		res.Body.Close()
	}
	time.Sleep(150 * time.Millisecond)
}
