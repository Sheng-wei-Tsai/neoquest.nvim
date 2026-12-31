#!/bin/sh
# Real-terminal smoke test for NeoQuest Arcade in tmux.
# Usage: scripts/arcade-smoke.sh [chapter]
# Plays every lesson of one chapter, its boss and the way back to the dashboard, at 80x24 and
# 120x35, with the solutions from lua/neoquest/arcade/drills.lua. Chapter 1, the default, is
# played from the first launch. A later one starts with the chapters before it cleared.
set -eu

REPO_ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)
SEED=42
CHAPTER=1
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
      '<CR>'*)
        tmux -L "$_ss_sock" send-keys -t smoke Enter
        _ss_rest="${_ss_rest#'<CR>'}"
        ;;
      '<C-'?'>'*)
        _ss_rest="${_ss_rest#'<C-'}"
        _ss_ch="${_ss_rest%"${_ss_rest#?}"}"
        tmux -L "$_ss_sock" send-keys -t smoke "C-$_ss_ch"
        _ss_rest="${_ss_rest#??}"
        ;;
      ';'*) # tmux reads a plain ; as the end of its command
        tmux -L "$_ss_sock" send-keys -t smoke -l '\;'
        _ss_rest="${_ss_rest#?}"
        ;;
      *)
        _ss_ch=$(printf '%s' "$_ss_rest" | cut -c1)
        tmux -L "$_ss_sock" send-keys -t smoke -l -- "$_ss_ch"
        _ss_rest=$(printf '%s' "$_ss_rest" | cut -c2-)
        ;;
    esac
    sleep 0.03
  done
}

# Runs Lua with the game loaded: the code, then a lesson id if it needs one
game_lua() {
  NQ_REPO="$REPO_ROOT" NQ_SEED="$SEED" NQ_CHAPTER="$CHAPTER" NQ_LESSON="${2:-}" \
    nvim --headless -u NONE -i NONE -n --noplugin -c "lua
      local ok, err = pcall(function()
        vim.opt.runtimepath:prepend(vim.env.NQ_REPO)
        local drills = require('neoquest.arcade.drills')
        local store = require('neoquest.arcade.store')
        local seed, number = tonumber(vim.env.NQ_SEED), tonumber(vim.env.NQ_CHAPTER)
        local chapter
        for _, c in ipairs(drills.chapters) do if c.id == number then chapter = c end end
        assert(chapter, 'There is no chapter ' .. vim.env.NQ_CHAPTER)
        $1
      end)
      if not ok then io.stderr:write(tostring(err) .. '\n') end
      os.exit(ok and 0 or 1)"
}

lesson_solutions() {
  game_lua "
    for i = 1, 10 do io.write(drills.rep(vim.env.NQ_LESSON, i, seed).solution .. '\n') end" "$1"
}

boss_solutions() {
  game_lua "
    local battle = require('neoquest.arcade.battle')
    local boss = chapter.boss
    local b = battle.new('boss', boss.phases, boss.hp)
    local idx = 1
    while not b.finished do
      local rep = drills.rep(boss.id, idx, seed, b.phase)
      battle.start_rep(b, rep.par)
      io.write(rep.solution .. '\n')
      battle.apply(b, { type = 'solve', keys = rep.par })
      idx = idx + 1
    end"
}

# Clears every chapter before the one to play
clear_earlier() {
  HOME="$1" XDG_DATA_HOME="$2" game_lua "
    for _, c in ipairs(drills.chapters) do
      if c.id < number then
        for _, ls in ipairs(c.lessons) do store.save_round({ lesson = ls.id, ms = 30000, keys = 40 }) end
        local _, saved = store.save_boss({ boss = c.boss.id, won = true, shield = 3 })
        assert(saved, 'could not prepare the save')
      end
    end"
}

run_size() {
  _rs_w="$1"
  _rs_h="$2"
  _rs_tmp=$(mktemp -d)
  _rs_sock="nq_smoke_${_rs_w}x${_rs_h}_$$"
  ACTIVE_TMP="$_rs_tmp"
  ACTIVE_SOCK="$_rs_sock"
  mkdir -p "$_rs_tmp/data" "$_rs_tmp/config" "$_rs_tmp/state"
  [ "$CHAPTER" -eq 1 ] || clear_earlier "$_rs_tmp" "$_rs_tmp/data"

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

  # 1. The first launch opens Lesson 1.1 directly. Later Continue leads to the chapter.
  if [ "$CHAPTER" -ne 1 ]; then
    if ! wait_for_text "$_rs_sock" "CONTINUE: $FIRST_LESSON"; then
      tmux -L "$_rs_sock" kill-server 2>/dev/null || true
      rm -rf "$_rs_tmp"
      return 1
    fi
    sleep 0.15
    tmux -L "$_rs_sock" send-keys -t smoke Enter
  fi
  if ! wait_for_text "$_rs_sock" "$FIRST_LESSON" "Rep 1/10"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  # 2. Play every lesson
  for _lid in $LESSONS; do
    if ! wait_for_text "$_rs_sock" "$_lid" "Rep 1/10"; then
      tmux -L "$_rs_sock" kill-server 2>/dev/null || true
      rm -rf "$_rs_tmp"
      return 1
    fi
    _sols=$(lesson_solutions "$_lid")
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
    # Enter on Continue -> next lesson (or the boss after the last one)
    sleep 0.15
    tmux -L "$_rs_sock" send-keys -t smoke Enter
  done

  # 3. Play the boss through all 3 phases
  if ! wait_for_text "$_rs_sock" "$BOSS" "Phase 1/3"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi
  _bsols=$(boss_solutions)
  printf '%s\n' "$_bsols" | while IFS= read -r _sol; do
    [ -n "$_sol" ] || continue
    send_solution "$_rs_sock" "$_sol"
    sleep 0.17
  done

  if ! wait_for_text "$_rs_sock" "VICTORY! $BOSS defeated!"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  # 4. Return to the dashboard, find the win on its chapter map and quit cleanly
  tmux -L "$_rs_sock" send-keys -t smoke Enter
  if ! wait_for_text "$_rs_sock" "CONTINUE:"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi
  sleep 0.15
  tmux -L "$_rs_sock" send-keys -t smoke c
  if ! wait_for_text "$_rs_sock" "CHAPTER MAP" "$BOSS" \
    || ! tmux -L "$_rs_sock" capture-pane -t smoke -p | grep -qE "$BOSS +beaten"; then
    printf 'FAIL: the map does not show that %s is beaten\n' "$BOSS" >&2
    tmux -L "$_rs_sock" capture-pane -t smoke -p >&2
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi
  tmux -L "$_rs_sock" send-keys -t smoke Escape
  sleep 0.15
  tmux -L "$_rs_sock" send-keys -t smoke q
  sleep 0.3

  # 5. Verify save file integrity (exits non-zero on any failed assertion)
  if ! verify_save "$_rs_tmp" "$_rs_tmp/data"; then
    tmux -L "$_rs_sock" kill-server 2>/dev/null || true
    rm -rf "$_rs_tmp"
    return 1
  fi

  cleanup_smoke
  printf 'PASS arcade smoke (%sx%s): %s -> %s victory -> Dashboard\n' "$_rs_w" "$_rs_h" "$LESSONS" "$BOSS"
}

verify_save() {
  _vs_home="$1"
  _vs_data="$2"
  HOME="$_vs_home" XDG_DATA_HOME="$_vs_data" game_lua '
    local st, lerr = store.load()
    assert(lerr == nil, "save err: " .. tostring(lerr))
    assert(st.onboarded == true, "not onboarded")
    for _, c in ipairs(drills.chapters) do
      if c.id <= number then
        for _, ls in ipairs(c.lessons) do
          local rec = st.lessons[ls.id]
          assert(rec and rec.clears == 1, "missing clear for " .. ls.id)
          assert(c.id < number or #rec.rounds == 1, "missing round for " .. ls.id)
        end
        local boss = st.bosses[c.boss.id]
        assert(boss and boss.wins == 1, "missing win over " .. c.boss.id)
      end
    end
    assert(st.xp > 0 and st.streak >= 1, "missing xp/streak")'
}

if [ "${1:-}" = "--verify-save" ]; then
  [ "$#" -eq 3 ] || { printf 'Usage: %s --verify-save <home> <xdg_data_home>\n' "$0" >&2; exit 2; }
  verify_save "$2" "$3"
  exit $?
fi

if [ "$#" -gt 0 ]; then CHAPTER="$1"; fi
case "$CHAPTER" in
  '' | *[!0-9]*) printf 'Usage: %s [chapter]\n' "$0" >&2; exit 2 ;;
esac
LESSONS=$(game_lua "io.write(table.concat(vim.tbl_map(function(ls) return ls.id end, chapter.lessons), ' '))")
FIRST_LESSON=$(game_lua "io.write(chapter.lessons[1].id .. ' ' .. chapter.lessons[1].name)")
BOSS=$(game_lua "io.write(chapter.boss.name)")

run_size 80 24
run_size 120 35
