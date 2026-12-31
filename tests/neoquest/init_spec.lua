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

  -- -------------------------------------------------------------------------
  -- :NeoQuest battle is Duel
  -- -------------------------------------------------------------------------

  describe("battle", function()
    local opened, saved_target

    before_each(function()
      opened = {}
      saved_target = vim.env.NEOQUEST_DUEL_TARGET
      vim.env.NEOQUEST_DUEL_TARGET = nil
      package.loaded["neoquest.arcade.duel"] = {
        open = function(opts) table.insert(opened, opts) end,
      }
    end)

    after_each(function()
      vim.env.NEOQUEST_DUEL_TARGET = saved_target
      package.loaded["neoquest.arcade.duel"] = nil
    end)

    it("opens Duel exactly as 'duel' does", function()
      nq.command("duel")
      nq.command("battle")
      assert.same({ {}, {} }, opened)
    end)

    it("passes on an invite code, as 'duel' does", function()
      nq.command("duel ABC123")
      nq.command("battle ABC123")
      assert.same({ { code = "ABC123" }, { code = "ABC123" } }, opened)
    end)

    it("uses NEOQUEST_DUEL_TARGET, as 'duel' does", function()
      vim.env.NEOQUEST_DUEL_TARGET = "XYZ789"
      nq.command("duel")
      nq.command("battle")
      assert.same({ { code = "XYZ789" }, { code = "XYZ789" } }, opened)
    end)
  end)

  it("closes the Vim RPG dashboard before opening another mode, which it would cover", function()
    for command, module in pairs({
      arcade = "neoquest.arcade",
      learn  = "neoquest.learn",
      duel   = "neoquest.arcade.duel",
      battle = "neoquest.arcade.duel",
    }) do
      local order = {}
      package.loaded["neoquest.ui"].close_dashboard = function() table.insert(order, "close") end
      package.loaded[module] = { open = function() table.insert(order, "open") end }
      nq.command(command)
      package.loaded[module] = nil
      assert.same({ "close", "open" }, order, command)
    end
  end)

  -- -------------------------------------------------------------------------
  -- Completion
  -- -------------------------------------------------------------------------

  describe("completion", function()
    local words, saved_input
    local STUBBED = { "neoquest.arcade", "neoquest.arcade.duel", "neoquest.learn" }

    before_each(function()
      vim.g.loaded_neoquest = nil
      vim.cmd("runtime plugin/neoquest.lua")
      words = vim.fn.getcompletion("NeoQuest ", "cmdline")

      -- Running every command must not open a real screen or wait for input.
      for _, name in ipairs(STUBBED) do
        package.loaded[name] = { open = function() end }
      end
      package.loaded["neoquest.progress"].reset = function() end
      package.loaded["neoquest.ui"].chapter_select = function() end
      package.loaded["neoquest.engine"].last_attempt = function() end
      saved_input = vim.ui.input
      vim.ui.input = function() end
    end)

    after_each(function()
      vim.ui.input = saved_input
      for _, name in ipairs(STUBBED) do package.loaded[name] = nil end
    end)

    it("offers only real commands", function()
      assert.is_true(#words > 0)
      for _, word in ipairs(words) do
        local msgs = H.stub_vim_notify()
        local ok, err = pcall(nq.command, word)
        H.restore_vim_notify()
        assert.is_true(ok, word .. ": " .. tostring(err))
        for _, m in ipairs(msgs) do
          assert.is_nil(m.msg:match("unknown command"), word .. ": " .. m.msg)
          assert.is_nil(m.msg:match("coming in"), word .. ": " .. m.msg)
        end
      end
    end)

    it("does not offer leaderboard or login, which are unknown commands", function()
      for _, word in ipairs({ "leaderboard", "login" }) do
        assert.is_false(vim.tbl_contains(words, word), word)
        local msgs = H.stub_vim_notify()
        nq.command(word)
        H.restore_vim_notify()
        assert.equals(1, #msgs)
        assert.truthy(msgs[1].msg:match("unknown command '" .. word .. "'"))
      end
    end)
  end)
end)
