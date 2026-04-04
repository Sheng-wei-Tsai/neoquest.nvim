-- tests/neoquest/session_spec.lua
-- TDD tests for session summary and streak-break detection.
-- Run: make test FILE=session

local H = require("tests.helpers")

describe("session summary", function()
  local session

  before_each(function()
    package.loaded["neoquest.session"] = nil
    session = require("neoquest.session")
  end)

  -- -------------------------------------------------------------------------
  -- build_summary()
  -- -------------------------------------------------------------------------
  describe("build_summary", function()
    it("returns nil when no session exists for today", function()
      local state = H.make_state()
      local s = session.build_summary(state, "2024-06-15")
      assert.is_nil(s)
    end)

    it("returns a summary table for today's session", function()
      local state = H.make_state({
        sessions = {
          {
            date               = "2024-06-15",
            missions_completed = 4,
            total_keystrokes   = 312,
            avg_efficiency     = 74,
            duration_ms        = 900000,
          },
        },
        player = { xp = 3000, level = "journeyman", streak_days = 5,
                   badges = {}, last_session_date = nil, daily_completed = {} },
      })
      local s = session.build_summary(state, "2024-06-15")
      assert.is_table(s)
      assert.equals(4,   s.missions)
      assert.equals(312, s.keystrokes)
      assert.equals(74,  s.efficiency)
      assert.equals(5,   s.streak_days)
    end)

    it("sums xp_earned across today's mission attempts", function()
      local state = H.make_state({
        sessions = {
          { date = "2024-06-15", missions_completed = 2,
            total_keystrokes = 100, avg_efficiency = 80 },
        },
        missions = {
          ["1.1"] = { completed = true, attempts = {
            { date = "2024-06-15", xp_earned = 100, completed = true },
          }},
          ["1.2"] = { completed = true, attempts = {
            { date = "2024-06-15", xp_earned = 80,  completed = true },
          }},
        },
        player = { xp = 0, level = "novice", streak_days = 1,
                   badges = {}, last_session_date = nil, daily_completed = {} },
      })
      local s = session.build_summary(state, "2024-06-15")
      assert.equals(180, s.xp_earned)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- format_summary()
  -- -------------------------------------------------------------------------
  describe("format_summary", function()
    it("returns a non-empty string", function()
      local s = {
        missions   = 4,
        keystrokes = 312,
        efficiency = 74,
        xp_earned  = 380,
        streak_days = 5,
      }
      local msg = session.format_summary(s)
      assert.is_string(msg)
      assert.truthy(msg:match("4"))
      assert.truthy(msg:match("312"))
      assert.truthy(msg:match("380"))
    end)

    it("mentions streak when streak > 0", function()
      local s = { missions=1, keystrokes=10, efficiency=80, xp_earned=100, streak_days=3 }
      assert.truthy(session.format_summary(s):match("3"))
    end)
  end)
end)

describe("streak break detection", function()
  local session

  before_each(function()
    package.loaded["neoquest.session"] = nil
    session = require("neoquest.session")
  end)

  describe("check_streak_break", function()
    it("returns nil when no previous session", function()
      local state = H.make_state()
      assert.is_nil(session.check_streak_break(state, "2024-06-15"))
    end)

    it("returns nil when last session was yesterday", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-06-14"
      state.player.streak_days       = 5
      assert.is_nil(session.check_streak_break(state, "2024-06-15"))
    end)

    it("returns nil when last session was today", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-06-15"
      state.player.streak_days       = 3
      assert.is_nil(session.check_streak_break(state, "2024-06-15"))
    end)

    it("returns a break table when a day was skipped", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-06-13"
      state.player.streak_days       = 0   -- already reset by update_streak
      state.records.longest_streak   = 7
      local b = session.check_streak_break(state, "2024-06-15")
      assert.is_table(b)
      assert.equals(7, b.longest)
    end)
  end)
end)
