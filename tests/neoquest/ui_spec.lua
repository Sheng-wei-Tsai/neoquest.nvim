-- tests/neoquest/ui_spec.lua
-- Floating-window and validator smoke tests ensuring Neovim 0.9-0.12+ compatibility.

local H = require("tests.helpers")

describe("ui floating windows", function()
  local ui

  before_each(function()
    package.loaded["neoquest.ui"] = nil
    ui = require("neoquest.ui")
  end)

  after_each(function()
    pcall(ui.close_all)
    pcall(ui.close_dashboard)
  end)

  it("opens dashboard without invalid nvim_open_win keys or broken UTF-8 borders", function()
    local state = H.make_state()
    assert.has_no.errors(function()
      ui.dashboard(state)
    end)
    local buf = vim.api.nvim_get_current_buf()
    local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
    assert.is_true(#lines > 5)
    local expected_w = vim.fn.strdisplaywidth(lines[1])
    for _, line in ipairs(lines) do
      assert.equals(expected_w, vim.fn.strdisplaywidth(line))
    end
  end)

  it("opens chapter_select without errors", function()
    local state = H.make_state()
    assert.has_no.errors(function()
      ui.chapter_select(state, function() end)
    end)
  end)

  it("opens mission brief and HUD without errors", function()
    local state = H.make_state()
    local mission = H.make_mission()
    assert.has_no.errors(function()
      ui.open_mission_brief(mission, state)
      ui.open_hud(state)
    end)
  end)

  it("opens UTF-8 box overlay with display width instead of byte length", function()
    assert.has_no.errors(function()
      ui.show_success({
        keystrokes = 2,
        par = 2,
        beat_par = true,
        efficiency = 100,
        xp_gained = 150,
        total_xp = 150,
        new_skill = "`dd` — delete current line",
        is_keys_record = true,
      })
    end)
  end)

  it("validates goal_buffer missions without Lua gsub multi-return error", function()
    local validator = require("neoquest.validator")
    local buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, { "service:", "  name: api" })
    local fired = false
    validator.arm(buf, { goal_buffer = "service:\n  name: api\n" }, function()
      fired = true
    end)
    assert.has_no.errors(function()
      validator.check()
    end)
    validator.disarm()
    vim.api.nvim_buf_delete(buf, { force = true })
    assert.is_true(fired)
  end)
end)
