-- tests/neoquest/progress_spec.lua
-- TDD tests for progress.lua pure-logic functions.
-- File I/O is stubbed — no disk reads or writes happen in these tests.
-- Run: make test FILE=progress

local H = require("tests.helpers")

describe("progress", function()
  local progress

  before_each(function()
    package.loaded["neoquest.progress"] = nil
    progress = require("neoquest.progress")
  end)

  -- -------------------------------------------------------------------------
  -- xp_to_level
  -- -------------------------------------------------------------------------
  describe("xp_to_level", function()
    it("returns novice at 0 XP", function()
      assert.equals("novice", progress.xp_to_level(0))
    end)

    it("returns novice just below apprentice threshold", function()
      assert.equals("novice", progress.xp_to_level(499))
    end)

    it("returns apprentice at 500 XP", function()
      assert.equals("apprentice", progress.xp_to_level(500))
    end)

    it("returns journeyman at 1500 XP", function()
      assert.equals("journeyman", progress.xp_to_level(1500))
    end)

    it("returns craftsman at 4000 XP", function()
      assert.equals("craftsman", progress.xp_to_level(4000))
    end)

    it("returns expert at 10000 XP", function()
      assert.equals("expert", progress.xp_to_level(10000))
    end)

    it("returns vimmaster at 25000 XP", function()
      assert.equals("vimmaster", progress.xp_to_level(25000))
    end)

    it("returns legend at 60000 XP", function()
      assert.equals("legend", progress.xp_to_level(60000))
    end)

    it("stays at legend above 60000 XP", function()
      assert.equals("legend", progress.xp_to_level(999999))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- xp_progress
  -- -------------------------------------------------------------------------
  describe("xp_progress", function()
    it("returns 0 pct at the floor of a level", function()
      local p = progress.xp_progress(500, "apprentice")
      assert.equals(0, p.pct)
      assert.equals(500,  p.floor)
      assert.equals(1500, p.ceil)
    end)

    it("returns 50 pct at the midpoint of a level", function()
      -- apprentice: 500–1500 → midpoint at 1000
      local p = progress.xp_progress(1000, "apprentice")
      assert.equals(50, p.pct)
    end)

    it("returns 100 pct at the ceiling of a level", function()
      local p = progress.xp_progress(1500, "apprentice")
      assert.equals(100, p.pct)
    end)

    it("clamps to 100 beyond the ceiling", function()
      local p = progress.xp_progress(9999, "journeyman")
      assert.equals(100, p.pct)
    end)

    it("returns 100 pct for legend (no next level)", function()
      local p = progress.xp_progress(80000, "legend")
      assert.equals(100, p.pct)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- add_xp
  -- -------------------------------------------------------------------------
  describe("add_xp", function()
    it("increments player.xp by amount", function()
      local state = H.make_state()
      state.player.xp    = 100
      state.player.level = "novice"
      progress.add_xp(state, 50)
      assert.equals(150, state.player.xp)
    end)

    it("returns false when no level-up occurs", function()
      local state = H.make_state()
      state.player.xp    = 0
      state.player.level = "novice"
      assert.is_false(progress.add_xp(state, 100))
    end)

    it("returns true and updates level when threshold is crossed", function()
      local state = H.make_state()
      state.player.xp    = 490
      state.player.level = "novice"
      local leveled = progress.add_xp(state, 20)  -- 490 + 20 = 510 >= 500
      assert.is_true(leveled)
      assert.equals("apprentice", state.player.level)
    end)

    it("handles multiple level-up thresholds in one add_xp call", function()
      local state = H.make_state()
      state.player.xp    = 0
      state.player.level = "novice"
      -- Add enough to skip straight to journeyman (1500)
      progress.add_xp(state, 1600)
      assert.equals("journeyman", state.player.level)
    end)

    it("updates records.longest_streak if new streak is higher (does not break)", function()
      -- add_xp does not touch streak — verify it doesn't accidentally reset it
      local state = H.make_state()
      state.player.streak_days    = 5
      state.records.longest_streak = 3
      progress.add_xp(state, 100)
      assert.equals(5, state.player.streak_days)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- record_attempt
  -- -------------------------------------------------------------------------
  describe("record_attempt", function()
    it("creates mission record on first attempt", function()
      local state = H.make_state()
      local attempt = H.make_attempt({ keystrokes = 8, efficiency = 90,
                                        time_ms = 3000, hints_used = 0,
                                        beat_par = true, completed = true })
      progress.record_attempt(state, "2.1", attempt)
      local m = state.missions["2.1"]
      assert.is_table(m)
      assert.is_true(m.completed)
      assert.equals(8,  m.best_keystrokes)
      assert.equals(90, m.best_efficiency)
    end)

    it("updates best_keystrokes when new attempt is faster", function()
      local state = H.make_state()
      progress.record_attempt(state, "1.1", H.make_attempt({ keystrokes = 12, completed = true }))
      progress.record_attempt(state, "1.1", H.make_attempt({ keystrokes = 7,  completed = true }))
      assert.equals(7, state.missions["1.1"].best_keystrokes)
    end)

    it("does not update best_keystrokes when new attempt is slower", function()
      local state = H.make_state()
      progress.record_attempt(state, "1.1", H.make_attempt({ keystrokes = 7,  completed = true }))
      progress.record_attempt(state, "1.1", H.make_attempt({ keystrokes = 15, completed = true }))
      assert.equals(7, state.missions["1.1"].best_keystrokes)
    end)

    it("sets best_beat_par=true when attempt beats par", function()
      local state = H.make_state()
      progress.record_attempt(state, "1.2", H.make_attempt({ beat_par = true, completed = true }))
      assert.is_true(state.missions["1.2"].best_beat_par)
    end)

    it("tracks hints_used_best as minimum hints across attempts", function()
      local state = H.make_state()
      progress.record_attempt(state, "3.1",
        H.make_attempt({ hints_used = 2, completed = true }))
      progress.record_attempt(state, "3.1",
        H.make_attempt({ hints_used = 1, completed = true }))
      progress.record_attempt(state, "3.1",
        H.make_attempt({ hints_used = 3, completed = true }))
      assert.equals(1, state.missions["3.1"].hints_used_best)
    end)

    it("updates global records.fastest_mission_keys", function()
      local state = H.make_state()
      local a = H.make_attempt({ keystrokes = 4, date = "2024-01-01", completed = true })
      progress.record_attempt(state, "1.1", a)
      assert.equals(4,     state.records.fastest_mission_keys.value)
      assert.equals("1.1", state.records.fastest_mission_keys.mission)
    end)

    it("appends the attempt to attempts list", function()
      local state = H.make_state()
      progress.record_attempt(state, "4.2", H.make_attempt({ completed = true }))
      progress.record_attempt(state, "4.2", H.make_attempt({ completed = true }))
      assert.equals(2, #state.missions["4.2"].attempts)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- update_streak
  -- -------------------------------------------------------------------------
  describe("update_streak", function()
    it("sets streak to 1 on first ever session", function()
      local state = H.make_state()
      state.player.last_session_date = nil
      state.player.streak_days       = 0
      progress.update_streak(state, "2024-06-01")
      assert.equals(1, state.player.streak_days)
    end)

    it("increments streak when last session was yesterday", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-05-31"
      state.player.streak_days       = 4
      progress.update_streak(state, "2024-06-01")
      assert.equals(5, state.player.streak_days)
    end)

    it("does not change streak when last session was today", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-06-01"
      state.player.streak_days       = 7
      progress.update_streak(state, "2024-06-01")
      assert.equals(7, state.player.streak_days)
    end)

    it("resets streak to 1 when a day was missed (no freeze)", function()
      local state = H.make_state()
      state.player.last_session_date  = "2024-05-29"  -- 2 days ago
      state.player.streak_days        = 10
      state.player.streak_freeze_available = false
      progress.update_streak(state, "2024-06-01")
      assert.equals(1, state.player.streak_days)
    end)

    it("preserves streak and consumes freeze when a day was missed with freeze", function()
      local state = H.make_state()
      state.player.last_session_date      = "2024-05-30"  -- 2 days ago
      state.player.streak_days            = 8
      state.player.streak_freeze_available = true
      progress.update_streak(state, "2024-06-01")
      assert.equals(9,     state.player.streak_days)  -- still incremented
      assert.is_false(state.player.streak_freeze_available)
    end)

    it("updates longest_streak record when current beats it", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-05-31"
      state.player.streak_days       = 14
      state.records.longest_streak   = 14
      progress.update_streak(state, "2024-06-01")
      assert.equals(15, state.records.longest_streak)
    end)

    it("updates last_session_date to today", function()
      local state = H.make_state()
      state.player.last_session_date = "2024-05-31"
      state.player.streak_days       = 1
      progress.update_streak(state, "2024-06-01")
      assert.equals("2024-06-01", state.player.last_session_date)
    end)
  end)
end)
