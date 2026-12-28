package main

import (
	"encoding/base64"
	"errors"
	"regexp"
	"strings"
)

const maxSize = 2 << 20
const maxNodes = 512

var (
	unsafeName = regexp.MustCompile("(?i)@|://|[a-z0-9_-]+\\.[a-z]{2,}\\b|(?:[0-9]{1,3}\\.){3}[0-9]{1,3}|[a-z0-9_-]{24,}|(?:token|uuid|password|auth|key)=")
)

func displayName(label, host string) string {
	label = clean(label)
	if unsafeName.MatchString(label) || (host != "" && strings.Contains(strings.ToLower(label), strings.ToLower(host))) {
		return ""
	}
	return label
}

func trimText(s string) string {
	return strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(s), "\ufeff"))
}

func decodeText(s string) (string, bool) {
	s = strings.Join(strings.Fields(s), "")
	if s == "" {
		return "", false
	}
	for _, enc := range []*base64.Encoding{base64.StdEncoding, base64.RawStdEncoding, base64.URLEncoding, base64.RawURLEncoding} {
		if b, e := enc.DecodeString(s); e == nil {
			return trimText(string(b)), true
		}
	}
	return "", false
}

// Read only lists of share links. Never follow URLs embedded in the list.
func subscriptionText(data []byte) (string, error) {
	if len(data) > maxSize {
		return "", errors.New("订阅文件超过 2 MiB")
	}
	s := trimText(string(data))
	if s == "" {
		return "", errors.New("订阅内容为空，请检查有效期")
	}
	if strings.HasPrefix(s, "<") {
		return "", errors.New("订阅返回了网页，请使用客户端订阅地址")
	}
	s = strings.ReplaceAll(s, "\r", "\n")
	lines := strings.Split(s, "\n")
	keep := lines[:0]
	for _, l := range lines {
		l = trimText(l)
		if l != "" && !strings.HasPrefix(l, "#") && !strings.HasPrefix(l, ";") {
			keep = append(keep, l)
		}
	}
	s = strings.Join(keep, "\n")
	if strings.Contains(s, "://") {
		return s, nil
	}
	if len(keep) > 1 {
		var decoded []string
		for _, line := range keep {
			raw, ok := decodeText(line)
			if !ok || !strings.HasPrefix(strings.ToLower(raw), "vless://") {
				decoded = nil
				break
			}
			decoded = append(decoded, raw)
		}
		if len(decoded) > 0 {
			return strings.Join(decoded, "\n"), nil
		}
	}
	if raw, ok := decodeText(s); ok {
		return strings.ReplaceAll(raw, "\r", "\n"), nil
	}
	return s, nil
}
