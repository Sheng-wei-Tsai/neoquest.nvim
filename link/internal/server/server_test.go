package server_test

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"net/http"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

type testClient struct {
	t    *testing.T
	conn *websocket.Conn
}

func dialWS(t *testing.T, url string, opts *websocket.DialOptions) *testClient {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	c, _, err := websocket.Dial(ctx, url, opts)
	if err != nil {
		t.Fatalf("dial %s: %v", url, err)
	}
	return &testClient{t: t, conn: c}
}

func (c *testClient) close() {
	_ = c.conn.Close(websocket.StatusNormalClosure, "")
}

func (c *testClient) send(v any) {
	c.t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		c.t.Fatalf("marshal: %v", err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if err := c.conn.Write(ctx, websocket.MessageText, b); err != nil {
		c.t.Fatalf("write %s: %v", string(b), err)
	}
}

func (c *testClient) recv() proto.ServerMessage {
	c.t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	_, b, err := c.conn.Read(ctx)
	if err != nil {
		c.t.Fatalf("read: %v", err)
	}
	var peek struct {
		Type string `json:"t"`
	}
	if err := json.Unmarshal(b, &peek); err != nil {
		c.t.Fatalf("unmarshal peek %s: %v", string(b), err)
	}
	if peek.Type == "state" {
		var st proto.StateMessage
		if err := json.Unmarshal(b, &st); err != nil {
			c.t.Fatalf("unmarshal state %s: %v", string(b), err)
		}
		return proto.ServerMessage{
			Type:     "state",
			Seq:      st.Seq,
			Round:    st.Round,
			YouState: &st.You,
			FoeState: &st.Foe,
			Incoming: st.Incoming,
			SuddenMs: st.SuddenMs,
		}
	}
	var m proto.ServerMessage
	if err := json.Unmarshal(b, &m); err != nil {
		c.t.Fatalf("unmarshal %s: %v", string(b), err)
	}
	return m
}

func (c *testClient) recvUntil(wantType string) proto.ServerMessage {
	c.t.Helper()
	deadline := time.Now().Add(5 * time.Second)
	for time.Now().Before(deadline) {
		m := c.recv()
		if m.Type == wantType {
			return m
		}
	}
	c.t.Fatalf("timed out waiting for %s", wantType)
	return proto.ServerMessage{}
}

func startTestServer(t *testing.T, cfg server.Config) (*server.Server, string, *bytes.Buffer) {
	t.Helper()
	var logs bytes.Buffer
	if cfg.Addr == "" {
		cfg.Addr = "127.0.0.1:0"
	}
	if cfg.Countdown == 0 {
		cfg.Countdown = 50 * time.Millisecond
	}
	if cfg.TickInterval == 0 {
		cfg.TickInterval = 20 * time.Millisecond
	}
	cfg.LogWriter = &logs
	srv, err := server.Start(cfg)
	if err != nil {
		t.Fatalf("server.Start: %v", err)
	}
	t.Cleanup(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_ = srv.Shutdown(ctx)
	})
	scheme := "ws"
	if cfg.LAN {
		scheme = "wss"
	}
	return srv, scheme + "://" + srv.Addr() + "/v1/duel", &logs
}

func TestFullMatchRematchAndLogPrivacy(t *testing.T) {
	_, wsURL, logs := startTestServer(t, server.Config{})

	p0 := dialWS(t, wsURL, nil)
	defer p0.close()
	p0.send(map[string]any{"t": "hello", "v": 1, "name": "AliceSecret", "cleared": []string{"1.1", "1.2", "1.4"}})
	w0 := p0.recv()
	if w0.Type != "welcome" || w0.V != 1 {
		t.Fatalf("expected welcome v1, got %+v", w0)
	}
	p0.send(map[string]any{"t": "create", "mode": "normal"})
	r0 := p0.recvUntil("room")
	code := r0.Code
	token0 := r0.Token
	if len(code) != 6 || len(token0) < 20 {
		t.Fatalf("bad room code/token: %+v", r0)
	}

	// No ready before host accepts a joiner
	p0.send(map[string]any{"t": "ready"})
	errMsg := p0.recvUntil("error")
	if errMsg.Code == "" {
		t.Fatalf("expected error readying before joiner accepted")
	}

	// Joiner joins with lowercase code (case-insensitive)
	p1 := dialWS(t, wsURL, nil)
	defer p1.close()
	p1.send(map[string]any{"t": "hello", "v": 1, "name": "BobSecret", "cleared": []string{"1.1", "1.2", "1.4"}})
	_ = p1.recvUntil("welcome")
	p1.send(map[string]any{"t": "join", "code": strings.ToLower(code)})

	// Host sees join request with BobSecret's nickname and accepts
	req := p0.recvUntil("peer")
	if req.Status != "join_request" || req.Name != "BobSecret" {
		t.Fatalf("expected join_request for BobSecret, got %+v", req)
	}
	p0.send(map[string]any{"t": "accept", "yes": true})
	_ = p0.recvUntil("room")
	r1 := p1.recvUntil("room")
	token1 := r1.Token
	if r1.You != 1 {
		t.Fatalf("joiner seat = %d, want 1", r1.You)
	}

	// Both ready (replayed ready has no extra effect)
	p0.send(map[string]any{"t": "ready"})
	p0.send(map[string]any{"t": "ready"})
	p1.send(map[string]any{"t": "ready"})

	_ = p0.recvUntil("countdown")
	_ = p1.recvUntil("countdown")
	d0 := p0.recvUntil("deal")
	_ = p1.recvUntil("deal")

	// Wait a bit so keys*10ms passes, solve once, replay solve (no extra effect), then P1 forfeits
	time.Sleep(60 * time.Millisecond)
	rep, ok := deck.ByID(d0.Rep)
	if !ok {
		t.Fatalf("unknown rep %s", d0.Rep)
	}
	p0.send(map[string]any{"t": "solve", "round": d0.Round, "idx": d0.Idx, "rep": d0.Rep, "keys": rep.Par})
	p0.send(map[string]any{"t": "solve", "round": d0.Round, "idx": d0.Idx, "rep": d0.Rep, "keys": rep.Par})
	_ = p0.recvUntil("deal") // look-ahead deal for idx 3

	p1.send(map[string]any{"t": "forfeit"})
	end0 := p0.recvUntil("match_end")
	end1 := p1.recvUntil("match_end")
	if end0.Result != "win" || end1.Result != "loss" || end0.MatchID == "" || end0.MatchID != end1.MatchID {
		t.Fatalf("unexpected match_end: p0=%+v p1=%+v", end0, end1)
	}

	// Rematch requires both players and starts a new match with a new seed
	p0.send(map[string]any{"t": "rematch"})
	p1.send(map[string]any{"t": "rematch"})
	_ = p0.recvUntil("countdown")
	_ = p1.recvUntil("countdown")

	// Check logs contain NO nickname, code, token or IP
	logStr := logs.String()
	for _, secret := range []string{"AliceSecret", "BobSecret", code, strings.ToLower(code), token0, token1, "127.0.0.1"} {
		if strings.Contains(logStr, secret) {
			t.Fatalf("log leaked sensitive string %q:\n%s", secret, logStr)
		}
	}
}

func TestOriginRejectedAndVersionMismatch(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{})
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()

	// Upgrade with Origin header MUST be refused (403)
	hdr := http.Header{"Origin": []string{"https://evil.example"}}
	_, resp, err := websocket.Dial(ctx, wsURL, &websocket.DialOptions{HTTPHeader: hdr})
	if err == nil {
		t.Fatalf("expected Origin upgrade to be refused")
	}
	if resp != nil && resp.StatusCode != http.StatusForbidden {
		t.Fatalf("expected 403 for Origin header, got %d", resp.StatusCode)
	}

	// Version mismatch
	c := dialWS(t, wsURL, nil)
	defer c.close()
	c.send(map[string]any{"t": "hello", "v": 99, "name": "Ann", "cleared": []string{"1.1", "1.2"}})
	msg := c.recv()
	if msg.Type != "error" || msg.Code != "version" {
		t.Fatalf("expected version error, got %+v", msg)
	}
}

func TestResumeTokenRotationAndOldSocketClosed(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{})

	p0 := dialWS(t, wsURL, nil)
	defer p0.close()
	p0.send(map[string]any{"t": "hello", "v": 1, "name": "Ann", "cleared": []string{"1.1", "1.2"}})
	_ = p0.recvUntil("welcome")
	p0.send(map[string]any{"t": "create", "mode": "normal"})
	r0 := p0.recvUntil("room")
	tok0 := r0.Token

	// Wrong token rejected
	bad := dialWS(t, wsURL, nil)
	defer bad.close()
	bad.send(map[string]any{"t": "hello", "v": 1, "name": "Mallory", "cleared": []string{"1.1", "1.2"}, "resume": "wrongtoken123456789012"})
	em := bad.recvUntil("error")
	if em.Code != "invalid_token" {
		t.Fatalf("expected invalid_token, got %+v", em)
	}

	// Valid resume rotates token and closes old socket
	p0New := dialWS(t, wsURL, nil)
	defer p0New.close()
	p0New.send(map[string]any{"t": "hello", "v": 1, "name": "Ann", "cleared": []string{"1.1", "1.2"}, "resume": tok0})
	rNew := p0New.recvUntil("room")
	if rNew.Token == "" || rNew.Token == tok0 {
		t.Fatalf("resume token was not rotated: old=%q new=%q", tok0, rNew.Token)
	}

	// Old socket should be closed by server
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if _, _, err := p0.conn.Read(ctx); err == nil {
		t.Fatalf("expected old socket to be closed after resume")
	}

	// Reusing old token must be refused
	replay := dialWS(t, wsURL, nil)
	defer replay.close()
	replay.send(map[string]any{"t": "hello", "v": 1, "name": "Ann", "cleared": []string{"1.1", "1.2"}, "resume": tok0})
	em2 := replay.recvUntil("error")
	if em2.Code != "invalid_token" {
		t.Fatalf("reused resume token should fail with invalid_token, got %+v", em2)
	}
}

func TestLimitsAndRejectedJoinerFreesSeat(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{
		MaxJoinPerMin: 3,
		MaxRooms:      1,
	})

	host := dialWS(t, wsURL, nil)
	defer host.close()
	host.send(map[string]any{"t": "hello", "v": 1, "name": "Host", "cleared": []string{"1.1", "1.2"}})
	_ = host.recvUntil("welcome")
	host.send(map[string]any{"t": "create", "mode": "normal"})
	code := host.recvUntil("room").Code

	// MaxRooms=1 -> second create fails
	other := dialWS(t, wsURL, nil)
	defer other.close()
	other.send(map[string]any{"t": "hello", "v": 1, "name": "Other", "cleared": []string{"1.1", "1.2"}})
	_ = other.recvUntil("welcome")
	other.send(map[string]any{"t": "create", "mode": "normal"})
	if e := other.recvUntil("error"); e.Code != "server_full" {
		t.Fatalf("expected server_full, got %+v", e)
	}

	// Joiner 1 rejected by host -> frees seat
	j1 := dialWS(t, wsURL, nil)
	defer j1.close()
	j1.send(map[string]any{"t": "hello", "v": 1, "name": "Guest1", "cleared": []string{"1.1", "1.2"}})
	_ = j1.recvUntil("welcome")
	j1.send(map[string]any{"t": "join", "code": code})
	_ = host.recvUntil("peer")
	host.send(map[string]any{"t": "accept", "yes": false})
	if e := j1.recvUntil("error"); e.Code != "rejected" {
		t.Fatalf("expected rejected, got %+v", e)
	}

	// Joiner 2 can now join the freed seat
	j2 := dialWS(t, wsURL, nil)
	defer j2.close()
	j2.send(map[string]any{"t": "hello", "v": 1, "name": "Guest2", "cleared": []string{"1.1", "1.2"}})
	_ = j2.recvUntil("welcome")
	j2.send(map[string]any{"t": "join", "code": code})
	req := host.recvUntil("peer")
	if req.Name != "Guest2" {
		t.Fatalf("expected Guest2 join request, got %+v", req)
	}

	// Exceed join rate limit (MaxJoinPerMin=3; we already did 2 joins from 127.0.0.1)
	j1.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	_ = j1.recvUntil("error") // 3rd attempt: not_found
	j1.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	if e := j1.recvUntil("error"); e.Code != "rate_limit" {
		t.Fatalf("expected rate_limit on 4th join attempt, got %+v", e)
	}
}

func TestLANRequiresTLS13AndNonLoopbackRefusesPlaintext(t *testing.T) {
	// Non-loopback bind without TLS MUST refuse to start, even with BehindTLSProxy=true.
	if _, err := server.Start(server.Config{Addr: "0.0.0.0:0"}); err == nil {
		t.Fatalf("expected non-loopback plaintext bind to fail")
	}
	if _, err := server.Start(server.Config{Addr: "0.0.0.0:0", BehindTLSProxy: true}); err == nil {
		t.Fatalf("expected non-loopback BehindTLSProxy bind to fail")
	}
	if _, err := server.Start(server.Config{Addr: "localhost:0"}); err == nil {
		t.Fatalf("expected hostname localhost bind to fail (literal IP required)")
	}
	if _, err := server.Start(server.Config{Addr: "localhost:0", BehindTLSProxy: true}); err == nil {
		t.Fatalf("expected hostname localhost BehindTLSProxy bind to fail")
	}
	if _, err := server.Start(server.Config{Addr: "localhost:0", LAN: true}); err == nil {
		t.Fatalf("expected hostname localhost LAN bind to fail")
	}
	// Literal loopback IP with BehindTLSProxy=true is allowed (proxy on same machine).
	srvProxy, err := server.Start(server.Config{Addr: "127.0.0.1:0", BehindTLSProxy: true})
	if err != nil {
		t.Fatalf("expected 127.0.0.1 BehindTLSProxy bind to succeed: %v", err)
	}
	_ = srvProxy.Shutdown(context.Background())

	// --lan serves TLS 1.3 only and refuses TLS 1.2 and plain HTTP
	srv, _, _ := startTestServer(t, server.Config{Addr: "127.0.0.1:0", LAN: true})
	if srv.LANPin() == "" || len(srv.LANPin()) != 43 {
		t.Fatalf("expected 43-char base64url SHA-256 pin, got %q", srv.LANPin())
	}

	// Plain HTTP to TLS port must fail
	resp, err := http.Get("http://" + srv.Addr() + "/healthz")
	if err == nil {
		resp.Body.Close()
		if resp.StatusCode == http.StatusOK {
			t.Fatalf("plain HTTP unexpectedly succeeded on --lan TLS server")
		}
	}

	// TLS 1.2 client must be refused
	conn12, err := tls.Dial("tcp", srv.Addr(), &tls.Config{
		MinVersion:         tls.VersionTLS12,
		MaxVersion:         tls.VersionTLS12,
		InsecureSkipVerify: true, // test-only: verifying server refuses TLS 1.2
	})
	if err == nil {
		conn12.Close()
		t.Fatalf("expected TLS 1.2 handshake to be refused by --lan server")
	}

	// TLS 1.3 client with verified SPKI pin succeeds
	pin := srv.LANPin()
	tr := &http.Transport{
		TLSClientConfig: &tls.Config{
			MinVersion:         tls.VersionTLS13,
			InsecureSkipVerify: true, // pinned path with custom VerifyConnection
			VerifyConnection: func(cs tls.ConnectionState) error {
				if len(cs.PeerCertificates) == 0 {
					return http.ErrNotSupported
				}
				if proto.CertPin(cs.PeerCertificates[0]) != pin {
					return http.ErrNotSupported
				}
				return nil
			},
		},
	}
	client := &http.Client{Transport: tr, Timeout: 3 * time.Second}
	r, err := client.Get("https://" + srv.Addr() + "/healthz")
	if err != nil {
		t.Fatalf("TLS 1.3 pinned healthz failed: %v", err)
	}
	r.Body.Close()
	if r.StatusCode != http.StatusOK {
		t.Fatalf("healthz status = %d, want 200", r.StatusCode)
	}
}

func TestNoGoroutineLeakAfter200Rooms(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{
		MaxConnsPerIP: 50,
		MaxRooms:      500,
	})
	runtime.GC()
	time.Sleep(50 * time.Millisecond)
	base := runtime.NumGoroutine()

	for i := 0; i < 200; i++ {
		c := dialWS(t, wsURL, nil)
		c.send(map[string]any{"t": "hello", "v": 1, "name": "LeakTest", "cleared": []string{"1.1", "1.2"}})
		_ = c.recvUntil("welcome")
		c.send(map[string]any{"t": "create", "mode": "normal"})
		_ = c.recvUntil("room")
		c.send(map[string]any{"t": "leave"})
		c.close()
	}

	// Give sockets/rooms a moment to clean up
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		runtime.GC()
		if runtime.NumGoroutine() <= base+15 {
			break
		}
		time.Sleep(50 * time.Millisecond)
	}
	after := runtime.NumGoroutine()
	if after > base+15 {
		t.Fatalf("goroutine leak detected: before=%d after=%d", base, after)
	}
}

func TestHostileMessagesExpiredRoomAndSeatIsolation(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{
		WaitingRoomTimeout: 150 * time.Millisecond,
	})

	// Hostile messages over WS return bad_message without crashing
	c := dialWS(t, wsURL, nil)
	defer c.close()
	for _, raw := range []string{
		`{bad json`,
		`{"t":"unknown"}`,
		`{"t":"hello","v":1,"name":"\u001b[2J","cleared":["1.1"]}`,
		`{"t":"hello","v":1,"name":"12345678901234567","cleared":["1.1"]}`,
		strings.Repeat(`{"a":`, 15) + `1` + strings.Repeat(`}`, 15),
		`{"t":"solve","round":1,"idx":1,"rep":"1.1-01","keys":9999999999999999999999}`,
		`{"t":"ready","seat":0}`,
	} {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		if err := c.conn.Write(ctx, websocket.MessageText, []byte(raw)); err != nil {
			cancel()
			t.Fatalf("write hostile %s: %v", raw, err)
		}
		cancel()
		em := c.recv()
		if em.Type != "error" || em.Code != "bad_message" {
			t.Fatalf("hostile %s: expected bad_message, got %+v", raw, em)
		}
	}

	// Waiting room expires after WaitingRoomTimeout
	c.send(map[string]any{"t": "hello", "v": 1, "name": "Host", "cleared": []string{"1.1", "1.2"}})
	_ = c.recvUntil("welcome")
	c.send(map[string]any{"t": "create", "mode": "normal"})
	code := c.recvUntil("room").Code

	// Wait for reaper (runs every 1s)
	time.Sleep(1250 * time.Millisecond)

	c2 := dialWS(t, wsURL, nil)
	defer c2.close()
	c2.send(map[string]any{"t": "hello", "v": 1, "name": "Late", "cleared": []string{"1.1", "1.2"}})
	_ = c2.recvUntil("welcome")
	c2.send(map[string]any{"t": "join", "code": code})
	if e := c2.recvUntil("error"); e.Code != "not_found" {
		t.Fatalf("expected expired room to return not_found, got %+v", e)
	}
}

