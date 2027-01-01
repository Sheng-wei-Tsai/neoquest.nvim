-- Headless Neovim test suite for NeoQuest Duel (Task 5 & Task 6)
-- Run via: make test-duel

local root = vim.fn.getcwd()
vim.opt.runtimepath:prepend(root)

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local function fail(msg)
  io.stderr:write('FAIL: ' .. tostring(msg) .. '\n')
  os.exit(1)
end

local function assert_eq(got, want, label)
  if got ~= want then
    fail(string.format('%s: got %s, want %s', label, vim.inspect(got), vim.inspect(want)))
  end
end

local function assert_true(cond, label)
  if not cond then
    fail(label)
  end
end

local function wait_for(pred, timeout_ms, label, details)
  local ok = vim.wait(timeout_ms or 3000, pred, 15)
  if not ok then
    fail('timed out waiting for: ' .. (label or 'condition') .. (details and '\n' .. details() or ''))
  end
end

local function feed(keys)
  local tc = api.nvim_replace_termcodes(keys, true, false, true)
  api.nvim_feedkeys(tc, 'mx', false)
end

-- Create a fake helper script that communicates via JSON lines over stdin/stdout
-- and reads scripted server messages from a control FIFO/file.
local tmpdir = fn.tempname()
fn.mkdir(tmpdir, 'p')

local fake_bin = tmpdir .. '/fake-link'
local log_in = tmpdir .. '/client_sent.jsonl'
local script_in = tmpdir .. '/server_send.jsonl'

local function write_file(path, text)
  local f = assert(io.open(path, 'wb'))
  f:write(text)
  f:close()
end

local function append_file(path, text)
  local f = assert(io.open(path, 'ab'))
  f:write(text)
  f:close()
end

local function read_file(path)
  local f = io.open(path, 'rb')
  if not f then return '' end
  local d = f:read('*a')
  f:close()
  return d
end

-- Fake helper: Python script that echoes link online, logs every client line to log_in,
-- and tails script_in to emit server lines on stdout.
write_file(fake_bin, [[#!/usr/bin/env python3
import json, os, sys, threading, time

log_path = os.environ['FAKE_LOG_IN']
script_path = os.environ['FAKE_SCRIPT_IN']
crash_mode = os.environ.get('FAKE_CRASH', '')

def emit(line):
    sys.stdout.write(line.rstrip('\n') + '\n')
    sys.stdout.flush()

# Read target line
target = sys.stdin.readline()
if not target:
    sys.exit(0)
with open(log_path, 'a') as f:
    f.write(target)

if crash_mode == 'immediate':
    sys.exit(1)

emit('{"t":"link","status":"connecting","rtt_ms":0}')
emit('{"t":"link","status":"online","rtt_ms":3}')

stop = threading.Event()
def tail_script():
    pos = 0
    while not stop.is_set():
        if os.path.exists(script_path):
            with open(script_path, 'r') as f:
                f.seek(pos)
                for line in f:
                    if line.strip() == '__CRASH__':
                        os._exit(2)
                    if line.strip():
                        emit(line)
                pos = f.tell()
        time.sleep(0.01)

t = threading.Thread(target=tail_script, daemon=True)
t.start()

for line in sys.stdin:
    with open(log_path, 'a') as f:
        f.write(line)
stop.set()
]])
fn.setfperm(fake_bin, 'rwxr-xr-x')

vim.env.FAKE_LOG_IN = log_in
vim.env.FAKE_SCRIPT_IN = script_in
vim.env.NEOQUEST_LINK_BIN = fake_bin

local function reset_fake()
  write_file(log_in, '')
  write_file(script_in, '')
  vim.env.FAKE_CRASH = ''
end

local function server_push(tbl_or_raw)
  if type(tbl_or_raw) == 'string' then
    append_file(script_in, tbl_or_raw .. '\n')
  else
    append_file(script_in, vim.json.encode(tbl_or_raw) .. '\n')
  end
end

local function client_sent_lines()
  local raw = read_file(log_in)
  local out = {}
  for line in raw:gmatch('[^\n]+') do
    local ok, obj = pcall(vim.json.decode, line)
    if ok then out[#out + 1] = obj end
  end
  return out
end

local duel = require('neoquest.arcade.duel')
local link = require('neoquest.arcade.link')
assert_true(type(duel.open) == 'function', 'duel.open exists')
assert_true(type(link.start) == 'function', 'link.start exists')

-- Helper to get rendered bg lines
local function bg_text()
  local lines = duel.debug_bg_lines()
  return table.concat(lines or {}, '\n')
end

-- Set terminal to 80x24
vim.o.columns = 80
vim.o.lines = 24

-- =========================================================================
-- Test 1: Lobby create, spaced uppercase code, join_request, accept, ready,
--         countdown, immediate look-ahead swap on solve, state-only HP,
--         out-of-order seq ignored, Tab+1..3 cast (no key count, inert in Insert),
--         LOCK key inert in Normal/Visual/op-pending, FOG, Q confirm-once forfeit
-- =========================================================================
reset_fake()
local ok_open = duel.open({
  url = 'ws://127.0.0.1:8787/v1/duel',
  nick = 'Ann',
  no_standalone_quit = true,
})
assert_true(ok_open, 'duel.open succeeded')

-- Press 1 in lobby to create normal room
feed('1')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'hello' then return true end
  end
  return false
end, 2000, 'hello sent')

server_push({ t = 'welcome', v = 2 })
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'create' and m.mode == 'normal' then return true end
  end
  return false
end, 2000, 'create normal sent')
server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', '' }, mode = 'normal', lessons = { '1.1', '1.2', '1.4' } })
wait_for(function() return bg_text():find('X K 7 F 2 A', 1, true) ~= nil end, 2000, 'spaced uppercase room code shown')

-- Join request & accept
server_push({ t = 'peer', status = 'join_request', name = 'Ben' })
wait_for(function() return bg_text():find('Ben', 1, true) ~= nil end, 2000, 'join_request shows Ben')
feed('y')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'accept' and m.yes == true then return true end
  end
  return false
end, 2000, 'accept yes sent')

server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'normal', lessons = { '1.1', '1.2', '1.4' } })
wait_for(function() return bg_text():find('Both players seated', 1, true) ~= nil end, 2000, 'room screen both seated')

-- Ready & countdown
feed('<CR>')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'ready' then return true end
  end
  return false
end, 2000, 'ready sent')

server_push({ t = 'countdown', round = 1, ms = 3000 })
wait_for(function() return duel.debug_state().screen == 'countdown' end, 2000, 'countdown screen')

-- Deal two reps (1.1-01 current, 1.4-01 look-ahead with LOCK on w)
local deck = duel.load_deck()
local rep1 = deck['1.1-01']
local rep2 = nil
for id, r in pairs(deck) do
  if r.locks and next(r.locks) ~= nil then
    rep2 = r
    break
  end
end
assert_true(rep1 ~= nil and rep2 ~= nil, 'found rep1 and lockable rep2 in local deck')
local lock_key = next(rep2.locks)
local lock_par = rep2.locks[lock_key]

server_push({ t = 'deal', round = 1, idx = 1, rep = rep1.id, par = rep1.par })
server_push({ t = 'deal', round = 1, idx = 2, rep = rep2.id, curse = 'LOCK', lock_key = lock_key, par = lock_par })
server_push({
  t = 'state', seq = 5, round = 1,
  you = { hp = 88, energy = 100, combo = 3, shields = 3, round_wins = 0 },
  foe = { hp = 64, energy = 20, combo = 1, shields = 2, round_wins = 0 },
  incoming = { { damage = 8, in_ms = 1100 } },
  sudden_ms = 42000,
})
wait_for(function()
  local st = duel.debug_state()
  return st.screen == 'match' and st.hp == 88 and st.foe_hp == 64
end, 2000, 'match screen shows state HP')

-- Out-of-order state seq (seq=3 < 5) MUST be ignored
server_push({
  t = 'state', seq = 3, round = 1,
  you = { hp = 12, energy = 0, combo = 0, shields = 0, round_wins = 0 },
  foe = { hp = 99, energy = 0, combo = 0, shields = 3, round_wins = 0 },
  incoming = {},
  sudden_ms = 90000,
})
vim.wait(100, function() return false end, 20)
assert_eq(duel.debug_state().hp, 88, 'out-of-order seq ignored')

-- Tab then 1 casts FOG without counting as keys and with increasing seq=1
local keys_before_cast = duel.debug_state().rep_keys
feed('<Tab>1')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'cast' and m.kind == 'FOG' and m.seq == 1 then return true end
  end
  return false
end, 2000, 'Tab+1 sent cast FOG seq=1')
assert_eq(duel.debug_state().rep_keys, keys_before_cast, 'Tab+1 did not count as rep keys')

-- Solve rep1: look-ahead rep2 MUST appear immediately BEFORE any server reply!
feed(rep1.solution)
wait_for(function() return duel.debug_state().cur_rep_id == rep2.id end, 200, 'look-ahead rep2 shown immediately on solve')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'solve' and m.rep == rep1.id then return true end
  end
  return false
end, 2000, 'solve sent to helper')

-- Locked key MUST be inert in Normal, Visual, and operator-pending modes, and name the lock
local cur_before = api.nvim_win_get_cursor(0)
feed(lock_key)
local cur_after = api.nvim_win_get_cursor(0)
assert_eq(cur_after[1], cur_before[1], 'locked key inert row in Normal')
assert_eq(cur_after[2], cur_before[2], 'locked key inert col in Normal')
assert_true(bg_text():find(lock_key, 1, true) ~= nil, 'locked key named on screen')
feed('v' .. lock_key .. '<Esc>')
assert_eq(api.nvim_get_mode().mode, 'n', 'back to normal after visual locked key')
feed('d' .. lock_key .. '<Esc>')
assert_eq(api.nvim_get_mode().mode, 'n', 'back to normal after op-pending locked key')

-- 80x24 fit check
for idx, line in ipairs(duel.debug_bg_lines()) do
  assert_true(fn.strdisplaywidth(line) <= 80, string.format('line %d exceeds 80 cols: %d', idx, fn.strdisplaywidth(line)))
end

-- Resize below 80x24 pauses display only and says match is still running
vim.o.columns = 70
vim.o.lines = 20
api.nvim_exec_autocmds('VimResized', {})
assert_true(duel.debug_state().too_small == true, 'too_small set on <80x24')
assert_true(bg_text():lower():find('still running', 1, true) ~= nil, 'resize screen says match is still running')
vim.o.columns = 80
vim.o.lines = 24
api.nvim_exec_autocmds('VimResized', {})
assert_true(duel.debug_state().too_small == false, 'resumed on 80x24')

-- Q asks once before forfeiting
feed('Q')
assert_true(duel.debug_state().confirm_forfeit == true, 'first Q asks confirmation')
assert_true(duel.debug_state().screen == 'match', 'still in match after first Q')
feed('Q')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'forfeit' then return true end
  end
  return false
end, 2000, 'second Q sends forfeit')

-- Round/match end while in Insert mode: typed text must NOT leak into result or player buffers
local orig_buf = api.nvim_create_buf(false, true)
api.nvim_buf_set_lines(orig_buf, 0, -1, false, { 'player-file-untouched' })
server_push({ t = 'match_end', result = 'loss', reason = 'forfeit', match_id = 'm_test_1', stats = { your_damage = 8, foe_damage = 0, your_crits = 1, foe_crits = 0, your_keys = 2, foe_keys = 0, best_combo = 1, your_wins = 0, foe_wins = 1, rounds = 1 } })
wait_for(function() return duel.debug_state().screen == 'result' end, 2000, 'result screen shown')
assert_eq(api.nvim_get_mode().mode, 'n', 'normal mode on result screen')
feed('xyz_should_go_nowhere')
assert_eq(api.nvim_buf_get_lines(orig_buf, 0, -1, false)[1], 'player-file-untouched', 'player buffer untouched')
duel.close()
print('PASS Test 1: lobby, code, accept, ready, look-ahead, state seq, Tab cast, LOCK, resize, Q forfeit, result')

-- =========================================================================
-- Test 2: Hostile helper messages (control chars, unknown rep ID, Lua/Ex injection)
-- =========================================================================
reset_fake()
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
feed('1')
server_push({ t = 'welcome', v = 2 })
server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'normal', lessons = { '1.1', '1.2' } })
-- Unknown rep ID must trigger clean local error without crashing or executing anything
server_push({ t = 'deal', round = 1, idx = 1, rep = ':!echo pwned | lua vim.g.pwned=1' })
wait_for(function() return duel.debug_state().screen == 'error' end, 2000, 'unknown rep ID shows error screen')
assert_true(vim.g.pwned == nil, 'hostile rep string was never executed')
for _, l in ipairs(duel.debug_bg_lines()) do
  assert_true(l:find('[%z\1-\31\127]') == nil, 'no raw control characters drawn')
end
duel.close()

-- FOG in Normal (hides coach/label) and Hardcore (blinking target) + reconnect reloads both reps
reset_fake()
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
feed('2')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do if m.t == 'hello' then return true end end
  return false
end, 2000, 'hello for fog test')
server_push({ t = 'welcome', v = 2 })
server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'hardcore', lessons = { '1.1', '1.2' } })
server_push({ t = 'deal', round = 1, idx = 1, rep = '1.1-01', curse = 'FOG', par = 1 })
server_push({ t = 'deal', round = 1, idx = 2, rep = '1.1-02', par = 2 })
wait_for(function() return duel.debug_state().screen == 'match' end, 2000, 'hardcore fog match')
assert_true(bg_text():find('FOG active', 1, true) ~= nil, 'FOG hides coach text')
-- Simulate reconnect: reconnecting -> online -> new deals reload both reps AND unpause so player can solve!
server_push({ t = 'link', status = 'reconnecting', rtt_ms = 0 })
wait_for(function() return bg_text():find('RECONNECTING', 1, true) ~= nil end, 2000, 'reconnecting banner')
server_push({ t = 'link', status = 'online', rtt_ms = 4 })
server_push({ t = 'deal', round = 1, idx = 3, rep = '1.1-01', par = 1 })
server_push({ t = 'deal', round = 1, idx = 4, rep = '1.1-04', par = 1 })
wait_for(function() return duel.debug_state().cur_rep_id == '1.1-01' and duel.debug_state().next_rep_id == '1.1-04' end, 2000, 'both reps reloaded after reconnect')
-- Player MUST be unpaused and able to solve rep idx=3 with real keys!
feed('j')
wait_for(function() return duel.debug_state().cur_rep_id == '1.1-04' end, 500, 'reconnected player solved rep with real key')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do
    if m.t == 'solve' and m.idx == 3 and m.rep == '1.1-01' then return true end
  end
  return false
end, 2000, 'solve sent after reconnect')

-- Edge case 1a: reconnect while still too_small (<80x24) MUST remain paused until widened
server_push({ t = 'link', status = 'reconnecting', rtt_ms = 0 })
vim.o.columns = 70
vim.o.lines = 20
api.nvim_exec_autocmds('VimResized', {})
server_push({ t = 'link', status = 'online', rtt_ms = 4 })
server_push({ t = 'deal', round = 1, idx = 5, rep = '1.1-01', par = 1 })
wait_for(function() return duel.debug_state().cur_rep_id == '1.1-01' end, 2000, 'deal while too_small')
assert_true(duel.debug_state().box_paused == true, 'stays paused when reconnecting while too_small')
vim.o.columns = 80
vim.o.lines = 24
api.nvim_exec_autocmds('VimResized', {})
assert_true(duel.debug_state().box_paused == false, 'unpauses when widened back to 80x24')

-- Edge case 1b: reconnect while opponent is also disconnected MUST stay paused until opponent reconnects
server_push({ t = 'peer', status = 'disconnected', grace_ms = 15000 })
server_push({ t = 'link', status = 'reconnecting', rtt_ms = 0 })
server_push({ t = 'link', status = 'online', rtt_ms = 4 })
server_push({ t = 'deal', round = 1, idx = 6, rep = '1.1-02', par = 2 })
wait_for(function() return duel.debug_state().cur_rep_id == '1.1-02' end, 2000, 'deal while foe disconnected')
assert_true(duel.debug_state().box_paused == true, 'stays paused when foe is still disconnected')
server_push({ t = 'peer', status = 'reconnected', grace_ms = 0 })
wait_for(function() return duel.debug_state().box_paused == false end, 1000, 'unpauses when foe reconnects')

-- Edge case 1c: dropping on result screen stays cleanly on result screen without crashing
server_push({ t = 'match_end', result = 'win', reason = 'ko', match_id = 'reconn_res_1', stats = { your_damage = 100, foe_damage = 10, your_crits = 10, foe_crits = 1, your_keys = 20, foe_keys = 5, best_combo = 5, your_wins = 2, foe_wins = 0, rounds = 2 } })
wait_for(function() return duel.debug_state().screen == 'result' end, 2000, 'result screen before drop')
server_push({ t = 'link', status = 'reconnecting', rtt_ms = 0 })
server_push({ t = 'link', status = 'online', rtt_ms = 3 })
vim.wait(100, function() return false end, 20)
assert_eq(duel.debug_state().screen, 'result', 'stays on result screen across reconnect')
duel.close()

-- Version error & helper crash & missing helper each show one plain sentence and a way home
reset_fake()
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
feed('1')
server_push({ t = 'error', code = 'version', msg = 'RAW_SERVER_TEXT_NEVER_SHOWN' })
wait_for(function() return duel.debug_state().screen == 'error' end, 2000, 'version error screen')
assert_true(bg_text():find('RAW_SERVER_TEXT_NEVER_SHOWN', 1, true) == nil, 'never shows raw server error text')
assert_true(bg_text():lower():find('update', 1, true) ~= nil, 'local version sentence shown')
duel.close()

reset_fake()
vim.env.FAKE_CRASH = 'immediate'
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
feed('1')
wait_for(function() return duel.debug_state().screen == 'error' end, 2000, 'helper crash shows error screen')
duel.close()

vim.env.FAKE_CRASH = ''
vim.env.NEOQUEST_LINK_BIN = tmpdir .. '/does-not-exist-link'
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
feed('1')
wait_for(function() return duel.debug_state().screen == 'error' end, 2000, 'missing helper shows error screen')
duel.close()
vim.env.NEOQUEST_LINK_BIN = fake_bin

-- =========================================================================
-- Test 3: ASCII and no-colour modes + 10-match leak check
-- =========================================================================
local base_bufs = #api.nvim_list_bufs()
local base_wins = #api.nvim_list_wins()
for i = 1, 10 do
  reset_fake()
  duel.open({
    url = 'ws://127.0.0.1:8787/v1/duel',
    nick = 'Ann',
    ascii = (i % 2 == 0),
    colour = (i % 3 ~= 0),
    no_standalone_quit = true,
  })
  feed('1')
  server_push({ t = 'welcome', v = 2 })
  server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'normal', lessons = { '1.1', '1.2' } })
  wait_for(function() return duel.debug_state().screen == 'room' end, 2000, 'room ' .. i)
  duel.close()
end
assert_eq(#api.nvim_list_wins(), base_wins, 'no window leak after 10 matches')
assert_true(#api.nvim_list_bufs() <= base_bufs + 2, 'no buffer leak after 10 matches')
print('PASS Test 2 & 3: hostile helper defense, errors, crash/missing helper, ASCII/no-colour, 10x leak check')

-- =========================================================================
-- Test 4 (Task 6): store.record_duel, XP cap, dedup, nick, and Arcade-release backwards compat
-- =========================================================================
local store = require('neoquest.arcade.store')
assert_true(type(store.record_duel) == 'function', 'store.record_duel exists')

local st = store.default_state()
assert_eq(store.record_duel(st, { match_id = 'm1', result = 'win', best_combo = 5, day = '2026-12-26' }), 60, 'win = 60 XP')
assert_eq(store.record_duel(st, { match_id = 'm1', result = 'win', best_combo = 9, day = '2026-12-26' }), 0, 'duplicate match_id = 0 XP')
assert_eq(st.duel.played, 1, 'duplicate match_id counts once')
assert_eq(st.duel.best_combo, 5, 'duplicate match_id does not overwrite best_combo')
assert_eq(store.record_duel(st, { match_id = 'm2', result = 'loss', best_combo = 3, day = '2026-12-26' }), 30, 'loss = 30 XP')
assert_eq(store.record_duel(st, { match_id = 'm3', result = 'draw', best_combo = 7, day = '2026-12-26' }), 30, 'draw = 30 XP')
assert_eq(store.record_duel(st, { match_id = 'm4', result = 'loss', reason = 'forfeit', best_combo = 2, day = '2026-12-26' }), 0, 'forfeit = 0 XP')
assert_eq(store.record_duel(st, { match_id = 'm5', result = 'void', best_combo = 1, day = '2026-12-26' }), 0, 'void = 0 XP')
assert_eq(st.duel.wins, 1, 'wins=1')
assert_eq(st.duel.losses, 2, 'losses=2')
assert_eq(st.duel.draws, 1, 'draws=1')
assert_eq(st.duel.best_combo, 7, 'best_combo=7')

-- Daily cap: 10 matches with XP per local day, 11th gets 0 XP
local st_cap = store.default_state()
for i = 1, 10 do
  assert_eq(store.record_duel(st_cap, { match_id = 'day_' .. i, result = 'win', best_combo = 2, day = '2026-12-27' }), 60, 'match ' .. i .. ' gets 60 XP')
end
assert_eq(store.record_duel(st_cap, { match_id = 'day_11', result = 'win', best_combo = 4, day = '2026-12-27' }), 0, '11th match of day gets 0 XP')
assert_eq(store.record_duel(st_cap, { match_id = 'nextday_1', result = 'win', best_combo = 4, day = '2026-12-28' }), 60, 'next day resets daily cap')

-- Persist duel_nick and duel events to journal, then verify older Arcade release (11ce614) skips them cleanly
local wins_before = (store.load().duel and store.load().duel.wins) or 0
store.save_duel_nick('DuelHero')
store.save_duel({ match_id = 'persisted_1', result = 'win', best_combo = 6, day = '2026-12-26' })
local loaded = store.load()
assert_eq(loaded.duel_nick, 'DuelHero', 'duel_nick persisted')
assert_eq(loaded.duel.wins, wins_before + 1, 'duel win persisted')
assert_eq(loaded.duel.best_combo, 6, 'duel best_combo persisted')

local jp = store.path()
local before_bytes = read_file(jp)
local old_store_src = fn.system({ 'git', 'show', 'refs/tags/11ce614:lua/neoquest/arcade/store.lua' })
assert_eq(vim.v.shell_error, 0, 'git show 11ce614:store.lua succeeded')
local old_store = assert(loadstring(old_store_src))()
local old_st, old_err = old_store.load()
assert_eq(old_err, nil, 'older Arcade release loaded journal with duel events without error')
assert_true(type(old_st) == 'table', 'older Arcade release returned state table')
assert_eq(read_file(jp), before_bytes, 'older Arcade release did not modify journal file')
print('PASS Test 4 (Task 6): duel XP/cap/dedup, nick persistence, older Arcade reader compatibility')

-- =========================================================================
-- Test 5 (Item 2): missing or broken deck shows one plain sentence, never a Lua stack trace
-- =========================================================================
local bad_deck = tmpdir .. '/corrupt_deck.json'
write_file(bad_deck, '{not valid json')
local ok_miss = pcall(function()
  duel.open({ deck_path = tmpdir .. '/nonexistent_deck.json', nick = 'Ann', prompt_nick = false, no_standalone_quit = true })
end)
assert_true(ok_miss, 'missing deck must not raise Lua error')
assert_eq(duel.debug_state().screen, 'error', 'missing deck shows error screen')
assert_true(bg_text():lower():find('deck', 1, true) ~= nil, 'missing deck shows plain sentence')
duel.close()

local ok_corrupt = pcall(function()
  duel.open({ deck_path = bad_deck, nick = 'Ann', prompt_nick = false, no_standalone_quit = true })
end)
assert_true(ok_corrupt, 'corrupt deck must not raise Lua error')
assert_eq(duel.debug_state().screen, 'error', 'corrupt deck shows error screen')
duel.close()
print('PASS Test 5 (Item 2): missing/corrupt deck handled cleanly without stack trace')

-- =========================================================================
-- Test 6 (Items 5, 7, 8): 80x24 zero truncation, lobby record refresh on `l`, no bottom-right border gap
-- =========================================================================
vim.o.columns = 80
vim.o.lines = 24
reset_fake()
duel.open({ url = '', nick = 'SixteenCharName1', prompt_nick = false, no_standalone_quit = true })
assert_eq(duel.debug_state().clipped_count, 0, 'lobby with no server has 0 clipped lines at 80x24')
-- Check bottom border is unbroken across all 80 cols (no ui_win gap on bottom row)
local ui_cfg = duel.debug_ui_win_config()
assert_true(ui_cfg == nil or ui_cfg.row < 22, 'ui_win does not overlap bottom border row')
duel.close()

-- Play a match, return to lobby with `l`, and verify lobby record refreshed!
reset_fake()
duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'SixteenCharName1', prompt_nick = false, no_standalone_quit = true })
local rec_before = (store.load().duel and store.load().duel.wins) or 0
feed('1')
wait_for(function()
  for _, m in ipairs(client_sent_lines()) do if m.t == 'hello' then return true end end
  return false
end, 2000, 'hello for item 5/7 test')
server_push({ t = 'welcome', v = 2 })
server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'SixteenCharName1', 'OpponentSixteen2' }, mode = 'hardcore', lessons = { '1.1', '1.2', '1.3', '1.4', '1.5' } })
wait_for(function() return duel.debug_state().screen == 'room' end, 2000, 'room 80x24')
assert_eq(duel.debug_state().clipped_count, 0, 'room screen has 0 clipped lines at 80x24')

server_push({ t = 'countdown', round = 1, ms = 3000 })
wait_for(function() return duel.debug_state().screen == 'countdown' end, 2000, 'countdown 80x24')
assert_eq(duel.debug_state().clipped_count, 0, 'countdown screen has 0 clipped lines at 80x24')

server_push({ t = 'deal', round = 1, idx = 1, rep = '1.1-01', par = 1 })
server_push({ t = 'state', seq = 1, round = 1, you = { hp = 72, energy = 100, combo = 6, shields = 3, round_wins = 1 }, foe = { hp = 41, energy = 80, combo = 3, shields = 2, round_wins = 1 }, incoming = { { damage = 12, in_ms = 1100 } }, sudden_ms = 42000 })
wait_for(function() return duel.debug_state().screen == 'match' end, 2000, 'match 80x24')
server_push({ t = 'state', seq = 2, round = 1, you = { hp = 150, energy = 100, combo = 6, shields = 3, round_wins = 1 }, foe = { hp = 75, energy = 80, combo = 3, shields = 2, round_wins = 1 }, incoming = { { damage = 12, in_ms = 1100 } }, sudden_ms = 42000 })
wait_for(function() return bg_text():find('150', 1, true) ~= nil end, 2000, 'full 150 HP is shown, not clamped to 100')
assert_eq(duel.debug_state().clipped_count, 0, 'match screen has 0 clipped lines at 80x24')
assert_true(duel.debug_ui_win_config() == nil, 'ui_win closed during match')

server_push({ t = 'match_end', result = 'win', reason = 'ko', match_id = 'refresh_lobby_1', stats = { your_damage = 120, foe_damage = 80, your_crits = 12, foe_crits = 8, your_keys = 30, foe_keys = 40, best_combo = 8, your_wins = 2, foe_wins = 1, rounds = 3 } })
wait_for(function() return duel.debug_state().screen == 'result' end, 2000, 'result 80x24')
assert_eq(duel.debug_state().clipped_count, 0, 'result screen has 0 clipped lines at 80x24')

vim.wait(750, function() return false end, 25)
feed('l')
wait_for(function() return duel.debug_state().screen == 'lobby' end, 2000, 'returned to lobby with l')
assert_true(bg_text():find(string.format('%dW -', rec_before + 1), 1, true) ~= nil, 'lobby refreshed updated win record')
duel.close()
print('PASS Test 6 (Items 5, 7, 8): 80x24 zero clipping, lobby record refresh, no bottom-right border gap')

-- =========================================================================
-- Test 7 (Item 6): Practice vs Bot (no XP/record), Host on this Wi-Fi, and zero orphan processes (incl. SIGKILL)
-- =========================================================================
local real_bin = root .. '/link/neoquest-link'
if fn.executable(real_bin) == 1 then
  local function pid_alive(pid)
    if type(pid) ~= 'number' or pid <= 0 then return false end
    fn.system({ 'kill', '-0', tostring(pid) })
    return vim.v.shell_error == 0
  end

  -- 7a. Practice vs Bot: skill 1 -> match -> forfeit -> no XP/record -> lobby stops server
  local st_before = store.load()
  local played_before = (st_before.duel and st_before.duel.played) or 0
  local xp_before = st_before.xp or 0

  duel.open({ link_bin = real_bin, nick = 'PracticeHero', prompt_nick = false, no_standalone_quit = true })
  assert_eq(duel.debug_state().clipped_count, 0, 'new lobby 0 clipped lines at 80x24')
  feed('b')
  wait_for(function() return duel.debug_state().screen == 'bot_skill' end, 1000, 'bot skill picker')
  assert_eq(duel.debug_state().clipped_count, 0, 'bot skill picker 0 clipped lines at 80x24')
  feed('1')
  wait_for(function() return duel.debug_state().screen == 'match' end, 8000, 'practice vs bot match started')
  local srv_pid_bot = duel.debug_state().local_srv_pid
  assert_true(pid_alive(srv_pid_bot), 'practice server running')
  assert_true(bg_text():find('PRACTICE VS BOT', 1, true) ~= nil, 'practice banner shown in match')
  assert_eq(duel.debug_state().clipped_count, 0, 'practice match 0 clipped lines at 80x24')

  feed('Q')
  feed('Q')
  wait_for(function() return duel.debug_state().screen == 'result' end, 3000, 'practice result screen')
  assert_true(bg_text():find('Practice (No XP / No Record)', 1, true) ~= nil, 'practice result says no XP')
  local st_after = store.load()
  assert_eq((st_after.duel and st_after.duel.played) or 0, played_before, 'practice did not add to duel record')
  assert_eq(st_after.xp or 0, xp_before, 'practice did not award duel XP')

  -- One key starts the next practice match; wait past result-screen guard first.
  vim.wait(750, function() return false end, 25)
  feed('r')
  wait_for(function() return duel.debug_state().screen == 'match' end, 8000, 'practice rematch started')
  srv_pid_bot = duel.debug_state().local_srv_pid
  feed('Q')
  feed('Q')
  wait_for(function() return duel.debug_state().screen == 'result' end, 3000, 'second practice result')

  vim.wait(750, function() return false end, 25)
  feed('l')
  wait_for(function() return duel.debug_state().screen == 'lobby' end, 2000, 'back to lobby from practice')
  wait_for(function() return not pid_alive(srv_pid_bot) end, 2000, 'practice server stopped on return to lobby')
  duel.close()

  -- 7b. Host on this Wi-Fi: starts serve --lan, creates room, shows wrapped friend command, stops on close
  duel.open({ link_bin = real_bin, nick = 'WifiHost', prompt_nick = false, no_standalone_quit = true })
  feed('w')
  wait_for(function()
    local st2 = duel.debug_state()
    return st2.screen == 'room' or st2.screen == 'error'
  end, 5000, 'wifi host room or no-lan error')
  local st_wifi = duel.debug_state()
  if st_wifi.screen == 'room' then
    local srv_pid_lan = st_wifi.local_srv_pid
    assert_true(st_wifi.lan_invite ~= nil and st_wifi.lan_invite:find('^nq1%.') ~= nil, 'wifi host got nq1 invite')
    assert_true(bg_text():find('neoquest duel nq1.', 1, true) ~= nil, 'wifi room shows friend command')
    assert_eq(st_wifi.clipped_count, 0, 'wifi host room 0 clipped lines at 80x24')
    duel.close()
    wait_for(function() return not pid_alive(srv_pid_lan) end, 2000, 'LAN server stopped on duel.close')
  else
    -- No private interface available -> must show one plain sentence
    assert_true(bg_text():lower():find('network', 1, true) ~= nil, 'no-lan error shows plain sentence')
    duel.close()
  end

  -- 7c. SIGKILL on Neovim leaves ZERO orphan neoquest-link serve processes
  local pid_file = tmpdir .. '/sigkill_srv.pid'
  local child_jid = fn.jobstart({
    'nvim', '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-c',
    string.format(
      'lua vim.opt.runtimepath:prepend(%q); local d=require("neoquest.arcade.duel"); d.open({link_bin=%q, nick="KillTest", prompt_nick=false, no_standalone_quit=true}); vim.api.nvim_feedkeys("b1","mx",false); vim.wait(6000, function() return d.debug_state().local_srv_pid ~= nil end, 20); local f=io.open(%q,"w"); f:write(tostring(d.debug_state().local_srv_pid)); f:close(); vim.wait(30000, function() return false end, 100)',
      root, real_bin, pid_file
    ),
  })
  wait_for(function() return read_file(pid_file) ~= '' end, 6000, 'child nvim wrote server pid')
  local orphan_pid = tonumber(read_file(pid_file))
  local child_pid = fn.jobpid(child_jid)
  assert_true(pid_alive(orphan_pid), 'child server alive before SIGKILL')
  fn.system({ 'kill', '-9', tostring(child_pid) })
  wait_for(function() return not pid_alive(orphan_pid) end, 3000, 'neoquest-link serve exited cleanly after parent Neovim SIGKILL')
  print('PASS Test 7 (Item 6): Practice vs Bot, Host on Wi-Fi, and SIGKILL orphan-free cleanup')
else
  print('SKIP Test 7: link/neoquest-link not built yet')
end

-- Test 8: started as `neoquest duel`, "Return Home" opens the dashboard, not an empty editor.
do
  local home = require('neoquest.arcade.home')
  local real_open, opened = home.open, 0
  home.open = function() opened = opened + 1 end
  vim.g.neoquest_standalone = true
  duel.open({ nick = 'HomeTest', prompt_nick = false })
  feed('q')
  assert_eq(opened, 1, 'standalone duel returns to the dashboard')
  vim.g.neoquest_standalone = nil
  duel.open({ nick = 'HomeTest', prompt_nick = false })
  feed('q')
  assert_eq(opened, 1, 'inside the user\'s own Neovim, duel only closes')
  home.open = real_open
  print('PASS Test 8: Return Home')
end

-- =========================================================================
-- Test 9 (Beta Part 1 Items 5 & 6): Shared spell list, energy check, result guard, cancelled & round scores, unknown version
-- =========================================================================
do
  -- 9a. Unknown welcome version fails with clear version mismatch message
  reset_fake()
  duel.open({ link_bin = fake_bin, url = 'ws://127.0.0.1:18787/v1/duel', nick = 'VerTest', prompt_nick = false, no_standalone_quit = true })
  feed('1')
  wait_for(function() return read_file(log_in):find('"t":"hello"', 1, true) ~= nil end, 2000, 'hello sent')
  server_push({ t = 'welcome', v = 99 })
  wait_for(function() return duel.debug_state().screen == 'error' end, 2000, 'version mismatch error screen')
  assert_true(bg_text():find('Protocol version mismatch', 1, true) ~= nil, 'clear version mismatch message')
  duel.close()

  -- 9b. Shared spell list (1.1 + 1.2 only -> no LOCK), Tab below 100 energy does not arm, shows missing energy,
  --     at 100 energy shows effects, result screen ignores keys for ~700ms and shows cancelled + Hardcore round scores.
  reset_fake()
  duel.open({ link_bin = fake_bin, url = 'ws://127.0.0.1:18787/v1/duel', nick = 'SpellHero', prompt_nick = false, no_standalone_quit = true })
  feed('2')
  wait_for(function() return read_file(log_in):find('"t":"hello"', 1, true) ~= nil end, 2000, 'hello sent')
  server_push({ t = 'welcome', v = 2 })
  server_push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890abcdef', you = 0, players = { 'SpellHero', 'Rival' }, mode = 'hardcore', lessons = { '1.1', '1.2' } })
  server_push({ t = 'deal', round = 1, idx = 1, rep = '1.1-01', par = 1 })
  server_push({ t = 'deal', round = 1, idx = 2, rep = '1.1-02', par = 2 })
  server_push({
    t = 'state', seq = 1, round = 1,
    you = { hp = 100, energy = 20, combo = 1, shields = 0, round_wins = 0 },
    foe = { hp = 100, energy = 0, combo = 0, shields = 0, round_wins = 0 },
    incoming = {}, sudden_ms = 90000,
  })
  wait_for(function() return duel.debug_state().screen == 'match' and duel.debug_state().energy == 20 end, 2000, 'match at 20 energy')

  -- Tab at 20 energy must NOT arm and must say 80 more energy needed
  feed('<Tab>')
  vim.wait(50, function() return false end, 10)
  local txt20 = bg_text()
  assert_true(txt20:find('80', 1, true) ~= nil and txt20:find('energy', 1, true) ~= nil,
    'Tab at 20 energy must say how much energy is missing (80), got:\n' .. txt20)
  assert_true(txt20:find('CAST:', 1, true) == nil, 'Tab below 100 energy must not arm spell menu')

  -- Reach 100 energy: bottom line and Tab menu both omit LOCK (only 1.1 & 1.2) and show short effects
  server_push({
    t = 'state', seq = 2, round = 1,
    you = { hp = 100, energy = 100, combo = 5, shields = 0, round_wins = 0 },
    foe = { hp = 80, energy = 40, combo = 0, shields = 0, round_wins = 0 },
    incoming = {}, sudden_ms = 80000,
  })
  wait_for(function() return duel.debug_state().energy == 100 end, 2000, '100 energy reached')
  local txt100_footer = bg_text()
  assert_true(txt100_footer:find('LOCK', 1, true) == nil,
    'Footer must omit LOCK when not available in lessons, got:\n' .. txt100_footer)
  feed('<Tab>')
  vim.wait(50, function() return false end, 10)
  local txt100_menu = bg_text()
  assert_true(txt100_menu:find('LOCK', 1, true) == nil,
    'Tab menu must omit LOCK when not available in lessons, got:\n' .. txt100_menu)
  assert_true(txt100_menu:find('FOG', 1, true) ~= nil and txt100_menu:find('SURGE', 1, true) ~= nil,
    'Tab menu must show FOG and SURGE')
  assert_true(txt100_menu:find('blink', 1, true) ~= nil or txt100_menu:find('hide', 1, true) ~= nil,
    'Tab menu must show spell effect description, got:\n' .. txt100_menu)
  assert_eq(duel.debug_state().clipped_count, 0, 'Spell menu must not clip at 80x24')

  -- Match ends -> result screen ignores immediate movement keys (l/q) for ~700ms
  server_push({
    t = 'match_end', result = 'win', reason = 'ko', match_id = 'hc-test-9',
    stats = {
      your_damage = 212, foe_damage = 95,
      your_crits = 14, foe_crits = 7,
      your_keys = 55, foe_keys = 48,
      best_combo = 6, your_wins = 2, foe_wins = 1, rounds = 3,
      your_cancelled = 18, foe_cancelled = 6,
      round_scores = {
        { round = 1, your_damage = 104, foe_damage = 15, result = 'win' },
        { round = 2, your_damage = 28, foe_damage = 80, result = 'loss' },
        { round = 3, your_damage = 80, foe_damage = 0, result = 'win' },
      },
    },
  })
  wait_for(function() return duel.debug_state().screen == 'result' end, 2000, 'hardcore result screen')
  -- Immediate 'l' must be ignored (guard window ~700ms)
  feed('l')
  vim.wait(100, function() return false end, 20)
  assert_eq(duel.debug_state().screen, 'result', 'Result screen must ignore l immediately after match end')
  local rtxt = bg_text()
  assert_true(rtxt:find('Cancelled', 1, true) ~= nil and rtxt:find('18', 1, true) ~= nil and rtxt:find('6', 1, true) ~= nil,
    'Result screen must show damage cancelled by each side (18 / 6), got:\n' .. rtxt)
  assert_true(rtxt:find('R1', 1, true) ~= nil and rtxt:find('104-15', 1, true) ~= nil and rtxt:find('R3', 1, true) ~= nil,
    'Hardcore result screen must show per-round scores, got:\n' .. rtxt)
  -- After 700ms guard expires, 'l' leaves to lobby
  vim.wait(650, function() return false end, 25)
  feed('l')
  wait_for(function() return duel.debug_state().screen == 'lobby' end, 2000, 'l works after 700ms guard')
  duel.close()
  print('PASS Test 9 (Beta Part 1 Items 5 & 6): Spell menu + result guard + cancelled & Hardcore round scores + version check')
end

-- =========================================================================
-- Test 10: whoever has another version reads what is wrong, and who has to update
-- =========================================================================
local function hello_seen() return read_file(log_in):find('"t":"hello"', 1, true) ~= nil end
do
  local _, _, fingerprint = duel.load_deck()
  local good = { t = 'helper', v = 2, build = '0.2.0', deck = fingerprint }
  local function other(changes) return vim.tbl_extend('force', good, changes) end
  local function error_code(code) return { t = 'error', code = code, msg = 'x' } end
  for _, case in ipairs({
    { 'server is older', { good, error_code('version') }, 'the host has an older NeoQuest', 'Ask the host to update' },
    { 'server is newer', { good, error_code('outdated') }, "your NeoQuest is older than the host's", 'update yours' },
    { 'welcome from a newer server', { good, { t = 'welcome', v = 3 } }, "your NeoQuest is older than the host's", 'update yours' },
    { 'another deck', { good, error_code('deck') }, 'different exercises', 'on both computers' },
    { 'helper 0.1.0 does not introduce itself', { error_code('version') }, 'helper (neoquest-link) does not fit', 'Please update it' },
    { 'helper with another protocol', { other({ v = 3 }) }, 'helper (neoquest-link) does not fit', 'Please update it' },
    { 'helper with another deck', { other({ deck = ('0'):rep(16) }) }, 'helper (neoquest-link) does not fit', 'Please update it' },
    { 'helper that says nonsense', { other({ build = 'rm -rf' }) }, 'helper (neoquest-link) does not fit', 'Please update it' },
  }) do
    reset_fake()
    duel.open({ url = 'ws://127.0.0.1:8787/v1/duel', nick = 'Ann', no_standalone_quit = true })
    feed('1')
    wait_for(hello_seen, 2000, 'hello before: ' .. case[1])
    for _, msg in ipairs(case[2]) do server_push(msg) end
    wait_for(function() return duel.debug_state().screen == 'error' end, 2000, case[1])
    for i = 3, 4 do assert_true(bg_text():find(case[i], 1, true) ~= nil, case[1] .. ': missing "' .. case[i] .. '" in\n' .. bg_text()) end
    assert_eq(duel.debug_state().clipped_count, 0, case[1] .. ' fits at 80x24')
    duel.close()
  end
  print('PASS Test 10: version messages name the side that has to update')
end

-- =========================================================================
-- Test 11: two real games and the real helper. The match uses the lessons both have cleared.
-- Test 12: the same with the published helper 0.1.0 and the game of v0.9.0 on one side.
-- =========================================================================
-- Another Neovim with its own saves and the game from dir
local function start_game(dir, name, lessons)
  local home = tmpdir .. '/' .. name
  fn.mkdir(home, 'p')
  local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
    { rpc = true, env = { HOME = home, XDG_DATA_HOME = home, NEOQUEST_ROOT = '', NEOQUEST_LINK_BIN = '' } })
  assert_true(chan > 0, 'started Neovim for ' .. name)
  local g = {}
  function g.lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
  function g.press(keys) fn.rpcrequest(chan, 'nvim_input', keys) end
  function g.text() return g.lua('return table.concat(require("neoquest.arcade.duel").debug_bg_lines(), "\\n")') end
  function g.wait(text)
    if not vim.wait(8000, function() return g.text():find(text, 1, true) ~= nil end, 20) then
      fail(name .. ' never showed "' .. text .. '", but\n' .. g.text())
    end
  end
  function g.open(opts) g.lua('assert(require("neoquest.arcade.duel").open(...))', vim.tbl_extend('force', { nick = name, no_standalone_quit = true }, opts)) end
  function g.close() g.lua('require("neoquest.arcade.duel").close()') end
  function g.stop() fn.jobstop(chan) end
  g.lua([[
    local dir, lessons = ...
    vim.o.columns, vim.o.lines = 80, 24
    vim.opt.runtimepath:prepend(dir)
    for _, id in ipairs(lessons) do require('neoquest.arcade.store').save_round({ lesson = id, ms = 1000, keys = 10 }) end]], dir, lessons)
  return g
end
local function start_server(bin)
  local out = ''
  local jid = fn.jobstart({ bin, 'serve', '--addr', '127.0.0.1:0', '--exit-on-stdin-eof' },
    { on_stdout = function(_, lines) out = out .. table.concat(lines, '\n') end })
  wait_for(function() return out:find('ws://%S+/v1/duel') ~= nil end, 5000, bin .. ' serve')
  return out:match('ws://%S+/v1/duel'), jid
end

if fn.executable(real_bin) == 1 then
  local url, server = start_server(real_bin)
  local every = vim.tbl_map(function(ls) return ls.id end, require('neoquest.arcade.chapters').lessons)
  local ann = start_game(root, 'Ann', { '1.1', '1.2', '1.4', '2.1', '5.3', '7.1', '8.1' })
  local ben = start_game(root, 'Ben', { '1.3', '2.1', '2.2', '7.1', '8.1', '8.6' })
  ann.open({ url = url, link_bin = real_bin })
  ann.press('1')
  ann.wait('ROOM CODE :')
  ann.wait('Lessons   :  1.1-1.2, 1.4, 2.1, 5.3, 7.1, 8.1 ')
  ben.open({ url = url, link_bin = real_bin, code = ann.lua('return require("neoquest.arcade.duel").debug_state().code') })
  ann.wait('JOIN REQUEST')
  ann.press('y')
  for _, g in ipairs({ ann, ben }) do
    g.wait('Lessons   :  1.1-1.2, 2.1, 7.1, 8.1 ')
    g.press('<CR>')
  end
  -- Ann plays until the match is over. Every exercise comes from a common lesson.
  local seen, solved, last, common = {}, 0, nil, { ['1.1'] = true, ['1.2'] = true, ['2.1'] = true, ['7.1'] = true, ['8.1'] = true }
  ann.wait('Keys: 0')
  -- The exercise and its number in one request: the game may move on between two.
  local function state()
    return ann.lua([[
      local d = require('neoquest.arcade.duel')
      local st = d.debug_state()
      st.number = table.concat(d.debug_bg_lines(), '\n'):match('Rep #%d+')
      return st]])
  end
  wait_for(function()
    local st = state()
    if st.screen ~= 'match' then return st.screen == 'result' end
    local rep = duel.load_deck()[st.cur_rep_id]
    if rep and st.number and st.number ~= last then
      assert_true(common[rep.lesson], 'dealt ' .. rep.id .. ', which is not a common lesson')
      seen[rep.lesson], solved, last = true, solved + 1, st.number
      vim.wait(25 * rep.par) -- the server takes less than 10 ms per key for cheating
      ann.press(rep.solution)
    end
    return false
  end, 60000, 'Ann wins', function() return solved .. ' solved\n' .. ann.text() .. vim.inspect(state()) end)
  ann.wait('VICTORY!')
  ben.wait('DEFEAT')
  assert_true(seen['2.1'] or seen['7.1'] or seen['8.1'], 'no exercise of a later chapter in ' .. solved)
  ann.close()
  ben.close()
  print(string.format('PASS Test 11: two games played %d exercises of their common lessons', solved))

  fn.system({ 'git', 'rev-parse', '--verify', 'link-v0.1.0' })
  local has_tags = vim.v.shell_error == 0
  fn.system({ 'git', 'rev-parse', '--verify', 'v0.9.0' })
  has_tags = has_tags and vim.v.shell_error == 0
  if has_tags and fn.executable('go') == 1 then
    local old = tmpdir .. '/v0.9.0'
    local old_bin = tmpdir .. '/helper010'
    local out = fn.system({ 'sh', '-c', [[set -e; mkdir -p "$1" "$1-link"; git archive v0.9.0 | tar -xf - -C "$1"
      git archive link-v0.1.0 | tar -xf - -C "$1-link"; cd "$1-link/link"; HOME="$3" CGO_ENABLED=0 go build -o "$2" .; "$2" version]],
      'sh', old, old_bin, vim.uv.os_get_passwd().homedir }) -- the real home has the Go module cache
    assert_true(vim.v.shell_error == 0 and out:find('neoquest-link 0.1.0 (proto v1)', 1, true) ~= nil, 'built helper 0.1.0: ' .. out)
    local old_url, old_server = start_server(old_bin)

    for _, lessons in ipairs({ {}, every }) do
      local new = start_game(root, 'New' .. #lessons, lessons)
      new.open({ url = old_url, link_bin = real_bin })
      new.press('1')
      new.wait('the host has an older NeoQuest')
      new.close()
      new.open({ url = url, link_bin = old_bin })
      new.press('1')
      new.wait('helper (neoquest-link) does not fit')
      new.close()
      new.stop()
    end
    local old_game = start_game(old, 'Old', { '1.1', '1.2', '1.3', '1.4', '1.5' })
    old_game.open({ url = url, link_bin = old_bin })
    old_game.press('1')
    old_game.wait('Please update NeoQuest')
    old_game.stop()
    fn.jobstop(old_server)
    print('PASS Test 12: v0.9.0 with helper 0.1.0 and this version tell each other to update')
  else
    print('SKIP Test 12: needs Go and the tags v0.9.0 and link-v0.1.0')
  end
  ann.stop()
  ben.stop()
  fn.jobstop(server)
else
  print('SKIP Test 11 and 12: link/neoquest-link not built yet')
end

fn.delete(tmpdir, 'rf')
print('ALL DUEL HEADLESS TESTS PASSED')
