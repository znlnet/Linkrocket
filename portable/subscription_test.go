package main

import (
	"context"
	"encoding/base64"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"
)

func TestSubscriptionContainers(t *testing.T) {
	a := testApp(t)
	first, second := testLink("127.0.0.1:40001", "Tokyo"), testLink("127.0.0.1:40002", "Paris")
	raw := first + "\r\n" + second
	block := base64.StdEncoding.EncodeToString([]byte(raw))
	cases := map[string]string{
		"raw":      raw,
		"CR":       first + "\r" + second,
		"BOM":      base64.RawURLEncoding.EncodeToString([]byte("\ufeff" + raw)),
		"per-line": base64.StdEncoding.EncodeToString([]byte(first)) + "\n" + base64.StdEncoding.EncodeToString([]byte(second)),
		"metadata": "#profile-web-page-url: https://never.invalid/\n" + block,
		"wrap":     block[:50] + "\r\n" + block[50:],
		"mixed":    first + "\nnot valid\nvmess://skip\nvless://invalid\n" + second,
	}
	for name, body := range cases {
		t.Run(name, func(t *testing.T) {
			nodes, err := a.t.parse(context.Background(), []byte(body), true)
			if err != nil || len(nodes) != 2 {
				t.Fatalf("got %d: %v", len(nodes), err)
			}
			if nodes[0].Name != "Tokyo" || nodes[1].Name != "Paris" || nodes[1].Port != "40002" {
				t.Fatal("wrong node or unexpected fields")
			}
		})
	}
}

func TestBulkVLESS(t *testing.T) {
	a := testApp(t)
	var lines []string
	for i := 0; i < maxNodes; i++ {
		lines = append(lines, testLink(fmt.Sprintf("127.0.0.1:%d", 40000+i), "test"))
	}
	data := base64.StdEncoding.EncodeToString([]byte(strings.Join(lines, "\n")))
	nodes, err := a.t.parse(context.Background(), []byte(data), true)
	if err != nil || len(nodes) != maxNodes || nodes[511].Name != "test · 512" {
		t.Fatalf("%d %v", len(nodes), err)
	}
	if _, err := links([]byte(strings.Join(append(lines, lines[0]), "\n")), true); err == nil {
		t.Fatal("accepted excessive list")
	}
}

type subTransport func(*http.Request) (*http.Response, error)

func (f subTransport) RoundTrip(r *http.Request) (*http.Response, error) { return f(r) }

func TestSubscriptionPrivacy(t *testing.T) {
	for _, dest := range []string{"https://cdn.example.invalid/nodes", "https://one.example.invalid/nodes", "http://two.example.invalid/nodes"} {
		count := 0
		tr := subTransport(func(r *http.Request) (*http.Response, error) {
			count++
			if r.Method != "GET" || r.Body != nil || r.Referer() != "" || r.Header.Get("Cookie") != "" || r.Header.Get("Authorization") != "" {
				t.Fatal("unexpected headers or body")
			}
			res := &http.Response{StatusCode: 200, Header: make(http.Header), Body: io.NopCloser(strings.NewReader("test")), Request: r}
			if count == 1 {
				res.StatusCode = 302
				res.Header.Set("Location", dest)
			}
			return res, nil
		})
		_, err := downloadWith(context.Background(), "https://one.example.invalid/secret/token?k=private", tr)
		if strings.HasPrefix(dest, "http:") {
			if count != 1 || err == nil || strings.Contains(err.Error(), "secret") {
				t.Fatal("downgrade or secret in error")
			}
		} else if count != 2 || err != nil {
			t.Fatal("redirect failed")
		}
	}
	for _, label := range []string{uuid, "custom.example.org", "node @ server", "192.0.2.100", "token=secret", "https://example.invalid/"} {
		if displayName(label, "") != "" {
			t.Fatal("sensitive label")
		}
	}
}

func TestEmojiLabels(t *testing.T) {
	a := testApp(t)
	const name = "🇭🇰 香港 🚀 👩🏽‍💻"
	data := testLink("127.0.0.1:40001", url.PathEscape(name))
	nodes, err := a.t.parse(context.Background(), []byte(data), true)
	if err != nil || len(nodes) != 1 || nodes[0].Name != name {
		t.Fatalf("label lost after import: %v", err)
	}
	if displayName("\u202e"+name+"\n", "") != name {
		t.Error("unsafe controls or broken emoji")
	}
}
