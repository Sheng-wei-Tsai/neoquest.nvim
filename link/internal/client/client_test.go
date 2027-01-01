package client_test

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/client"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

func helloLine(name string, lessons ...string) string {
	b, _ := json.Marshal(map[string]any{"t": "hello", "v": proto.Version, "name": name, "cleared": proto.ClearedEntries(lessons)})
	return string(b) + "\n"
}

func TestURLPolicyLoopbackPrivatePublicAndLookalikes(t *testing.T) {
	allowed := []string{
		"ws://127.0.0.1:8787/v1/duel",
		"ws://[::1]:8787/v1/duel",
		"wss://127.0.0.1:8787/v1/duel",
		"wss://[::1]:8787/v1/duel",
		"wss://duel.example.com/v1/duel",
		"wss://192.168.1.5:8787/v1/duel",
		"wss://[fe80::1]:8787/v1/duel",
	}
	for _, u := range allowed {
		if _, err := client.ParseTargetURL(u); err != nil {
			t.Errorf("expected URL %q to be allowed, got err: %v", u, err)
		}
	}

	rejected := []string{
		"ws://localhost:8787/v1/duel",
		"ws://duel.example.com/v1/duel",
		"ws://192.168.1.5:8787/v1/duel",
		"ws://10.0.0.1:8787/v1/duel",
		"ws://172.16.0.1:8787/v1/duel",
		"ws://0.0.0.0:8787/v1/duel",
		"ws://[::]:8787/v1/duel",
		"ws://[fc00::1]:8787/v1/duel",
		"ws://localhost.example.com/v1/duel",
		"ws://127.0.0.1.nip.io/v1/duel",
		"ws://127.0.0.1@evil.example.com/v1/duel",
		"wss://user:pass@duel.example.com/v1/duel",
		"http://127.0.0.1:8787/v1/duel",
		"https://duel.example.com/v1/duel",
		"file:///etc/passwd",
	}
	for _, u := range rejected {
		if _, err := client.ParseTargetURL(u); err == nil {
			t.Errorf("expected URL %q to be rejected", u)
		}
	}
}

func makeCert(t *testing.T, dnsNames []string, ips []net.IP, notBefore, notAfter time.Time, parent *x509.Certificate, parentKey any) (tls.Certificate, *x509.Certificate, any) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(time.Now().UnixNano()),
		Subject:               pkix.Name{CommonName: "test"},
		NotBefore:             notBefore,
		NotAfter:              notAfter,
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  parent == nil,
		DNSNames:              dnsNames,
		IPAddresses:           ips,
	}
	signerCert := tmpl
	signerKey := any(priv)
	if parent != nil {
		signerCert = parent
		signerKey = parentKey
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, signerCert, &priv.PublicKey, signerKey)
	if err != nil {
		t.Fatal(err)
	}
	leaf, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: priv, Leaf: leaf}, leaf, priv
}

func TestCertificateVerificationAndRedirectsRefused(t *testing.T) {
	now := time.Now()
	_, caCert, caKey := makeCert(t, nil, nil, now.Add(-time.Hour), now.Add(time.Hour), nil, nil)
	pool := x509.NewCertPool()
	pool.AddCert(caCert)

	startTLS := func(cert tls.Certificate, handler http.Handler) *httptest.Server {
		ts := httptest.NewUnstartedServer(handler)
		ts.TLS = &tls.Config{
			MinVersion:   tls.VersionTLS13,
			MaxVersion:   tls.VersionTLS13,
			Certificates: []tls.Certificate{cert},
		}
		ts.StartTLS()
		t.Cleanup(ts.Close)
		return ts
	}

	wsHandler := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
		if err == nil {
			_ = c.Close(websocket.StatusNormalClosure, "ok")
		}
	})

	// 1. Expired cert signed by trusted CA -> refused
	expCert, _, _ := makeCert(t, nil, []net.IP{net.ParseIP("127.0.0.1")}, now.Add(-2*time.Hour), now.Add(-time.Hour), caCert, caKey)
	tsExp := startTLS(expCert, wsHandler)
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	if _, err := client.Dial(ctx, client.DialConfig{
		URL:     strings.Replace(tsExp.URL, "https://", "wss://", 1),
		RootCAs: pool,
	}); err == nil {
		t.Fatalf("expected expired certificate to be refused")
	}

	// 2. Self-signed cert (not in RootCAs) -> refused
	selfCert, _, _ := makeCert(t, nil, []net.IP{net.ParseIP("127.0.0.1")}, now.Add(-time.Hour), now.Add(time.Hour), nil, nil)
	tsSelf := startTLS(selfCert, wsHandler)
	if _, err := client.Dial(ctx, client.DialConfig{
		URL:     strings.Replace(tsSelf.URL, "https://", "wss://", 1),
		RootCAs: pool,
	}); err == nil {
		t.Fatalf("expected self-signed certificate to be refused")
	}

	// 3. Wrong-host cert signed by trusted CA -> refused
	wrongHostCert, _, _ := makeCert(t, []string{"other.example.com"}, nil, now.Add(-time.Hour), now.Add(time.Hour), caCert, caKey)
	tsWrong := startTLS(wrongHostCert, wsHandler)
	if _, err := client.Dial(ctx, client.DialConfig{
		URL:     strings.Replace(tsWrong.URL, "https://", "wss://", 1),
		RootCAs: pool,
	}); err == nil {
		t.Fatalf("expected wrong-host certificate to be refused")
	}

	// 4. Wrong pin on pinned LAN path -> refused
	srv, err := server.Start(server.Config{Addr: "127.0.0.1:0", LAN: true})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = srv.Shutdown(context.Background()) })

	wrongPin := strings.Repeat("B", proto.PinBase64URLLen)
	if _, err := client.Dial(ctx, client.DialConfig{
		URL: "wss://" + srv.Addr() + "/v1/duel",
		Pin: wrongPin,
	}); err == nil {
		t.Fatalf("expected wrong pin to be refused")
	}

	// 5. Right pin succeeds
	cOk, err := client.Dial(ctx, client.DialConfig{
		URL: "wss://" + srv.Addr() + "/v1/duel",
		Pin: srv.LANPin(),
	})
	if err != nil {
		t.Fatalf("expected right pin to succeed, got: %v", err)
	}
	_ = cOk.CloseNow()

	// 5b. Pin on a public IP or hostname must be refused even before dialing
	for _, pubURL := range []string{
		"wss://8.8.8.8:8787/v1/duel",
		"wss://duel.example.com:8787/v1/duel",
		"wss://localhost:8787/v1/duel",
	} {
		_, err := client.Dial(ctx, client.DialConfig{
			URL: pubURL,
			Pin: srv.LANPin(),
		})
		if err == nil || !strings.Contains(err.Error(), "private or loopback") {
			t.Fatalf("expected pinned dial to public/hostname %q to be refused by policy, got: %v", pubURL, err)
		}
	}

	// 6. Redirects are NOT followed
	validCert, _, _ := makeCert(t, nil, []net.IP{net.ParseIP("127.0.0.1")}, now.Add(-time.Hour), now.Add(time.Hour), caCert, caKey)
	tsTarget := startTLS(validCert, wsHandler)
	tsRedir := startTLS(validCert, http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, tsTarget.URL, http.StatusFound)
	}))
	if _, err := client.Dial(ctx, client.DialConfig{
		URL:     strings.Replace(tsRedir.URL, "https://", "wss://", 1),
		RootCAs: pool,
	}); err == nil {
		t.Fatalf("expected HTTP redirect to be refused")
	}
}

func TestPinnedVerifyConnectionRejectsMissingCertAndResumedSession(t *testing.T) {
	pin := strings.Repeat("A", proto.PinBase64URLLen)
	cfg := client.PinnedTLSConfig(pin)
	if cfg.MinVersion != tls.VersionTLS13 || cfg.MaxVersion != tls.VersionTLS13 {
		t.Fatalf("pinned TLS must be TLS 1.3 only")
	}
	// Missing certificate
	if err := cfg.VerifyConnection(tls.ConnectionState{Version: tls.VersionTLS13}); err == nil {
		t.Fatalf("expected missing peer certificate to be refused")
	}
	// Resumed session without matching cert
	if err := cfg.VerifyConnection(tls.ConnectionState{Version: tls.VersionTLS13, DidResume: true}); err == nil {
		t.Fatalf("expected resumed session without cert to be refused")
	}
	// Resumed session with valid cert STILL refused on pinned path (or requires fresh full handshake)
	now := time.Now()
	_, leaf, _ := makeCert(t, nil, []net.IP{net.ParseIP("127.0.0.1")}, now.Add(-time.Hour), now.Add(time.Hour), nil, nil)
	realPin := proto.CertPin(leaf)
	cfg2 := client.PinnedTLSConfig(realPin)
	if err := cfg2.VerifyConnection(tls.ConnectionState{
		Version:          tls.VersionTLS13,
		DidResume:        true,
		PeerCertificates: []*x509.Certificate{leaf},
	}); err == nil {
		t.Fatalf("expected resumed session to be refused on pinned path")
	}
}

func TestBridgeMalformedServerMessageNeverReachesStdoutAndExitsOnStdinClose(t *testing.T) {
	// Malicious server sends malformed JSON
	tsBad := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
		if err != nil {
			return
		}
		defer c.CloseNow()
		_ = c.Write(r.Context(), websocket.MessageText, []byte(`not valid json \x1b[2J`))
		time.Sleep(200 * time.Millisecond)
	}))
	defer tsBad.Close()

	inR, inW := io.Pipe()
	var outBuf, errBuf bytes.Buffer
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()

	done := make(chan error, 1)
	go func() {
		done <- client.RunBridge(ctx, inR, &outBuf, &errBuf, client.BridgeOptions{
			ReconnectWindow: 300 * time.Millisecond,
		})
	}()

	_, _ = io.WriteString(inW, `{"url":"`+strings.Replace(tsBad.URL, "http://", "ws://", 1)+`"}`+"\n")
	time.Sleep(500 * time.Millisecond)
	_ = inW.Close()

	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatalf("bridge did not exit after stdin closed")
	}

	// Verify EVERY line on stdout is valid JSON and does not contain malformed server data
	sc := bufio.NewScanner(&outBuf)
	for sc.Scan() {
		line := sc.Text()
		var m map[string]any
		if err := json.Unmarshal([]byte(line), &m); err != nil {
			t.Fatalf("non-JSON line reached stdout: %q", line)
		}
		if strings.Contains(line, "not valid json") {
			t.Fatalf("malformed server payload leaked to stdout: %q", line)
		}
	}

	// Clean exit within 1s of stdin closing on a live server
	srv, err := server.Start(server.Config{Addr: "127.0.0.1:0"})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Shutdown(context.Background())

	inR2, inW2 := io.Pipe()
	var out2, err2 bytes.Buffer
	done2 := make(chan error, 1)
	go func() {
		done2 <- client.RunBridge(context.Background(), inR2, &out2, &err2, client.BridgeOptions{})
	}()
	_, _ = io.WriteString(inW2, `{"url":"ws://`+srv.Addr()+`/v1/duel"}`+"\n")
	time.Sleep(150 * time.Millisecond)
	startClose := time.Now()
	_ = inW2.Close()
	select {
	case <-done2:
		if time.Since(startClose) > time.Second {
			t.Fatalf("bridge took >1s to exit after stdin close: %v", time.Since(startClose))
		}
	case <-time.After(1500 * time.Millisecond):
		t.Fatalf("bridge hung after stdin close")
	}
}

func TestBridgeReconnectsThroughDroppingProxyAndRechecksPin(t *testing.T) {
	srv, err := server.Start(server.Config{Addr: "127.0.0.1:0", LAN: true})
	if err != nil {
		t.Fatal(err)
	}
	defer srv.Shutdown(context.Background())

	// TCP proxy that drops the first connection after forwarding a few bytes, then proxies normally.
	proxyLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer proxyLn.Close()

	var connCount atomic.Int32
	var dropMu sync.Mutex
	var firstClientConn net.Conn
	go func() {
		for {
			c, err := proxyLn.Accept()
			if err != nil {
				return
			}
			n := connCount.Add(1)
			go func(clientC net.Conn, num int32) {
				defer clientC.Close()
				up, err := net.Dial("tcp", srv.Addr())
				if err != nil {
					return
				}
				defer up.Close()
				if num == 1 {
					dropMu.Lock()
					firstClientConn = clientC
					dropMu.Unlock()
				}
				go io.Copy(up, clientC)
				io.Copy(clientC, up)
			}(c, n)
		}
	}()

	inR, inW := io.Pipe()
	outR, outW := io.Pipe()
	var errBuf bytes.Buffer
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()

	go func() {
		_ = client.RunBridge(ctx, inR, outW, &errBuf, client.BridgeOptions{
			ReconnectWindow: 5 * time.Second,
		})
		_ = outW.Close()
	}()

	inv := proto.FormatInvite(proxyLn.Addr().String(), srv.LANPin(), "XK7F2A")
	_, _ = io.WriteString(inW, `{"invite":"`+inv+`"}`+"\n")
	_, _ = io.WriteString(inW, helloLine("ReconnUser", "1.1", "1.2"))
	_, _ = io.WriteString(inW, `{"t":"create","mode":"normal"}`+"\n")

	sc := bufio.NewScanner(outR)
	gotFirstRoom := false
	gotReconnecting := false
	gotSecondRoom := false
	var firstToken string

	for sc.Scan() {
		var m proto.ServerMessage
		if err := json.Unmarshal(sc.Bytes(), &m); err != nil {
			t.Fatalf("invalid json on stdout: %s", sc.Text())
		}
		if m.Type == "room" && !gotFirstRoom {
			gotFirstRoom = true
			firstToken = m.Token
			// Drop the TCP proxy connection!
			dropMu.Lock()
			if firstClientConn != nil {
				_ = firstClientConn.Close()
			}
			dropMu.Unlock()
		} else if m.Type == "link" && m.Status == "reconnecting" {
			gotReconnecting = true
		} else if m.Type == "room" && gotFirstRoom {
			if m.Token == firstToken {
				t.Fatalf("expected rotated token after reconnect")
			}
			gotSecondRoom = true
			break
		}
	}
	_ = inW.Close()

	if !gotFirstRoom || !gotReconnecting || !gotSecondRoom {
		t.Fatalf("reconnect flow incomplete: firstRoom=%v reconnecting=%v secondRoom=%v conns=%d",
			gotFirstRoom, gotReconnecting, gotSecondRoom, connCount.Load())
	}
	if connCount.Load() < 2 {
		t.Fatalf("expected >= 2 connections through proxy, got %d", connCount.Load())
	}
}

func TestBridgeRejectsHostileServerMessagesAndBotHardening(t *testing.T) {
	hostilePayloads := []struct {
		name    string
		payload string
	}{
		{"unknown_rep", `{"t":"deal","round":1,"idx":1,"rep":"unknown-rep-99"}`},
		{"forged_link", `{"t":"link","status":"online","rtt_ms":1}`},
		{"ansi_nick_peer", `{"t":"peer","status":"join_request","name":"\u001b[2Jevil"}`},
		{"ansi_nick_room", `{"t":"room","code":"XK7F2A","token":"abcdefghijklmnopqrstuv","you":0,"players":["\u001b[31mAnn",""],"mode":"normal","lessons":["1.1","1.2"]}`},
		{"extra_field", `{"t":"welcome","v":2,"exec":"rm -rf /"}`},
		{"huge_hp", `{"t":"state","seq":1,"round":1,"you":{"hp":99999,"energy":0,"combo":0,"shields":3,"round_wins":0},"foe":{"hp":100,"energy":0,"combo":0,"shields":3,"round_wins":0},"incoming":[],"sudden_ms":90000}`},
		{"unknown_type", `{"t":"eval","code":"os.execute('id')"}`},
	}

	for _, tc := range hostilePayloads {
		t.Run("bridge_"+tc.name, func(t *testing.T) {
			ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
				if err != nil {
					return
				}
				defer c.CloseNow()
				_ = c.Write(r.Context(), websocket.MessageText, []byte(tc.payload))
				time.Sleep(200 * time.Millisecond)
			}))
			defer ts.Close()

			inR, inW := io.Pipe()
			var outBuf, errBuf bytes.Buffer
			ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
			defer cancel()

			done := make(chan error, 1)
			go func() {
				done <- client.RunBridge(ctx, inR, &outBuf, &errBuf, client.BridgeOptions{
					ReconnectWindow: 200 * time.Millisecond,
				})
			}()
			_, _ = io.WriteString(inW, `{"url":"`+strings.Replace(ts.URL, "http://", "ws://", 1)+`"}`+"\n")
			err := <-done
			_ = inW.Close()
			if err == nil {
				t.Fatalf("expected bridge to fail on hostile payload %s", tc.name)
			}

			// Hostile payload must NOT appear on stdout; one plain local error must be emitted.
			gotLocalErr := false
			sc := bufio.NewScanner(&outBuf)
			for sc.Scan() {
				line := sc.Text()
				if strings.Contains(line, "unknown-rep-99") || strings.Contains(line, "evil") || strings.Contains(line, "rm -rf") || strings.Contains(line, "os.execute") {
					t.Fatalf("hostile payload leaked to stdout: %s", line)
				}
				var m map[string]any
				if jerr := json.Unmarshal([]byte(line), &m); jerr != nil {
					t.Fatalf("invalid json on stdout: %s", line)
				}
				if m["t"] == "error" && m["code"] == "protocol_violation" {
					gotLocalErr = true
				}
				if tc.name == "forged_link" && m["t"] == "link" && m["rtt_ms"] == float64(1) {
					// Note: local online has real handshake RTT; verify forged link was rejected via protocol_violation
				}
			}
			if !gotLocalErr {
				t.Fatalf("expected plain local protocol_violation error on stdout, got:\n%s", outBuf.String())
			}
		})
	}

	// Bot must refuse unknown rep ID (server stays open to prove active rejection)
	t.Run("bot_unknown_rep", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
			if err != nil {
				return
			}
			defer c.CloseNow()
			_, _, _ = c.Read(r.Context()) // hello
			_ = c.Write(r.Context(), websocket.MessageText, []byte(`{"t":"deal","round":1,"idx":1,"rep":"bogus-rep-id"}`))
			<-r.Context().Done()
		}))
		defer ts.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_, err := client.RunBot(ctx, client.BotConfig{
			URL:  strings.Replace(ts.URL, "http://", "ws://", 1),
			Host: true,
		})
		if err == nil || !strings.Contains(err.Error(), "invalid server message") {
			t.Fatalf("expected bot to actively reject unknown rep id, got: %v", err)
		}
	})

	// Bot must bound its rep queue (server stays open to prove active rejection)
	t.Run("bot_queue_bound", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
			if err != nil {
				return
			}
			defer c.CloseNow()
			_, _, _ = c.Read(r.Context()) // hello
			for i := 1; i <= 30; i++ {
				b, _ := json.Marshal(map[string]any{"t": "deal", "round": 1, "idx": i, "rep": "1.1-01", "par": 1})
				if err := c.Write(r.Context(), websocket.MessageText, b); err != nil {
					return
				}
			}
			<-r.Context().Done()
		}))
		defer ts.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_, err := client.RunBot(ctx, client.BotConfig{
			URL:  strings.Replace(ts.URL, "http://", "ws://", 1),
			Host: true,
		})
		if err == nil || !strings.Contains(err.Error(), "queue bound") {
			t.Fatalf("expected bot to reject unbounded rep flood, got: %v", err)
		}
	})

	// Bot must not echo remote error text
	t.Run("bot_no_remote_text", func(t *testing.T) {
		ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			c, err := websocket.Accept(w, r, &websocket.AcceptOptions{CompressionMode: websocket.CompressionDisabled})
			if err != nil {
				return
			}
			defer c.CloseNow()
			_, _, _ = c.Read(r.Context()) // hello
			_ = c.Write(r.Context(), websocket.MessageText, []byte(`{"t":"error","code":"rejected","msg":"REMOTE_SECRET_INJECT"}`))
			time.Sleep(200 * time.Millisecond)
		}))
		defer ts.Close()
		ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
		defer cancel()
		_, err := client.RunBot(ctx, client.BotConfig{
			URL:  strings.Replace(ts.URL, "http://", "ws://", 1),
			Host: true,
		})
		if err == nil {
			t.Fatalf("expected bot to fail on rejected error")
		}
		if strings.Contains(err.Error(), "REMOTE_SECRET_INJECT") {
			t.Fatalf("bot leaked remote error text: %v", err)
		}
	})
}
