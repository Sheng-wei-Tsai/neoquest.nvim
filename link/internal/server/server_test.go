package server_test

import (
	"bytes"
	"context"
	"crypto/tls"
	"encoding/json"
	"net/http"
	"runtime"
	"slices"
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

func helloLine(name string) []byte {
	b, _ := json.Marshal(map[string]any{"t": "hello", "v": proto.Version, "name": name, "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	return b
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
	p0.send(map[string]any{"t": "hello", "v": proto.Version, "name": "AliceSecret", "cleared": proto.ClearedEntries([]string{"1.1", "1.2", "1.4"})})
	w0 := p0.recv()
	if w0.Type != "welcome" || w0.V != proto.Version {
		t.Fatalf("expected welcome, got %+v", w0)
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
	p1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "BobSecret", "cleared": proto.ClearedEntries([]string{"1.1", "1.2", "1.4"})})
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
	c.send(map[string]any{"t": "hello", "v": 99, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	msg := c.recv()
	if msg.Type != "error" || msg.Code != "version" {
		t.Fatalf("expected version error, got %+v", msg)
	}
}

// Who cannot play together is told which side has to update, before anything else happens.
func TestHelloWithAnotherVersionOrDeck(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{})
	other := strings.Repeat("0", deck.FingerprintLen)
	for _, tc := range []struct {
		name    string
		v       int
		cleared []string
		want    string
	}{
		{"player on version 1", 1, []string{"1.1", "1.2"}, proto.CodeVersion},
		{"player on a later version", proto.Version + 1, proto.ClearedEntries(nil), proto.CodeVersion},
		{"older deck", proto.Version, []string{"1.1", "deck:0.1.9:" + other}, proto.CodeOutdated},
		{"newer deck", proto.Version, []string{"1.1", "deck:0.10.0:" + other}, proto.CodeVersion},
		{"another deck of the same version", proto.Version, []string{"1.1", "deck:" + proto.Build + ":" + other}, proto.CodeDeck},
		{"no deck", proto.Version, []string{"1.1"}, proto.CodeDeck},
		{"same deck from a later helper", proto.Version, []string{"1.1", "deck:0.10.0:" + deck.Fingerprint()}, ""},
	} {
		c := dialWS(t, wsURL, nil)
		c.send(map[string]any{"t": "hello", "v": tc.v, "name": "Ann", "cleared": tc.cleared})
		got := c.recv()
		if (tc.want == "" && got.Type != "welcome") || (tc.want != "" && (got.Type != "error" || got.Code != tc.want)) {
			t.Errorf("%s: want %q, got %+v", tc.name, tc.want, got)
		}
		c.close()
	}
}

// A match uses the lessons both players have cleared, and nothing else.
func TestMatchUsesOnlyCommonLessons(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{Countdown: 20 * time.Millisecond, TickInterval: 20 * time.Millisecond})
	join := func(name string, lessons ...string) *testClient {
		c := dialWS(t, wsURL, nil)
		c.send(map[string]any{"t": "hello", "v": proto.Version, "name": name, "cleared": proto.ClearedEntries(lessons)})
		_ = c.recvUntil("welcome")
		return c
	}
	a := join("Ann", "1.1", "1.2", "1.4", "2.1", "7.1", "8.6")
	defer a.close()
	a.send(map[string]any{"t": "create", "mode": "normal"})
	code := a.recvUntil("room").Code
	b := join("Ben", "1.3", "2.1", "4.4", "8.6")
	defer b.close()
	b.send(map[string]any{"t": "join", "code": code})
	_ = a.recvUntil("peer")
	a.send(map[string]any{"t": "accept", "yes": true})
	want := []string{"1.1", "1.2", "2.1", "8.6"}
	if got := b.recvUntil("room").Lessons; !slices.Equal(got, want) {
		t.Fatalf("lessons of the match: got %v, want %v", got, want)
	}
	a.send(map[string]any{"t": "ready"})
	b.send(map[string]any{"t": "ready"})

	// Solve 40 exercises and look at every one that is dealt.
	seen := map[string]bool{}
	for n := 0; n < 40; {
		m := a.recv()
		if m.Type == "match_end" {
			break
		}
		if m.Type != "deal" {
			continue
		}
		r, ok := deck.ByID(m.Rep)
		if !ok || !slices.Contains(want, r.Lesson) {
			t.Fatalf("dealt %s, which is not in a common lesson", m.Rep)
		}
		seen[r.Lesson] = true
		n++
		time.Sleep(time.Duration(m.Par+1) * 12 * time.Millisecond) // the server allows 10 ms per key
		a.send(map[string]any{"t": "solve", "round": m.Round, "idx": m.Idx, "rep": m.Rep, "keys": m.Par})
	}
	if !seen["2.1"] || !seen["8.6"] {
		t.Fatalf("lessons of later chapters never came up: %v", seen)
	}
}

func TestResumeTokenRotationAndOldSocketClosed(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{})

	p0 := dialWS(t, wsURL, nil)
	defer p0.close()
	p0.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = p0.recvUntil("welcome")
	p0.send(map[string]any{"t": "create", "mode": "normal"})
	r0 := p0.recvUntil("room")
	tok0 := r0.Token

	// Wrong token rejected
	bad := dialWS(t, wsURL, nil)
	defer bad.close()
	bad.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Mallory", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"}), "resume": "wrongtoken123456789012"})
	em := bad.recvUntil("error")
	if em.Code != "invalid_token" {
		t.Fatalf("expected invalid_token, got %+v", em)
	}

	// Valid resume rotates token and closes old socket
	p0New := dialWS(t, wsURL, nil)
	defer p0New.close()
	p0New.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"}), "resume": tok0})
	rNew := p0New.recvUntil("room")
	if rNew.Token == "" || rNew.Token == tok0 {
		t.Fatalf("resume token was not rotated: old=%q new=%q", tok0, rNew.Token)
	}
	// Confirm receipt of the new token (as `connect` does automatically).
	p0New.send(map[string]any{"t": "ack"})
	time.Sleep(20 * time.Millisecond)

	// Old socket should be closed by server
	ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
	defer cancel()
	if _, _, err := p0.conn.Read(ctx); err == nil {
		t.Fatalf("expected old socket to be closed after resume")
	}

	// Reusing old token must be refused
	replay := dialWS(t, wsURL, nil)
	defer replay.close()
	replay.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"}), "resume": tok0})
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
	host.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Host", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = host.recvUntil("welcome")
	host.send(map[string]any{"t": "create", "mode": "normal"})
	code := host.recvUntil("room").Code

	// MaxRooms=1 -> second create fails
	other := dialWS(t, wsURL, nil)
	defer other.close()
	other.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Other", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = other.recvUntil("welcome")
	other.send(map[string]any{"t": "create", "mode": "normal"})
	if e := other.recvUntil("error"); e.Code != "server_full" {
		t.Fatalf("expected server_full, got %+v", e)
	}

	// Joiner 1 rejected by host -> frees seat
	j1 := dialWS(t, wsURL, nil)
	defer j1.close()
	j1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Guest1", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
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
	j2.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Guest2", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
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
	// Item 11: --lan must refuse unspecified or public bind addresses.
	for _, badLAN := range []string{"0.0.0.0:0", "[::]:0", "8.8.8.8:0", "203.0.113.10:0"} {
		if _, err := server.Start(server.Config{Addr: badLAN, LAN: true}); err == nil {
			t.Fatalf("expected --lan bind %q to be refused", badLAN)
		}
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
		c.send(map[string]any{"t": "hello", "v": proto.Version, "name": "LeakTest", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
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
	c.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Host", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = c.recvUntil("welcome")
	c.send(map[string]any{"t": "create", "mode": "normal"})
	code := c.recvUntil("room").Code

	// Wait for reaper (runs every 1s)
	time.Sleep(1250 * time.Millisecond)

	c2 := dialWS(t, wsURL, nil)
	defer c2.close()
	c2.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Late", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = c2.recvUntil("welcome")
	c2.send(map[string]any{"t": "join", "code": code})
	if e := c2.recvUntil("error"); e.Code != "not_found" {
		t.Fatalf("expected expired room to return not_found, got %+v", e)
	}
}

func TestStateBroadcastCappedAt10PerSecondPlusResult(t *testing.T) {
	_, wsURL, _ := startTestServer(t, server.Config{
		Countdown:    20 * time.Millisecond,
		TickInterval: 100 * time.Millisecond,
	})
	p0 := dialWS(t, wsURL, nil)
	defer p0.close()
	p1 := dialWS(t, wsURL, nil)
	defer p1.close()

	p0.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Fast0", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = p0.recvUntil("welcome")
	p0.send(map[string]any{"t": "create", "mode": "normal"})
	code := p0.recvUntil("room").Code

	p1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Fast1", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = p1.recvUntil("welcome")
	p1.send(map[string]any{"t": "join", "code": code})
	_ = p0.recvUntil("peer")
	p0.send(map[string]any{"t": "accept", "yes": true})
	_ = p0.recvUntil("room")
	_ = p1.recvUntil("room")
	p0.send(map[string]any{"t": "ready"})
	p1.send(map[string]any{"t": "ready"})
	_ = p0.recvUntil("countdown")
	_ = p1.recvUntil("countdown")

	// Drain initial two deals and initial state
	d1 := p0.recvUntil("deal")
	d2 := p0.recvUntil("deal")
	_ = p0.recvUntil("state")

	// Wait 300ms so keys*10ms passes, then send 4 rapid misses/solves inside <20ms
	time.Sleep(300 * time.Millisecond)
	p0.send(map[string]any{"t": "miss", "round": d1.Round, "idx": d1.Idx, "rep": d1.Rep, "keys": 10})
	p0.send(map[string]any{"t": "miss", "round": d1.Round, "idx": d1.Idx, "rep": d1.Rep, "keys": 10})
	p0.send(map[string]any{"t": "miss", "round": d1.Round, "idx": d1.Idx, "rep": d1.Rep, "keys": 10})
	p0.send(map[string]any{"t": "solve", "round": d1.Round, "idx": d1.Idx, "rep": d1.Rep, "keys": d1.Par})
	p0.send(map[string]any{"t": "solve", "round": d2.Round, "idx": d2.Idx, "rep": d2.Rep, "keys": d2.Par})

	// Count how many state messages arrive over 250ms; at <=10/s, should be <= 4 (definitely < 5 burst states).
	stateCount := 0
	deadline := time.Now().Add(250 * time.Millisecond)
	for time.Now().Before(deadline) {
		ctx, cancel := context.WithTimeout(context.Background(), 50*time.Millisecond)
		_, b, err := p0.conn.Read(ctx)
		cancel()
		if err != nil {
			continue
		}
		var peek struct {
			Type string `json:"t"`
		}
		if json.Unmarshal(b, &peek) == nil && peek.Type == "state" {
			stateCount++
		}
	}
	if stateCount > 4 {
		t.Fatalf("expected <= 4 state broadcasts in 250ms (<=10/s), got %d", stateCount)
	}
}

func TestMessageRateLimitAndSlowClientAndPrivateBindAndCastReplay(t *testing.T) {
	// 1. Message rate limit
	t.Run("message_rate_limit", func(t *testing.T) {
		_, wsURL, _ := startTestServer(t, server.Config{MaxMsgsPerSec: 5})
		c := dialWS(t, wsURL, nil)
		defer c.close()
		c.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Spam", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
		_ = c.recvUntil("welcome")
		gotLimit := false
		for i := 0; i < 10; i++ {
			ctx, cancel := context.WithTimeout(context.Background(), 500*time.Millisecond)
			err := c.conn.Write(ctx, websocket.MessageText, []byte(`{"t":"ready"}`))
			cancel()
			if err != nil {
				break
			}
		}
		for i := 0; i < 15; i++ {
			ctx, cancel := context.WithTimeout(context.Background(), 500*time.Millisecond)
			_, b, err := c.conn.Read(ctx)
			cancel()
			if err != nil {
				break
			}
			var m proto.ServerMessage
			if json.Unmarshal(b, &m) == nil && m.Type == "error" && m.Code == "rate_limit" {
				gotLimit = true
				break
			}
		}
		if !gotLimit {
			t.Fatalf("expected rate_limit error when exceeding MaxMsgsPerSec")
		}
	})

	// 2. Slow/unresponsive client disconnected without delaying other player
	t.Run("slow_client_removed_without_delay", func(t *testing.T) {
		_, wsURL, _ := startTestServer(t, server.Config{
			Countdown:       20 * time.Millisecond,
			TickInterval:    20 * time.Millisecond,
			WriteTimeout:    150 * time.Millisecond,
			ReadIdleTimeout: 350 * time.Millisecond,
		})
		p0 := dialWS(t, wsURL, nil)
		defer p0.close()
		p1 := dialWS(t, wsURL, nil)
		defer p1.close()

		p0.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Active", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
		_ = p0.recvUntil("welcome")
		p0.send(map[string]any{"t": "create", "mode": "normal"})
		code := p0.recvUntil("room").Code

		p1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Slow", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
		_ = p1.recvUntil("welcome")
		p1.send(map[string]any{"t": "join", "code": code})
		_ = p0.recvUntil("peer")
		p0.send(map[string]any{"t": "accept", "yes": true})
		_ = p0.recvUntil("room")
		_ = p1.recvUntil("room")
		p0.send(map[string]any{"t": "ready"})
		p1.send(map[string]any{"t": "ready"})
		_ = p0.recvUntil("countdown")
		d1 := p0.recvUntil("deal")
		_ = p0.recvUntil("deal")

		// P1 stops reading and writing completely.
		// P0 solves a rep and verifies it gets its next deal promptly (< 200ms),
		// then receives peer{status:"disconnected"} once P1 is evicted.
		time.Sleep(60 * time.Millisecond)
		tSolve := time.Now()
		p0.send(map[string]any{"t": "solve", "round": d1.Round, "idx": d1.Idx, "rep": d1.Rep, "keys": d1.Par})
		_ = p0.recvUntil("deal")
		if dur := time.Since(tSolve); dur > 250*time.Millisecond {
			t.Fatalf("active player P0 was delayed by slow peer: %v", dur)
		}

		peerMsg := p0.recvUntil("peer")
		if peerMsg.Status != "disconnected" {
			t.Fatalf("expected slow client P1 disconnected notification, got %+v", peerMsg)
		}
	})

	// 3. Real bind to this machine's private address with --lan TLS 1.3
	t.Run("lan_real_private_address_bind", func(t *testing.T) {
		privIP, err := server.DetectPrivateIP()
		if err != nil {
			t.Skipf("no private IPv4 interface available: %v", err)
		}
		srv, err := server.Start(server.Config{
			Addr: privIP + ":0",
			LAN:  true,
		})
		if err != nil {
			t.Fatalf("failed to bind --lan on private IP %s: %v", privIP, err)
		}
		defer srv.Shutdown(context.Background())

		inv, err := proto.ParseInvite(srv.LANInvite())
		if err != nil {
			t.Fatalf("invalid LAN invite %q: %v", srv.LANInvite(), err)
		}
		// Dial TLS 1.3 with verified SPKI pin to the real private IP
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		tr := &http.Transport{
			TLSClientConfig: &tls.Config{
				MinVersion:         tls.VersionTLS13,
				MaxVersion:         tls.VersionTLS13,
				InsecureSkipVerify: true, // pinned path
				VerifyConnection: func(cs tls.ConnectionState) error {
					if len(cs.PeerCertificates) == 0 || proto.CertPin(cs.PeerCertificates[0]) != inv.Pin {
						return http.ErrNotSupported
					}
					return nil
				},
			},
		}
		c, _, err := websocket.Dial(ctx, "wss://"+inv.HostPort+"/v1/duel", &websocket.DialOptions{
			HTTPClient:      &http.Client{Transport: tr},
			CompressionMode: websocket.CompressionDisabled,
		})
		if err != nil {
			t.Fatalf("pinned dial to private IP %s failed: %v", inv.HostPort, err)
		}
		defer c.CloseNow()
		_ = c.Write(ctx, websocket.MessageText, helloLine("LanUser"))
		_, b, err := c.Read(ctx)
		if err != nil || !strings.Contains(string(b), `"welcome"`) {
			t.Fatalf("expected welcome on private IP --lan server, got %q err=%v", string(b), err)
		}
	})

	// 4. Repeated cast after energy recharges MUST be rejected by increasing cast seq
	t.Run("repeated_cast_after_recharge_rejected", func(t *testing.T) {
		_, wsURL, _ := startTestServer(t, server.Config{
			Countdown:    20 * time.Millisecond,
			TickInterval: 20 * time.Millisecond,
		})
		p0 := dialWS(t, wsURL, nil)
		defer p0.close()
		p1 := dialWS(t, wsURL, nil)
		defer p1.close()

		p0.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Caster", "cleared": proto.ClearedEntries([]string{"1.1", "1.2", "1.4"})})
		_ = p0.recvUntil("welcome")
		p0.send(map[string]any{"t": "create", "mode": "normal"})
		code := p0.recvUntil("room").Code

		p1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Target", "cleared": proto.ClearedEntries([]string{"1.1", "1.2", "1.4"})})
		_ = p1.recvUntil("welcome")
		p1.send(map[string]any{"t": "join", "code": code})
		_ = p0.recvUntil("peer")
		p0.send(map[string]any{"t": "accept", "yes": true})
		_ = p0.recvUntil("room")
		_ = p1.recvUntil("room")
		p0.send(map[string]any{"t": "ready"})
		p1.send(map[string]any{"t": "ready"})
		_ = p0.recvUntil("countdown")
		_ = p1.recvUntil("countdown")

		// Collect deals for P0
		deals := []proto.ServerMessage{p0.recvUntil("deal"), p0.recvUntil("deal")}
		solveNext := func() {
			cur := deals[0]
			deals = deals[1:]
			time.Sleep(50 * time.Millisecond)
			p0.send(map[string]any{"t": "solve", "round": cur.Round, "idx": cur.Idx, "rep": cur.Rep, "keys": cur.Par})
			deals = append(deals, p0.recvUntil("deal"))
		}

		// 5 crits -> 100 energy
		for i := 0; i < 5; i++ {
			solveNext()
		}
		// Cast #1 with seq=1 -> succeeds (energy -> 0)
		p0.send(map[string]any{"t": "cast", "kind": "FOG", "seq": 1})
		ev1 := p0.recvUntil("event")
		for ev1.Kind != "cast" {
			ev1 = p0.recvUntil("event")
		}

		// Recharge energy to 100 via 5 more crits (wait: P1 might die after ~11 crits; have P1 solve 3 times to cancel/stay alive or check before KO)
		// Actually 5 crits = 44 dmg; 5 more crits = ~58 dmg (total 102, might KO P1 on 10th crit!).
		// Let P1 do 2 crits so P1 has combo or just check after 4+1 crits before hits land (1500ms hit delay!).
		// Since each solveNext sleeps only 50ms, all 10 crits happen in ~500ms (< 1500ms HitDelay), so P1 is still at 100 HP!
		for i := 0; i < 5; i++ {
			solveNext()
		}

		// Replay cast #1 with SAME seq=1 -> MUST be ignored/rejected without spending energy!
		p0.send(map[string]any{"t": "cast", "kind": "FOG", "seq": 1})
		// Now send cast #2 with seq=2 -> MUST succeed (proving energy was NOT spent by the replayed seq=1)!
		p0.send(map[string]any{"t": "cast", "kind": "SURGE", "seq": 2})
		ev2 := p0.recvUntil("event")
		for ev2.Kind != "cast" {
			ev2 = p0.recvUntil("event")
		}
		if ev2.Curse != "SURGE" {
			t.Fatalf("replayed cast seq=1 was accepted instead of rejected: got cast %+v", ev2)
		}
	})
}

func TestJoinHistoryReapedAndCapped(t *testing.T) {
	srv, wsURL, _ := startTestServer(t, server.Config{
		TrustProxyHeader:  true,
		MaxJoinTrackedIPs: 2,
		JoinWindow:        150 * time.Millisecond,
		ReapInterval:      50 * time.Millisecond,
	})

	dialWithIP := func(ip string) *testClient {
		hdr := http.Header{"X-Forwarded-For": []string{ip}}
		c := dialWS(t, wsURL, &websocket.DialOptions{HTTPHeader: hdr})
		c.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Guest", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
		_ = c.recvUntil("welcome")
		return c
	}

	c1 := dialWithIP("198.51.100.1")
	defer c1.close()
	c2 := dialWithIP("198.51.100.2")
	defer c2.close()
	c3 := dialWithIP("198.51.100.3")
	defer c3.close()

	c1.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	_ = c1.recvUntil("error")
	c2.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	_ = c2.recvUntil("error")
	if got := srv.TrackedJoinIPs(); got != 2 {
		t.Fatalf("expected 2 tracked join IPs, got %d", got)
	}

	// 3rd distinct IP hits MaxJoinTrackedIPs cap -> rate_limit without growing map
	c3.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	if e := c3.recvUntil("error"); e.Code != "rate_limit" {
		t.Fatalf("expected rate_limit at MaxJoinTrackedIPs cap, got %+v", e)
	}
	if got := srv.TrackedJoinIPs(); got > 2 {
		t.Fatalf("joinsByIP exceeded cap: %d", got)
	}

	// After JoinWindow + ReapInterval, timer removes expired entries even without IPs returning.
	time.Sleep(300 * time.Millisecond)
	if got := srv.TrackedJoinIPs(); got != 0 {
		t.Fatalf("expected expired join history to be reaped to 0, got %d", got)
	}
}

func TestBriefDropBeforeMatchKeepsRoomAndIPv6Slash64Limits(t *testing.T) {
	// Item 3: brief drop of sole seated player keeps room for grace period so they can resume.
	_, wsURL, _ := startTestServer(t, server.Config{
		EmptyRoomGrace: 500 * time.Millisecond,
		ReapInterval:   50 * time.Millisecond,
	})
	host := dialWS(t, wsURL, nil)
	host.send(map[string]any{"t": "hello", "v": proto.Version, "name": "HostDrop", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = host.recvUntil("welcome")
	host.send(map[string]any{"t": "create", "mode": "normal"})
	r0 := host.recvUntil("room")
	_ = host.conn.CloseNow()

	// Wait 100ms (< 500ms grace) and resume: room must still exist!
	time.Sleep(100 * time.Millisecond)
	host2 := dialWS(t, wsURL, nil)
	defer host2.close()
	host2.send(map[string]any{"t": "hello", "v": proto.Version, "name": "HostDrop", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"}), "resume": r0.Token})
	r1 := host2.recvUntil("room")
	if r1.Code != r0.Code {
		t.Fatalf("expected same room %s after brief drop, got %+v", r0.Code, r1)
	}

	// Item 7: IPv6 clients in the same /64 share connection and join-guess limits.
	_, v6URL, _ := startTestServer(t, server.Config{
		TrustProxyHeader: true,
		BehindTLSProxy:   true,
		MaxConnsPerIP:    2,
		MaxJoinPerMin:    2,
	})
	opened := 0
	var v6Conns []*websocket.Conn
	for i := 1; i <= 4; i++ {
		h := http.Header{"X-Forwarded-For": {"2001:db8:abcd:1234::" + string(rune('0'+i))}}
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		c, _, err := websocket.Dial(ctx, v6URL, &websocket.DialOptions{HTTPHeader: h})
		cancel()
		if err == nil {
			opened++
			v6Conns = append(v6Conns, c)
		}
	}
	if opened != 2 {
		t.Fatalf("IPv6 /64 connection limit=2 allowed %d connections", opened)
	}
	// Verify join-guess limit is also shared across the /64
	c1 := &testClient{t: t, conn: v6Conns[0]}
	c2 := &testClient{t: t, conn: v6Conns[1]}
	defer c1.close()
	defer c2.close()
	c1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "V6A", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = c1.recvUntil("welcome")
	c2.send(map[string]any{"t": "hello", "v": proto.Version, "name": "V6B", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = c2.recvUntil("welcome")
	c1.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	_ = c1.recvUntil("error") // 1st guess in /64
	c2.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	_ = c2.recvUntil("error") // 2nd guess in /64
	c2.send(map[string]any{"t": "join", "code": "ZZZZZZ"})
	if e := c2.recvUntil("error"); e.Code != "rate_limit" {
		t.Fatalf("IPv6 /64 join limit=2 did not trigger rate_limit on 3rd guess: %+v", e)
	}
}

func TestLeaveInvalidatesTokenNotifiesLeftAndSeqMonotonicAcrossRematch(t *testing.T) {
	// Verify client sanitizer accepts peer{status:"left"}
	if _, _, err := proto.SanitizeServerMessage([]byte(`{"t":"peer","status":"left"}`)); err != nil {
		t.Fatalf("SanitizeServerMessage rejected peer left: %v", err)
	}

	_, wsURL, _ := startTestServer(t, server.Config{
		Countdown:    20 * time.Millisecond,
		TickInterval: 20 * time.Millisecond,
	})

	// Pending joiner drops -> host receives peer{status:"left"}
	host := dialWS(t, wsURL, nil)
	defer host.close()
	host.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Host", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = host.recvUntil("welcome")
	host.send(map[string]any{"t": "create", "mode": "normal"})
	code := host.recvUntil("room").Code

	pend := dialWS(t, wsURL, nil)
	pend.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Flaky", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = pend.recvUntil("welcome")
	pend.send(map[string]any{"t": "join", "code": code})
	_ = host.recvUntil("peer") // join_request
	_ = pend.conn.CloseNow()
	leftMsg := host.recvUntil("peer")
	if leftMsg.Status != "left" {
		t.Fatalf("expected peer left when pending joiner dropped, got %+v", leftMsg)
	}

	// Real joiner joins, plays match 1, rematches -> seq must NOT reset to 0/1!
	p1 := dialWS(t, wsURL, nil)
	defer p1.close()
	p1.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Guest", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"})})
	_ = p1.recvUntil("welcome")
	p1.send(map[string]any{"t": "join", "code": code})
	_ = host.recvUntil("peer")
	host.send(map[string]any{"t": "accept", "yes": true})
	_ = host.recvUntil("room")
	tok1 := p1.recvUntil("room").Token

	host.send(map[string]any{"t": "ready"})
	p1.send(map[string]any{"t": "ready"})
	_ = host.recvUntil("countdown")
	st1 := host.recvUntil("state")
	p1.send(map[string]any{"t": "forfeit"})
	_ = host.recvUntil("match_end")
	_ = p1.recvUntil("match_end")

	// Rematch
	host.send(map[string]any{"t": "rematch"})
	p1.send(map[string]any{"t": "rematch"})
	_ = host.recvUntil("countdown")
	st2 := host.recvUntil("state")
	if st2.Seq <= st1.Seq {
		t.Fatalf("state seq reset on rematch: match1=%d rematch=%d", st1.Seq, st2.Seq)
	}

	// End match 2, then P1 leaves -> host gets peer{status:"left"} and tok1 stops working!
	p1.send(map[string]any{"t": "forfeit"})
	_ = host.recvUntil("match_end")
	_ = p1.recvUntil("match_end")
	p1.send(map[string]any{"t": "leave"})
	postLeft := host.recvUntil("peer")
	if postLeft.Status != "left" {
		t.Fatalf("expected peer left after opponent left post-match, got %+v", postLeft)
	}

	// Resuming with tok1 after leave MUST fail with invalid_token
	p1Retry := dialWS(t, wsURL, nil)
	defer p1Retry.close()
	p1Retry.send(map[string]any{"t": "hello", "v": proto.Version, "name": "Guest", "cleared": proto.ClearedEntries([]string{"1.1", "1.2"}), "resume": tok1})
	if e := p1Retry.recvUntil("error"); e.Code != "invalid_token" {
		t.Fatalf("expected invalid_token after leave, got %+v", e)
	}
}
