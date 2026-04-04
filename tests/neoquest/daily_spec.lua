-- tests/neoquest/daily_spec.lua
-- TDD tests for daily.lua
-- Run: make test FILE=daily

local H = require("tests.helpers")

describe("daily", function()
  local daily

  before_each(function()
    package.loaded["neoquest.daily"] = nil
    daily = require("neoquest.daily")
  end)

  -- -------------------------------------------------------------------------
  -- seed()
  -- -------------------------------------------------------------------------
  describe("seed", function()
    it("returns an integer for any date string", function()
      local s = daily._seed("2024-01-15")
      assert.is_number(s)
      assert.is_true(s >= 0)
    end)

    it("returns the same value for the same date", function()
      assert.equals(daily._seed("2024-03-01"), daily._seed("2024-03-01"))
    end)

    it("returns different values for different dates", function()
      assert.not_equals(daily._seed("2024-01-01"), daily._seed("2024-01-02"))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- get_mission()
  -- -------------------------------------------------------------------------
  describe("get_mission", function()
    local function make_pool()
      return {
        { id = "1.1", title = "A" },
        { id = "1.2", title = "B" },
        { id = "2.1", title = "C" },
        { id = "2.2", title = "D" },
        { id = "3.1", title = "E" },
      }
    end

    it("returns a mission from the pool", function()
      local pool = make_pool()
      local state = H.make_state()
      local m = daily.get_mission(state, "2024-06-15", pool)
      assert.is_table(m)
      assert.is_string(m.id)
    end)

    it("returns the same mission every call on the same date", function()
      local pool  = make_pool()
      local state = H.make_state()
      local m1 = daily.get_mission(state, "2024-06-15", pool)
      local m2 = daily.get_mission(state, "2024-06-15", pool)
      assert.equals(m1.id, m2.id)
    end)

    it("returns a different mission on a different date (usually)", function()
      -- With 5 missions this has a 4/5 chance of being different.
      -- Use dates far apart to make collision extremely unlikely.
      local pool  = make_pool()
      local state = H.make_state()
      local m1 = daily.get_mission(state, "2024-01-01", pool)
      local m2 = daily.get_mission(state, "2024-07-15", pool)
      -- We can't assert strictly different (hash collision possible with 5 items)
      -- but both must be valid missions
      assert.is_table(m1)
      assert.is_table(m2)
    end)

    it("returns nil for an empty pool", function()
      local state = H.make_state()
      local m = daily.get_mission(state, "2024-06-15", {})
      assert.is_nil(m)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- is_daily()
  -- -------------------------------------------------------------------------
  describe("is_daily", function()
    it("returns true when mission_id matches today's daily", function()
      local pool  = { { id = "2.3", title = "X" } }  -- only one → always chosen
      local state = H.make_state()
      local date  = "2024-09-10"
      assert.is_true(daily.is_daily(state, "2.3", date, pool))
    end)

    it("returns false for a non-daily mission id", function()
      local pool  = { { id = "2.3", title = "X" } }
      local state = H.make_state()
      assert.is_false(daily.is_daily(state, "1.1", "2024-09-10", pool))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- mark_complete() / already_done()
  -- -------------------------------------------------------------------------
  describe("mark_complete and already_done", function()
    it("returns false before completion", function()
      local state = H.make_state()
      assert.is_false(daily.already_done(state, "2024-06-15"))
    end)

    it("returns true after mark_complete", function()
      local state = H.make_state()
      daily.mark_complete(state, "2024-06-15")
      assert.is_true(daily.already_done(state, "2024-06-15"))
    end)

    it("does not affect a different date", function()
      local state = H.make_state()
      daily.mark_complete(state, "2024-06-15")
      assert.is_false(daily.already_done(state, "2024-06-16"))
    end)
  end)
end)
