-- ui.lua — All visual components for NeoQuest.
-- Every window/buffer is tracked so it can be refreshed or closed later.
-- Nothing here modifies game state; it only reads and renders.

local M = {}

-- Tracked floating windows
local _hud       = { win = nil, buf = nil }
local _brief     = { win = nil, buf = nil }
local _overlay   = { win = nil, buf = nil }
local _dashboard = { win = nil, buf = nil }
local _coach     = { win = nil, buf = nil }
local _preview   = { win = nil, buf = nil }
local _stats     = { win = nil, buf = nil, tab = 1 }
local _intro     = { win = nil, buf = nil }
local _select    = { win = nil, buf = nil }

-- ---------------------------------------------------------------------------
-- Highlight groups
-- ---------------------------------------------------------------------------

local _hl_defined = false

local function define_highlights()
  if _hl_defined then return end
  _hl_defined = true
  local hl = vim.api.nvim_set_hl
  -- Core palette (Catppuccin-compatible; also works on most dark themes)
  hl(0, "NQTitle",   { fg = "#f5c2e7", bold = true })   -- pink   — game title
  hl(0, "NQLevel",   { fg = "#cba6f7", bold = true })   -- mauve  — level / rank
  hl(0, "NQXPBar",   { fg = "#a6e3a1" })                -- green  — XP fill bar
  hl(0, "NQBorder",  { fg = "#45475a" })                -- dim    — box borders
  hl(0, "NQSuccess", { fg = "#a6e3a1", bold = true })   -- green  — success text
  hl(0, "NQFail",    { fg = "#f38ba8", bold = true })   -- red    — fail text
  hl(0, "NQHint",    { fg = "#f9e2af" })                -- yellow — hints / tips
  hl(0, "NQMuted",   { fg = "#585b70" })                -- grey   — secondary info
  hl(0, "NQSection", { fg = "#89b4fa", bold = true })   -- blue   — section labels
  hl(0, "NQDone",    { fg = "#a6e3a1" })                -- green  — completed items
  hl(0, "NQLocked",  { fg = "#45475a" })                -- dim    — locked items
  hl(0, "NQStreak",  { fg = "#fab387" })                -- peach  — streak counter
  -- Extended palette (UX overhaul)
  hl(0, "NQAccent",  { fg = "#89dceb", bold = true })   -- sky    — key values
  hl(0, "NQRecord",  { fg = "#f9e2af", bold = true })   -- gold   — new records
  hl(0, "NQLogo",    { fg = "#cba6f7", bold = true })   -- mauve  — logo / brand
  hl(0, "NQChapter", { fg = "#74c7ec", bold = true })   -- sapph  — chapter names
  hl(0, "NQCombo",   { fg = "#fab387", bold = true })   -- peach  — combo counter
  hl(0, "NQDim",     { fg = "#313244" })                -- dark   — very quiet text
  hl(0, "NQActive",  { fg = "#89dceb", bold = true })   -- sky    — active mission
end

-- ---------------------------------------------------------------------------
-- Utility helpers
-- ---------------------------------------------------------------------------

local function make_scratch_buf()
  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("swapfile",  false,  { buf = buf })
  return buf
end

local function set_lines(buf, lines)
  vim.api.nvim_set_option_value("modifiable", true,  { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
end

local function close_win(win)
  if win and vim.api.nvim_win_is_valid(win) then
    vim.api.nvim_win_close(win, true)
  end
end

local function wrap(text, width)
  local lines, line = {}, ""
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

-- Display-width aware truncation (never splits multi-byte UTF-8 sequences).
local function truncate_display(s, max_w)
  if vim.fn.strdisplaywidth(s) <= max_w then return s end
  local out = ""
  local chars = vim.fn.strchars(s)
  for i = 0, chars - 1 do
    local ch = vim.fn.strcharpart(s, i, 1)
    if vim.fn.strdisplaywidth(out .. ch) > max_w then
      break
    end
    out = out .. ch
  end
  return out
end

-- Left-pad or right-truncate `s` to exactly `w` display columns.
local function fit(s, w)
  local dw = vim.fn.strdisplaywidth(s)
  if dw > w then
    local cut = truncate_display(s, w)
    local cut_w = vim.fn.strdisplaywidth(cut)
    return cut .. string.rep(" ", math.max(0, w - cut_w))
  end
  return s .. string.rep(" ", w - dw)
end

-- Center `s` within a field of `w` display columns.
local function center(s, w)
  local dw = vim.fn.strdisplaywidth(s)
  if dw >= w then return fit(s, w) end
  local pad = w - dw
  local l   = math.floor(pad / 2)
  return string.rep(" ", l) .. s .. string.rep(" ", pad - l)
end

-- Box drawing primitives
local function box_row(s, inner)    return "│ " .. fit(s, inner) .. " │"    end
local function box_center(s, inner) return "│ " .. center(s, inner) .. " │" end
local function box_blank(inner)     return "│" .. string.rep(" ", inner + 2) .. "│" end
local function box_top(w)     return "╭" .. string.rep("─", w - 2) .. "╮" end
local function box_bot(w)     return "╰" .. string.rep("─", w - 2) .. "╯" end
local function box_divider(w) return "├" .. string.rep("─", w - 2) .. "┤" end

-- Filled efficiency bar:  "███████░░░░  73%"  total `width` chars including label
local function eff_bar(pct, width)
  local label = string.format(" %3d%%", pct)
  local bar_w = width - #label
  if bar_w < 1 then return label end
  local filled = math.floor(pct / 100 * bar_w)
  return string.rep("█", filled) .. string.rep("░", bar_w - filled) .. label
end

-- ---------------------------------------------------------------------------
-- Constants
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

-- Centered logo lines (padded to 32 chars — used inside dashboard)
local LOGO = {
  "⚔  N E O Q U E S T  ⚔",
  "  Terminal  Vim  RPG   ",
}

local CHAPTER_THEMES = {
  [1]  = "You just SSHed into a prod server. Vim is the only editor. Survive.",
  [2]  = "A codebase review — move fast without touching the mouse.",
  [3]  = "Refactor a small config file under time pressure.",
  [4]  = "Edit a JSON API response — change values without retyping structure.",
  [5]  = "You inherited a legacy codebase. Rename everything.",
  [6]  = "Multi-clipboard like a professional. Copy 3 things simultaneously.",
  [7]  = "50 repetitive edits in a CSV. Do it in under 5 keystrokes.",
  [8]  = "Juggling 4 files at once during a debugging session.",
  [9]  = "Your plugins, your workflow. Personalized to your setup.",
  [10] = "Navigate and refactor a real codebase using LSP.",
  [11] = "A full feature branch workflow without leaving Neovim.",
  [12] = "Real-world compound scenarios. No new skills — just mastery.",
}

local CHAPTER_SKILLS = {
  [1]  = { ":q!", ":wq", "i", "<Esc>", "h j k l", "r" },
  [2]  = { "w", "b", "e", "gg", "G", "0", "$", "f", "F", "t", "T", "{", "}", "%" },
  [3]  = { "x", "dd", "yy", "p", "P", "o", "O", "a", "A", "u", "<C-r>", "." },
  [4]  = { 'ci"', 'ca"', "di{", "da{", "cit", "dat", "ciw", "daw" },
  [5]  = { "/", "?", "n", "N", "*", "#", ":%s/old/new/gc", ":g/pattern/d" },
  [6]  = { '"ayy', '"ap', '"+y', '"+p', ":reg", '"0p' },
  [7]  = { "qa  q", "@a", "@@", "5@a", "qA" },
  [8]  = { ":sp", ":vsp", "<C-w>hjkl", ":bn  :bp  :ls", ":tabnew  gt  gT" },
  [9]  = { "Your plugin keymaps — personalized!" },
  [10] = { "gd", "gr", "K", "<leader>rn", "<leader>ca", "[d  ]d" },
  [11] = { ":Git status  :Git diff", ":Git blame", "]c  [c" },
  [12] = { "Your entire skill tree — no safety net." },
}

local FAIL_MESSAGES = {
  "You had the right idea — almost there.",
  "So close! Give it one more shot.",
  "The Vim gods believe in you.",
  "Every Vimmaster started exactly where you are.",
  "Think in motions, not characters.",
  "One more try — you've got this!",
  "Hint: bigger motions mean fewer keystrokes.",
  "Pro move incoming — you can feel it.",
  "You're getting faster. Keep going!",
  "Even Bram Moolenaar had to learn this once.",
}

-- ---------------------------------------------------------------------------
-- XP / level display helpers
-- ---------------------------------------------------------------------------

-- 10-block XP progress bar, e.g. "▓▓▓▓▓░░░░░  52%"
local function xp_bar(progress)
  local blocks = math.floor(progress.pct / 10)
  return string.rep("▓", blocks) .. string.rep("░", 10 - blocks)
    .. string.format("  %d%%", progress.pct)
end

-- ---------------------------------------------------------------------------
-- HUD (top-right always-visible float)
-- ---------------------------------------------------------------------------
--
-- ╭──────────────────────────────────────╮
-- │ NeoQuest  ★★★☆☆ Journeyman          │
-- │ Ch03 · Mission 4   ★DAILY            │
-- │ XP ▓▓▓▓▓░░░░░  52%  4,820           │
-- │ Keys: 6 / Par: 8   Hints: ●●●        │
-- ╰──────────────────────────────────────╯

local HUD_WIDTH = 40

local function hud_lines(state)
  local p       = state.player
  local prog    = require("neoquest.progress").xp_progress(p.xp, p.level)
  local inner   = HUD_WIDTH - 4

  local level_str = LEVEL_DISPLAY[p.level] or p.level

  local mission_str
  if state._active_chapter and state._active_mission_index then
    mission_str = string.format("Ch%02d · Mission %d",
      state._active_chapter, state._active_mission_index)
    if state._is_daily then mission_str = mission_str .. "  ★ DAILY" end
  else
    mission_str = "No active mission"
  end

  local hints_left = state._hints_left or 3
  local par        = state._par_keystrokes or 0
  local keys_used  = state._keys_used or 0
  local combo      = state._combo or 0
  local hint_dots  = string.rep("●", hints_left) .. string.rep("○", 3 - hints_left)

  local xp_line = string.format("XP %s  %s",
    xp_bar(prog), vim.fn.printf("%d", p.xp))

  local info_line
  if par > 0 then
    info_line = string.format("Keys: %d / Par: %d   Hints: %s",
      keys_used, par, hint_dots)
  else
    info_line = string.format("Hints: %s", hint_dots)
  end

  local lines = {
    box_top(HUD_WIDTH),
    box_row("NeoQuest  " .. level_str, inner),
    box_row(mission_str, inner),
    box_row(xp_line, inner),
    box_row(info_line, inner),
  }
  if combo >= 2 then
    table.insert(lines,
      box_row(string.format("COMBO ×%d  🔥  +%d XP bonus", combo, combo * 10), inner))
  end
  table.insert(lines, box_bot(HUD_WIDTH))
  return lines
end

local function apply_hud_highlights(buf, has_combo)
  local ns = vim.api.nvim_create_namespace("neoquest_hud")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQTitle",   1, 2, 10)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQLevel",   1, 12, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQXPBar",   3, 2, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQAccent",  4, 2, -1)
  local bot_idx = has_combo and 6 or 5
  if has_combo then
    vim.api.nvim_buf_add_highlight(buf, ns, "NQCombo", 5, 0, -1)
  end
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder", bot_idx, 0, -1)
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
    relative  = "editor",
    anchor    = "NE",
    row       = 1,
    col       = vim.o.columns - 1,
    width     = HUD_WIDTH,
    height    = #lines,
    style     = "minimal",
    border    = "none",
    zindex    = 50,
    focusable = false,
  })
  vim.api.nvim_set_option_value("winblend", 0, { win = _hud.win })
  apply_hud_highlights(_hud.buf, (state._combo or 0) >= 2)
end

function M.update_hud(state)
  if not (_hud.buf and vim.api.nvim_buf_is_valid(_hud.buf)) then
    M.open_hud(state)
    return
  end
  local lines = hud_lines(state)
  set_lines(_hud.buf, lines)
  if _hud.win and vim.api.nvim_win_is_valid(_hud.win) then
    vim.api.nvim_win_set_height(_hud.win, #lines)
  end
  apply_hud_highlights(_hud.buf, (state._combo or 0) >= 2)
end

function M.close_hud()
  close_win(_hud.win)
  _hud.win = nil
  _hud.buf = nil
end

-- ---------------------------------------------------------------------------
-- Mission Brief (left-column float, read-only)
-- ---------------------------------------------------------------------------
--
-- ╭────────────────────────────────────────────────────╮
-- │ MISSION 3.5 · The Repeater  (attempt 2)            │
-- ├────────────────────────────────────────────────────┤
-- │                                                    │
-- │ SCENARIO                                           │
-- │ You're cleaning up a config file. Five lines all   │
-- │ need the same trailing comma.                      │
-- │                                                    │
-- │ GOAL                                               │
-- │ All 5 lines end with ","                           │
-- │                                                    │
-- │ Par: 8 keys   Best: 11 keys                        │
-- │                                                    │
-- │ HINT  [<leader>? to reveal]                        │
-- │ ░░░░░░░░░░░░░░░░░░░░░░░░░░░░                       │
-- │                                                    │
-- ╰────────────────────────────────────────────────────╯

local BRIEF_WIDTH = 54

local function brief_lines(mission, state)
  local inner = BRIEF_WIDTH - 4

  -- Attempt counter + personal best from saved state
  local mission_rec = state and state.missions and state.missions[mission.id]
  local attempt_num = mission_rec and (#(mission_rec.attempts or {}) + 1) or 1
  local best_keys   = mission_rec and mission_rec.best_keystrokes

  local title = "MISSION " .. mission.id .. " · " .. mission.title
  if attempt_num > 1 then
    title = title .. "  (attempt " .. attempt_num .. ")"
  end

  local lines = {
    box_top(BRIEF_WIDTH),
    box_row(title, inner),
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

  -- Par + personal best line
  local par_line = string.format("Par: %d keys", mission.par_keystrokes or 0)
  if best_keys then
    par_line = par_line .. string.format("   Your best: %d keys", best_keys)
  end
  table.insert(lines, box_row(par_line, inner))

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("HINT  [<leader>? to reveal]", inner))
  table.insert(lines, box_row(string.rep("░", math.min(inner - 2, 30)), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(BRIEF_WIDTH))
  return lines
end

-- state is optional — when provided, shows attempt number and personal best.
function M.open_mission_brief(mission, state)
  define_highlights()
  close_win(_brief.win)

  _brief.buf = make_scratch_buf()
  vim.api.nvim_set_option_value("filetype", "neoquest", { buf = _brief.buf })
  local lines = brief_lines(mission, state)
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
  vim.api.nvim_set_option_value("winblend", 0, { win = _brief.win })

  local ns = vim.api.nvim_create_namespace("neoquest_brief")
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQTitle",   1, 2, -1)
  for i, l in ipairs(lines) do
    local content = l:match("^│ (.-)%s*│$") or ""
    if content == "SCENARIO" or content == "GOAL" or content == "CONSTRAINT" then
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQSection", i - 1, 0, -1)
    elseif content:match("^HINT") then
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQHint", i - 1, 0, -1)
    elseif content:match("^Par:") then
      vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQAccent", i - 1, 0, -1)
    end
  end
  vim.api.nvim_buf_add_highlight(_brief.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- Replace the hint placeholder line with revealed text.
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
-- Overlay: centered float, auto-dismiss
-- ---------------------------------------------------------------------------

local function open_overlay(lines, dismiss_ms)
  close_win(_overlay.win)
  _overlay.buf = make_scratch_buf()
  set_lines(_overlay.buf, lines)

  local width  = math.min(vim.fn.strdisplaywidth(lines[1] or ""), math.max(10, vim.o.columns - 2))
  local height = math.min(#lines, math.max(3, vim.o.lines - 2))
  local row    = math.max(0, math.floor((vim.o.lines   - height) / 2))
  local col    = math.max(0, math.floor((vim.o.columns - width)  / 2))

  _overlay.win = vim.api.nvim_open_win(_overlay.buf, false, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 100,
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

-- ---------------------------------------------------------------------------
-- Success screen
-- ---------------------------------------------------------------------------
--
-- result fields: keystrokes, par, beat_par, efficiency, xp_gained, total_xp,
--   new_skill, speed_bonus, combo_bonus, daily_bonus,
--   is_keys_record, is_time_record  (optional — set by engine)

function M.show_success(result)
  define_highlights()
  local width = 40
  local inner = width - 4

  local efficiency = result.efficiency or 0
  local bar        = eff_bar(efficiency, inner - 14)  -- leave room for label prefix

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("✓  MISSION COMPLETE", inner),
    box_blank(inner),
    box_row(string.format("Keystrokes:   %d", result.keystrokes), inner),
    box_row(string.format("Par:          %d", result.par),        inner),
    box_row("Efficiency:   " .. bar,                              inner),
    box_blank(inner),
  }

  -- Record badges
  if result.is_keys_record then
    table.insert(lines, box_center("⚑  NEW RECORD — fewest keystrokes!", inner))
  end
  if result.is_time_record then
    table.insert(lines, box_center("⚑  NEW RECORD — fastest time!", inner))
  end
  if result.is_keys_record or result.is_time_record then
    table.insert(lines, box_blank(inner))
  end

  -- Bonuses
  if result.beat_par then
    table.insert(lines,
      box_row(string.format("⚡ Speed bonus!       +%d XP", result.speed_bonus or 20), inner))
  end
  if result.combo_bonus and result.combo_bonus > 0 then
    table.insert(lines,
      box_row(string.format("🔥 Combo ×%d bonus!   +%d XP",
        math.max(2, math.floor(result.combo_bonus / 10)), result.combo_bonus), inner))
  end
  if result.daily_bonus and result.daily_bonus > 0 then
    table.insert(lines,
      box_row(string.format("★  Daily bonus!      +%d XP", result.daily_bonus), inner))
  end

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("XP gained:    +%d", result.xp_gained),  inner))
  table.insert(lines, box_row(string.format("Total XP:      %d", result.total_xp),   inner))

  if result.new_skill and result.new_skill ~= "" then
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_center("New skill unlocked:", inner))
    table.insert(lines, box_center("「 " .. result.new_skill .. " 」", inner))
  end

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(width))

  open_overlay(lines, 3500)

  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  0,          0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQSuccess", 2,          0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQXPBar",   6,          0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  #lines - 1, 0, -1)
  for i, l in ipairs(lines) do
    if l:match("NEW RECORD") then
      vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQRecord", i - 1, 0, -1)
    elseif l:match("bonus") or l:match("Combo") then
      vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQHint",   i - 1, 0, -1)
    elseif l:match("New skill") or l:match("「") then
      vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQLevel",  i - 1, 0, -1)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Fail screen
-- ---------------------------------------------------------------------------

function M.show_fail(reason)
  define_highlights()
  local width   = 38
  local inner   = width - 4
  local encourage = FAIL_MESSAGES[(os.time() % #FAIL_MESSAGES) + 1]

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("✗  NOT QUITE", inner),
    box_blank(inner),
    box_center(encourage, inner),
    box_blank(inner),
  }
  if reason and reason ~= "" then
    for _, wl in ipairs(wrap(reason, inner)) do
      table.insert(lines, box_row(wl, inner))
    end
    table.insert(lines, box_blank(inner))
  end
  table.insert(lines, box_row("  <leader>?    Reveal a hint  (−10 XP)", inner))
  table.insert(lines, box_row("  <leader>nq   Skip this mission", inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(width))

  open_overlay(lines, 3000)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQFail",   2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQMuted",  4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQHint",   #lines - 4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQMuted",  #lines - 3, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- ---------------------------------------------------------------------------
-- Level-up overlay
-- ---------------------------------------------------------------------------

function M.show_level_up(old_level, new_level, unlocked_chapter)
  define_highlights()
  local width = 38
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

-- ---------------------------------------------------------------------------
-- Streak-break overlay
-- ---------------------------------------------------------------------------

function M.show_streak_break(info)
  define_highlights()
  local width   = 42
  local inner   = width - 4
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
    box_row(string.format("  Longest ever: %d days", longest), inner),
    box_row("  Build a new one — starting today!", inner),
    box_blank(inner),
    box_bot(width),
  }
  open_overlay(lines, 5000)
  local ns = vim.api.nvim_create_namespace("neoquest_overlay")
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQFail",   2, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQStreak", 4, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQMuted",  7, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQHint",   8, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder", #lines - 1, 0, -1)
end

-- ---------------------------------------------------------------------------
-- Badge overlay
-- ---------------------------------------------------------------------------

function M.show_badge(badge_def)
  define_highlights()
  local width = 38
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
  vim.api.nvim_buf_add_highlight(_overlay.buf, ns, "NQBorder",  #lines - 1, 0, -1)
end

function M.close_overlay()
  close_win(_overlay.win)
  _overlay.win = nil
  _overlay.buf = nil
end

-- ---------------------------------------------------------------------------
-- AI Coach panel
-- ---------------------------------------------------------------------------

function M.show_coach(text)
  define_highlights()
  close_win(_coach.win)
  _coach.buf = make_scratch_buf()

  local width = math.min(vim.o.columns - 8, 66)
  local inner = width - 4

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

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center("⚡  AI COACH", inner),
    box_blank(inner),
  }
  for _, wl in ipairs(wrapped) do
    table.insert(lines, box_row(wl, inner))
  end
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  [q / <Esc> / <CR>] close", inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_bot(width))

  set_lines(_coach.buf, lines)

  local height = math.min(#lines, vim.o.lines - 6)
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _coach.win = vim.api.nvim_open_win(_coach.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 110,
    focusable = true,
  })

  local ns = vim.api.nvim_create_namespace("neoquest_coach")
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQTitle",  2, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQMuted",  #lines - 3, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_coach.buf, ns, "NQBorder", #lines - 1, 0, -1)

  local function dismiss() close_win(_coach.win); _coach.win = nil end
  for _, k in ipairs({ "q", "<Esc>", "<CR>", "<Space>" }) do
    vim.api.nvim_buf_set_keymap(_coach.buf, "n", k, "",
      { noremap = true, silent = true, callback = dismiss })
  end
end

-- ---------------------------------------------------------------------------
-- Toast — non-blocking slide-in notification (bottom-right)
-- ---------------------------------------------------------------------------

local _toast_stack = {}

function M.toast(msg, opts)
  define_highlights()
  opts = opts or {}
  local hl       = opts.hl or "NQHint"
  local duration = opts.duration or 2500
  local width    = math.min(#msg + 4, 50)
  local inner    = width - 4

  local buf = make_scratch_buf()
  set_lines(buf, { box_top(width), box_center(msg, inner), box_bot(width) })

  -- Stack from bottom-right; shift existing toasts up
  local base_row = vim.o.lines - 5
  for _, t in ipairs(_toast_stack) do
    if t.win and vim.api.nvim_win_is_valid(t.win) then
      local cfg = vim.api.nvim_win_get_config(t.win)
      vim.api.nvim_win_set_config(t.win, { row = cfg.row - 4, relative = "editor" })
    end
  end

  local win = vim.api.nvim_open_win(buf, false, {
    relative  = "editor",
    anchor    = "SE",
    row       = base_row,
    col       = vim.o.columns - 2,
    width     = width,
    height    = 3,
    style     = "minimal",
    border    = "none",
    zindex    = 200,
    focusable = false,
  })
  vim.api.nvim_set_option_value("winblend", 0, { win = win })

  local ns = vim.api.nvim_create_namespace("neoquest_toast")
  vim.api.nvim_buf_add_highlight(buf, ns, hl,         1, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(buf, ns, "NQBorder", 2, 0, -1)

  local entry = { win = win, buf = buf }
  table.insert(_toast_stack, entry)

  vim.defer_fn(function()
    close_win(win)
    -- Remove from stack
    for i, t in ipairs(_toast_stack) do
      if t == entry then table.remove(_toast_stack, i); break end
    end
  end, duration)
end

-- ---------------------------------------------------------------------------
-- Chapter Intro — full-screen float shown before a chapter's first mission
-- ---------------------------------------------------------------------------
--
-- ╭──────────────────────────────────────────────────────────────────────╮
-- │                                                                      │
-- │                  ── CHAPTER 3 · Editing Fundamentals ──              │
-- │                                                                      │
-- ├──────────────────────────────────────────────────────────────────────┤
-- │                                                                      │
-- │  THEME                                                               │
-- │  Refactor a small config file under time pressure.                   │
-- │                                                                      │
-- │  NEW SKILLS                                                          │
-- │  x  dd  yy  p  P  o  O  a  A  u  <C-r>  .                          │
-- │                                                                      │
-- │  MISSIONS IN THIS CHAPTER                                            │
-- │  3.1  Delete the current line from a YAML config                     │
-- │  3.2  Duplicate a function signature                                 │
-- │  ...                                                                 │
-- │                                                                      │
-- ├──────────────────────────────────────────────────────────────────────┤
-- │           Press <CR> to begin · <Esc> to cancel                      │
-- ╰──────────────────────────────────────────────────────────────────────╯

function M.chapter_intro(ch_num, state, callback)
  define_highlights()
  close_win(_intro.win)

  local chapters = require("neoquest.chapters")
  local info     = chapters.info(ch_num)
  if not info then
    if callback then callback() end
    return
  end

  local width = math.min(vim.o.columns - 6, 74)
  local inner = width - 4

  local ch = chapters.get(ch_num)
  local missions = ch and ch.missions or {}

  local theme  = CHAPTER_THEMES[ch_num]  or "A new challenge awaits."
  local skills = CHAPTER_SKILLS[ch_num]  or {}

  -- Skills line (join with spaces, wrap to inner width)
  local skills_joined = table.concat(skills, "  ")

  local lines = {
    box_top(width),
    box_blank(inner),
    box_center(string.format("── CHAPTER %d · %s ──", ch_num, info.title), inner),
    box_blank(inner),
    box_divider(width),
    box_blank(inner),
    box_row("THEME", inner),
  }
  for _, wl in ipairs(wrap(theme, inner)) do
    table.insert(lines, box_row(wl, inner))
  end
  table.insert(lines, box_blank(inner))

  if #skills > 0 then
    table.insert(lines, box_row("NEW SKILLS", inner))
    for _, wl in ipairs(wrap(skills_joined, inner)) do
      table.insert(lines, box_row(wl, inner))
    end
    table.insert(lines, box_blank(inner))
  end

  if #missions > 0 then
    table.insert(lines, box_row("MISSIONS IN THIS CHAPTER", inner))
    for _, m in ipairs(missions) do
      local done = state and state.missions and state.missions[m.id] and
                   state.missions[m.id].completed
      local status = done and "✓" or " "
      table.insert(lines,
        box_row(string.format("  %s  %s  %s", status, m.id,
          (m.title or ""):sub(1, inner - 8)), inner))
    end
    table.insert(lines, box_blank(inner))
  end

  table.insert(lines, box_divider(width))
  table.insert(lines, box_center("Press <CR> to begin · <Esc> to cancel", inner))
  table.insert(lines, box_bot(width))

  _intro.buf = make_scratch_buf()
  set_lines(_intro.buf, lines)

  local height = math.min(#lines, vim.o.lines - 4)
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _intro.win = vim.api.nvim_open_win(_intro.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 80,
    focusable = true,
  })
  vim.api.nvim_set_option_value("wrap",      false, { win = _intro.win })
  vim.api.nvim_set_option_value("cursorline",false, { win = _intro.win })

  local ns = vim.api.nvim_create_namespace("neoquest_intro")
  vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQBorder",  0, 0, -1)
  vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQChapter", 2, 0, -1)
  vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQMuted",   #lines - 2, 0, -1)
  vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQBorder",  #lines - 1, 0, -1)
  for i, l in ipairs(lines) do
    local content = l:match("^│ (.-)%s*│$") or ""
    if content == "THEME" or content == "NEW SKILLS"
       or content == "MISSIONS IN THIS CHAPTER" then
      vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQSection", i - 1, 0, -1)
    elseif content:match("^  ✓") then
      vim.api.nvim_buf_add_highlight(_intro.buf, ns, "NQDone",  i - 1, 0, -1)
    end
  end

  local function dismiss(proceed)
    close_win(_intro.win)
    _intro.win = nil
    if callback then callback(proceed) end
  end
  vim.api.nvim_buf_set_keymap(_intro.buf, "n", "<CR>",  "",
    { noremap = true, silent = true, callback = function() dismiss(true)  end })
  vim.api.nvim_buf_set_keymap(_intro.buf, "n", "<Esc>", "",
    { noremap = true, silent = true, callback = function() dismiss(false) end })
  vim.api.nvim_buf_set_keymap(_intro.buf, "n", "q",     "",
    { noremap = true, silent = true, callback = function() dismiss(false) end })
end

-- ---------------------------------------------------------------------------
-- Chapter Select — navigable chapter picker
-- ---------------------------------------------------------------------------

function M.chapter_select(state, callback)
  define_highlights()
  close_win(_select.win)

  local chapters = require("neoquest.chapters")
  local all      = chapters.all_info()

  local width = math.min(vim.o.columns - 6, 66)
  local inner = width - 4

  local function build_lines(selected)
    local lines = {
      box_top(width),
      box_row("  CHAPTER SELECT", inner),
      box_divider(width),
      box_blank(inner),
    }
    for i, info in ipairs(all) do
      local done, total = 0, info.total
      if state and state.missions then
        for j = 1, total do
          local mid = info.id .. "." .. j
          if state.missions[mid] and state.missions[mid].completed then
            done = done + 1
          end
        end
      end

      local status_icon
      if total == 0 then
        status_icon = "◈"  -- dynamic
      elseif done == total and total > 0 then
        status_icon = "✓"
      elseif done > 0 then
        status_icon = "▶"
      else
        status_icon = "🔒"
      end

      local bar_str
      if total > 0 then
        local filled = math.floor(done / total * 8)
        bar_str = string.rep("█", filled) .. string.rep("░", 8 - filled)
          .. string.format("  %d/%d", done, total)
      else
        bar_str = "·········  dyn"
      end

      local cursor = i == selected and "▶ " or "  "
      local entry = string.format("%sCh%02d  %-20s  %s  %s",
        cursor, info.id, info.title:sub(1, 20), status_icon, bar_str)
      local hl = (i == selected) and "NQActive" or
                 (done == total and total > 0 and "NQDone" or
                 (done > 0 and "NQChapter" or "NQLocked"))
      table.insert(lines, { text = box_row(entry, inner), hl = hl })
    end
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_row("  [j/k] navigate  [CR] select  [Esc] cancel", inner))
    table.insert(lines, box_bot(width))
    return lines
  end

  local selected = 1
  _select.buf    = make_scratch_buf()
  vim.api.nvim_set_option_value("filetype", "neoquest", { buf = _select.buf })

  local function render()
    local raw_lines = build_lines(selected)
    -- Flatten to strings + collect hl positions
    local str_lines, hl_map = {}, {}
    for i, item in ipairs(raw_lines) do
      if type(item) == "table" then
        str_lines[i] = item.text
        hl_map[i]    = item.hl
      else
        str_lines[i] = item
      end
    end
    set_lines(_select.buf, str_lines)
    local ns = vim.api.nvim_create_namespace("neoquest_select")
    vim.api.nvim_buf_clear_namespace(_select.buf, ns, 0, -1)
    vim.api.nvim_buf_add_highlight(_select.buf, ns, "NQSection",  1, 0, -1)
    vim.api.nvim_buf_add_highlight(_select.buf, ns, "NQBorder",   0, 0, -1)
    vim.api.nvim_buf_add_highlight(_select.buf, ns, "NQBorder",   #str_lines - 1, 0, -1)
    vim.api.nvim_buf_add_highlight(_select.buf, ns, "NQMuted",    #str_lines - 2, 0, -1)
    for i, hl in pairs(hl_map) do
      vim.api.nvim_buf_add_highlight(_select.buf, ns, hl, i - 1, 0, -1)
    end
  end

  render()

  local n_chapters = #all
  local height     = math.min(n_chapters + 7, vim.o.lines - 4)
  local row        = math.floor((vim.o.lines   - height) / 2)
  local col        = math.floor((vim.o.columns - width)  / 2)

  _select.win = vim.api.nvim_open_win(_select.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 85,
    focusable = true,
  })
  vim.api.nvim_set_option_value("cursorline", false, { win = _select.win })

  local function km(key, fn)
    vim.api.nvim_buf_set_keymap(_select.buf, "n", key, "",
      { noremap = true, silent = true, callback = fn })
  end

  km("j", function()
    selected = selected % n_chapters + 1
    render()
  end)
  km("k", function()
    selected = (selected - 2) % n_chapters + 1
    render()
  end)
  km("<CR>", function()
    close_win(_select.win); _select.win = nil
    if callback then callback(all[selected].id) end
  end)
  km("<Esc>", function() close_win(_select.win); _select.win = nil end)
  km("q",     function() close_win(_select.win); _select.win = nil end)
end

-- ---------------------------------------------------------------------------
-- Dashboard
-- ---------------------------------------------------------------------------

local CHAPTER_NAMES = {
  "Survival", "Motion", "Editing", "Text Objects",
  "Search & Replace", "Registers", "Macros", "Windows",
  "Your Plugins", "LSP", "Git", "Master",
}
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

local function progress_bar(done, total, width)
  if total == 0 then return string.rep("·", width) end
  local filled = math.floor(done / total * width)
  return string.rep("█", filled) .. string.rep("░", width - filled)
end

local function week_stats(sessions)
  local cutoff = os.date("%Y-%m-%d", os.time() - 6 * 86400)
  local count, mdone, tkeys, teff, effn = 0, 0, 0, 0, 0
  for _, s in ipairs(sessions) do
    if s.date and s.date >= cutoff then
      count = count + 1
      mdone = mdone + (s.missions_completed or 0)
      tkeys = tkeys + (s.total_keystrokes   or 0)
      if s.avg_efficiency then teff = teff + s.avg_efficiency; effn = effn + 1 end
    end
  end
  return {
    sessions       = count,
    missions_done  = mdone,
    total_keys     = tkeys,
    avg_efficiency = effn > 0 and math.floor(teff / effn) or 0,
  }
end

local function efficiency_chart(sessions, width)
  local days = {}
  for d = 13, 0, -1 do
    days[#days + 1] = { date = os.date("%Y-%m-%d", os.time() - d * 86400), eff = nil }
  end
  local by_date = {}
  for _, s in ipairs(sessions) do
    if s.date and s.avg_efficiency then by_date[s.date] = s.avg_efficiency end
  end
  for _, day in ipairs(days) do day.eff = by_date[day.date] end

  local ROWS   = 5
  local plot_w = math.min(#days, width - 6)
  local col_step = plot_w / #days
  local grid = {}
  for r = 1, ROWS do
    grid[r] = {}
    for c = 1, plot_w do grid[r][c] = " " end
  end

  local prev_col, prev_row = nil, nil
  for i, day in ipairs(days) do
    if day.eff then
      local col = math.floor((i - 1) * col_step) + 1
      local row = ROWS - math.floor(day.eff / 100 * (ROWS - 1))
      row = math.max(1, math.min(ROWS, row))
      grid[row][col] = "•"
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

  local result = {}
  local y_labels = { "100%", " 80%", " 60%", " 40%", " 20%" }
  for r = 1, ROWS do
    local row_str = (y_labels[r] or "    ") .. " ┤"
    for c = 1, plot_w do row_str = row_str .. grid[r][c] end
    table.insert(result, row_str)
  end
  table.insert(result, "     └" .. string.rep("─", plot_w))
  local x_str = "      "
  for i, day in ipairs(days) do
    if i == 1 or i % 2 == 0 then x_str = x_str .. day.date:sub(-2) .. " " end
  end
  table.insert(result, x_str)
  return result
end

-- Build all dashboard lines.
local function dashboard_lines(state, width)
  local p     = state.player
  local inner = width - 4
  local prog  = require("neoquest.progress").xp_progress(p.xp, p.level)
  local week  = week_stats(state.sessions or {})
  local badges_count = #(p.badges or {})

  local lines = {}

  -- ── Logo header ──────────────────────────────────────────────────────────
  table.insert(lines, box_top(width))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_center(LOGO[1], inner))
  table.insert(lines, box_center(LOGO[2], inner))
  table.insert(lines, box_center("New to Vim? Press v for guided practice.   [r] Resume   [q] Quit", inner))
  table.insert(lines, box_blank(inner))

  -- ── Stats bar ─────────────────────────────────────────────────────────────
  table.insert(lines, box_divider(width))
  local level_str = LEVEL_DISPLAY[p.level] or p.level
  local stats_bar = string.format("  %s   XP %s   🔥 %d-day streak   %d badges",
    level_str, xp_bar(prog), p.streak_days, badges_count)
  table.insert(lines, box_row(stats_bar, inner))
  table.insert(lines, box_divider(width))

  -- ── NOW PLAYING + THIS WEEK (two-column) ──────────────────────────────────
  table.insert(lines, box_blank(inner))
  local col_w  = math.floor((inner - 2) / 2)

  -- Find active/next mission for NOW PLAYING
  local now_lines = {}
  local prog_mod  = require("neoquest.progress")
  for ch_num = 1, 12 do
    for j = 1, (CHAPTER_TOTALS[ch_num] or 0) do
      local mid = ch_num .. "." .. j
      if not (state.missions[mid] and state.missions[mid].completed) then
        table.insert(now_lines, fit("  Ch" .. string.format("%02d", ch_num)
          .. " · Mission " .. j, col_w))
        local ch_info = require("neoquest.chapters").info(ch_num)
        if ch_info then
          table.insert(now_lines, fit("  " .. ch_info.title:sub(1, col_w - 2), col_w))
        end
        goto done_search
      end
    end
  end
  ::done_search::

  local wk = {
    fit(string.format("  Sessions:      %d",   week.sessions),      col_w),
    fit(string.format("  Missions done: %d",   week.missions_done), col_w),
    fit(string.format("  Avg eff:       %d%%", week.avg_efficiency),col_w),
    fit(string.format("  Total keys:    %d",   week.total_keys),    col_w),
  }

  local left_head  = fit("  NOW PLAYING", col_w)
  local right_head = fit("  THIS WEEK",   col_w)
  table.insert(lines, box_row(left_head .. "  " .. right_head, inner))
  table.insert(lines, box_row(
    fit(string.rep("─", col_w - 2), col_w) .. "  " ..
    fit(string.rep("─", col_w - 2), col_w), inner))

  local max_rows = math.max(#now_lines, #wk)
  for i = 1, max_rows do
    local l = now_lines[i] or string.rep(" ", col_w)
    local r = wk[i]        or string.rep(" ", col_w)
    table.insert(lines, box_row(l .. "  " .. r, inner))
  end
  table.insert(lines, box_row(
    "  [r] resume" .. string.rep(" ", col_w - 12) ..
    "  [s] stats" .. string.rep(" ", col_w - 11), inner))

  -- ── Chapter grid (2-col, 6 rows) ──────────────────────────────────────────
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_divider(width))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  CHAPTER PROGRESS", inner))
  table.insert(lines, box_blank(inner))

  -- Determine first "active" chapter (first with done < total and done > 0,
  -- or first not started after the last completed chapter)
  local active_ch = 1
  for ch = 1, 12 do
    local done, total = count_done(state.missions, ch)
    if total > 0 and done < total then active_ch = ch; break end
  end

  for row_idx = 0, 5 do
    local ch_left  = row_idx + 1
    local ch_right = row_idx + 7

    local function chapter_entry(ch, cw)
      local done, total = count_done(state.missions, ch)
      local name = (CHAPTER_NAMES[ch] or "Ch" .. ch):sub(1, 12)
      local icon
      if total == 0 then
        icon = "◈"
      elseif done == total then
        icon = "✓"
      elseif ch == active_ch then
        icon = "▶"
      else
        icon = "🔒"
      end
      local bar = progress_bar(done, total, 8)
      if total == 0 then bar = "········" end
      local count_str = total > 0 and string.format("%d/%d", done, total) or "dyn"
      return fit(string.format("  %s Ch%02d %-12s %s %s",
        icon, ch, name, bar, count_str), cw)
    end

    local l = chapter_entry(ch_left,  col_w)
    local r = chapter_entry(ch_right, col_w)
    table.insert(lines, box_row(l .. "  " .. r, inner))
  end

  -- ── Efficiency trend chart ─────────────────────────────────────────────────
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_divider(width))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  KEYSTROKE EFFICIENCY  (last 14 days)", inner))
  table.insert(lines, box_blank(inner))
  local chart = efficiency_chart(state.sessions or {}, inner - 2)
  for _, cl in ipairs(chart) do
    table.insert(lines, box_row("  " .. cl, inner))
  end
  table.insert(lines, box_blank(inner))

  -- ── Anti-pattern top mistakes ──────────────────────────────────────────────
  local ap = state.anti_pattern_totals or {}
  local mistakes = {
    { label = "Forgot `.` repeat",   count = ap.missed_dot  or 0 },
    { label = "Used arrow keys",     count = ap.arrow_keys  or 0 },
    { label = "Moved in insert mode",count = ap.insert_move or 0 },
  }
  table.sort(mistakes, function(a, b) return a.count > b.count end)
  if mistakes[1].count > 0 then
    table.insert(lines, box_divider(width))
    table.insert(lines, box_blank(inner))
    table.insert(lines, box_row("  TOP ANTI-PATTERNS", inner))
    table.insert(lines, box_blank(inner))
    for i, m in ipairs(mistakes) do
      if m.count > 0 then
        table.insert(lines, box_row(
          string.format("  %d. %-28s ×%d", i, m.label, m.count), inner))
      end
    end
    table.insert(lines, box_blank(inner))
  end

  -- ── Footer ────────────────────────────────────────────────────────────────
  table.insert(lines, box_divider(width))
  table.insert(lines, box_row(
    "  [e] Engineering  [r] Resume  [c] Chapters  [s] Stats  [q] Quit", inner))
  table.insert(lines, box_bot(width))
  return lines
end

-- A key-by-key simulation. Only fixed lesson data reaches the display.
-- In particular, the quit exercise never forwards text to the command line.
function M.basics()
  local from_dashboard = vim.api.nvim_get_current_buf() == _dashboard.buf
  define_highlights()
  local api = vim.api
  local buf = make_scratch_buf()
  vim.bo[buf].modeline = false
  local width, height = vim.o.columns - 2, vim.o.lines - 3
  local win = api.nvim_open_win(buf, true, {
    relative = "editor", style = "minimal", border = "rounded", zindex = 80,
    width = width, height = height, row = 0, col = 0,
  })
  vim.wo[win].wrap = false
  vim.wo[win].fillchars = "eob: "
  local ns = api.nvim_create_namespace("neoquest_basics")
  local steps = {
    -- key, mode, lesson, instruction, row, column
    {"j", "NORMAL", "Move vertically", "Press j to move down one row.", 1, 2},
    {"k", "NORMAL", "Move vertically", "Press k to go back up.", 2, 2},
    {"h", "NORMAL", "Move sideways", "Press h to move left.", 1, 2},
    {"l", "NORMAL", "Move sideways", "Press l to move right.", 1, 1},
    {"l", "NORMAL", "Reach the star", "Move right once more with l.", 1, 2},
    {"j", "NORMAL", "Reach the star", "Move down onto the star with j.", 1, 3},
    {"x", "NORMAL", "Delete a character", "Press x to delete the star under the cursor.", 2, 3},
    {"i", "NORMAL", "Repair the word", "Press i to insert text before the cursor.", 2, 3},
    {"t", "INSERT", "Repair the word", "Type t to turn cas into cats.", 2, 3},
    {"Esc", "INSERT", "Return to Normal", "Press Esc to stop typing and use commands again.", 2, 4},
    {":", "NORMAL", "Exit practice", "Press : to open the command line.", 2, 3},
    {"q", "COMMAND", "Exit practice", "Type q for quit. Unsaved changes usually block it.", 2, 3},
    {"!", "COMMAND", "Exit practice", "Add ! only when you want to discard your edits.", 2, 3},
    {"Enter", "COMMAND", "Exit practice", "Press Enter to simulate quitting without saving.", 2, 3},
  }
  local modes = {
    NORMAL = "Keys are commands. The brackets mark your cursor.",
    INSERT = "Letters become text. Esc returns to Normal mode.",
    COMMAND = "Enter runs a command. Here it is only a simulation.",
  }
  local index = 1
  local function draw(missed)
    local step = steps[index]
    local lines = {
      "  N E O Q U E S T     /     VIM BASICS                      Offline",
      "", ("  %02d / %02d    %s"):format(math.min(index, #steps), #steps,
        step and step[3] or "Ready for your first quest"),
      "", "  " .. (step and step[2] or "NORMAL") .. "   " ..
        (step and modes[step[2]] or "You moved, edited and practised quitting."),
      "", "", "", "", "", "", "", "", "",
      "  Backspace to restart     Shift + q to return to the menu", "",
    }
    if step then
      lines[2] = "  Vim and Neovim use modes. Your mode changes what each key does."
      local word = index <= 7 and "ca*s" or index <= 9 and "cas" or "cats"
      for row, text in ipairs({"dogs", word}) do
        local cells = {}
        for col = 1, #text do
          local c = text:sub(col, col)
          cells[col] = row == step[5] and col == step[6] and "[" .. c .. "]" or " " .. c .. " "
        end
        lines[6 + row] = "          " .. table.concat(cells, " ")
      end
      lines[10] = step[2] == "COMMAND" and ("          " .. (":q!"):sub(1, index - 11))
        or "      h left     j down     k up     l right"
      lines[12] = "  " .. step[4]
      lines[13] = missed and ("  Try again. Next key: " .. step[1] .. "   (no penalty)") or ""
    else
      lines[7] = "  In Vim or Neovim, press Esc first if you feel lost."
      lines[9] = "  :q! discards changes. Use :wq to save and quit instead."
      lines[12] = "  Press Enter to return to the menu."
      lines[13] = from_dashboard and "  Then press r to try a Vim mission."
        or "  Then press c to start a coding lesson."
    end
    set_lines(buf, lines)
    api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    for line, group in pairs({[1]="NQTitle", [3]="NQLevel", [5]="NQHint",
      [12]="NQSuccess", [13]=missed and "NQFail" or "NQHint", [15]="NQHint"}) do
      api.nvim_buf_add_highlight(buf, ns, group, line - 1, 0, -1)
    end
    if step then
      local offset = 10 + (step[6] - 1) * 4
      api.nvim_buf_add_highlight(buf, ns, "IncSearch", 5 + step[5], offset, offset + 3)
    end
  end
  local function bind(lhs, key)
    vim.keymap.set("n", lhs, function()
      if key == "Q" or (not steps[index] and key == "Enter") then
        close_win(win)
      elseif key == "Backspace" then
        index = 1
        draw()
      elseif steps[index] and key == steps[index][1] then
        index = index + 1
        draw()
      elseif key == "Esc" and steps[index] and steps[index][2] == "COMMAND" then
        index = 11
        draw()
      else
        draw(true)
      end
    end, { buffer = buf, nowait = true, silent = true })
  end
  for code = 32, 126 do
    local key = string.char(code)
    bind(key == "<" and "<lt>" or key, key)
  end
  bind("<CR>", "Enter")
  bind("<Esc>", "Esc")
  bind("<BS>", "Backspace")
  for _, key in ipairs({"Left", "Right", "Up", "Down"}) do bind("<" .. key .. ">", key) end
  draw()
end

function M.dashboard(state)
  define_highlights()
  state = state or require("neoquest.progress").load()
  close_win(_dashboard.win)

  _dashboard.buf = make_scratch_buf()
  vim.api.nvim_set_option_value("filetype", "neoquest", { buf = _dashboard.buf })

  local width = math.min(90, vim.o.columns - 4)
  local lines = dashboard_lines(state, width)
  set_lines(_dashboard.buf, lines)

  local height = math.min(#lines, vim.o.lines - 2)
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _dashboard.win = vim.api.nvim_open_win(_dashboard.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 60,
    focusable = true,
  })
  vim.api.nvim_set_option_value("wrap",       false, { win = _dashboard.win })
  vim.api.nvim_set_option_value("cursorline", false, { win = _dashboard.win })

  local function map(key, action)
    vim.api.nvim_buf_set_keymap(_dashboard.buf, "n", key, action,
      { noremap = true, silent = true, nowait = true })
  end
  map("q",     "<cmd>lua require('neoquest.ui').leave_dashboard()<CR>")
  map("<Esc>", "<cmd>lua require('neoquest.ui').leave_dashboard()<CR>")
  map("v",     "<cmd>lua require('neoquest.ui').basics()<CR>")
  map("e",     "<cmd>lua require('neoquest.ui').close_dashboard()<CR><cmd>NeoQuest learn<CR>")
  map("r",     "<cmd>lua require('neoquest.engine').start()<CR>")
  map("s",     "<cmd>NeoQuest stats<CR>")
  map("b",     "<cmd>NeoQuest battle<CR>")
  map("c",     "<cmd>lua require('neoquest.ui')._dashboard_chapter_select()<CR>")
  map("?",     "<cmd>lua require('neoquest.ui')._dashboard_help()<CR>")

  -- Refresh when returning to this buffer
  vim.api.nvim_create_autocmd("BufEnter", {
    buffer   = _dashboard.buf,
    once     = false,
    callback = function()
      local fresh = require("neoquest.progress").load()
      local new_lines = dashboard_lines(fresh, width)
      set_lines(_dashboard.buf, new_lines)
      M._apply_dashboard_highlights(_dashboard.buf, new_lines)
    end,
  })

  M._apply_dashboard_highlights(_dashboard.buf, lines)
end

-- Called by [c] keymap inside dashboard.
function M._dashboard_chapter_select()
  local state = require("neoquest.progress").load()
  M.chapter_select(state, function(ch_num)
    if ch_num then
      M.chapter_intro(ch_num, state, function(proceed)
        if proceed then
          require("neoquest.engine").load_chapter(ch_num)
        end
      end)
    end
  end)
end

function M._dashboard_help()
  M.toast("e=Engineering  r=Resume  c=Chapters  s=Stats  q=Quit", { hl = "NQHint", duration = 4000 })
end

function M._apply_dashboard_highlights(buf, lines)
  local ns = vim.api.nvim_create_namespace("neoquest_dashboard")
  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, l in ipairs(lines) do
    local ln = i - 1
    if l:match("N E O Q U E S T") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQLogo",    ln, 0, -1)
    elseif l:match("New to Vim") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQSuccess", ln, 0, -1)
    elseif l:match("Terminal  Vim  RPG") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQMuted",   ln, 0, -1)
    elseif l:match("Novice") or l:match("Apprentice") or l:match("Journeyman")
        or l:match("Craftsman") or l:match("Expert") or l:match("Vimmaster")
        or l:match("Legend") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQLevel",   ln, 0, -1)
    elseif l:match("NOW PLAYING") or l:match("THIS WEEK")
        or l:match("CHAPTER PROGRESS") or l:match("KEYSTROKE EFFICIENCY")
        or l:match("TOP ANTI%-PATTERNS") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQSection", ln, 0, -1)
    elseif l:match("streak") or l:match("🔥") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQStreak",  ln, 0, -1)
    elseif l:match("▶ Ch") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQActive",  ln, 0, -1)
    elseif l:match("✓ Ch") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQDone",    ln, 0, -1)
    elseif l:match("🔒 Ch") then
      vim.api.nvim_buf_add_highlight(buf, ns, "NQLocked",  ln, 0, -1)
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

-- The standalone game has nothing behind the dashboard except an empty buffer, so leave Neovim.
-- A mission in progress, or any other buffer, stays open.
function M.leave_dashboard()
  M.close_dashboard()
  if vim.g.neoquest_standalone and #vim.api.nvim_list_wins() == 1
    and vim.api.nvim_buf_get_name(0) == "" and not vim.bo.modified
    and vim.api.nvim_buf_line_count(0) == 1 and vim.api.nvim_get_current_line() == "" then
    vim.cmd("qa")
  end
end

-- ---------------------------------------------------------------------------
-- Stats screen  (4-tab full-screen float)
-- ---------------------------------------------------------------------------
-- Tabs: [1] Overview  [2] Missions  [3] Heatmap  [4] Records
-- Navigation: 1/2/3/4 or Tab/S-Tab to switch; q/Esc to close.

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

local function stats_overview_lines(state, width)
  local s     = require("neoquest.stats")
  local t     = s.summary_totals(state)
  local inner = width - 4
  local prog  = require("neoquest.progress")
  local px    = prog.xp_progress(state.player.xp, state.player.level)
  local lines = {}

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
  table.insert(lines, box_row(string.format("  Current streak      %d days 🔥", t.streak_days), inner))
  table.insert(lines, box_row(string.format("  Longest streak      %d days", t.longest_streak), inner))
  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row(string.format("  Badges earned       %d / 24", t.badges_earned), inner))
  table.insert(lines, box_row(string.format("  Sessions played     %d", t.session_count), inner))
  table.insert(lines, box_blank(inner))
  return lines
end

local function stats_missions_lines(state, width)
  local s     = require("neoquest.stats")
  local rows  = s.mission_rows(state)
  local inner = width - 4
  local lines = {}

  table.insert(lines, box_blank(inner))
  local hdr = string.format("  %-6s  %-22s  %5s  %5s  %5s  %5s",
    "ID", "Title", "Keys", "Par", "Eff%", "Hints")
  table.insert(lines, box_row(hdr, inner))
  table.insert(lines, box_row(string.rep("─", math.min(inner, 60)), inner))

  for _, r in ipairs(rows) do
    local keys  = r.completed and tostring(r.best_keys  or "?") or "—"
    local eff   = r.completed and tostring(r.efficiency or "?") or "—"
    local hints = r.completed and tostring(r.hints_used or "0") or "—"
    table.insert(lines, box_row(
      string.format("  %-6s  %-22s  %5s  %5d  %5s  %5s",
        r.id, r.title:sub(1, 22), keys, r.par, eff, hints), inner))
  end

  table.insert(lines, box_blank(inner))
  return lines
end

local function stats_heatmap_lines(state, width)
  local s      = require("neoquest.stats")
  local hm     = s.heatmap_data(state)
  local layout = s.keyboard_layout()
  local inner  = width - 4
  local lines  = {}

  table.insert(lines, box_blank(inner))
  table.insert(lines, box_row("  KEYBOARD HEATMAP  (0=cold → 4=hot)", inner))
  table.insert(lines, box_blank(inner))

  local heat_chars = { [0] = " ", [1] = "░", [2] = "▒", [3] = "▓", [4] = "█" }
  for _, row_keys in ipairs(layout) do
    local row_str = "  "
    for _, k in ipairs(row_keys) do
      local level = hm[k] or 0
      row_str = row_str .. "[" .. (heat_chars[level] or " ") .. k .. "] "
    end
    table.insert(lines, box_row(row_str, inner))
    table.insert(lines, box_blank(inner))
  end
  table.insert(lines, box_row("  Legend:  [ ] none  [░] low  [▒] mid  [▓] high  [█] top", inner))
  table.insert(lines, box_blank(inner))
  return lines
end

local function stats_records_lines(state, width)
  local s     = require("neoquest.stats")
  local rec   = s.personal_records(state)
  local inner = width - 4
  local lines = {}

  local function row(label, value)
    return box_row(string.format("  %-32s %s", label, tostring(value)), inner)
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
  if     tab == 1 then content = stats_overview_lines(state, width)
  elseif tab == 2 then content = stats_missions_lines(state, width)
  elseif tab == 3 then content = stats_heatmap_lines(state, width)
  else                 content = stats_records_lines(state, width)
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
  local ns = vim.api.nvim_create_namespace("neoquest_stats")
  vim.api.nvim_buf_clear_namespace(_stats.buf, ns, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQTitle",  1, 0, -1)
  vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQBorder", #lines - 1, 0, -1)
  for i, l in ipairs(lines) do
    if l:match("OVERVIEW") or l:match("MISSIONS") or l:match("HEATMAP")
       or l:match("RECORDS") then
      vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQSection", i - 1, 0, -1)
    elseif l:match("streak") or l:match("🔥") then
      vim.api.nvim_buf_add_highlight(_stats.buf, ns, "NQStreak",  i - 1, 0, -1)
    end
  end
end

function M.stats()
  define_highlights()
  local state = require("neoquest.progress").load()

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
  vim.api.nvim_set_option_value("scrolloff",  5,     { win = _stats.win })
  vim.api.nvim_set_option_value("cursorline", false, { win = _stats.win })
  vim.api.nvim_set_option_value("wrap",       false, { win = _stats.win })

  render_stats(state, _stats.tab)

  local function km(key, fn)
    vim.api.nvim_buf_set_keymap(_stats.buf, "n", key, "",
      { noremap = true, silent = true, callback = fn })
  end
  local function switch_tab(n)
    _stats.tab = n
    render_stats(state, n)
  end

  km("q",       function() close_win(_stats.win); _stats.win = nil end)
  km("<Esc>",   function() close_win(_stats.win); _stats.win = nil end)
  km("1",       function() switch_tab(1) end)
  km("2",       function() switch_tab(2) end)
  km("3",       function() switch_tab(3) end)
  km("4",       function() switch_tab(4) end)
  km("<Tab>",   function() switch_tab((_stats.tab % 4) + 1) end)
  km("<S-Tab>", function() switch_tab(((_stats.tab - 2) % 4) + 1) end)
end

-- ---------------------------------------------------------------------------
-- Custom mission preview float
-- ---------------------------------------------------------------------------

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
    box_row("  Title:    " .. (mission.title    or ""), inner),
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
  local row    = math.floor((vim.o.lines   - height) / 2)
  local col    = math.floor((vim.o.columns - width)  / 2)

  _preview.win = vim.api.nvim_open_win(_preview.buf, true, {
    relative  = "editor",
    row       = row,
    col       = col,
    width     = width,
    height    = height,
    style     = "minimal",
    border    = "none",
    zindex    = 95,
    focusable = true,
  })

  local ns = vim.api.nvim_create_namespace("neoquest_preview")
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQTitle",  2, 0, -1)
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQBorder", 0, 0, -1)
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQBorder", #lines - 1, 0, -1)
  vim.api.nvim_buf_add_highlight(_preview.buf, ns, "NQMuted",  #lines - 2, 0, -1)

  local function close_preview()
    close_win(_preview.win)
    _preview.win = nil
  end
  vim.api.nvim_buf_set_keymap(_preview.buf, "n", "y", "",
    { noremap = true, silent = true,
      callback = function() close_preview(); callback(true) end })
  for _, k in ipairs({ "n", "q", "<Esc>" }) do
    vim.api.nvim_buf_set_keymap(_preview.buf, "n", k, "",
      { noremap = true, silent = true,
        callback = function() close_preview(); callback(false) end })
  end
end

return M
