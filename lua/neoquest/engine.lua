-- engine.lua — Game loop state machine for NeoQuest.
--
-- States:
--   idle        → no mission running, dashboard or first-run screen
--   briefing    → mission brief shown, working buffer not yet open
--   active      → player editing, validator watching
--   validating  → validator fired, checking result
--   complete    → success animation playing, transitioning to next mission
--
-- The engine is a singleton. Only one mission runs at a time.

local M = {}

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

local STATE = {
  IDLE       = "idle",
  BRIEFING   = "briefing",
  ACTIVE     = "active",
  VALIDATING = "validating",
  COMPLETE   = "complete",
}

-- Current runtime state (never persisted to disk).
local _state = {
  phase         = STATE.IDLE,
  chapter       = nil,   -- chapter number (int)
  mission       = nil,   -- mission table (from chapter file)
  mission_index = nil,   -- position within chapter (int)
  work_buf      = nil,   -- bufnr of the editable working buffer
  work_win      = nil,   -- window showing work_buf
  hints_used    = 0,
  is_first_attempt = true,
}

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function progress() return require("neoquest.progress") end
local function ui()       return require("neoquest.ui")       end
local function validator() return require("neoquest.validator") end
local function hints()    return require("neoquest.hints")    end
local function chapters() return require("neoquest.chapters") end

-- Shallow-copy _state fields into the progress state table so the HUD
-- knows which chapter/mission is active.
local function sync_hud_state(prog_state)
  prog_state._active_chapter       = _state.chapter
  prog_state._active_mission_index = _state.mission_index
  prog_state._hints_left           = 3 - _state.hints_used
  prog_state._par_keystrokes       = _state.mission and _state.mission.par_keystrokes or 0
  prog_state._combo                = require("neoquest.combo").count()
  prog_state._is_daily             = _state.is_daily or false
  prog_state._keys_used            = require("neoquest.tracker").keystrokes()
  return prog_state
end

-- Create (or reuse) the working buffer where the player actually edits.
local function open_work_buf(mission, prog_state)
  -- If a previous work buffer is still open, close it first
  if _state.work_win and vim.api.nvim_win_is_valid(_state.work_win) then
    vim.api.nvim_win_close(_state.work_win, true)
  end
  if _state.work_buf and vim.api.nvim_buf_is_valid(_state.work_buf) then
    vim.api.nvim_buf_delete(_state.work_buf, { force = true })
  end

  -- Derive a sensible filename extension for syntax highlighting
  local ext = mission.filetype or "txt"

  _state.work_buf = vim.api.nvim_create_buf(true, false)
  vim.api.nvim_buf_set_name(_state.work_buf,
    "NeoQuest-Mission-" .. mission.id .. "." .. ext)

  -- Populate with the mission's initial content
  local initial_lines = vim.split(mission.initial_buffer or "", "\n", { plain = true })
  -- Strip leading/trailing blank lines that come from heredoc-style strings
  while #initial_lines > 0 and initial_lines[1] == "" do
    table.remove(initial_lines, 1)
  end
  while #initial_lines > 0 and initial_lines[#initial_lines] == "" do
    table.remove(initial_lines)
  end
  vim.api.nvim_buf_set_lines(_state.work_buf, 0, -1, false, initial_lines)

  -- Mark buffer as modified=false by default, or dirty if mission requires it
  vim.api.nvim_set_option_value("modified",    mission.start_modified == true, { buf = _state.work_buf })
  vim.api.nvim_set_option_value("modifiable",  true,       { buf = _state.work_buf })
  vim.api.nvim_set_option_value("buftype",     "",         { buf = _state.work_buf })
  vim.api.nvim_set_option_value("swapfile",    false,      { buf = _state.work_buf })
  vim.api.nvim_set_option_value("filetype",    ext,        { buf = _state.work_buf })

  -- Open in a new vertical split to the right of the brief
  -- (brief is on the left as a float, work buffer fills the right)
  vim.cmd("vsplit")
  _state.work_win = vim.api.nvim_get_current_win()
  vim.api.nvim_win_set_buf(_state.work_win, _state.work_buf)

  -- Place cursor at mission-specified position (default: first line, first col)
  if mission.initial_cursor then
    local r = mission.initial_cursor[1] or 1
    local c = mission.initial_cursor[2] or 0
    pcall(vim.api.nvim_win_set_cursor, _state.work_win, { r, c })
  end

  -- Pre-load a register with a value (used by macro missions to seed reg a)
  if mission.initial_register then
    local reg = mission.initial_register
    pcall(vim.fn.setreg, reg.name, reg.value)
  end

  -- Run an optional setup Ex command (e.g. "vsp" for window-split missions)
  if mission.setup_cmd and mission.setup_cmd ~= "" then
    pcall(vim.cmd, mission.setup_cmd)
  end

  -- Keybindings inside the working buffer
  local opts = { noremap = true, silent = true }
  vim.api.nvim_buf_set_keymap(_state.work_buf, "n", "<leader>?",
    "<cmd>NeoQuest hint<CR>", opts)
  vim.api.nvim_buf_set_keymap(_state.work_buf, "n", "<leader>nq",
    "<cmd>NeoQuest skip<CR>", opts)
  vim.api.nvim_buf_set_keymap(_state.work_buf, "n", "<leader>c",
    "<cmd>NeoQuest coach<CR>", opts)
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

-- Start (or resume) the current mission.
-- If idle, finds the next uncompleted mission and begins it.
function M.start(opts)
  if _state.phase == STATE.ACTIVE or _state.phase == STATE.BRIEFING then
    vim.notify("NeoQuest: a mission is already running.", vim.log.levels.INFO)
    return
  end

  local prog_state = progress().load()

  -- Detect and show streak-break BEFORE update_streak resets the counter
  local session_mod  = require("neoquest.session")
  local break_info   = session_mod.check_streak_break(prog_state)
  progress().update_streak(prog_state)

  -- Use explicitly requested chapter/mission (from :NeoQuest chapter N) or find next uncompleted
  local ch_num, mission, m_index
  if opts and opts.chapter and opts.mission then
    ch_num, mission, m_index = opts.chapter, opts.mission, opts.mission_index or 1
  else
    ch_num, mission, m_index = M._find_next_mission(prog_state)
  end
  if not ch_num then
    vim.notify("NeoQuest: all missions complete! You are a Vimmaster.", vim.log.levels.INFO)
    return
  end

  -- Transition
  _state.phase         = STATE.BRIEFING
  _state.chapter       = ch_num
  _state.mission       = mission
  _state.mission_index = m_index
  _state.hints_used    = 0
  _state.is_first_attempt = not (
    prog_state.missions[mission.id] and
    #(prog_state.missions[mission.id].attempts or {}) > 0
  )
  _state.is_daily = require("neoquest.daily").is_daily(prog_state, mission.id)

  -- Save streak update
  progress().save(prog_state)

  -- Show streak-break screen (deferred so it doesn't block the mission load)
  if break_info then
    vim.defer_fn(function()
      ui().show_streak_break(break_info)
    end, 500)
  end

  -- Render UI
  ui().close_dashboard()
  ui().open_mission_brief(mission, prog_state)

  -- Open working buffer and activate validator
  open_work_buf(mission, prog_state)

  _state.phase = STATE.ACTIVE

  -- Reset combo counter for the new mission
  require("neoquest.combo").reset()

  -- Start keystroke tracker
  require("neoquest.tracker").start(_state.work_buf, mission.id)

  -- Arm the validator
  validator().arm(
    _state.work_buf,
    mission,
    M._on_success,
    M._on_fail
  )

  -- Open HUD
  local fresh = progress().load()
  ui().open_hud(sync_hud_state(fresh))

  -- Refresh HUD on every cursor move so combo counter stays live
  vim.api.nvim_create_autocmd({ "CursorMoved", "CursorMovedI", "ModeChanged" }, {
    buffer = _state.work_buf,
    group  = vim.api.nvim_create_augroup("NeoQuestHUDRefresh", { clear = true }),
    callback = function()
      if _state.phase ~= STATE.ACTIVE then return end
      local s = progress().load()
      ui().update_hud(sync_hud_state(s))
    end,
  })
end

-- Skip the current mission (no XP, mission stays unlocked).
function M.skip()
  if _state.phase ~= STATE.ACTIVE and _state.phase ~= STATE.BRIEFING then
    vim.notify("NeoQuest: no mission is running.", vim.log.levels.INFO)
    return
  end
  M._cleanup()
  vim.notify("NeoQuest: mission skipped. No XP awarded.", vim.log.levels.INFO)
  _state.phase = STATE.IDLE
end

-- Load a specific chapter and start its first mission.
function M.load_chapter(ch_num)
  _state.phase = STATE.IDLE
  local prog_state = progress().load()
  local ch = chapters().get(ch_num)
  if not ch then
    vim.notify("NeoQuest: chapter " .. ch_num .. " not found.", vim.log.levels.WARN)
    return
  end
  _state.chapter = ch_num
  _state.mission_index = 1
  _state.mission = ch.missions[1]
  if not _state.mission then
    vim.notify("NeoQuest: chapter " .. ch_num .. " has no missions.", vim.log.levels.WARN)
    return
  end
  M.start({ chapter = ch_num, mission = ch.missions[1], mission_index = 1 })
end

-- Called by validator when the player reaches the goal state.
function M._on_success(keystrokes)
  if _state.phase ~= STATE.ACTIVE then return end
  _state.phase = STATE.VALIDATING

  -- Disarm validator, then finalize tracker (stop + compute all metrics)
  validator().disarm()
  local tracker = require("neoquest.tracker")
  local mission = _state.mission
  local par     = mission.par_keystrokes or 0
  local result  = tracker.finalize(par)  -- stops recording, returns metrics

  local today = os.date("%Y-%m-%d")

  -- XP calculation (feature-04 spec)
  local daily_mod   = require("neoquest.daily")
  local hint_xp_table = { [0] = 100, [1] = 80, [2] = 60, [3] = 40 }
  local base_xp     = hint_xp_table[math.min(_state.hints_used, 3)] or 40
  local speed_bonus = result.beat_par and 20 or 0
  local first_bonus = _state.is_first_attempt and 10 or 0
  local combo_bonus = require("neoquest.combo").xp_bonus()
  local daily_bonus = (_state.is_daily and not daily_mod.already_done(
    require("neoquest.progress").load(), today)) and daily_mod.xp_bonus() or 0
  local xp_gained   = base_xp + speed_bonus + first_bonus + combo_bonus + daily_bonus

  -- Persist attempt
  local prog_state = progress().load()
  local attempt = {
    date          = today,
    keystrokes    = result.keystrokes,
    efficiency    = result.efficiency,
    time_ms       = result.elapsed_ms,
    hints_used    = _state.hints_used,
    xp_earned     = xp_gained,
    beat_par      = result.beat_par,
    completed     = true,
    anti_patterns = result.anti_patterns,
    vpm           = result.vpm,
  }
  -- Snapshot records before recording attempt (for new-record detection)
  local rec_before_keys = prog_state.records.fastest_mission_keys
    and prog_state.records.fastest_mission_keys.value
  local rec_before_time = prog_state.records.fastest_mission_time_ms
    and prog_state.records.fastest_mission_time_ms.value

  progress().record_attempt(prog_state, mission.id, attempt)

  local is_keys_record = (not rec_before_keys) or
    (prog_state.records.fastest_mission_keys and
     prog_state.records.fastest_mission_keys.value < rec_before_keys)
  local is_time_record = (not rec_before_time) or
    (prog_state.records.fastest_mission_time_ms and
     prog_state.records.fastest_mission_time_ms.value < rec_before_time)

  -- Accumulate key frequency into global heatmap
  for k, v in pairs(result.key_frequency) do
    prog_state.key_frequency[k] = (prog_state.key_frequency[k] or 0) + v
  end

  -- Accumulate anti-pattern totals for dashboard "Top Mistakes"
  for k, v in pairs(result.anti_patterns) do
    prog_state.anti_pattern_totals[k] = (prog_state.anti_pattern_totals[k] or 0) + v
  end

  local old_level  = prog_state.player.level
  local leveled_up = progress().add_xp(prog_state, xp_gained)

  -- Session tracking
  local sessions     = prog_state.sessions
  local last_session = sessions[#sessions]
  if last_session and last_session.date == today then
    last_session.missions_completed = (last_session.missions_completed or 0) + 1
    last_session.total_keystrokes   = (last_session.total_keystrokes   or 0) + result.keystrokes
    -- Rolling average efficiency
    local prev_eff = last_session.avg_efficiency or 0
    local prev_n   = last_session.missions_completed - 1
    last_session.avg_efficiency = math.floor(
      (prev_eff * prev_n + result.efficiency) / last_session.missions_completed)
  else
    table.insert(prog_state.sessions, {
      date               = today,
      missions_completed = 1,
      total_keystrokes   = result.keystrokes,
      avg_efficiency     = result.efficiency,
      duration_ms        = result.elapsed_ms,
    })
  end

  -- Mark daily complete (if applicable) before saving
  if _state.is_daily and daily_bonus > 0 then
    daily_mod.mark_complete(prog_state, today)
  end

  -- Store for :NeoQuest coach
  _last_attempt = { mission = mission, result = result }

  progress().save(prog_state)

  -- Badge checking — must happen after save so chapter_complete() sees updated state
  local badges_mod   = require("neoquest.badges")
  local newly_earned = badges_mod.check(prog_state, mission.id, attempt)

  -- Apply XP bonuses for streak badges and save once more if needed
  local streak_xp_total = 0
  for _, bid in ipairs(newly_earned) do
    local sx = badges_mod.streak_xp(bid)
    if sx > 0 then
      streak_xp_total = streak_xp_total + sx
    end
  end
  if streak_xp_total > 0 then
    progress().add_xp(prog_state, streak_xp_total)
    progress().save(prog_state)
  end

  -- Show success overlay
  ui().show_success({
    keystrokes      = result.keystrokes,
    par             = par,
    efficiency      = result.efficiency,
    beat_par        = result.beat_par,
    speed_bonus     = speed_bonus,
    combo_bonus     = combo_bonus,
    daily_bonus     = daily_bonus,
    xp_gained       = xp_gained,
    total_xp        = prog_state.player.xp,
    new_skill       = mission.new_skill or "",
    is_keys_record  = is_keys_record,
    is_time_record  = is_time_record,
  })

  -- Level-up overlay (after a short delay so it doesn't overlap)
  if leveled_up then
    vim.defer_fn(function()
      ui().show_level_up(old_level, prog_state.player.level, nil)
    end, 3600)
  end

  -- Badge overlays — stagger each one by 3.5 s so they don't collide
  if #newly_earned > 0 then
    local base_delay = leveled_up and 7500 or 3800
    for i, bid in ipairs(newly_earned) do
      local delay = base_delay + (i - 1) * 3500
      vim.defer_fn(function()
        local def = badges_mod.get(bid)
        if def then ui().show_badge(def) end
      end, delay)
    end
  end

  -- Clean up working environment after the overlay plays
  vim.defer_fn(function()
    M._cleanup()
    _state.phase = STATE.COMPLETE
    -- Advance to next mission automatically
    vim.defer_fn(function()
      _state.phase = STATE.IDLE
      M.start()
    end, 500)
  end, 3500)
end

-- Called by validator when time is up or the player explicitly fails.
function M._on_fail(reason)
  if _state.phase ~= STATE.ACTIVE then return end
  ui().show_fail(reason)
  -- Don't disarm — let the player keep trying
end

-- Tear down working buffer, brief panel, and tracker.
function M._cleanup()
  validator().disarm()
  require("neoquest.tracker").stop()
  ui().close_mission_brief()

  if _state.work_win and vim.api.nvim_win_is_valid(_state.work_win) then
    vim.api.nvim_win_close(_state.work_win, true)
  end
  if _state.work_buf and vim.api.nvim_buf_is_valid(_state.work_buf) then
    vim.api.nvim_buf_delete(_state.work_buf, { force = true })
  end
  _state.work_buf = nil
  _state.work_win = nil
end

-- Scan chapters in order and return the first uncompleted mission.
-- Returns: chapter_number, mission_table, mission_index  (or nil, nil, nil)
function M._find_next_mission(prog_state)
  for ch_num = 1, 12 do
    local ch = chapters().get(ch_num)
    if not ch then break end
    for i, mission in ipairs(ch.missions or {}) do
      local rec = prog_state.missions[mission.id]
      if not rec or not rec.completed then
        return ch_num, mission, i
      end
    end
  end
  -- Check custom AI-generated missions (virtual chapter 13)
  local custom = chapters().custom()
  if custom then
    for i, mission in ipairs(custom.missions) do
      local rec = prog_state.missions[mission.id]
      if not rec or not rec.completed then
        return 13, mission, i
      end
    end
  end
  return nil, nil, nil
end

-- Stores the last completed mission + result for :NeoQuest coach
local _last_attempt = nil

function M.last_attempt()
  return _last_attempt
end

-- Read-only accessor for external modules (tracker, hints, etc.)
function M.state()
  return _state
end

function M.current_mission()
  return _state.mission
end

function M.current_buf()
  return _state.work_buf
end

function M.is_active()
  return _state.phase == STATE.ACTIVE
end

function M.record_hint_used()
  _state.hints_used = _state.hints_used + 1
  -- Update HUD
  local prog_state = progress().load()
  ui().update_hud(sync_hud_state(prog_state))
end

return M
