-- tests/neoquest/ai_mission_spec.lua
-- TDD tests for ai_mission.lua
-- Run: make test FILE=ai_mission

describe("ai_mission", function()
  local aim

  before_each(function()
    package.loaded["neoquest.ai_mission"] = nil
    aim = require("neoquest.ai_mission")
  end)

  -- -------------------------------------------------------------------------
  -- validate()
  -- -------------------------------------------------------------------------
  describe("validate", function()
    local function good_mission()
      return {
        id              = "custom.1",
        title           = "Test mission",
        scenario        = "Do this thing.",
        goal_description = "Achieve the goal.",
        filetype        = "lua",
        initial_buffer  = "local x = 1",
        goal_buffer     = "local y = 1",
        par_keystrokes  = 5,
        hints           = { "h1", "h2", "h3" },
        new_skill       = "ciw",
      }
    end

    it("returns empty list for a valid mission", function()
      local errs = aim.validate(good_mission())
      assert.same({}, errs)
    end)

    it("errors when title is missing", function()
      local m = good_mission(); m.title = nil
      local errs = aim.validate(m)
      assert.is_true(#errs > 0)
    end)

    it("errors when initial_buffer is empty", function()
      local m = good_mission(); m.initial_buffer = ""
      assert.is_true(#aim.validate(m) > 0)
    end)

    it("errors when goal_buffer is empty", function()
      local m = good_mission(); m.goal_buffer = ""
      assert.is_true(#aim.validate(m) > 0)
    end)

    it("errors when initial_buffer equals goal_buffer", function()
      local m = good_mission()
      m.initial_buffer = "same content"
      m.goal_buffer    = "same content"
      assert.is_true(#aim.validate(m) > 0)
    end)

    it("errors when par_keystrokes is out of range", function()
      local m = good_mission()
      m.par_keystrokes = 0
      assert.is_true(#aim.validate(m) > 0)
      m.par_keystrokes = 300
      assert.is_true(#aim.validate(m) > 0)
    end)

    it("errors when hints has fewer than 3 entries", function()
      local m = good_mission(); m.hints = { "only one" }
      assert.is_true(#aim.validate(m) > 0)
    end)

    it("errors when filetype is not in the allowed list", function()
      local m = good_mission(); m.filetype = "cobol"
      assert.is_true(#aim.validate(m) > 0)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- _parse_ai_response()
  -- -------------------------------------------------------------------------
  describe("_parse_ai_response", function()
    it("parses valid JSON into a mission table", function()
      local json = vim.fn.json_encode({
        title           = "Rename It",
        scenario        = "Rename the function.",
        goal_description = "Function renamed.",
        filetype        = "python",
        initial_buffer  = "def old(): pass",
        goal_buffer     = "def new(): pass",
        par_keystrokes  = 12,
        hints           = { "use :%s", ":%s/old/new/g", "done" },
        new_skill       = ":%s",
      })
      local m, err = aim._parse_ai_response(json)
      assert.is_nil(err)
      assert.equals("Rename It", m.title)
      assert.equals("python",    m.filetype)
      assert.equals(12,          m.par_keystrokes)
    end)

    it("returns nil mission and error string on bad JSON", function()
      local m, err = aim._parse_ai_response("not json {{")
      assert.is_nil(m)
      assert.is_string(err)
    end)

    it("returns nil mission and error string for empty body", function()
      local m, err = aim._parse_ai_response("")
      assert.is_nil(m)
      assert.is_string(err)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- _build_prompt()
  -- -------------------------------------------------------------------------
  describe("_build_prompt", function()
    it("includes the player description", function()
      local prompt = aim._build_prompt("rename a Go struct and update its constructor")
      assert.truthy(prompt:match("Go struct"))
    end)

    it("specifies the required JSON keys", function()
      local prompt = aim._build_prompt("anything")
      assert.truthy(prompt:match("initial_buffer"))
      assert.truthy(prompt:match("goal_buffer"))
      assert.truthy(prompt:match("par_keystrokes"))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- assign_id()
  -- -------------------------------------------------------------------------
  describe("assign_id", function()
    it("assigns id with 'custom.' prefix", function()
      local existing = {}
      local id = aim.assign_id(existing)
      assert.truthy(id:match("^custom%."))
    end)

    it("assigns a unique id when some custom missions exist", function()
      local existing = {
        { id = "custom.1" },
        { id = "custom.2" },
      }
      local id = aim.assign_id(existing)
      assert.equals("custom.3", id)
    end)
  end)
end)
