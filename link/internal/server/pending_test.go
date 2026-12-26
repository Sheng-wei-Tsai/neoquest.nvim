package server_test

import (
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

func waitingJoiner(t *testing.T) (host, joiner *testClient, url, token string) {
	_, url, _ = startTestServer(t, server.Config{})
	host = dialWS(t, url, nil)
	hello(host, "Ann", nil)
	host.send(map[string]any{"t": "create", "mode": "normal"})
	room := host.recvUntil("room")
	joiner = dialWS(t, url, nil)
	hello(joiner, "Ben", nil)
	joiner.send(map[string]any{"t": "join", "code": room.Code})
	host.recvUntil("peer")
	return host, joiner, url, room.Token
}

// A friend waiting to be let in must be told when the host leaves, and can then host a room.
func TestHostLeavesWhileFriendWaits(t *testing.T) {
	host, joiner, _, _ := waitingJoiner(t)
	host.send(map[string]any{"t": "leave"})
	if e := joiner.recvUntil("error"); e.Code != "not_found" {
		t.Fatalf("got %+v, want not_found", e)
	}
	joiner.send(map[string]any{"t": "create", "mode": "normal"})
	joiner.recvUntil("room")
}

// A host who reconnects must see the friend still waiting, or nobody can start.
func TestHostReturnsWhileFriendWaits(t *testing.T) {
	host, joiner, url, token := waitingJoiner(t)
	_ = host.conn.CloseNow()
	time.Sleep(50 * time.Millisecond)
	back := dialWS(t, url, nil)
	hello(back, "Ann", map[string]any{"resume": token})
	if m := back.recvUntil("peer"); m.Status != "join_request" || m.Name != "Ben" {
		t.Fatalf("got %+v, want Ben's join_request", m)
	}
	back.send(map[string]any{"t": "accept", "yes": true})
	joiner.recvUntil("room")
}
