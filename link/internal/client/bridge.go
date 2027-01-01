package client

import (
	"bufio"
	"context"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"maps"
	"strings"
	"sync"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

type BridgeOptions struct {
	ReconnectWindow time.Duration
	RootCAs         *x509.CertPool
}

type targetSpec struct {
	URL    string `json:"url"`
	Invite string `json:"invite"`
	Code   string `json:"code"`
}

func parseTargetLine(line []byte) (DialConfig, string, error) {
	var spec targetSpec
	if err := json.Unmarshal(line, &spec); err != nil {
		return DialConfig{}, "", fmt.Errorf("invalid target line: %w", err)
	}
	if spec.Invite != "" {
		inv, err := proto.ParseInvite(spec.Invite)
		if err != nil {
			return DialConfig{}, "", err
		}
		return DialConfig{
			URL: "wss://" + inv.HostPort + "/v1/duel",
			Pin: inv.Pin,
		}, inv.Code, nil
	}
	if spec.URL != "" {
		if _, err := ParseTargetURL(spec.URL); err != nil {
			return DialConfig{}, "", err
		}
		code := ""
		if spec.Code != "" {
			norm, ok := proto.NormalizeRoomCode(spec.Code)
			if !ok {
				return DialConfig{}, "", errors.New("invalid room code in target line")
			}
			code = norm
		}
		return DialConfig{URL: spec.URL}, code, nil
	}
	return DialConfig{}, "", errors.New("target line must contain url or invite")
}

// RunBridge runs the stdio <-> WebSocket bridge (`neoquest-link connect`).
// The first stdin line must be {"url":...} or {"invite":...}.
// Stdout emits only newline-delimited valid JSON. Human logs go to stderr only.
func RunBridge(ctx context.Context, stdin io.Reader, stdout, stderr io.Writer, opts BridgeOptions) error {
	if opts.ReconnectWindow <= 0 {
		opts.ReconnectWindow = duel.DisconnectGrace
	}

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()

	var outMu sync.Mutex
	writeJSON := func(v any) {
		b, err := json.Marshal(v)
		if err != nil {
			return
		}
		outMu.Lock()
		_, _ = stdout.Write(append(b, '\n'))
		outMu.Unlock()
	}
	writeRawLine := func(b []byte) {
		outMu.Lock()
		_, _ = stdout.Write(b)
		_, _ = stdout.Write([]byte{'\n'})
		outMu.Unlock()
	}
	emitStatus := func(status string, rttMs int) {
		writeJSON(map[string]any{
			"t":      "link",
			"status": status,
			"rtt_ms": rttMs,
		})
	}

	sc := bufio.NewScanner(stdin)
	sc.Buffer(make([]byte, 0, proto.MaxMessageBytes), proto.MaxMessageBytes*2)
	if !sc.Scan() {
		return sc.Err()
	}
	dialCfg, _, err := parseTargetLine(sc.Bytes())
	if err != nil {
		emitStatus("offline", 0)
		fmt.Fprintf(stderr, "target error: %v\n", err)
		return err
	}
	dialCfg.RootCAs = opts.RootCAs

	// Pump remaining stdin lines into a channel so closing stdin cancels everything promptly.
	inCh := make(chan []byte, 32)
	stdinClosed := make(chan struct{})
	go func() {
		defer close(stdinClosed)
		defer close(inCh)
		for sc.Scan() {
			line := append([]byte(nil), sc.Bytes()...)
			if len(strings.TrimSpace(string(line))) == 0 {
				continue
			}
			select {
			case inCh <- line:
			case <-ctx.Done():
				return
			}
		}
		cancel()
	}()

	// Before anything from the server, so the game can see whether this helper fits.
	// Helper 0.1.0 does not say it.
	writeJSON(map[string]any{
		"t":     "helper",
		"v":     proto.Version,
		"build": proto.Build,
		"deck":  deck.Fingerprint(),
	})

	var (
		stateMu     sync.Mutex
		hello       map[string]any // as the game sent it, for a reconnect
		resumeToken string
		hadOnline   bool
	)

	connectOnce := func() (*websocket.Conn, int, error) {
		dCtx, dCancel := context.WithTimeout(ctx, 5*time.Second)
		defer dCancel()
		start := time.Now()
		c, err := Dial(dCtx, dialCfg)
		rtt := int(time.Since(start) / time.Millisecond)
		return c, rtt, err
	}

	emitStatus("connecting", 0)
	conn, rtt, err := connectOnce()
	if err != nil {
		emitStatus("offline", 0)
		fmt.Fprintf(stderr, "connect failed: %v\n", err)
		return err
	}
	hadOnline = true
	emitStatus("online", rtt)

	for {
		// Run active session until read error, write error, or ctx cancelled.
		sessionErr := runSession(ctx, conn, inCh, writeRawLine, &stateMu, &hello, &resumeToken)
		_ = conn.CloseNow()

		// Exit cleanly if stdin closed or parent ctx cancelled.
		if ctx.Err() != nil {
			emitStatus("offline", 0)
			return nil
		}
		// Never reconnect if server version mismatches or sent malformed/hostile payload.
		if errors.Is(sessionErr, proto.ErrVersionMismatch) {
			code := proto.CodeVersion
			if errors.Is(sessionErr, proto.ErrOutdated) {
				code = proto.CodeOutdated
			}
			writeJSON(map[string]any{
				"t":    "error",
				"code": code,
				"msg":  "protocol version mismatch",
			})
			emitStatus("offline", 0)
			fmt.Fprintf(stderr, "disconnected: protocol version mismatch\n")
			return sessionErr
		}
		if errors.Is(sessionErr, errHostileServer) {
			writeJSON(map[string]any{
				"t":    "error",
				"code": "protocol_violation",
				"msg":  "invalid server message",
			})
			emitStatus("offline", 0)
			fmt.Fprintf(stderr, "disconnected: invalid server message\n")
			return sessionErr
		}

		stateMu.Lock()
		tok := resumeToken
		resume := maps.Clone(hello)
		stateMu.Unlock()

		if !hadOnline || tok == "" || resume == nil {
			emitStatus("offline", 0)
			return sessionErr
		}

		resume["resume"] = tok

		// Reconnect loop up to ReconnectWindow (15s), re-verifying TLS & pin every time.
		emitStatus("reconnecting", 0)
		deadline := time.Now().Add(opts.ReconnectWindow)
		backoff := 200 * time.Millisecond
		var reconnected *websocket.Conn
		var newRTT int

		for time.Now().Before(deadline) && ctx.Err() == nil {
			c, r, derr := connectOnce()
			if derr == nil {
				// Send hello with resume token immediately.
				helloMsg, _ := json.Marshal(resume)
				wCtx, wCancel := context.WithTimeout(ctx, 3*time.Second)
				werr := c.Write(wCtx, websocket.MessageText, helloMsg)
				wCancel()
				if werr == nil {
					reconnected = c
					newRTT = r
					break
				}
				_ = c.CloseNow()
			}
			select {
			case <-ctx.Done():
			case <-time.After(backoff):
				if backoff < time.Second {
					backoff *= 2
				}
			}
		}

		if reconnected == nil {
			emitStatus("offline", 0)
			return errors.New("reconnect timed out")
		}
		conn = reconnected
		emitStatus("online", newRTT)
	}
}

var errHostileServer = errors.New("malformed or oversized server message")

func runSession(
	ctx context.Context,
	conn *websocket.Conn,
	inCh <-chan []byte,
	writeRawLine func([]byte),
	stateMu *sync.Mutex,
	hello *map[string]any,
	resumeToken *string,
) error {
	sessCtx, sessCancel := context.WithCancel(ctx)
	defer sessCancel()

	errCh := make(chan error, 2)

	// Reader goroutine: WS -> stdout
	go func() {
		for {
			_, data, err := conn.Read(sessCtx)
			if err != nil {
				errCh <- err
				return
			}
			sanitized, tok, err := proto.SanitizeServerMessage(data)
			if err != nil {
				if errors.Is(err, proto.ErrVersionMismatch) {
					errCh <- err
				} else {
					errCh <- fmt.Errorf("%w: %v", errHostileServer, err)
				}
				return
			}
			if tok != "" {
				stateMu.Lock()
				*resumeToken = tok
				stateMu.Unlock()
				// Confirm receipt of rotated token promptly so the server invalidates the previous token.
				wCtx, wCancel := context.WithTimeout(sessCtx, 2*time.Second)
				_ = conn.Write(wCtx, websocket.MessageText, []byte(`{"t":"ack"}`))
				wCancel()
			}
			writeRawLine(sanitized)
		}
	}()

	// Writer goroutine: stdin -> WS
	go func() {
		for {
			select {
			case <-sessCtx.Done():
				errCh <- sessCtx.Err()
				return
			case line, ok := <-inCh:
				if !ok {
					errCh <- io.EOF
					return
				}
				// Keep the hello so reconnect can resume automatically.
				if parsed, err := proto.ParseClientMessage(line); err == nil && parsed.Type == "hello" {
					var sent map[string]any
					if json.Unmarshal(line, &sent) == nil {
						stateMu.Lock()
						*hello = sent
						stateMu.Unlock()
					}
				}
				wCtx, wCancel := context.WithTimeout(sessCtx, 5*time.Second)
				err := conn.Write(wCtx, websocket.MessageText, line)
				wCancel()
				if err != nil {
					errCh <- err
					return
				}
			}
		}
	}()

	err := <-errCh
	sessCancel()
	return err
}
