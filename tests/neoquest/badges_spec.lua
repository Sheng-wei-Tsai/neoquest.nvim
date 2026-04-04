-- tests/neoquest/badges_spec.lua
-- TDD tests for badges.lua
-- Run: make test FILE=badges

local H = require("tests.helpers")

describe("badges", function()
  local badges

  before_each(function()
    package.loaded["neoquest.badges"]   = nil
    package.loaded["neoquest.chapters"] = nil
    badges = require("neoquest.badges")
  end)

  after_each(function()
    package.loaded["neoquest.chapters"] = nil
  end)

  -- -------------------------------------------------------------------------
  -- M.get / M.all
  -- -------------------------------------------------------------------------
  describe("get", function()
    it("returns a badge definition for a known id", function()
      local b = badges.get("survivor")
      assert.is_table(b)
      assert.equals("Survivor", b.name)
      assert.equals("⚑",       b.icon)
    end)

    it("returns nil for an unknown id", function()
      assert.is_nil(badges.get("does_not_exist"))
    end)
  end)

  describe("all", function()
    it("returns all badges (at least 23)", function()
      local all = badges.all()
      assert.is_true(#all >= 23)
    end)

    it("every badge has id, name, icon, desc", function()
      for _, b in ipairs(badges.all()) do
        assert.is_string(b.id,   "badge missing id")
        assert.is_string(b.name, "badge missing name: " .. tostring(b.id))
        assert.is_string(b.icon, "badge missing icon: " .. tostring(b.id))
        assert.is_string(b.desc, "badge missing desc: " .. tostring(b.id))
      end
    end)
  end)

  -- -------------------------------------------------------------------------
  -- M.award
  -- -------------------------------------------------------------------------
  describe("award", function()
    it("adds a badge to state.player.badges", function()
      local state = H.make_state()
      badges.award(state, "survivor")
      assert.same({ "survivor" }, state.player.badges)
    end)

    it("returns true when newly awarded", function()
      local state = H.make_state()
      assert.is_true(badges.award(state, "mover"))
    end)

    it("returns false and does not duplicate when already held", function()
      local state = H.make_state()
      badges.award(state, "editor")
      local result = badges.award(state, "editor")
      assert.is_false(result)
      assert.equals(1, #state.player.badges)
    end)

    it("initialises state.player.badges when nil", function()
      local state = H.make_state()
      state.player.badges = nil
      badges.award(state, "surgeon")
      assert.is_table(state.player.badges)
      assert.equals(1, #state.player.badges)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- M.streak_xp
  -- -------------------------------------------------------------------------
  describe("streak_xp", function()
    it("returns correct XP for streak badges", function()
      assert.equals(30,   badges.streak_xp("consistent"))
      assert.equals(100,  badges.streak_xp("week_warrior"))
      assert.equals(250,  badges.streak_xp("fortnight"))
      assert.equals(500,  badges.streak_xp("monthly"))
      assert.equals(2000, badges.streak_xp("centurion"))
    end)

    it("returns 0 for non-streak badges", function()
      assert.equals(0, badges.streak_xp("survivor"))
      assert.equals(0, badges.streak_xp("speed_demon"))
      assert.equals(0, badges.streak_xp("does_not_exist"))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- M.check — performance badges
  -- -------------------------------------------------------------------------
  describe("check: first_blood", function()
    it("awards first_blood on the first completed mission", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1")
      local earned = badges.check(state, "1.1", H.make_attempt())
      assert.truthy(vim.tbl_contains(earned, "first_blood"))
    end)

    it("does not re-award first_blood on second completion", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1")
      badges.award(state, "first_blood")  -- already held
      local earned = badges.check(state, "1.1", H.make_attempt())
      assert.is_false(vim.tbl_contains(earned, "first_blood"))
    end)
  end)

  describe("check: speed_demon", function()
    it("awards speed_demon when 10+ missions have best_beat_par=true", function()
      local state = H.make_state()
      for i = 1, 10 do
        H.complete_mission(state, "1." .. i, { beat_par = true })
      end
      -- check() counts missions from state, not from attempt
      local earned = badges.check(state, "1.1", H.make_attempt({ beat_par = true }))
      assert.truthy(vim.tbl_contains(earned, "speed_demon"))
    end)

    it("does not award speed_demon with fewer than 10", function()
      local state = H.make_state()
      for i = 1, 9 do
        H.complete_mission(state, "1." .. i, { beat_par = true })
      end
      local earned = badges.check(state, "1.1", H.make_attempt({ beat_par = true }))
      assert.is_false(vim.tbl_contains(earned, "speed_demon"))
    end)
  end)

  describe("check: perfectionist", function()
    it("awards perfectionist when 5+ missions have 100% efficiency", function()
      local state = H.make_state()
      for i = 1, 5 do
        H.complete_mission(state, "1." .. i, { efficiency = 100 })
      end
      local earned = badges.check(state, "1.1", H.make_attempt({ efficiency = 100 }))
      assert.truthy(vim.tbl_contains(earned, "perfectionist"))
    end)

    it("does not award perfectionist with fewer than 5", function()
      local state = H.make_state()
      for i = 1, 4 do
        H.complete_mission(state, "1." .. i, { efficiency = 100 })
      end
      local earned = badges.check(state, "1.1", H.make_attempt({ efficiency = 100 }))
      assert.is_false(vim.tbl_contains(earned, "perfectionist"))
    end)
  end)

  describe("check: the_repeater", function()
    it("awards the_repeater after 3 beat_par + dot operator attempts", function()
      local state = H.make_state()
      state.perf_counters = { dot_par_beats = 2 }  -- 2 already logged
      local attempt = H.make_attempt({
        beat_par      = true,
        key_frequency = { ["."] = 3 },
      })
      local earned = badges.check(state, "3.5", attempt)
      assert.truthy(vim.tbl_contains(earned, "the_repeater"))
    end)

    it("does not award without beat_par", function()
      local state   = H.make_state()
      state.perf_counters = { dot_par_beats = 2 }
      local attempt = H.make_attempt({
        beat_par      = false,
        key_frequency = { ["."] = 5 },
      })
      local earned = badges.check(state, "3.5", attempt)
      assert.is_false(vim.tbl_contains(earned, "the_repeater"))
    end)
  end)

  describe("check: macro_god", function()
    it("awards macro_god on a ch07 mission completed in under 5 keystrokes", function()
      local state   = H.make_state()
      local attempt = H.make_attempt({ keystrokes = 4 })
      local earned  = badges.check(state, "7.1", attempt)
      assert.truthy(vim.tbl_contains(earned, "macro_god"))
    end)

    it("does not award macro_god on a ch07 mission with 5+ keystrokes", function()
      local state   = H.make_state()
      local attempt = H.make_attempt({ keystrokes = 5 })
      local earned  = badges.check(state, "7.1", attempt)
      assert.is_false(vim.tbl_contains(earned, "macro_god"))
    end)

    it("does not award macro_god on a non-ch07 mission even under 5 keys", function()
      local state   = H.make_state()
      local attempt = H.make_attempt({ keystrokes = 2 })
      local earned  = badges.check(state, "3.1", attempt)
      assert.is_false(vim.tbl_contains(earned, "macro_god"))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- M.check — skill badges
  -- -------------------------------------------------------------------------
  describe("check: skill badge (chapter complete)", function()
    local function make_chapters_stub(total)
      return {
        info = function(n)
          if n <= 2 then return { id = n, title = "Ch" .. n, total = total } end
          return nil
        end,
        get = function(n)
          if n <= 2 then
            local ms = {}
            for i = 1, total do
              table.insert(ms, { id = n .. "." .. i, title = "M" .. i })
            end
            return { missions = ms }
          end
          return nil
        end,
      }
    end

    it("awards survivor when chapter 1 is complete", function()
      local state = H.make_state()
      H.complete_chapter(state, 1, 4)
      package.loaded["neoquest.chapters"] = make_chapters_stub(4)
      local earned = badges.check(state, "1.4", H.make_attempt())
      assert.truthy(vim.tbl_contains(earned, "survivor"))
    end)

    it("does not award survivor when chapter 1 is incomplete", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1")
      H.complete_mission(state, "1.2")
      -- 1.3 and 1.4 missing
      package.loaded["neoquest.chapters"] = make_chapters_stub(4)
      local earned = badges.check(state, "1.2", H.make_attempt())
      assert.is_false(vim.tbl_contains(earned, "survivor"))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- M.check — streak badges
  -- -------------------------------------------------------------------------
  describe("check: streak badges", function()
    it("awards consistent at streak 3", function()
      local state = H.make_state()
      state.player.streak_days = 3
      local earned = badges.check(state, "1.1", H.make_attempt())
      assert.truthy(vim.tbl_contains(earned, "consistent"))
    end)

    it("awards week_warrior at streak 7", function()
      local state = H.make_state()
      state.player.streak_days = 7
      local earned = badges.check(state, "1.1", H.make_attempt())
      assert.truthy(vim.tbl_contains(earned, "week_warrior"))
    end)

    it("awards all milestone badges when streak is 100", function()
      local state = H.make_state()
      state.player.streak_days = 100
      local earned = badges.check(state, "1.1", H.make_attempt())
      local ids = {}
      for _, id in ipairs(earned) do ids[id] = true end
      assert.is_true(ids["consistent"]   or false)
      assert.is_true(ids["week_warrior"] or false)
      assert.is_true(ids["fortnight"]    or false)
      assert.is_true(ids["monthly"]      or false)
      assert.is_true(ids["centurion"]    or false)
    end)

    it("does not re-award a streak badge already held", function()
      local state = H.make_state()
      state.player.streak_days = 7
      badges.award(state, "week_warrior")
      local earned = badges.check(state, "1.1", H.make_attempt())
      assert.is_false(vim.tbl_contains(earned, "week_warrior"))
    end)
  end)
end)
