-- tests/helpers.lua
-- Shared test utilities for NeoQuest specs.
--
-- Usage (in any spec file):
--   local H = require("tests.helpers")

local H = {}

-- ---------------------------------------------------------------------------
-- State factories
-- ---------------------------------------------------------------------------

-- Return a fresh deep-copied DEFAULT_STATE equivalent.
-- Mirrors the structure in progress.lua without requiring file I/O.
function H.make_state(overrides)
  local state = {
    schema_version = 1,
    player = {
      username               = nil,
      xp                     = 0,
      level                  = "novice",
      streak_days            = 0,
      streak_freeze_available = false,
      badges                 = {},
      last_session_date      = nil,
      daily_completed        = {},
    },
    sessions         = {},
    missions         = {},
    key_frequency    = {},
    anti_pattern_totals = {
      missed_dot  = 0,
      arrow_keys  = 0,
      insert_move = 0,
    },
    records = {
      fastest_mission_keys     = nil,
      fastest_mission_time_ms  = nil,
      longest_streak           = 0,
      most_missions_one_session = 0,
      best_daily_efficiency    = 0,
    },
    perf_counters = {},
  }
  if overrides then
    state = vim.tbl_deep_extend("force", state, overrides)
  end
  return state
end

-- Return a minimal tracker.finalize() result table.
function H.make_attempt(overrides)
  local attempt = {
    date          = os.date("%Y-%m-%d"),
    keystrokes    = 10,
    efficiency    = 80,
    time_ms       = 5000,
    elapsed_ms    = 5000,
    hints_used    = 0,
    xp_earned     = 100,
    beat_par      = false,
    completed     = true,
    anti_patterns = {
      arrow_keys    = 0,
      insert_move   = 0,
      missed_dot    = 0,
      escape_spam   = 0,
      undo_redo     = 0,
      dd_then_p     = 0,
      missed_ci_quote = 0,
      missed_daw    = 0,
    },
    key_frequency = {},
    vpm           = 60,
    keys_per_second = 2.0,
  }
  if overrides then
    attempt = vim.tbl_deep_extend("force", attempt, overrides)
  end
  return attempt
end

-- Return a minimal mission table.
function H.make_mission(overrides)
  local mission = {
    id              = "1.1",
    title           = "Test Mission",
    scenario        = "A test scenario.",
    goal_description = "Do the thing.",
    filetype        = "text",
    initial_buffer  = "hello world",
    goal_buffer     = "hello neovim",
    par_keystrokes  = 5,
    hints           = { "Hint 1", "Hint 2", "Hint 3" },
    new_skill       = "test skill",
  }
  if overrides then
    mission = vim.tbl_deep_extend("force", mission, overrides)
  end
  return mission
end

-- ---------------------------------------------------------------------------
-- Buffer / line helpers
-- ---------------------------------------------------------------------------

-- Assert that at least one line in `lines` matches Lua pattern `pattern`.
function H.assert_buf_has(lines, pattern)
  for _, l in ipairs(lines) do
    if l:match(pattern) then return true end
  end
  error("Expected pattern '" .. pattern .. "' not found in lines:\n" ..
    table.concat(lines, "\n"), 2)
end

-- Assert no line matches the pattern.
function H.assert_buf_lacks(lines, pattern)
  for _, l in ipairs(lines) do
    if l:match(pattern) then
      error("Unexpected pattern '" .. pattern .. "' found in lines:\n" ..
        table.concat(lines, "\n"), 2)
    end
  end
  return true
end

-- Split a string by newlines into a lines table.
function H.splitlines(str)
  local lines = {}
  for l in (str .. "\n"):gmatch("([^\n]*)\n") do
    table.insert(lines, l)
  end
  return lines
end

-- ---------------------------------------------------------------------------
-- Mission record helpers
-- ---------------------------------------------------------------------------

-- Mark a mission as completed in state.missions.
function H.complete_mission(state, mission_id, opts)
  opts = opts or {}
  state.missions[mission_id] = {
    completed       = true,
    best_keystrokes = opts.keystrokes or 10,
    best_time_ms    = opts.time_ms    or 5000,
    best_efficiency = opts.efficiency or 80,
    best_beat_par   = opts.beat_par   or false,
    hints_used_best = opts.hints_used or 0,
    attempts        = {},
  }
end

-- Mark all missions in a chapter as completed.
-- chapter_total: number of missions in that chapter.
function H.complete_chapter(state, ch_num, chapter_total, opts)
  for i = 1, chapter_total do
    H.complete_mission(state, ch_num .. "." .. i, opts)
  end
end

-- ---------------------------------------------------------------------------
-- Vim API stubs
-- Used in unit tests that exercise pure-logic functions without a real Neovim.
-- Call H.stub_vim_api() at the top of a describe block; call H.restore_vim_api()
-- in after_each / after_all.
-- ---------------------------------------------------------------------------

local _original_vim_notify

function H.stub_vim_notify()
  _original_vim_notify = vim.notify
  local calls = {}
  vim.notify = function(msg, level)
    table.insert(calls, { msg = msg, level = level })
  end
  return calls  -- live table; test can inspect it
end

function H.restore_vim_notify()
  if _original_vim_notify then
    vim.notify = _original_vim_notify
    _original_vim_notify = nil
  end
end

return H
