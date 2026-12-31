local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local store = require('neoquest.arcade.store')
local drills = require('neoquest.arcade.drills')
local canvas = require('neoquest.arcade.canvas')
local arena = require('neoquest.arcade.arena')
local session = require('neoquest.arcade.session')

local NS = api.nvim_create_namespace('neoquest_arcade_home')
local TIME_GOAL_SECONDS = 600
local GRAPHICS_CYCLE = { 'auto', 'full', '256', 'ascii' }

-- Keys that still work while the map asks whether to unlock every chapter
local UNLOCK_KEYS = { y = true, n = true, c = true, q = true, ['<Esc>'] = true, Q = true, ['<C-c>'] = true }

local active = nil

local function stop_timer(t)
  if t then
    pcall(function() t:stop() end)
    pcall(function() t:close() end)
  end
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

local function setup_highlights(colour)
  canvas.setup_highlights(colour)
  if colour == false then
    local mono = {
      NeoQuestHomeBorder      = {},
      NeoQuestHomeTitle       = { bold = true },
      NeoQuestHomeStat        = { bold = true },
      NeoQuestHomeDim         = {},
      NeoQuestHomeWarn        = { bold = true, underline = true },
      NeoQuestHomeContinueSel = { bold = true, reverse = true },
      NeoQuestHomeContinue    = { bold = true, underline = true },
      NeoQuestHomeItemSel     = { bold = true, reverse = true },
      NeoQuestHomeItem        = {},
      NeoQuestHomeLocked      = {},
      NeoQuestHomeGood        = { bold = true },
    }
    for k, v in pairs(mono) do api.nvim_set_hl(0, k, v) end
    return
  end

  local defs = {
    NeoQuestHomeBorder      = { fg = '#5c6a72', ctermfg = 244 },
    NeoQuestHomeTitle       = { fg = '#7aa2f7', ctermfg = 111, bold = true },
    NeoQuestHomeStat        = { fg = '#e0af68', ctermfg = 179, bold = true },
    NeoQuestHomeDim         = { fg = '#6b7394', ctermfg = 242 },
    NeoQuestHomeWarn        = { fg = '#f7768e', ctermfg = 204, bold = true },
    NeoQuestHomeContinueSel = { fg = '#1a1b26', bg = '#9ece6a', ctermfg = 16, ctermbg = 149, bold = true },
    NeoQuestHomeContinue    = { fg = '#9ece6a', bg = '#233223', ctermfg = 149, ctermbg = 22, bold = true },
    NeoQuestHomeItemSel     = { fg = '#c0caf5', bg = '#283457', ctermfg = 255, ctermbg = 24, bold = true },
    NeoQuestHomeItem        = { fg = '#c0caf5', ctermfg = 252 },
    NeoQuestHomeLocked      = { fg = '#565f89', ctermfg = 240 },
    NeoQuestHomeGood        = { fg = '#9ece6a', ctermfg = 149, bold = true },
  }
  for k, v in pairs(defs) do api.nvim_set_hl(0, k, v) end
end

function M.continue_target(st)
  for _, chapter in ipairs(drills.chapters) do
    for _, ls in ipairs(chapter.lessons) do
      local rec = st.lessons and st.lessons[ls.id]
      if not rec or (rec.clears or 0) < 1 then
        return {
          kind = 'lesson',
          id = ls.id,
          label = ls.id .. ' ' .. ls.name,
        }
      end
    end

    local b = st.bosses and st.bosses[chapter.boss.id]
    if not b or (b.wins or 0) < 1 then
      return {
        kind = 'boss',
        id = chapter.boss.id,
        label = 'Boss: ' .. chapter.boss.name,
      }
    end
  end

  local ws, wp = store.weak_spot(st)
  if ws then
    return {
      kind = 'weak',
      id = 'skill:' .. ws,
      skill = ws,
      pct = wp,
      record_lesson = drills.skill_lesson(ws),
      label = string.format('Weak Spot: %s (%d%%)', ws, wp),
    }
  end

  local last_boss = drills.chapters[#drills.chapters].boss
  return {
    kind = 'boss',
    id = last_boss.id,
    label = 'Rematch: ' .. last_boss.name,
  }
end

-- The chapter Continue is in, or the last one when everything is done.
local function current_chapter(st)
  local target = M.continue_target(st)
  for i, chapter in ipairs(drills.chapters) do
    if chapter.boss.id == target.id then return i end
    for _, ls in ipairs(chapter.lessons) do
      if ls.id == target.id then return i end
    end
  end
  return #drills.chapters
end

local function all_open(st)
  for _, chapter in ipairs(drills.chapters) do
    for _, ls in ipairs(chapter.lessons) do
      if not store.unlocked(st, ls.id) then return false end
    end
    if not store.unlocked(st, chapter.boss.id) then return false end
  end
  return true
end

-- Lessons cleared, whether the boss is beaten, and the best times of all lessons added up.
-- There is no total until every lesson is cleared.
local function chapter_progress(st, chapter)
  local cleared, best_ms = 0, 0
  for _, ls in ipairs(chapter.lessons) do
    local rec = st.lessons[ls.id]
    if rec and rec.clears > 0 then
      cleared = cleared + 1
      best_ms = best_ms + (rec.best_ms or 0)
    end
  end
  local boss = st.bosses[chapter.boss.id]
  return {
    cleared = cleared,
    beaten = boss ~= nil and boss.wins > 0,
    best_s = cleared == #chapter.lessons and best_ms > 0 and best_ms / 1000 or nil,
  }
end

-- What the player has to do first, for a lesson or boss that is still locked.
local function lock_reason(chapter_idx, entry_idx)
  if entry_idx > #drills.chapters[chapter_idx].lessons then
    return string.format('clear all %d lessons', #drills.chapters[chapter_idx].lessons)
  elseif entry_idx == 1 and chapter_idx > 1 then
    return 'beat ' .. drills.chapters[chapter_idx - 1].boss.name
  end
  return 'clear previous'
end

-- The short form, for a list that has little room left next to its keys
local function short_lock_reason(chapter_idx, entry_idx, width)
  local before = drills.chapters[chapter_idx - 1]
  if entry_idx > #drills.chapters[chapter_idx].lessons then
    return string.format('LOCKED (clear all %d)', #drills.chapters[chapter_idx].lessons)
  end
  local text = 'LOCKED (' .. lock_reason(chapter_idx, entry_idx) .. ')'
  if fn.strdisplaywidth(text) > width and before then return 'LOCKED (beat boss ' .. before.id .. ')' end
  return text
end

local function compute_metrics(st, lesson_idx)
  local ls = drills.lessons[lesson_idx] or drills.lessons[1]
  local rec = st.lessons and st.lessons[ls.id] or nil
  local total_s = store.total_seconds(st)
  local time_pct = math.min(100, math.floor((total_s / TIME_GOAL_SECONDS) * 100 + 0.5))

  local best_s, fast_pct = nil, 0
  local fewest_k, keys_pct = nil, 0
  local time_series, key_series = {}, {}
  local avg_s, avg_k = nil, nil
  local last_round = nil

  if rec and rec.clears and rec.clears > 0 then
    if rec.best_ms and rec.best_ms > 0 then
      best_s = rec.best_ms / 1000
      fast_pct = math.min(100, math.floor((ls.goal_seconds / best_s) * 100 + 0.5))
    end
    if rec.fewest_keys and rec.fewest_keys > 0 then
      fewest_k = rec.fewest_keys
      keys_pct = math.min(100, math.floor((ls.goal_keys / fewest_k) * 100 + 0.5))
    end
    avg_s = (rec.sum_ms / rec.clears) / 1000
    avg_k = rec.sum_keys / rec.clears

    local rounds = rec.rounds or {}
    if #rounds > 0 then
      last_round = rounds[#rounds]
    end
    local start_i = math.max(1, #rounds - 19)
    for i = start_i, #rounds do
      time_series[#time_series + 1] = rounds[i].ms / 1000
      key_series[#key_series + 1] = rounds[i].keys
    end
  end

  return {
    lesson = ls,
    total_s = total_s,
    time_pct = time_pct,
    best_s = best_s,
    fast_pct = fast_pct,
    fewest_k = fewest_k,
    keys_pct = keys_pct,
    avg_s = avg_s,
    avg_k = avg_k,
    alone = rec and (rec.alone or 0) or 0,
    helped = rec and (rec.helped or 0) or 0,
    last_round = last_round,
    time_series = time_series,
    key_series = key_series,
  }
end

local function slice_series(vals, frac)
  if #vals == 0 or frac >= 1 then return vals end
  local count = math.max(1, math.floor(#vals * frac + 0.5))
  local out = {}
  for i = 1, count do out[i] = vals[i] end
  return out
end

local function fmt_time(sec)
  if not sec then return '--' end
  if sec >= 60 then
    return string.format('%dm%02ds', math.floor(sec / 60), math.floor(sec % 60))
  end
  return string.format('%.1fs', sec)
end

local function close_home(s, launch_cb)
  if not s or s.closing then return end
  s.closing = true
  active = nil
  session.clear_quit_handler(s.quit_handler)

  stop_timer(s.anim_timer)
  s.anim_timer = nil

  if s.augroup then
    pcall(api.nvim_del_augroup_by_id, s.augroup)
    s.augroup = nil
  end

  session.focus(nil)
  if s.win and api.nvim_win_is_valid(s.win) then
    pcall(api.nvim_win_close, s.win, true)
  end
  if s.buf and api.nvim_buf_is_valid(s.buf) then
    pcall(api.nvim_buf_delete, s.buf, { force = true })
  end
  s.win = nil
  s.buf = nil

  if s.orig_win and api.nvim_win_is_valid(s.orig_win) then
    pcall(api.nvim_set_current_win, s.orig_win)
    if s.orig_buf and api.nvim_buf_is_valid(s.orig_buf) and api.nvim_win_get_buf(s.orig_win) ~= s.orig_buf then
      pcall(api.nvim_win_set_buf, s.orig_win, s.orig_buf)
    end
  end

  if launch_cb then
    session.stop_recording()
    launch_cb()
    session.leave()
  else
    session.leave()
    if vim.g.neoquest_standalone and not s.no_standalone_quit then
      vim.cmd('qa!')
    end
  end
end

local function render(s)
  if not s or s.closing or not s.buf or not api.nvim_buf_is_valid(s.buf) then return end
  local cols = vim.o.columns
  local total_lines = vim.o.lines
  local rows = math.max(1, total_lines - vim.o.cmdheight)
  local mode, colour = canvas.mode(s.state.settings)
  s.mode = mode
  s.colour = colour
  setup_highlights(colour)

  local ascii = (mode == 'ascii')
  local tl, tr, bl, br = ascii and '+' or '╭', ascii and '+' or '╮', ascii and '+' or '╰', ascii and '+' or '╯'
  local hz, vt = ascii and '-' or '─', ascii and '|' or '│'
  local ml, mr = ascii and '+' or '├', ascii and '+' or '┤'
  local arrow = ascii and '>' or '▶'

  if s.win and api.nvim_win_is_valid(s.win) then
    api.nvim_win_set_config(s.win, {
      relative = 'editor',
      row = 0,
      col = 0,
      width = cols,
      height = rows,
    })
  end

  local lines = {}
  local hls = {}

  local box_w = math.min(cols, 132)
  local left_pad = string.rep(' ', math.max(0, math.floor((cols - box_w) / 2)))
  local inner = math.max(1, box_w - 2)

  local function push_line(content, hl, extra_spans)
    local r = #lines
    local full = left_pad .. vt .. pad_right(content, inner) .. vt
    lines[r + 1] = full
    local base_byte = #left_pad + #vt
    hls[#hls + 1] = { r, #left_pad, #left_pad + #vt, 'NeoQuestHomeBorder' }
    hls[#hls + 1] = { r, #full - #vt, #full, 'NeoQuestHomeBorder' }
    if hl then
      hls[#hls + 1] = { r, base_byte, #full - #vt, hl }
    end
    if extra_spans then
      for _, sp in ipairs(extra_spans) do
        hls[#hls + 1] = { r, base_byte + sp.start_col, base_byte + sp.end_col, sp.hl }
      end
    end
  end

  local function push_rule(lch, rch, label)
    local r = #lines
    local body
    if label and fn.strdisplaywidth(label) + 4 < inner then
      local fill = inner - fn.strdisplaywidth(label) - 2
      local ln = math.floor(fill / 2)
      local rn = fill - ln
      body = lch .. string.rep(hz, ln) .. ' ' .. label .. ' ' .. string.rep(hz, rn) .. rch
    else
      body = lch .. string.rep(hz, inner) .. rch
    end
    lines[r + 1] = left_pad .. body
    hls[#hls + 1] = { r, #left_pad, #left_pad + #body, 'NeoQuestHomeBorder' }
  end

  -- Too-small guard
  if cols < 80 or total_lines < 24 then
    push_rule(tl, tr, 'NEOQUEST')
    while #lines < math.max(1, math.floor(rows / 2) - 2) do
      push_line('', nil)
    end
    push_line('  Terminal too small (' .. cols .. 'x' .. total_lines .. ').', 'NeoQuestHomeWarn')
    push_line('  Please resize to at least 80x24.', 'NeoQuestHomeTitle')
    push_line('  Press Q to quit.', 'NeoQuestHomeDim')
    while #lines < rows - 1 do
      push_line('', nil)
    end
    if #lines < rows then push_rule(bl, br) end
    vim.bo[s.buf].modifiable = true
    api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
    vim.bo[s.buf].modifiable = false
    api.nvim_buf_clear_namespace(s.buf, NS, 0, -1)
    for _, h in ipairs(hls) do
      pcall(api.nvim_buf_add_highlight, s.buf, NS, h[4], h[1], h[2], h[3])
    end
    return
  end

  local st = s.state
  local lv = store.level(st.xp)
  local streak = store.current_streak(st)
  local compact = (cols < 100 or rows < 28)

  local solo_mark = ascii and '*' or '★'

  if s.view == 'map' then
    push_rule(tl, tr, 'NEOQUEST ARCADE :: CHAPTER MAP')
    push_line(string.format('  Lv %d  |  %d XP  |  Streak %dd   (Select a chapter)', lv, st.xp, streak), 'NeoQuestHomeStat')
    push_rule(ml, mr)

    -- 77 columns, so it fits inside the border at 80
    local function map_row(mark, id, name, lessons, boss, state, best)
      return ' ' .. mark .. ' ' .. pad_right(id, 4) .. pad_right(name, 18) .. pad_right(lessons, 9)
        .. pad_right(boss, 18) .. pad_right(state, 13) .. pad_right(best, 12)
    end
    push_line(map_row(' ', '#', 'Chapter', 'Lessons', 'Boss', '', 'Best time'), 'NeoQuestHomeDim')
    for i, chapter in ipairs(drills.chapters) do
      local sel = (s.chapter_idx == i)
      local p = chapter_progress(st, chapter)
      local open = store.unlocked(st, chapter.lessons[1].id)
      push_line(map_row(sel and arrow or ' ', tostring(chapter.id), chapter.name,
        string.format('%d/%d', p.cleared, #chapter.lessons), chapter.boss.name,
        p.beaten and 'beaten' or 'not beaten', (open or p.best_s) and fmt_time(p.best_s) or 'locked'),
        sel and 'NeoQuestHomeItemSel' or (not open and 'NeoQuestHomeLocked')
          or (p.beaten and 'NeoQuestHomeGood') or 'NeoQuestHomeItem')
    end
    push_line('', nil)

    local can_unlock = not all_open(st)
    if s.confirm_unlock then
      push_line('  Unlock every chapter?', 'NeoQuestHomeWarn')
      push_line('  All lessons and bosses open at once, and this cannot be undone.', 'NeoQuestHomeItem')
      push_line('  You get no XP, clears or wins. Continue still starts at the first', 'NeoQuestHomeItem')
      push_line('  lesson you have not cleared.', 'NeoQuestHomeItem')
    elseif s.flash_msg then
      push_line('  ' .. s.flash_msg, 'NeoQuestHomeWarn')
    else
      if not store.unlocked(st, drills.chapters[s.chapter_idx].lessons[1].id) then
        push_line('  Beat ' .. drills.chapters[s.chapter_idx - 1].boss.name .. ' to open this chapter.', 'NeoQuestHomeItem')
      end
      if can_unlock then
        push_line('  Already know Vim? Press u to unlock every chapter.', 'NeoQuestHomeDim')
      end
    end

    while #lines < rows - 3 do push_line('', nil) end
    push_rule(ml, mr)
    push_line(s.confirm_unlock and '  [y] Unlock every chapter   [n / Esc] Cancel   [Q] Quit'
      or '  [j/k] Move   [Enter] Lessons   ' .. (can_unlock and '[u] Unlock all   ' or '')
        .. '[c / Esc] Back   [Q] Quit', 'NeoQuestHomeDim')
    push_rule(bl, br)
  elseif s.view == 'chapters' then
    local chapter = drills.chapters[s.chapter_idx]
    push_rule(tl, tr, 'NEOQUEST ARCADE :: CHAPTER ' .. chapter.id)
    push_line(string.format('  Lv %d  |  %d XP  |  Streak %dd   (Select a lesson or Boss)', lv, st.xp, streak), 'NeoQuestHomeStat')
    push_rule(ml, mr)
    push_line('', nil)

    -- Columns as wide as this chapter needs. The long form takes 66 columns besides the keys.
    local keys_w, name_w = 10, 16
    for _, ls in ipairs(chapter.lessons) do
      keys_w = math.max(keys_w, fn.strdisplaywidth(table.concat(ls.skills, ' ')))
    end
    local short = keys_w + 66 > inner
    if short then
      name_w = fn.strdisplaywidth(chapter.boss.name)
      for _, ls in ipairs(chapter.lessons) do name_w = math.max(name_w, fn.strdisplaywidth(ls.name)) end
    end
    local gap = short and ' ' or '  '
    local margin = short and '' or '  '
    local tail_w = inner - (3 + #margin + 6 + name_w + #gap + keys_w + 2 + #gap)
    local function columns(name, keys)
      return pad_right(name, math.max(name_w, fn.strdisplaywidth(name))) .. gap .. '[' .. pad_right(keys, keys_w) .. ']' .. gap
    end

    local entries = {}
    for i, ls in ipairs(chapter.lessons) do
      local rec = st.lessons[ls.id]
      local unl = store.unlocked(st, ls.id)
      local head = string.format('%s%s %s ', margin, ls.id, rec and rec.solo and solo_mark or ' ')
        .. columns(ls.name, table.concat(ls.skills, ' '))
      local tail
      if short then
        tail = not unl and short_lock_reason(s.chapter_idx, i, tail_w)
          or rec and rec.best_ms and string.format('%dx  %s / %d keys', rec.clears or 0, fmt_time(rec.best_ms / 1000), rec.fewest_keys or 0)
          or 'Not cleared yet'
      elseif not unl then
        tail = 'LOCKED (' .. lock_reason(s.chapter_idx, i) .. ')'
      else
        tail = string.format('Clears: %-2d  %s', rec and rec.clears or 0, rec and rec.best_ms
          and string.format('Best %s / %d keys', fmt_time(rec.best_ms / 1000), rec.fewest_keys or 0) or 'Not cleared yet')
      end
      entries[#entries + 1] = {
        id = ls.id,
        unlocked = unl,
        text = head .. tail,
      }
    end
    local boss_unl = store.unlocked(st, chapter.boss.id)
    local boss_rec = st.bosses[chapter.boss.id]
    local boss_info = boss_rec and boss_rec.wins > 0
      and string.format('Wins: %d  Best Shield: %d/3', boss_rec.wins, boss_rec.best_shield)
      or (boss_unl and 'READY TO FIGHT!' or 'LOCKED (' .. lock_reason(s.chapter_idx, #chapter.lessons + 1) .. ')')
    if short and not boss_unl then
      boss_info = short_lock_reason(s.chapter_idx, #chapter.lessons + 1, tail_w)
    elseif short and boss_rec and boss_rec.wins > 0 then
      boss_info = string.format('Wins: %d  Shield: %d/3', boss_rec.wins, boss_rec.best_shield)
    end
    entries[#entries + 1] = {
      id = chapter.boss.id,
      unlocked = boss_unl,
      text = margin .. 'BOSS  ' .. columns(chapter.boss.name, 'All Ch.' .. chapter.id) .. boss_info,
    }

    for i, e in ipairs(entries) do
      local sel = (s.chap_cursor == i)
      local prefix = sel and (' ' .. arrow .. ' ') or '   '
      local hl = sel and 'NeoQuestHomeItemSel' or (e.unlocked and 'NeoQuestHomeItem' or 'NeoQuestHomeLocked')
      push_line(prefix .. e.text, hl)
    end

    push_line('', nil)
    push_line('  ' .. solo_mark .. ' = solved without help'
      .. (short and '   3x = cleared 3 times, then your best' or ''), 'NeoQuestHomeDim')
    if s.flash_msg then
      push_line('  ' .. s.flash_msg, 'NeoQuestHomeWarn')
    end

    while #lines < rows - 3 do push_line('', nil) end
    push_rule(ml, mr)
    push_line(#drills.chapters > 1
      and '  [j/k] Move   [h/l] Chapter   [Enter] Play   [c / Esc] Back   [Q] Quit'
      or  '  [j/k] Move   [Enter] Play   [c / Esc] Back to Map   [Q] Quit', 'NeoQuestHomeDim')
    push_rule(bl, br)
  else
    -- Main Dashboard
    local metrics = compute_metrics(st, s.lesson_idx)
    local cont = M.continue_target(st)
    local ws, wp = store.weak_spot(st)
    local anim = s.anim_t or 1.0

    push_rule(tl, tr, 'NEOQUEST ARCADE')
    local header = string.format('  Lv %-2d  %d XP  Streak %dd   |  < %s %s >   [%s%s]%s',
      lv, st.xp, streak, metrics.lesson.id, metrics.lesson.name, mode,
      st.settings.motion and '' or '/static',
      store.pending_count() > 0 and ' [NOT SAVED]' or '')
    push_line(header, 'NeoQuestHomeStat')

    local warn_line = nil
    local meta = s.save_meta or {}
    if store.pending_count() > 0 then
      warn_line = '  NOT SAVED: ' .. store.pending_summary() .. ' -- [s] retry save'
    elseif meta.old_err == 'corrupt' or s.save_err == 'corrupt' then
      warn_line = '  WARNING: Old save file is corrupt (kept). Journal still works!'
    elseif meta.old_err == 'newer' or s.save_err == 'newer' then
      warn_line = '  WARNING: Old save file is from a newer version (not overwritten).'
    elseif (meta.bad_lines or 0) > 0 then
      warn_line = string.format('  WARNING: Skipped %d unreadable journal line(s) (bytes kept).', meta.bad_lines)
    end
    if warn_line then
      push_line(warn_line, 'NeoQuestHomeWarn')
    elseif not compact then
      push_rule(ml, mr)
    end

    -- Continue button (strongest emphasis)
    local cont_sel = (s.cursor == 1)
    local cont_line = string.format('  %s CONTINUE: %s  [Enter]', cont_sel and arrow or ' ', cont.label)
    push_line(cont_line, cont_sel and 'NeoQuestHomeContinueSel' or 'NeoQuestHomeContinue')

    if not compact then
      push_rule(ml, mr)
    end

    -- Dynamic height allocation: use the full terminal height (no empty void below Weak Spot!)
    -- Fixed rows: top(1) + header(1) + [warn/div] + continue(1) + [div] + ring_hdr(1) + hist_div(1)
    --           + chart_hdr(1) + div(1) + weak(1) + chapters(1) + div(1) + footer(1) + bot(1)
    local has_warn = (warn_line ~= nil)
    local has_flash = (s.flash_msg ~= nil and s.flash_msg ~= '')
    local fixed_rows = (compact and 12 or 14) + (has_warn and 1 or 0) + (has_flash and 1 or 0)
    local avail_h = math.max(9, rows - fixed_rows)
    local ring_rows, chart_rows
    if compact then
      ring_rows = math.max(5, math.min(6, math.floor(avail_h / 2)))
      chart_rows = math.max(4, avail_h - ring_rows)
    else
      ring_rows = math.max(7, math.min(13, math.floor(avail_h * 0.48)))
      chart_rows = math.max(6, avail_h - ring_rows)
    end

    -- Three Rings section (value and goal centered INSIDE each solid ring!)
    local gap = compact and ' ' or '  '
    local col_w = math.floor((inner - 4 - (#gap * 2 - 2)) / 3)
    local ring_cols = ascii and math.min(col_w, compact and 22 or 26)
      or math.min(col_w, math.max(18, ring_rows * 2 + 6))
    local ring_pad_l = math.floor((col_w - ring_cols) / 2)
    local ring_pad_r = col_w - ring_cols - ring_pad_l

    local function center_hdr(txt, w)
      if fn.strdisplaywidth(txt) >= w then return clip_width(txt, w) end
      local l = math.floor((w - fn.strdisplaywidth(txt)) / 2)
      return string.rep(' ', l) .. txt .. string.rep(' ', w - fn.strdisplaywidth(txt) - l)
    end

    -- Small rings only have room for the value, so the title carries the percent and goal.
    local function ring_title(name, pct, goal)
      if compact and not ascii then
        return center_hdr(string.format('%s %d%% of %s', name, pct, goal), col_w)
      end
      return center_hdr(string.format('%s (%s)', name, goal), col_w)
    end
    local t_title = ring_title('TIME', metrics.time_pct, TIME_GOAL_SECONDS .. 's')
    local f_title = ring_title('FASTEST', metrics.fast_pct, metrics.lesson.goal_seconds .. 's')
    local k_title = ring_title('FEWEST', metrics.keys_pct, metrics.lesson.goal_keys .. ' keys')
    push_line('  ' .. t_title .. gap .. f_title .. gap .. k_title, 'NeoQuestHomeTitle')

    local t_center = {
      string.format('%d%%', metrics.time_pct),
      metrics.total_s > 0 and fmt_time(metrics.total_s) or '0s',
      '/' .. TIME_GOAL_SECONDS .. 's',
    }
    local f_center = {
      string.format('%d%%', metrics.fast_pct),
      metrics.best_s and fmt_time(metrics.best_s) or '--',
      '/' .. metrics.lesson.goal_seconds .. 's',
    }
    local k_center = {
      string.format('%d%%', metrics.keys_pct),
      metrics.fewest_k and (metrics.fewest_k .. ' keys') or '--',
      '/' .. metrics.lesson.goal_keys .. ' keys',
    }

    local r_time = canvas.ring(metrics.time_pct * anim, ring_cols, ring_rows, canvas.STOPS.blue, mode, t_center)
    local r_fast = canvas.ring(metrics.fast_pct * anim, ring_cols, ring_rows, canvas.STOPS.magenta, mode, f_center)
    local r_keys = canvas.ring(metrics.keys_pct * anim, ring_cols, ring_rows, canvas.STOPS.orange, mode, k_center)

    local pad_l_str = string.rep(' ', ring_pad_l)
    local pad_r_str = string.rep(' ', ring_pad_r)

    for rr = 1, ring_rows do
      local p1 = '  ' .. pad_l_str
      local s1 = r_time.lines[rr]
      local m1 = pad_r_str .. gap .. pad_l_str
      local s2 = r_fast.lines[rr]
      local m2 = pad_r_str .. gap .. pad_l_str
      local s3 = r_keys.lines[rr]
      local m3 = pad_r_str

      local row_str = p1 .. s1 .. m1 .. s2 .. m2 .. s3 .. m3
      local row_spans = {}

      local off1 = #p1
      for _, sp in ipairs(r_time.spans) do
        if sp.row == rr - 1 then
          row_spans[#row_spans + 1] = { start_col = off1 + sp.start_col, end_col = off1 + sp.end_col, hl = sp.hl }
        end
      end
      local off2 = off1 + #s1 + #m1
      for _, sp in ipairs(r_fast.spans) do
        if sp.row == rr - 1 then
          row_spans[#row_spans + 1] = { start_col = off2 + sp.start_col, end_col = off2 + sp.end_col, hl = sp.hl }
        end
      end
      local off3 = off2 + #s2 + #m2
      for _, sp in ipairs(r_keys.spans) do
        if sp.row == rr - 1 then
          row_spans[#row_spans + 1] = { start_col = off3 + sp.start_col, end_col = off3 + sp.end_col, hl = sp.hl }
        end
      end

      push_line(row_str, 'NeoQuestHomeItem', row_spans)
    end

    local hist_label = 'HISTORY (last 20)'
    if (metrics.alone or 0) > 0 or (metrics.helped or 0) > 0 then
      hist_label = compact
        and string.format('HISTORY · Alone %d · Help %d', metrics.alone, metrics.helped)
        or  string.format('HISTORY (last 20) · Alone: %d · Help: %d', metrics.alone, metrics.helped)
    end
    push_rule(ml, mr, hist_label)

    -- History section: with < 2 records, show the last result (or empty prompt) instead of an empty chart
    if #metrics.time_series < 2 then
      local total_hist_rows = chart_rows + 1
      local mid_r = math.max(1, math.floor(total_hist_rows / 2))
      local lr = metrics.last_round
      for cr = 1, total_hist_rows do
        if cr == mid_r then
          if lr then
            local msg = string.format('Last round: %.1fs · %d keys · %d/10 crits',
              (lr.ms or 0) / 1000, lr.keys or 0, lr.crits or 0)
            push_line(center_hdr(msg, inner), 'NeoQuestHomeGood')
          else
            push_line(center_hdr('Play round 1 to light up', inner), 'NeoQuestHomeDim')
          end
        elseif cr == mid_r + 1 then
          if lr then
            local msg = string.format('Play 1 more round of %s to unlock trend charts.', metrics.lesson.id)
            push_line(center_hdr(msg, inner), 'NeoQuestHomeDim')
          else
            push_line(center_hdr('Press [Enter] to start your first round!', inner), 'NeoQuestHomeTitle')
          end
        else
          push_line('', nil)
        end
      end
    else
      -- Two bold green interpolated charts with baseline and min/max labels
      local chart_gap = '   '
      local chart_w = math.max(16, math.floor((inner - 4 - #chart_gap) / 2))
      local c1_title = pad_right(
        metrics.avg_s and string.format('Round Time  (avg: %.1fs)', metrics.avg_s) or 'Round Time  (no rounds yet)',
        chart_w)
      local c2_title = pad_right(
        metrics.avg_k and string.format('Keystrokes  (avg: %.1f)', metrics.avg_k) or 'Keystrokes  (no rounds yet)',
        chart_w)
      push_line('  ' .. c1_title .. chart_gap .. c2_title, 'NeoQuestHomeGood')

      local c_time = canvas.line(slice_series(metrics.time_series, anim), chart_w, chart_rows, canvas.STOPS.green, mode, { unit = 's' })
      local c_keys = canvas.line(slice_series(metrics.key_series, anim), chart_w, chart_rows, canvas.STOPS.green, mode, { unit = '' })

      for cr = 1, chart_rows do
        local p1 = '  '
        local s1 = c_time.lines[cr]
        local s2 = c_keys.lines[cr]
        local row_str = p1 .. s1 .. chart_gap .. s2
        local row_spans = {}
        local off1 = #p1
        for _, sp in ipairs(c_time.spans) do
          if sp.row == cr - 1 then
            row_spans[#row_spans + 1] = { start_col = off1 + sp.start_col, end_col = off1 + sp.end_col, hl = sp.hl }
          end
        end
        local off2 = off1 + #s1 + #chart_gap
        for _, sp in ipairs(c_keys.spans) do
          if sp.row == cr - 1 then
            row_spans[#row_spans + 1] = { start_col = off2 + sp.start_col, end_col = off2 + sp.end_col, hl = sp.hl }
          end
        end
        push_line(row_str, 'NeoQuestHomeDim', row_spans)
      end
    end

    push_rule(ml, mr)

    -- Weak Spot row (selectable item 2)
    local ws_sel = (s.cursor == 2)
    local dash = ascii and '-' or '—'
    local ws_text
    if ws then
      ws_text = string.format('  %s Weak Spot: "%s" (%d%%) %s drill 10 reps (Lesson %s)',
        ws_sel and arrow or ' ', ws, wp, dash, drills.skill_lesson(ws))
    else
      ws_text = string.format('  %s Weak Spot: All sharp! Next up: %s',
        ws_sel and arrow or ' ', cont.label)
    end
    push_line(ws_text, ws_sel and 'NeoQuestHomeItemSel' or 'NeoQuestHomeItem')

    -- Chapters row (selectable item 3)
    local ch_sel = (s.cursor == 3)
    local chapter = drills.chapters[s.chapter_idx]
    local cleared_n = chapter_progress(st, chapter).cleared
    local boss_rec = st.bosses[chapter.boss.id]
    push_line(string.format('  %s Chapter %d Lessons (%d/%d cleared, Boss wins: %d)  [c] Map',
      ch_sel and arrow or ' ', chapter.id, cleared_n, #chapter.lessons, boss_rec and boss_rec.wins or 0),
      ch_sel and 'NeoQuestHomeItemSel' or 'NeoQuestHomeItem')

    if s.flash_msg and #lines < rows - 3 then
      push_line('  ' .. s.flash_msg, 'NeoQuestHomeWarn')
    end

    while #lines < rows - 3 do push_line('', nil) end
    if #lines < rows - 2 then push_rule(ml, mr) end
    local footer = compact
      and '  [j/k]Nav [h/l]Lesson [Enter]Play [c]Map [d]Duel [g]Gfx [m]Anim [q] Quit'
      or  '  [j/k] Select  [Enter] Play  [h/l] Lesson  [c] Map  [d] Duel  [g] Gfx  [m] Motion  [q] Quit'
    push_line(footer, 'NeoQuestHomeDim')
    push_rule(bl, br)
  end

  vim.bo[s.buf].modifiable = true
  api.nvim_buf_set_lines(s.buf, 0, -1, false, lines)
  vim.bo[s.buf].modifiable = false
  api.nvim_buf_clear_namespace(s.buf, NS, 0, -1)
  for _, h in ipairs(hls) do
    pcall(api.nvim_buf_add_highlight, s.buf, NS, h[4], h[1], h[2], h[3])
  end
end

local function finish_anim(s)
  if s.anim_timer then
    stop_timer(s.anim_timer)
    s.anim_timer = nil
    s.anim_t = 1.0
    render(s)
  end
end

local function launch_arena(s, id, extra_opts)
  local no_quit = s.no_standalone_quit
  -- A lesson picked from a chapter's list comes back to that chapter, which may not be Continue's.
  local chapter_idx = s.view == 'chapters' and s.chapter_idx or nil
  close_home(s, function()
    local opts = vim.tbl_extend('force', {
      no_standalone_quit = no_quit,
      on_exit = function()
        M.open({ no_standalone_quit = no_quit, chapter_idx = chapter_idx })
      end,
    }, extra_opts or {})
    arena.play(id, opts)
  end)
end

function M.open(opts)
  opts = opts or {}
  if not session.can_open() then
    return false
  end
  if active then
    close_home(active, function() end)
  end

  if store.pending_count() > 0 then
    store.flush_pending()
  end
  if store.pending_count() == 0 then
    session.arm_discard(false)
  end
  local st, save_err, save_meta = store.load()
  session.enter()
  local warn_msg = nil
  if opts.warn_discard and store.pending_count() > 0 then
    session.arm_discard(true)
    warn_msg = 'UNSAVED: ' .. store.pending_summary() .. ' will be lost! [s] retry or leave again to discard.'
  end
  local s = {
    state = st,
    save_err = save_err,
    save_meta = save_meta,
    orig_win = api.nvim_get_current_win(),
    orig_buf = api.nvim_get_current_buf(),
    no_standalone_quit = opts.no_standalone_quit == true,
    view = 'main',
    cursor = 1,
    chapter_idx = opts.chapter_idx or current_chapter(st),
    chap_cursor = 1,
    lesson_idx = 1,
    flash_msg = warn_msg,
    closing = false,
    anim_t = (opts.instant or not st.settings.motion) and 1.0 or 0.15,
  }

  -- Default inspected lesson to the highest lesson with recorded rounds (or the first)
  s.lesson_idx = 1
  for i = #drills.lessons, 1, -1 do
    local rec = st.lessons[drills.lessons[i].id]
    if rec and rec.clears and rec.clears > 0 then
      s.lesson_idx = i
      break
    end
  end

  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = false
  s.buf = buf

  local cols = vim.o.columns
  local rows = math.max(1, vim.o.lines - vim.o.cmdheight)
  s.win = api.nvim_open_win(buf, true, {
    relative = 'editor',
    row = 0,
    col = 0,
    width = cols,
    height = rows,
    style = 'minimal',
    zindex = 45,
  })
  session.focus(s.win)
  session.clear_maps(buf)
  vim.wo[s.win].wrap = false
  vim.wo[s.win].cursorline = false
  vim.wo[s.win].winhighlight = 'NormalFloat:Normal'

  s.augroup = api.nvim_create_augroup('NeoQuestArcadeHome', { clear = true })
  api.nvim_create_autocmd('VimResized', {
    group = s.augroup,
    callback = function()
      if not s.closing then render(s) end
    end,
  })
  api.nvim_create_autocmd('WinClosed', {
    group = s.augroup,
    callback = function(ev)
      if not s.closing and tostring(s.win) == tostring(ev.match) then
        if store.pending_count() > 0 then
          local _, ok = store.flush_pending()
          if ok then
            session.arm_discard(false)
            close_home(s, nil)
            return
          end
          if not session.is_discard_armed() then
            session.arm_discard(true)
            local no_quit = s.no_standalone_quit
            close_home(s, function() end)
            vim.schedule(function()
              M.open({ instant = true, warn_discard = true, no_standalone_quit = no_quit })
            end)
            return
          end
          session.arm_discard(false)
          store.clear_pending()
        end
        close_home(s, nil)
      end
    end,
  })

  local function map(lhs, fn_cb, keep_confirm)
    vim.keymap.set('n', lhs, function()
      if s.closing then return end
      finish_anim(s)
      -- While the unlock question is open, only its own keys and quitting do anything.
      if s.confirm_unlock and not UNLOCK_KEYS[lhs] then return end
      if not keep_confirm then
        session.arm_discard(false)
      end
      s.flash_msg = nil
      fn_cb()
    end, { buffer = buf, silent = true, nowait = true })
  end

  local function move_cursor(delta)
    if s.view == 'chapters' then
      local max_n = #drills.chapters[s.chapter_idx].lessons + 1
      s.chap_cursor = ((s.chap_cursor - 1 + delta) % max_n) + 1
    elseif s.view == 'map' then
      s.chapter_idx = ((s.chapter_idx - 1 + delta) % #drills.chapters) + 1
    else
      s.cursor = ((s.cursor - 1 + delta) % 3) + 1
    end
    render(s)
  end

  map('j', function() move_cursor(1) end)
  map('<Down>', function() move_cursor(1) end)
  map('k', function() move_cursor(-1) end)
  map('<Up>', function() move_cursor(-1) end)

  -- Left and right change the lesson on the dashboard and the chapter in the chapter list.
  local function move_side(delta)
    if s.view == 'main' then
      s.lesson_idx = ((s.lesson_idx - 1 + delta) % #drills.lessons) + 1
    elseif s.view == 'chapters' and #drills.chapters > 1 then
      s.chapter_idx = ((s.chapter_idx - 1 + delta) % #drills.chapters) + 1
      s.chap_cursor = 1
    end
    render(s)
  end

  map('h', function() move_side(-1) end)
  map('<Left>', function() move_side(-1) end)
  map('l', function() move_side(1) end)
  map('<Right>', function() move_side(1) end)

  -- One step back: the unlock question, then the lessons, then the map.
  local function go_back()
    if s.confirm_unlock then
      s.confirm_unlock = false
    else
      s.view = (s.view == 'chapters') and 'map' or 'main'
    end
    render(s)
  end

  map('c', function()
    if s.view == 'main' then
      s.view = 'map'
      render(s)
    else
      go_back()
    end
  end)

  map('u', function()
    if s.view ~= 'map' then return end
    if all_open(s.state) then
      s.flash_msg = 'Every chapter is unlocked.'
    else
      s.confirm_unlock = true
    end
    render(s)
  end)

  map('n', function()
    if s.confirm_unlock then go_back() end
  end)

  map('y', function()
    if not s.confirm_unlock then return end
    s.confirm_unlock = false
    local st2, ok = store.save_unlock_all()
    s.state = st2
    s.flash_msg = ok and 'Every chapter is unlocked. Pick one and press Enter.'
      or 'Every chapter is unlocked, but not saved: press s to retry.'
    render(s)
  end)

  map('d', function()
    local no_quit = s.no_standalone_quit
    close_home(s, function()
      require('neoquest.arcade.duel').open({
        no_standalone_quit = no_quit,
        on_exit = function()
          M.open({ instant = true, no_standalone_quit = no_quit })
        end,
      })
    end)
  end)

  map('g', function()
    local cur = s.state.settings.graphics or 'auto'
    local next_g = 'auto'
    for i, v in ipairs(GRAPHICS_CYCLE) do
      if v == cur then
        next_g = GRAPHICS_CYCLE[(i % #GRAPHICS_CYCLE) + 1]
        break
      end
    end
    local st2, ok = store.save_settings({ graphics = next_g })
    s.state = st2
    if ok then
      s.flash_msg = 'Graphics mode set to: ' .. next_g
    else
      s.flash_msg = 'Graphics: ' .. next_g .. ' (not saved: save folder unavailable)'
    end
    render(s)
  end)

  map('m', function()
    local next_m = not (s.state.settings.motion ~= false)
    local st2, ok = store.save_settings({ motion = next_m })
    s.state = st2
    if ok then
      s.flash_msg = 'Motion: ' .. (next_m and 'ON' or 'OFF')
    else
      s.flash_msg = 'Motion: ' .. (next_m and 'ON' or 'OFF') .. ' (not saved: save folder unavailable)'
    end
    render(s)
  end)

  map('s', function()
    if store.pending_count() == 0 then
      s.flash_msg = 'All progress is already saved.'
      render(s)
      return
    end
    local _, ok, err = store.flush_pending()
    s.state, s.save_err, s.save_meta = store.load()
    if ok then
      session.arm_discard(false)
      s.flash_msg = 'Saved!'
    else
      s.flash_msg = 'Still not saved (' .. tostring(err or 'io') .. '); [s] retry'
    end
    render(s)
  end)

  map('<CR>', function()
    if s.view == 'map' then
      s.view = 'chapters'
      s.chap_cursor = 1
      render(s)
      return
    end

    if s.view == 'chapters' then
      local chapter = drills.chapters[s.chapter_idx]
      local lesson = chapter.lessons[s.chap_cursor]
      local id = lesson and lesson.id or chapter.boss.id
      if not store.unlocked(s.state, id) then
        if not lesson then
          s.flash_msg = string.format('Boss locked! Clear all %d Chapter %d lessons first.', #chapter.lessons, chapter.id)
        elseif s.chap_cursor == 1 then
          s.flash_msg = 'Chapter locked! Beat ' .. drills.chapters[s.chapter_idx - 1].boss.name .. ' first.'
        else
          s.flash_msg = 'Lesson locked! Clear the previous lesson first.'
        end
        render(s)
        return
      end
      launch_arena(s, id)
      return
    end

    if s.cursor == 1 then
      local target = M.continue_target(s.state)
      launch_arena(s, target.id, { record_lesson = target.record_lesson })
    elseif s.cursor == 2 then
      local ws = store.weak_spot(s.state)
      if ws then
        launch_arena(s, 'skill:' .. ws, { record_lesson = drills.skill_lesson(ws) })
      else
        local target = M.continue_target(s.state)
        launch_arena(s, target.id, { record_lesson = target.record_lesson })
      end
    else
      s.view = 'map'
      render(s)
    end
  end)

  local function try_quit()
    if store.pending_count() > 0 then
      local _, ok = store.flush_pending()
      if ok then
        session.arm_discard(false)
        close_home(s, nil)
        return
      end
      s.state, s.save_err, s.save_meta = store.load()
      if not session.is_discard_armed() then
        session.arm_discard(true)
        s.flash_msg = 'UNSAVED: ' .. store.pending_summary() .. ' will be lost! [s] retry or leave again to discard.'
        render(s)
        return
      end
      session.arm_discard(false)
      store.clear_pending()
    end
    close_home(s, nil)
  end

  local function quit_action()
    if s.view ~= 'main' then
      session.arm_discard(false)
      go_back()
    else
      try_quit()
    end
  end

  s.quit_handler = function()
    if not s.closing then
      finish_anim(s)
      try_quit()
    end
  end
  session.attach_quit_guard(buf, s.quit_handler)

  map('q', quit_action, true)
  map('Q', try_quit, true)
  map('<Esc>', quit_action, true)
  map('<C-c>', try_quit, true)
  session.own_maps(buf)

  active = s
  pcall(api.nvim_echo, { { '' } }, false, {})
  render(s)

  -- One-shot fill animation (<= 600ms total; any key finishes immediately)
  if s.anim_t < 1.0 then
    local step = 1
    local total_steps = 8 -- 8 * 55ms = 440ms <= 600ms
    local t = uv.new_timer()
    s.anim_timer = t
    t:start(55, 55, vim.schedule_wrap(function()
      if s.closing or s.anim_timer ~= t then return end
      step = step + 1
      s.anim_t = math.min(1.0, step / total_steps)
      render(s)
      if step >= total_steps then
        stop_timer(t)
        s.anim_timer = nil
      end
    end))
  end

  return true
end

function M.is_open()
  return active ~= nil and not active.closing
end

function M.close()
  if active then
    close_home(active, nil)
  end
end

return M
