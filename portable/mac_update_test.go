//go:build darwin || linux

package main

import (
	"bufio"
	"context"
	"crypto/sha256"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func updateFixture() macRelease {
	r := macRelease{Author: githubPublisher{actionsBot}, Tag: "linkrocket-v0.2.10"}
	for _, cpu := range []string{"arm64", "x86_64"} {
		name := "Linkrocket-0.2.10-macOS-" + cpu + ".zip"
		r.Assets = append(r.Assets, releaseAsset{State: "uploaded", Uploader: githubPublisher{actionsBot}, Name: name, URL: releaseFiles + r.Tag + "/" + name, Size: 4, Digest: fmt.Sprintf("sha256:%x", sha256.Sum256([]byte("test")))})
	}
	return r
}

func TestUpdateVersion(t *testing.T) {
	if _, ok := versionNumber(strings.TrimSpace(macVersion)); !ok {
		t.Fatal("bad build version")
	}
	for arch, want := range map[string]string{"arm64": "arm64", "amd64": "x86_64"} {
		a, err := updateFixture().selectAsset("0.2.9", arch)
		if err != nil || !strings.HasSuffix(a.Name, want+".zip") {
			t.Fatal(arch, err)
		}
	}
	for _, v := range []string{"0.2.10", "0.3.0", "1.0.0"} {
		if a, err := updateFixture().selectAsset(v, "arm64"); err != nil || a != nil {
			t.Fatal("offered a downgrade", v)
		}
	}
	for _, mutate := range []func(*macRelease){
		func(r *macRelease) { r.Tag = "v5.9.15" },
		func(r *macRelease) { r.Tag += "\n" },
		func(r *macRelease) { r.Tag += "-rc.1" },
		func(r *macRelease) { r.Draft = true },
		func(r *macRelease) { r.Author.ID = 1 },
		func(r *macRelease) { r.Assets[0].Uploader.ID = 1 },
		func(r *macRelease) { r.Assets[0].State = "new" },
		func(r *macRelease) { r.Prerelease = true },
		func(r *macRelease) { r.Assets = r.Assets[1:] },
		func(r *macRelease) { r.Assets[0].Size = maxPackage + 1 },
		func(r *macRelease) { r.Assets[0].URL = strings.Replace(r.Assets[0].URL, "znlnet", "elsewhere", 1) },
		func(r *macRelease) { r.Assets[0].Digest = "" },
		func(r *macRelease) { r.Assets[0].Digest = "sha256:" + strings.Repeat("x", 64) },
	} {
		r := updateFixture()
		mutate(&r)
		if _, err := r.selectAsset("0.2.9", "arm64"); err == nil {
			t.Fatal("bad release accepted")
		}
	}
}

func TestUpdateManualOnly(t *testing.T) {
	a := &App{macVersion: "0.2.9", updates: make(chan bool, 1)}
	for i := 0; i < 4; i++ {
		if err := a.handle(t.Context(), Action{Op: "state"}); err != nil {
			t.Fatal(err)
		}
		if a.status()["macVersion"] != "0.2.9" || len(a.updates) != 0 {
			t.Fatal("background check")
		}
	}
	if a.handle(t.Context(), Action{Op: "checkUpdate"}) != nil || <-a.updates {
		t.Fatal("check failed")
	}
	if a.handle(t.Context(), Action{Op: "checkUpdate"}) == nil {
		t.Fatal("duplicate check")
	}
	body, _ := json.Marshal(updateFixture())
	client := &http.Client{Transport: subTransport(func(req *http.Request) (*http.Response, error) {
		if req.URL.String() != releaseAPI || req.Header.Get("Authorization") != "" || req.Header.Get("Cookie") != "" || req.Method != "GET" {
			t.Error("unexpected update request")
		}
		return &http.Response{StatusCode: 200, Body: io.NopCloser(strings.NewReader(string(body)))}, nil
	})}
	ctx, cancel := context.WithTimeout(t.Context(), time.Second*3)
	defer cancel()
	events := make(chan updateEvent)
	approval := make(chan bool, 1)
	go a.updateFlow(ctx, client, events, approval)
	for _, want := range []string{"^F", "^X"} {
		select {
		case ev := <-events:
			line := ev.line
			if !strings.HasPrefix(line, want) || strings.ContainsAny(line, "\n\r") {
				t.Fatal("wrong menu response", line)
			}
			if want == "^F" {
				approval <- false
			}
		case <-ctx.Done():
			t.Fatal(ctx.Err())
		}
	}
}

func TestUpdateRedirects(t *testing.T) {
	from, _ := http.NewRequest("GET", updateFixture().Assets[0].URL, nil)
	for _, url := range []string{"http://release-assets.githubusercontent.com/resource", "https://example.invalid", "https://name@objects.githubusercontent.com/", "https://github.com/other"} {
		to, _ := http.NewRequest("GET", url, nil)
		if updateRedirect(to, []*http.Request{from}) == nil {
			t.Fatal("accepted", url)
		}
	}
	to, _ := http.NewRequest("GET", "https://release-assets.githubusercontent.com/resource", nil)
	to.Header.Set("Referer", "private")
	if updateRedirect(to, []*http.Request{from}) != nil || to.Referer() != "" {
		t.Fatal("safe redirect")
	}
}

func TestUpdateDownload(t *testing.T) {
	asset := updateFixture().Assets[0]
	for _, body := range []string{"test", "fail", "tes", "testx"} {
		dir := t.TempDir()
		client := &http.Client{Transport: subTransport(func(req *http.Request) (*http.Response, error) {
			if req.URL.String() != asset.URL {
				t.Fatal("wrong URL")
			}
			return &http.Response{StatusCode: 200, ContentLength: -1, Body: io.NopCloser(strings.NewReader(body))}, nil
		})}
		marked := false
		path, err := asset.download(t.Context(), client, dir, func(string) error { marked = true; return nil })
		if body == "test" {
			b, e := os.ReadFile(path)
			if err != nil || e != nil || filepath.Base(path) != asset.Name || string(b) != body || !marked {
				t.Fatal("missing verified file", err)
			}
		} else if entries, _ := os.ReadDir(dir); err != errIntegrity || len(entries) != 0 || marked {
			t.Fatal("unsafe download", err)
		}
	}
}

// K is a final acknowledgement from AppKit, never a general install command.
// EOF, cancellation or a failed system proxy restore must discard staging.
func TestUpdateHandoff(t *testing.T) {
	for _, last := range []string{"K", "X", ""} {
		t.Run("finish-"+last, func(t *testing.T) {
			a := &App{macVersion: "0.2.7", updates: make(chan bool, 1)}
			a.t.Dir = t.TempDir()
			ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
			defer cancel()
			in, host := io.Pipe()
			reply, out := io.Pipe()
			defer host.Close()
			defer reply.Close()
			installed, discarded := 0, 0
			fake := func(ctx context.Context, via bool, events chan<- updateEvent, approve <-chan bool) {
				events <- updateEvent{line: "^Ftest"}
				if !<-approve {
					return
				}
				events <- updateEvent{line: "^D"}
				events <- updateEvent{line: "^B"}
				events <- updateEvent{line: "^P", ready: &preparedUpdate{install: func() { installed++ }, cancel: func() { discarded++ }}}
			}
			complete := make(chan func(), 1)
			go func() { complete <- a.serveMenu(ctx, in, out, "", fake); in.Close(); out.Close() }()
			reader := bufio.NewReader(reply)
			expect := func(prefix string) {
				line, err := reader.ReadString('\n')
				if err != nil || !strings.HasPrefix(line, prefix) {
					t.Fatalf("%s: %q %v", prefix, line, err)
				}
			}
			expect("@")
			io.WriteString(host, "KU")
			expect("^C")
			expect("^F")
			io.WriteString(host, "V")
			expect("^D")
			expect("^B")
			expect("^P")
			io.WriteString(host, last)
			if last == "X" {
				expect("^E")
			}
			host.Close()
			fn := <-complete
			if installed != 0 {
				t.Fatal("installed before host exited")
			}
			if last == "K" {
				if fn == nil || discarded != 0 {
					t.Fatal("no handoff")
				}
				fn()
				if installed != 1 {
					t.Fatal("not installed once")
				}
			} else if discarded != 1 || fn != nil {
				t.Fatal("staging not discarded")
			}
		})
	}
}
