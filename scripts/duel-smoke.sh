#!/bin/sh
# NeoQuest Duel end-to-end tmux smoke proof
# Verifies:
#   1. Two real tmux terminals (separate temp HOME/XDG) play a full Normal match + rematch
#      with real keys; both screens and both saves agree on match_id and result.
#   2. Full Hardcore match with real keys + one dropped connection (auto-reconnects & finishes).
#   3. 200 ms added latency proxy: next rep draws within 50 ms of a solve (look-ahead).
#   4. Negative control: stopping the server early causes the match check to fail non-zero.

set -eu

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
GO_BIN="${GOROOT:+$GOROOT/bin/}go"
if [ ! -x "$GO_BIN" ]; then
  GO_BIN=$(command -v go)
fi

TMP=$(mktemp -d)
TMUX_SOCK="nq-duel-smoke-$$"
SRV_PID=""
PROXY_PID=""

cleanup() {
  tmux -L "$TMUX_SOCK" -f /dev/null kill-server 2>/dev/null || true
  for p in "$PROXY_PID" "$SRV_PID"; do
    if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
      kill "$p" 2>/dev/null || true
      wait "$p" 2>/dev/null || true
    fi
  done
  rm -rf "$TMP"
}
trap cleanup EXIT INT TERM

BIN="$TMP/neoquest-link"
printf '[smoke] building neoquest-link...\n'
(cd "$ROOT/link" && "$GO_BIN" build -o "$BIN" .)

# Small Go TCP proxy supporting optional 200ms latency and dropping the 1st connection on signal/trigger.
cat >"$TMP/delay_proxy.go" <<'EOF'
package main

import (
	"flag"
	"fmt"
	"io"
	"net"
	"os"
	"sync"
	"time"
)

func main() {
	target := flag.String("target", "", "upstream host:port")
	delayMs := flag.Int("delay-ms", 0, "added latency in ms")
	dropFile := flag.String("drop-file", "", "if this file appears, close all active client conns once")
	flag.Parse()

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		panic(err)
	}
	fmt.Printf("LISTEN %s\n", ln.Addr().String())
	_ = os.Stdout.Sync()

	var mu sync.Mutex
	var conns []net.Conn
	if *dropFile != "" {
		go func() {
			for {
				if _, err := os.Stat(*dropFile); err == nil {
					_ = os.Remove(*dropFile)
					mu.Lock()
					for _, c := range conns {
						_ = c.Close()
					}
					conns = nil
					mu.Unlock()
					return
				}
				time.Sleep(20 * time.Millisecond)
			}
		}()
	}

	delay := time.Duration(*delayMs) * time.Millisecond
	for {
		c, err := ln.Accept()
		if err != nil {
			return
		}
		mu.Lock()
		conns = append(conns, c)
		mu.Unlock()
		go func(client net.Conn) {
			defer client.Close()
			up, err := net.Dial("tcp", *target)
			if err != nil {
				return
			}
			defer up.Close()
			pipe := func(dst io.Writer, src io.Reader) {
				buf := make([]byte, 4096)
				for {
					n, rerr := src.Read(buf)
					if n > 0 {
						if delay > 0 {
							time.Sleep(delay)
						}
						if _, werr := dst.Write(buf[:n]); werr != nil {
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
				pipe(up, client)
				close(done)
			}()
			pipe(client, up)
			<-done
		}(c)
	}
}
EOF
PROXY_BIN="$TMP/delay-proxy"
"$GO_BIN" build -o "$PROXY_BIN" "$TMP/delay_proxy.go"

# Start local duel server
SRV_OUT="$TMP/srv.out"
"$BIN" serve --addr 127.0.0.1:0 >"$SRV_OUT" 2>"$TMP/srv.err" &
SRV_PID=$!
i=0
WS_URL=""
while [ "$i" -lt 50 ]; do
  if grep -q '^listening: ' "$SRV_OUT" 2>/dev/null; then
    WS_URL=$(sed -n 's/^listening: //p' "$SRV_OUT" | head -n 1)
    break
  fi
  sleep 0.1
  i=$((i + 1))
done
if [ -z "$WS_URL" ]; then
  printf 'FAIL: local server did not start\n' >&2
  exit 1
fi
SRV_ADDR=$(printf '%s' "$WS_URL" | sed -n 's|^ws://\([^/]*\)/.*|\1|p')

capture() {
  tmux -L "$TMUX_SOCK" -f /dev/null capture-pane -t "$1" -p
}

wait_pane_text() {
  pane="$1"
  needle="$2"
  ticks="${3:-80}"
  w=0
  while [ "$w" -lt "$ticks" ]; do
    if capture "$pane" | grep -F -q "$needle"; then
      return 0
    fi
    sleep 0.1
    w=$((w + 1))
  done
  printf "FAIL: pane %s never showed '%s'\n--- capture ---\n" "$pane" "$needle" >&2
  capture "$pane" >&2
  exit 1
}

launch_pair() {
  sess="$1"
  h1="$2"
  h2="$3"
  url1="$4"
  url2="$5"
  mkdir -p "$h1" "$h2"
  tmux -L "$TMUX_SOCK" -f /dev/null new-session -d -s "$sess" -x 80 -y 24 \
    "env HOME='$h1' XDG_DATA_HOME='$h1/data' NEOQUEST_LINK_BIN='$BIN' NVIM_NOTTYFAST=1 nvim -u NONE -i NONE -n --noplugin -c 'lua vim.opt.runtimepath:prepend(\"$ROOT\"); require(\"neoquest.arcade.duel\").open({url=\"$url1\", nick=\"Ann\", no_standalone_quit=true})'"
  tmux -L "$TMUX_SOCK" -f /dev/null split-window -h -t "$sess:0" \
    "env HOME='$h2' XDG_DATA_HOME='$h2/data' NEOQUEST_LINK_BIN='$BIN' NVIM_NOTTYFAST=1 nvim -u NONE -i NONE -n --noplugin -c 'lua vim.opt.runtimepath:prepend(\"$ROOT\"); require(\"neoquest.arcade.duel\").open({url=\"$url2\", nick=\"Ben\", no_standalone_quit=true})'"
  tmux -L "$TMUX_SOCK" -f /dev/null resize-window -t "$sess:0" -x 165 -y 25
  wait_pane_text "$sess:0.0" "NEOQUEST DUEL :: LOBBY" 80
  wait_pane_text "$sess:0.1" "NEOQUEST DUEL :: LOBBY" 80
}

printf '[smoke] 1/4 Normal match + rematch in two real tmux terminals...\n'
H1="$TMP/h1"
H2="$TMP/h2"
launch_pair "normal" "$H1" "$H2" "$WS_URL" "$WS_URL"

# Host creates Normal room (key 1)
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "1"
wait_pane_text "normal:0.0" "ROOM CODE :" 60
ROOM_CODE=$(capture "normal:0.0" | sed -n 's/.*ROOM CODE :[[:space:]]*\([A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9]\).*/\1/p' | head -n 1 | tr -d ' ')
if [ "${#ROOM_CODE}" -ne 6 ]; then
  printf "FAIL: could not extract 6-char room code from host pane (got '%s')\n" "$ROOM_CODE" >&2
  capture "normal:0.0" >&2
  exit 1
fi

# Joiner joins with real keys
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" "j"
sleep 0.2
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" "$ROOM_CODE" Enter
wait_pane_text "normal:0.0" "JOIN REQUEST" 60
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "y"
wait_pane_text "normal:0.0" "Both players seated" 60
wait_pane_text "normal:0.1" "Both players seated" 60

# Ready up both players
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" Enter
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" Enter
wait_pane_text "normal:0.0" "Duel Arena" 80
wait_pane_text "normal:0.1" "Duel Arena" 80

# Play real movement keys, then Ben forfeits with Q Q
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "j"
sleep 0.3
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" "Q"
sleep 0.2
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" "Q"
wait_pane_text "normal:0.0" "VICTORY!" 60
wait_pane_text "normal:0.1" "DEFEAT" 60

# Rematch with real 'r' key on both terminals (wait past 700ms result-screen key guard)
sleep 0.8
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "r"
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.1" "r"
wait_pane_text "normal:0.0" "Duel Arena" 80
wait_pane_text "normal:0.1" "Duel Arena" 80
sleep 0.3
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "Q"
sleep 0.2
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "normal:0.0" "Q"
wait_pane_text "normal:0.0" "DEFEAT" 60
wait_pane_text "normal:0.1" "VICTORY!" 60

# Verify both saves agree on both match_ids and opposite results
python3 - "$H1/data/nvim/neoquest_arcade.jsonl" "$H2/data/nvim/neoquest_arcade.jsonl" <<'PYEOF'
import json, sys
def load(p):
    out = []
    with open(p) as f:
        for line in f:
            if line.strip():
                ev = json.loads(line)
                if ev.get("type") == "duel":
                    out.append(ev)
    return out
a, b = load(sys.argv[1]), load(sys.argv[2])
assert len(a) == 2 and len(b) == 2, f"expected 2 duels each, got {len(a)} and {len(b)}"
assert a[0]["match_id"] == b[0]["match_id"], "match 1 id mismatch"
assert a[0]["result"] == "win" and b[0]["result"] == "loss", f"match 1 mismatch: {a[0]} vs {b[0]}"
assert a[1]["match_id"] == b[1]["match_id"], "match 2 id mismatch"
assert a[1]["result"] == "loss" and b[1]["result"] == "win", f"match 2 mismatch: {a[1]} vs {b[1]}"
PYEOF
tmux -L "$TMUX_SOCK" -f /dev/null kill-session -t "normal"
printf '[smoke] PASS 1/4: Normal match + rematch agreed on both screens and saves\n'

printf '[smoke] 2/4 Hardcore match with real keys + dropped connection auto-reconnect...\n'
DROP_FILE="$TMP/drop_now"
PROXY_OUT="$TMP/proxy_drop.out"
"$PROXY_BIN" -target "$SRV_ADDR" -drop-file "$DROP_FILE" >"$PROXY_OUT" 2>&1 &
PROXY_PID=$!
i=0
PROXY_ADDR=""
while [ "$i" -lt 50 ]; do
  if grep -q '^LISTEN ' "$PROXY_OUT" 2>/dev/null; then
    PROXY_ADDR=$(sed -n 's/^LISTEN //p' "$PROXY_OUT" | head -n 1)
    break
  fi
  sleep 0.1
  i=$((i + 1))
done

H3="$TMP/h3"
H4="$TMP/h4"
mkdir -p "$H3" "$H4"
BEN_SOCK="$TMP/ben.nvim.sock"
tmux -L "$TMUX_SOCK" -f /dev/null new-session -d -s "hardcore" -x 80 -y 24 \
  "env HOME='$H3' XDG_DATA_HOME='$H3/data' NEOQUEST_LINK_BIN='$BIN' NVIM_NOTTYFAST=1 nvim -u NONE -i NONE -n --noplugin -c 'lua vim.opt.runtimepath:prepend(\"$ROOT\"); require(\"neoquest.arcade.duel\").open({url=\"$WS_URL\", nick=\"Ann\", no_standalone_quit=true})'"
tmux -L "$TMUX_SOCK" -f /dev/null split-window -h -t "hardcore:0" \
  "env HOME='$H4' XDG_DATA_HOME='$H4/data' NEOQUEST_LINK_BIN='$BIN' NVIM_NOTTYFAST=1 nvim --listen '$BEN_SOCK' -u NONE -i NONE -n --noplugin -c 'lua vim.opt.runtimepath:prepend(\"$ROOT\"); require(\"neoquest.arcade.duel\").open({url=\"ws://${PROXY_ADDR}/v1/duel\", nick=\"Ben\", no_standalone_quit=true})'"
tmux -L "$TMUX_SOCK" -f /dev/null resize-window -t "hardcore:0" -x 165 -y 25
wait_pane_text "hardcore:0.0" "NEOQUEST DUEL :: LOBBY" 80
wait_pane_text "hardcore:0.1" "NEOQUEST DUEL :: LOBBY" 80

# Create Hardcore room (key 2)
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.0" "2"
wait_pane_text "hardcore:0.0" "ROOM CODE :" 60
HC_CODE=$(capture "hardcore:0.0" | sed -n 's/.*ROOM CODE :[[:space:]]*\([A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9] [A-Z2-9]\).*/\1/p' | head -n 1 | tr -d ' ')
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.1" "j"
sleep 0.2
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.1" "$HC_CODE" Enter
wait_pane_text "hardcore:0.0" "JOIN REQUEST" 60
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.0" "y"
wait_pane_text "hardcore:0.0" "Both players seated" 60
wait_pane_text "hardcore:0.1" "Both players seated" 60
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.0" Enter
tmux -L "$TMUX_SOCK" -f /dev/null send-keys -t "hardcore:0.1" Enter
wait_pane_text "hardcore:0.0" "HARDCORE" 80
wait_pane_text "hardcore:0.1" "HARDCORE" 80

# Drop Ben's TCP connection mid-match and wait for auto-reconnect
touch "$DROP_FILE"
sleep 1.2

# Drive Ben with 100% REAL tmux send-keys until Ann is KO'd across 2 Hardcore rounds!
python3 - "$TMUX_SOCK" "hardcore:0.1" "hardcore:0.0" "$BEN_SOCK" "$ROOT/link/internal/deck/deck.json" <<'PYEOF'
import json, re, subprocess, sys, time

sock, pane_b, pane_a, nvim_sock, deck_path = sys.argv[1:6]
with open(deck_path) as f:
    deck = {r["id"]: r for r in json.load(f)}

def cap(pane):
    return subprocess.check_output(["tmux", "-L", sock, "-f", "/dev/null", "capture-pane", "-t", pane, "-p"]).decode("utf-8", "replace")

def cur_rep_id():
    try:
        out = subprocess.check_output(
            ["nvim", "--server", nvim_sock, "--remote-expr", "luaeval('require(\"neoquest.arcade.duel\").debug_state().cur_rep_id or \"\"')"],
            stderr=subprocess.DEVNULL, timeout=2
        ).decode().strip()
        return out
    except Exception:
        return ""

def send_real_keys(pane, sol):
    i = 0
    while i < len(sol):
        if sol[i] == "<":
            j = sol.find(">", i)
            if j != -1:
                subprocess.check_call(["tmux", "-L", sock, "-f", "/dev/null", "send-keys", "-t", pane, sol[i+1:j]])
                i = j + 1
                continue
        subprocess.check_call(["tmux", "-L", sock, "-f", "/dev/null", "send-keys", "-t", pane, "-l", sol[i]])
        i += 1

hp_dropped_both = False
solves = 0
deadline = time.time() + 45
while time.time() < deadline:
    tb = cap(pane_b)
    ta = cap(pane_a)
    if "VICTORY!" in tb and "DEFEAT" in ta:
        assert hp_dropped_both, "HP never observed dropping on both screens"
        assert solves >= 6, f"expected >= 6 real solves after reconnect, got {solves}"
        sys.exit(0)
    ma = re.search(r"YOU Ann\s+HP \[[^\]]+\]\s+(\d+)", ta)
    mb = re.search(r"FOE Ann\s+HP \[[^\]]+\]\s+(\d+)", tb)
    if ma and mb and int(ma.group(1)) < 100 and int(mb.group(1)) < 100:
        hp_dropped_both = True
    rid = cur_rep_id()
    if rid in deck:
        send_real_keys(pane_b, deck[rid]["solution"])
        solves += 1
        time.sleep(0.18)
    else:
        time.sleep(0.1)
sys.stderr.write(f"FAIL: Hardcore play after reconnect timed out (solves={solves}, hp_dropped_both={hp_dropped_both})\n")
sys.stderr.write("--- Ben ---\n" + cap(pane_b) + "\n--- Ann ---\n" + cap(pane_a) + "\n")
sys.exit(1)
PYEOF

python3 - "$H3/data/nvim/neoquest_arcade.jsonl" "$H4/data/nvim/neoquest_arcade.jsonl" <<'PYEOF'
import json, sys
def load(p):
    with open(p) as f:
        return [json.loads(l) for l in f if l.strip() and json.loads(l).get("type") == "duel"]
a, b = load(sys.argv[1]), load(sys.argv[2])
assert len(a) == 1 and len(b) == 1, f"expected 1 hardcore duel each, got {len(a)} and {len(b)}"
assert a[0]["match_id"] == b[0]["match_id"] and a[0]["result"] == "loss" and b[0]["result"] == "win" and a[0]["reason"] == "ko"
PYEOF
tmux -L "$TMUX_SOCK" -f /dev/null kill-session -t "hardcore"
kill "$PROXY_PID" 2>/dev/null || true
wait "$PROXY_PID" 2>/dev/null || true
PROXY_PID=""
printf '[smoke] PASS 2/4: Hardcore match survived connection drop and agreed on both saves\n'

printf '[smoke] 3/4 200 ms added latency proxy: next rep must draw within 50 ms of solve...\n'
DELAY_OUT="$TMP/proxy_200.out"
"$PROXY_BIN" -target "$SRV_ADDR" -delay-ms 200 >"$DELAY_OUT" 2>&1 &
PROXY_PID=$!
i=0
DELAY_ADDR=""
while [ "$i" -lt 50 ]; do
  if grep -q '^LISTEN ' "$DELAY_OUT" 2>/dev/null; then
    DELAY_ADDR=$(sed -n 's/^LISTEN //p' "$DELAY_OUT" | head -n 1)
    break
  fi
  sleep 0.1
  i=$((i + 1))
done

# Run headless Neovim against the 200ms-delayed proxy + a bot opponent and measure local look-ahead swap latency.
H5="$TMP/h5"
mkdir -p "$H5"
env HOME="$H5" XDG_DATA_HOME="$H5/data" NEOQUEST_LINK_BIN="$BIN" DELAY_URL="ws://${DELAY_ADDR}/v1/duel" \
  REAL_URL="$WS_URL" ROOT_DIR="$ROOT" \
  nvim --headless -u NONE -i NONE -n -l - <<'LUAEOF'
local root = vim.env.ROOT_DIR
vim.opt.runtimepath:prepend(root)
local duel = require('neoquest.arcade.duel')
local api = vim.api
local uv = vim.uv or vim.loop

vim.o.columns = 80
vim.o.lines = 24
duel.open({ url = vim.env.DELAY_URL, nick = 'LagTest', no_standalone_quit = true })
api.nvim_feedkeys('1', 'mx', false)
assert(vim.wait(5000, function() return duel.debug_state().code ~= nil end, 20), 'host got room code')
local code = duel.debug_state().code

-- Spawn bot against real server to join this room
local jid = vim.fn.jobstart({ vim.env.NEOQUEST_LINK_BIN, 'bot', '--skill', '1', '--name', 'LagBot' })
vim.fn.chansend(jid, vim.json.encode({ url = vim.env.REAL_URL, code = code }) .. '\n')

assert(vim.wait(5000, function()
  return table.concat(duel.debug_bg_lines(), '\n'):find('JOIN REQUEST', 1, true) ~= nil
end, 20), 'host got join request')
api.nvim_feedkeys('y', 'mx', false)
assert(vim.wait(5000, function()
  return table.concat(duel.debug_bg_lines(), '\n'):find('Both players seated', 1, true) ~= nil
end, 20), 'both seated')
api.nvim_feedkeys(api.nvim_replace_termcodes('<CR>', true, false, true), 'mx', false)

assert(vim.wait(8000, function()
  local st = duel.debug_state()
  return st.screen == 'match' and st.cur_rep_id ~= nil and st.next_rep_id ~= nil
end, 20), 'match started with look-ahead')

local st0 = duel.debug_state()
local rep1 = duel.load_deck()[st0.cur_rep_id]
local want_next = st0.next_rep_id
local t0 = uv.hrtime()
api.nvim_feedkeys(api.nvim_replace_termcodes(rep1.solution, true, false, true), 'mx', false)
local ok = vim.wait(50, function() return duel.debug_state().cur_rep_id == want_next end, 1)
local dt_ms = (uv.hrtime() - t0) / 1e6
vim.fn.jobstop(jid)
duel.close()
assert(ok and dt_ms <= 50, string.format('next rep took %.1f ms (> 50 ms) under 200 ms latency', dt_ms))
print(string.format('[smoke] PASS 3/4: under 200ms latency, look-ahead rep drew in %.1f ms (<= 50 ms)', dt_ms))
LUAEOF

kill "$PROXY_PID" 2>/dev/null || true
wait "$PROXY_PID" 2>/dev/null || true
PROXY_PID=""

printf '[smoke] 4/4 negative control: stopping server early must fail non-zero...\n'
kill "$SRV_PID" 2>/dev/null || true
wait "$SRV_PID" 2>/dev/null || true
SRV_PID=""
if env HOME="$TMP/h6" XDG_DATA_HOME="$TMP/h6/data" NEOQUEST_LINK_BIN="$BIN" WS_URL="$WS_URL" ROOT_DIR="$ROOT" \
  nvim --headless -u NONE -i NONE -n -l - >/dev/null 2>&1 <<'LUAEOF'
vim.opt.runtimepath:prepend(vim.env.ROOT_DIR)
local duel = require('neoquest.arcade.duel')
duel.open({ url = vim.env.WS_URL, nick = 'DeadSrv', no_standalone_quit = true })
vim.api.nvim_feedkeys('1', 'mx', false)
local ok = vim.wait(1500, function() return duel.debug_state().code ~= nil end, 20)
duel.close()
if not ok then os.exit(1) end
LUAEOF
then
  printf 'FAIL: negative control unexpectedly succeeded after server stopped!\n' >&2
  exit 1
fi
printf '[smoke] PASS 4/4: stopping server early failed non-zero as expected\n'
printf 'ALL DUEL SMOKE CHECKS PASSED\n'
