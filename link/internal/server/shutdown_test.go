package server_test

import (
	"context"
	"net"
	"sync"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

// Players connecting at the moment the server stops must neither race with shutdown nor outlive it.
func TestShutdownWhileConnecting(t *testing.T) {
	for i := 0; i < 60; i++ {
		srv, err := server.Start(server.Config{Addr: "127.0.0.1:0", MaxConnsPerIP: 100})
		if err != nil {
			t.Fatal(err)
		}
		url := "ws://" + srv.Addr() + "/v1/duel"
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		var wg sync.WaitGroup
		for j := 0; j < 8; j++ {
			wg.Add(1)
			go func() {
				defer wg.Done()
				if c, _, err := websocket.Dial(ctx, url, nil); err == nil {
					_, _, _ = c.Read(ctx) // must end when the server stops
					_ = c.CloseNow()
				}
			}()
		}
		time.Sleep(time.Duration(i%12) * 100 * time.Microsecond)
		if err := srv.Shutdown(ctx); err != nil {
			t.Fatalf("shutdown: %v", err)
		}
		wg.Wait()
		if ctx.Err() != nil {
			t.Fatal("a connection outlived the server")
		}
		cancel()
	}
}

// Someone who connects and says nothing must not hold up the host's exit.
func TestShutdownIgnoresSilentConnection(t *testing.T) {
	srv, err := server.Start(server.Config{Addr: "127.0.0.1:0"})
	if err != nil {
		t.Fatal(err)
	}
	c, err := net.Dial("tcp", srv.Addr())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	time.Sleep(100 * time.Millisecond) // let the server accept it
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if err := srv.Shutdown(ctx); err != nil {
		t.Fatalf("shutdown: %v", err)
	}
}
