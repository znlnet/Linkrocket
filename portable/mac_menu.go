//go:build darwin || linux

package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"time"
)

const (
	menuRunning = 1 << iota
	menuSelected
	menuLegacy
	menuSmart
	menuPaused
	menuHold
	menuNoTCP
)

// The Cocoa host uses private pipes so controls work while WebKit is
// suspended. Only display labels and per-snapshot menu IDs cross into the native menu.
func (a *App) menuFlags(legacy bool) int {
	flags := 0
	if a.c.DisableTCP {
		flags |= menuNoTCP
	}
	if a.run != nil {
		flags |= menuRunning
	}
	if a.c.current() != nil {
		flags |= menuSelected
	}
	if legacy && !a.c.LegacyRestored {
		flags |= menuLegacy
	}
	if a.c.Smart {
		flags |= menuSmart
	}
	if a.standby != nil {
		flags |= menuPaused
	}
	if a.hold && (a.run != nil || a.standby != nil) {
		flags |= menuHold
	}
	return flags
}

type menuCommand struct {
	op  byte
	key [32]byte
}

func readMenuCommands(ctx context.Context, in io.Reader, commands chan<- *menuCommand) {
	defer close(commands)
	var code [1]byte
	for {
		if _, err := io.ReadFull(in, code[:]); err != nil {
			return
		}
		c := &menuCommand{op: code[0]}
		if c.op == 'R' || c.op == 'N' {
			if _, err := io.ReadFull(in, c.key[:]); err != nil {
				clear(c.key[:])
				return
			}
		}
		select {
		case commands <- c:
		case <-ctx.Done():
			clear(c.key[:])
			return
		}
	}
}

func (a *App) menuAction(ctx context.Context, c *menuCommand, legacy string) error {
	switch c.op {
	case 'S', 'G':
		return a.handle(ctx, Action{Op: "smart", Value: c.op == 'S'})
	case 'C':
		return a.handle(ctx, Action{Op: "start"})
	case 'D':
		return a.handle(ctx, Action{Op: "stop"})
	case 'X':
		// The host has already restored the previous proxy settings.
		a.hold = false
		a.stop()
		return nil
	case 'W':
		started := a.run == nil
		if started {
			if err := a.handle(ctx, Action{Op: "start"}); err != nil {
				return err
			}
		}
		if err := a.handle(ctx, Action{Op: "browser"}); err != nil {
			if started {
				a.stop()
			}
			return err
		}
		return nil
	case 'B':
		return a.handle(ctx, Action{Op: "browser"})
	case 'R':
		defer clear(c.key[:])
		return a.restoreMacProfiles(legacy, c.key[:])
	default:
		return errors.New("无法识别菜单操作")
	}
}

// IDs are random for each snapshot. A click on an outdated menu must never
// select whichever node happens to have the same position after a refresh.
type nodeMenu struct {
	revision uint64
	actions  map[string]Action
}

func (menu *nodeMenu) snapshot(a *App) string {
	if menu.actions != nil && menu.revision == a.menuRevision {
		return ""
	}
	first := menu.actions == nil
	menu.revision = a.menuRevision
	menu.actions = make(map[string]Action)
	count := 0
	for _, p := range a.c.Profiles {
		count += len(p.Nodes)
	}
	if first && count == 0 {
		return ""
	}
	var b strings.Builder
	b.WriteString("#\n")
	seen := make(map[string]int)
	index := 0
	for i := range a.c.Profiles {
		p := &a.c.Profiles[i]
		for j := range p.Nodes {
			n := &p.Nodes[j]
			if count > 30 && index%30 == 0 {
				fmt.Fprintf(&b, ":%d – %d\n", index+1, min(index+30, count))
			}
			index++
			token := id()
			menu.actions[token] = Action{Op: "select", ID: p.ID, Tag: n.Name}
			label := displayName(n.Name, n.Host)
			if label == "" {
				label = "VLESS"
			}
			seen[label]++
			if seen[label] > 1 {
				label = fmt.Sprintf("%s · %d", label, seen[label])
			}
			if n.Star {
				label = "★ " + label
			}
			mark := '0'
			if a.c.Source == p.ID && a.c.Tag == n.Name {
				mark = '1'
			}
			fmt.Fprintf(&b, ">%c%s%s\n", mark, token, label)
		}
	}
	b.WriteString(".\n")
	return b.String()
}

func (menu *nodeMenu) selectNode(ctx context.Context, a *App, token string) error {
	action, ok := menu.actions[token]
	if !ok || menu.revision != a.menuRevision {
		return errors.New("节点列表已更新，请重新选择")
	}
	return a.handle(ctx, action)
}

// Native feedback is separate from user actions. The Cocoa host sends
// 'h' only when its own endpoints are in effect and pause is enabled.
func (a *App) macProxyFeedback(op byte) bool {
	if a.c.DisableTCP && (op == 'h' || op == 'y') {
		op = 'n'
	}
	switch op {
	case 'h', 'y':
		a.systemProxy = "active"
	case 'n':
		a.systemProxy = "local"
	case 'a':
		a.systemProxy = "auto"
	default:
		return false
	}
	a.hold = op == 'h' && (a.run != nil || a.standby != nil)
	if !a.hold && a.standby != nil {
		a.stop()
	}
	return true
}

func (a *App) serveMacMenu(ctx context.Context, in io.Reader, out io.Writer, legacy string) {
	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	fi, e := os.Lstat(legacy)
	hasLegacy := e == nil && fi.Mode().IsRegular()
	commands := make(chan *menuCommand)
	go readMenuCommands(ctx, in, commands)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	last := -1
	var menu nodeMenu
	for {
		a.mu.Lock()
		_ = a.handle(ctx, Action{Op: "state"})
		flags := a.menuFlags(hasLegacy)
		rows := menu.snapshot(a)
		a.mu.Unlock()
		if rows != "" {
			if _, err := io.WriteString(out, rows); err != nil {
				return
			}
		}
		if flags != last {
			if _, e := fmt.Fprintf(out, "@%d\n", flags); e != nil {
				return
			}
			last = flags
		}
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
		case <-a.updates:
			// Flutter may ask to check, but cannot specify a URL, approve an
			// installation or select a destination. The Mac host owns Sparkle.
			if _, err := io.WriteString(out, "^U\n"); err != nil {
				return
			}
		case c, ok := <-commands:
			if !ok {
				return
			}
			a.mu.Lock()
			var err error
			// Native system settings are acknowledged independently of menu actions.
			if a.macProxyFeedback(c.op) {
				a.mu.Unlock()
				continue
			}
			notice := ""
			if c.op == 'T' {
				n := a.c.current()
				if n == nil {
					err = invalid
				} else {
					node := *n
					source := a.c.Source
					a.mu.Unlock()
					var standard bool
					notice, standard, err = probeTransport(ctx, a.t, node, checkURL, nil)
					a.mu.Lock()
					current := a.c.current()
					if current == nil || a.c.Source != source || a.c.Tag != node.Name || string(current.Raw) != string(node.Raw) {
						err = errors.New("检测期间节点发生变化，请重新检测。")
					} else if err != nil {
						err = errors.New(transportName(node) + " · " + err.Error())
					} else {
						notice = transportName(node) + " · " + notice
						if standard {
							err = a.rememberStandardWS()
							if err == nil {
								notice += " 已为此节点记住普通 WebSocket 握手，下次连接生效。"
							}
						}
					}
				}
			} else if c.op == 'N' {
				err = menu.selectNode(ctx, a, string(c.key[:]))
			} else {
				err = a.menuAction(ctx, c, legacy)
			}
			last = a.menuFlags(hasLegacy)
			a.mu.Unlock()
			// Only fixed user-facing errors from menuAction are returned.
			mark, message := "=", ""
			if err != nil {
				mark, message = "-", err.Error()
			} else if c.op == 'T' {
				mark, message = "+", notice
			} else if c.op == 'R' {
				mark, message = "+", "已恢复旧版配置，原文件已保留"
			}
			if _, e := fmt.Fprintf(out, "%s%d %s\n", mark, last, message); e != nil {
				return
			}
		}
	}
}
