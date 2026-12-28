package main

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
)

// Offline data produced by macos/rules.py from the locked upstream files.
const presetDigest = "64c8d5eace214d986ea32d018159f70fa9ff8fd02e50d14f3659becc0aa2050b"

var badPreset = errors.New("分流规则不完整，请重新安装应用")

type ruleBlock struct{ Kind, Key, Dest string }
type routingProfile struct {
	Title, Final string
	Count        int
	Rules        []ruleBlock
	Skipped      map[string]int
}
type supplementalBlock struct {
	Kind, Dest string
	Values     json.RawMessage
}

type preset struct {
	Enhanced []supplementalBlock
	Profiles map[string]routingProfile
	Groups   map[string]string
	Sets     map[string]json.RawMessage
}

func readPreset(path string) (*preset, error) {
	b, e := os.ReadFile(path)
	if e != nil || fmt.Sprintf("%x", sha256.Sum256(b)) != presetDigest {
		return nil, badPreset
	}
	p := new(preset)
	if json.Unmarshal(b, p) != nil || len(p.Profiles) != 14 || len(p.Groups) != 17 || !p.hasEnhancement() {
		return nil, badPreset
	}
	return p, nil
}
func (p *preset) hasEnhancement() bool {
	if p == nil || len(p.Enhanced) != 2 {
		return false
	}
	for i, dest := range []string{"direct", "proxy"} {
		b := p.Enhanced[i]
		if b.Kind != "domain" || b.Dest != dest || len(b.Values) <= 2 || b.Values[0] != '[' {
			return false
		}
	}
	return true
}

func (p *preset) metadata() object {
	if p == nil {
		return nil
	}
	choices := object{}
	for k, v := range p.Profiles {
		choices[k] = object{"title": v.Title, "count": v.Count, "skipped": v.Skipped, "final": v.Final}
	}
	return object{"choices": choices, "groups": p.Groups, "enhancedAvailable": p.hasEnhancement()}
}
func (p Policy) profile() string {
	if p.Preset == "" {
		return "sr_cnip_ad"
	}
	return p.Preset
}
func (p Policy) validate(book *preset) error {
	if p.Enhanced && !book.hasEnhancement() {
		return badPreset
	}
	if book == nil {
		if p.Preset != "" || len(p.Groups) > 0 {
			return badPreset
		}
		return nil
	}
	if _, ok := book.Profiles[p.profile()]; !ok {
		return errors.New("请选择有效的分流方案")
	}
	for group, dest := range p.Groups {
		if book.Groups[group] == "" {
			return invalid
		}
		if dest == "direct" || dest == "proxy" {
			continue
		}
		var key []string
		if len(dest) > 2048 || json.Unmarshal([]byte(dest), &key) != nil || len(key) != 2 {
			return invalid
		}
	}
	return nil
}

// Profile IDs and names never become Xray tags. If a pinned node disappears,
// keep that group on the selected proxy rather than silently routing it directly.
func groupNode(c Config, dest string) *Node {
	var key []string
	if json.Unmarshal([]byte(dest), &key) != nil || len(key) != 2 {
		return nil
	}
	return c.node(key[0], key[1])
}
