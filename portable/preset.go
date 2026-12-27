package main

import (
	"crypto/sha256"
	"encoding/json"
	"errors"
	"fmt"
	"os"
)

// Offline data produced by macos/rules.py from the locked upstream files.
const presetDigest = "33a00e5c3502d8c24d4d6028aaf784587c73d2385eac77d4306d383e12b873f1"

var badPreset = errors.New("分流规则不完整，请重新安装应用")

type ruleBlock struct{ Kind, Key, Dest string }
type routingProfile struct {
	Title, Final string
	Count        int
	Rules        []ruleBlock
	Skipped      map[string]int
}
type preset struct {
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
	if json.Unmarshal(b, p) != nil || len(p.Profiles) != 14 || len(p.Groups) != 17 {
		return nil, badPreset
	}
	return p, nil
}
func (p *preset) metadata() object {
	if p == nil {
		return nil
	}
	choices := object{}
	for k, v := range p.Profiles {
		choices[k] = object{"title": v.Title, "count": v.Count, "skipped": v.Skipped, "final": v.Final}
	}
	return object{"choices": choices, "groups": p.Groups}
}
func (p Policy) profile() string {
	if p.Preset == "" {
		return "sr_cnip_ad"
	}
	return p.Preset
}
func (p Policy) validate(book *preset) error {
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
