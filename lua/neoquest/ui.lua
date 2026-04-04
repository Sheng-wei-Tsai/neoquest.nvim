-- ui.lua — All visual components for NeoQuest.
-- Every window/buffer is tracked so we can refresh or close it later.
-- Nothing here modifies game state; it only reads and renders.

local M = {}

-- Tracked floating windows
local _hud       = { win = nil, buf = nil }
local _brief     = { win = nil, buf = nil }
local _overlay   = { win = nil, buf = nil }  -- success / fail / level-up
local _dashboard = { win = nil, buf = nil }

-- ---------------------------------------------------------------------------
-- Highlight groups (defined once per session via define_highlights())
-- ---------------------------------------------------------------------------

local _hl_defined = false

local function define_highlights()
  if _hl_defined then return end
  _hl_defined = true
  local hl = vim.api.nvim_set_hl
  hl(0, "NQTitle",    { fg = "#f5c2e7", bold = true })
  hl(0, "NQLevel",    { fg = "#cba6f7", bold = true })
  hl(0, "NQXPBar",    { fg = "#a6e3a1" })
  hl(0, "NQBorder",   { fg = "#45475a" })
  hl(0, "NQSuccess",  { fg = "#a6e3a1", bold = true })
  hl(0, "NQFail",     { fg = "#f38ba8", bold = true })
  hl(0, "NQHint",     { fg = "#f9e2af" })
  hl(0, "NQMuted",    { fg = "#585b70" })
  hl(0, "NQSection",  { fg = "#89b4fa", bold = true })
  hl(0, "NQDone",     { fg = "#a6e3a1" })
  hl(0, "NQLocked",   { fg = "#45475a" })
  hl(0, "NQStreak",   { fg = "#fab387" })
end

-- ---------------------------------------------------------------------------
-- Utility helpers
-- ---------------------------------------------------------------------------

-- Create a scratch buffer that disappears when the window closes.
local function make_scratch_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("swapfile",  false,  { buf = buf })
  return buf
end

-- Write lines into a buffer, toggling modifiable around the write.
local function set_lines(buf, lines)
  vim.api.nvim_set_option_value("modifiable", true,  { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
end

-- Safely close a window if it is still open.
local function close_win(win)
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_close(win, true)
  end
end

-- Word-wrap `text` to at most `width` characters per line.
local function wrap(text, width)
  local lines = {}
  local line = ""
  for word in text:gmatch("%S+") do
    if #line == 0 then
      line = word
    elseif #line + 1 + #word <= width then
      line = line .. " " .. word
    else
      table.insert(lines, line)
      line = word
    end
  end
  if #line > 0 then table.insert(lines, line) end
  return lines
end

-- Left-pad or right-truncate `s` to exactly `w` chars.
local function fit(s, w)
  if #s > w then return s:sub(1, w) end
  return s .. string.rep(" ", w - #s)
end

-- Center `s` within a field of width `w`.
local function center(s, w)
  if #s >= w then return s:sub(1, w) end
  local pad = w - #s
  local l = math.floor(pad / 2)
  return string.rep(" ", l) .. s .. string.rep(" ", pad - l)
end

-- Build a box row: "│ <content padded to inner> │"
local function box_row(s, inner)
  return "│ " .. fit(s, inner) .. " │"
end

-- Build a centered box row.
local function box_center(s, inner)
  return "│ " .. center(s, inner) .. " │"
end

-- Build a blank box row.
local function box_blank(inner)
  return "│" .. string.rep(" ", inner + 2) .. "│"
end

-- Build box top/bottom borders.
local function box_top(width)    return "╭" .. string.rep("─", width - 2) .. "╮" end
local function box_bot(width)    return "╰" .. string.rep("─", width - 2) .. "╯" end
local function box_divider(width) return "├" .. string.rep("─", width - 2) .. "┤" end

-- ---------------------------------------------------------------------------
-- XP / level display helpers
-- ---------------------------------------------------------------------------

local LEVEL_DISPLAY = {
  novice     = "★☆☆☆☆ Novice",
  apprentice = "★★☆☆☆ Apprentice",
  journeyman = "★★★☆☆ Journeyman",
  craftsman  = "★★★★☆ Craftsman",
  expert     = "★★★★★ Expert",
  vimmaster  = "✦✦✦✦✦ Vimmaster",
  legend     = "✦✦✦✦✦ Legend",
}

-- 10-block XP progress bar, e.g. "▓▓▓▓▓░░░░░ 52%"
local function xp_bar(progress)
  local blocks = math.floor(progress.pct / 10)
  return string.rep("▓", blocks) .. string.rep("░", 10 - blocks)
    .. string.format("  %d%%", progress.pct)
end

-- ---------------------------------------------------------------------------
-- HUD (top-right always-visible float)
-- ---------------------------------------------------------------------------
--
-- ╭────────────────────────────────╮
-- │ NeoQuest  ★★★☆☆ Journeyman    │
-- │ Ch03 · Mission 4/6  [DAILY]   │
-- │ XP ▓▓▓▓▓░░░░░  52%  4,820    │
-- │ Hints: ●●●  Par: 8 keys       │
-- ╰────────────────────────────────╯

local HUD_WIDTH = 36

local function hud_lines(state)
  local p        = state.player
  local progress = require("neoquest.progress").xp_progress(p.xp, p.level)
  local inner    = HUD_WIDTH - 4  -- accounts for "│ " and " │"

  local level_str  = LEVEL_DISPLAY[p.level] or p.level
  local mission_str
  if state._active_chapter and state._active_mission_index then
    mission_str = string.format("Ch%02d · Mission %d",
      state._active_chapter, state._active_mission_index)
    if state._is_daily then mission_str = mission_str .. "  [DAILY]" end
  else
    mission_str = "No active mission"
  end

  local hints_left = state._hints_left or 3
  local par        = state._par_keystrokes or 0
  local combo      = state._combo or 0
  local hint_dots  = string.rep("●", hints_left) .. string.rep("○", 3 - hints_left)

  local xp_line = string.format("XP %s  %s",
    xp_bar(progress), vim.fn.printf("%d", p.xp))

  local lines = {
    box_top(HUD_WIDTH),
    box_row("NeoQuest  " .. level_str, inner),
    box_row(mission_str, inner),
    box_row(xp_line, inner),
    box_row("Hints: " .. hint_dots .. "  Par: " .. par .. " keys", inner),
  }
  if combo >= 2 then
    table.insert(lines, box_row("COMBO ×" .. combo .. "  🔥", inner))
  end
  table.insert(lines, box_bot(HUD_WIDTH))
  return lines
end

local function apply_hud_highlights(buf)
  local ns = vim.api.nvim_create_namespace("neoquest_hud")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQTitle",   1, 2, 10)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQLevel",   1, 12, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQXPBar",   3, 2, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQHint",    4, 2, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder",  5, 0, -1)
end

function M.open_hud(state)
  define_highlights()
  if _hud.buf and vim.api.nvim_buf_is_valid(_hud.buf) then
    M.update_hud(state)
    return
  end
  _hud.buf = make_scratch_buf()
  local lines = hud_lines(state)
  set_lines(_hud.buf, lines)

  _hud.win = vim.api.nvim_open_win(_hud.buf, false, {
    relative = "editor",
    anchor   = "NE",
    row      = 1,
    col      = vim.o.columns - 1,
    width    = HUD_WIDTH,
    height   = #lines,
    style    = "minimal",
    border   = "none",
    zindex   = 50,
    focusable = false,
  })
  vim.api.nvim_set_option_value("winblend", 10, { win = _hud.win })
  apply_hud_highlights(_hud.buf)
end

function M.update_hud(state)
  if not (_hud.buf and vim.api.nvim_buf_is_valid(_hud.buf)) then
    M.open_hud(state)
    return
  end
  local lines = hud_lines(state)
  set_lines(_hud.buf, lines)
  -- Resize window if line count changed (e.g. combo row added/removed)
  if _hud.win and vim.api.nvim_win_is_valid(_hud.win) then
    vim.api.nvim_win_set_height(_hud.win, #lines)
  end
  apply_hud_highlights(_hud.buf)
end

function M.close_hud()
  close_win(_hud.win)
  _hud.win = nil
  _hud.buf = nil
end

-- ---------------------------------------------------------------------------
-- Mission Brief (left-column float, read-only)
-- ---------------------------------------------------------------------------

local BRIEF_WIDTH = 52

local function brief_lines(mission)
  local inner = BRIEF_WIDTH - 4

  local lines = {
    box_top(BRIEF_WIDTH),
    box_row("MISSION " .. mission.id .. " · " .. mission.title, inner),
    box_divider(BRIEF_WIDTH),
    box_blank(inner),
    box_row("SCENARIO", inner),
  }
  for _, l in ipairs(wrap(mission.scenario or "", inner)) do
    table.insert(lines, box_row(l, inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("GOAL", inner))
  for _, l in ipairs(wrap(mission.goal_description or "", inner)) do
    table.insert(lines, box_row(l, inner))
  end
  if mission.constraint and mission.constraint ~= "" then
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_row("CONSTRAINT", inner))
    for _, l in ipairs(wrap(mission.constraint, inner)) do
      table.insert(lines, box_row(l, inner))
    end
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("HINT  [<leader>? to reveal]", inner))
  table.insert(lines, box_row(string.rep("░", math.min(inner - 2, 28)), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(BRIEF_WIDTH))
  return lines
end

function M.open_mission_brief(mission)
  define_highlights()
  close_win(_brief.win)

  _brief.buf = make_scratch_buf()
  vim.api.nvim_set_option_value("filetype", "neoquest", { buf = _brief.buf })
  local lines = brief_lines(mission)
  set_lines(_brief.buf, lines)

  local h = math.min(#lines, vim.o.lines - 4)
  local r = math.floor((vim.o.lines - h) / 2)

  _brief.win = vim.api.nvim_open_win(_brief.buf, false, {
    relative  = "editor",
    row       = r,
    col       = 2,
    width     = BRIEF_WIDTH,
    height    = h,
    style     = "minimal",
    border    = "none",
    zindex    = 40,
    focusable = false,
  })
  vim.api.nvim_set_option_value("winblend", 5, { win = _brief.win })

  -- Highlights
  local ns = vim.api.nvim_create_namespace("neoquest_brief")
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQTitle",   1, 2, -1)
  for i, l in ipairs(lines) do
    local content = l:match("^│ (.-)%s*│$") or ""
    if content == "SCENARIO" or content == "GOAL" or content == "CONSTRAINT" then
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQSection", i - 1, 0, -1)
    end
    if content:match("^HINT") then
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQHint", i - 1, 0, -1)
    end
  end
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- Update the hint line in the brief without re-rendering the whole panel.
function M.reveal_hint(hint_text)
  if not (_brief.buf and vim.api.nvim_buf_is_valid(_brief.buf)) then return end
  local lines = vim.api.nvim_buf_get_lines(_brief.buf, 0, -1, false)
  local inner = BRIEF_WIDTH - 4
  for i, l in ipairs(lines) do
    if l:match("░░") then
      local ns = vim.api.nvim_create_namespace("neoquest_brief")
      vim.api.nvim_set_option_value("modifiable", true, { buf = _brief.buf })
      vim.api.nvim_buf_set_lines(_brief.buf, i - 1, i, false,
        { box_row(hint_text, inner) })
      vim.api.nvim_set_option_value("modifiable", false, { buf = _brief.buf })
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQHint", i - 1, 0, -1)
      break
    end
  end
end

function M.close_mission_brief()
  close_win(_brief.win)
  _brief.win = nil
  _brief.buf = nil
end

-- ---------------------------------------------------------------------------
-- Overlay: success / fail / level-up (centered float, auto-dismiss)
-- ---------------------------------------------------------------------------

local function open_overlay(lines, dismiss_ms)
  close_win(_overlay.win)
  _overlay.buf = make_scratch_buf()
  set_lines(_overlay.buf, lines)

  local width  = #lines[1]
  local height = #lines
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _overlay.win = vim.api.nvim_open_win(_overlay.buf, false, {
    relative = "editor",
    row      = row,
    col      = col,
    width    = width,
    height   = height,
    style    = "minimal",
    border   = "none",
    zindex   = 100,
    focusable = false,
  })

  if dismiss_ms and dismiss_ms > 0 then
    vim.defer_fn(function()
      close_win(_overlay.win)
      _overlay.win = nil
      _overlay.buf = nil
    end, dismiss_ms)
  end
end

function M.show_success(result)
  define_highlights()
  local width  = 32
  local inner  = width - 4

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("✓  MISSION COMPLETE", inner),
    box_blank(inner),
    box_row(fit("Keystrokes:  " .. result.keystrokes, inner), inner),
    box_row(fit("Par:         " .. result.par,        inner), inner),
  }
  if result.beat_par then
    table.insert(lines, box_row(
      fit("Speed bonus! +" .. (result.speed_bonus or 20), inner), inner))
  end
  if result.combo_bonus and result.combo_bonus > 0 then
    table.insert(lines, box_row(
      fit("Combo bonus! +" .. result.combo_bonus, inner), inner))
  end
  if result.daily_bonus and result.daily_bonus > 0 then
    table.insert(lines, box_row(
      fit("Daily bonus! +" .. result.daily_bonus, inner), inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(fit("XP gained:   +" .. result.xp_gained, inner), inner))
  table.insert(lines, box_row(fit("Total XP:     " .. result.total_xp,  inner), inner))
  if result.new_skill and result.new_skill ~= "" then
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_center("New skill unlocked:", inner))
    table.insert(lines, box_center("「" .. result.new_skill .. "」", inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(width))

  open_overlay(lines, 3500)

  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQSuccess", 2, 0, -1)
  if result.beat_par then
    vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQXPBar", 6, 0, -1)
  end
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  0,          0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  #lines - 1, 0, -1)
end

function M.show_fail(reason)
  define_highlights()
  local width = 32
  local inner = width - 4
  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("✗  MISSION FAILED", inner),
    box_blank(inner),
    box_center(reason or "Try again!", inner),
    box_blank(inner),
    box_center("<leader>? for a hint", inner),
    box_blank(inner),
    box_bot(width),
  }
  open_overlay(lines, 2500)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQFail",   2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQHint",   6, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

function M.show_level_up(old_level, new_level, unlocked_chapter)
  define_highlights()
  local width = 36
  local inner = width - 4
  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("★  LEVEL UP!", inner),
    box_blank(inner),
    box_center(old_level .. "  →  " .. new_level, inner),
    box_blank(inner),
  }
  if unlocked_chapter then
    table.insert(lines, box_center("Chapter " .. unlocked_chapter .. " unlocked!", inner))
    table.insert(lines, box_blank(inner))
  end
  table.insert(lines, box_bot(width))
  open_overlay(lines, 3000)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQLevel",  2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQTitle",  4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- Show a streak-break notification (auto-dismisses after 5 s).
-- info: { was = N, longest = N, missed = "YYYY-MM-DD" }
function M.show_streak_break(info)
  define_highlights()
  local width = 40
  local inner = width - 4
  local was     = info and info.was     or 0
  local longest = info and info.longest or 0
  local missed  = info and info.missed  or "yesterday"
  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("Streak broken", inner),
    box_blank(inner),
    box_row(string.format("  You had a %d-day streak.", was), inner),
    box_row("  Missed: " .. missed, inner),
    box_blank(inner),
    box_row(string.format("  Longest streak: %d days", longest), inner),
    box_row("  Start a new one today!", inner),
    box_blank(inner),
    box_bot(width),
  }
  open_overlay(lines, 5000)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQFail",   2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQStreak", 4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQMuted",  7, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- Show the AI coaching panel (auto-dismisses on any key).
-- text: plain string returned by ai.coach()
local _coach = { win = nil, buf = nil }
function M.show_coach(text)
  define_highlights()
  close_win(_coach.win)
  _coach.buf = make_scratch_buf()

  local width = math.min(vim.o.columns - 8, 64)
  local inner = width - 4

  -- Word-wrap the coaching text
  local wrapped = {}
  for _, paragraph in ipairs(vim.split(text or "", "\n", { plain = true })) do
    if paragraph == "" then
      table.insert(wrapped, "")
    else
      for _, wl in ipairs(wrap(paragraph, inner)) do
        table.insert(wrapped, wl)
      end
    end
  end

  local lines = { box_top(width), box_blank(inner),
                  box_center("AI COACH", inner), box_blank(inner) }
  for _, wl in ipairs(wrapped) do
    table.insert(lines, box_row(wl, inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("[any key to close]", inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(width))

  set_lines(_coach.buf, lines)

  local height = math.min(#lines, vim.o.lines - 6)
  local row = math.floor((vim.o.lines   - height) / 2)
  local col = math.floor((vim.o.columns - width)  / 2)
  _coach.win = vim.api.nvim_open_win(_coach.buf, true, {
    relative = "editor", row = row, col = col,
    width = width, height = height,
    style = "minimal", border = "none", zindex = 110, focusable = true,
  })

  local ns = vim.api.nvim_create_namespace("neoquest_coach")
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQTitle",  2, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQBorder", #lines - 1, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQMuted",  #lines - 3, 0, -1)

  -- Close on any keypress
  vim.api.nvim_buf_set_keymap(_coach.buf, "n", "<CR>",
    "", { noremap=true, silent=true,
          callback=function() close_win(_coach.win); _coach.win=nil end })
  for _, k in ipairs({"q","<Esc>","<Space>"}) do
    vim.api.nvim_buf_set_keymap(_coach.buf, "n", k,
      "", { noremap=true, silent=true,
            callback=function() close_win(_coach.win); _coach.win=nil end })
  end
end

-- Show a badge-earned notification (auto-dismisses after 3 s).
-- badge_def: table with .icon, .name, .desc fields (from badges.M.get()).
function M.show_badge(badge_def)
  define_highlights()
  local width = 36
  local inner = width - 4
  local icon  = badge_def and badge_def.icon or "★"
  local name  = badge_def and badge_def.name or "Badge"
  local desc  = badge_def and badge_def.desc or ""
  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("BADGE UNLOCKED", inner),
    box_blank(inner),
    box_center(icon .. "  " .. name, inner),
    box_blank(inner),
    box_center(desc, inner),
    box_blank(inner),
    box_bot(width),
  }
  open_overlay(lines, 3000)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQTitle",   2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQLevel",   4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQMuted",   6, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

function M.close_overlay()
  close_win(_overlay.win)
  _overlay.win = nil
  _overlay.buf = nil
end

-- ---------------------------------------------------------------------------
-- Dashboard
-- ---------------------------------------------------------------------------
--
-- Two-column layout at >=100 cols; stacks vertically below that.
-- All data read from the state argument (no direct file I/O here).

local CHAPTER_NAMES = {
  "Survival", "Motion", "Editing", "Text Objects",
  "Search & Replace", "Registers", "Macros", "Windows",
  "Your Plugins", "LSP", "Git", "Master",
}
-- Total missions per chapter (0 = dynamic)
local CHAPTER_TOTALS = { 4, 5, 5, 5, 5, 4, 4, 5, 0, 6, 5, 5 }

local function count_done(missions, ch)
  local done  = 0
  local total = CHAPTER_TOTALS[ch] or 0
  for i = 1, total do
    local mid = ch .. "." .. i
    if missions[mid] and missions[mid].completed then done = done + 1 end
  end
  return done, total
end

-- ASCII progress bar of `width` filled characters (block chars).
local function progress_bar(done, total, width)
  if total == 0 then return string.rep("·", width) end
  local filled = math.floor(done / total * width)
  return string.rep("█", filled) .. string.rep("░", width - filled)
end

-- Compute "this week" stats from sessions array.
local function week_stats(sessions)
  local cutoff = os.date("%Y-%m-%d", os.time() - 6 * 86400)
  local count, missions_done, total_keys, total_eff, eff_count = 0, 0, 0, 0, 0
  for _, s in ipairs(sessions) do
    if s.date and s.date >= cutoff then
      count         = count + 1
      missions_done = missions_done + (s.missions_completed or 0)
      total_keys    = total_keys    + (s.total_keystrokes   or 0)
      if s.avg_efficiency then
        total_eff  = total_eff  + s.avg_efficiency
        eff_count  = eff_count  + 1
      end
    end
  end
  local avg_eff = eff_count > 0 and math.floor(total_eff / eff_count) or 0
  return {
    sessions      = count,
    missions_done = missions_done,
    total_keys    = total_keys,
    avg_efficiency = avg_eff,
  }
end

-- Simple ASCII line chart (14 days, 5 rows).
-- Returns a list of strings, each exactly `width` chars wide.
local function efficiency_chart(sessions, width)
  -- Collect last 14 days
  local days = {}
  for d = 13, 0, -1 do
    local date = os.date("%Y-%m-%d", os.time() - d * 86400)
    days[#days + 1] = { date = date, eff = nil }
  end
  -- Map sessions to dates
  local by_date = {}
  for _, s in ipairs(sessions) do
    if s.date and s.avg_efficiency then
      by_date[s.date] = s.avg_efficiency
    end
  end
  for _, day in ipairs(days) do
    day.eff = by_date[day.date]
  end

  local ROWS      = 5
  local x_labels  = {}
  local plot_w    = math.min(#days, width - 6)  -- 6 chars for y-axis labels
  local col_step  = plot_w / #days

  -- Build a 2D grid (row × col) of characters
  local grid = {}
  for r = 1, ROWS do
    grid[r] = {}
    for c = 1, plot_w do grid[r][c] = " " end
  end

  -- Plot each data point
  local prev_col, prev_row = nil, nil
  for i, day in ipairs(days) do
    if day.eff then
      local col = math.floor((i - 1) * col_step) + 1
      local row = ROWS - math.floor(day.eff / 100 * (ROWS - 1)) -- top = 100%
      row = math.max(1, math.min(ROWS, row))
      grid[row][col] = "•"
      -- Draw a simple connector to the previous point
      if prev_col and prev_row then
        if prev_row == row then
          for c = prev_col + 1, col - 1 do
            if grid[row][c] == " " then grid[row][c] = "─" end
          end
        elseif prev_row < row then
          for r = prev_row + 1, row do
            if grid[r][prev_col] == " " then grid[r][prev_col] = "│" end
          end
        else
          for r = row + 1, prev_row do
            if grid[r][col] == " " then grid[r][col] = "│" end
          end
        end
      end
      prev_col, prev_row = col, row
    end
  end

  -- Render to strings
  local result = {}
  local y_labels = { "100%", " 80%", " 60%", " 40%", " 20%" }
  for r = 1, ROWS do
    local row_str = (y_labels[r] or "    ") .. " ┤"
    for c = 1, plot_w do
      row_str = row_str .. grid[r][c]
    end
    table.insert(result, row_str)
  end
  table.insert(result, "     └" .. string.rep("─", plot_w))

  -- X-axis date labels (just day numbers, spaced)
  local x_str = "      "
  for i, day in ipairs(days) do
    local col = math.floor((i - 1) * col_step) + 1
    local day_num = day.date:sub(-2)  -- last 2 chars = day
    if i == 1 or i % 2 == 0 then
      x_str = x_str .. day_num .. " "
    end
  end
  table.insert(result, x_str)

  return result
end

-- Build all lines for the dashboard.
local function dashboard_lines(state, width)
  local p      = state.player
  local inner  = width - 4
  local narrow = width < 100

  local progress = require("neoquest.progress").xp_progress(p.xp, p.level)
  local week     = week_stats(state.sessions or {})
  local level_str = LEVEL_DISPLAY[p.level] or p.level

  local lines = {}

  -- Header
  table.insert(lines, box_top(width))
  local header = fit(
    "  NEOQUEST DASHBOARD    " .. level_str .. "  XP " .. p.xp,
    inner)
  table.insert(lines, box_row(header, inner))
  table.insert(lines, box_divider(width))
  table.insert(lines, box_blank(inner))

  if narrow then
    -- ── Stacked layout ──────────────────────────────────────────────────────
    table.insert(lines, box_row("  CHAPTER PROGRESS", inner))
    table.insert(lines, box_blank(inner))
    for ch = 1, 12 do
      local done, total = count_done(state.missions, ch)
      local name  = CHAPTER_NAMES[ch] or ("Ch" .. ch)
      local bar   = total > 0 and progress_bar(done, total, 8) or "········"
      local label
      if total == 0 then
        label = string.format("  Ch%02d %-16s  [dynamic]", ch, name)
      elseif done == 0 and ch > 1 then
        label = string.format("  Ch%02d %-16s  🔒 locked", ch, name)
      else
        label = string.format("  Ch%02d %-16s  %s %d/%d",
          ch, name, bar, done, total)
      end
      table.insert(lines, box_row(label, inner))
    end
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_divider(width))
    table.insert(lines, box_blank(inner))

    table.insert(lines, box_row("  THIS WEEK", inner))
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_row(string.format("  Sessions       %d",   week.sessions),      inner))
    table.insert(lines, box_row(string.format("  Missions done  %d",   week.missions_done), inner))
    table.insert(lines, box_row(string.format("  Total keys     %d",   week.total_keys),    inner))
    table.insert(lines, box_row(string.format("  Avg efficiency %d%%", week.avg_efficiency),inner))
    table.insert(lines, box_row(string.format("  Streak         %d days 🔥", p.streak_days),inner))
  else
    -- ── Two-column layout ────────────────────────────────────────────────────
    -- Compute column widths
    local col_sep  = 2
    local col_w    = math.floor((inner - col_sep) / 2)
    local col_inner = col_w - 4  -- inside each sub-box

    local function two_col(left, right)
      return box_row(fit(left, col_w) .. string.rep(" ", col_sep) .. fit(right, col_w), inner)
    end

    -- Chapter rows + week stats rows — interleaved
    local ch_rows  = {}
    local wk_rows  = {}

    -- Chapter block header
    table.insert(ch_rows, fit("  ┌" .. string.rep("─", col_inner + 2) .. "┐", col_w))
    table.insert(ch_rows, fit("  │  CHAPTER PROGRESS" .. string.rep(" ", col_inner - 17) .. "│", col_w))
    table.insert(ch_rows, fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w))
    for ch = 1, 12 do
      local done, total = count_done(state.missions, ch)
      local name = CHAPTER_NAMES[ch] or ("Ch" .. ch)
      local bar  = total > 0 and progress_bar(done, total, 8) or "········"
      local entry
      if total == 0 then
        entry = string.format("  Ch%02d %-12s [dyn]", ch, name:sub(1, 12))
      elseif done == 0 and ch > 1 then
        entry = string.format("  Ch%02d %-12s locked", ch, name:sub(1, 12))
      else
        entry = string.format("  Ch%02d %-12s %s", ch, name:sub(1, 12), bar)
      end
      table.insert(ch_rows, fit("  │ " .. fit(entry, col_inner) .. " │", col_w))
    end
    table.insert(ch_rows, fit("  └" .. string.rep("─", col_inner + 2) .. "┘", col_w))

    -- Week stats block
    local ws = {
      "  ┌" .. string.rep("─", col_inner + 2) .. "┐",
      "  │  THIS WEEK" .. string.rep(" ", col_inner - 10) .. "│",
      "  │" .. string.rep(" ", col_inner + 2) .. "│",
      fit("  │  Sessions        " .. week.sessions,      col_w - 1) .. "│",
      fit("  │  Missions done   " .. week.missions_done, col_w - 1) .. "│",
      fit("  │  Total keys      " .. week.total_keys,    col_w - 1) .. "│",
      fit("  │  Avg efficiency  " .. week.avg_efficiency .. "%", col_w - 1) .. "│",
      fit("  │  Streak          " .. p.streak_days .. " days", col_w - 1) .. "│",
    }
    -- Pad to same height as chapter block
    while #ws < #ch_rows do
      table.insert(ws, fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w))
    end
    table.insert(ws, fit("  └" .. string.rep("─", col_inner + 2) .. "┘", col_w))
    if #ws < #ch_rows then
      while #ws < #ch_rows do
        table.insert(ws, string.rep(" ", col_w))
      end
    end

    local max_rows = math.max(#ch_rows, #ws)
    for i = 1, max_rows do
      local l = ch_rows[i] or string.rep(" ", col_w)
      local r = ws[i]      or string.rep(" ", col_w)
      table.insert(lines, two_col(l, r))
    end
  end

  -- ── Efficiency trend chart ───────────────────────────────────────────────
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_divider(width))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  KEYSTROKE EFFICIENCY TREND  (last 14 days)", inner))
  table.insert(lines, box_blank(inner))
  local chart = efficiency_chart(state.sessions or {}, inner - 2)
  for _, cl in ipairs(chart) do
    table.insert(lines, box_row("  " .. cl, inner))
  end
  table.insert(lines, box_blank(inner))

  -- ── Top mistakes + badges ────────────────────────────────────────────────
  table.insert(lines, box_divider(width))
  table.insert(lines, box_blank(inner))

  local ap = state.anti_pattern_totals or {}
  local mistakes = {
    { label = "Forgot `.` repeat",   count = ap.missed_dot   or 0 },
    { label = "Used arrow keys",      count = ap.arrow_keys   or 0 },
    { label = "Moved in insert mode", count = ap.insert_move  or 0 },
  }
  table.sort(mistakes, function(a, b) return a.count > b.count end)

  local badges = state.player.badges or {}
  local badge_icons = {
    survivor = "⚑", mover = "→", editor = "✎", surgeon = "✂",
    hunter = "⌖", archivist = "❑", automator = "⟳", architect = "▦",
    ["plugged_in"] = "⚡", diagnostician = "⊕", committer = "⎇",
    vimmaster = "★",
  }
  local badge_order = {
    "survivor","mover","editor","surgeon","hunter",
    "archivist","automator","architect","plugged_in",
    "diagnostician","committer","vimmaster",
  }

  if narrow then
    table.insert(lines, box_row("  TOP MISTAKES", inner))
    table.insert(lines, box_blank(inner))
    for i = 1, math.min(3, #mistakes) do
      local m = mistakes[i]
      table.insert(lines, box_row(
        string.format("  %d. %-25s ×%d", i, m.label, m.count), inner))
    end
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_row("  SKILL BADGES", inner))
    table.insert(lines, box_blank(inner))
    local badge_row_str = "  "
    local has_badge = {}
    for _, b in ipairs(badges) do has_badge[b] = true end
    for _, name in ipairs(badge_order) do
      local icon = badge_icons[name] or "?"
      badge_row_str = badge_row_str .. (has_badge[name] and ("[" .. icon .. "] ") or "[ ] ")
    end
    table.insert(lines, box_row(badge_row_str, inner))
  else
    local col_sep  = 2
    local col_w    = math.floor((inner - col_sep) / 2)
    local col_inner = col_w - 4

    local function two_col(l, r)
      return box_row(fit(l, col_w) .. string.rep(" ", col_sep) .. fit(r, col_w), inner)
    end

    -- Mistake rows
    local mk = {
      fit("  ┌" .. string.rep("─", col_inner + 2) .. "┐", col_w),
      fit("  │  TOP MISTAKES" .. string.rep(" ", col_inner - 12) .. "│", col_w),
      fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w),
    }
    for i = 1, 3 do
      local m = mistakes[i] or { label = "", count = 0 }
      table.insert(mk, fit(string.format("  │  %d. %-20s ×%d", i, m.label, m.count), col_w - 1) .. "│")
    end
    table.insert(mk, fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w))
    table.insert(mk, fit("  └" .. string.rep("─", col_inner + 2) .. "┘", col_w))

    -- Badge rows
    local has_badge = {}
    for _, b in ipairs(badges) do has_badge[b] = true end
    local bg = {
      fit("  ┌" .. string.rep("─", col_inner + 2) .. "┐", col_w),
      fit("  │  SKILL BADGES" .. string.rep(" ", col_inner - 12) .. "│", col_w),
      fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w),
    }
    local badges_per_row = math.floor(col_inner / 5)
    local badge_line = "  │  "
    local count_in_row = 0
    for _, name in ipairs(badge_order) do
      local icon = badge_icons[name] or "?"
      badge_line = badge_line .. (has_badge[name] and ("[" .. icon .. "] ") or "[ ] ")
      count_in_row = count_in_row + 1
      if count_in_row >= badges_per_row then
        table.insert(bg, fit(badge_line, col_w - 1) .. "│")
        badge_line = "  │  "
        count_in_row = 0
      end
    end
    if count_in_row > 0 then
      table.insert(bg, fit(badge_line, col_w - 1) .. "│")
    end
    while #bg < #mk do
      table.insert(bg, fit("  │" .. string.rep(" ", col_inner + 2) .. "│", col_w))
    end
    table.insert(bg, fit("  └" .. string.rep("─", col_inner + 2) .. "┘", col_w))

    for i = 1, math.max(#mk, #bg) do
      local l = mk[i] or string.rep(" ", col_w)
      local r = bg[i] or string.rep(" ", col_w)
      table.insert(lines, two_col(l, r))
    end
  end

  -- ── Footer ───────────────────────────────────────────────────────────────
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  [r] Resume  [s] Stats  [b] Battle  [q] Quit", inner))
  table.insert(lines, box_bot(width))
  return lines
end

function M.dashboard(state)
  define_highlights()
  state = state or require("neoquest.progress").load()
  close_win(_dashboard.win)

  _dashboard.buf = make_scratch_buf()
  vim.api.nvim_set_option_value("filetype", "neoquest", { buf = _dashboard.buf })

  local width  = math.min(90, vim.o.columns - 4)
  local lines  = dashboard_lines(state, width)
  set_lines(_dashboard.buf, lines)

  local height = math.min(#lines, vim.o.lines - 2)
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _dashboard.win = vim.api.nvim_open_win(_dashboard.buf, true, {
    relative = "editor",
    row      = row,
    col      = col,
    width    = width,
    height   = height,
    style    = "minimal",
    border   = "none",
    zindex   = 60,
    scroll   = true,
  })
  vim.api.nvim_set_option_value("wrap",          false, { win = _dashboard.win })
  vim.api.nvim_set_option_value("cursorline",    false, { win = _dashboard.win })

  -- Buffer-local keymaps (active only inside the dashboard)
  local map = function(key, action)
    vim.api.nvim_buf_set_keymap(_dashboard.buf, "n", key, action,
      { noremap = true, silent = true, nowait = true })
  end
  map("q",     "<cmd>lua require('neoquest.ui').close_dashboard()<CR>")
  map("<Esc>", "<cmd>lua require('neoquest.ui').close_dashboard()<CR>")
  map("r",     "<cmd>lua require('neoquest.engine').start()<CR>")
  map("s",     "<cmd>NeoQuest stats<CR>")
  map("b",     "<cmd>NeoQuest battle<CR>")

  -- Refresh on BufEnter (e.g. after returning from a mission)
  vim.api.nvim_create_autocmd("BufEnter", {
    buffer  = _dashboard.buf,
    once    = false,
    callback = function()
      local fresh = require("neoquest.progress").load()
      set_lines(_dashboard.buf, dashboard_lines(fresh, width))
      M._apply_dashboard_highlights(_dashboard.buf, lines)
    end,
  })

  M._apply_dashboard_highlights(_dashboard.buf, lines)
end

function M._apply_dashboard_highlights(buf, lines)
  local ns = vim.api.nvim_create_namespace("neoquest_dashboard")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, l in ipairs(lines) do
    local ln = i - 1
    if l:match("NEOQUEST DASHBOARD") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQTitle",   ln, 0, -1)
    elseif l:match("CHAPTER PROGRESS") or l:match("THIS WEEK")
        or l:match("EFFICIENCY TREND") or l:match("TOP MISTAKES")
        or l:match("SKILL BADGES") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQSection", ln, 0, -1)
    elseif l:match("🔥") or l:match("Streak") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQStreak",  ln, 0, -1)
    elseif l:match("%[r%]") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQMuted",   ln, 0, -1)
    end
  end
end

function M.close_dashboard()
  close_win(_dashboard.win)
  _dashboard.win = nil
  _dashboard.buf = nil
end

-- ---------------------------------------------------------------------------
-- Stats screen (placeholder — full implementation in Phase 8)
-- ---------------------------------------------------------------------------

-- ---------------------------------------------------------------------------
-- Custom mission preview float
-- ---------------------------------------------------------------------------
-- Shows a generated mission for review. callback(true) = save, callback(false) = discard.

local _preview = { win = nil, buf = nil }

function M.preview_custom_mission(mission, callback)
  define_highlights()
  close_win(_preview.win)
  _preview.buf = make_scratch_buf()

  local width = math.min(vim.o.columns - 6, 70)
  local inner = width - 4

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("GENERATED MISSION PREVIEW", inner),
    box_blank(inner),
    box_row("  Title:    " .. (mission.title or ""), inner),
    box_row("  Filetype: " .. (mission.filetype or ""), inner),
    box_row("  Par:      " .. tostring(mission.par_keystrokes or "?") .. " keystrokes", inner),
    box_blank(inner),
    box_row("  SCENARIO", inner),
  }
  for _, wl in ipairs(wrap(mission.scenario or "", inner - 4)) do
    table.insert(lines, box_row("    " .. wl, inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  GOAL", inner))
  for _, wl in ipairs(wrap(mission.goal_description or "", inner - 4)) do
    table.insert(lines, box_row("    " .. wl, inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  SKILL: " .. (mission.new_skill or ""), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_divider(width))
  table.insert(lines, box_center("[y] Save and play · [n] Discard", inner))
  table.insert(lines, box_bot(width))

  set_lines(_preview.buf, lines)

  local height = math.min(#lines, vim.o.lines - 4)
  local row = math.floor((vim.o.lines   - height) / 2)
  local col = math.floor((vim.o.columns - width)  / 2)

  _preview.win = vim.api.nvim_open_win(_preview.buf, true, {
    relative = "editor", row = row, col = col,
    width = width, height = height,
    style = "minimal", border = "none", zindex = 95, focusable = true,
  })

  local ns = vim.api.nvim_create_namespace("neoquest_preview")
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQTitle",  2, 0, -1)
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQBorder", #lines - 1, 0, -1)

  local function close_preview()
    close_win(_preview.win)
    _preview.win = nil
  end

  vim.api.nvim_buf_set_keymap(_preview.buf, "n", "y", "", {
    noremap = true, silent = true,
    callback = function() close_preview(); callback(true) end,
  })
  for _, k in ipairs({ "n", "q", "<Esc>" }) do
    vim.api.nvim_buf_set_keymap(_preview.buf, "n", k, "", {
      noremap = true, silent = true,
      callback = function() close_preview(); callback(false) end,
    })
  end
end

-- ---------------------------------------------------------------------------
-- Stats screen  (4-tab full-screen float)
-- ---------------------------------------------------------------------------
-- Tabs: [1] Overview  [2] Missions  [3] Heatmap  [4] Records
-- Navigation: 1/2/3/4 or Tab/S-Tab to switch; q/Esc to close.

local _stats = { win = nil, buf = nil, tab = 1 }

local HEAT_HL = {
  [0] = "NQMuted",
  [1] = "NQBorder",
  [2] = "NQHint",
  [3] = "NQStreak",
  [4] = "NQSuccess",
}

local function stats_width()
  return math.min(vim.o.columns - 4, 90)
end

local function stats_tab_bar(active, width)
  local tabs = { "[1] Overview", "[2] Missions", "[3] Heatmap", "[4] Records" }
  local bar = "  "
  for i, t in ipairs(tabs) do
    bar = bar .. (i == active and ("» " .. t .. " «") or ("  " .. t .. "  "))
  end
  return fit(bar, width - 2)
end

-- Tab 1: Overview
local function stats_overview_lines(state, width)
  local s      = require("neoquest.stats")
  local t      = s.summary_totals(state)
  local inner  = width - 4
  local prog   = require("neoquest.progress")
  local px     = prog.xp_progress(state.player.xp, state.player.level)
  local lines  = {}

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  OVERVIEW", inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("  Level               %s", t.level), inner))
  table.insert(lines, box_row(string.format("  Total XP            %d", t.total_xp), inner))
  table.insert(lines, box_row(string.format("  XP Progress         %s", xp_bar(px)), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("  Missions completed  %d", t.missions_completed), inner))
  table.insert(lines, box_row(string.format("  Total keystrokes    %d", t.total_keystrokes), inner))
  table.insert(lines, box_row(string.format("  Average efficiency  %d%%", t.avg_efficiency), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("  Current streak      %d days", t.streak_days), inner))
  table.insert(lines, box_row(string.format("  Longest streak      %d days", t.longest_streak), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("  Badges earned       %d / 24", t.badges_earned), inner))
  table.insert(lines, box_row(string.format("  Sessions played     %d", t.session_count), inner))
  table.insert(lines, box_blank(inner))
  return lines
end

-- Tab 2: Mission breakdown table
local function stats_missions_lines(state, width)
  local s     = require("neoquest.stats")
  local rows  = s.mission_rows(state)
  local inner = width - 4
  local lines = {}

  -- header row
  table.insert(lines, box_blank(inner))
  local hdr = string.format("  %-6s  %-22s  %5s  %5s  %5s  %5s",
    "ID", "Title", "Keys", "Par", "Eff%", "Hints")
  table.insert(lines, box_row(hdr, inner))
  table.insert(lines, box_row(string.rep("─", math.min(inner, 58)), inner))

  for _, r in ipairs(rows) do
    local keys  = r.completed and tostring(r.best_keys   or "?") or "—"
    local eff   = r.completed and tostring(r.efficiency  or "?") or "—"
    local hints = r.completed and tostring(r.hints_used  or "0") or "—"
    local title = r.title:sub(1, 22)
    local row_str = string.format("  %-6s  %-22s  %5s  %5d  %5s  %5s",
      r.id, title, keys, r.par, eff, hints)
    table.insert(lines, box_row(row_str, inner))
  end

  table.insert(lines, box_blank(inner))
  return lines
end

-- Tab 3: Keyboard heatmap
local function stats_heatmap_lines(state, width)
  local s      = require("neoquest.stats")
  local hm     = s.heatmap_data(state)
  local layout = s.keyboard_layout()
  local inner  = width - 4
  local lines  = {}

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  KEYBOARD HEATMAP  (0=cold → 4=hot)", inner))
  table.insert(lines, box_blank(inner))

  local heat_chars = { [0]=" ", [1]="░", [2]="▒", [3]="▓", [4]="█" }
  for _, row_keys in ipairs(layout) do
    local row_str = "  "
    for _, k in ipairs(row_keys) do
      local level = hm[k] or 0
      row_str = row_str .. "[" .. (heat_chars[level] or " ") .. k .. "] "
    end
    table.insert(lines, box_row(row_str, inner))
    table.insert(lines, box_blank(inner))
  end

  -- Legend
  table.insert(lines, box_row("  Legend:  [ ] none  [░] low  [▒] mid  [▓] high  [█] top", inner))
  table.insert(lines, box_blank(inner))
  return lines
end

-- Tab 4: Personal records
local function stats_records_lines(state, width)
  local s     = require("neoquest.stats")
  local rec   = s.personal_records(state)
  local inner = width - 4
  local lines = {}

  local function row(label, value)
    return box_row(string.format("  %-32s %s", label, tostring(value)), inner)
  end
  local function maybe(t, field, fmt)
    if not t then return "—" end
    local v = t[field]
    return v and string.format(fmt or "%s", v) or "—"
  end

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  PERSONAL RECORDS", inner))
  table.insert(lines, box_blank(inner))

  local fk = rec.fastest_mission_keys
  table.insert(lines, row("Fastest mission (keys):",
    fk and (fk.value .. "  ·  " .. fk.mission .. "  ·  " .. fk.date) or "—"))

  local ft = rec.fastest_mission_time_ms
  table.insert(lines, row("Fastest mission (time):",
    ft and (string.format("%.1fs", ft.value / 1000) .. "  ·  " .. ft.mission) or "—"))

  table.insert(lines, box_blank(inner))
  table.insert(lines, row("Best efficiency:",
    rec.best_daily_efficiency > 0 and (rec.best_daily_efficiency .. "%") or "—"))
  table.insert(lines, row("Longest streak:",
    rec.longest_streak > 0 and (rec.longest_streak .. " days") or "—"))
  table.insert(lines, box_blank(inner))
  table.insert(lines, row("Longest session (missions):",
    rec.longest_session_missions > 0 and tostring(rec.longest_session_missions) or "—"))
  table.insert(lines, row("Most keys in one session:",
    rec.most_keys_one_session > 0 and tostring(rec.most_keys_one_session) or "—"))
  table.insert(lines, box_blank(inner))
  return lines
end

local function build_stats_lines(state, tab)
  define_highlights()
  local width = stats_width()
  local inner = width - 4

  local content
  if tab == 1 then
    content = stats_overview_lines(state, width)
  elseif tab == 2 then
    content = stats_missions_lines(state, width)
  elseif tab == 3 then
    content = stats_heatmap_lines(state, width)
  else
    content = stats_records_lines(state, width)
  end

  local lines = {}
  table.insert(lines, box_top(width))
  table.insert(lines, box_row("  NEOQUEST STATS    " .. stats_tab_bar(tab, width - 20), inner))
  table.insert(lines, box_divider(width))
  for _, l in ipairs(content) do table.insert(lines, l) end
  table.insert(lines, box_row("  [q] close  [Tab] next tab  [1][2][3][4] jump", inner))
  table.insert(lines, box_bot(width))
  return lines
end

local function render_stats(state, tab)
  if not (_stats.buf and vim.api.nvim_buf_is_valid(_stats.buf)) then return end
  local lines = build_stats_lines(state, tab)
  set_lines(_stats.buf, lines)

  -- Basic highlights
  local ns = vim.api.nvim_create_namespace("neoquest_stats")
  vim.api.nvim_buf_clear_namespace(_stats.buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQTitle",  1, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

function M.stats()
  define_highlights()
  local state = require("neoquest.progress").load()

  -- Close existing stats window
  close_win(_stats.win)
  _stats.tab = 1
  _stats.buf = make_scratch_buf()

  local width  = stats_width()
  local height = math.min(vim.o.lines - 4, 40)
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _stats.win = vim.api.nvim_open_win(_stats.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 90,
    focusable = true,
  })

  vim.api.nvim_set_option_value("scrolloff",   5,     { win = _stats.win })
  vim.api.nvim_set_option_value("cursorline",  false, { win = _stats.win })
  vim.api.nvim_set_option_value("wrap",        false, { win = _stats.win })

  render_stats(state, _stats.tab)

  -- Keymaps: close
  local function km(key, fn)
    vim.api.nvim_buf_set_keymap(_stats.buf, "n", key, "", {
      noremap = true, silent = true,
      callback = fn,
    })
  end

  local function switch_tab(n)
    _stats.tab = n
    render_stats(state, n)
  end

  km("q",   function() close_win(_stats.win); _stats.win = nil end)
  km("<Esc>", function() close_win(_stats.win); _stats.win = nil end)
  km("1",   function() switch_tab(1) end)
  km("2",   function() switch_tab(2) end)
  km("3",   function() switch_tab(3) end)
  km("4",   function() switch_tab(4) end)
  km("<Tab>",   function() switch_tab((_stats.tab % 4) + 1) end)
  km("<S-Tab>", function() switch_tab(((_stats.tab - 2) % 4) + 1) end)
end

return M
