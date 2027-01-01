#!/bin/sh
# NeoQuest Duel MITM proof script
# Usage:
#   sh scripts/duel-mitm.sh          # run all MITM checks and controls
#   sh scripts/duel-mitm.sh --prove  # also prove a broken-pin client causes the script to fail

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
GO_BIN="${GOROOT:+$GOROOT/bin/}go"
if [ ! -x "$GO_BIN" ]; then
  GO_BIN=$(command -v go)
fi

PROVE=0
CLIENT_BIN_OVERRIDE=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    --prove)
      PROVE=1
      shift
      ;;
    --client-bin)
      CLIENT_BIN_OVERRIDE="${2:-}"
      shift 2
      ;;
    *)
      printf 'usage: %s [--prove]\n' "$0" >&2
      exit 2
      ;;
  esac
done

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

if [ "$PROVE" -eq 1 ]; then
  printf '[prove] 1/2 running duel-mitm.sh against genuine client (must PASS)...\n'
  sh "$0"
  printf '[prove] 2/2 building scratch client with broken pin check (must FAIL)...\n'
  cp -R "$ROOT/link" "$TMP/broken_link"
  # Patch PinnedTLSConfig in scratch copy so VerifyConnection always returns nil.
  python3 - "$TMP/broken_link/internal/client/transport.go" <<'PYEOF'
import sys, pathlib
p = pathlib.Path(sys.argv[1])
src = p.read_text()
old = 'VerifyConnection: func(cs tls.ConnectionState) error {'
new = 'VerifyConnection: func(cs tls.ConnectionState) error { return nil; _ = cs; // BROKEN-PIN-TEST\n'
assert old in src, "VerifyConnection anchor not found"
idx = src.index(old)
# Replace the entire VerifyConnection closure body cleanly
end = src.index('\t\t},\n\t}', idx)
patched = src[:idx] + 'VerifyConnection: func(cs tls.ConnectionState) error {\n\t\t\t_ = subtle.ConstantTimeCompare(pinBytes, pinBytes)\n\t\t\treturn nil\n\t\t},\n\t}' + src[end+len('\t\t},\n\t}'):]
p.write_text(patched)
PYEOF
  BROKEN_BIN="$TMP/broken-neoquest-link"
  (cd "$TMP/broken_link" && "$GO_BIN" build -o "$BROKEN_BIN" .)
  if sh "$0" --client-bin "$BROKEN_BIN" >"$TMP/broken_run.out" 2>&1; then
    printf 'FAIL [prove]: script PASSED against broken-pin client!\n' >&2
    cat "$TMP/broken_run.out" >&2
    exit 1
  fi
  printf '[prove] PASS: script caught broken-pin client (failed as expected):\n'
  tail -n 5 "$TMP/broken_run.out" | sed 's/^/[prove]   /'
  exit 0
fi

SRV_BIN="$TMP/neoquest-link"
PROXY_BIN="$TMP/mitm-proxy"

printf '[mitm] building neoquest-link and intercepting proxy...\n'
(cd "$ROOT/link" && "$GO_BIN" build -o "$SRV_BIN" .)

if [ -n "$CLIENT_BIN_OVERRIDE" ]; then
  CLI_BIN="$CLIENT_BIN_OVERRIDE"
else
  CLI_BIN="$SRV_BIN"
fi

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
	flipStats := flag.String("flip-stats", "", "path to write flipped byte count")
	flipAfter := flag.Int64("flip-after", 1800, "server->client bytes before flipping a bit")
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
	var flippedCount atomic.Int64

	writeFlipStats := func() {
		if *flipStats != "" {
			_ = os.WriteFile(*flipStats, []byte(fmt.Sprintf("%d\n", flippedCount.Load())), 0600)
		}
	}
	writeFlipStats()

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
							if cur >= *flipAfter {
								chunk[n-1] ^= 0x01
								flippedCount.Add(1)
								writeFlipStats()
							}
						}
						if *mode == "tamper-plain" && !fromClient {
							oldB := []byte("ControlUser")
							newB := []byte("TamperUser1")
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
  flip_stats="${4:-}"
  if [ -n "$PROXY_PID" ] && kill -0 "$PROXY_PID" 2>/dev/null; then
    kill "$PROXY_PID" 2>/dev/null || true
    wait "$PROXY_PID" 2>/dev/null || true
  fi
  PROXY_OUT="$TMP/proxy_${mode}.out"
  "$PROXY_BIN" -mode "$mode" -target "$target" -cap "$cap" -flip-stats "$flip_stats" >"$PROXY_OUT" 2>&1 &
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
"$SRV_BIN" serve --lan --addr 127.0.0.1:0 >"$LAN_OUT" 2>"$TMP/lan_srv.err" &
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

# The deck entry of a hello: helper version and the start of the SHA-256 of the exercise deck
DECK=$({ shasum -a 256 || sha256sum; } <"$ROOT/link/internal/deck/deck.json" 2>/dev/null | cut -c 1-16)
DECK="deck:$(sed -n 's/.*Build *= "\([0-9.]*\)".*/\1/p' "$ROOT/link/internal/proto/proto.go"):$DECK"

printf '[mitm] 0/5 control: genuine --lan server reaches online and gets room...\n'
{
  printf '{"invite":"%s"}\n' "$INVITE"
  printf '{"t":"hello","v":2,"name":"GenuineCtrl","cleared":["1.1,1.2","%s"]}\n' "$DECK"
  printf '{"t":"create","mode":"normal"}\n'
  sleep 0.8
} | "$CLI_BIN" connect >"$TMP/ctrl_genuine.out" 2>"$TMP/ctrl_genuine.err"
if ! grep -q '"status":"online"' "$TMP/ctrl_genuine.out" || ! grep -q '"t":"room"' "$TMP/ctrl_genuine.out"; then
  printf 'FAIL: genuine control did not reach online + room\n' >&2
  cat "$TMP/ctrl_genuine.out" "$TMP/ctrl_genuine.err" >&2
  exit 1
fi
printf '[mitm] PASS 0/5: genuine --lan control reached online and got room\n'

printf '[mitm] 1/5 testing rogue MITM certificate refusal (with stdin kept open)...\n'
start_proxy rogue-tls "$LAN_ADDR"
ROGUE_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"
ROGUE_IN="$TMP/rogue.in"
mkfifo "$ROGUE_IN"
"$CLI_BIN" connect <"$ROGUE_IN" >"$TMP/rogue.out" 2>"$TMP/rogue.err" &
RPID=$!
exec 5>"$ROGUE_IN"
printf '{"invite":"%s"}\n' "$ROGUE_INVITE" >&5
printf '{"t":"hello","v":2,"name":"Victim","cleared":["1.1,1.2","%s"]}\n' "$DECK" >&5
printf '{"t":"create","mode":"normal"}\n' >&5
# Wait up to 2s for connect to fail on its own while stdin stays open!
i=0
while [ "$i" -lt 20 ]; do
  if ! kill -0 "$RPID" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done
if kill -0 "$RPID" 2>/dev/null; then
  exec 5>&-
  kill "$RPID" 2>/dev/null || true
  wait "$RPID" 2>/dev/null || true
  printf 'FAIL: client stayed connected through rogue MITM certificate!\n' >&2
  cat "$TMP/rogue.out" "$TMP/rogue.err" >&2
  exit 1
fi
exec 5>&-
if wait "$RPID"; then
  printf 'FAIL: rogue MITM certificate exited 0\n' >&2
  exit 1
fi
if grep -q '"status":"online"' "$TMP/rogue.out"; then
  printf 'FAIL: client went online through rogue MITM certificate\n' >&2
  exit 1
fi
if ! grep -q 'server certificate pin mismatch' "$TMP/rogue.err"; then
  printf 'FAIL: expected specific pin-mismatch error on stderr, got:\n' >&2
  cat "$TMP/rogue.err" >&2
  exit 1
fi
printf '[mitm] PASS 1/5: rogue MITM certificate refused with pin-mismatch error\n'

printf '[mitm] 2/5 testing plain ws:// downgrade refusal...\n'
if { printf '{"url":"ws://192.0.2.1:8787/v1/duel"}\n'; sleep 0.5; } | "$CLI_BIN" connect >"$TMP/ws1.out" 2>"$TMP/ws1.err"; then
  printf 'FAIL: non-loopback ws:// was NOT refused\n' >&2
  exit 1
fi
if { printf '{"url":"ws://%s/v1/duel"}\n' "$LAN_ADDR"; sleep 0.5; } | "$CLI_BIN" connect >"$TMP/ws2.out" 2>"$TMP/ws2.err"; then
  printf 'FAIL: plain ws:// to --lan TLS server was NOT refused\n' >&2
  exit 1
fi
printf '[mitm] PASS 2/5: plain ws:// downgrade refused\n'

printf '[mitm] 3/5 testing active byte-flip detection on TLS 1.3 (with unflipped control)...\n'
# Control 3a: same proxy in capture (no-flip) mode MUST reach online + room cleanly
start_proxy capture "$LAN_ADDR"
NOFLIP_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"
{
  printf '{"invite":"%s"}\n' "$NOFLIP_INVITE"
  printf '{"t":"hello","v":2,"name":"NoFlipCtrl","cleared":["1.1,1.2","%s"]}\n' "$DECK"
  printf '{"t":"create","mode":"normal"}\n'
  sleep 0.8
} | "$CLI_BIN" connect >"$TMP/noflip.out" 2>"$TMP/noflip.err"
if ! grep -q '"status":"online"' "$TMP/noflip.out" || ! grep -q '"t":"room"' "$TMP/noflip.out"; then
  printf 'FAIL: unflipped proxy control did not reach online + room\n' >&2
  cat "$TMP/noflip.out" "$TMP/noflip.err" >&2
  exit 1
fi

# Check 3b: same proxy in flip mode MUST actually flip > 0 bytes AND drop the TLS session while stdin is open
FLIP_STATS="$TMP/flip.count"
start_proxy flip "$LAN_ADDR" "" "$FLIP_STATS"
FLIP_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"
FLIP_IN="$TMP/flip.in"
mkfifo "$FLIP_IN"
"$CLI_BIN" connect <"$FLIP_IN" >"$TMP/flip.out" 2>"$TMP/flip.err" &
FPID=$!
exec 6>"$FLIP_IN"
printf '{"invite":"%s"}\n' "$FLIP_INVITE" >&6
printf '{"t":"hello","v":2,"name":"FlipTest","cleared":["1.1,1.2","%s"]}\n' "$DECK" >&6
printf '{"t":"create","mode":"normal"}\n' >&6
# Send several ready messages so server sends multiple responses (>1800 bytes total) while stdin stays open
i=0
while [ "$i" -lt 15 ]; do
  printf '{"t":"ready"}\n' >&6
  sleep 0.1
  if grep -q '"status":"reconnecting"\|"status":"offline"' "$TMP/flip.out" 2>/dev/null; then
    break
  fi
  i=$((i + 1))
done
# Check while stdin is STILL OPEN!
FLIP_COUNT=$(cat "$FLIP_STATS" 2>/dev/null || echo 0)
if [ "$FLIP_COUNT" -le 0 ]; then
  exec 6>&-
  wait "$FPID" 2>/dev/null || true
  printf 'FAIL: proxy flipped %s bytes (expected > 0)\n' "$FLIP_COUNT" >&2
  exit 1
fi
if ! grep -q '"status":"reconnecting"\|"status":"offline"' "$TMP/flip.out"; then
  exec 6>&-
  wait "$FPID" 2>/dev/null || true
  printf 'FAIL: byte flip (%s bytes flipped) did not break the TLS connection while stdin open\n' "$FLIP_COUNT" >&2
  cat "$TMP/flip.out" >&2
  exit 1
fi
exec 6>&-
wait "$FPID" 2>/dev/null || true
printf '[mitm] PASS 3/5: %s flipped byte(s) terminated TLS 1.3 while stdin open (unflipped control succeeded)\n' "$FLIP_COUNT"

printf '[mitm] 4/5 testing passive wire capture on --lan match...\n'
LAN_CAP="$TMP/lan.cap"
start_proxy capture "$LAN_ADDR" "$LAN_CAP"
CAP_INVITE="nq1.${PROXY_ADDR}.${LAN_PIN}.${LAN_CODE}"

H_IN="$TMP/h.in"
J_IN="$TMP/j.in"
mkfifo "$H_IN" "$J_IN"

"$CLI_BIN" connect <"$H_IN" >"$TMP/h.out" 2>"$TMP/h.err" &
HPID=$!
"$CLI_BIN" connect <"$J_IN" >"$TMP/j.out" 2>"$TMP/j.err" &
JPID=$!

exec 3>"$H_IN"
exec 4>"$J_IN"

printf '{"invite":"%s"}\n' "$CAP_INVITE" >&3
printf '{"t":"hello","v":2,"name":"AliceSecret","cleared":["1.1,1.2","%s"]}\n' "$DECK" >&3
printf '{"t":"create","mode":"normal"}\n' >&3

i=0
while [ "$i" -lt 50 ]; do
  if grep -q '"t":"room"' "$TMP/h.out" 2>/dev/null; then break; fi
  sleep 0.1
  i=$((i + 1))
done
H_CODE=$(sed -n 's/.*"code":"\([^"]*\)".*/\1/p' "$TMP/h.out" | head -n 1)
H_TOKEN=$(sed -n 's/.*"token":"\([^"]*\)".*/\1/p' "$TMP/h.out" | head -n 1)

printf '{"invite":"%s"}\n' "$CAP_INVITE" >&4
printf '{"t":"hello","v":2,"name":"BobSecret","cleared":["1.1,1.2","%s"]}\n' "$DECK" >&4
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
"$SRV_BIN" serve --addr 127.0.0.1:0 >"$PLAIN_OUT" 2>"$TMP/plain_srv.err" &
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
  printf '{"t":"hello","v":2,"name":"ControlUser","cleared":["1.1,1.2","%s"]}\n' "$DECK"
  printf '{"t":"create","mode":"normal"}\n'
  sleep 0.5
} | "$CLI_BIN" connect >"$TMP/ctrl.out" 2>"$TMP/ctrl.err" || true

if ! grep -a -F -q "ControlUser" "$PLAIN_CAP"; then
  printf 'FAIL: positive control did not capture plaintext nickname on loopback ws://\n' >&2
  exit 1
fi
if ! grep -F -q "TamperUser1" "$TMP/ctrl.out"; then
  printf 'FAIL: positive control did not observe tampered plaintext response on loopback ws://\n' >&2
  cat "$TMP/ctrl.out" >&2
  exit 1
fi
printf '[mitm] PASS 5/5: positive control confirmed proxy reads and modifies plaintext ws://\n'
printf 'ALL MITM CHECKS PASSED\n'
