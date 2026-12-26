#!/bin/sh
# NeoQuest Duel MITM proof script
# Proves:
#   1. Rogue MITM TLS certificate is refused by pinned LAN client.
#   2. Plaintext ws:// downgrade (non-loopback and against --lan server) is refused.
#   3. Flipped bytes in transit on --lan TLS 1.3 end the connection instead of altering the match.
#   4. Passive wire capture of a --lan match contains no nickname, room code, or resume token.
#   5. Positive control: the same proxy CAN read and modify a loopback plaintext ws:// session.

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
GO_BIN="${GOROOT:+$GOROOT/bin/}go"
if [ ! -x "$GO_BIN" ]; then
  GO_BIN=$(command -v go)
fi

TMP=$(mktemp -d)
LAN_PID=""
PLAIN_PID=""
PROXY_PID=""

cleanup() {
  for p in "$PROXY_PID" "$LAN_PID" "$PLAIN_PID"; do
    if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
      kill "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    fi
  done
  rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

BIN="$TMP/neoquest-link"
PROXY_BIN="$TMP/mitm-proxy"

printf '[mitm] building neoquest-link and intercepting proxy...\n'
(cd "$ROOT/link" && "$GO_BIN" build -o "$BIN" .)

cat >"$TMP/proxy.go" <<'EOF'
package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"flag"
	"fmt"
	"io"
	"math/big"
	"net"
	"os"
	"sync/atomic"
	"time"
)

func selfSigned() tls.Certificate {
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		panic(err)
	}
	tmpl := &x509.Certificate{
		SerialNumber: big.NewInt(999999),
		Subject:      pkix.Name{CommonName: "rogue-mitm"},
		NotBefore:    time.Now().Add(-time.Hour),
		NotAfter:     time.Now().Add(time.Hour),
		KeyUsage:     x509.KeyUsageDigitalSignature,
		ExtKeyUsage:  []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IPAddresses:  []net.IP{net.ParseIP("127.0.0.1")},
		DNSNames:     []string{"localhost"},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		panic(err)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: priv}
}

func main() {
	mode := flag.String("mode", "capture", "rogue-tls|flip|capture|tamper-plain")
	target := flag.String("target", "", "upstream host:port")
	capFile := flag.String("cap", "", "capture file path")
	flipAfter := flag.Int64("flip-after", 2200, "bytes before flipping one bit")
	flag.Parse()

	var capOut *os.File
	if *capFile != "" {
		f, err := os.Create(*capFile)
		if err != nil {
			panic(err)
		}
		defer f.Close()
		capOut = f
	}

	rawLn, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	var ln net.Listener = rawLn
	if *mode == "rogue-tls" {
		ln = tls.NewListener(rawLn, &tls.Config{
			MinVersion:   tls.VersionTLS13,
			MaxVersion:   tls.VersionTLS13,
			Certificates: []tls.Certificate{selfSigned()},
		})
	}
	fmt.Printf("LISTEN %s\n", rawLn.Addr().String())
	_ = os.Stdout.Sync()

	var totalBytes atomic.Int64
	var flipped atomic.Bool

	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		go func(client net.Conn) {
			defer client.Close()
			var up net.Conn
			var derr error
			if *mode == "rogue-tls" {
				up, derr = tls.Dial("tcp", *target, &tls.Config{
					MinVersion:         tls.VersionTLS13,
					InsecureSkipVerify: true, // attacker proxy ignores upstream cert
				})
			} else {
				up, derr = net.Dial("tcp", *target)
			}
			if derr != nil {
				return
			}
			defer up.Close()

			pipe := func(dst io.Writer, src io.Reader, fromClient bool) {
				buf := make([]byte, 4096)
				for {
					n, rerr := src.Read(buf)
					if n > 0 {
						chunk := buf[:n]
						if capOut != nil {
							_, _ = capOut.Write(chunk)
						}
						if *mode == "flip" && !fromClient {
							cur := totalBytes.Add(int64(n))
							if cur >= *flipAfter && flipped.CompareAndSwap(false, true) {
								chunk[n-1] ^= 0x01
							}
						}
						if *mode == "tamper-plain" && !fromClient {
							// Rewrite plaintext server response substring "ControlUser" -> "TamperUser!" (same length)
							oldB := []byte("ControlUser")
							newB := []byte("TamperUser!")
							for i := 0; i+len(oldB) <= len(chunk); i++ {
								match := true
								for j := range oldB {
									if chunk[i+j] != oldB[j] {
										match = false
										break
									}
								}
								if match {
									copy(chunk[i:i+len(newB)], newB)
								}
							}
						}
						if _, werr := dst.Write(chunk); werr != nil {
							return
						}
					}
					if rerr != nil {
						return
					}
				}
			}

			done := make(chan struct{})
			go func() {
				pipe(up, client, true)
				close(done)
			}()
			pipe(client, up, false)
			<-done
		}(c)
	}
}
EOF

"$GO_BIN" build -o "$PROXY_BIN" "$TMP/proxy.go"

start_proxy() {
  mode="$1"
  target="$2"
  cap="${3:-}"
  if [ -n "$PROXY_PID" ] && kill -0 "$PROXY_PID" 2>/dev/null; then
    kill "$PROXY_PID" 2>/dev/null || true
    wait "$PROXY_PID" 2>/dev/null || true
  fi
  PROXY_OUT="$TMP/proxy_${mode}.out"
  if [ -n "$cap" ]; then
    "$PROXY_BIN" -mode "$mode" -target "$target" -cap "$cap" >"$PROXY_OUT" 2>&1 &
  else
    "$PROXY_BIN" -mode "$mode" -target "$target" >"$PROXY_OUT" 2>&1 &
  fi
  PROXY_PID=$!
  i=0
  while [ "$i" -lt 50 ]; do
    if grep -q '^LISTEN ' "$PROXY_OUT" 2>/dev/null; then
      PROXY_ADDR=$(sed -n 's/^LISTEN //p' "$PROXY_OUT" | head -n 1)
      return 0
    fi
    sleep 0.1
    i=$((i + 1))
  done
  printf 'FAIL: proxy %s did not start\n' "$mode" >&2
  exit 1
}

# Start --lan server on loopback
LAN_OUT="$TMP/lan_srv.out"
"$BIN" serve --lan --addr 127.0.0.1:0 >"$LAN_OUT" 2>"$TMP/lan_srv.err" &
LAN_PID=$!
i=0
INVITE=""
while [ "$i" -lt 50 ]; do
  if grep -q '^invite: ' "$LAN_OUT" 2>/dev/null; then
    INVITE=$(sed -n 's/^invite: //p' "$LAN_OUT" | head -n 1)
    break
  fi
  sleep 0.1
  i=$((i + 1))
done
if [ -z "$INVITE" ]; then
  printf 'FAIL: --lan server did not print invite\n' >&2
  exit 1
fi

# Parse nq1.<host:port>.<pin>.<code>
REST="${INVITE#nq1.}"
LAN_CODE="${REST##*.}"
BEFORE_CODE="${REST%.*}"
LAN_PIN="${BEFORE_CODE##*.}"
LAN_ADDR="${BEFORE_CODE%.*}"

printf '[mitm] 1/5 testing rogue MITM certificate refusal...\n'
start_proxy rogue-tls "$LAN_ADDR"
ROGUE_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"
if printf '{"invite":"%s"}\n' "$ROGUE_INVITE" | "$BIN" connect >"$TMP/rogue.out" 2>"$TMP/rogue.err"; then
  printf 'FAIL: rogue MITM certificate was NOT refused\n' >&2
  exit 1
fi
if grep -q '"status":"online"' "$TMP/rogue.out"; then
  printf 'FAIL: client went online through rogue MITM certificate\n' >&2
  exit 1
fi
printf '[mitm] PASS 1/5: rogue MITM certificate refused\n'

printf '[mitm] 2/5 testing plain ws:// downgrade refusal...\n'
if printf '{"url":"ws://192.0.2.1:8787/v1/duel"}\n' | "$BIN" connect >"$TMP/ws1.out" 2>"$TMP/ws1.err"; then
  printf 'FAIL: non-loopback ws:// was NOT refused\n' >&2
  exit 1
fi
if printf '{"url":"ws://%s/v1/duel"}\n' "$LAN_ADDR" | "$BIN" connect >"$TMP/ws2.out" 2>"$TMP/ws2.err"; then
  printf 'FAIL: plain ws:// to --lan TLS server was NOT refused\n' >&2
  exit 1
fi
printf '[mitm] PASS 2/5: plain ws:// downgrade refused\n'

printf '[mitm] 3/5 testing active byte-flip detection on TLS 1.3...\n'
start_proxy flip "$LAN_ADDR"
FLIP_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"
{
  printf '{"invite":"%s"}\n' "$FLIP_INVITE"
  printf '{"t":"hello","v":1,"name":"FlipTest","cleared":["1.1","1.2"]}\n'
  printf '{"t":"create","mode":"normal"}\n'
  sleep 1
  printf '{"t":"ready"}\n'
  printf '{"t":"ready"}\n'
  printf '{"t":"ready"}\n'
  printf '{"t":"ready"}\n'
  sleep 1
} | "$BIN" connect >"$TMP/flip.out" 2>"$TMP/flip.err" || true
if ! grep -q '"status":"offline"\|"status":"reconnecting"' "$TMP/flip.out"; then
  printf 'FAIL: byte flip did not break the TLS connection\n' >&2
  cat "$TMP/flip.out" >&2
  exit 1
fi
printf '[mitm] PASS 3/5: flipped bytes terminated the TLS 1.3 connection\n'

printf '[mitm] 4/5 testing passive wire capture on --lan match...\n'
LAN_CAP="$TMP/lan.cap"
start_proxy capture "$LAN_ADDR" "$LAN_CAP"
CAP_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"

# Run two connect clients through the capturing proxy to complete a match
H_IN="$TMP/h.in"
J_IN="$TMP/j.in"
mkfifo "$H_IN" "$J_IN"

"$BIN" connect <"$H_IN" >"$TMP/h.out" 2>"$TMP/h.err" &
HPID=$!
"$BIN" connect <"$J_IN" >"$TMP/j.out" 2>"$TMP/j.err" &
JPID=$!

exec 3>"$H_IN"
exec 4>"$J_IN"

printf '{"invite":"%s"}\n' "$CAP_INVITE" >&3
printf '{"t":"hello","v":1,"name":"AliceSecret","cleared":["1.1","1.2"]}\n' >&3
printf '{"t":"create","mode":"normal"}\n' >&3

# Wait for host room message
i=0
while [ "$i" -lt 50 ]; do
  if grep -q '"t":"room"' "$TMP/h.out" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done
H_CODE=$(sed -n 's/.*"code":"\([^"]*\)".*/\1/p' "$TMP/h.out" | head -n 1)
H_TOKEN=$(sed -n 's/.*"token":"\([^"]*\)".*/\1/p' "$TMP/h.out" | head -n 1)

printf '{"invite":"%s"}\n' "$CAP_INVITE" >&4
printf '{"t":"hello","v":1,"name":"BobSecret","cleared":["1.1","1.2"]}\n' >&4
printf '{"t":"join","code":"%s"}\n' "$H_CODE" >&4

i=0
while [ "$i" -lt 50 ]; do
  if grep -q '"status":"join_request"' "$TMP/h.out" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done
printf '{"t":"accept","yes":true}\n' >&3

i=0
while [ "$i" -lt 50 ]; do
  if grep -q '"t":"room"' "$TMP/j.out" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done
J_TOKEN=$(sed -n 's/.*"token":"\([^"]*\)".*/\1/p' "$TMP/j.out" | head -n 1)

printf '{"t":"ready"}\n' >&3
printf '{"t":"ready"}\n' >&4
sleep 3.5
printf '{"t":"forfeit"}\n' >&4

i=0
while [ "$i" -lt 50 ]; do
  if grep -q '"t":"match_end"' "$TMP/h.out" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done

exec 3>&-
exec 4>&-
wait "$HPID" 2>/dev/null || true
wait "$JPID" 2>/dev/null || true

if ! grep -q '"t":"match_end"' "$TMP/h.out"; then
  printf 'FAIL: --lan match through capture proxy did not finish\n' >&2
  exit 1
fi
for secret in "AliceSecret" "BobSecret" "$H_CODE" "$H_TOKEN" "$J_TOKEN"; do
  if [ -n "$secret" ] && grep -a -F -q "$secret" "$LAN_CAP"; then
    printf 'FAIL: passive --lan capture leaked secret!\n' >&2
    exit 1
  fi
done
printf '[mitm] PASS 4/5: passive --lan capture contains no nickname, room code, or token\n'

printf '[mitm] 5/5 positive control on loopback plaintext ws://...\n'
PLAIN_OUT="$TMP/plain_srv.out"
"$BIN" serve --addr 127.0.0.1:0 >"$PLAIN_OUT" 2>"$TMP/plain_srv.err" &
PLAIN_PID=$!
i=0
PLAIN_URL=""
while [ "$i" -lt 50 ]; do
  if grep -q '^listening: ' "$PLAIN_OUT" 2>/dev/null; then
    PLAIN_URL=$(sed -n 's/^listening: //p' "$PLAIN_OUT" | head -n 1)
    break
  fi
  sleep 0.1
  i=$((i + 1))
done
PLAIN_ADDR=$(printf '%s' "$PLAIN_URL" | sed -n 's|^ws://\([^/]*\)/.*|\1|p')

PLAIN_CAP="$TMP/plain.cap"
start_proxy tamper-plain "$PLAIN_ADDR" "$PLAIN_CAP"
{
  printf '{"url":"ws://%s/v1/duel"}\n' "$PROXY_ADDR"
  printf '{"t":"hello","v":1,"name":"ControlUser","cleared":["1.1","1.2"]}\n'
  printf '{"t":"create","mode":"normal"}\n'
  sleep 0.5
} | "$BIN" connect >"$TMP/ctrl.out" 2>"$TMP/ctrl.err" || true

# Control must prove the proxy BOTH read plaintext AND modified it in transit
if ! grep -a -F -q "ControlUser" "$PLAIN_CAP"; then
  printf 'FAIL: positive control did not capture plaintext nickname on loopback ws://\n' >&2
  exit 1
fi
if ! grep -F -q "TamperUser!" "$TMP/ctrl.out"; then
  printf 'FAIL: positive control did not observe tampered plaintext response on loopback ws://\n' >&2
  cat "$TMP/ctrl.out" >&2
  exit 1
fi
printf '[mitm] PASS 5/5: positive control confirmed proxy reads and modifies plaintext ws://\n'
printf 'ALL MITM CHECKS PASSED\n'
