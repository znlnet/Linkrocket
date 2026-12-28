package main

import (
	"errors"
	"fmt"
	"net/netip"
	"strings"
)

// The zero value enables the bundled smart policy and ad filtering.
type Policy struct {
	Enhanced bool              `json:"enhanced,omitempty"`
	Preset   string            `json:"preset"`
	Groups   map[string]string `json:"groups"`
	Rules    []Route           `json:"rules"`
}
type Route struct {
	Match  string `json:"match"`
	Direct bool   `json:"direct"`
}

func domainName(s string) bool {
	if len(s) == 0 || len(s) > 253 {
		return false
	}
	for _, part := range strings.Split(s, ".") {
		if len(part) == 0 || len(part) > 63 || part[0] == '-' || part[len(part)-1] == '-' {
			return false
		}
		for _, b := range part {
			if !(b >= 'a' && b <= 'z' || b >= '0' && b <= '9' || b == '-') {
				return false
			}
		}
	}
	return true
}
func canonicalMatch(s string) (string, bool) {
	s = strings.ToLower(strings.TrimSpace(s))
	if ip, e := netip.ParseAddr(s); e == nil && ip.Zone() == "" {
		return ip.String(), true
	}
	if net, e := netip.ParsePrefix(s); e == nil {
		return net.Masked().String(), true
	}
	s = strings.TrimSuffix(strings.TrimPrefix(s, "*."), ".")
	if strings.Trim(s, "0123456789.") == "" || !domainName(s) {
		return "", false
	}
	return s, true
}
func (p Policy) normalized() (Policy, error) {
	if len(p.Rules) > 200 {
		return Policy{}, errors.New("最多保存 200 条分流规则")
	}
	out := Policy{Preset: p.Preset, Groups: p.Groups, Enhanced: p.Enhanced}
	seen := map[string]bool{}
	for i, r := range p.Rules {
		v, ok := canonicalMatch(r.Match)
		if !ok {
			return Policy{}, fmt.Errorf("第 %d 条规则无效，请输入域名、IP 或 CIDR 网段", i+1)
		}
		if seen[v] {
			return Policy{}, fmt.Errorf("第 %d 条规则重复", i+1)
		}
		seen[v] = true
		out.Rules = append(out.Rules, Route{v, r.Direct})
	}
	return out, nil
}
func routing(smart bool, p Policy, book *preset, choices map[string]string) (object, error) {
	rules := []object{{"type": "field", "ip": []string{"geoip:private"}, "outboundTag": "direct"}}
	strategy := "AsIs"
	if smart {
		p, err := p.normalized()
		if err != nil {
			return nil, err
		}
		strategy = "IPIfNonMatch"
		for _, r := range p.Rules {
			dest := "selected"
			if r.Direct {
				dest = "direct"
			}
			rule := object{"type": "field", "outboundTag": dest}
			if _, err := netip.ParseAddr(r.Match); err == nil || strings.Contains(r.Match, "/") {
				rule["ip"] = []string{r.Match}
			} else {
				rule["domain"] = []string{"domain:" + r.Match}
			}
			rules = append(rules, rule)
		}
		if book != nil {
			for _, b := range book.Profiles[p.profile()].Rules {
				tag := b.Dest
				if dest, ok := choices[tag]; ok {
					tag = dest
				}
				if tag == "proxy" {
					tag = "selected"
				}
				values, ok := book.Sets[b.Key]
				if !ok || (b.Kind != "domain" && b.Kind != "ip") {
					return nil, badPreset
				}
				rules = append(rules, object{"type": "field", b.Kind: values, "outboundTag": tag})
			}
		} else {
			rules = append(rules, object{"type": "field", "domain": []string{"geosite:cn"}, "outboundTag": "direct"}, object{"type": "field", "ip": []string{"geoip:cn"}, "outboundTag": "direct"})
		}
	}
	return object{"domainStrategy": strategy, "rules": rules}, nil
}

// IPIfNonMatch resolves only after every domain rule has missed. Merely
// appending more domains would let those domains beat existing IP rules.
// Preserve the original domain pass on the normal inlet, then resolve at
// the first IP rule, then use the two supplemental lists before FINAL.
// Application-specific rules retain their own LAN / reject / node order.
func enhanceRouting(route object, book *preset) error {
	if !book.hasEnhancement() {
		return badPreset
	}
	rows := route["rules"].([]object)
	ordered := make([]object, 0, len(rows)+2)
	remaining := make([]object, 0, len(rows))
	for _, r := range rows {
		if r["domain"] != nil && r["inboundTag"] == nil {
			r["inboundTag"] = []string{"client"}
			ordered = append(ordered, r)
		} else {
			remaining = append(remaining, r)
		}
	}
	ordered = append(ordered, remaining...)
	for i, tag := range []string{"direct", "selected"} {
		ordered = append(ordered, object{"type": "field", "domain": book.Enhanced[i].Values, "outboundTag": tag})
	}
	route["domainStrategy"] = "IPOnDemand"
	route["rules"] = ordered
	return nil
}
