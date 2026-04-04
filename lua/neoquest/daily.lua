-- daily.lua — Daily challenge system for NeoQuest.
--
-- One mission per calendar day, deterministically selected from the pool of
-- all missions up to the player's furthest completed chapter.
-- Completing the daily awards +50 XP bonus.
--
-- Public API:
--   daily.get_mission(state, date, pool)  → mission table or nil
--   daily.is_daily(state, mission_id, date, pool) → bool
--   daily.mark_complete(state, date)      → mutates state
--   daily.already_done(state, date)       → bool
--   daily.mission_pool(state)             → array of missions (up to current chapter)
--   daily._seed(date_str)                 → integer (exposed for testing)

local M = {}

local DAILY_XP_BONUS = 50

-- ---------------------------------------------------------------------------
-- _seed(date_str) → integer ≥ 0
-- ---------------------------------------------------------------------------
-- Simple deterministic hash of a date string like "2024-06-15".
-- Same date → same seed on every machine (no external deps).
function M._seed(date_str)
  local n = 0
  for i = 1, #date_str do
    -- Polynomial rolling hash: fast and low-collision for short strings
    n = (n * 31 + date_str:byte(i)) % 2147483647  -- keep within Lua int range
  end
  return n
end

-- ---------------------------------------------------------------------------
-- mission_pool(state) → array of mission tables
-- ---------------------------------------------------------------------------
-- Returns all missions from chapter 1 up to (and including) the chapter the
-- player has most recently completed at least one mission in. Missions from
-- chapters the player hasn't reached are excluded to keep the challenge fair.
function M.mission_pool(state)
  local chapters = require("neoquest.chapters")
  local missions  = state.missions or {}

  -- Find the highest chapter that has any completed mission
  local max_ch = 1
  for mid, m in pairs(missions) do
    if m.completed then
      local ch = tonumber(mid:match("^(%d+)%."))
      if ch and ch > max_ch then max_ch = ch end
    end
  end

  local pool = {}
  for ch_num = 1, max_ch do
    local ch = chapters.get(ch_num)
    if ch and ch.missions then
      for _, mission in ipairs(ch.missions) do
        table.insert(pool, mission)
      end
    end
  end
  return pool
end

-- ---------------------------------------------------------------------------
-- get_mission(state, date, pool) → mission table or nil
-- ---------------------------------------------------------------------------
-- date: optional string "YYYY-MM-DD", defaults to today
-- pool: optional pre-built pool (used in tests to avoid chapter I/O)
function M.get_mission(state, date, pool)
  date = date or os.date("%Y-%m-%d")
  pool = pool or M.mission_pool(state)
  if #pool == 0 then return nil end
  local idx = (M._seed(date) % #pool) + 1
  return pool[idx]
end

-- ---------------------------------------------------------------------------
-- is_daily(state, mission_id, date, pool) → bool
-- ---------------------------------------------------------------------------
function M.is_daily(state, mission_id, date, pool)
  local m = M.get_mission(state, date, pool)
  return m ~= nil and m.id == mission_id
end

-- ---------------------------------------------------------------------------
-- mark_complete(state, date)
-- ---------------------------------------------------------------------------
-- Stores completion in state.player.daily_completed[date] = true.
-- Caller is responsible for persisting state.
function M.mark_complete(state, date)
  date = date or os.date("%Y-%m-%d")
  state.player = state.player or {}
  state.player.daily_completed = state.player.daily_completed or {}
  state.player.daily_completed[date] = true
end

-- ---------------------------------------------------------------------------
-- already_done(state, date) → bool
-- ---------------------------------------------------------------------------
function M.already_done(state, date)
  date = date or os.date("%Y-%m-%d")
  local dc = (state.player or {}).daily_completed or {}
  return dc[date] == true
end

-- ---------------------------------------------------------------------------
-- xp_bonus() → number
-- ---------------------------------------------------------------------------
function M.xp_bonus()
  return DAILY_XP_BONUS
end

return M
