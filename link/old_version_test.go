package main

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/client"
	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

// buildHelper010 builds the published helper 0.1.0 from its tag.
func buildHelper010(t *testing.T) string {
	t.Helper()
	if exec.Command("git", "rev-parse", "--verify", "link-v0.1.0").Run() != nil {
		t.Skip("no tag link-v0.1.0 here (a clone without tags?)")
	}
	dir := t.TempDir()
	run := func(in []byte, where, name string, args ...string) []byte {
		cmd := exec.Command(name, args...)
		cmd.Dir, cmd.Stdin = where, bytes.NewReader(in)
		cmd.Env = append(os.Environ(), "CGO_ENABLED=0")
		var out, errOut bytes.Buffer
		cmd.Stdout, cmd.Stderr = &out, &errOut
		if err := cmd.Run(); err != nil {
			t.Fatalf("%s %v: %v\n%s", name, args, err, errOut.String())
		}
		return out.Bytes()
	}
	// This test runs in link/, and git archive takes the same folder from the tag.
	run(run(nil, ".", "git", "archive", "link-v0.1.0"), dir, "tar", "-x")
	bin := filepath.Join(dir, "helper010")
	run(nil, dir, filepath.Join(runtime.GOROOT(), "bin", "go"), "build", "-o", bin, ".")
	if got := string(run(nil, dir, bin, "version")); got != "neoquest-link 0.1.0 (proto v1)\n" {
		t.Fatalf("built the wrong helper: %q", got)
	}
	return bin
}

func helloLine(v int, cleared []string) string {
	b, _ := json.Marshal(map[string]any{"t": "hello", "v": v, "name": "Ann", "cleared": cleared})
	return string(b) + "\n"
}

// errorCode returns the code of the first error among the lines a helper gave its game.
func errorCode(out string) string {
	for _, line := range strings.Split(out, "\n") {
		var m proto.ServerMessage
		if json.Unmarshal([]byte(line), &m) == nil && m.Type == "error" {
			return m.Code
		}
	}
	return ""
}

// Both sides read "version", and not that a message was broken, when one of them still has 0.1.0.
func TestHelper010(t *testing.T) {
	old := buildHelper010(t)
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	t.Run("new player, old server", func(t *testing.T) {
		srv := exec.CommandContext(ctx, old, "serve", "--addr", "127.0.0.1:0", "--exit-on-stdin-eof")
		stdin, _ := srv.StdinPipe()
		stdout, _ := srv.StdoutPipe()
		if err := srv.Start(); err != nil {
			t.Fatal(err)
		}
		defer func() { _ = stdin.Close(); _ = srv.Wait() }()
		buf := make([]byte, 200)
		n, _ := stdout.Read(buf)
		url := regexp.MustCompile(`ws://\S+`).FindString(string(buf[:n]))

		inR, inW := io.Pipe()
		var out, errOut bytes.Buffer
		done := make(chan struct{})
		go func() {
			_ = client.RunBridge(ctx, inR, &out, &errOut, client.BridgeOptions{})
			close(done)
		}()
		_, _ = io.WriteString(inW, `{"url":"`+url+`"}`+"\n"+helloLine(proto.Version, proto.ClearedEntries(deck.Lessons())))
		select {
		case <-done: // 0.1.0 closes the connection after "version"
		case <-time.After(3 * time.Second): // but not after "bad_message"
		}
		_ = inW.Close()
		<-done
		if got := errorCode(out.String()); got != "version" {
			t.Errorf("a player with every lesson: got %q, want version\n%s", got, out.String())
		}
	})

	t.Run("old helper, new server", func(t *testing.T) {
		srv, err := server.Start(server.Config{Addr: "127.0.0.1:0"})
		if err != nil {
			t.Fatal(err)
		}
		defer srv.Shutdown(context.Background())
		for name, hello := range map[string]string{
			"old game": helloLine(1, []string{"1.1", "1.2", "1.3", "1.4", "1.5"}),
			"new game": helloLine(proto.Version, proto.ClearedEntries(deck.Lessons())),
		} {
			cmd := exec.CommandContext(ctx, old, "connect")
			stdin, _ := cmd.StdinPipe()
			var out bytes.Buffer
			cmd.Stdout = &out
			if err := cmd.Start(); err != nil {
				t.Fatal(err)
			}
			_, _ = io.WriteString(stdin, `{"url":"ws://`+srv.Addr()+`/v1/duel"}`+"\n"+hello)
			_ = cmd.Wait() // both end the connection
			_ = stdin.Close()
			if got := errorCode(out.String()); got != "version" {
				t.Errorf("%s: got %q, want version\n%s", name, got, out.String())
			}
		}
	})
}
