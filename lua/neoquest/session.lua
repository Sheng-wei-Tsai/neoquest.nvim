-- session.lua — Session summary and streak-break detection for NeoQuest.
--
-- Public API:
--   session.build_summary(state, date)      → summary table or nil
--   session.format_summary(summary)         → string for vim.notify
--   session.check_streak_break(state, date) → break table or nil
--   session.show_streak_break(break_info)   → fires UI overlay (ui.lua)

local M = {}

-- ---------------------------------------------------------------------------
-- build_summary(state, date) → table or nil
-- ---------------------------------------------------------------------------
-- Aggregates today's session data from state.
-- Returns nil if no session exists for `date`.
function M.build_summary(state, date)
  date = date or os.date("%Y-%m-%d")
  local sessions = state.sessions or {}

  -- Find today's session entry
  local today_session = nil
  for _, s in ipairs(sessions) do
    if s.date == date then
      today_session = s
      break
    end
  end
  if not today_session then return nil end

  -- Sum XP earned from today's attempts
  local xp_earned = 0
  for _, m in pairs(state.missions or {}) do
    for _, a in ipairs(m.attempts or {}) do
      if a.date == date and a.completed then
        xp_earned = xp_earned + (a.xp_earned or 0)
      end
    end
  end

  return {
    missions    = today_session.missions_completed or 0,
    keystrokes  = today_session.total_keystrokes   or 0,
    efficiency  = today_session.avg_efficiency     or 0,
    duration_ms = today_session.duration_ms        or 0,
    xp_earned   = xp_earned,
    streak_days = (state.player or {}).streak_days or 0,
  }
end

-- ---------------------------------------------------------------------------
-- format_summary(summary) → string
-- ---------------------------------------------------------------------------
function M.format_summary(s)
  local line1 = string.format(
    "NeoQuest · %d mission%s · %d keys · %d%% efficiency · +%d XP",
    s.missions,
    s.missions == 1 and "" or "s",
    s.keystrokes,
    s.efficiency,
    s.xp_earned
  )
  local line2
  if s.streak_days > 0 then
    line2 = string.format(
      "Come back tomorrow to keep your %d-day streak!",
      s.streak_days
    )
  else
    line2 = "Start a streak by playing again tomorrow!"
  end
  return line1 .. "\n" .. line2
end

-- ---------------------------------------------------------------------------
-- check_streak_break(state, date) → table or nil
-- ---------------------------------------------------------------------------
-- Returns a break info table when the player missed at least one day since
-- their last session. Returns nil if streak is intact (or no prior session).
--
-- break info: { was = N, longest = N, missed_date = "YYYY-MM-DD" }
function M.check_streak_break(state, date)
  date = date or os.date("%Y-%m-%d")
  local player = state.player or {}
  local last   = player.last_session_date

  if not last then return nil end
  if last == date then return nil end

  -- Check whether last session was exactly yesterday
  -- We compare by computing the epoch day difference
  local function to_days(d)
    local y, m, dm = d:match("^(%d+)-(%d+)-(%d+)$")
    if not y then return 0 end
    return math.floor(os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(dm),
                     hour = 12, min = 0, sec = 0 }) / 86400)
  end

  local last_day    = to_days(last)
  local today_day   = to_days(date)
  local gap         = today_day - last_day

  if gap <= 1 then return nil end  -- yesterday or same day → streak intact

  return {
    was     = player.streak_days or 0,   -- already reset to 0 by update_streak
    longest = (state.records or {}).longest_streak or 0,
    missed  = last,
  }
end

-- ---------------------------------------------------------------------------
-- show_streak_break(break_info) → shows overlay via ui
-- ---------------------------------------------------------------------------
function M.show_streak_break(info)
  local ui = require("neoquest.ui")
  ui.show_streak_break(info)
end

-- ---------------------------------------------------------------------------
-- register_exit_autocmd(setup_once_guard)
-- ---------------------------------------------------------------------------
-- Registers the VimLeavePre autocmd that prints the session summary.
-- Called once from neoquest.init.setup().
function M.register_exit_autocmd()
  vim.api.nvim_create_autocmd("VimLeavePre", {
    group = vim.api.nvim_create_augroup("NeoQuestSessionSummary", { clear = true }),
    callback = function()
      local ok, prog = pcall(require, "neoquest.progress")
      if not ok then return end
      local state   = prog.load()
      local summary = M.build_summary(state)
      if summary and summary.missions > 0 then
        vim.notify(M.format_summary(summary), vim.log.levels.INFO)
      end
    end,
  })
end

return M
