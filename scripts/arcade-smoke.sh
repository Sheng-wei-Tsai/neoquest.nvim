#!/bin/sh
# Real-terminal smoke test for NeoQuest Arcade in tmux.
# Plays first launch -> 1.1 -> 1.2 -> 1.3 -> 1.4 -> 1.5 -> Boss win -> Dashboard
# at both 80x24 and 120x35 using solutions queried from lua/neoquest/arcade/drills.lua.
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SEED=42
ACTIVE_SOCK=""
ACTIVE_TMP=""

cleanup_smoke() {
  if [ -n "$ACTIVE_SOCK" ]; then
    tmux -L "$ACTIVE_SOCK" kill-server 2>/dev/null || true
    ACTIVE_SOCK=""
  fi
  if [ -n "$ACTIVE_TMP" ] && [ -d "$ACTIVE_TMP" ]; then
    rm -rf "$ACTIVE_TMP" 2>/dev/null || true
    ACTIVE_TMP=""
  fi
}
trap cleanup_smoke EXIT INT TERM

command -v tmux >/dev/null 2>&1 || { printf 'Error: tmux is required\n' >&2; exit 1; }
command -v nvim >/dev/null 2>&1 || { printf 'Error: nvim is required\n' >&2; exit 1; }

wait_for_text() {
  _wf_sock="$1"
  _wf_pat="$2"
  _wf_pat2="${3:-}"
  _wf_tries=0
  while [ "$_wf_tries" -lt 80 ]; do
    _wf_out=$(tmux -L "$_wf_sock" capture-pane -t smoke -p 2>/dev/null || true)
    if printf '%s\n' "$_wf_out" | grep -qF "$_wf_pat"; then
      if [ -z "$_wf_pat2" ] || printf '%s\n' "$_wf_out" | grep -qF "$_wf_pat2"; then
        return 0
      fi
    fi
    sleep 0.1
    _wf_tries=$((_wf_tries + 1))
  done
  printf 'FAIL: timed out waiting for %s %s\n--- LAST SCREEN ---\n%s\n' "$_wf_pat" "$_wf_pat2" "$_wf_out" >&2
  return 1
}

send_solution() {
  _ss_sock="$1"
  _ss_rest="$2"
  while [ -n "$_ss_rest" ]; do
    case "$_ss_rest" in
      '<Esc>'*)
        tmux -L "$_ss_sock" send-keys -t smoke Escape
        _ss_rest="${_ss_rest#'<Esc>'}"
        ;;
      *)
        _ss_ch=$(printf '%s' "$_ss_rest" | cut -c1)
        tmux -L "$_ss_sock" send-keys -t smoke -l "$_ss_ch"
        _ss_rest=$(printf '%s' "$_ss_rest" | cut -c2-)
        ;;
    esac
    sleep 0.03
  done
}

lesson_solutions() {
  _ls_id="$1"
  nvim --headless -u NONE -i NONE -n -c "lua
    vim.opt.runtimepath:prepend(vim.env.NQ_REPO)
    local drills = require('neoquest.arcade.drills')
    for i = 1, 10 do
      io.write(drills.rep(vim.env.NQ_LESSON, i, tonumber(vim.env.NQ_SEED)).solution .. '\n')
    end
  " -c 'qa!' 2>/dev/null
}

boss_solutions() {
  nvim --headless -u NONE -i NONE -n -c "lua
    vim.opt.runtimepath:prepend(vim.env.NQ_REPO)
    local drills = require('neoquest.arcade.drills')
    local battle = require('neoquest.arcade.battle')
    local b = battle.new('boss', drills.boss.phases)
    local idx = 1
    while not b.finished do
      local rep = drills.rep('boss1', idx, tonumber(vim.env.NQ_SEED), b.phase)
      battle.start_rep(b, rep.par)
      io.write(rep.solution .. '\n')
      battle.apply(b, { type = 'solve', keys = rep.par })
      idx = idx + 1
    end
  " -c 'qa!' 2>/dev/null
}

run_size() {
  _rs_w="$1"
  _rs_h="$2"
  _rs_tmp=$(mktemp -d)
  _rs_sock="nq_smoke_${_rs_w}x${_rs_h}_$$"
  ACTIVE_TMP="$_rs_tmp"
  ACTIVE_SOCK="$_rs_sock"
  mkdir -p "$_rs_tmp/data" "$_rs_tmp/config" "$_rs_tmp/state"

  # Always isolate tmux with -f /dev/null so user tmux.conf / continuum never loads
  tmux -f /dev/null -L "$_rs_sock" new-session -d -s smoke -x "$_rs_w" -y "$_rs_h" \
    env HOME="$_rs_tmp" \
        XDG_DATA_HOME="$_rs_tmp/data" \
        XDG_CONFIG_HOME="$_rs_tmp/config" \
        XDG_STATE_HOME="$_rs_tmp/state" \
        TERM=xterm-256color \
        COLORTERM=truecolor \
        LANG=en_US.UTF-8 \
        NEOQUEST_ARCADE_SEED="$SEED" \
        "$REPO_ROOT/scripts/neoquest"
  tmux -L "$_rs_sock" set-option -sg escape-time 10

  # 1. First launch opens Lesson 1.1 directly
  if ! wait_for_text "$_rs_sock" "1.1 First Steps" "Rep 1/10"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  # 2. Play Lessons 1.1 through 1.5
  for _lid in 1.1 1.2 1.3 1.4 1.5; do
    if ! wait_for_text "$_rs_sock" "$_lid" "Rep 1/10"; then
      tmux -L "$_rs_sock" kill-server 2>/dev/null || true
      rm -rf "$_rs_tmp"
      return 1
    fi
    _sols=$(NQ_REPO="$REPO_ROOT" NQ_LESSON="$_lid" NQ_SEED="$SEED" lesson_solutions "$_lid")
    printf '%s\n' "$_sols" | while IFS= read -r _sol; do
      [ -n "$_sol" ] || continue
      send_solution "$_rs_sock" "$_sol"
      sleep 0.17
    done
    if ! wait_for_text "$_rs_sock" "ROUND COMPLETE"; then
      tmux -L "$_rs_sock" kill-server 2>/dev/null || true
      rm -rf "$_rs_tmp"
      return 1
    fi
    # Enter -> Dashboard
    tmux -L "$_rs_sock" send-keys -t smoke Enter
    if ! wait_for_text "$_rs_sock" "CONTINUE:"; then
      tmux -L "$_rs_sock" kill-server 2>/dev/null || true
      rm -rf "$_rs_tmp"
      return 1
    fi
    # Enter on Continue -> next lesson (or Boss after 1.5)
    sleep 0.15
    tmux -L "$_rs_sock" send-keys -t smoke Enter
  done

  # 3. Play Boss: Null Wyrm through all 3 phases
  if ! wait_for_text "$_rs_sock" "Null Wyrm" "Phase 1/3"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi
  _bsols=$(NQ_REPO="$REPO_ROOT" NQ_SEED="$SEED" boss_solutions)
  printf '%s\n' "$_bsols" | while IFS= read -r _sol; do
    [ -n "$_sol" ] || continue
    send_solution "$_rs_sock" "$_sol"
    sleep 0.17
  done

  if ! wait_for_text "$_rs_sock" "VICTORY! Null Wyrm defeated!"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  # 4. Return to Dashboard and verify Boss win + quit cleanly
  tmux -L "$_rs_sock" send-keys -t smoke Enter
  if ! wait_for_text "$_rs_sock" "Boss wins: 1"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi
  tmux -L "$_rs_sock" send-keys -t smoke q
  sleep 0.3

  # 5. Verify save file integrity (exits non-zero on any failed assertion)
  if ! verify_save "$_rs_tmp" "$_rs_tmp/data"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  cleanup_smoke
  printf 'PASS arcade smoke (%sx%s): first launch -> 1.1..1.5 -> Null Wyrm victory -> Dashboard\n' "$_rs_w" "$_rs_h"
}

verify_save() {
  _vs_home="$1"
  _vs_data="$2"
  HOME="$_vs_home" XDG_DATA_HOME="$_vs_data" NQ_REPO="$REPO_ROOT" \
    nvim --headless -u NONE -i NONE -n --noplugin -c 'lua
      local ok, err = pcall(function()
        vim.opt.runtimepath:prepend(vim.env.NQ_REPO)
        local store = require("neoquest.arcade.store")
        local st, lerr = store.load()
        assert(lerr == nil, "save err: " .. tostring(lerr))
        assert(st.onboarded == true, "not onboarded")
        for _, id in ipairs({"1.1","1.2","1.3","1.4","1.5"}) do
          assert(st.lessons[id] and st.lessons[id].clears == 1, "missing clear for " .. id)
        end
        assert(st.bosses.boss1 and st.bosses.boss1.wins == 1, "missing boss win")
        assert(st.xp > 0 and st.streak >= 1, "missing xp/streak")
      end)
      if not ok then
        io.stderr:write(tostring(err) .. "\n")
        os.exit(1)
      end
      os.exit(0)
    '
}

if [ "${1:-}" = "--verify-save" ]; then
  [ "$#" -eq 3 ] || { printf 'Usage: %s --verify-save <home> <xdg_data_home>\n' "$0" >&2; exit 2; }
  verify_save "$2" "$3"
  exit $?
fi

run_size 80 24
run_size 120 35
