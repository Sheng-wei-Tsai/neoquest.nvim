local M = {}

local DATA_DIR = vim.fn.stdpath("data") .. "/neoquest"
local PROGRESS_FILE = DATA_DIR .. "/progress.json"
local SCHEMA_VERSION = 1

-- Canonical empty state. Callers receive a deep copy, never a reference.
local DEFAULT_STATE = {
  schema_version = SCHEMA_VERSION,
  player = {
    username = nil,
    xp = 0,
    level = "novice",
    streak_days = 0,
    streak_freeze_available = false,
    badges = {},
    last_session_date = nil,
  },
  sessions = {},
  missions = {},
  key_frequency = {},
  anti_pattern_totals = {
    missed_dot = 0,
    arrow_keys = 0,
    insert_move = 0,
  },
  records = {
    fastest_mission_keys = nil,
    fastest_mission_time_ms = nil,
    longest_streak = 0,
    most_missions_one_session = 0,
    best_daily_efficiency = 0,
  },
}

local function ensure_dir()
  vim.fn.mkdir(DATA_DIR, "p")
end

function M.load()
  ensure_dir()
  if vim.fn.filereadable(PROGRESS_FILE) == 0 then
    return vim.deepcopy(DEFAULT_STATE)
  end
  local lines = vim.fn.readfile(PROGRESS_FILE)
  if #lines == 0 then
    return vim.deepcopy(DEFAULT_STATE)
  end
  local content = table.concat(lines, "\n")
  local ok, data = pcall(vim.fn.json_decode, content)
  if not ok or type(data) ~= "table" then
    vim.notify("NeoQuest: progress.json is corrupt — starting fresh.", vim.log.levels.WARN)
    return vim.deepcopy(DEFAULT_STATE)
  end
  if (data.schema_version or 0) < SCHEMA_VERSION then
    data = M._migrate(data)
  end
  return data
end

function M.save(state)
  ensure_dir()
  local ok, encoded = pcall(vim.fn.json_encode, state)
  if not ok then
    vim.notify("NeoQuest: failed to encode progress — not saved.", vim.log.levels.ERROR)
    return
  end
  vim.fn.writefile({ encoded }, PROGRESS_FILE)
end

-- Update a mission attempt and recalculate records.
function M.record_attempt(state, mission_id, attempt)
  if not state.missions[mission_id] then
    state.missions[mission_id] = {
      completed = false,
      best_keystrokes = nil,
      best_time_ms = nil,
      best_efficiency = nil,
      attempts = {},
    }
  end
  local m = state.missions[mission_id]
  table.insert(m.attempts, attempt)
  if attempt.completed then
    m.completed = true
    if not m.best_keystrokes or attempt.keystrokes < m.best_keystrokes then
      m.best_keystrokes = attempt.keystrokes
    end
    if not m.best_time_ms or attempt.time_ms < m.best_time_ms then
      m.best_time_ms = attempt.time_ms
    end
    if not m.best_efficiency or attempt.efficiency > m.best_efficiency then
      m.best_efficiency = attempt.efficiency
    end
    if attempt.beat_par then
      m.best_beat_par = true
    end
    -- Track minimum hints used across attempts (for No Hints badge)
    local h = attempt.hints_used or 0
    if m.hints_used_best == nil or h < m.hints_used_best then
      m.hints_used_best = h
    end
    -- Update global records
    local rec = state.records
    if not rec.fastest_mission_keys or attempt.keystrokes < rec.fastest_mission_keys.value then
      rec.fastest_mission_keys = { value = attempt.keystrokes, mission = mission_id, date = attempt.date }
    end
    if not rec.fastest_mission_time_ms or attempt.time_ms < rec.fastest_mission_time_ms.value then
      rec.fastest_mission_time_ms = { value = attempt.time_ms, mission = mission_id, date = attempt.date }
    end
    if attempt.efficiency > (rec.best_daily_efficiency or 0) then
      rec.best_daily_efficiency = attempt.efficiency
    end
  end
end

-- Bump XP and recompute level. Returns true if player leveled up.
function M.add_xp(state, amount)
  state.player.xp = state.player.xp + amount
  local old_level = state.player.level
  state.player.level = M.xp_to_level(state.player.xp)
  return state.player.level ~= old_level
end

-- XP thresholds from feature-04 spec.
local LEVELS = {
  { name = "novice",      min = 0 },
  { name = "apprentice",  min = 500 },
  { name = "journeyman",  min = 1500 },
  { name = "craftsman",   min = 4000 },
  { name = "expert",      min = 10000 },
  { name = "vimmaster",   min = 25000 },
  { name = "legend",      min = 60000 },
}

function M.xp_to_level(xp)
  local result = "novice"
  for _, l in ipairs(LEVELS) do
    if xp >= l.min then
      result = l.name
    end
  end
  return result
end

-- Returns { current_floor, next_floor, pct } for the XP bar.
function M.xp_progress(xp, level)
  local cur_floor, next_floor = 0, 60000
  for i, l in ipairs(LEVELS) do
    if l.name == level then
      cur_floor = l.min
      if LEVELS[i + 1] then
        next_floor = LEVELS[i + 1].min
      else
        -- Max level
        return { floor = cur_floor, ceil = cur_floor, pct = 100 }
      end
      break
    end
  end
  local range = next_floor - cur_floor
  local pct = range > 0 and math.floor((xp - cur_floor) / range * 100) or 100
  return { floor = cur_floor, ceil = next_floor, pct = math.min(100, pct) }
end

-- Update streak based on today's date. Handles freeze consumption.
-- date_override: optional "YYYY-MM-DD" string for testing; uses os.date() in production.
function M.update_streak(state, date_override)
  local today = date_override or os.date("%Y-%m-%d")
  local last  = state.player.last_session_date

  if last == today then
    return  -- already counted today
  end

  if last == nil then
    state.player.streak_days = 1
  else
    -- Compute "yesterday" relative to today
    local function date_to_epoch(d)
      local y, mo, dy = d:match("^(%d+)-(%d+)-(%d+)$")
      if not y then return 0 end
      return os.time({ year=tonumber(y), month=tonumber(mo), day=tonumber(dy),
                       hour=12, min=0, sec=0 })
    end
    local today_t     = date_to_epoch(today)
    local last_t      = date_to_epoch(last)
    local gap_days    = math.floor((today_t - last_t) / 86400)

    if gap_days == 1 then
      state.player.streak_days = state.player.streak_days + 1
    else
      -- Missed at least one day
      if state.player.streak_freeze_available then
        state.player.streak_freeze_available = false
        state.player.streak_days = state.player.streak_days + 1
      else
        state.player.streak_days = 1
      end
    end
  end

  -- Replenish freeze every 7 days
  if state.player.streak_days > 0 and state.player.streak_days % 7 == 0 then
    state.player.streak_freeze_available = true
  end
  -- Update longest streak record
  if state.player.streak_days > (state.records.longest_streak or 0) then
    state.records.longest_streak = state.player.streak_days
  end
  state.player.last_session_date = today
end

-- Wipe progress after user confirmation.
function M.reset()
  vim.ui.input(
    { prompt = "Reset ALL NeoQuest progress? Type 'yes' to confirm: " },
    function(input)
      if input == "yes" then
        M.save(vim.deepcopy(DEFAULT_STATE))
        vim.notify("NeoQuest: progress has been reset.", vim.log.levels.INFO)
      else
        vim.notify("NeoQuest: reset cancelled.", vim.log.levels.INFO)
      end
    end
  )
end

-- Schema migrations (runs when schema_version in file < current).
function M._migrate(data)
  -- v0 → v1: ensure all top-level keys exist
  local fresh = vim.deepcopy(DEFAULT_STATE)
  for k, v in pairs(fresh) do
    if data[k] == nil then
      data[k] = v
    end
  end
  data.schema_version = SCHEMA_VERSION
  return data
end

return M
