package main

import (
	"encoding/json"
	"strings"
)

// Only explicitly registered adapters can be imported or used by the main
// route, a policy group or a diagnostic. Existing profiles predate Protocol.
type outboundAdapter func(object, Node)

var nodeAdapters = map[string]outboundAdapter{
	"vless": func(ob object, n Node) { webSocketTLS(ob, n.StandardWS) },
}

func enabledProtocol(kind string) bool { return nodeAdapters[kind] != nil }
func supportedLink(line string) bool {
	scheme, _, ok := strings.Cut(line, "://")
	return ok && enabledProtocol(strings.ToLower(scheme))
}
func (n Node) kind() string {
	if n.Protocol == "" {
		return "vless"
	}
	return n.Protocol
}
func (n Node) tcp() bool { return enabledProtocol(n.kind()) && n.Host != "" && n.Port != "" }
func (n Node) outbound(tag string) (object, error) {
	var ob object
	adapter := nodeAdapters[n.kind()]
	if adapter == nil || json.Unmarshal(n.Raw, &ob) != nil || ob["protocol"] != n.kind() {
		return nil, invalid
	}
	adapter(ob, n)
	ob["tag"] = tag
	return ob, nil
}
