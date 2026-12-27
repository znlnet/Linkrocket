package main

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestRoutingSummary(t *testing.T) {
	a := &App{c: Config{Smart: true}, book: &preset{Profiles: map[string]routingProfile{
		"sr_cnip_ad":             {Title: "国内外划分 + 去广告", Final: "proxy"},
		"sr_top500_whitelist_ad": {Title: "白名单 + 去广告", Final: "proxy"},
		"sr_top500_banlist_ad":   {Title: "黑名单 + 去广告", Final: "direct"},
	}}}
	check := func(id, title string, count int) {
		t.Helper()
		state := a.status()
		if state["routingPreset"] != id || state["routingTitle"] != title || state["customCount"] != count || state["smart"] != a.c.Smart {
			t.Fatalf("unexpected dashboard metadata: %v", state)
		}
		raw, err := json.Marshal(state)
		if err != nil || strings.Contains(string(raw), "private.invalid") {
			t.Fatal("dashboard disclosed rule contents")
		}
	}
	check("sr_cnip_ad", "国内外划分 + 去广告", 0)
	a.c.Policy = Policy{Preset: "sr_top500_whitelist_ad", Rules: []Route{{"private.invalid", true}}}
	check("sr_top500_whitelist_ad", "白名单 + 去广告", 1)
	a.c.Smart = false
	check("sr_top500_whitelist_ad", "白名单 + 去广告", 1)
	a.c.Smart = true
	a.c.Policy.Preset = "sr_top500_banlist_ad"
	check("sr_top500_banlist_ad", "黑名单 + 去广告", 1)
	a.book = nil
	a.c.Policy.Preset = ""
	check("region", "区域分流", 1)
}
