-- tests/neoquest/stats_spec.lua
-- TDD tests for stats.lua data aggregation functions.
-- Run: make test FILE=stats

local H = require("tests.helpers")

describe("stats", function()
  local stats

  before_each(function()
    -- Force fresh module load each test
    package.loaded["neoquest.stats"] = nil
    stats = require("neoquest.stats")
  end)

  -- -------------------------------------------------------------------------
  -- summary_totals
  -- -------------------------------------------------------------------------
  describe("summary_totals", function()
    it("returns zeros for empty state", function()
      local state = H.make_state()
      local t = stats.summary_totals(state)
      assert.equals(0, t.missions_completed)
      assert.equals(0, t.total_keystrokes)
      assert.equals(0, t.avg_efficiency)
      assert.equals(0, t.badges_earned)
      assert.equals(0, t.total_xp)
    end)

    it("counts completed missions correctly", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1")
      H.complete_mission(state, "1.2")
      state.missions["1.3"] = { completed = false, attempts = {} }
      local t = stats.summary_totals(state)
      assert.equals(2, t.missions_completed)
    end)

    it("sums key_frequency for total_keystrokes", function()
      local state = H.make_state({
        key_frequency = { j = 50, k = 30, w = 20 },
      })
      local t = stats.summary_totals(state)
      assert.equals(100, t.total_keystrokes)
    end)

    it("counts badges from state.player.badges", function()
      local state = H.make_state()
      state.player.badges = { "survivor", "mover", "editor" }
      local t = stats.summary_totals(state)
      assert.equals(3, t.badges_earned)
    end)

    it("computes avg_efficiency from completed mission records", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1", { efficiency = 80 })
      H.complete_mission(state, "1.2", { efficiency = 60 })
      local t = stats.summary_totals(state)
      assert.equals(70, t.avg_efficiency)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- mission_rows
  -- -------------------------------------------------------------------------
  describe("mission_rows", function()
    it("returns a row for each mission in order", function()
      local state = H.make_state()
      H.complete_mission(state, "1.1", { keystrokes = 6, efficiency = 90 })

      -- We need chapter info — stub it
      local chapters_stub = {
        info = function(n)
          if n == 1 then return { id = 1, title = "Survival", total = 4 } end
          return nil
        end,
        get  = function(n)
          if n == 1 then
            return {
              missions = {
                { id = "1.1", title = "The Escape",   par_keystrokes = 4 },
                { id = "1.2", title = "Leave Your Mark", par_keystrokes = 18 },
              },
            }
          end
          return nil
        end,
      }
      package.loaded["neoquest.chapters"] = chapters_stub

      local rows = stats.mission_rows(state)
      assert.is_true(#rows >= 1)
      local r = rows[1]
      assert.equals("1.1",  r.id)
      assert.equals(6,      r.best_keys)
      assert.equals(4,      r.par)
      assert.equals(90,     r.efficiency)
      assert.equals(true,   r.completed)

      package.loaded["neoquest.chapters"] = nil
    end)

    it("marks incomplete missions correctly", function()
      local state = H.make_state()
      local chapters_stub = {
        info = function(n)
          if n == 1 then return { id = 1, title = "Survival", total = 2 } end
          return nil
        end,
        get = function(n)
          if n == 1 then
            return {
              missions = {
                { id = "1.1", title = "A", par_keystrokes = 5 },
                { id = "1.2", title = "B", par_keystrokes = 8 },
              },
            }
          end
          return nil
        end,
      }
      package.loaded["neoquest.chapters"] = chapters_stub

      local rows = stats.mission_rows(state)
      assert.equals(false, rows[1].completed)
      assert.equals(false, rows[2].completed)

      package.loaded["neoquest.chapters"] = nil
    end)
  end)

  -- -------------------------------------------------------------------------
  -- heatmap_data
  -- -------------------------------------------------------------------------
  describe("heatmap_data", function()
    it("returns empty map for empty key_frequency", function()
      local state = H.make_state()
      local hm = stats.heatmap_data(state)
      assert.is_table(hm)
    end)

    it("normalizes frequencies to 0–4 heat levels", function()
      local state = H.make_state({
        key_frequency = { j = 100, k = 50, w = 10, q = 0 },
      })
      local hm = stats.heatmap_data(state)
      -- j is max → heat level 4
      assert.equals(4, hm["j"])
      -- q is 0 → heat level 0
      assert.equals(0, hm["q"])
      -- all levels should be 0–4
      for _, v in pairs(hm) do
        assert.is_true(v >= 0 and v <= 4)
      end
    end)

    it("handles single key without division by zero", function()
      local state = H.make_state({ key_frequency = { x = 5 } })
      local hm = stats.heatmap_data(state)
      assert.equals(4, hm["x"])  -- only key → max heat
    end)
  end)

  -- -------------------------------------------------------------------------
  -- personal_records
  -- -------------------------------------------------------------------------
  describe("personal_records", function()
    it("returns nil fields for empty state", function()
      local state = H.make_state()
      local rec = stats.personal_records(state)
      assert.is_nil(rec.fastest_mission_keys)
      assert.is_nil(rec.fastest_mission_time_ms)
    end)

    it("passes through existing records", function()
      local state = H.make_state()
      state.records.fastest_mission_keys = { value = 3, mission = "2.2", date = "2024-01-01" }
      state.records.best_daily_efficiency = 95
      local rec = stats.personal_records(state)
      assert.equals(3,  rec.fastest_mission_keys.value)
      assert.equals(95, rec.best_daily_efficiency)
    end)

    it("computes longest_session from sessions", function()
      local state = H.make_state({
        sessions = {
          { date = "2024-01-01", missions_completed = 5, total_keystrokes = 300 },
          { date = "2024-01-02", missions_completed = 12, total_keystrokes = 800 },
          { date = "2024-01-03", missions_completed = 3, total_keystrokes = 150 },
        },
      })
      local rec = stats.personal_records(state)
      assert.equals(12, rec.longest_session_missions)
      assert.equals(800, rec.most_keys_one_session)
    end)
  end)
end)
