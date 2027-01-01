-- NeoQuest Duel: Lobby, Match, and Result screens in Neovim.
-- All game rules (HP, energy, damage, time, results) come strictly from the server.
-- Every byte from the helper is treated as untrusted data.
local M = {}
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local chapters = require('neoquest.arcade.chapters')
local canvas = require('neoquest.arcade.canvas')
local editbox = require('neoquest.arcade.editbox')
local link = require('neoquest.arcade.link')
local session = require('neoquest.arcade.session')
local store = require('neoquest.arcade.store')

local BG_NS = api.nvim_create_namespace('neoquest_duel_bg')
local MAX_HP = 150 -- keep in step with MaxHP in link/internal/duel/rules.go
local PROTOCOL = 2 -- keep in step with Version in link/internal/proto/proto.go
local ROOM_ALPHA = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'

local active = nil
local cached_deck = nil
local cached_fingerprint = nil

local ERROR_MESSAGES = {
  rejected = 'The host declined your join request.',
  not_found = 'Room not found or expired.',
  room_full = 'That room is already full.',
  rate_limit = 'Too many requests. Please wait a moment and try again.',
  invalid_token = 'Session expired and could not be resumed.',
  server_full = 'Server is full right now. Please try again later.',
  forbidden = 'Only the host machine can create a room on a LAN server.',
  protocol_violation = 'Connection closed: received invalid data from server.',
  missing = 'Duel helper (neoquest-link) not found. Run the installer again (or: make link).',
  crashed = 'Connection helper stopped unexpectedly.',
  offline = 'Lost connection to the Duel server.',
  invalid_target = 'Invalid server URL or invite code.',
  unknown_rep = 'Connection closed: server sent an unknown exercise ID.',
  deck_missing = 'Duel exercise deck is missing. Please reinstall NeoQuest.',
  deck_corrupt = 'Duel exercise deck is damaged. Please reinstall NeoQuest.',
  no_lan = 'No private Wi-Fi/LAN network found on this machine.',
  srv_failed = 'Could not start the local Duel server.',
}

-- Two different versions cannot play together. Each says what is wrong, and who has to do what.
-- The codes come from the server, except helper: see Refusal in link/internal/proto/proto.go.
local UPDATE_MESSAGES = {
  version = { 'Protocol version mismatch: the host has an older NeoQuest than you.',
    'Ask the host to update: run the installer again, then send a new invite.' },
  outdated = { 'Protocol version mismatch: your NeoQuest is older than the host\'s.',
    'Please update yours: run the installer again, then join again.' },
  deck = { 'You and the host have different exercises.',
    'Please update NeoQuest on both computers: run the installer again.' },
  helper = { 'Your Duel helper (neoquest-link) does not fit this NeoQuest.',
    'Please update it: run the installer again (or: make link).' },
}

local function plugin_root()
  if vim.env.NEOQUEST_ROOT and vim.env.NEOQUEST_ROOT ~= '' then
    return vim.env.NEOQUEST_ROOT
  end
  local src = debug.getinfo(1, 'S').source
  if type(src) == 'string' and src:sub(1, 1) == '@' then
    return fn.fnamemodify(src:sub(2), ':h:h:h:h')
  end
  return fn.getcwd()
end

-- Stands for everything the player sees in an exercise. scripts/gen-deck.lua writes it into the deck.
function M.text_checksum(rep)
  local goal = rep.goal.cursor and { table.concat(rep.goal.cursor, ',') } or rep.goal.lines
  local parts = { rep.solution, rep.coach, rep.task or '', rep.skill, tostring(rep.par), table.concat(rep.cursor, ','),
    rep.goal.cursor and 'cursor' or 'lines', #rep.lines .. ' lines' }
  vim.list_extend(parts, rep.lines)
  vim.list_extend(parts, goal)
  return fn.sha256(table.concat(parts, '\n')):sub(1, 8)
end

-- A deck entry without text stands for a fixed exercise: '2.1-07' is the seventh one of lesson 2.1.
local function with_text(entry)
  if entry.lines then return entry end
  local lesson = chapters.lesson_by_id[entry.lesson]
  local rep = lesson and lesson.reps and lesson.reps[tonumber(entry.id:match('%-(%d+)$'))]
  if not rep or M.text_checksum(rep) ~= entry.text then return nil end
  return vim.tbl_extend('keep', entry, rep)
end

-- Returns the exercises by id, or nil and an error code. The third value is the fingerprint of the deck,
-- the same as Fingerprint() in link/internal/deck/deck.go.
function M.load_deck(override_path)
  if not override_path and cached_deck then return cached_deck, nil, cached_fingerprint end
  local path = override_path or (plugin_root() .. '/link/internal/deck/deck.json')
  local f = io.open(path, 'rb')
  if not f then
    return nil, 'deck_missing'
  end
  local raw = f:read('*a')
  f:close()
  if type(raw) ~= 'string' or #raw == 0 then
    return nil, 'deck_corrupt'
  end
  local ok, arr = pcall(vim.json.decode, raw)
  if not ok or type(arr) ~= 'table' or #arr == 0 then
    return nil, 'deck_corrupt'
  end
  local map = {}
  local count = 0
  for i = 1, #arr do
    local r = arr[i]
    if type(r) == 'table' and type(r.id) == 'string' and r.id ~= '' then
      map[r.id] = with_text(r)
      if not map[r.id] then return nil, 'deck_corrupt' end
      count = count + 1
    end
  end
  if count == 0 then
    return nil, 'deck_corrupt'
  end
  local fingerprint = fn.sha256(raw):sub(1, 16)
  if not override_path then
    cached_deck, cached_fingerprint = map, fingerprint
  end
  return map, nil, fingerprint
end

local function sanitize_text(s, max_len)
  if type(s) ~= 'string' then return '' end
  local clean = s:gsub('[%z\1-\31\127]', '')
  if max_len and #clean > max_len then
    clean = clean:sub(1, max_len)
  end
  return clean
end

function M.valid_nickname(s)
  if type(s) ~= 'string' or #s < 1 or #s > 16 then return false end
  if not s:match('^[A-Za-z0-9 _%-]+$') then return false end
  if not s:match('%S') then return false end
  return true
end

function M.normalize_code(s)
  if type(s) ~= 'string' then return nil end
  local u = s:upper():gsub('%s+', '')
  if #u ~= 6 then return nil end
  for i = 1, 6 do
    local ch = u:sub(i, i)
    if not ROOM_ALPHA:find(ch, 1, true) then return nil end
  end
  return u
end

local function space_code(code)
  if type(code) ~= 'string' or #code == 0 then return '' end
  local parts = {}
  for i = 1, #code do
    parts[i] = code:sub(i, i)
  end
  return table.concat(parts, ' ')
end

local function setup_highlights(colour)
  if colour == false then
    local mono = {
      NeoQuestArcadeBorder = {},
      NeoQuestArcadeTitle = { bold = true },
      NeoQuestArcadeAccent = { bold = true },
      NeoQuestArcadeGood = { bold = true },
      NeoQuestArcadeWarn = { bold = true, underline = true },
      NeoQuestArcadeErr = { bold = true, reverse = true },
      NeoQuestArcadeDim = {},
      NeoQuestArcadeCrit = { bold = true, reverse = true },
      NeoQuestArcadeCritBanner = { bold = true, reverse = true },
      NeoQuestArcadePhaseBanner = { bold = true, reverse = true },
      NeoQuestArcadeTarget = { bold = true, reverse = true },
      NeoQuestArcadeKey = { bold = true, underline = true },
    }
    for k, v in pairs(mono) do api.nvim_set_hl(0, k, v) end
    return
  end
  local defs = {
    NeoQuestArcadeBorder = { fg = '#5c6a72', ctermfg = 244 },
    NeoQuestArcadeTitle = { fg = '#7aa2f7', ctermfg = 111, bold = true },
    NeoQuestArcadeAccent = { fg = '#bb9af7', ctermfg = 177, bold = true },
    NeoQuestArcadeGood = { fg = '#9ece6a', ctermfg = 149, bold = true },
    NeoQuestArcadeWarn = { fg = '#e0af68', ctermfg = 179, bold = true },
    NeoQuestArcadeErr = { fg = '#f7768e', ctermfg = 204, bold = true },
    NeoQuestArcadeDim = { fg = '#6b7394', ctermfg = 242 },
    NeoQuestArcadeCrit = { fg = '#ff9e64', ctermfg = 215, bold = true },
    NeoQuestArcadeCritBanner = { fg = '#1a1b26', bg = '#ff9e64', ctermfg = 16, ctermbg = 215, bold = true },
    NeoQuestArcadePhaseBanner = { fg = '#1a1b26', bg = '#bb9af7', ctermfg = 16, ctermbg = 177, bold = true },
    NeoQuestArcadeTarget = { fg = '#1a1b26', bg = '#e0af68', ctermfg = 16, ctermbg = 179, bold = true },
    NeoQuestArcadeKey = { fg = '#7dcfff', ctermfg = 117, bold = true },
  }
  for k, v in pairs(defs) do api.nvim_set_hl(0, k, v) end
end

local function clip_width(s, w)
  if w <= 0 then return '' end
  if fn.strdisplaywidth(s) <= w then return s end
  local out = ''
  local n = fn.strchars(s)
  for i = 0, n - 1 do
    local ch = fn.strcharpart(s, i, 1)
    if fn.strdisplaywidth(out .. ch) > w then break end
    out = out .. ch
  end
  return out
end

local function pad_right(s, w)
  local clipped = clip_width(s, w)
  local dw = fn.strdisplaywidth(clipped)
  if dw < w then
    return clipped .. string.rep(' ', w - dw)
  end
  return clipped
end

local function bar_str(cur, maxv, width, ascii)
  local ratio = maxv > 0 and math.max(0, math.min(1, cur / maxv)) or 0
  local filled = math.floor(ratio * width + 0.5)
  local empty = width - filled
  if ascii then
    return '[' .. string.rep('#', filled) .. string.rep('-', empty) .. ']'
  end
  return '[' .. string.rep('█', filled) .. string.rep('░', empty) .. ']'
end

local function shield_str(cur, maxv, ascii)
  local on = ascii and '#' or '◆'
  local off = ascii and '.' or '◇'
  return string.rep(on, math.max(0, cur)) .. string.rep(off, math.max(0, maxv - cur))
end

local function stop_timer(t)
  if t then
    pcall(function() t:stop() end)
    pcall(function() t:close() end)
  end
end

local function close_win_safe(w)
  if w and api.nvim_win_is_valid(w) then
    pcall(api.nvim_win_close, w, true)
  end
end

local function delete_buf_safe(b)
  if b and api.nvim_buf_is_valid(b) then
    pcall(api.nvim_buf_delete, b, { force = true })
  end
end

-- Lessons every player brings to a Duel, cleared or not.
local function starter_lessons()
  local out = {}
  for _, ls in ipairs(chapters.lessons) do
    if ls.duel_starter then out[#out + 1] = ls.id end
  end
  return out
end

-- Starters plus cleared lessons, as far as they are in the deck.
local function duel_lessons(st, deck_map)
  local in_deck = {}
  for _, r in pairs(deck_map) do
    if type(r.lesson) == 'string' then in_deck[r.lesson] = true end
  end
  local out = starter_lessons()
  for _, ls in ipairs(chapters.lessons) do
    local rec = st.lessons and st.lessons[ls.id]
    if in_deck[ls.id] and not ls.duel_starter and rec and (rec.clears or 0) > 0 then
      out[#out + 1] = ls.id
    end
  end
  return out
end

-- The list for a hello: one entry for each chapter, such as '2.1,2.2,2.6', and one for the deck. A host
-- with helper 0.1.0 can only answer "other version" to this form, see ClearedEntries in
-- link/internal/proto/proto.go.
local function hello_entries(lessons, build, fingerprint)
  local out, last = {}, nil
  for _, id in ipairs(lessons) do
    local chapter = id:match('^[^.]*')
    if chapter == last then
      out[#out] = out[#out] .. ',' .. id
    else
      out[#out + 1], last = id, chapter
    end
  end
  out[#out + 1] = string.format('deck:%s:%s', build, fingerprint)
  return out
end

-- 'Ch. 1-3, 4.1-4.5, 4.7': whole chapters, and the lessons of the others. At most width columns.
local function short_lessons(ids, width)
  local has, parts, full, total, known = {}, {}, nil, 0, 0
  for _, id in ipairs(ids) do has[id] = true end
  for _, chapter in ipairs(chapters.list) do
    local ranges, first, last, count = {}, nil, nil, 0
    for i = 1, #chapter.lessons + 1 do
      local ls = chapter.lessons[i]
      if ls and has[ls.id] then
        first, last, count = first or ls.id, ls.id, count + 1
      elseif first then
        ranges[#ranges + 1] = first == last and first or first .. '-' .. last
        first = nil
      end
    end
    total, known = total + #chapter.lessons, known + count
    if count == #chapter.lessons then
      if full then
        parts[#parts] = string.format('Ch. %d-%d', full, chapter.id)
      else
        full = chapter.id
        parts[#parts + 1] = 'Ch. ' .. full
      end
    else
      full = nil
      vim.list_extend(parts, ranges)
    end
  end
  local text = table.concat(parts, ', ')
  return #text <= width and text or string.format('%d of %d', known, total)
end

local function deck_has_lockable(lessons, deck_map)
  local allowed = {}
  for _, l in ipairs(lessons or {}) do allowed[l] = true end
  for _, r in pairs(deck_map) do
    if allowed[r.lesson] and r.locks and next(r.locks) ~= nil then
      return true
    end
  end
  return false
end

local function available_spells(s)
  local fog_desc = (s.mode == 'hardcore') and 'blink target' or 'hide hints'
  local list = {
    { key = '1', kind = 'FOG', desc = fog_desc },
  }
  if s.has_lockable then
    list[#list + 1] = { key = '2', kind = 'LOCK', desc = 'ban 1 key' }
  end
  list[#list + 1] = { key = '3', kind = 'SURGE', desc = 'harder rep' }
  return list
end

local function find_available_spell(s, key)
  for _, sp in ipairs(available_spells(s)) do
    if sp.key == key then return sp end
  end
  return nil
end

local function validate_lua_stats(raw)
  if type(raw) ~= 'table' then return {} end
  local function clamp_int(v, lo, hi)
    local n = tonumber(v)
    if not n or n ~= n or n < lo or n > hi then return lo end
    return math.floor(n)
  end
  local rs_out = {}
  if type(raw.round_scores) == 'table' then
    for i = 1, math.min(20, #raw.round_scores) do
      local item = raw.round_scores[i]
      if type(item) == 'table' then
        local res = tostring(item.result or '')
        if res == 'win' or res == 'loss' or res == 'draw' then
          local rnum = clamp_int(item.round, 0, 20)
          if rnum >= 1 then
            rs_out[#rs_out + 1] = {
              round = rnum,
              your_damage = clamp_int(item.your_damage, 0, 100000),
              foe_damage = clamp_int(item.foe_damage, 0, 100000),
              result = res,
            }
          end
        end
      end
    end
  end
  return {
    your_damage = clamp_int(raw.your_damage, 0, 100000),
    foe_damage = clamp_int(raw.foe_damage, 0, 100000),
    your_cancelled = clamp_int(raw.your_cancelled, 0, 100000),
    foe_cancelled = clamp_int(raw.foe_cancelled, 0, 100000),
    your_crits = clamp_int(raw.your_crits, 0, 10000),
    foe_crits = clamp_int(raw.foe_crits, 0, 10000),
    your_keys = clamp_int(raw.your_keys, 0, 1000000),
    foe_keys = clamp_int(raw.foe_keys, 0, 1000000),
    best_combo = clamp_int(raw.best_combo, 0, 10000),
    your_wins = clamp_int(raw.your_wins, 0, 10),
    foe_wins = clamp_int(raw.foe_wins, 0, 10),
    rounds = clamp_int(raw.rounds, 0, 20),
    round_scores = rs_out,
  }
end

local render
local layout
local stop_fog_blink
local show_error
local return_to_lobby
local start_connection
local cleanup

stop_fog_blink = function(s)
  stop_timer(s.fog_timer)
  s.fog_timer = nil
end

local function start_fog_blink(s)
  stop_fog_blink(s)
  if not s.box or s.mode ~= 'hardcore' then return end
  -- Hardcore FOG: target blinks visible for 500ms every 3000ms.
  local visible = true
  s.box.set_fog_visible(true)
  local function schedule_next()
    if s.closing or s.screen ~= 'match' or not s.cur_rep or s.cur_rep.curse ~= 'FOG' then
      stop_fog_blink(s)
      return
    end
    local delay = visible and 500 or 2500
    local t = uv.new_timer()
    s.fog_timer = t
    t:start(delay, 0, vim.schedule_wrap(function()
      if s.closing or s.fog_timer ~= t then return end
      stop_timer(t)
      s.fog_timer = nil
      visible = not visible
      if s.box then s.box.set_fog_visible(visible) end
      schedule_next()
    end))
  end
  schedule_next()
end

local function flash_hit(s, text, hl)
  s.fx_text = sanitize_text(text, 60)
  s.fx_hl = hl or 'NeoQuestArcadeCritBanner'
  stop_timer(s.fx_timer)
  s.fx_timer = nil
  render(s)
  if s.motion then
    local t = uv.new_timer()
    s.fx_timer = t
    t:start(320, 0, vim.schedule_wrap(function()
      if s.closing or s.fx_timer ~= t then return end
      stop_timer(t)
      s.fx_timer = nil
      s.fx_text = nil
      s.fx_hl = nil
      render(s)
    end))
  end
end

local leave_insert_and_cmd = session.to_normal

local function stop_helper(s)
  if s.helper then
    local h = s.helper
    s.helper = nil
    pcall(h.stop)
  end
end

local function stop_job(jid)
  if type(jid) == 'number' and jid > 0 then
    pcall(fn.chanclose, jid, 'stdin')
    pcall(fn.jobstop, jid)
  end
end

local function stop_managed_procs(s)
  if s.bot_jid then
    stop_job(s.bot_jid)
    s.bot_jid = nil
  end
  if s.local_srv_jid then
    stop_job(s.local_srv_jid)
    s.local_srv_jid = nil
    s.local_srv_pid = nil
  end
end

local function copy_to_clipboard(text)
  if fn.executable('pbcopy') == 1 then
    fn.system({ 'pbcopy' }, text)
    if vim.v.shell_error == 0 then return true end
  elseif fn.executable('wl-copy') == 1 then
    fn.system({ 'wl-copy' }, text)
    if vim.v.shell_error == 0 then return true end
  elseif fn.executable('xclip') == 1 then
    fn.system({ 'xclip', '-selection', 'clipboard' }, text)
    if vim.v.shell_error == 0 then return true end
  end
  if fn.has('clipboard') == 1 then
    local ok = pcall(fn.setreg, '+', text)
    if ok then return true end
  end
  return false
end

local function wrap_chunks(text, max_w)
  local out = {}
  local i = 1
  while i <= #text do
    out[#out + 1] = text:sub(i, i + max_w - 1)
    i = i + max_w
  end
  return out
end

local function tear_down(s)
  session.clear_quit_handler(s.quit_handler)
  stop_timer(s.fx_timer)
  stop_fog_blink(s)
  stop_helper(s)
  stop_managed_procs(s)
  if s.box then
    s.box.close()
    s.box = nil
  end
  if s.augroup then
    pcall(api.nvim_del_augroup_by_id, s.augroup)
    s.augroup = nil
  end
  session.stop_recording()
  session.focus(nil)
  close_win_safe(s.ui_win)
  close_win_safe(s.bg_win)
  s.ui_win = nil
  s.bg_win = nil
  delete_buf_safe(s.ui_buf)
  delete_buf_safe(s.bg_buf)
  s.ui_buf = nil
  s.bg_buf = nil

  if s.orig_win and api.nvim_win_is_valid(s.orig_win) then
    pcall(api.nvim_set_current_win, s.orig_win)
    if s.orig_buf and api.nvim_buf_is_valid(s.orig_buf) and api.nvim_win_get_buf(s.orig_win) ~= s.orig_buf then
      pcall(api.nvim_win_set_buf, s.orig_win, s.orig_buf)
    end
  end
  if s.on_exit then
    local cb = s.on_exit
    s.on_exit = nil
    cb()
  end
end

cleanup = function(s)
  if not s or s.closing then return end
  s.closing = true
  active = nil
  -- Whatever goes wrong, the player gets their mappings and options back.
  local ok, err = pcall(tear_down, s)
  session.leave()
  if not ok then error(err, 0) end
end

local function close_match_box(s)
  stop_fog_blink(s)
  if s.box then
    s.box.close()
    s.box = nil
  end
  s.spell_armed = false
  s.confirm_forfeit = false
  session.stop_recording()
  leave_insert_and_cmd()
end

local function close_ui_win(s)
  session.focus(nil)
  close_win_safe(s.ui_win)
  delete_buf_safe(s.ui_buf)
  s.ui_win = nil
  s.ui_buf = nil
end

local function clear_cmdline()
  -- The full redraw is what wipes input() text; an empty echo alone leaves it on screen.
  pcall(vim.cmd, 'redraw!')
  pcall(api.nvim_echo, { { '' } }, false, {})
end

local function focus_ui_buf(s, keymaps_fn)
  leave_insert_and_cmd()
  local old = s.ui_buf
  local ub = api.nvim_create_buf(false, true)
  vim.bo[ub].buftype = 'nofile'
  vim.bo[ub].bufhidden = 'wipe'
  vim.bo[ub].swapfile = false
  vim.bo[ub].modifiable = false
  s.ui_buf = ub

  if not s.ui_win or not api.nvim_win_is_valid(s.ui_win) then
    -- Place inside blank interior margin (row=1, col=1) so it NEVER clips the bottom-right border.
    s.ui_win = api.nvim_open_win(ub, true, {
      relative = 'editor',
      row = 1,
      col = 1,
      width = 1,
      height = 1,
      style = 'minimal',
      border = 'none',
      zindex = 55,
    })
    session.focus(s.ui_win)
    vim.wo[s.ui_win].winhighlight = 'NormalFloat:Normal'
  else
    session.show(s.ui_win, ub)
    api.nvim_set_current_win(s.ui_win)
  end
  delete_buf_safe(old)

  session.clear_maps(ub)
  local opts = { buffer = ub, silent = true, nowait = true }
  -- Swallow editing keys so stray typing never leaks or raises E21
  for _, ek in ipairs({ 'x', 'X', 'd', 'D', 'c', 'C', 's', 'S', 'i', 'I', 'a', 'A', 'o', 'O', 'r', 'R', 'p', 'P', 'u', '<C-r>', 'J', '~' }) do
    vim.keymap.set('n', ek, '<Nop>', opts)
  end
  local function quit_fn()
    if s.helper then
      s.helper.send({ t = 'leave' })
    end
    cleanup(s)
  end
  s.quit_handler = quit_fn
  session.attach_quit_guard(ub, quit_fn)
  if keymaps_fn then
    keymaps_fn(ub, opts)
  end
  session.own_maps(ub)
end

local function sync_box_pause(s)
  if not s or s.closing or not s.box then return end
  local should_pause = (s.too_small == true)
    or (s.peer_status == 'disconnected')
    or (s.link_status == 'reconnecting')
  s.box.pause(should_pause)
end

local function load_current_rep(s)
  if not s.cur_rep or not s.box then return end
  local local_rep = s.deck[s.cur_rep.id]
  if not local_rep then
    show_error(s, 'unknown_rep')
    return
  end
  local eff_par = s.cur_rep.par or local_rep.par
  local overrun = 2 * eff_par + 6
  local blocked = {}
  if s.cur_rep.curse == 'LOCK' and s.cur_rep.lock_key and s.cur_rep.lock_key ~= '' then
    blocked = { s.cur_rep.lock_key }
  end
  local is_fog = (s.cur_rep.curse == 'FOG')
  s.box.load(local_rep, blocked, {
    overrun_limit = overrun,
    fog = is_fog,
    hide_target = false,
  })
  sync_box_pause(s)
  if is_fog and s.mode == 'hardcore' then
    start_fog_blink(s)
  else
    stop_fog_blink(s)
  end
  layout(s)
end

local function ensure_match_box(s)
  if s.box then return end
  close_ui_win(s)
  local function on_quit_match()
    if s.closing or s.screen ~= 'match' then return end
    if not s.confirm_forfeit then
      s.confirm_forfeit = true
      s.flash_msg = 'Press Q or :q again to forfeit the match.'
      render(s)
      return
    end
    s.confirm_forfeit = false
    if s.helper then
      s.helper.send({ t = 'forfeit' })
    end
  end

  local function cast_spell_by_key(key)
    if s.closing or s.screen ~= 'match' or s.too_small then return end
    if api.nvim_get_mode().mode ~= 'n' then return end
    s.spell_armed = false
    local sp = find_available_spell(s, key)
    if not sp then
      s.flash_msg = 'Spell unavailable for current lesson set.'
      render(s)
      return
    end
    local energy = s.you.energy or 0
    if energy < 100 then
      s.flash_msg = string.format('Need %d more energy to cast (%d/100).', 100 - energy, energy)
      render(s)
      return
    end
    s.cast_seq = s.cast_seq + 1
    if s.helper then
      s.helper.send({ t = 'cast', kind = sp.kind, seq = s.cast_seq })
    end
    s.flash_msg = 'Cast ' .. sp.kind .. '!'
    render(s)
  end

  s.box = editbox.open({
    ascii = s.ascii,
    extra_ignored_keys = { ['\t'] = true },
    on_quit = on_quit_match,
    on_blocked = function(key)
      s.flash_msg = string.format('LOCKED! Key "%s" is disabled on this rep.', sanitize_text(key, 8))
      render(s)
    end,
    on_flash = function(msg)
      s.flash_msg = msg
      render(s)
    end,
    on_mode_change = function()
      s.spell_armed = false
      render(s)
    end,
    on_key = function(_, rep_keys)
      s.rep_keys = rep_keys
      s.confirm_forfeit = false
      s.spell_armed = false
      s.flash_msg = nil
      render(s)
    end,
    on_solve = function(keys)
      if not s.cur_rep then return end
      local solved = s.cur_rep
      if s.helper then
        s.helper.send({
          t = 'solve',
          round = solved.round,
          idx = solved.idx,
          rep = solved.id,
          keys = keys,
        })
      end
      -- Swap to look-ahead rep IMMEDIATELY before any server reply!
      s.cur_rep = s.next_rep
      s.next_rep = nil
      s.rep_keys = 0
      if s.cur_rep then
        load_current_rep(s)
      else
        render(s)
      end
    end,
    on_overrun = function(keys)
      if not s.cur_rep then return end
      if s.helper then
        s.helper.send({
          t = 'miss',
          round = s.cur_rep.round,
          idx = s.cur_rep.idx,
          rep = s.cur_rep.id,
          keys = keys,
        })
      end
      s.flash_msg = 'Over par! Rep reset.'
      s.rep_keys = 0
      load_current_rep(s)
    end,
    keymaps_fn = function(buf)
      local kopts = { buffer = buf, silent = true, nowait = true }
      s.quit_handler = on_quit_match
      session.attach_quit_guard(buf, on_quit_match, { visual = true })

      -- Tab then 1/2/3 casts in Normal mode only (does nothing in Insert mode, never counted as keys)
      vim.keymap.set('n', '<Tab>', function()
        if s.too_small or s.screen ~= 'match' then return end
        -- A macro would cast the spell again each time it runs.
        if fn.reg_executing() ~= '' then return end
        if fn.reg_recording() ~= '' then
          s.flash_msg = 'End the recording with q before you cast a spell.'
          render(s)
          return
        end
        local energy = (s.you and s.you.energy) or 0
        if energy < 100 then
          s.spell_armed = false
          s.flash_msg = string.format('Need %d more energy to cast (%d/100).', 100 - energy, energy)
          render(s)
          return
        end
        s.spell_armed = not s.spell_armed
        s.flash_msg = nil
        render(s)
      end, kopts)
      for _, k in ipairs({ '1', '2', '3' }) do
        vim.keymap.set('n', k, function()
          if not s.spell_armed then return k end -- still a typed key, so a count such as 3j counts it
          vim.schedule(function() cast_spell_by_key(k) end)
          return '<Ignore>'
        end, vim.tbl_extend('force', kopts, { expr = true }))
      end
      -- Disable '?' in Hardcore mode
      if s.mode == 'hardcore' then
        vim.keymap.set('n', '?', function()
          s.flash_msg = 'Hints disabled in Hardcore mode.'
          render(s)
        end, kopts)
      end
    end,
  })
end

show_error = function(s, code, return_lobby)
  if s.closing then return end
  close_match_box(s)
  stop_helper(s)
  stop_managed_procs(s)
  s.is_practice = false
  s.lan_invite = nil
  s.screen = 'error'
  local update = UPDATE_MESSAGES[code] or {}
  s.error_msg = update[1] or ERROR_MESSAGES[code] or ERROR_MESSAGES.offline
  s.error_advice = update[2]
  s.error_can_lobby = (return_lobby ~= false)
  focus_ui_buf(s, function(ub, opts)
    vim.keymap.set('n', 'q', function() cleanup(s) end, opts)
    vim.keymap.set('n', 'Q', function() cleanup(s) end, opts)
    vim.keymap.set('n', '<CR>', function()
      if s.error_can_lobby then return_to_lobby(s) else cleanup(s) end
    end, opts)
    vim.keymap.set('n', 'l', function() return_to_lobby(s) end, opts)
    vim.keymap.set('n', '<Esc>', function() cleanup(s) end, opts)
  end)
  layout(s)
end

local start_practice_bot
local start_wifi_host
local show_bot_skill_picker

start_practice_bot = function(s, skill)
  if s.closing then return end
  local bin = link.find_bin(s.link_bin)
  if not bin then
    show_error(s, 'missing', true)
    return
  end
  close_match_box(s)
  stop_helper(s)
  stop_managed_procs(s)
  s.is_practice = true
  s.ready_sent = false
  s.practice_skill = skill
  s.lan_invite = nil
  s.screen = 'connecting'
  s.flash_msg = nil
  render(s)

  local srv_buf = ''
  local started = false
  local jid = fn.jobstart({ bin, 'serve', '--addr', '127.0.0.1:0', '--exit-on-stdin-eof' }, {
    stdout_buffered = false,
    stderr_buffered = false,
    on_stdout = function(_, data)
      if s.closing or started or type(data) ~= 'table' then return end
      for i = 1, #data do
        srv_buf = srv_buf .. data[i] .. '\n'
        local ws_url = srv_buf:match('listening:%s*(ws://127%.0%.0%.1:%d+/v1/duel)')
        if ws_url then
          started = true
          vim.schedule(function()
            if s.closing or not s.local_srv_jid then return end
            s.target = ws_url
            s.practice_url = ws_url
            s.pending_action = { kind = 'create', mode = 'normal' }
            start_connection(s)
          end)
          return
        end
      end
    end,
    on_exit = function()
      vim.schedule(function()
        if not s.closing and not started and s.local_srv_jid then
          s.local_srv_jid = nil
          show_error(s, 'srv_failed', true)
        end
      end)
    end,
  })
  if type(jid) ~= 'number' or jid <= 0 then
    show_error(s, 'srv_failed', true)
    return
  end
  s.local_srv_jid = jid
  pcall(function() s.local_srv_pid = fn.jobpid(jid) end)
end

start_wifi_host = function(s)
  if s.closing then return end
  local bin = link.find_bin(s.link_bin)
  if not bin then
    show_error(s, 'missing', true)
    return
  end
  close_match_box(s)
  stop_helper(s)
  stop_managed_procs(s)
  s.is_practice = false
  s.lan_invite = nil
  s.screen = 'connecting'
  s.flash_msg = nil
  render(s)

  local srv_buf = ''
  local err_buf = ''
  local started = false
  local jid = fn.jobstart({ bin, 'serve', '--lan', '--addr', 'auto:0', '--exit-on-stdin-eof' }, {
    stdout_buffered = false,
    stderr_buffered = false,
    on_stdout = function(_, data)
      if s.closing or started or type(data) ~= 'table' then return end
      for i = 1, #data do
        srv_buf = srv_buf .. data[i] .. '\n'
        local inv = srv_buf:match('invite:%s*(nq1%.%S+)')
        if inv and link.valid_invite(inv) then
          started = true
          vim.schedule(function()
            if s.closing or not s.local_srv_jid then return end
            s.lan_invite = inv
            s.target = inv
            s.pending_action = { kind = 'create', mode = 'normal' }
            start_connection(s)
          end)
          return
        end
      end
    end,
    on_stderr = function(_, data)
      if type(data) == 'table' then
        err_buf = err_buf .. table.concat(data, '\n')
      end
    end,
    on_exit = function()
      vim.schedule(function()
        if not s.closing and not started and s.local_srv_jid then
          s.local_srv_jid = nil
          if err_buf:lower():find('no private', 1, true) then
            show_error(s, 'no_lan', true)
          else
            show_error(s, 'srv_failed', true)
          end
        end
      end)
    end,
  })
  if type(jid) ~= 'number' or jid <= 0 then
    show_error(s, 'srv_failed', true)
    return
  end
  s.local_srv_jid = jid
  pcall(function() s.local_srv_pid = fn.jobpid(jid) end)
end

show_bot_skill_picker = function(s)
  if s.closing then return end
  if not link.find_bin(s.link_bin) then
    show_error(s, 'missing', true)
    return
  end
  s.screen = 'bot_skill'
  focus_ui_buf(s, function(ub, opts)
    for sk = 1, 5 do
      vim.keymap.set('n', tostring(sk), function()
        start_practice_bot(s, sk)
      end, opts)
    end
    vim.keymap.set('n', '<Esc>', function() return_to_lobby(s) end, opts)
    vim.keymap.set('n', 'q', function() return_to_lobby(s) end, opts)
    vim.keymap.set('n', 'l', function() return_to_lobby(s) end, opts)
  end)
  layout(s)
end

return_to_lobby = function(s)
  if s.closing then return end
  close_match_box(s)
  stop_helper(s)
  stop_managed_procs(s)
  -- Item 7: refresh record and cleared lessons from disk on every return to lobby.
  local fresh_st = store.load()
  s.duel_record = fresh_st.duel or { played = 0, wins = 0, losses = 0, draws = 0, best_combo = 0 }
  s.cleared = duel_lessons(fresh_st, s.deck)
  s.screen = 'lobby'
  s.is_practice = false
  s.lan_invite = nil
  s.code = nil
  s.players = { s.nick, '' }
  s.pending_joiner = nil
  s.peer_status = nil
  s.cur_rep = nil
  s.next_rep = nil
  s.result = nil
  s.flash_msg = nil
  s.link_status = 'idle'
  focus_ui_buf(s, function(ub, opts)
    vim.keymap.set('n', 'b', function()
      show_bot_skill_picker(s)
    end, opts)
    vim.keymap.set('n', 'w', function()
      start_wifi_host(s)
    end, opts)
    vim.keymap.set('n', '1', function()
      s.is_practice = false
      s.lan_invite = nil
      s.pending_action = { kind = 'create', mode = 'normal' }
      start_connection(s)
    end, opts)
    vim.keymap.set('n', '2', function()
      s.is_practice = false
      s.lan_invite = nil
      s.pending_action = { kind = 'create', mode = 'hardcore' }
      start_connection(s)
    end, opts)
    vim.keymap.set('n', 'j', function()
      local input = fn.input('Room code or LAN invite: ')
      clear_cmdline()
      if not input or input == '' then return end
      if link.valid_invite(input) then
        s.target = input
        local code = input:match('%.([A-Za-z2-9]+)$')
        s.pending_action = { kind = 'join', code = code }
        start_connection(s)
      else
        local norm = M.normalize_code(input)
        if not norm then
          s.flash_msg = 'Invalid room code (6 chars) or LAN invite.'
          render(s)
          return
        end
        s.pending_action = { kind = 'join', code = norm }
        start_connection(s)
      end
    end, opts)
    vim.keymap.set('n', 'n', function()
      local nn = fn.input('Nickname (1-16 A-Z, 0-9, space, - _): ')
      clear_cmdline()
      if M.valid_nickname(nn) then
        s.nick = nn
        if store.save_duel_nick then store.save_duel_nick(nn) end
        s.flash_msg = 'Nickname updated.'
      else
        s.flash_msg = 'Invalid nickname (use 1-16 letters, numbers, space, - or _).'
      end
      render(s)
    end, opts)
    vim.keymap.set('n', 'q', function() cleanup(s) end, opts)
    vim.keymap.set('n', 'Q', function() cleanup(s) end, opts)
    vim.keymap.set('n', '<Esc>', function() cleanup(s) end, opts)
  end)
  layout(s)
end

local function show_room_screen(s)
  close_match_box(s)
  s.screen = 'room'
  focus_ui_buf(s, function(ub, opts)
    vim.keymap.set('n', 'y', function()
      if s.pending_joiner and s.helper then
        s.helper.send({ t = 'accept', yes = true })
        s.pending_joiner = nil
        render(s)
      end
    end, opts)
    vim.keymap.set('n', 'n', function()
      if s.pending_joiner and s.helper then
        s.helper.send({ t = 'accept', yes = false })
        s.pending_joiner = nil
        render(s)
      end
    end, opts)
    local function do_ready()
      if s.players[1] ~= '' and s.players[2] ~= '' and not s.pending_joiner and s.helper then
        s.ready_sent = true
        s.helper.send({ t = 'ready' })
        render(s)
      end
    end
    vim.keymap.set('n', '<CR>', do_ready, opts)
    vim.keymap.set('n', '<Space>', do_ready, opts)
    vim.keymap.set('n', 'c', function()
      if s.lan_invite then
        local cmd = 'neoquest duel ' .. s.lan_invite
        if copy_to_clipboard(cmd) then
          s.flash_msg = 'Copied friend command to clipboard!'
        else
          s.flash_msg = 'Clipboard unavailable - select & copy the command above.'
        end
        render(s)
      end
    end, opts)
    vim.keymap.set('n', 'l', function()
      if s.helper then s.helper.send({ t = 'leave' }) end
      return_to_lobby(s)
    end, opts)
    vim.keymap.set('n', 'q', function()
      if s.helper then s.helper.send({ t = 'leave' }) end
      cleanup(s)
    end, opts)
    vim.keymap.set('n', 'Q', function()
      if s.helper then s.helper.send({ t = 'leave' }) end
      cleanup(s)
    end, opts)
  end)
  layout(s)
end

local function show_result_screen(s, msg)
  close_match_box(s)
  s.screen = 'result'
  s.rematch_sent = false
  s.result_opened_at = uv.hrtime() / 1e6
  local res_str = tostring(msg.result or 'draw')
  local reason_str = tostring(msg.reason or '')
  local match_id = sanitize_text(msg.match_id, 64)
  local stats = validate_lua_stats(msg.stats)
  local best_combo = tonumber(stats.best_combo) or 0

  local xp_gain = 0
  if not s.is_practice and store.save_duel and match_id ~= '' then
    local _, _, _, gained = store.save_duel({
      match_id = match_id,
      result = res_str,
      reason = reason_str,
      best_combo = best_combo,
    })
    xp_gain = gained or 0
  end

  s.result = {
    result = res_str,
    reason = reason_str,
    match_id = match_id,
    stats = stats,
    xp_gain = xp_gain,
    is_practice = s.is_practice == true,
  }

  local function result_ready()
    return ((uv.hrtime() / 1e6) - (s.result_opened_at or 0)) >= 700
  end

  focus_ui_buf(s, function(ub, opts)
    vim.keymap.set('n', 'r', function()
      if not result_ready() then return end
      if s.is_practice then
        start_practice_bot(s, s.practice_skill or 2)
        return
      end
      if s.helper and not s.rematch_sent then
        s.rematch_sent = true
        s.helper.send({ t = 'rematch' })
        render(s)
      end
    end, opts)
    vim.keymap.set('n', 'l', function()
      if not result_ready() then return end
      if s.helper then s.helper.send({ t = 'leave' }) end
      return_to_lobby(s)
    end, opts)
    vim.keymap.set('n', '<CR>', function()
      if not result_ready() then return end
      if s.helper then s.helper.send({ t = 'leave' }) end
      cleanup(s)
    end, opts)
    vim.keymap.set('n', 'q', function()
      if not result_ready() then return end
      if s.helper then s.helper.send({ t = 'leave' }) end
      cleanup(s)
    end, opts)
    vim.keymap.set('n', 'Q', function()
      if not result_ready() then return end
      if s.helper then s.helper.send({ t = 'leave' }) end
      cleanup(s)
    end, opts)
  end)
  layout(s)
end

local function handle_server_msg(s, msg)
  if s.closing or type(msg) ~= 'table' or type(msg.t) ~= 'string' then return end
  local t = msg.t

  if t == 'helper' then
    -- Our own helper, before it says anything else. One that is too old does not introduce itself.
    s.helper_build = type(msg.build) == 'string' and msg.build:match('^%d+%.%d+%.%d+$')
    if not s.helper_build or msg.v ~= PROTOCOL or msg.deck ~= s.deck_fingerprint then
      show_error(s, 'helper', false)
    end
  elseif t == 'welcome' then
    local v = tonumber(msg.v) or 0
    if v ~= PROTOCOL then
      show_error(s, v > PROTOCOL and 'outdated' or 'version', false)
      return
    end
    if s.pending_action and s.helper then
      local act = s.pending_action
      s.pending_action = nil
      if act.kind == 'create' then
        s.helper.send({ t = 'create', mode = act.mode })
      elseif act.kind == 'join' then
        s.helper.send({ t = 'join', code = act.code })
      end
    end
  elseif t == 'room' then
    s.code = sanitize_text(msg.code, 6)
    s.seat = tonumber(msg.you) or 0
    s.mode = (msg.mode == 'hardcore') and 'hardcore' or 'normal'
    s.lessons = type(msg.lessons) == 'table' and msg.lessons or starter_lessons()
    s.has_lockable = deck_has_lockable(s.lessons, s.deck)
    local p = type(msg.players) == 'table' and msg.players or {}
    local p1 = M.valid_nickname(p[1]) and p[1] or sanitize_text(p[1], 16)
    local p2 = M.valid_nickname(p[2]) and p[2] or sanitize_text(p[2], 16)
    s.players = { p1, p2 }
    s.pending_joiner = nil
    s.peer_status = nil
    -- Practice vs Bot: once our room is created, spawn the bot and auto-ready when both seated.
    if s.is_practice and s.code ~= '' and s.players[2] == '' and not s.bot_jid then
      local bin = link.find_bin(s.link_bin)
      if bin and s.practice_url then
        local sk = s.practice_skill or 2
        local bjid = fn.jobstart({ bin, 'bot', '--skill', tostring(sk), '--name', 'Bot_' .. sk }, {
          stdout_buffered = false,
          stderr_buffered = false,
        })
        if type(bjid) == 'number' and bjid > 0 then
          s.bot_jid = bjid
          pcall(fn.chansend, bjid, vim.json.encode({ url = s.practice_url, code = s.code }) .. '\n')
        end
      end
    elseif s.is_practice and s.players[1] ~= '' and s.players[2] ~= '' and not s.ready_sent and s.helper then
      s.ready_sent = true
      s.helper.send({ t = 'ready' })
    end
    if s.screen ~= 'match' and s.screen ~= 'result' and s.screen ~= 'countdown' then
      if not s.is_practice then s.ready_sent = false end
      show_room_screen(s)
    else
      render(s)
    end
  elseif t == 'peer' then
    local st = tostring(msg.status or '')
    if st == 'join_request' then
      local name = M.valid_nickname(msg.name) and msg.name or sanitize_text(msg.name, 16)
      if s.is_practice and s.helper then
        s.helper.send({ t = 'accept', yes = true })
      else
        s.pending_joiner = name
        s.peer_status = nil
      end
      render(s)
    elseif st == 'disconnected' then
      s.peer_status = 'disconnected'
      s.peer_grace_ms = tonumber(msg.grace_ms) or 15000
      sync_box_pause(s)
      render(s)
    elseif st == 'reconnected' then
      s.peer_status = nil
      s.peer_grace_ms = 0
      sync_box_pause(s)
      render(s)
    elseif st == 'left' then
      s.pending_joiner = nil
      s.peer_status = 'left'
      s.flash_msg = 'Opponent left the room.'
      render(s)
    end
  elseif t == 'countdown' then
    close_match_box(s)
    s.screen = 'countdown'
    s.round = tonumber(msg.round) or 1
    s.countdown_ms = tonumber(msg.ms) or 3000
    s.cur_rep = nil
    s.next_rep = nil
    s.you = { hp = MAX_HP, energy = 0, combo = 0, shields = s.mode == 'hardcore' and 0 or 3, round_wins = 0 }
    s.foe = { hp = MAX_HP, energy = 0, combo = 0, shields = s.mode == 'hardcore' and 0 or 3, round_wins = 0 }
    s.incoming = {}
    s.sudden_ms = 90000
    -- After a round the match box is gone, and the cursor would wait in the player's file.
    if not s.ui_win then focus_ui_buf(s) end
    render(s)
  elseif t == 'deal' then
    local rep_id = msg.rep
    if type(rep_id) ~= 'string' or not s.deck[rep_id] then
      show_error(s, 'unknown_rep')
      return
    end
    local item = {
      round = tonumber(msg.round) or 1,
      idx = tonumber(msg.idx) or 1,
      id = rep_id,
      curse = (msg.curse == 'FOG' or msg.curse == 'LOCK' or msg.curse == 'SURGE') and msg.curse or '',
      lock_key = type(msg.lock_key) == 'string' and sanitize_text(msg.lock_key, 8) or '',
      par = tonumber(msg.par) or s.deck[rep_id].par,
    }
    -- If a new round started, flush stale reps from the previous round
    if s.cur_rep and s.cur_rep.round ~= item.round then
      s.cur_rep = nil
      s.next_rep = nil
    end
    if s.screen ~= 'match' then
      s.screen = 'match'
      s.peer_status = nil
      ensure_match_box(s)
    end
    if not s.cur_rep then
      s.cur_rep = item
      load_current_rep(s)
    elseif not s.next_rep then
      s.next_rep = item
      render(s)
    else
      -- Replace look-ahead if server re-dealt
      s.next_rep = item
      render(s)
    end
  elseif t == 'state' then
    local seq = tonumber(msg.seq) or 0
    -- Ignore out-of-order state messages; last_state_seq is never reset on rematch.
    if seq <= s.last_state_seq then
      return
    end
    s.last_state_seq = seq
    local prev_hp = s.you and s.you.hp or MAX_HP
    local prev_foe_hp = s.foe and s.foe.hp or MAX_HP
    if type(msg.you) == 'table' then
      s.you = {
        hp = math.max(0, math.min(MAX_HP, tonumber(msg.you.hp) or 0)),
        energy = math.max(0, math.min(100, tonumber(msg.you.energy) or 0)),
        combo = math.max(0, tonumber(msg.you.combo) or 0),
        shields = math.max(0, tonumber(msg.you.shields) or 0),
        round_wins = math.max(0, tonumber(msg.you.round_wins) or 0),
      }
    end
    if type(msg.foe) == 'table' then
      s.foe = {
        hp = math.max(0, math.min(MAX_HP, tonumber(msg.foe.hp) or 0)),
        energy = math.max(0, math.min(100, tonumber(msg.foe.energy) or 0)),
        combo = math.max(0, tonumber(msg.foe.combo) or 0),
        shields = math.max(0, tonumber(msg.foe.shields) or 0),
        round_wins = math.max(0, tonumber(msg.foe.round_wins) or 0),
      }
    end
    s.round = tonumber(msg.round) or s.round
    s.incoming = type(msg.incoming) == 'table' and msg.incoming or {}
    s.sudden_ms = math.max(0, tonumber(msg.sudden_ms) or 0)
    if s.you.hp < prev_hp then
      flash_hit(s, string.format('HIT! -%d HP', prev_hp - s.you.hp), 'NeoQuestArcadeErr')
    elseif s.foe.hp < prev_foe_hp then
      flash_hit(s, string.format('STRIKE! Foe -%d HP', prev_foe_hp - s.foe.hp), 'NeoQuestArcadeCritBanner')
    else
      render(s)
    end
  elseif t == 'event' then
    local kind = tostring(msg.kind or '')
    local val = tonumber(msg.value) or 0
    if kind == 'cancel' and val > 0 then
      flash_hit(s, string.format('COUNTER! Cancelled %d dmg', val), 'NeoQuestArcadeGood')
    elseif kind == 'cast' then
      local c = sanitize_text(msg.curse, 8)
      if tonumber(msg.by) ~= s.seat then
        flash_hit(s, string.format('INCOMING SPELL: %s!', c), 'NeoQuestArcadePhaseBanner')
      else
        flash_hit(s, string.format('SPELL SENT: %s -> FOE!', c), 'NeoQuestArcadeGood')
      end
    end
  elseif t == 'round_end' then
    -- Exit insert/visual mode cleanly between rounds
    leave_insert_and_cmd()
    s.cur_rep = nil
    s.next_rep = nil
    flash_hit(s, string.format('ROUND %d: %s', tonumber(msg.round) or 1, string.upper(sanitize_text(msg.winner, 12))), 'NeoQuestArcadePhaseBanner')
  elseif t == 'match_end' then
    show_result_screen(s, msg)
  elseif t == 'error' then
    local code = sanitize_text(msg.code, 32)
    if code == 'rejected' or code == 'not_found' or code == 'room_full' then
      show_error(s, code, true)
    elseif code == 'version' and not s.helper_build then
      show_error(s, 'helper', false)
    elseif code == 'version' or code == 'outdated' or code == 'deck' or code == 'protocol_violation' or code == 'invalid_token' then
      show_error(s, code, false)
    else
      s.flash_msg = ERROR_MESSAGES[code] or ERROR_MESSAGES.offline
      render(s)
    end
  end
end

start_connection = function(s)
  if s.closing then return end
  if not s.target or s.target == '' then
    s.flash_msg = 'Public server not available yet. Run `neoquest serve` (local) or `neoquest serve --lan` (Wi-Fi).'
    render(s)
    return
  end
  stop_helper(s)
  s.screen = 'connecting'
  s.link_status = 'connecting'
  s.was_reconnecting = false
  s.helper_build = nil
  render(s)

  local h, err = link.start(s.target, {
    bin = s.link_bin,
    on_msg = function(msg)
      handle_server_msg(s, msg)
    end,
    on_status = function(status, rtt)
      if s.closing then return end
      s.link_status = status
      s.rtt_ms = rtt or 0
      if status == 'online' then
        if s.was_reconnecting then
          -- Protocol requirement: after reconnect, reload BOTH reps from server `deal`
          -- and unpause only when terminal size and opponent status allow play.
          s.was_reconnecting = false
          if s.screen == 'match' then
            s.cur_rep = nil
            s.next_rep = nil
            sync_box_pause(s)
          end
        else
          if s.helper then
            s.helper.send({
              t = 'hello',
              v = PROTOCOL,
              name = s.nick,
              cleared = hello_entries(s.cleared, s.helper_build or '0.0.0', s.deck_fingerprint),
            })
          end
        end
        render(s)
      elseif status == 'reconnecting' then
        s.was_reconnecting = true
        sync_box_pause(s)
        render(s)
      elseif status == 'missing' or status == 'crashed' or status == 'offline' or status == 'protocol_violation' or status == 'invalid_target' then
        show_error(s, status, true)
      end
    end,
  })
  if not h then
    show_error(s, err or 'missing', true)
    return
  end
  s.helper = h
end

render = function(s)
  if not s or s.closing or not s.bg_buf or not api.nvim_buf_is_valid(s.bg_buf) then return end
  local cols = vim.o.columns
  local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
  local ascii = s.ascii
  local tl, tr, bl, br = ascii and '+' or '╭', ascii and '+' or '╮', ascii and '+' or '╰', ascii and '+' or '╯'
  local hz, vt = ascii and '-' or '─', ascii and '|' or '│'
  local ml, mr = ascii and '+' or '├', ascii and '+' or '┤'
  local inner = math.max(1, cols - 2)

  local lines = {}
  local hls = {}
  s.clipped_count = 0

  local function set_row(r, content, hl)
    if r < 1 or r > rows then return end
    local clean = sanitize_text(content)
    if fn.strdisplaywidth(clean) > inner then
      s.clipped_count = s.clipped_count + 1
    end
    lines[r] = vt .. pad_right(clean, inner) .. vt
    if hl then
      hls[#hls + 1] = { r - 1, #vt, #lines[r] - #vt, hl }
    end
  end

  local function set_rule(r, lch, rch, label)
    if r < 1 or r > rows then return end
    if label and fn.strdisplaywidth(label) + 4 < inner then
      local fill = inner - fn.strdisplaywidth(label) - 2
      local left_n = math.floor(fill / 2)
      local right_n = fill - left_n
      lines[r] = lch .. string.rep(hz, left_n) .. ' ' .. label .. ' ' .. string.rep(hz, right_n) .. rch
    else
      lines[r] = lch .. string.rep(hz, inner) .. rch
    end
    hls[#hls + 1] = { r - 1, 0, #lines[r], 'NeoQuestArcadeBorder' }
  end

  for r = 1, rows do
    lines[r] = vt .. string.rep(' ', inner) .. vt
  end

  if s.too_small then
    set_rule(1, tl, tr, 'NEOQUEST DUEL')
    local mid = math.max(2, math.floor(rows / 2))
    set_row(mid - 1, string.format('  Terminal too small (%dx%d). Resize to at least 80x24.', cols, vim.o.lines), 'NeoQuestArcadeWarn')
    set_row(mid, '  Display paused — the match is still running!', 'NeoQuestArcadeErr')
    set_row(mid + 1, '  Widen your terminal to resume immediately.', 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.screen == 'lobby' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL :: LOBBY')
    local drec = s.duel_record or { played = 0, wins = 0, losses = 0, draws = 0, best_combo = 0 }
    set_row(3, string.format('  Player   : %s', s.nick), 'NeoQuestArcadeTitle')
    set_row(4, string.format('  Record   : %dW - %dL - %dD   (Best Combo x%d)', drec.wins or 0, drec.losses or 0, drec.draws or 0, drec.best_combo or 0), 'NeoQuestArcadeAccent')
    set_row(5, string.format('  Lessons  : %s', short_lessons(s.cleared or starter_lessons(), inner - 13)), 'NeoQuestArcadeDim')
    set_rule(7, ml, mr)
    set_row(9, '  [b] Practice vs Bot        (skill 1-5, no XP / no record)', 'NeoQuestArcadeGood')
    set_row(10, '  [w] Host on this Wi-Fi     (LAN TLS 1.3 room + friend invite)', 'NeoQuestArcadeKey')
    set_row(11, '  [j] Join by Room Code or LAN Invite', 'NeoQuestArcadeKey')
    set_row(12, '  [1] Create Normal   [2] Create Hardcore  (custom server)', 'NeoQuestArcadeDim')
    set_row(13, '  [n] Nickname        [q] Return Home', 'NeoQuestArcadeDim')
    if not s.target or s.target == '' then
      set_row(15, '  No public server yet: use [b] Bot or [w] Host on this Wi-Fi.', 'NeoQuestArcadeWarn')
      set_row(16, '  Or join a friend with [j] and paste their nq1 invite.', 'NeoQuestArcadeDim')
    end
    if s.flash_msg then
      set_row(rows - 2, '  ' .. s.flash_msg, 'NeoQuestArcadeWarn')
    end
    set_rule(rows, bl, br)
  elseif s.screen == 'bot_skill' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL :: PRACTICE VS BOT')
    set_row(4, '  PRACTICE MODE — No XP and no win/loss record.', 'NeoQuestArcadeWarn')
    set_row(6, '  Choose Bot Skill:', 'NeoQuestArcadeTitle')
    local starters = starter_lessons()
    set_row(8, '    [1] Beginner  (beatable right after Lesson ' .. starters[#starters] .. ')', 'NeoQuestArcadeGood')
    set_row(9, '    [2] Casual', 'NeoQuestArcadeKey')
    set_row(10, '    [3] Steady', 'NeoQuestArcadeKey')
    set_row(11, '    [4] Fast', 'NeoQuestArcadeKey')
    set_row(12, '    [5] Master', 'NeoQuestArcadeCrit')
    set_row(rows - 2, '  [1-5] Start Practice    [Esc / q] Back to Lobby', 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.screen == 'connecting' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL')
    set_row(math.floor(rows / 2), '  Connecting to Duel server...', 'NeoQuestArcadeTitle')
    set_row(rows - 2, '  [q] Cancel', 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.screen == 'room' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL :: ROOM')
    set_row(3, '  ROOM CODE :  ' .. space_code(s.code or ''), 'NeoQuestArcadeCrit')
    set_row(4, string.format('  Mode      :  %s', string.upper(s.mode or 'normal')), 'NeoQuestArcadeTitle')
    set_row(5, string.format('  Lessons   :  %s', short_lessons(s.lessons or {}, inner - 15)), 'NeoQuestArcadeTitle')
    set_row(6, string.format('  Host      :  %s', s.players[1] ~= '' and s.players[1] or '(waiting)'), 'NeoQuestArcadeGood')
    set_row(7, string.format('  Challenger:  %s', s.players[2] ~= '' and s.players[2] or '(waiting for friend...)'), 'NeoQuestArcadeAccent')
    if s.lan_invite then
      set_row(9, '  Friend command ([c] Copy):', 'NeoQuestArcadeGood')
      local full_cmd = 'neoquest duel ' .. s.lan_invite
      local chunks = wrap_chunks(full_cmd, math.max(20, inner - 4))
      for ci, ch in ipairs(chunks) do
        set_row(9 + ci, '    ' .. ch, 'NeoQuestArcadeKey')
      end
      local next_r = 10 + #chunks + 1
      if s.pending_joiner then
        set_row(next_r, string.format('  JOIN REQUEST from "%s"!  [y] Accept  [n] Decline', s.pending_joiner), 'NeoQuestArcadeCritBanner')
      elseif s.players[1] ~= '' and s.players[2] ~= '' then
        set_row(next_r, s.ready_sent and '  You are READY! Waiting for opponent...' or '  Both seated! Press [Enter] or [Space] when READY.', 'NeoQuestArcadeKey')
      elseif s.flash_msg then
        set_row(next_r, '  ' .. s.flash_msg, 'NeoQuestArcadeWarn')
      else
        set_row(next_r, '  Waiting for friend to join on this Wi-Fi...', 'NeoQuestArcadeDim')
      end
    elseif s.pending_joiner then
      set_row(10, string.format('  JOIN REQUEST from "%s"!', s.pending_joiner), 'NeoQuestArcadeCritBanner')
      set_row(11, '  [y] Accept challenger    [n] Decline', 'NeoQuestArcadeKey')
    elseif s.peer_status == 'left' then
      set_row(10, '  Opponent left the room.', 'NeoQuestArcadeWarn')
      set_row(11, '  [l] Back to Lobby    [q] Return Home', 'NeoQuestArcadeKey')
    elseif s.players[1] ~= '' and s.players[2] ~= '' then
      if s.ready_sent then
        set_row(10, '  You are READY! Waiting for opponent...', 'NeoQuestArcadeGood')
      else
        set_row(10, '  Both players seated! Press [Enter] or [Space] when READY.', 'NeoQuestArcadeKey')
      end
    else
      set_row(10, '  Share the room code with your friend to begin.', 'NeoQuestArcadeDim')
    end
    set_row(rows - 2, s.lan_invite and '  [c] Copy invite    [l] Lobby    [q] Leave' or '  [l] Lobby    [q] Leave', 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.screen == 'countdown' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL :: GET READY')
    local mid = math.max(3, math.floor(rows / 2))
    set_row(mid - 1, string.format('  ROUND %d — %s vs %s', s.round or 1, s.players[1] or '', s.players[2] or ''), 'NeoQuestArcadeTitle')
    set_row(mid + 1, '  STARTING SOON... HANDS ON h j k l !', 'NeoQuestArcadeCritBanner')
    set_rule(rows, bl, br)
  elseif s.screen == 'match' then
    local mode_tag
    if s.is_practice then
      mode_tag = string.format('PRACTICE VS BOT (NO XP)')
    elseif s.mode == 'hardcore' then
      mode_tag = string.format('HARDCORE R%d (%d-%d)', s.round or 1, s.you.round_wins or 0, s.foe.round_wins or 0)
    else
      mode_tag = 'ROUND 1'
    end
    local sd_tag
    if (s.sudden_ms or 0) <= 0 then
      sd_tag = 'SUDDEN DEATH!'
    else
      local sec = math.ceil(s.sudden_ms / 1000)
      sd_tag = string.format('SD IN %d:%02d', math.floor(sec / 60), sec % 60)
    end
    set_rule(1, tl, tr, mode_tag .. ' - ' .. sd_tag)

    local my_name = (s.seat == 0) and (s.players[1] or s.nick) or (s.players[2] or s.nick)
    local foe_name = (s.seat == 0) and (s.players[2] or 'Foe') or (s.players[1] or 'Foe')
    local e_icon = ascii and 'E' or '⚡'
    local you_bar = bar_str(s.you.hp, MAX_HP, 16, ascii)
    local foe_bar = bar_str(s.foe.hp, MAX_HP, 16, ascii)

    local you_line = string.format(' YOU %-10s HP %s %3d x%-2d %s%3d/100 %s',
      clip_width(my_name, 10), you_bar, s.you.hp, s.you.combo, e_icon, s.you.energy,
      s.mode == 'normal' and shield_str(s.you.shields, 3, ascii) or '')
    local foe_line = string.format(' FOE %-10s HP %s %3d x%-2d %s%3d/100',
      clip_width(foe_name, 10), foe_bar, s.foe.hp, s.foe.combo, e_icon, s.foe.energy)
    set_row(2, you_line, s.you.hp <= 25 and 'NeoQuestArcadeCrit' or 'NeoQuestArcadeGood')
    set_row(3, foe_line, 'NeoQuestArcadeErr')

    -- Row 4: Incoming warning / hit banner / peer pause
    if s.link_status == 'reconnecting' then
      set_row(4, '  RECONNECTING... hold tight (up to 15s)', 'NeoQuestArcadeWarn')
    elseif s.peer_status == 'disconnected' then
      set_row(4, string.format('  PAUSED: Opponent disconnected (grace %ds)', math.ceil((s.peer_grace_ms or 15000) / 1000)), 'NeoQuestArcadeWarn')
    elseif s.fx_text then
      set_row(4, '  ' .. s.fx_text, s.fx_hl or 'NeoQuestArcadeCritBanner')
    elseif #s.incoming > 0 then
      local first = s.incoming[1]
      local dmg = tonumber(first.damage) or 0
      local in_s = (tonumber(first.in_ms) or 0) / 1000
      local arrow = ascii and '>>' or '▶▶'
      set_row(4, string.format('  INCOMING %s %d dmg in %.1fs  (Combo x3+ cancels!)', arrow, dmg, in_s), 'NeoQuestArcadeWarn')
    else
      local rep_info = ''
      if s.cur_rep then
        local par = s.cur_rep.par or 1
        rep_info = string.format('  Rep #%d   Keys: %d / Par %d', s.cur_rep.idx or 1, s.rep_keys or 0, par)
        if s.cur_rep.curse ~= '' then
          rep_info = rep_info .. '   CURSE: ' .. s.cur_rep.curse
          if s.cur_rep.curse == 'LOCK' and s.cur_rep.lock_key ~= '' then
            rep_info = rep_info .. ' [' .. s.cur_rep.lock_key .. ']'
          end
        end
      end
      set_row(4, rep_info, (s.cur_rep and s.cur_rep.curse ~= '') and 'NeoQuestArcadePhaseBanner' or 'NeoQuestArcadeTitle')
    end
    set_rule(5, ml, mr)

    -- Wanted line for edit reps
    local local_rep = s.cur_rep and s.deck[s.cur_rep.id] or nil
    if local_rep and local_rep.goal and local_rep.goal.lines then
      for i, text in ipairs(s.wanted_rows or {}) do
        set_row(rows - 4 - #s.wanted_rows + i, text, 'NeoQuestArcadeGood')
      end
    end

    set_rule(rows - 3, ml, mr)
    -- Coach / flash line (hidden under FOG or Hardcore)
    local spells = available_spells(s)
    local mlabel, mode_kind = editbox.mode_display()
    local is_fog = s.cur_rep ~= nil and s.cur_rep.curse == 'FOG'
    -- Without the coach, the task is the only thing that says what to look for.
    local task = local_rep and local_rep.task and 'Goal: ' .. local_rep.task .. '.'
    local coach_line = ''
    local coach_hl = 'NeoQuestArcadeGood'
    if s.flash_msg then
      coach_line = '  ' .. s.flash_msg
      coach_hl = 'NeoQuestArcadeWarn'
    elseif s.spell_armed then
      local parts = {}
      for _, sp in ipairs(spells) do
        parts[#parts + 1] = string.format('%s %s(%s)', sp.key, sp.kind, sp.desc)
      end
      coach_line = '  CAST: ' .. table.concat(parts, ' ') .. ' [Esc]'
      coach_hl = 'NeoQuestArcadePhaseBanner'
    elseif s.mode == 'normal' and local_rep and not is_fog then
      coach_line = '  Coach: ' .. (s.box and editbox.recovery_hint(local_rep, s.box.buf, s.box.win, mode_kind, true, s.rep_keys)
        or local_rep.coach or '')
    elseif task then
      coach_line = (is_fog and '  FOG! ' or '  ') .. task
      coach_hl = 'NeoQuestArcadeTitle'
    elseif is_fog then
      coach_line = '  FOG active: hints hidden!'
      coach_hl = 'NeoQuestArcadeDim'
    end
    set_row(rows - 2, coach_line, coach_hl)
    if s.box and not s.too_small then
      -- FOG hides the line number, but not the direction: nobody can aim at what they cannot see.
      local hint_rep = is_fog and local_rep and { goal = local_rep.goal, task = task or '' } or local_rep
      local title = ' Duel Arena ' .. editbox.offscreen_hint(hint_rep, s.box.buf, s.box.win)
      if s.title_shown ~= title then
        s.title_shown = title
        s.box.set_win_config({ title = title, title_pos = 'center' })
      end
    end

    local short_spells = {}
    for _, sp in ipairs(spells) do
      short_spells[#short_spells + 1] = sp.key .. ' ' .. sp.kind
    end
    local spell_hint = (s.you.energy >= 100)
      and ('[Tab] CAST READY (' .. table.concat(short_spells, ' ') .. ')')
      or '[Tab] Spell (100 E)'
    set_row(rows - 1, string.format('  [%s]  %s   [Q] Forfeit', mlabel, spell_hint),
      (s.you.energy >= 100) and 'NeoQuestArcadeCrit' or 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.screen == 'result' then
    local r = s.result or {}
    set_rule(1, tl, tr, r.is_practice and 'NEOQUEST DUEL :: PRACTICE RESULT' or 'NEOQUEST DUEL :: RESULT')
    local banner = 'DRAW'
    local bhl = 'NeoQuestArcadeWarn'
    if r.result == 'win' then
      banner = 'VICTORY!'
      bhl = 'NeoQuestArcadeGood'
    elseif r.result == 'loss' then
      banner = 'DEFEAT'
      bhl = 'NeoQuestArcadeErr'
    elseif r.result == 'void' then
      banner = 'MATCH VOID (NO XP)'
      bhl = 'NeoQuestArcadeDim'
    end
    local st = r.stats or {}
    local rs = type(st.round_scores) == 'table' and st.round_scores or {}
    local show_rounds = (s.mode == 'hardcore' and #rs > 0)
    local mid = math.max(3, math.floor(rows / 2) - 5)
    set_row(mid, '    ' .. banner .. (r.reason ~= '' and ('  (' .. r.reason .. ')') or ''), bhl)
    set_row(mid + 2, string.format('    Damage dealt : %d   (Foe: %d)', tonumber(st.your_damage) or 0, tonumber(st.foe_damage) or 0), 'NeoQuestArcadeTitle')
    set_row(mid + 3, string.format('    Cancelled    : %d   (Foe: %d)', tonumber(st.your_cancelled) or 0, tonumber(st.foe_cancelled) or 0), 'NeoQuestArcadeGood')
    set_row(mid + 4, string.format('    Crits        : %d   Best Combo: x%d', tonumber(st.your_crits) or 0, tonumber(st.best_combo) or 0), 'NeoQuestArcadeAccent')
    set_row(mid + 5, r.is_practice
      and string.format('    Keystrokes   : %d   Practice (No XP / No Record)', tonumber(st.your_keys) or 0)
      or string.format('    Keystrokes   : %d   XP earned: +%d XP', tonumber(st.your_keys) or 0, r.xp_gain or 0), 'NeoQuestArcadeCrit')
    local next_row = mid + 6
    if show_rounds then
      local rparts = {}
      for _, item in ipairs(rs) do
        local tag = (item.result == 'win') and 'W' or ((item.result == 'loss') and 'L' or 'D')
        rparts[#rparts + 1] = string.format('R%d %d-%d(%s)', item.round, item.your_damage, item.foe_damage, tag)
      end
      set_row(next_row, '    Rounds       : ' .. table.concat(rparts, '  '), 'NeoQuestArcadeTitle')
      next_row = next_row + 1
    end
    if s.peer_status == 'left' then
      set_row(next_row + 1, '    Opponent left the room.', 'NeoQuestArcadeWarn')
      set_row(next_row + 2, '    [l] Lobby    [Enter / q] Return Home', 'NeoQuestArcadeKey')
    elseif s.rematch_sent then
      set_row(next_row + 1, '    Rematch requested — waiting for opponent...', 'NeoQuestArcadeGood')
      set_row(next_row + 2, '    [l] Lobby    [q] Return Home', 'NeoQuestArcadeDim')
    else
      set_row(next_row + 1, '    [r] Rematch    [l] Lobby    [Enter / q] Return Home', 'NeoQuestArcadeKey')
    end
    set_rule(rows, bl, br)
  elseif s.screen == 'error' then
    set_rule(1, tl, tr, 'NEOQUEST DUEL')
    local mid = math.max(3, math.floor(rows / 2) - 1)
    set_row(mid, '  ' .. (s.error_msg or 'Connection error.'), 'NeoQuestArcadeErr')
    if s.error_advice then set_row(mid + 1, '  ' .. s.error_advice, 'NeoQuestArcadeWarn') end
    local keys_row = mid + (s.error_advice and 3 or 2)
    if s.error_can_lobby then
      set_row(keys_row, '  [Enter / l] Back to Lobby    [q] Return Home', 'NeoQuestArcadeKey')
    else
      set_row(keys_row, '  [Enter / q] Return Home', 'NeoQuestArcadeKey')
    end
    set_rule(rows, bl, br)
  end

  vim.bo[s.bg_buf].modifiable = true
  api.nvim_buf_set_lines(s.bg_buf, 0, -1, false, lines)
  vim.bo[s.bg_buf].modifiable = false
  api.nvim_buf_clear_namespace(s.bg_buf, BG_NS, 0, -1)
  for r, line in ipairs(lines) do
    if vim.startswith(line, vt) then
      hls[#hls + 1] = { r - 1, 0, #vt, 'NeoQuestArcadeBorder' }
      hls[#hls + 1] = { r - 1, #line - #vt, #line, 'NeoQuestArcadeBorder' }
    end
  end
  for _, h in ipairs(hls) do
    pcall(api.nvim_buf_add_highlight, s.bg_buf, BG_NS, h[4], h[1], h[2], h[3])
  end
end

layout = function(s)
  if not s or s.closing then return end
  local cols = vim.o.columns
  local total_lines = vim.o.lines
  local rows = math.max(1, total_lines - vim.o.cmdheight)
  local was_small = s.too_small
  s.too_small = (cols < 80 or total_lines < 24)

  if s.bg_win and api.nvim_win_is_valid(s.bg_win) then
    api.nvim_win_set_config(s.bg_win, {
      relative = 'editor',
      row = 0,
      col = 0,
      width = cols,
      height = rows,
    })
  end

  if s.box then
    if s.too_small then
      sync_box_pause(s)
      s.box.set_win_config({
        relative = 'editor',
        row = math.max(1, rows - 2),
        col = math.max(1, cols - 2),
        width = 1,
        height = 1,
        border = 'none',
      })
    else
      sync_box_pause(s)
      local local_rep = s.cur_rep and s.deck[s.cur_rep.id] or nil
      local avail_h = math.max(4, rows - 12)
      local max_h = math.min(avail_h, editbox.MAX_LINES)
      local want_h = local_rep and math.min(max_h, math.max(4, #local_rep.lines)) or 6
      s.wanted_rows = {}
      if local_rep and local_rep.goal and local_rep.goal.lines then
        local room = rows - 11 -- for the buffer, its lower border and the goal
        s.wanted_rows = editbox.wanted_rows(local_rep, room - 5)
        want_h = math.min(math.max(want_h, math.min(max_h, #local_rep.goal.lines)), room - 1 - #s.wanted_rows)
      end
      local edit_w = math.min(cols - 6, 72)
      local edit_col = math.max(2, math.floor((cols - edit_w) / 2))
      local edit_row = 6
      s.box.set_win_config({
        relative = 'editor',
        row = edit_row,
        col = edit_col,
        width = edit_w,
        height = want_h,
        border = s.ascii and 'single' or 'rounded',
        title = ' Duel Arena ',
        title_pos = 'center',
      })
      -- Neovim goes back to half the window whenever the height changes.
      vim.wo[s.box.win].scroll = editbox.SCROLL_LINES
      s.title_shown = nil
    end
  end

  render(s)
end

-- Opens the NeoQuest Duel UI.
-- opts: { code?, invite?, url?, nick?, ascii?, colour?, link_bin?, on_exit?, no_standalone_quit? }
function M.open(opts)
  opts = opts or {}
  if not session.can_open() then
    return false
  end
  if active then
    cleanup(active)
  end

  local st = store.load()
  local gfx_mode, colour = canvas.mode(st.settings)
  if opts.ascii ~= nil then gfx_mode = opts.ascii and 'ascii' or gfx_mode end
  if opts.colour ~= nil then colour = opts.colour end

  local nick = opts.nick or st.duel_nick
  if not M.valid_nickname(nick) then
    if opts.prompt_nick ~= false and #api.nvim_list_uis() > 0 then
      local entered = fn.input('Choose a Duel nickname (1-16 A-Z, 0-9, space, - _): ')
      clear_cmdline()
      if M.valid_nickname(entered) then
        nick = entered
        if store.save_duel_nick then store.save_duel_nick(nick) end
      end
    end
    if not M.valid_nickname(nick) then
      nick = 'Player'
    end
  end

  local target = opts.invite or opts.url or vim.env.NEOQUEST_DUEL_SERVER or ''
  local auto_join_code = nil
  if opts.invite and link.valid_invite(opts.invite) then
    auto_join_code = opts.invite:match('%.([A-Za-z2-9]+)$')
  elseif opts.code then
    if link.valid_invite(opts.code) then
      target = opts.code
      auto_join_code = opts.code:match('%.([A-Za-z2-9]+)$')
    else
      auto_join_code = M.normalize_code(opts.code)
    end
  end

  local on_exit = opts.on_exit
  if not on_exit and vim.g.neoquest_standalone and not opts.no_standalone_quit then
    on_exit = function() require('neoquest.arcade.home').open({ instant = true }) end
  end

  local loaded_deck, deck_err, deck_fingerprint = M.load_deck(opts.deck_path)

  local s = {
    deck = loaded_deck or {},
    deck_err = deck_err,
    deck_fingerprint = deck_fingerprint or '',
    nick = nick,
    cleared = duel_lessons(st, loaded_deck or {}),
    duel_record = st.duel or { played = 0, wins = 0, losses = 0, draws = 0, best_combo = 0 },
    target = target,
    link_bin = opts.link_bin,
    ascii = (gfx_mode == 'ascii'),
    colour = colour,
    motion = st.settings.motion ~= false,
    on_exit = on_exit,
    no_standalone_quit = opts.no_standalone_quit == true,
    orig_win = api.nvim_get_current_win(),
    orig_buf = api.nvim_get_current_buf(),
    screen = 'lobby',
    mode = 'normal',
    lessons = starter_lessons(),
    players = { nick, '' },
    seat = 0,
    round = 1,
    you = { hp = MAX_HP, energy = 0, combo = 0, shields = 3, round_wins = 0 },
    foe = { hp = MAX_HP, energy = 0, combo = 0, shields = 3, round_wins = 0 },
    incoming = {},
    sudden_ms = 90000,
    rep_keys = 0,
    last_state_seq = 0,
    cast_seq = 0,
    too_small = false,
    closing = false,
  }

  session.enter()
  local ok_init, init_err = pcall(function()
    setup_highlights(colour)
    local bg_buf = api.nvim_create_buf(false, true)
    vim.bo[bg_buf].buftype = 'nofile'
    vim.bo[bg_buf].bufhidden = 'wipe'
    vim.bo[bg_buf].swapfile = false
    vim.bo[bg_buf].modifiable = false
    s.bg_buf = bg_buf

    local cols = vim.o.columns
    local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
    s.bg_win = api.nvim_open_win(bg_buf, false, {
      relative = 'editor',
      row = 0,
      col = 0,
      width = cols,
      height = rows,
      style = 'minimal',
      focusable = false,
      zindex = 40,
    })
    session.plain_window(s.bg_win)
    vim.wo[s.bg_win].wrap = false
    vim.wo[s.bg_win].cursorline = false
    vim.wo[s.bg_win].winhighlight = 'NormalFloat:Normal'

    s.augroup = api.nvim_create_augroup('NeoQuestDuel', { clear = true })
    api.nvim_create_autocmd('VimResized', {
      group = s.augroup,
      callback = function()
        if not s.closing then layout(s) end
      end,
    })
    api.nvim_create_autocmd('VimLeavePre', {
      group = s.augroup,
      callback = function()
        stop_helper(s)
        stop_managed_procs(s)
      end,
    })

    active = s
    if s.deck_err then
      show_error(s, s.deck_err, false)
    elseif auto_join_code and target ~= '' then
      s.pending_action = { kind = 'join', code = auto_join_code }
      start_connection(s)
    else
      return_to_lobby(s)
    end
  end)

  if not ok_init then
    cleanup(s)
    error(init_err)
  end
  return true
end

function M.close()
  if active then
    cleanup(active)
  end
end

function M.is_open()
  return active ~= nil and not active.closing
end

function M.debug_bg_lines()
  if not active or not active.bg_buf or not api.nvim_buf_is_valid(active.bg_buf) then return {} end
  return api.nvim_buf_get_lines(active.bg_buf, 0, -1, false)
end

function M.debug_ui_win_config()
  if not active or not active.ui_win or not api.nvim_win_is_valid(active.ui_win) then return nil end
  local cfg = api.nvim_win_get_config(active.ui_win)
  if type(cfg.row) == 'table' then cfg.row = cfg.row[false] or cfg.row[1] end
  if type(cfg.col) == 'table' then cfg.col = cfg.col[false] or cfg.col[1] end
  return cfg
end

function M.debug_state()
  if not active then return nil end
  return {
    screen = active.screen,
    code = active.code,
    hp = active.you and active.you.hp or 0,
    foe_hp = active.foe and active.foe.hp or 0,
    energy = active.you and active.you.energy or 0,
    combo = active.you and active.you.combo or 0,
    rep_keys = active.rep_keys,
    cur_rep_id = active.cur_rep and active.cur_rep.id or nil,
    next_rep_id = active.next_rep and active.next_rep.id or nil,
    too_small = active.too_small,
    box_paused = active.box and active.box.paused == true or false,
    clipped_count = active.clipped_count or 0,
    confirm_forfeit = active.confirm_forfeit == true,
    last_state_seq = active.last_state_seq,
    cast_seq = active.cast_seq,
    error_msg = active.error_msg,
    is_practice = active.is_practice == true,
    lan_invite = active.lan_invite,
    local_srv_pid = active.local_srv_pid,
  }
end

return M
