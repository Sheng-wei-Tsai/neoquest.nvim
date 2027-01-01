package server

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

type Config struct {
	Addr               string
	LAN                bool
	BehindTLSProxy     bool
	TrustProxyHeader   bool
	MaxMessageBytes    int64
	MaxMsgsPerSec      int
	MaxJoinPerMin      int
	MaxJoinTrackedIPs  int
	JoinWindow         time.Duration
	ReapInterval       time.Duration
	MaxConnsPerIP      int
	MaxRooms           int
	WaitingRoomTimeout time.Duration
	IdleRoomTimeout    time.Duration
	EmptyRoomGrace     time.Duration
	Countdown          time.Duration
	TickInterval       time.Duration
	ReadIdleTimeout    time.Duration
	WriteTimeout       time.Duration
	LogWriter          io.Writer
	PeerAddrFunc       func(*http.Request) string // optional test hook for remote address
}

func (c *Config) withDefaults() Config {
	out := *c
	if out.Addr == "" {
		out.Addr = "127.0.0.1:8787"
	}
	if out.MaxMessageBytes <= 0 {
		out.MaxMessageBytes = proto.MaxMessageBytes
	}
	if out.MaxMsgsPerSec <= 0 {
		out.MaxMsgsPerSec = 30
	}
	if out.MaxJoinPerMin <= 0 {
		out.MaxJoinPerMin = 10
	}
	if out.MaxJoinTrackedIPs <= 0 {
		out.MaxJoinTrackedIPs = 10000
	}
	if out.JoinWindow <= 0 {
		out.JoinWindow = time.Minute
	}
	if out.ReapInterval <= 0 {
		out.ReapInterval = time.Second
	}
	if out.MaxConnsPerIP <= 0 {
		out.MaxConnsPerIP = 10
	}
	if out.MaxRooms <= 0 {
		out.MaxRooms = 500
	}
	if out.WaitingRoomTimeout <= 0 {
		out.WaitingRoomTimeout = 10 * time.Minute
	}
	if out.IdleRoomTimeout <= 0 {
		out.IdleRoomTimeout = 30 * time.Minute
	}
	if out.EmptyRoomGrace <= 0 {
		out.EmptyRoomGrace = duel.DisconnectGrace
	}
	if out.Countdown <= 0 {
		out.Countdown = 3 * time.Second
	}
	if out.TickInterval <= 0 {
		out.TickInterval = 100 * time.Millisecond
	}
	if out.ReadIdleTimeout <= 0 {
		out.ReadIdleTimeout = 60 * time.Second
	}
	if out.WriteTimeout <= 0 {
		out.WriteTimeout = 5 * time.Second
	}
	if out.LogWriter == nil {
		out.LogWriter = io.Discard
	}
	return out
}

type Server struct {
	cfg     Config
	httpSrv *http.Server
	ln      net.Listener
	lanPin  string
	lanCode string

	ctx    context.Context
	cancel context.CancelFunc
	wg     sync.WaitGroup

	mu         sync.Mutex
	rooms      map[string]*room
	connsByIP  map[string]int
	stopping   bool // set by Shutdown
	joinsByIP  map[string][]time.Time
	lanClaimed bool
}

type clientConn struct {
	srv       *Server
	conn      *websocket.Conn
	ip        string
	localHost bool
	sendCh    chan []byte
	closed    chan struct{}
	closeMu   sync.Once

	mu      sync.Mutex
	greeted bool
	name    string
	cleared []string
	room    *room
	seat    int // -1 if not seated, 0 or 1 if seated
	pending bool
}

type seatSlot struct {
	client    *clientConn
	name      string
	cleared   []string
	token     string
	prevToken string
	ready     bool
	rematch   bool
}

type room struct {
	srv     *Server
	code    string
	mode    duel.Mode
	lessons []string

	mu                 sync.Mutex
	seats              [2]seatSlot
	pending            *clientConn
	createdAt          time.Time
	lastActive         time.Time
	emptySince         time.Time
	inCountdown        bool
	match              *duel.Match
	matchID            string
	lastMatchEnd       [2]*proto.ServerMessage
	seq                int
	lastStateBroadcast time.Time
	closed             bool
	stopTick           chan struct{}
}

// Start binds the listener (enforcing TLS policy) and begins serving.
func Start(cfg Config) (*Server, error) {
	cfg = cfg.withDefaults()
	host, _, err := net.SplitHostPort(cfg.Addr)
	if err != nil {
		return nil, fmt.Errorf("invalid addr %q: %w", cfg.Addr, err)
	}
	ip := net.ParseIP(strings.Trim(host, "[]"))
	if ip == nil {
		return nil, fmt.Errorf("bind address %q must be a literal IP address", host)
	}
	if cfg.LAN {
		if !proto.IsPrivateOrLoopbackIP(host) {
			return nil, fmt.Errorf("--lan bind address %q must be a literal private or loopback IP", host)
		}
	} else if !IsLoopbackIP(host) {
		return nil, errors.New("refusing to serve plaintext on a non-loopback address (bind loopback or use --lan)")
	}

	rawLn, err := net.Listen("tcp", cfg.Addr)
	if err != nil {
		return nil, err
	}

	var ln net.Listener = rawLn
	var pin, lanCode string
	if cfg.LAN {
		cert, p, err := GenerateLANIdentity(host)
		if err != nil {
			_ = rawLn.Close()
			return nil, err
		}
		pin = p
		lanCode = randomRoomCode()
		ln = tls.NewListener(rawLn, LANTLSConfig(cert))
	}

	ctx, cancel := context.WithCancel(context.Background())
	s := &Server{
		cfg:       cfg,
		ln:        ln,
		lanPin:    pin,
		lanCode:   lanCode,
		ctx:       ctx,
		cancel:    cancel,
		rooms:     make(map[string]*room),
		connsByIP: make(map[string]int),
		joinsByIP: make(map[string][]time.Time),
	}

	mux := http.NewServeMux()
	mux.HandleFunc("/healthz", s.handleHealth)
	mux.HandleFunc("/v1/duel", s.handleWS)

	s.httpSrv = &http.Server{
		Handler:           mux,
		ReadHeaderTimeout: 10 * time.Second,
		IdleTimeout:       60 * time.Second,
		ErrorLog:          log.New(io.Discard, "", 0),
	}

	s.logf("server started")

	s.wg.Add(2)
	go func() {
		defer s.wg.Done()
		_ = s.httpSrv.Serve(ln)
	}()
	go func() {
		defer s.wg.Done()
		s.reapLoop()
	}()

	return s, nil
}

func (s *Server) Addr() string   { return s.ln.Addr().String() }
func (s *Server) LANPin() string { return s.lanPin }
func (s *Server) TrackedJoinIPs() int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.joinsByIP)
}
func (s *Server) LANInvite() string {
	if !s.cfg.LAN {
		return ""
	}
	return proto.FormatInvite(s.Addr(), s.lanPin, s.lanCode)
}

func (s *Server) logf(format string, args ...any) {
	// Never log nicknames, room codes, resume tokens, or IP addresses.
	_, _ = fmt.Fprintf(s.cfg.LogWriter, format+"\n", args...)
}

func (s *Server) Shutdown(ctx context.Context) error {
	// From here on handleWS takes no new connection, so wg cannot grow from zero during Wait.
	s.mu.Lock()
	s.stopping = true
	s.mu.Unlock()

	s.cancel()
	// Close, not Shutdown: a graceful stop waits seconds for connections that never send a request.
	err := s.httpSrv.Close()

	s.mu.Lock()
	rooms := make([]*room, 0, len(s.rooms))
	for _, r := range s.rooms {
		rooms = append(rooms, r)
	}
	s.rooms = make(map[string]*room)
	s.mu.Unlock()

	for _, r := range rooms {
		r.closeAll()
	}

	done := make(chan struct{})
	go func() {
		s.wg.Wait()
		close(done)
	}()
	select {
	case <-done:
	case <-ctx.Done():
		return ctx.Err()
	}
	s.logf("server stopped")
	return err
}

func (s *Server) handleHealth(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet {
		w.WriteHeader(http.StatusMethodNotAllowed)
		return
	}
	w.WriteHeader(http.StatusOK)
	_, _ = w.Write([]byte("ok\n"))
}

func rateLimitKey(rawIP string) string {
	ip := net.ParseIP(strings.TrimSpace(rawIP))
	if ip == nil {
		return rawIP
	}
	if ip4 := ip.To4(); ip4 != nil {
		return ip4.String()
	}
	return ip.Mask(net.CIDRMask(64, 128)).String() + "/64"
}

func (s *Server) clientIP(r *http.Request) string {
	if s.cfg.TrustProxyHeader {
		if xff := r.Header.Get("X-Forwarded-For"); xff != "" {
			// Use the LAST entry (appended by the trusted proxy), not the client-controlled first entry.
			parts := strings.Split(xff, ",")
			for i := len(parts) - 1; i >= 0; i-- {
				cand := strings.TrimSpace(parts[i])
				if net.ParseIP(cand) != nil {
					return rateLimitKey(cand)
				}
			}
		}
	}
	raw := r.RemoteAddr
	if s.cfg.PeerAddrFunc != nil {
		raw = s.cfg.PeerAddrFunc(r)
	}
	host, _, err := net.SplitHostPort(raw)
	if err != nil {
		return rateLimitKey(raw)
	}
	return rateLimitKey(host)
}

func isSameMachinePeer(remoteAddr string, localAddr net.Addr) bool {
	rHost, _, err := net.SplitHostPort(remoteAddr)
	if err != nil {
		rHost = remoteAddr
	}
	rIP := net.ParseIP(strings.Trim(rHost, "[]"))
	if rIP == nil {
		return false
	}
	if rIP.IsLoopback() {
		return true
	}
	if localAddr == nil {
		return false
	}
	lHost, _, err := net.SplitHostPort(localAddr.String())
	if err != nil {
		lHost = localAddr.String()
	}
	lIP := net.ParseIP(strings.Trim(lHost, "[]"))
	return lIP != nil && rIP.Equal(lIP)
}

func (s *Server) handleWS(w http.ResponseWriter, r *http.Request) {
	// Hard requirement: refuse any upgrade request carrying an Origin header.
	if r.Header.Get("Origin") != "" {
		http.Error(w, "origin not allowed", http.StatusForbidden)
		return
	}

	rawRemote := r.RemoteAddr
	if s.cfg.PeerAddrFunc != nil {
		rawRemote = s.cfg.PeerAddrFunc(r)
	}
	localAddr, _ := r.Context().Value(http.LocalAddrContextKey).(net.Addr)
	sameMachine := isSameMachinePeer(rawRemote, localAddr)

	ip := s.clientIP(r)
	s.mu.Lock()
	if s.stopping {
		s.mu.Unlock()
		http.Error(w, "server stopping", http.StatusServiceUnavailable)
		return
	}
	if s.connsByIP[ip] >= s.cfg.MaxConnsPerIP {
		s.mu.Unlock()
		http.Error(w, "too many connections", http.StatusTooManyRequests)
		return
	}
	s.connsByIP[ip]++
	s.wg.Add(1) // before Accept: http.Server.Shutdown does not wait for upgraded connections
	s.mu.Unlock()

	releaseIP := func() {
		s.mu.Lock()
		if s.connsByIP[ip] > 1 {
			s.connsByIP[ip]--
		} else {
			delete(s.connsByIP, ip)
		}
		s.mu.Unlock()
	}

	conn, err := websocket.Accept(w, r, &websocket.AcceptOptions{
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		releaseIP()
		s.wg.Done()
		return
	}
	conn.SetReadLimit(s.cfg.MaxMessageBytes)

	c := &clientConn{
		srv:       s,
		conn:      conn,
		ip:        ip,
		localHost: sameMachine,
		sendCh:    make(chan []byte, 32),
		closed:    make(chan struct{}),
		seat:      -1,
	}

	go func() {
		defer s.wg.Done()
		defer releaseIP()
		c.run()
	}()
}

func (c *clientConn) closeConn(code websocket.StatusCode, reason string) {
	c.closeMu.Do(func() {
		close(c.closed)
		_ = c.conn.CloseNow()
	})
}

func (c *clientConn) sendErrAndClose(code, msg string, wsCode websocket.StatusCode, reason string) {
	b, err := json.Marshal(proto.ServerMessage{Type: "error", Code: code, Msg: msg})
	if err == nil {
		ctx, cancel := context.WithTimeout(c.srv.ctx, time.Second)
		_ = c.conn.Write(ctx, websocket.MessageText, b)
		cancel()
	}
	c.closeConn(wsCode, reason)
}

func (c *clientConn) enqueue(v any) {
	b, err := json.Marshal(v)
	if err != nil {
		return
	}
	select {
	case <-c.closed:
		return
	default:
	}
	select {
	case c.sendCh <- b:
	default:
		// Slow client: disconnect immediately so it never delays the other player.
		c.closeConn(websocket.StatusPolicyViolation, "slow client")
	}
}

func (c *clientConn) sendErr(code, msg string) {
	c.enqueue(proto.ServerMessage{Type: "error", Code: code, Msg: msg})
}

func (c *clientConn) run() {
	connCtx, connCancel := context.WithCancel(c.srv.ctx)
	defer connCancel()

	// Writer goroutine
	writeDone := make(chan struct{})
	go func() {
		defer close(writeDone)
		for {
			select {
			case <-c.closed:
				connCancel()
				return
			case <-c.srv.ctx.Done():
				c.closeConn(websocket.StatusGoingAway, "shutdown")
				return
			case msg := <-c.sendCh:
				ctx, cancel := context.WithTimeout(connCtx, c.srv.cfg.WriteTimeout)
				err := c.conn.Write(ctx, websocket.MessageText, msg)
				cancel()
				if err != nil {
					c.closeConn(websocket.StatusGoingAway, "write failed")
					return
				}
			}
		}
	}()

	// Keepalive ping goroutine: allows quiet players who answer pongs to stay connected,
	// while dropping half-open or unresponsive connections when pongs stop.
	pingDone := make(chan struct{})
	go func() {
		defer close(pingDone)
		interval := c.srv.cfg.ReadIdleTimeout / 2
		if interval < 50*time.Millisecond {
			interval = 50 * time.Millisecond
		}
		ticker := time.NewTicker(interval)
		defer ticker.Stop()
		for {
			select {
			case <-c.closed:
				return
			case <-connCtx.Done():
				return
			case <-ticker.C:
				pCtx, pCancel := context.WithTimeout(connCtx, interval)
				err := c.conn.Ping(pCtx)
				pCancel()
				if err != nil {
					c.closeConn(websocket.StatusGoingAway, "ping timeout")
					return
				}
			}
		}
	}()

	// Simple 1-second token bucket for rate limiting messages per socket.
	windowStart := time.Now()
	windowCount := 0

	for {
		_, data, err := c.conn.Read(connCtx)
		if err != nil {
			break
		}

		now := time.Now()
		if now.Sub(windowStart) >= time.Second {
			windowStart = now
			windowCount = 0
		}
		windowCount++
		if windowCount > c.srv.cfg.MaxMsgsPerSec {
			c.sendErrAndClose("rate_limit", "too many messages", websocket.StatusPolicyViolation, "rate limit")
			break
		}

		msg, err := proto.ParseClientMessage(data)
		if err != nil {
			c.sendErr("bad_message", "invalid message")
			continue
		}
		c.handleMessage(msg)
	}

	c.closeConn(websocket.StatusNormalClosure, "")
	connCancel()
	<-writeDone
	<-pingDone
	c.onDisconnect()
}

func (c *clientConn) handleMessage(msg proto.ClientMessage) {
	if msg.Type == "hello" {
		if code := msg.Refusal(); code != "" {
			c.sendErrAndClose(code, "different NeoQuest versions; please update neoquest-link", websocket.StatusPolicyViolation, "version mismatch")
			return
		}
		c.mu.Lock()
		if c.greeted {
			c.mu.Unlock()
			return
		}
		c.greeted = true
		c.name = msg.Name
		c.cleared = msg.Cleared
		c.mu.Unlock()

		c.enqueue(proto.ServerMessage{Type: "welcome", V: proto.Version})

		if msg.Resume != "" {
			c.srv.handleResume(c, msg.Resume)
		}
		return
	}

	c.mu.Lock()
	greeted := c.greeted
	rm := c.room
	seat := c.seat
	c.mu.Unlock()

	if !greeted {
		c.sendErr("no_hello", "send hello first")
		return
	}

	// Any post-hello message on a resumed seat confirms receipt of the rotated token,
	// immediately invalidating prevToken.
	if rm != nil && seat >= 0 {
		rm.confirmToken(seat, c)
	}

	switch msg.Type {
	case "ack":
		return
	case "create":
		if rm != nil {
			c.sendErr("in_room", "already in a room")
			return
		}
		c.srv.handleCreate(c, msg.Mode)
	case "join":
		if rm != nil {
			c.sendErr("in_room", "already in a room")
			return
		}
		c.srv.handleJoin(c, msg.Code)
	case "accept":
		if rm == nil || seat != 0 {
			c.sendErr("not_host", "only the host can accept")
			return
		}
		rm.handleAccept(msg.Yes)
	case "ready":
		if rm == nil || seat < 0 {
			c.sendErr("not_seated", "not seated in a room")
			return
		}
		rm.handleReady(seat)
	case "solve":
		if rm == nil || seat < 0 {
			return
		}
		rm.handleGameEvent(duel.Player(seat), duel.Event{
			Kind:  duel.EvSolve,
			Round: msg.Round,
			Idx:   msg.Idx,
			RepID: msg.Rep,
			Keys:  msg.Keys,
		})
	case "miss":
		if rm == nil || seat < 0 {
			return
		}
		rm.handleGameEvent(duel.Player(seat), duel.Event{
			Kind:  duel.EvMiss,
			Round: msg.Round,
			Idx:   msg.Idx,
			RepID: msg.Rep,
			Keys:  msg.Keys,
		})
	case "cast":
		if rm == nil || seat < 0 {
			return
		}
		rm.handleGameEvent(duel.Player(seat), duel.Event{
			Kind:     duel.EvCast,
			CastKind: msg.Kind,
			CastSeq:  msg.Seq,
		})
	case "forfeit":
		if rm == nil || seat < 0 {
			return
		}
		rm.handleGameEvent(duel.Player(seat), duel.Event{Kind: duel.EvForfeit})
	case "rematch":
		if rm == nil || seat < 0 {
			return
		}
		rm.handleRematch(seat)
	case "leave":
		if rm == nil {
			return
		}
		rm.handleLeave(c)
	}
}

func (c *clientConn) onDisconnect() {
	c.mu.Lock()
	rm := c.room
	c.room = nil
	c.seat = -1
	c.pending = false
	c.mu.Unlock()

	if rm == nil {
		return
	}
	// Item 8: recheck pending and seat ownership AFTER locking rm.mu to avoid
	// racing with handleAccept.
	rm.handleClientDisconnect(c)
}

func (s *Server) pruneJoinHistoryLocked(now time.Time) {
	cutoff := now.Add(-s.cfg.JoinWindow)
	for ip, hist := range s.joinsByIP {
		kept := hist[:0]
		for _, ts := range hist {
			if ts.After(cutoff) {
				kept = append(kept, ts)
			}
		}
		if len(kept) == 0 {
			delete(s.joinsByIP, ip)
		} else {
			s.joinsByIP[ip] = kept
		}
	}
}

func (s *Server) allowJoinAttempt(ip string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	now := time.Now()
	cutoff := now.Add(-s.cfg.JoinWindow)
	hist, exists := s.joinsByIP[ip]
	if !exists && len(s.joinsByIP) >= s.cfg.MaxJoinTrackedIPs {
		s.pruneJoinHistoryLocked(now)
		if len(s.joinsByIP) >= s.cfg.MaxJoinTrackedIPs {
			return false
		}
	}
	kept := hist[:0]
	for _, ts := range hist {
		if ts.After(cutoff) {
			kept = append(kept, ts)
		}
	}
	if len(kept) >= s.cfg.MaxJoinPerMin {
		s.joinsByIP[ip] = kept
		return false
	}
	s.joinsByIP[ip] = append(kept, now)
	return true
}

func (s *Server) handleCreate(c *clientConn, mode duel.Mode) {
	if s.cfg.LAN && !c.localHost {
		c.sendErr("forbidden", "only the host machine can create a room on a LAN server")
		return
	}
	s.mu.Lock()
	if len(s.rooms) >= s.cfg.MaxRooms {
		s.mu.Unlock()
		c.sendErr("server_full", "server room limit reached")
		return
	}

	var code string
	if s.cfg.LAN && !s.lanClaimed && s.lanCode != "" {
		if _, exists := s.rooms[s.lanCode]; !exists {
			code = s.lanCode
			s.lanClaimed = true
		}
	}
	for code == "" {
		cand := randomRoomCode()
		if _, exists := s.rooms[cand]; !exists {
			code = cand
		}
	}

	now := time.Now()
	tok := randomToken()
	c.mu.Lock()
	name := c.name
	cleared := c.cleared
	c.mu.Unlock()

	rm := &room{
		srv:        s,
		code:       code,
		mode:       mode,
		lessons:    deck.CommonLessons(cleared, cleared),
		createdAt:  now,
		lastActive: now,
	}
	rm.seats[0] = seatSlot{
		client:  c,
		name:    name,
		cleared: cleared,
		token:   tok,
	}
	s.rooms[code] = rm
	s.mu.Unlock()

	c.mu.Lock()
	c.room = rm
	c.seat = 0
	c.mu.Unlock()

	s.logf("room created")
	c.enqueue(proto.ServerMessage{
		Type:    "room",
		Code:    code,
		Token:   tok,
		You:     0,
		Players: []string{name, ""},
		Mode:    string(mode),
		Lessons: rm.lessons,
	})
}

func (s *Server) handleJoin(c *clientConn, code string) {
	if !s.allowJoinAttempt(c.ip) {
		c.sendErr("rate_limit", "too many join attempts")
		return
	}

	s.mu.Lock()
	rm := s.rooms[code]
	s.mu.Unlock()

	if rm == nil {
		c.sendErr("not_found", "room not found")
		return
	}

	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed {
		c.sendErr("not_found", "room not found")
		return
	}
	if rm.seats[1].name != "" || rm.pending != nil {
		c.sendErr("room_full", "room is full")
		return
	}
	if rm.seats[0].client == nil {
		c.sendErr("not_found", "host unavailable")
		return
	}

	rm.pending = c
	rm.lastActive = time.Now()
	c.mu.Lock()
	c.room = rm
	c.seat = -1
	c.pending = true
	joinerName := c.name
	c.mu.Unlock()

	rm.seats[0].client.enqueue(proto.ServerMessage{
		Type:   "peer",
		Status: "join_request",
		Name:   joinerName,
	})
}

func (s *Server) handleResume(c *clientConn, token string) {
	s.mu.Lock()
	rooms := make([]*room, 0, len(s.rooms))
	for _, r := range s.rooms {
		rooms = append(rooms, r)
	}
	s.mu.Unlock()

	tokBytes := []byte(token)
	for _, rm := range rooms {
		rm.mu.Lock()
		if rm.closed {
			rm.mu.Unlock()
			continue
		}
		matchedSeat := -1
		matchedPrev := false
		for seat := 0; seat < 2; seat++ {
			if rm.seats[seat].token != "" &&
				len(rm.seats[seat].token) == len(tokBytes) &&
				subtle.ConstantTimeCompare([]byte(rm.seats[seat].token), tokBytes) == 1 {
				matchedSeat = seat
				break
			}
			if rm.seats[seat].prevToken != "" &&
				len(rm.seats[seat].prevToken) == len(tokBytes) &&
				subtle.ConstantTimeCompare([]byte(rm.seats[seat].prevToken), tokBytes) == 1 {
				matchedSeat = seat
				matchedPrev = true
				break
			}
		}
		if matchedSeat < 0 {
			rm.mu.Unlock()
			continue
		}

		// Rotate token while keeping prevToken valid until the client confirms receipt
		// (via `ack` or its first message on the new connection).
		newToken := randomToken()
		if !matchedPrev {
			rm.seats[matchedSeat].prevToken = rm.seats[matchedSeat].token
		}
		rm.seats[matchedSeat].token = newToken
		oldClient := rm.seats[matchedSeat].client
		rm.seats[matchedSeat].client = c
		rm.emptySince = time.Time{}
		rm.lastActive = time.Now()

		c.mu.Lock()
		c.room = rm
		c.seat = matchedSeat
		c.pending = false
		c.mu.Unlock()

		// Detach old client before closing it so its onDisconnect won't trigger a disconnect event.
		if oldClient != nil && oldClient != c {
			oldClient.mu.Lock()
			oldClient.room = nil
			oldClient.seat = -1
			oldClient.mu.Unlock()
			oldClient.closeConn(websocket.StatusGoingAway, "resumed elsewhere")
		}

		// Send room info with the rotated token.
		c.enqueue(proto.ServerMessage{
			Type:    "room",
			Code:    rm.code,
			Token:   newToken,
			You:     matchedSeat,
			Players: []string{rm.seats[0].name, rm.seats[1].name},
			Mode:    string(rm.mode),
			Lessons: rm.lessons,
		})

		// The host may have missed the request, so ask again.
		if matchedSeat == 0 && rm.pending != nil {
			rm.pending.mu.Lock()
			joinerName := rm.pending.name
			rm.pending.mu.Unlock()
			c.enqueue(proto.ServerMessage{Type: "peer", Status: "join_request", Name: joinerName})
		}

		if rm.match != nil && !rm.match.Finished() {
			outs, _ := rm.match.Apply(duel.Player(matchedSeat), duel.Event{Kind: duel.EvReconnect}, time.Now())
			rm.emitOutsLocked(outs)
			// Re-send current and look-ahead reps plus state snapshot to the reconnected player.
			st := rm.match.Snapshot(duel.Player(matchedSeat))
			rm.sendDealLocked(matchedSeat, st.CurrentRep)
			rm.sendDealLocked(matchedSeat, st.NextRep)
			rm.sendStateToLocked(matchedSeat)
		} else if rm.match != nil && rm.match.Finished() && rm.lastMatchEnd[matchedSeat] != nil {
			// Item 6: resend match_end with the same match_id when returning after match end.
			c.enqueue(*rm.lastMatchEnd[matchedSeat])
		}

		rm.mu.Unlock()
		return
	}

	c.sendErr("invalid_token", "invalid resume token")
}

func (rm *room) confirmToken(seat int, c *clientConn) {
	rm.mu.Lock()
	if !rm.closed && seat >= 0 && seat < 2 && rm.seats[seat].client == c && rm.seats[seat].prevToken != "" {
		rm.seats[seat].prevToken = ""
	}
	rm.mu.Unlock()
}

// turnAway frees a waiting joiner from the room and says why.
func (c *clientConn) turnAway(code, msg string) {
	c.mu.Lock()
	c.room = nil
	c.seat = -1
	c.pending = false
	c.mu.Unlock()
	c.sendErr(code, msg)
}

func (rm *room) handleAccept(yes bool) {
	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed || rm.pending == nil {
		return
	}
	joiner := rm.pending
	rm.pending = nil
	rm.lastActive = time.Now()

	if !yes {
		joiner.turnAway("rejected", "host declined")
		return
	}

	joiner.mu.Lock()
	joinerName := joiner.name
	joinerCleared := joiner.cleared
	joiner.seat = 1
	joiner.pending = false
	joiner.mu.Unlock()

	tok1 := randomToken()
	rm.seats[1] = seatSlot{
		client:  joiner,
		name:    joinerName,
		cleared: joinerCleared,
		token:   tok1,
	}
	rm.lessons = deck.CommonLessons(rm.seats[0].cleared, joinerCleared)

	players := []string{rm.seats[0].name, rm.seats[1].name}
	for seat := 0; seat < 2; seat++ {
		if rm.seats[seat].client != nil {
			rm.seats[seat].client.enqueue(proto.ServerMessage{
				Type:    "room",
				Code:    rm.code,
				Token:   rm.seats[seat].token,
				You:     seat,
				Players: players,
				Mode:    string(rm.mode),
				Lessons: rm.lessons,
			})
		}
	}
}

func (rm *room) handleReady(seat int) {
	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed {
		return
	}
	if rm.seats[1].name == "" || rm.seats[0].client == nil || rm.seats[1].client == nil {
		if rm.seats[seat].client != nil {
			rm.seats[seat].client.sendErr("not_ready", "waiting for opponent to be accepted")
		}
		return
	}
	if rm.inCountdown || (rm.match != nil && !rm.match.Finished()) {
		return
	}
	rm.seats[seat].ready = true
	rm.lastActive = time.Now()
	if rm.seats[0].ready && rm.seats[1].ready {
		rm.startCountdownLocked()
	}
}

func (rm *room) handleRematch(seat int) {
	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed || rm.match == nil || !rm.match.Finished() || rm.inCountdown {
		return
	}
	// Item 5: do not allow rematch when a seat is empty.
	if rm.seats[0].client == nil || rm.seats[1].client == nil {
		if rm.seats[seat].client != nil {
			rm.seats[seat].client.sendErr("not_ready", "opponent is not connected")
		}
		return
	}
	rm.seats[seat].rematch = true
	rm.lastActive = time.Now()
	if rm.seats[0].rematch && rm.seats[1].rematch {
		rm.seats[0].rematch = false
		rm.seats[1].rematch = false
		rm.startCountdownLocked()
	}
}

func (rm *room) startCountdownLocked() {
	rm.inCountdown = true
	rm.seats[0].ready = false
	rm.seats[1].ready = false
	ms := int(rm.srv.cfg.Countdown / time.Millisecond)
	for i := 0; i < 2; i++ {
		if rm.seats[i].client != nil {
			rm.seats[i].client.enqueue(proto.ServerMessage{
				Type:  "countdown",
				Round: 1,
				Ms:    ms,
			})
		}
	}

	rm.srv.wg.Add(1)
	go func() {
		defer rm.srv.wg.Done()
		timer := time.NewTimer(rm.srv.cfg.Countdown)
		defer timer.Stop()
		select {
		case <-timer.C:
		case <-rm.srv.ctx.Done():
			return
		}
		rm.mu.Lock()
		if rm.closed || !rm.inCountdown {
			rm.mu.Unlock()
			return
		}
		rm.inCountdown = false
		seed := randomUint64()
		rm.matchID = randomToken()
		rm.lastMatchEnd = [2]*proto.ServerMessage{}
		now := time.Now()
		rm.match = duel.New(rm.mode, seed, rm.lessons, now)
		rm.emitOutsLocked(rm.match.InitialDeals())
		// Item 5: treat any seat absent at match start as disconnected immediately.
		for i := 0; i < 2; i++ {
			if rm.seats[i].client == nil {
				outs, _ := rm.match.Apply(duel.Player(i), duel.Event{Kind: duel.EvDisconnect}, now)
				rm.emitOutsLocked(outs)
			}
		}
		rm.broadcastStateLocked(true)
		stopCh := make(chan struct{})
		rm.stopTick = stopCh
		rm.mu.Unlock()

		rm.runTicker(stopCh)
	}()
}

func (rm *room) runTicker(stopCh chan struct{}) {
	ticker := time.NewTicker(rm.srv.cfg.TickInterval)
	defer ticker.Stop()
	for {
		select {
		case <-stopCh:
			return
		case <-rm.srv.ctx.Done():
			return
		case now := <-ticker.C:
			rm.mu.Lock()
			if rm.closed || rm.match == nil || rm.match.Finished() {
				rm.mu.Unlock()
				return
			}
			outs := rm.match.Tick(now)
			rm.emitOutsLocked(outs)
			rm.broadcastStateLocked(hasResultOut(outs))
			done := rm.match.Finished()
			rm.mu.Unlock()
			if done {
				return
			}
		}
	}
}

func (rm *room) handleGameEvent(p duel.Player, ev duel.Event) {
	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed || rm.match == nil || rm.match.Finished() {
		return
	}
	rm.lastActive = time.Now()
	outs, err := rm.match.Apply(p, ev, time.Now())
	if err != nil {
		if rm.seats[p].client != nil {
			rm.seats[p].client.sendErr("invalid_action", err.Error())
		}
		return
	}
	rm.emitOutsLocked(outs)
	if len(outs) > 0 {
		rm.broadcastStateLocked(hasResultOut(outs))
	}
}

func (rm *room) handleClientDisconnect(c *clientConn) {
	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed {
		return
	}
	if rm.pending == c {
		rm.pending = nil
		if rm.seats[0].client != nil {
			rm.seats[0].client.enqueue(proto.ServerMessage{
				Type:   "peer",
				Status: "left",
			})
		}
		return
	}
	seat := -1
	for i := 0; i < 2; i++ {
		if rm.seats[i].client == c {
			seat = i
			break
		}
	}
	if seat < 0 {
		return
	}
	rm.seats[seat].client = nil
	rm.seats[seat].ready = false
	rm.seats[seat].rematch = false
	rm.lastActive = time.Now()

	if rm.match != nil && !rm.match.Finished() {
		outs, _ := rm.match.Apply(duel.Player(seat), duel.Event{Kind: duel.EvDisconnect}, time.Now())
		rm.emitOutsLocked(outs)
		rm.broadcastStateLocked(hasResultOut(outs))
		return
	}
	// Keep room alive for EmptyRoomGrace (15s) on a brief drop so the player can resume.
	if rm.seats[0].client == nil && rm.seats[1].client == nil {
		if rm.emptySince.IsZero() {
			rm.emptySince = time.Now()
		}
	}
}

func (rm *room) handleLeave(c *clientConn) {
	c.mu.Lock()
	c.room = nil
	c.seat = -1
	c.pending = false
	c.mu.Unlock()

	rm.mu.Lock()
	defer rm.mu.Unlock()
	if rm.closed {
		return
	}
	if rm.pending == c {
		rm.pending = nil
		if rm.seats[0].client != nil {
			rm.seats[0].client.enqueue(proto.ServerMessage{
				Type:   "peer",
				Status: "left",
			})
		}
		return
	}
	seat := -1
	for i := 0; i < 2; i++ {
		if rm.seats[i].client == c {
			seat = i
			break
		}
	}
	if seat >= 0 {
		rm.seats[seat].client = nil
		rm.seats[seat].ready = false
		rm.seats[seat].rematch = false
		// Item 9: invalidate resume tokens immediately on leave.
		rm.seats[seat].token = ""
		rm.seats[seat].prevToken = ""
		if rm.match != nil && !rm.match.Finished() {
			outs, _ := rm.match.Apply(duel.Player(seat), duel.Event{Kind: duel.EvForfeit}, time.Now())
			rm.emitOutsLocked(outs)
			rm.broadcastStateLocked(hasResultOut(outs))
		}
		// Item 8: notify opponent that this player left (including after a match).
		other := 1 - seat
		if rm.seats[other].client != nil {
			rm.seats[other].client.enqueue(proto.ServerMessage{
				Type:   "peer",
				Status: "left",
			})
		}
		if rm.seats[0].client == nil && rm.seats[1].client == nil {
			if rm.pending != nil {
				rm.pending.turnAway("not_found", "host left")
				rm.pending = nil
			}
			rm.closeLocked()
		}
	}
}

func (rm *room) sendDealLocked(seat int, d duel.DealtRep) {
	cl := rm.seats[seat].client
	if cl == nil {
		return
	}
	cl.enqueue(proto.ServerMessage{
		Type:    "deal",
		Round:   d.Round,
		Idx:     d.Idx,
		Rep:     d.ID,
		Curse:   string(d.Curse),
		LockKey: d.LockKey,
		Par:     d.EffectivePar,
	})
}

func (rm *room) sendStateToLocked(seat int) {
	cl := rm.seats[seat].client
	if cl == nil || rm.match == nil {
		return
	}
	st := rm.match.Snapshot(duel.Player(seat))
	cl.enqueue(proto.StateMessage{
		Type:     "state",
		Seq:      rm.seq,
		Round:    st.Round,
		You:      st.You,
		Foe:      st.Foe,
		Incoming: st.Incoming,
		SuddenMs: st.SuddenMs,
	})
}

func hasResultOut(outs []duel.Out) bool {
	for _, o := range outs {
		if o.Kind == duel.OutRoundEnd || o.Kind == duel.OutMatchEnd {
			return true
		}
	}
	return false
}

func (rm *room) broadcastStateLocked(force bool) {
	if rm.match == nil {
		return
	}
	now := time.Now()
	if !force && !rm.lastStateBroadcast.IsZero() && now.Sub(rm.lastStateBroadcast) < 100*time.Millisecond {
		return
	}
	rm.lastStateBroadcast = now
	rm.seq++
	rm.sendStateToLocked(0)
	rm.sendStateToLocked(1)
}

func (rm *room) emitOutsLocked(outs []duel.Out) {
	for _, o := range outs {
		switch o.Kind {
		case duel.OutDeal:
			rm.sendDealLocked(int(o.To), o.Deal)
		case duel.OutEvent:
			msg := proto.ServerMessage{
				Type:  "event",
				Kind:  o.EventKind,
				By:    int(o.By),
				Value: o.Value,
				Curse: string(o.CastKind),
			}
			for i := 0; i < 2; i++ {
				if rm.seats[i].client != nil {
					rm.seats[i].client.enqueue(msg)
				}
			}
		case duel.OutPeer:
			msg := proto.ServerMessage{
				Type:    "peer",
				Status:  o.PeerState,
				GraceMs: o.GraceMs,
			}
			other := o.Peer.Other()
			if rm.seats[other].client != nil {
				rm.seats[other].client.enqueue(msg)
			}
		case duel.OutRoundEnd:
			for i := 0; i < 2; i++ {
				if rm.seats[i].client != nil {
					rm.seats[i].client.enqueue(proto.ServerMessage{
						Type:   "round_end",
						Round:  o.Round,
						Winner: winnerLabel(o.Winner, i),
						Reason: o.Reason,
						Stats:  statsForSeat(o.Stats, i),
					})
				}
			}
		case duel.OutMatchEnd:
			rm.srv.logf("match finished")
			for i := 0; i < 2; i++ {
				endMsg := proto.ServerMessage{
					Type:    "match_end",
					Result:  winnerLabel(o.Winner, i),
					Reason:  o.Reason,
					Stats:   statsForSeat(o.Stats, i),
					MatchID: rm.matchID,
				}
				cp := endMsg
				rm.lastMatchEnd[i] = &cp
				if rm.seats[i].client != nil {
					rm.seats[i].client.enqueue(endMsg)
				}
			}
			if rm.stopTick != nil {
				close(rm.stopTick)
				rm.stopTick = nil
			}
		}
	}
}

func winnerLabel(w duel.Winner, seat int) string {
	switch w {
	case duel.WinnerDraw:
		return "draw"
	case duel.WinnerVoid:
		return "void"
	case duel.WinnerP0:
		if seat == 0 {
			return "win"
		}
		return "loss"
	case duel.WinnerP1:
		if seat == 1 {
			return "win"
		}
		return "loss"
	default:
		return "draw"
	}
}

func statsForSeat(st duel.MatchStats, seat int) *proto.StatsPayload {
	var roundScores []proto.RoundScorePayload
	if len(st.RoundScores) > 0 {
		roundScores = make([]proto.RoundScorePayload, 0, len(st.RoundScores))
		for _, rs := range st.RoundScores {
			yd, fd := rs.P0Damage, rs.P1Damage
			if seat != 0 {
				yd, fd = rs.P1Damage, rs.P0Damage
			}
			roundScores = append(roundScores, proto.RoundScorePayload{
				Round:      rs.Round,
				YourDamage: yd,
				FoeDamage:  fd,
				Result:     winnerLabel(rs.Winner, seat),
			})
		}
	}
	if seat == 0 {
		return &proto.StatsPayload{
			YourDamage:    st.P0Damage,
			FoeDamage:     st.P1Damage,
			YourCancelled: st.P0Cancelled,
			FoeCancelled:  st.P1Cancelled,
			YourCrits:     st.P0Crits,
			FoeCrits:      st.P1Crits,
			YourKeys:      st.P0Keys,
			FoeKeys:       st.P1Keys,
			BestCombo:     st.P0BestCombo,
			YourWins:      st.P0Wins,
			FoeWins:       st.P1Wins,
			Rounds:        st.Rounds,
			RoundScores:   roundScores,
		}
	}
	return &proto.StatsPayload{
		YourDamage:    st.P1Damage,
		FoeDamage:     st.P0Damage,
		YourCancelled: st.P1Cancelled,
		FoeCancelled:  st.P0Cancelled,
		YourCrits:     st.P1Crits,
		FoeCrits:      st.P0Crits,
		YourKeys:      st.P1Keys,
		FoeKeys:       st.P0Keys,
		BestCombo:     st.P1BestCombo,
		YourWins:      st.P1Wins,
		FoeWins:       st.P0Wins,
		Rounds:        st.Rounds,
		RoundScores:   roundScores,
	}
}

func (rm *room) closeLocked() {
	if rm.closed {
		return
	}
	rm.closed = true
	if rm.stopTick != nil {
		close(rm.stopTick)
		rm.stopTick = nil
	}
	rm.srv.mu.Lock()
	delete(rm.srv.rooms, rm.code)
	rm.srv.mu.Unlock()
}

func (rm *room) closeAll() {
	rm.mu.Lock()
	c0 := rm.seats[0].client
	c1 := rm.seats[1].client
	cp := rm.pending
	rm.closeLocked()
	rm.mu.Unlock()

	if c0 != nil {
		c0.closeConn(websocket.StatusGoingAway, "server shutdown")
	}
	if c1 != nil {
		c1.closeConn(websocket.StatusGoingAway, "server shutdown")
	}
	if cp != nil {
		cp.closeConn(websocket.StatusGoingAway, "server shutdown")
	}
}

func (s *Server) reapLoop() {
	ticker := time.NewTicker(s.cfg.ReapInterval)
	defer ticker.Stop()
	for {
		select {
		case <-s.ctx.Done():
			return
		case now := <-ticker.C:
			s.mu.Lock()
			s.pruneJoinHistoryLocked(now)
			rooms := make([]*room, 0, len(s.rooms))
			for _, r := range s.rooms {
				rooms = append(rooms, r)
			}
			s.mu.Unlock()

			for _, r := range rooms {
				r.mu.Lock()
				expired := false
				if !r.closed {
					if !r.emptySince.IsZero() && now.Sub(r.emptySince) >= s.cfg.EmptyRoomGrace {
						expired = true
					} else if r.seats[1].name == "" && now.Sub(r.createdAt) >= s.cfg.WaitingRoomTimeout {
						expired = true
					} else if now.Sub(r.lastActive) >= s.cfg.IdleRoomTimeout {
						expired = true
					}
				}
				r.mu.Unlock()
				if expired {
					r.closeAll()
				}
			}
		}
	}
}

func randomRoomCode() string {
	var buf [proto.RoomCodeLen]byte
	var raw [proto.RoomCodeLen]byte
	_, _ = rand.Read(raw[:])
	for i := 0; i < proto.RoomCodeLen; i++ {
		buf[i] = proto.RoomCodeAlpha[int(raw[i])%len(proto.RoomCodeAlpha)]
	}
	return string(buf[:])
}

func randomToken() string {
	var b [16]byte // 128-bit random
	_, _ = rand.Read(b[:])
	return base64.RawURLEncoding.EncodeToString(b[:])
}

func randomUint64() uint64 {
	var b [8]byte
	_, _ = rand.Read(b[:])
	return binary.LittleEndian.Uint64(b[:])
}
