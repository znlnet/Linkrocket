//go:build darwin || linux

package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"time"
)

const (
	menuRunning = 1 << iota
	menuSelected
	menuLegacy
	menuSmart
)

// The Cocoa host uses private pipes so controls work while WebKit is
// suspended. Never send addresses, credentials or node names to the menu.
func (a *App) menuFlags(legacy bool) int {
	flags := 0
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
		if c.op == 'R' {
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
	case 'C':
		return a.handle(ctx, Action{Op: "start"})
	case 'D':
		return a.handle(ctx, Action{Op: "stop"})
	case 'B':
		return a.handle(ctx, Action{Op: "browser"})
	case 'R':
		defer clear(c.key[:])
		return a.restoreMacProfiles(legacy, c.key[:])
	default:
		return errors.New("无法识别菜单操作")
	}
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
	for {
		a.mu.Lock()
		_ = a.handle(ctx, Action{Op: "state"})
		flags := a.menuFlags(hasLegacy)
		a.mu.Unlock()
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
		case c, ok := <-commands:
			if !ok {
				return
			}
			a.mu.Lock()
			err := a.menuAction(ctx, c, legacy)
			last = a.menuFlags(hasLegacy)
			a.mu.Unlock()
			// Only fixed user-facing errors from menuAction are returned.
			mark, message := "=", ""
			if err != nil {
				mark, message = "-", err.Error()
			} else if c.op == 'R' {
				mark, message = "+", "已恢复旧版配置，原文件已保留"
			}
			if _, e := fmt.Fprintf(out, "%s%d %s\n", mark, last, message); e != nil {
				return
			}
		}
	}
}
