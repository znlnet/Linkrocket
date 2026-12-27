//go:build darwin || linux

package main

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"time"
)

const (
	releaseAPI   = "https://api.github.com/repos/znlnet/Linkrocket/releases/latest"
	releaseFiles = "https://github.com/znlnet/Linkrocket/releases/download/"
	maxPackage   = 180 << 20
)

var (
	versionPattern   = regexp.MustCompile(`^(0|[1-9][0-9]{0,3})\.(0|[1-9][0-9]?)\.(0|[1-9][0-9]?)$`)
	errMetadata      = errors.New("未找到匹配的 Linkrocket 正式版和校验信息，请稍后重试。")
	errIntegrity     = errors.New("安装包长度或 SHA-256 校验失败，已丢弃下载。")
	errUpdateNetwork = errors.New("无法连接 GitHub，请检查网络或切换节点后重试。")
)

func versionNumber(v string) (int, bool) {
	m := versionPattern.FindStringSubmatch(v)
	if m == nil {
		return 0, false
	}
	n := 0
	for _, field := range m[1:] {
		value, _ := strconv.Atoi(field)
		n = n*100 + value
	}
	return n, true
}

type githubPublisher struct{ ID int64 }

const actionsBot = 41898282

type releaseAsset struct {
	Uploader githubPublisher
	State    string
	Name     string
	Size     int64
	Digest   string
	URL      string `json:"browser_download_url"`
}
type macRelease struct {
	Author            githubPublisher
	Tag               string `json:"tag_name"`
	Draft, Prerelease bool
	Assets            []releaseAsset
}

func (r macRelease) selectAsset(current, arch string) (*releaseAsset, error) {
	v, ok := strings.CutPrefix(r.Tag, "linkrocket-v")
	next, valid := versionNumber(v)
	installed, known := versionNumber(current)
	if !ok || !valid || !known || r.Draft || r.Prerelease || r.Author.ID != actionsBot {
		return nil, errMetadata
	}
	if next <= installed {
		return nil, nil
	}
	cpu := map[string]string{"arm64": "arm64", "amd64": "x86_64"}[arch]
	if cpu == "" {
		return nil, errMetadata
	}
	name := "Linkrocket-" + v + "-macOS-" + cpu + ".zip"
	for _, a := range r.Assets {
		if a.Name != name {
			continue
		}
		digest, ok := strings.CutPrefix(a.Digest, "sha256:")
		if a.Uploader.ID != actionsBot || a.State != "uploaded" || !ok || len(digest) != 64 || a.URL != releaseFiles+r.Tag+"/"+name || a.Size <= 0 || a.Size > maxPackage {
			return nil, errMetadata
		}
		if _, err := hex.DecodeString(digest); err != nil {
			return nil, errMetadata
		}
		return &a, nil
	}
	return nil, errMetadata
}

func updateRedirect(req *http.Request, via []*http.Request) error {
	req.Header.Del("Referer")
	u := req.URL
	if len(via) == 0 || len(via) >= 4 || via[0].URL.Host != "github.com" || u.Scheme != "https" || u.User != nil {
		return errMetadata
	}
	switch u.Host {
	case "release-assets.githubusercontent.com", "objects.githubusercontent.com":
		return nil
	}
	return errMetadata
}

func updateGET(ctx context.Context, c *http.Client, address string) (*http.Response, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, errMetadata
	}
	req.Header.Set("User-Agent", "Linkrocket-macOS")
	if address == releaseAPI {
		req.Header.Set("Accept", "application/vnd.github+json")
	}
	resp, err := c.Do(req)
	if err != nil {
		return nil, errUpdateNetwork
	}
	if resp.StatusCode == http.StatusOK {
		return resp, nil
	}
	resp.Body.Close()
	switch resp.StatusCode {
	case 404:
		return nil, errMetadata
	case 403, 429:
		return nil, errors.New("GitHub 暂时限制访问，请稍后再试。")
	}
	return nil, errUpdateNetwork
}

func latestMac(ctx context.Context, c *http.Client, current, arch string) (string, *releaseAsset, error) {
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	resp, err := updateGET(ctx, c, releaseAPI)
	if err != nil {
		return "", nil, err
	}
	defer resp.Body.Close()
	const limit = 1 << 20
	raw, err := io.ReadAll(io.LimitReader(resp.Body, limit+1))
	var r macRelease
	if err != nil || len(raw) > limit || json.Unmarshal(raw, &r) != nil {
		return "", nil, errMetadata
	}
	asset, err := r.selectAsset(current, arch)
	return strings.TrimPrefix(r.Tag, "linkrocket-v"), asset, err
}

// A unique private temporary directory avoids overwriting an existing download.
// Only the verified file goes to the installation step.
func (a *releaseAsset) download(ctx context.Context, c *http.Client, root string, mark func(string) error) (string, error) {
	ctx, cancel := context.WithTimeout(ctx, 10*time.Minute)
	defer cancel()
	resp, err := updateGET(ctx, c, a.URL)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()
	if resp.ContentLength >= 0 && resp.ContentLength != a.Size {
		return "", errIntegrity
	}
	storage := errors.New("无法安全保存安装包，请检查磁盘空间和权限。")
	dir, err := os.MkdirTemp(root, "Linkrocket-")
	if err != nil {
		return "", storage
	}
	keep := false
	defer func() {
		if !keep {
			os.RemoveAll(dir)
		}
	}()
	part := filepath.Join(dir, "download.part")
	f, err := os.OpenFile(part, os.O_CREATE|os.O_EXCL|os.O_WRONLY, 0600)
	if err != nil {
		return "", storage
	}
	h := sha256.New()
	n, copyErr := io.Copy(io.MultiWriter(f, h), io.LimitReader(resp.Body, a.Size+1))
	closeErr := f.Close()
	if copyErr != nil {
		return "", errors.New("下载中断，已清理临时文件。请重新检查更新。")
	}
	if closeErr != nil {
		return "", storage
	}
	if n != a.Size || !strings.EqualFold(a.Digest, "sha256:"+hex.EncodeToString(h.Sum(nil))) {
		return "", errIntegrity
	}
	path := filepath.Join(dir, a.Name)
	if mark(part) != nil || os.Rename(part, path) != nil {
		return "", storage
	}
	keep = true
	return path, nil
}

// Only the native confirmation dialog can approve the already validated asset.
// Responses share the menu's single pipe writer. Network I/O never holds App.mu.
func (a *App) runUpdate(ctx context.Context, viaProxy bool, events chan<- updateEvent, approval <-chan bool) {
	transport := &http.Transport{DisableCompression: true}
	if viaProxy {
		transport.Proxy = http.ProxyURL(&url.URL{Scheme: "http", Host: proxyAddr})
	}
	defer transport.CloseIdleConnections()
	c := &http.Client{Transport: transport, CheckRedirect: updateRedirect}
	a.updateFlow(ctx, c, events, approval)
}

func (a *App) updateFlow(ctx context.Context, c *http.Client, events chan<- updateEvent, approval <-chan bool) {
	notify := func(msg string) {
		select {
		case events <- updateEvent{line: msg}:
		case <-ctx.Done():
		}
	}
	next, asset, err := latestMac(ctx, c, a.macVersion, runtime.GOARCH)
	if err != nil {
		notify("^E" + err.Error())
		return
	}
	if asset == nil {
		notify("^I当前版本 " + a.macVersion + "，没有更新的版本。")
		return
	}
	notify(fmt.Sprintf("^F发现 Linkrocket %s，当前版本 %s。安装包约 %.1f MB，使用临时签名，未经 Apple 公证。确认后下载并校验，断开代理，自动替换并重启 Linkrocket。重启后保持断开，macOS 可能要求确认打开。", next, a.macVersion, float64(asset.Size)/(1<<20)))
	select {
	case <-ctx.Done():
		return
	case ok := <-approval:
		if !ok {
			notify("^X")
			return
		}
	}
	notify("^D")
	path, err := asset.download(ctx, c, "", markUpdate)
	if err != nil {
		notify("^E" + err.Error())
		return
	}
	notify("^B")
	plan, err := prepareUpdate(ctx, path, next, a.t.Dir)
	os.RemoveAll(filepath.Dir(path))
	if err != nil {
		notify("^E" + err.Error())
		return
	}
	select {
	case events <- updateEvent{line: "^P", ready: plan}:
	case <-ctx.Done():
		plan.cancel()
	}
}
