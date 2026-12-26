local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn
local uv = vim.uv or vim.loop

local battle = require('neoquest.arcade.battle')
local drills = require('neoquest.arcade.drills')
local store = require('neoquest.arcade.store')
local canvas = require('neoquest.arcade.canvas')
local session = require('neoquest.arcade.session')

local KEY_NS = api.nvim_create_namespace('neoquest_arcade_keys')
local BG_NS = api.nvim_create_namespace('neoquest_arcade_bg')
local EDIT_NS = api.nvim_create_namespace('neoquest_arcade_edit')

local HELD_GAP_MS = 120

local function now_ms()
  return uv.hrtime() / 1e6
end

local ENEMIES = {
  {
    name = 'Cursor Slime',
    idle = { '   .------.   ', " .'  o  o  '. ", '/    \\__/    \\', " '~~~~~~~~~~' " },
    hurt = { ' * .------. * ', " .'  >  <  '. ", '/   /====\\   \\', " * '~~~~~~' * " },
    ko   = { '  +  *  *  +  ', '   ( x  x )   ', ' *  `~~~~`  * ', '    K . O .   ' },
  },
  {
    name = 'Arrow Imp',
    idle = { '   /\\____/\\   ', '  (  >__<  )  ', '  /|  \\/  |\\  ', '   `--  --`   ' },
    hurt = { ' * /\\____/\\ * ', '  (  X__X  )  ', '  /| /==\\ |\\  ', ' * `--  --` * ' },
    ko   = { '  +  *  *  +  ', '   ( x__x )   ', ' *  /    \\  * ', '    K . O .   ' },
  },
  {
    name = 'Tab Goblin',
    idle = { '   [======]   ', '  (  o..o  )  ', '  /| [__] |\\  ', '   `------`   ' },
    hurt = { ' * [======] * ', '  (  >..<  )  ', '  /| /==\\ |\\  ', ' * `------` * ' },
    ko   = { '  +  *  *  +  ', '   ( x..x )   ', ' *  `----`  * ', '    K . O .   ' },
  },
  {
    name = 'Mode Beetle',
    idle = { '   __/\\/\\__   ', '  (  @  @  )  ', ' /|  \\__/  |\\ ', '   `--\\/--`   ' },
    hurt = { ' * __/\\/\\__ * ', '  (  X  X  )  ', ' /|  /==\\  |\\ ', ' * `--\\/--` * ' },
    ko   = { '  +  *  *  +  ', '   ( x  x )   ', ' *  `----`  * ', '    K . O .   ' },
  },
  {
    name = 'Lag Wisp',
    idle = { '   .~*~~*~.   ', '  (  *  *  )  ', '   \\  ~~  /   ', '    `~..~`    ' },
    hurt = { ' * .~*~~*~. * ', '  (  >  <  )  ', '   \\ /==\\ /   ', ' *  `~..~`  * ' },
    ko   = { '  +  *  *  +  ', '   ( x  x )   ', ' *  `~..~`  * ', '    K . O .   ' },
  },
  {
    name = 'Byte Mimic',
    idle = { '   +------+   ', '   | >  < |   ', '   | [==] |   ', '   +------+   ' },
    hurt = { ' * +------+ * ', '   | X  X |   ', '   | /\\/\\ |   ', ' * +------+ * ' },
    ko   = { '  +  *  *  +  ', '   | x  x |   ', ' * +------+ * ', '    K . O .   ' },
  },
}

local BOSS_ART = {
  idle = {
    '  /\\________/\\  ',
    ' <  (o)  (o)  > ',
    '  \\  \\====/  /  ',
    '   `--^^^^--`   ',
  },
  hurt = {
    '*/\\________/\\* ',
    ' <  (X)  (X)  > ',
    '  \\  /VVVV\\  /  ',
    '*  `--^^^^--`  *',
  },
  phase = {
    '!!/\\________/\\!!',
    ' <  (*)  (*)  > ',
    '  \\  /====\\  /  ',
    '!! `--^^^^--` !!',
  },
}

local active = nil

local function mode_display()
  local m = api.nvim_get_mode().mode
  local c = m:sub(1, 1)
  if c == 'n' then
    if m:sub(1, 2) == 'no' then return 'OP-PENDING', 'o' end
    return 'NORMAL', 'n'
  elseif c == 'i' then
    return 'INSERT', 'i'
  elseif m == 'v' then
    return 'VISUAL', 'v'
  elseif m == 'V' then
    return 'V-LINE', 'v'
  elseif c == '\22' then
    return 'V-BLOCK', 'v'
  elseif c == 'R' then
    return 'REPLACE', 'r'
  elseif c == 's' or c == 'S' or c == '\19' then
    return 'SELECT', 's'
  elseif c == 'c' then
    return 'COMMAND', 'c'
  end
  return m:upper(), c
end

local function setup_highlights(colour)
  if colour == false then
    local mono = {
      NeoQuestArcadeBorder = {},
      NeoQuestArcadeTitle  = { bold = true },
      NeoQuestArcadeAccent = { bold = true },
      NeoQuestArcadeGood   = { bold = true },
      NeoQuestArcadeWarn   = { bold = true, underline = true },
      NeoQuestArcadeErr    = { bold = true, reverse = true },
      NeoQuestArcadeDim    = {},
      NeoQuestArcadeCrit   = { bold = true, reverse = true },
      NeoQuestArcadeCritBanner = { bold = true, reverse = true },
      NeoQuestArcadePhaseBanner = { bold = true, reverse = true },
      NeoQuestArcadeTarget = { bold = true, reverse = true },
      NeoQuestArcadeBoss   = { bold = true },
      NeoQuestArcadeKey    = { bold = true, underline = true },
    }
    for k, v in pairs(mono) do api.nvim_set_hl(0, k, v) end
    return
  end

  local defs = {
    NeoQuestArcadeBorder = { fg = '#5c6a72', ctermfg = 244 },
    NeoQuestArcadeTitle  = { fg = '#7aa2f7', ctermfg = 111, bold = true },
    NeoQuestArcadeAccent = { fg = '#bb9af7', ctermfg = 177, bold = true },
    NeoQuestArcadeGood   = { fg = '#9ece6a', ctermfg = 149, bold = true },
    NeoQuestArcadeWarn   = { fg = '#e0af68', ctermfg = 179, bold = true },
    NeoQuestArcadeErr    = { fg = '#f7768e', ctermfg = 204, bold = true },
    NeoQuestArcadeDim    = { fg = '#6b7394', ctermfg = 242 },
    NeoQuestArcadeCrit   = { fg = '#ff9e64', ctermfg = 215, bold = true },
    NeoQuestArcadeCritBanner = { fg = '#1a1b26', bg = '#ff9e64', ctermfg = 16, ctermbg = 215, bold = true },
    NeoQuestArcadePhaseBanner = { fg = '#1a1b26', bg = '#bb9af7', ctermfg = 16, ctermbg = 177, bold = true },
    NeoQuestArcadeTarget = { fg = '#1a1b26', bg = '#e0af68', ctermfg = 16, ctermbg = 179, bold = true },
    NeoQuestArcadeBoss   = { fg = '#f7768e', ctermfg = 204, bold = true },
    NeoQuestArcadeKey    = { fg = '#7dcfff', ctermfg = 117, bold = true },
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
  return string.rep(on, cur) .. string.rep(off, math.max(0, maxv - cur))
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

local function cleanup(s, result)
  if not s or s.closing then return end
  s.closing = true
  active = nil
  session.clear_quit_handler(s.quit_handler)

  stop_timer(s.fx_timer)
  s.fx_timer = nil

  pcall(vim.on_key, nil, KEY_NS)
  if s.augroup then
    pcall(api.nvim_del_augroup_by_id, s.augroup)
    s.augroup = nil
  end

  -- Stop any active macro recording before tearing down windows
  session.stop_recording()

  close_win_safe(s.edit_win)
  close_win_safe(s.bg_win)
  s.edit_win = nil
  s.bg_win = nil

  delete_buf_safe(s.edit_buf)
  delete_buf_safe(s.pause_buf)
  delete_buf_safe(s.result_buf)
  delete_buf_safe(s.bg_buf)
  s.edit_buf = nil
  s.pause_buf = nil
  s.result_buf = nil
  s.bg_buf = nil

  if s.orig_win and api.nvim_win_is_valid(s.orig_win) then
    pcall(api.nvim_set_current_win, s.orig_win)
    if s.orig_buf and api.nvim_buf_is_valid(s.orig_buf) then
      pcall(api.nvim_win_set_buf, s.orig_win, s.orig_buf)
    end
  end

  if s.on_exit then
    local cb = s.on_exit
    s.on_exit = nil
    cb(result)
  end
  session.leave()
end

local function is_goal_met(rep, buf, win)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) or not win or not api.nvim_win_is_valid(win) then
    return false
  end
  local mode = api.nvim_get_mode().mode
  if mode ~= (rep.mode or 'n') then
    return false
  end
  if rep.goal.cursor then
    local cur = api.nvim_win_get_cursor(win)
    if cur[1] ~= rep.goal.cursor[1] or cur[2] ~= rep.goal.cursor[2] then
      return false
    end
  end
  if rep.goal.lines then
    local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
    if #lines ~= #rep.goal.lines then return false end
    for i = 1, #lines do
      if lines[i] ~= rep.goal.lines[i] then return false end
    end
  end
  return true
end

-- First line changed outside the target, which the goal check would reject without a reason.
-- Movement reps have no line to edit, so any change there counts.
local function stray_line(rep, buf)
  if not rep or not buf or not api.nvim_buf_is_valid(buf) then return nil end
  local lines = api.nvim_buf_get_lines(buf, 0, -1, false)
  local target = rep.goal.lines and rep.mark and rep.mark[1] or nil
  if #lines ~= #rep.lines then
    for i = 1, math.max(#lines, #rep.lines) do
      if lines[i] ~= rep.lines[i] then return math.min(i, #lines) end
    end
  end
  for i = 1, #lines do
    if i ~= target and lines[i] ~= rep.lines[i] then return i end
  end
  return nil
end

local render_bg
local try_leave

try_leave = function(s, result, cmd)
  if not s or s.closing then return end
  if store.pending_count() > 0 then
    local _, ok = store.flush_pending()
    if ok then
      session.arm_discard(false)
      s.confirm_discard = false
      if s.result then
        s.result.not_saved = false
        s.result.save_err = nil
      end
    elseif not session.is_discard_armed() then
      session.arm_discard(true)
      s.confirm_discard = true
      if not s.showing_result then
        s.flash_msg = 'UNSAVED: ' .. store.pending_summary() .. ' will be lost! Leave again to discard.'
      end
      render_bg(s)
      return
    else
      session.arm_discard(false)
      store.clear_pending()
      local no_quit = s.no_standalone_quit
      s.on_exit = nil
      cleanup(s, nil)
      if vim.g.neoquest_standalone and not no_quit then
        vim.cmd('qa!')
      end
      return
    end
  end
  if cmd == 'qa' or cmd == 'qa!' then
    local no_quit = s.no_standalone_quit
    s.on_exit = nil
    cleanup(s, result)
    if vim.g.neoquest_standalone and not no_quit then
      vim.cmd('qa!')
    end
  else
    cleanup(s, result)
  end
end

render_bg = function(s)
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

  local function set_row(r, content, hl)
    if r < 1 or r > rows then return end
    lines[r] = vt .. pad_right(content, inner) .. vt
    if hl then
      hls[#hls + 1] = { r - 1, #vt, #lines[r] - #vt, hl }
    end
  end

  local function set_rule(r, lch, rch, label)
    if r < 1 or r > rows then return end
    if label and #label + 4 < inner then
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
    set_rule(1, tl, tr, 'NEOQUEST')
    local mid = math.max(2, math.floor(rows / 2))
    set_row(mid - 1, '  Terminal too small (' .. cols .. 'x' .. vim.o.lines .. ').', 'NeoQuestArcadeWarn')
    set_row(mid, '  Resize to at least 80x24 to resume.', 'NeoQuestArcadeTitle')
    set_row(mid + 1, '  Your round is paused. Press Q to leave.', 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  elseif s.showing_result then
    set_rule(1, tl, tr, 'NEOQUEST ARCADE :: RESULT')
    local r = s.result or {}
    local mid = math.max(4, math.floor(rows / 2) - 4)
    if s.kind == 'boss' then
      if r.won then
        set_row(mid,     '    VICTORY! Null Wyrm defeated!', 'NeoQuestArcadeGood')
        set_row(mid + 2, string.format('    Shield remaining : %s (%d/3)', shield_str(r.shield or 0, 3, ascii), r.shield or 0), 'NeoQuestArcadeAccent')
        set_row(mid + 3, string.format('    Time             : %.1f s', (r.ms or 0) / 1000), 'NeoQuestArcadeTitle')
        set_row(mid + 4, string.format('    XP earned        : +%d XP', r.xp_gain or 0), 'NeoQuestArcadeCrit')
        if s.confirm_discard and store.pending_count() > 0 then
          set_row(mid + 5, '    UNSAVED: ' .. store.pending_summary() .. ' will be lost! [s] retry or press quit again.', 'NeoQuestArcadeErr')
        elseif r.not_saved then
          set_row(mid + 5, '    Warning          : not saved (queued in memory; [s] retry)', 'NeoQuestArcadeWarn')
        elseif r.saved_retry then
          set_row(mid + 5, '    Save status      : Saved!', 'NeoQuestArcadeGood')
        end
        set_row(mid + 7, '    [Enter / q] Return Home    [r] Rematch', 'NeoQuestArcadeKey')
      else
        set_row(mid,     '    DEFEATED! Shield shattered — no XP lost.', 'NeoQuestArcadeErr')
        set_row(mid + 2, string.format('    Boss HP left     : %d / %d (Phase %d/3)', s.battle.enemy_hp, s.battle.enemy_max_hp, s.battle.phase), 'NeoQuestArcadeWarn')
        set_row(mid + 4, '    Tip: match the phase weakness to hit par and stop the charge!', 'NeoQuestArcadeDim')
        set_row(mid + 6, '    [Enter / r] Retry Now    [q] Return Home', 'NeoQuestArcadeKey')
      end
    else
      set_row(mid,     '    ROUND COMPLETE! ' .. s.title, 'NeoQuestArcadeGood')
      set_row(mid + 2, string.format('    Time             : %.1f s', (r.ms or 0) / 1000), 'NeoQuestArcadeTitle')
      set_row(mid + 3, string.format('    Keystrokes       : %d  (Par %d)', r.keys or 0, s.total_par or 0), 'NeoQuestArcadeTitle')
      set_row(mid + 4, string.format('    Crits            : %d / 10   Defeated: %d', r.crits or 0, r.kills or 0), 'NeoQuestArcadeAccent')
      set_row(mid + 5, string.format('    XP earned        : +%d XP', r.xp_gain or 0), 'NeoQuestArcadeCrit')
      if s.confirm_discard and store.pending_count() > 0 then
        set_row(mid + 6, '    UNSAVED: ' .. store.pending_summary() .. ' will be lost! [s] retry or press quit again.', 'NeoQuestArcadeErr')
      elseif r.not_saved then
        set_row(mid + 6, '    Warning          : not saved (queued in memory; [s] retry)', 'NeoQuestArcadeWarn')
      elseif r.saved_retry then
        set_row(mid + 6, '    Save status      : Saved!', 'NeoQuestArcadeGood')
      end
      set_row(mid + 8, '    [Enter / q] Continue    [r] Replay Round', 'NeoQuestArcadeKey')
    end
    set_rule(rows, bl, br)
  else
    set_rule(1, tl, tr, 'NEOQUEST ARCADE')
    local b = s.battle
    local rep = s.rep
    local progress = (s.kind == 'boss')
      and string.format('Phase %d/3', b.phase)
      or string.format('Rep %d/10', math.min(10, s.rep_index))
    local status = string.format('  %s   %s   Combo x%d   Shield %s   Keys %d/%d',
      s.title, progress, b.combo, shield_str(b.shield, b.max_shield, ascii), s.rep_keys, rep and rep.par or 1)
    set_row(2, status, 'NeoQuestArcadeTitle')
    set_rule(3, ml, mr)

    -- Enemy panel (4 expressive rows: rows 4..7, divider on row 8)
    local enemy_name, art, hp_hl
    local pose = s.fx_pose or 'idle'
    if s.kind == 'boss' then
      enemy_name = drills.boss.name .. '  [' .. drills.boss.phase_skills[b.phase].label .. ']'
      art = BOSS_ART[pose] or BOSS_ART.idle
      hp_hl = (pose == 'hurt') and 'NeoQuestArcadeCrit' or (pose == 'phase' and 'NeoQuestArcadeAccent' or 'NeoQuestArcadeBoss')
    else
      local enemy = ENEMIES[((s.fx_ko_enemy or b.kills) % #ENEMIES) + 1]
      enemy_name = enemy.name .. '  (Defeated: ' .. b.kills .. ')'
      art = enemy[pose] or enemy.idle
      hp_hl = (pose == 'hurt' or pose == 'ko') and 'NeoQuestArcadeCrit' or 'NeoQuestArcadeErr'
    end

    local hp_bar = bar_str(b.enemy_hp, b.enemy_max_hp, 20, ascii)
    local mode_label, mode_kind = mode_display()
    set_row(4, string.format('  %-16s  %s', art[1], enemy_name), hp_hl)
    set_row(5, string.format('  %-16s  HP %3d/%-3d %s', art[2], b.enemy_hp, b.enemy_max_hp, hp_bar), hp_hl)

    if s.kind == 'boss' then
      local ch_bar = bar_str(b.charge_keys, b.charge_limit, 16, ascii)
      set_row(6, string.format('  %-16s  Charge %s %d/%d  Weak: %s',
        art[3], ch_bar, b.charge_keys, b.charge_limit, drills.boss.phase_skills[b.phase].label),
        b.charge_keys >= (b.charge_limit - 3) and 'NeoQuestArcadeWarn' or 'NeoQuestArcadeAccent')
    else
      local par_n = rep and rep.par or 1
      set_row(6, string.format('  %-16s  Mode: [%s]   Par: %d %s for CRIT',
        art[3], mode_label, par_n, par_n == 1 and 'key' or 'keys'),
        mode_kind ~= 'n' and 'NeoQuestArcadeWarn' or 'NeoQuestArcadeDim')
    end

    -- Row 7: big bold hit / CRIT / KO / PHASE banner (or mode badge for Boss)
    if s.fx_text then
      set_row(7, string.format('  %-16s  %s', art[4], s.fx_text), s.fx_hl or 'NeoQuestArcadeCritBanner')
    elseif s.kind == 'boss' then
      set_row(7, string.format('  %-16s  Mode: [%s]   %s',
        art[4], mode_label, drills.boss.phase_skills[b.phase].desc),
        mode_kind ~= 'n' and 'NeoQuestArcadeWarn' or 'NeoQuestArcadeDim')
    else
      set_row(7, string.format('  %-16s', art[4]), 'NeoQuestArcadeDim')
    end
    set_rule(8, ml, mr)

    -- Wanted box for edit reps
    if rep and rep.goal and rep.goal.lines then
      if cols >= 96 then
        local right_x = math.floor(cols / 2) + 2
        local w_col = right_x
        local w_row = s.edit_top + 2
        set_row(w_row - 1, string.rep(' ', math.max(0, w_col - 2)) .. 'WANTED RESULT (Normal mode):', 'NeoQuestArcadeGood')
        for idx, gl in ipairs(rep.goal.lines) do
          local r = w_row + idx - 1
          if r < rows - 3 then
            set_row(r, string.rep(' ', math.max(0, w_col - 2)) .. '| ' .. gl,
              (rep.mark and rep.mark[1] == idx) and 'NeoQuestArcadeGood' or 'NeoQuestArcadeDim')
          end
        end
      else
        local want_row = s.edit_top + s.edit_height + 4
        if want_row < rows - 3 then
          local target_line = rep.mark and rep.goal.lines[rep.mark[1]] or rep.goal.lines[1]
          set_row(want_row, '  WANTED (line ' .. (rep.mark and rep.mark[1] or 1) .. '): ' .. target_line, 'NeoQuestArcadeGood')
        end
      end
    end

    set_rule(rows - 3, ml, mr)
    local is_edit_rep = rep and rep.goal and rep.goal.lines ~= nil
    local wrong_mode = (mode_kind ~= 'n') and not (mode_kind == 'i' and is_edit_rep)
    local stray = stray_line(rep, s.edit_buf)
    local coach_msg
    local coach_hl = 'NeoQuestArcadeGood'
    if s.flash_msg then
      coach_msg = '  ' .. s.flash_msg
      coach_hl = 'NeoQuestArcadeWarn'
    elseif wrong_mode then
      coach_msg = string.format('  Coach: Press <Esc> to leave %s mode first! (%s)', mode_label, rep and rep.coach or '')
      coach_hl = 'NeoQuestArcadeWarn'
    elseif stray then
      coach_msg = string.format('  Coach: Line %d changed by mistake. %s u to undo.', stray,
        mode_kind == 'i' and 'Press <Esc>, then' or 'Press')
      coach_hl = 'NeoQuestArcadeWarn'
    elseif mode_kind == 'i' and is_edit_rep then
      -- Check if text already matches wanted lines while still in Insert mode
      local cur_lines = (s.edit_buf and api.nvim_buf_is_valid(s.edit_buf)) and api.nvim_buf_get_lines(s.edit_buf, 0, -1, false) or {}
      if vim.deep_equal(cur_lines, rep.goal.lines) then
        coach_msg = '  Coach: Text matches! Press <Esc> to return to Normal mode and strike!'
        coach_hl = 'NeoQuestArcadeWarn'
      else
        coach_msg = '  Coach: ' .. (rep and rep.coach or '')
      end
    elseif s.show_solution and rep then
      coach_msg = '  Solution: ' .. rep.solution .. '   (' .. rep.coach .. ')'
    elseif rep then
      coach_msg = '  Coach: ' .. rep.coach
    else
      coach_msg = ''
    end
    set_row(rows - 2, coach_msg, coach_hl)

    local footer
    if mode_kind == 'n' then
      footer = '  [NORMAL]   [?] Solution   [Q / :q] Leave'
    elseif mode_kind == 'i' then
      footer = '  [INSERT]   [<Esc>] Return to Normal mode'
    elseif mode_kind == 'v' then
      footer = string.format('  [%s]   [<Esc>] Normal mode   [Q] Leave', mode_label)
    else
      footer = string.format('  [%s]   [<Esc>] Return to Normal mode', mode_label)
    end
    set_row(rows - 1, footer, mode_kind ~= 'n' and 'NeoQuestArcadeWarn' or 'NeoQuestArcadeDim')
    set_rule(rows, bl, br)
  end

  vim.bo[s.bg_buf].modifiable = true
  api.nvim_buf_set_lines(s.bg_buf, 0, -1, false, lines)
  vim.bo[s.bg_buf].modifiable = false
  api.nvim_buf_clear_namespace(s.bg_buf, BG_NS, 0, -1)
  for _, h in ipairs(hls) do
    pcall(api.nvim_buf_add_highlight, s.bg_buf, BG_NS, h[4], h[1], h[2], h[3])
  end
end

local function ensure_pause_buf(s)
  if s.pause_buf and api.nvim_buf_is_valid(s.pause_buf) then
    return s.pause_buf
  end
  local pb = api.nvim_create_buf(false, true)
  vim.bo[pb].buftype = 'nofile'
  vim.bo[pb].bufhidden = 'wipe'
  vim.bo[pb].swapfile = false
  vim.bo[pb].modifiable = false
  local function quit_mid(cmd) try_leave(s, nil, cmd) end
  local opts = { buffer = pb, silent = true, nowait = true }
  for _, qk in ipairs({ 'Q', '<C-c>' }) do
    vim.keymap.set('n', qk, function() quit_mid('q') end, opts)
  end
  s.quit_handler = quit_mid
  session.attach_quit_guard(pb, quit_mid)
  -- Swallow editing keys silently on Neovim 0.9.5 (avoids E21 on modifiable=false)
  for _, ek in ipairs({ 'x', 'X', 'd', 'D', 'c', 'C', 's', 'S', 'i', 'I', 'a', 'A', 'o', 'O', 'r', 'R', 'p', 'P', 'u', '<C-r>', 'J', '~' }) do
    vim.keymap.set('n', ek, '<Nop>', opts)
  end
  s.pause_buf = pb
  return pb
end

local function layout_windows(s)
  if not s or s.closing then return end
  local cols = vim.o.columns
  local total_lines = vim.o.lines
  local rows = math.max(1, total_lines - vim.o.cmdheight)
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

  if s.edit_win and api.nvim_win_is_valid(s.edit_win) then
    if s.too_small or s.showing_result then
      if s.too_small and not s.showing_result then
        if api.nvim_get_mode().mode ~= 'n' then
          pcall(vim.cmd, 'stopinsert')
        end
        if s.edit_buf and api.nvim_buf_is_valid(s.edit_buf) then
          vim.bo[s.edit_buf].bufhidden = 'hide'
          vim.bo[s.edit_buf].modifiable = false
        end
        local pb = ensure_pause_buf(s)
        if api.nvim_win_get_buf(s.edit_win) ~= pb then
          api.nvim_win_set_buf(s.edit_win, pb)
        end
      end
      api.nvim_win_set_config(s.edit_win, {
        relative = 'editor',
        row = math.max(1, rows - 2),
        col = math.max(1, cols - 2),
        width = 1,
        height = 1,
        border = 'none',
      })
    else
      if s.edit_buf and api.nvim_buf_is_valid(s.edit_buf) then
        if api.nvim_win_get_buf(s.edit_win) ~= s.edit_buf then
          api.nvim_win_set_buf(s.edit_win, s.edit_buf)
          vim.wo[s.edit_win].number = true
          vim.wo[s.edit_win].relativenumber = false
          vim.wo[s.edit_win].numberwidth = 3
        end
        vim.bo[s.edit_buf].bufhidden = 'wipe'
        vim.bo[s.edit_buf].modifiable = true
      end
      if s.pause_buf then
        delete_buf_safe(s.pause_buf)
        s.pause_buf = nil
      end
      local rep = s.rep
      local is_edit = rep and rep.goal and rep.goal.lines ~= nil
      local avail_h = math.max(4, rows - 14)
      local want_h = rep and math.min(avail_h, math.max(4, #rep.lines)) or 6
      if is_edit and cols < 96 then
        want_h = math.min(want_h, math.max(4, rows - 16))
      end

      local edit_w, edit_col
      if is_edit and cols >= 96 then
        edit_w = math.max(30, math.floor(cols / 2) - 5)
        edit_col = 3
      else
        edit_w = math.min(cols - 6, 72)
        edit_col = math.max(2, math.floor((cols - edit_w) / 2))
      end

      local edit_row = 9
      if rows > 26 and not (is_edit and cols < 96) then
        edit_row = 9 + math.floor((avail_h - want_h) / 3)
      end

      s.edit_top = edit_row
      s.edit_height = want_h
      api.nvim_win_set_config(s.edit_win, {
        relative = 'editor',
        row = edit_row,
        col = edit_col,
        width = edit_w,
        height = want_h,
        border = s.ascii and 'single' or 'rounded',
        title = is_edit and ' Edit Buffer ' or ' Vim Arena ',
        title_pos = 'center',
      })
    end
  end

  render_bg(s)
end

local function show_fx(s, text, hl, pose, ko_enemy)
  s.fx_text = text
  s.fx_hl = hl
  s.fx_pose = pose or 'idle'
  s.fx_ko_enemy = ko_enemy
  stop_timer(s.fx_timer)
  s.fx_timer = nil
  render_bg(s)
  if s.motion then
    local t = uv.new_timer()
    s.fx_timer = t
    t:start(230, 0, vim.schedule_wrap(function()
      if s.closing or s.fx_timer ~= t then return end
      stop_timer(t)
      s.fx_timer = nil
      s.fx_text = nil
      s.fx_hl = nil
      s.fx_pose = 'idle'
      s.fx_ko_enemy = nil
      render_bg(s)
    end))
  end
end

local start_rep
local show_result_card

local function attach_edit_keymaps(s, buf)
  local function map(mode, lhs, rhs, opts)
    local o = vim.tbl_extend('force', { buffer = buf, silent = true, nowait = true }, opts or {})
    vim.keymap.set(mode, lhs, rhs, o)
  end

  local function quit_mid(cmd)
    try_leave(s, nil, cmd)
  end

  -- Quit commands in Normal and Visual modes (no E354 in Visual)
  map('n', 'Q', function() quit_mid('q') end)
  map('x', 'Q', function() quit_mid('q') end)
  map('n', '<C-c>', function() quit_mid('q') end)
  map('x', '<C-c>', function() quit_mid('q') end)
  s.quit_handler = quit_mid
  session.attach_quit_guard(buf, quit_mid, { visual = true })

  -- In Insert mode, <C-c> acts like <Esc> so ModeChanged & goal checks run cleanly
  map('i', '<C-c>', '<Esc>', { remap = false })

  -- '?' shows full solution without penalty
  map('n', '?', function()
    if s.too_small or s.showing_result then return end
    s.show_solution = true
    s.flash_msg = nil
    render_bg(s)
  end)

  -- Disable arrow keys & name the Vim key instead (saying Esc first outside Normal mode)
  local arrows = {
    ['<Up>']    = { key = 'k', dir = 'up' },
    ['<Down>']  = { key = 'j', dir = 'down' },
    ['<Left>']  = { key = 'h', dir = 'left' },
    ['<Right>'] = { key = 'l', dir = 'right' },
  }
  for key, info in pairs(arrows) do
    map({ 'n', 'i', 'x' }, key, function()
      local _, mk = mode_display()
      if mk ~= 'n' then
        s.flash_msg = string.format('Arrows disabled! Press <Esc> first, then use %s to move %s.', info.key, info.dir)
      else
        s.flash_msg = string.format('Arrows disabled! Use %s to move %s.', info.key, info.dir)
      end
      render_bg(s)
    end)
  end

  -- Disable mouse events cleanly
  local mouse_keys = {
    '<LeftMouse>', '<RightMouse>', '<MiddleMouse>',
    '<2-LeftMouse>', '<LeftDrag>', '<ScrollWheelUp>', '<ScrollWheelDown>',
  }
  for _, mk in ipairs(mouse_keys) do
    map({ 'n', 'i' }, mk, function()
      s.flash_msg = 'Mouse disabled in arena! Use Vim keys (h j k l).'
      render_bg(s)
    end)
  end

  -- Leave Ex quit commands handled by session.attach_quit_guard(buf, ...)
end

local function mark_target(s, buf, rep)
  api.nvim_buf_clear_namespace(buf, EDIT_NS, 0, -1)
  if rep.goal and rep.goal.cursor then
    local r = rep.goal.cursor[1] - 1
    local c = rep.goal.cursor[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
      virt_text = { { s.ascii and '  <-- TARGET' or '  ◀ target', 'NeoQuestArcadeWarn' } },
      virt_text_pos = 'eol',
    })
  elseif rep.mark then
    local r = rep.mark[1] - 1
    local c = rep.mark[2]
    local line = api.nvim_buf_get_lines(buf, r, r + 1, false)[1] or ''
    local end_c = math.min(#line, c + 1)
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, c, {
      end_row = r,
      end_col = end_c,
      hl_group = 'NeoQuestArcadeTarget',
      priority = 200,
    })
    pcall(api.nvim_buf_set_extmark, buf, EDIT_NS, r, 0, {
      virt_text = { { s.ascii and '  <-- EDIT HERE' or '  ◀ edit here', 'NeoQuestArcadeGood' } },
      virt_text_pos = 'eol',
    })
  end
end

show_result_card = function(s, result)
  s.showing_result = true
  s.result = result
  s.confirm_discard = false

  -- Record finished round/boss to journal exactly once (stays queued if write fails)
  if not s.recorded then
    s.recorded = true
    local ok, err, xp_gain
    if s.kind == 'boss' then
      _, ok, err, xp_gain = store.save_boss({
        boss = 'boss1',
        won = result.won == true,
        shield = result.shield or 0,
      })
    else
      _, ok, err, xp_gain = store.save_round({
        lesson = s.record_lesson,
        drill = drills.lesson_by_id[s.id] == nil,
        ms = result.ms,
        keys = result.keys,
        crits = result.crits,
        kills = result.kills,
        reps = result.reps,
      })
    end
    result.xp_gain = xp_gain or 0
    if not ok then
      result.not_saved = true
      result.save_err = err
    end
  end

  local function retry_save()
    session.arm_discard(false)
    s.confirm_discard = false
    if not result.not_saved and store.pending_count() == 0 then return end
    local _, ok, err = store.flush_pending()
    if ok then
      result.not_saved = false
      result.save_err = nil
      result.saved_retry = true
      render_bg(s)
    else
      result.save_err = err
      render_bg(s)
    end
  end

  local old_buf = s.edit_buf
  local rbuf = api.nvim_create_buf(false, true)
  vim.bo[rbuf].buftype = 'nofile'
  vim.bo[rbuf].bufhidden = 'wipe'
  vim.bo[rbuf].swapfile = false
  vim.bo[rbuf].modifiable = false
  s.result_buf = rbuf
  s.edit_buf = nil

  if s.edit_win and api.nvim_win_is_valid(s.edit_win) then
    api.nvim_win_set_buf(s.edit_win, rbuf)
    api.nvim_set_current_win(s.edit_win)
  end
  delete_buf_safe(old_buf)

  local function go_home()
    if s.on_exit then
      cleanup(s, result)
    else
      try_leave(s, result, 'q')
    end
  end

  local function leave_result(cmd)
    try_leave(s, result, cmd)
  end

  local function replay()
    session.arm_discard(false)
    local id = s.id
    local opts = {
      seed = (s.seed or 1) + 17,
      on_exit = s.on_exit,
      record_lesson = s.record_lesson,
      no_standalone_quit = s.no_standalone_quit,
    }
    s.on_exit = nil
    cleanup(s, nil)
    M.play(id, opts)
  end

  local function map(lhs, rhs)
    vim.keymap.set('n', lhs, rhs, { buffer = rbuf, silent = true, nowait = true })
  end

  s.quit_handler = leave_result
  session.attach_quit_guard(rbuf, leave_result)
  map('s', retry_save)

  if s.kind == 'boss' and not result.won then
    map('<CR>', replay)
    map('r', replay)
    map('q', function() leave_result('q') end)
    map('Q', function() leave_result('q') end)
    map('<Esc>', function() leave_result('q') end)
    map('<C-c>', function() leave_result('q') end)
  else
    map('<CR>', go_home)
    map('q', function() leave_result('q') end)
    map('Q', function() leave_result('q') end)
    map('<Esc>', function() leave_result('q') end)
    map('<C-c>', function() leave_result('q') end)
    map('r', replay)
  end

  layout_windows(s)
end

local function handle_effects(s, effects, solved_skill, had_miss)
  local hit_text, hit_hl, hit_pose, ko_enemy
  local need_retry = false
  local finished_win = false
  local finished_lose = false
  local ascii = s.ascii

  for _, e in ipairs(effects) do
    if e.type == 'crit' then
      if s.motion then
        hit_text = ascii
          and string.format('** CRIT %d! **', e.value)
          or  string.format(' ★ ★  CRIT %d!  ★ ★ ', e.value)
      else
        hit_text = string.format('CRIT %d', e.value)
      end
      hit_hl = 'NeoQuestArcadeCritBanner'
      hit_pose = 'hurt'
    elseif e.type == 'hit' then
      hit_text = s.motion
        and (ascii and string.format('>> HIT %d <<', e.value) or string.format(' » HIT %d « ', e.value))
        or  string.format('HIT %d', e.value)
      hit_hl = 'NeoQuestArcadeGood'
      hit_pose = 'hurt'
    elseif e.type == 'kill' then
      local ko_tag = s.motion
        and (ascii and '!! K.O.! ENEMY DEFEATED !!' or ' ✦ K.O.! ENEMY DEFEATED ✦ ')
        or  'KO'
      hit_text = hit_text and (hit_text .. '  ' .. ko_tag) or ko_tag
      hit_hl = 'NeoQuestArcadeCritBanner'
      hit_pose = 'ko'
      ko_enemy = math.max(0, (e.value or 1) - 1)
    elseif e.type == 'phase' then
      local p_skill = drills.boss.phase_skills[e.value] and drills.boss.phase_skills[e.value].label or ''
      hit_text = s.motion
        and (ascii
          and string.format('!! PHASE %d · WEAK: %s · SHIELD +1 !!', e.value, p_skill)
          or  string.format(' ⚡ PHASE %d · WEAK: %s · SHIELD +1 ⚡ ', e.value, p_skill))
        or  string.format('PHASE %d (%s) Shield +1', e.value, p_skill)
      hit_hl = 'NeoQuestArcadePhaseBanner'
      hit_pose = 'phase'
    elseif e.type == 'miss' then
      hit_text = 'OVER PAR! Shield -1 — try again'
      hit_hl = 'NeoQuestArcadeErr'
      hit_pose = 'idle'
      need_retry = true
    elseif e.type == 'refill' then
      hit_text = 'Shield refilled! Press ? anytime for a hint'
      hit_hl = 'NeoQuestArcadeWarn'
    elseif e.type == 'shield' and s.kind == 'boss' then
      hit_text = string.format('WYRM BLAST! Shield %d/3', e.value)
      hit_hl = 'NeoQuestArcadeErr'
    elseif e.type == 'win' then
      finished_win = true
    elseif e.type == 'lose' then
      finished_lose = true
    end
  end

  if solved_skill then
    s.rep_records[#s.rep_records + 1] = {
      skill = solved_skill,
      ok = not had_miss and not s.rep_no_crit and s.rep_keys <= s.rep.par,
    }
  end

  if hit_text then
    show_fx(s, hit_text, hit_hl, hit_pose, ko_enemy)
  end

  if finished_win or finished_lose then
    local elapsed_ms = math.max(1, math.floor(now_ms() - s.start_ms))
    local result = {
      id = s.id,
      lesson = s.record_lesson,
      won = finished_win,
      ms = elapsed_ms,
      keys = s.total_keys,
      crits = s.battle.crits,
      kills = s.battle.kills,
      shield = s.battle.shield,
      reps = s.rep_records,
    }
    show_result_card(s, result)
    return true
  end

  if need_retry then
    s.rep_had_miss = true
    start_rep(s, s.rep_index, true, false)
    return true
  end

  return false
end

start_rep = function(s, idx, is_retry, keep_held_chain)
  if s.closing or s.showing_result then return end
  s.transitioning = true
  s.rep_index = idx
  s.rep_keys = 0
  s.pending_queue = {}
  s.held_chain_keys = 0
  s.show_solution = false
  s.flash_msg = nil
  if not is_retry then
    s.rep_had_miss = false
    s.rep_no_crit = false
    if s.kind == 'boss' then
      s.rep = drills.rep('boss1', idx, s.seed, s.battle.phase)
    else
      s.rep = drills.rep(s.id, idx, s.seed)
    end
    s.total_par = (s.total_par or 0) + s.rep.par
    battle.start_rep(s.battle, s.rep.par)
    s.held_chain_active = (s.prev_solve_key ~= nil)
    s.last_key_at = s.prev_solve_at or 0
  elseif keep_held_chain then
    -- Held-key overrun reset: preserve rep_no_crit, shield & combo, keep boss charge untouched
    s.battle.rep_keys = 0
    s.held_chain_active = true
    s.last_key_at = now_ms()
  else
    battle.start_rep(s.battle, s.rep.par)
    s.held_chain_active = false
  end

  -- Create a brand-new scratch buffer so undo history can NEVER cross reps
  local old_buf = s.edit_buf
  local buf = api.nvim_create_buf(false, true)
  vim.bo[buf].buftype = 'nofile'
  vim.bo[buf].bufhidden = 'wipe'
  vim.bo[buf].swapfile = false
  vim.bo[buf].modifiable = true
  vim.bo[buf].undolevels = -1
  api.nvim_buf_set_lines(buf, 0, -1, false, s.rep.lines)
  vim.bo[buf].undolevels = 1000
  vim.bo[buf].modified = false

  attach_edit_keymaps(s, buf)
  s.edit_buf = buf

  if s.edit_win and api.nvim_win_is_valid(s.edit_win) then
    -- Ensure Normal mode before switching buffer
    if api.nvim_get_mode().mode ~= 'n' then
      vim.cmd('stopinsert')
    end
    api.nvim_win_set_buf(s.edit_win, buf)
    api.nvim_set_current_win(s.edit_win)
    vim.wo[s.edit_win].number = true
    vim.wo[s.edit_win].relativenumber = false
    vim.wo[s.edit_win].numberwidth = 3
    api.nvim_win_set_cursor(s.edit_win, s.rep.cursor)
    -- Flush curswant immediately so a vertical key (j/k) arriving in the same
    -- typeahead burst doesn't inherit the previous rep's column.
    pcall(api.nvim_win_call, s.edit_win, function()
      fn.winrestview({ lnum = s.rep.cursor[1], col = s.rep.cursor[2], curswant = s.rep.cursor[2] })
    end)
  end

  delete_buf_safe(old_buf)
  mark_target(s, buf, s.rep)
  s.transitioning = false
  layout_windows(s)
end

local function solve_current_rep(s)
  local solved_keys = math.max(1, s.rep_keys)
  local solved_skill = s.rep.skill
  local had_miss = s.rep_had_miss
  local no_crit = s.rep_no_crit == true
  s.pending_queue = {}
  s.held_chain_keys = 0
  s.transitioning = true
  -- Record solving key + timestamp for held-key overrun detection (never drops input)
  s.prev_solve_key = s.last_counted_key
  s.prev_solve_at = now_ms()

  local fx = battle.apply(s.battle, { type = 'solve', keys = solved_keys, no_crit = no_crit })
  local stopped = handle_effects(s, fx, solved_skill, had_miss or no_crit)
  if not stopped and not s.closing and not s.showing_result then
    start_rep(s, s.rep_index + 1, false, false)
  end
end

local function check_progress(s)
  if not s or s.closing or s.transitioning or s.showing_result or s.too_small then return end
  if not s.edit_buf or not s.edit_win then return end
  if api.nvim_get_current_win() ~= s.edit_win then return end

  if is_goal_met(s.rep, s.edit_buf, s.edit_win) then
    solve_current_rep(s)
    return
  end

  local b = s.battle
  while #s.pending_queue > 0 and not s.closing and not s.showing_result and not s.transitioning do
    local is_held = table.remove(s.pending_queue, 1)
    if b.kind == 'boss' and is_held then
      -- Continuous hold carried over from previous solve NEVER charges the boss;
      -- keys still count in total_keys and overrun resets the rep without crit.
      s.held_chain_keys = s.held_chain_keys + 1
      if s.held_chain_keys >= b.charge_limit then
        s.rep_no_crit = true
        s.rep_had_miss = true
        s.pending_queue = {}
        start_rep(s, s.rep_index, true, true)
        s.flash_msg = 'Held key overrun — rep reset (shield & combo kept, no crit).'
        render_bg(s)
        return
      end
    elseif b.kind == 'lesson' and is_held and (b.rep_keys + 1) > b.miss_limit then
      s.rep_no_crit = true
      s.rep_had_miss = true
      s.pending_queue = {}
      start_rep(s, s.rep_index, true, true)
      s.flash_msg = 'Held key overrun — rep reset (shield & combo kept, no crit).'
      render_bg(s)
      return
    else
      local fx = battle.apply(b, { type = 'key' })
      if #fx > 0 then
        local stopped = handle_effects(s, fx, nil, false)
        if stopped then return end
      end
    end
  end
  render_bg(s)
end

local function is_countable_key(raw_key, mode)
  if type(raw_key) ~= 'string' or #raw_key == 0 then return false end
  -- Ignore Neovim internal/special key codes (3-byte 0x80 ... sequences like mouse/arrows/K_IGNORE)
  local b1 = raw_key:byte(1)
  if b1 == 0x80 then return false end
  -- Ignore command-line mode keys
  if mode:sub(1, 1) == 'c' then return false end
  -- In Normal mode, ignore meta/quit/help/window-prefix keys and redundant <Esc>
  if mode == 'n' then
    if raw_key == '?' or raw_key == 'Q' or raw_key == 'Z' or raw_key == ':' or raw_key == '\3' or raw_key == '\23' or raw_key == '\27' then
      return false
    end
  end
  return true
end

function M.play(id, opts)
  opts = opts or {}
  if not session.can_open() then
    return false
  end
  if active then
    cleanup(active, nil)
  end

  local st = store.load()
  local gfx_mode, colour = canvas.mode(st.settings)
  local kind = (id == 'boss1') and 'boss' or 'lesson'
  local record_lesson = opts.record_lesson
  local title
  if kind == 'boss' then
    title = 'BOSS: ' .. drills.boss.name
    record_lesson = 'boss1'
  elseif drills.lesson_by_id[id] then
    local ls = drills.lesson_by_id[id]
    title = ls.id .. ' ' .. ls.name
    record_lesson = record_lesson or ls.id
  else
    local sk = tostring(id):gsub('^skill:', '')
    record_lesson = record_lesson or drills.skill_lesson(sk)
    title = 'Weak Spot: ' .. sk
  end

  session.enter()

  local s = {
    id = id,
    kind = kind,
    title = title,
    record_lesson = record_lesson,
    seed = opts.seed or tonumber(vim.env.NEOQUEST_ARCADE_SEED) or ((uv.now() % 100000) + 1),
    on_exit = opts.on_exit,
    no_standalone_quit = opts.no_standalone_quit == true,
    ascii = (gfx_mode == 'ascii'),
    colour = colour,
    motion = st.settings.motion ~= false,
    battle = battle.new(kind, kind == 'boss' and drills.boss.phases or nil),
    orig_win = api.nvim_get_current_win(),
    orig_buf = api.nvim_get_current_buf(),
    start_ms = now_ms(),
    rep_index = 1,
    rep_keys = 0,
    pending_queue = {},
    held_chain_keys = 0,
    total_keys = 0,
    total_par = 0,
    rep_records = {},
    rep_had_miss = false,
    rep_no_crit = false,
    last_counted_key = nil,
    prev_solve_key = nil,
    prev_solve_at = 0,
    held_chain_active = false,
    last_key_at = 0,
    too_small = false,
    showing_result = false,
    confirm_discard = false,
    closing = false,
    transitioning = false,
    recorded = false,
    flush_scheduled = false,
  }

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
    vim.wo[s.bg_win].wrap = false
    vim.wo[s.bg_win].cursorline = false
    vim.wo[s.bg_win].winhighlight = 'NormalFloat:Normal'

    local init_buf = api.nvim_create_buf(false, true)
    vim.bo[init_buf].buftype = 'nofile'
    vim.bo[init_buf].bufhidden = 'wipe'
    s.edit_buf = init_buf

    s.edit_win = api.nvim_open_win(init_buf, true, {
      relative = 'editor',
      row = 8,
      col = 4,
      width = math.max(1, math.min(cols - 8, 72)),
      height = 6,
      style = 'minimal',
      border = s.ascii and 'single' or 'rounded',
      zindex = 50,
    })
    vim.wo[s.edit_win].number = true
    vim.wo[s.edit_win].relativenumber = false
    vim.wo[s.edit_win].wrap = false
    vim.wo[s.edit_win].signcolumn = 'no'
    vim.wo[s.edit_win].winhighlight = 'NormalFloat:Normal,FloatBorder:NeoQuestArcadeBorder,FloatTitle:NeoQuestArcadeTitle'

    s.augroup = api.nvim_create_augroup('NeoQuestArcadeArena', { clear = true })

    api.nvim_create_autocmd({ 'CursorMoved', 'CursorMovedI', 'TextChanged', 'TextChangedI', 'ModeChanged', 'InsertEnter', 'InsertLeave' }, {
      group = s.augroup,
      callback = function(ev)
        if s.closing or s.transitioning or s.showing_result then return end
        if ev.buf == s.edit_buf or ev.event == 'ModeChanged' then
          check_progress(s)
        end
      end,
    })

    api.nvim_create_autocmd('VimResized', {
      group = s.augroup,
      callback = function()
        if not s.closing then
          layout_windows(s)
        end
      end,
    })

    api.nvim_create_autocmd('WinClosed', {
      group = s.augroup,
      callback = function(ev)
        if s.closing then return end
        if tostring(s.edit_win) == tostring(ev.match) or tostring(s.bg_win) == tostring(ev.match) then
          if store.pending_count() > 0 then
            local _, ok = store.flush_pending()
            if ok then
              session.arm_discard(false)
              cleanup(s, s.showing_result and s.result or nil)
              return
            end
            local no_quit = s.no_standalone_quit
            if not session.is_discard_armed() then
              session.arm_discard(true)
              s.on_exit = nil
              cleanup(s, nil)
              vim.schedule(function()
                require('neoquest.arcade.home').open({
                  instant = true,
                  warn_discard = true,
                  no_standalone_quit = no_quit,
                })
              end)
              return
            end
            session.arm_discard(false)
            store.clear_pending()
            s.on_exit = nil
            cleanup(s, nil)
            if vim.g.neoquest_standalone and not no_quit then
              vim.cmd('qa!')
            end
            return
          end
          cleanup(s, s.showing_result and s.result or nil)
        end
      end,
    })

    vim.on_key(function(key, typed)
      if s.closing or s.showing_result or s.too_small or s.transitioning then
        return
      end
      if api.nvim_get_current_win() ~= s.edit_win then
        return
      end
      -- Ignore internal/special key codes (0x80..., including Lua keymap callbacks like ZZ/ZQ/<C-w>c)
      if type(key) == 'string' and key:byte(1) == 0x80 then
        return
      end
      -- Neovim 0.9 has no `typed` argument; use `typed` when present and non-empty, else `key`.
      local raw = (type(typed) == 'string' and #typed > 0) and typed or key
      local mode = api.nvim_get_mode().mode

      -- If the preceding key in a fast typeahead burst already satisfied the rep goal
      -- before Neovim fired CursorMoved, advance synchronously without dropping this key.
      if #s.pending_queue > 0 and is_goal_met(s.rep, s.edit_buf, s.edit_win) then
        solve_current_rep(s)
        if s.closing or s.showing_result then
          return
        end
        mode = api.nvim_get_mode().mode
      end

      -- Ignore the completion key of <C-w>c / <C-w>q window-quit chords
      local prev_raw = s.prev_raw_key
      s.prev_raw_key = raw
      if mode == 'n' and prev_raw == '\23' and (raw == 'c' or raw == 'q' or raw == '\3' or raw == '\17') then
        return
      end

      if not is_countable_key(raw, mode) then
        return
      end
      -- Track whether this rep consists solely of continuous repeats of the previous solving key
      local t = now_ms()
      if s.held_chain_active then
        if raw ~= s.prev_solve_key or (t - s.last_key_at) > HELD_GAP_MS then
          s.held_chain_active = false
        end
      end
      s.last_key_at = t

      -- Clear temporary arrow/mouse/discard flash on real Vim input
      session.arm_discard(false)
      s.confirm_discard = false
      if s.flash_msg then s.flash_msg = nil end
      s.last_counted_key = raw
      s.rep_keys = s.rep_keys + 1
      s.total_keys = s.total_keys + 1
      s.pending_queue[#s.pending_queue + 1] = s.held_chain_active

      if not s.flush_scheduled then
        s.flush_scheduled = true
        vim.schedule(function()
          s.flush_scheduled = false
          if not s.closing and not s.transitioning and not s.showing_result and #s.pending_queue > 0 then
            check_progress(s)
          end
        end)
      end
    end, KEY_NS)

    active = s
    pcall(api.nvim_echo, { { '' } }, false, {})
    start_rep(s, 1, false)
  end)

  if not ok_init then
    cleanup(s, nil)
    error(init_err)
  end

  return true
end

function M.is_open()
  return active ~= nil and not active.closing
end

function M.current_rep()
  return active and active.rep or nil
end

function M.debug_state()
  if not active then return nil end
  return {
    rep_index = active.rep_index,
    rep_keys = active.rep_keys,
    total_keys = active.total_keys,
    rep_no_crit = active.rep_no_crit,
    too_small = active.too_small,
    showing_result = active.showing_result,
    phase = active.battle.phase,
    enemy_hp = active.battle.enemy_hp,
    shield = active.battle.shield,
    combo = active.battle.combo,
    crits = active.battle.crits,
    charge_keys = active.battle.charge_keys,
  }
end

function M.close()
  if active then
    cleanup(active, nil)
  end
end

return M
