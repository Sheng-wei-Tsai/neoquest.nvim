-- hints.lua — 3-level progressive hint system for NeoQuest.
--
-- Each mission defines up to 3 hints, ordered from vague to specific:
--   hints[1]  →  conceptual nudge     ("Think about repeating actions")
--   hints[2]  →  command name         ("The `.` key repeats the last change")
--   hints[3]  →  exact solution path  ("Make the edit once, then use `.` on each line")
--
-- Revealing a hint:
--   • Updates the mission brief panel via ui.reveal_hint()
--   • Notifies the engine so it can increment hints_used
--   • XP penalty is applied at completion time by the engine (not here)
--
-- The XP penalty per hint (from feature-04 spec):
--   0 hints → 100 XP base
--   1 hint  →  80 XP base
--   2 hints →  60 XP base
--   3 hints →  40 XP base

local M = {}

-- How many hints the player has revealed in the current attempt.
-- Reset by M.reset() which engine calls at mission start.
local _revealed = 0

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

-- Reveal the next hint level.
-- Returns true if a hint was shown, false if all hints are exhausted.
function M.reveal()
  local engine  = require("neoquest.engine")
  local mission = engine.current_mission()

  if not mission then
    vim.notify("NeoQuest: no active mission.", vim.log.levels.INFO)
    return false
  end

  if not engine.is_active() then
    vim.notify("NeoQuest: mission is not active.", vim.log.levels.INFO)
    return false
  end

  local hint_list = mission.hints or {}
  local max_hints = #hint_list

  if max_hints == 0 then
    vim.notify("NeoQuest: this mission has no hints.", vim.log.levels.INFO)
    return false
  end

  if _revealed >= max_hints then
    vim.notify(
      "NeoQuest: all " .. max_hints .. " hints revealed. You've got this!",
      vim.log.levels.INFO
    )
    return false
  end

  if _revealed >= 3 then
    vim.notify("NeoQuest: maximum 3 hints per mission.", vim.log.levels.WARN)
    return false
  end

  _revealed = _revealed + 1
  local hint_text = hint_list[_revealed]

  -- Update the brief panel
  require("neoquest.ui").reveal_hint(
    string.format("[Hint %d/%d] %s", _revealed, math.min(max_hints, 3), hint_text)
  )

  -- Tell the engine a hint was consumed (updates HUD, tracks for XP calc)
  engine.record_hint_used()

  -- Notify the player with the hint level context
  local level_labels = { "Nudge", "Clue", "Solution" }
  vim.notify(
    string.format("NeoQuest hint %d (%s): %s",
      _revealed, level_labels[_revealed] or "hint", hint_text),
    vim.log.levels.INFO
  )

  return true
end

-- Reset hint counter. Called by engine at the start of each mission attempt.
function M.reset()
  _revealed = 0
end

-- How many hints have been revealed in this attempt.
function M.count()
  return _revealed
end

-- Peek at a specific hint level without consuming it (for display/debug).
function M.peek(level, mission)
  if not mission then return nil end
  return (mission.hints or {})[level]
end

return M
