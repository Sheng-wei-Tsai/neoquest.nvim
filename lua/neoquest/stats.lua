-- stats.lua — Pure data aggregation for the NeoQuest stats screen.
--
-- All functions are pure (no side effects, no vim.api calls).
-- This makes them trivially testable with plenary.busted.
--
-- The UI layer (ui.stats()) calls these functions and renders the results.

local M = {}

-- ---------------------------------------------------------------------------
-- summary_totals(state) → table
-- ---------------------------------------------------------------------------
-- Aggregated numbers for the Overview tab.
function M.summary_totals(state)
  local missions = state.missions or {}
  local sessions = state.sessions or {}
  local player   = state.player   or {}

  -- Count completed missions and accumulate efficiency
  local completed   = 0
  local eff_sum     = 0
  local eff_count   = 0
  for _, m in pairs(missions) do
    if m.completed then
      completed = completed + 1
      if m.best_efficiency then
        eff_sum   = eff_sum   + m.best_efficiency
        eff_count = eff_count + 1
      end
    end
  end

  -- Total keystrokes = sum of all key_frequency counts
  local total_keys = 0
  for _, v in pairs(state.key_frequency or {}) do
    total_keys = total_keys + v
  end

  -- Session totals
  local session_count      = #sessions
  local total_session_keys = 0
  for _, s in ipairs(sessions) do
    total_session_keys = total_session_keys + (s.total_keystrokes or 0)
  end

  local avg_eff = eff_count > 0 and math.floor(eff_sum / eff_count) or 0

  return {
    missions_completed  = completed,
    total_keystrokes    = total_keys,
    avg_efficiency      = avg_eff,
    badges_earned       = #(player.badges or {}),
    total_xp            = player.xp or 0,
    level               = player.level or "novice",
    streak_days         = player.streak_days or 0,
    longest_streak      = (state.records or {}).longest_streak or 0,
    session_count       = session_count,
  }
end

-- ---------------------------------------------------------------------------
-- mission_rows(state) → array of row tables
-- ---------------------------------------------------------------------------
-- One row per mission across all chapters. Used for Tab 2 (breakdown table).
--
-- Row fields:
--   id, title, ch, best_keys, par, efficiency, hints_used, completed, beat_par
function M.mission_rows(state)
  local chapters = require("neoquest.chapters")
  local missions  = state.missions or {}
  local rows      = {}

  for ch_num = 1, 12 do
    local info = chapters.info(ch_num)
    if not info then break end

    local ch = chapters.get(ch_num)
    if ch and ch.missions then
      for _, mission in ipairs(ch.missions) do
        local rec = missions[mission.id] or {}
        table.insert(rows, {
          id          = mission.id,
          title       = mission.title or "",
          ch          = ch_num,
          par         = mission.par_keystrokes or 0,
          best_keys   = rec.best_keystrokes,
          efficiency  = rec.best_efficiency,
          hints_used  = rec.hints_used_best,
          beat_par    = rec.best_beat_par or false,
          completed   = rec.completed    or false,
        })
      end
    end
  end

  return rows
end

-- ---------------------------------------------------------------------------
-- heatmap_data(state) → map of key → heat_level (0–4)
-- ---------------------------------------------------------------------------
-- Used for Tab 3 (keyboard heatmap).
-- Heat levels: 0 = none, 1 = low, 2 = medium, 3 = high, 4 = top.
function M.heatmap_data(state)
  local freq = state.key_frequency or {}
  local result = {}

  -- Find max frequency for normalisation
  local max_freq = 0
  for _, v in pairs(freq) do
    if v > max_freq then max_freq = v end
  end

  if max_freq == 0 then return result end

  for key, v in pairs(freq) do
    local ratio = v / max_freq          -- 0.0 – 1.0
    local level
    if ratio == 0     then level = 0
    elseif ratio < 0.2 then level = 1
    elseif ratio < 0.5 then level = 2
    elseif ratio < 0.8 then level = 3
    else                    level = 4
    end
    result[key] = level
  end

  return result
end

-- ---------------------------------------------------------------------------
-- personal_records(state) → table
-- ---------------------------------------------------------------------------
-- Cleaned-up records table for Tab 4. Computes session-derived records.
function M.personal_records(state)
  local rec      = state.records  or {}
  local sessions = state.sessions or {}

  -- Compute longest session and most keys in a session
  local longest_missions = 0
  local most_keys        = 0
  for _, s in ipairs(sessions) do
    local n = s.missions_completed or 0
    local k = s.total_keystrokes   or 0
    if n > longest_missions then longest_missions = n end
    if k > most_keys        then most_keys        = k end
  end

  return {
    fastest_mission_keys      = rec.fastest_mission_keys,
    fastest_mission_time_ms   = rec.fastest_mission_time_ms,
    longest_streak            = rec.longest_streak      or 0,
    best_daily_efficiency     = rec.best_daily_efficiency or 0,
    longest_session_missions  = longest_missions,
    most_keys_one_session     = most_keys,
  }
end

-- ---------------------------------------------------------------------------
-- QWERTY layout for heatmap rendering
-- ---------------------------------------------------------------------------
-- Returns the keyboard rows as arrays of key strings.
function M.keyboard_layout()
  return {
    { "q","w","e","r","t","y","u","i","o","p" },
    { "a","s","d","f","g","h","j","k","l",";" },
    { "z","x","c","v","b","n","m" },
  }
end

return M
