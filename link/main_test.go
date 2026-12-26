package main

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/client"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

func TestBotRejectsCodeFlagAndReadsCodeFromStdin(t *testing.T) {
	// Passing --code on the CLI MUST fail as an undefined flag so codes never appear in process arguments.
	if err := runBot([]string{"--code", "XK7F2A"}); err == nil || !strings.Contains(err.Error(), "flag provided but not defined") {
		t.Fatalf("expected bot --code flag to be rejected as undefined flag, got: %v", err)
	}
	if err := runConnect([]string{"--code", "XK7F2A"}); err == nil || !strings.Contains(err.Error(), "flag provided but not defined") {
		t.Fatalf("expected connect --code flag to be rejected as undefined flag, got: %v", err)
	}

	// Verify RunBotFromStdin reads {"url":...,"code":...} from stdin and joins the room.
	srv, err := server.Start(server.Config{
		Addr:         "127.0.0.1:0",
		Countdown:    20 * time.Millisecond,
		TickInterval: 20 * time.Millisecond,
	})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Shutdown(context.Background())

	wsURL := "ws://" + srv.Addr() + "/v1/duel"
	codeCh := make(chan string, 1)
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()

	hostDone := make(chan error, 1)
	go func() {
		_, err := client.RunBot(ctx, client.BotConfig{
			URL:       wsURL,
			Host:      true,
			Mode:      duel.ModeNormal,
			Skill:     5,
			TimeScale: 0.05,
			OnRoom: func(c string) {
				codeCh <- c
			},
		})
		hostDone <- err
	}()

	code := <-codeCh
	stdinLine := `{"url":"` + wsURL + `","code":"` + code + `"}` + "\n"
	res, err := client.RunBotFromStdin(ctx, strings.NewReader(stdinLine), client.BotConfig{
		Skill:     1,
		TimeScale: 0.05,
	})
	if err != nil {
		t.Fatalf("RunBotFromStdin failed: %v", err)
	}
	if res.MatchID == "" {
		t.Fatalf("expected completed match via stdin code, got %+v", res)
	}
	if herr := <-hostDone; herr != nil {
		t.Fatalf("host bot failed: %v", herr)
	}
}
