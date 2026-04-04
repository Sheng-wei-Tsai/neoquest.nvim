-- tests/neoquest/combo_spec.lua
-- TDD tests for combo.lua
-- Run: make test FILE=combo

describe("combo", function()
  local combo

  before_each(function()
    package.loaded["neoquest.combo"] = nil
    combo = require("neoquest.combo")
    combo.reset()
  end)

  -- -------------------------------------------------------------------------
  -- Initial state
  -- -------------------------------------------------------------------------

  it("starts at zero", function()
    assert.equals(0, combo.count())
  end)

  -- -------------------------------------------------------------------------
  -- Building combos with advanced keys
  -- -------------------------------------------------------------------------

  it("increments on a text-object operator sequence", function()
    combo.on_key("c", "n")
    combo.on_key("i", "n")  -- operator-pending, not insert
    combo.on_key('"', "n")
    assert.is_true(combo.count() >= 1)
  end)

  it("increments on dot repeat", function()
    combo.on_key(".", "n")
    assert.equals(1, combo.count())
  end)

  it("increments on macro replay @a", function()
    combo.on_key("@", "n")
    combo.on_key("a", "n")
    assert.is_true(combo.count() >= 1)
  end)

  it("increments on * search", function()
    combo.on_key("*", "n")
    assert.equals(1, combo.count())
  end)

  it("builds up over multiple advanced keys", function()
    combo.on_key(".", "n")
    combo.on_key(".", "n")
    combo.on_key("*", "n")
    assert.equals(3, combo.count())
  end)

  -- -------------------------------------------------------------------------
  -- Resetting on break triggers
  -- -------------------------------------------------------------------------

  it("resets on plain i (entering insert mode)", function()
    combo.on_key(".", "n")
    combo.on_key(".", "n")
    combo.on_key("i", "n")   -- enters insert mode from normal
    assert.equals(0, combo.count())
  end)

  it("resets on Escape from normal mode", function()
    combo.on_key(".", "n")
    combo.on_key("<Esc>", "n")
    assert.equals(0, combo.count())
  end)

  it("resets on arrow key", function()
    combo.on_key(".", "n")
    combo.on_key("<Up>", "n")
    assert.equals(0, combo.count())
  end)

  it("resets on undo", function()
    combo.on_key(".", "n")
    combo.on_key("u", "n")
    assert.equals(0, combo.count())
  end)

  it("does not reset on i while already in insert mode", function()
    -- In insert mode, pressing i is just typing the letter, not mode-switch
    combo.on_key(".", "n")
    local before = combo.count()
    combo.on_key("i", "i")   -- mode = insert
    assert.equals(before, combo.count())
  end)

  -- -------------------------------------------------------------------------
  -- reset()
  -- -------------------------------------------------------------------------

  it("reset() zeroes the counter", function()
    combo.on_key(".", "n")
    combo.on_key("*", "n")
    combo.reset()
    assert.equals(0, combo.count())
  end)

  -- -------------------------------------------------------------------------
  -- xp_bonus()
  -- -------------------------------------------------------------------------

  it("returns 0 bonus when combo < 2", function()
    assert.equals(0, combo.xp_bonus())
    combo.on_key(".", "n")
    assert.equals(0, combo.xp_bonus())
  end)

  it("returns 10 * combo_count when combo >= 2", function()
    combo.on_key(".", "n")
    combo.on_key(".", "n")
    assert.equals(20, combo.xp_bonus())
    combo.on_key("*", "n")
    assert.equals(30, combo.xp_bonus())
  end)
end)
