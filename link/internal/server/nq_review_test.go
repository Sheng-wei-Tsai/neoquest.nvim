package server_test

import (
	"context"
	"crypto/tls"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

func hello(c *testClient, name string, extra map[string]any) {
	m := map[string]any{"t": "hello", "v": proto.Version, "name": name, "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})}
	for k, v := range extra {
		m[k] = v
	}
	c.send(m)
	c.recvUntil("welcome")
}

func pair(t *testing.T, url string) (*testClient, *testClient, string, string) {
	a := dialWS(t, url, nil)
	hello(a, "Ann", nil)
	a.send(map[string]any{"t": "create", "mode": "normal"})
	code := a.recvUntil("room").Code
	b := dialWS(t, url, nil)
	hello(b, "Ben", nil)
	b.send(map[string]any{"t": "join", "code": code})
	a.recvUntil("peer")
	a.send(map[string]any{"t": "accept", "yes": true})
	ta := a.recvUntil("room").Token
	tb := b.recvUntil("room").Token
	return a, b, ta, tb
}

// A stranger on the Wi-Fi (no invite) who connects first must not get the invite's code.
func TestReviewStrangerClaimsInvite(t *testing.T) {
	ip, err := server.DetectPrivateIP()
	if err != nil {
		t.Skip(err)
	}
	// Simulate a remote stranger connecting from a different Wi-Fi peer IP.
	srv, url, _ := startTestServer(t, server.Config{
		Addr: ip + ":0",
		LAN:  true,
		PeerAddrFunc: func(*http.Request) string {
			return "198.51.100.77:55555"
		},
	})
	inv := srv.LANInvite()
	opts := &websocket.DialOptions{HTTPClient: &http.Client{Transport: &http.Transport{TLSClientConfig: &tls.Config{InsecureSkipVerify: true}}}}
	x := dialWS(t, url, opts)
	defer x.close()
	hello(x, "Stranger", nil)
	x.send(map[string]any{"t": "create", "mode": "normal"})
	m := x.recv()
	if m.Type != "error" || m.Code != "forbidden" {
		t.Fatalf("stranger from foreign IP was allowed to create (invite=%s): %+v", inv, m)
	}

	// Same-machine connection CAN create and gets the invite code.
	srvLocal, urlLocal, _ := startTestServer(t, server.Config{Addr: ip + ":0", LAN: true})
	invLocal := srvLocal.LANInvite()
	h := dialWS(t, urlLocal, opts)
	defer h.close()
	hello(h, "Host", nil)
	h.send(map[string]any{"t": "create", "mode": "normal"})
	r := h.recvUntil("room")
	if !strings.HasSuffix(invLocal, "."+r.Code) {
		t.Fatalf("local host creator did not get invite code: invite=%s code=%s", invLocal, r.Code)
	}
}

// A host quietly waiting for a friend must keep the room past the read-idle limit.
func TestReviewIdleHostKeepsRoom(t *testing.T) {
	_, url, _ := startTestServer(t, server.Config{ReadIdleTimeout: 400 * time.Millisecond})
	a := dialWS(t, url, nil)
	hello(a, "Ann", nil)
	a.send(map[string]any{"t": "create", "mode": "normal"})
	code := a.recvUntil("room").Code
	go func() { // keep reading, as a real client does, so pings would be answered
		for {
			if _, _, err := a.conn.Read(context.Background()); err != nil {
				return
			}
		}
	}()
	time.Sleep(900 * time.Millisecond)
	b := dialWS(t, url, nil)
	hello(b, "Ben", nil)
	b.send(map[string]any{"t": "join", "code": code})
	ctx, cancel := context.WithTimeout(context.Background(), 700*time.Millisecond)
	defer cancel()
	_, raw, err := b.conn.Read(ctx)
	if err == nil {
		t.Errorf("room lost while host waited: %s", raw)
	}
}

// If the reply with the new token is lost on a bad link, the player must still get back in.
func TestReviewLostTokenReply(t *testing.T) {
	_, url, _ := startTestServer(t, server.Config{})
	a, _, ta, _ := pair(t, url)
	_ = a.conn.CloseNow()
	time.Sleep(50 * time.Millisecond)
	c := dialWS(t, url, nil)
	c.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1"}), "resume": ta})
	time.Sleep(50 * time.Millisecond)
	_ = c.conn.CloseNow() // link drops before the client reads the new token
	d := dialWS(t, url, nil)
	d.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1"}), "resume": ta})
	d.recvUntil("welcome")
	if m := d.recv(); m.Type != "room" {
		t.Errorf("locked out after a lost reply: %+v", m)
	}
}

// A client-supplied X-Forwarded-For entry must not reset the guess limit behind a proxy that appends.
func TestReviewForwardedSpoof(t *testing.T) {
	_, url, _ := startTestServer(t, server.Config{TrustProxyHeader: true, BehindTLSProxy: true, MaxConnsPerIP: 2})
	ok := 0
	for i := 0; i < 5; i++ {
		h := http.Header{"X-Forwarded-For": {"10.9.9." + string(rune('1'+i)) + ", 203.0.113.7"}}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		if _, _, err := websocket.Dial(ctx, url, &websocket.DialOptions{HTTPHeader: h}); err == nil {
			ok++
		}
		cancel()
	}
	if ok > 2 {
		t.Errorf("limit 2 per IP, but one real IP opened %d", ok)
	}
}

// Opponent drops during the countdown: the match must pause and later end, not run on.
func TestReviewDropInCountdown(t *testing.T) {
	_, url, _ := startTestServer(t, server.Config{Countdown: 300 * time.Millisecond})
	a, b, _, _ := pair(t, url)
	a.send(map[string]any{"t": "ready"})
	b.send(map[string]any{"t": "ready"})
	a.recvUntil("countdown")
	_ = b.conn.CloseNow()
	end := time.Now().Add(1500 * time.Millisecond)
	for time.Now().Before(end) {
		if m := a.recv(); m.Type == "peer" && m.Status == "disconnected" {
			return
		}
	}
	t.Errorf("host was never told; match runs against nobody")
}

// A player away when the match ends must learn the result on return.
func TestReviewResultAfterReturn(t *testing.T) {
	_, url, _ := startTestServer(t, server.Config{})
	a, b, _, tb := pair(t, url)
	a.send(map[string]any{"t": "ready"})
	b.send(map[string]any{"t": "ready"})
	a.recvUntil("deal")
	_ = b.conn.CloseNow()
	a.recvUntil("peer")
	a.send(map[string]any{"t": "forfeit"})
	a.recvUntil("match_end")
	c := dialWS(t, url, nil)
	hello(c, "Ben", map[string]any{"resume": tb})
	got := ""
	for i := 0; i < 6; i++ {
		ctx, cancel := context.WithTimeout(context.Background(), 400*time.Millisecond)
		_, raw, err := c.conn.Read(ctx)
		cancel()
		if err != nil {
			break
		}
		got += string(raw)
	}
	if !strings.Contains(got, "match_end") {
		t.Errorf("returning player never told the result")
	}
}
