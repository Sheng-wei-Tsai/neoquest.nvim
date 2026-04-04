-- tests/neoquest/init_spec.lua
-- TDD tests for :NeoQuest command argument parsing.
-- Run: make test FILE=init

local H = require("tests.helpers")

describe("neoquest command dispatch", function()
  local nq

  before_each(function()
    package.loaded["neoquest"] = nil
    -- Stub heavy dependencies so we don't spin up the full engine
    package.loaded["neoquest.progress"] = {
      load   = function() return H.make_state() end,
      save   = function() end,
      update_streak = function() end,
    }
    package.loaded["neoquest.ui"]     = {
      dashboard    = function() end,
      open_hud     = function() end,
      stats        = function() end,
      close_dashboard = function() end,
    }
    package.loaded["neoquest.engine"] = {
      start        = function() end,
      skip         = function() end,
      load_chapter = function() end,
      is_active    = function() return false end,
    }
    package.loaded["neoquest.hints"]  = { reveal = function() end }
    package.loaded["neoquest.detector"] = {
      invalidate = function() end,
      scan       = function() end,
      summary    = function() return "ok" end,
    }

    nq = require("neoquest")
    nq.setup({})
  end)

  after_each(function()
    package.loaded["neoquest"] = nil
    package.loaded["neoquest.progress"] = nil
    package.loaded["neoquest.ui"]       = nil
    package.loaded["neoquest.engine"]   = nil
    package.loaded["neoquest.hints"]    = nil
    package.loaded["neoquest.detector"] = nil
  end)

  -- -------------------------------------------------------------------------
  -- Subcommand routing
  -- -------------------------------------------------------------------------

  it("routes bare :NeoQuest to dashboard", function()
    local called = false
    package.loaded["neoquest.ui"].dashboard = function() called = true end
    nq.command("")
    assert.is_true(called)
  end)

  it("routes 'start' to engine.start", function()
    local called = false
    package.loaded["neoquest.engine"].start = function() called = true end
    nq.command("start")
    assert.is_true(called)
  end)

  it("routes 'hint' to hints.reveal", function()
    local called = false
    package.loaded["neoquest.hints"].reveal = function() called = true end
    nq.command("hint")
    assert.is_true(called)
  end)

  it("routes 'stats' to ui.stats", function()
    local called = false
    package.loaded["neoquest.ui"].stats = function() called = true end
    nq.command("stats")
    assert.is_true(called)
  end)

  it("shows a warning for unknown subcommands", function()
    local msgs = H.stub_vim_notify()
    nq.command("foobar")
    H.restore_vim_notify()
    assert.equals(1, #msgs)
    assert.truthy(msgs[1].msg:match("unknown"))
  end)

  -- -------------------------------------------------------------------------
  -- :NeoQuest chapter {n} argument parsing
  -- -------------------------------------------------------------------------

  it("routes 'chapter 3' to engine.load_chapter(3)", function()
    local received = nil
    package.loaded["neoquest.engine"].load_chapter = function(n) received = n end
    nq.command("chapter 3")
    assert.equals(3, received)
  end)

  it("routes 'chapter 12' to engine.load_chapter(12)", function()
    local received = nil
    package.loaded["neoquest.engine"].load_chapter = function(n) received = n end
    nq.command("chapter 12")
    assert.equals(12, received)
  end)

  it("warns when chapter number is out of range", function()
    local msgs = H.stub_vim_notify()
    nq.command("chapter 99")
    H.restore_vim_notify()
    assert.equals(1, #msgs)
    assert.truthy(msgs[1].msg:match("[Cc]hapter"))
  end)

  it("warns when chapter argument is missing", function()
    local msgs = H.stub_vim_notify()
    nq.command("chapter")
    H.restore_vim_notify()
    assert.equals(1, #msgs)
    assert.truthy(msgs[1].msg:match("[Cc]hapter"))
  end)

  it("warns when chapter argument is not a number", function()
    local msgs = H.stub_vim_notify()
    nq.command("chapter foo")
    H.restore_vim_notify()
    assert.equals(1, #msgs)
    assert.truthy(msgs[1].msg:match("[Cc]hapter"))
  end)
end)
