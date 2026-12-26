package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"os"
	"os/signal"
	"syscall"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/client"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

const buildVersion = "0.1.0-dev"

func main() {
	if len(os.Args) < 2 {
		usage()
		os.Exit(2)
	}
	sub := os.Args[1]
	args := os.Args[2:]

	var err error
	switch sub {
	case "serve":
		err = runServe(args)
	case "connect":
		err = runConnect(args)
	case "bot":
		err = runBot(args)
	case "version":
		fmt.Printf("neoquest-link %s (proto v%d)\n", buildVersion, proto.Version)
	default:
		usage()
		os.Exit(2)
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "error: %v\n", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: neoquest-link <serve|connect|bot|version> [flags]")
}

func runServe(args []string) error {
	fs := flag.NewFlagSet("serve", flag.ContinueOnError)
	addr := fs.String("addr", "127.0.0.1:8787", "listen address")
	lan := fs.Bool("lan", false, "enable TLS 1.3 with ephemeral pinned certificate for LAN play")
	behindProxy := fs.Bool("behind-tls-proxy", false, "indicate a same-machine TLS terminator on loopback (plaintext still requires loopback IP)")
	trustProxy := fs.Bool("trust-proxy-header", false, "trust X-Forwarded-For header for per-IP limits")
	maxMsgBytes := fs.Int64("max-msg-bytes", proto.MaxMessageBytes, "max inbound message size in bytes")
	maxMsgsPerSec := fs.Int("max-msgs-per-sec", 30, "max inbound messages per second per socket")
	maxJoinPerMin := fs.Int("max-join-per-min", 10, "max join attempts per minute per IP")
	maxConnsPerIP := fs.Int("max-conns-per-ip", 10, "max concurrent sockets per IP")
	maxRooms := fs.Int("max-rooms", 500, "max concurrent rooms")
	waitTimeout := fs.Duration("waiting-room-timeout", 10*time.Minute, "waiting room timeout")
	idleTimeout := fs.Duration("idle-room-timeout", 30*time.Minute, "idle room timeout")
	exitOnEOF := fs.Bool("exit-on-stdin-eof", false, "shut down cleanly when stdin reaches EOF (for parent supervision)")

	if err := fs.Parse(args); err != nil {
		return err
	}

	listenAddr := *addr
	if *lan && (listenAddr == "127.0.0.1:8787" || listenAddr == "auto:0") {
		ip, err := server.DetectPrivateIP()
		if err != nil {
			if listenAddr == "auto:0" {
				return fmt.Errorf("no private network found: %w", err)
			}
		} else if listenAddr == "auto:0" {
			listenAddr = ip + ":0"
		} else {
			listenAddr = ip + ":8787"
		}
	}

	srv, err := server.Start(server.Config{
		Addr:               listenAddr,
		LAN:                *lan,
		BehindTLSProxy:     *behindProxy,
		TrustProxyHeader:   *trustProxy,
		MaxMessageBytes:    *maxMsgBytes,
		MaxMsgsPerSec:      *maxMsgsPerSec,
		MaxJoinPerMin:      *maxJoinPerMin,
		MaxConnsPerIP:      *maxConnsPerIP,
		MaxRooms:           *maxRooms,
		WaitingRoomTimeout: *waitTimeout,
		IdleRoomTimeout:    *idleTimeout,
		LogWriter:          os.Stderr,
	})
	if err != nil {
		return err
	}

	if *lan {
		fmt.Printf("invite: %s\n", srv.LANInvite())
	} else {
		fmt.Printf("listening: ws://%s/v1/duel\n", srv.Addr())
	}

	sigCh := make(chan os.Signal, 1)
	signal.Notify(sigCh, syscall.SIGINT, syscall.SIGTERM)
	eofCh := make(chan struct{})
	if *exitOnEOF {
		go func() {
			_, _ = io.Copy(io.Discard, os.Stdin)
			close(eofCh)
		}()
	}
	select {
	case <-sigCh:
	case <-eofCh:
	}

	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	return srv.Shutdown(ctx)
}

func runConnect(args []string) error {
	fs := flag.NewFlagSet("connect", flag.ContinueOnError)
	if err := fs.Parse(args); err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	return client.RunBridge(ctx, os.Stdin, os.Stdout, os.Stderr, client.BridgeOptions{})
}

func runBot(args []string) error {
	fs := flag.NewFlagSet("bot", flag.ContinueOnError)
	skill := fs.Int("skill", 3, "bot skill level 1..5")
	mode := fs.String("mode", "normal", "match mode: normal or hardcore")
	name := fs.String("name", "", "bot nickname")
	host := fs.Bool("host", false, "create a room instead of joining")
	if err := fs.Parse(args); err != nil {
		return err
	}
	m := duel.ModeNormal
	if *mode == "hardcore" {
		m = duel.ModeHardcore
	}
	ctx, stop := signal.NotifyContext(context.Background(), syscall.SIGINT, syscall.SIGTERM)
	defer stop()
	res, err := client.RunBotFromStdin(ctx, os.Stdin, client.BotConfig{
		Skill: *skill,
		Mode:  m,
		Name:  *name,
		Host:  *host,
	})
	if err != nil {
		return err
	}
	fmt.Fprintf(os.Stderr, "bot finished: result=%s reason=%s duration=%s\n", res.Result, res.Reason, res.Duration.Round(time.Millisecond))
	return nil
}
