-- tests/neoquest/ai_spec.lua
-- TDD tests for ai.lua (prompt building and response parsing).
-- HTTP calls are mocked — no real network required.
-- Run: make test FILE=ai

local H = require("tests.helpers")

describe("ai", function()
  local ai

  before_each(function()
    package.loaded["neoquest.ai"] = nil
    ai = require("neoquest.ai")
  end)

  -- -------------------------------------------------------------------------
  -- _build_prompt()
  -- -------------------------------------------------------------------------
  describe("_build_prompt", function()
    it("includes the mission title", function()
      local mission = H.make_mission({ title = "The Refactor" })
      local attempt = H.make_attempt({ keystrokes = 12, efficiency = 66 })
      local prompt  = ai._build_prompt(mission, attempt)
      assert.truthy(prompt:match("The Refactor"))
    end)

    it("includes goal_description", function()
      local mission = H.make_mission({ goal_description = "Delete the debug line" })
      local attempt = H.make_attempt()
      local prompt  = ai._build_prompt(mission, attempt)
      assert.truthy(prompt:match("Delete the debug line"))
    end)

    it("includes par and actual keystrokes", function()
      local mission = H.make_mission({ par_keystrokes = 8 })
      local attempt = H.make_attempt({ keystrokes = 15, efficiency = 53 })
      local prompt  = ai._build_prompt(mission, attempt)
      assert.truthy(prompt:match("8"))   -- par
      assert.truthy(prompt:match("15"))  -- actual
    end)

    it("includes anti-patterns when non-zero", function()
      local mission = H.make_mission()
      local attempt = H.make_attempt({
        anti_patterns = { arrow_keys = 4, missed_dot = 2,
                          insert_move = 0, escape_spam = 0,
                          undo_redo = 0, dd_then_p = 0,
                          missed_ci_quote = 0, missed_daw = 0 },
      })
      local prompt = ai._build_prompt(mission, attempt)
      assert.truthy(prompt:match("arrow_keys") or prompt:match("arrow"))
    end)

    it("returns a non-empty string", function()
      local prompt = ai._build_prompt(H.make_mission(), H.make_attempt())
      assert.is_string(prompt)
      assert.is_true(#prompt > 50)
    end)
  end)

  -- -------------------------------------------------------------------------
  -- _parse_response()
  -- -------------------------------------------------------------------------
  describe("_parse_response", function()
    it("returns the response field from Ollama JSON", function()
      local body = '{"model":"llama3","response":"Good use of ciw.","done":true}'
      assert.equals("Good use of ciw.", ai._parse_response(body))
    end)

    it("returns the content from OpenAI-style JSON", function()
      local body = '{"choices":[{"message":{"content":"Use dot repeat here."}}]}'
      assert.equals("Use dot repeat here.", ai._parse_response(body))
    end)

    it("returns the raw body when JSON cannot be parsed", function()
      local body = "plain text response from server"
      local result = ai._parse_response(body)
      assert.is_string(result)
      assert.is_true(#result > 0)
    end)

    it("returns an error string for empty/nil body", function()
      assert.is_string(ai._parse_response(""))
      assert.is_string(ai._parse_response(nil))
    end)
  end)

  -- -------------------------------------------------------------------------
  -- _build_curl_cmd()
  -- -------------------------------------------------------------------------
  describe("_build_curl_cmd", function()
    it("contains the endpoint URL", function()
      local cfg = { endpoint = "http://localhost:11434/api/generate",
                    model = "llama3", api_key = nil, timeout = 10 }
      local cmd = ai._build_curl_cmd("hello world", cfg)
      assert.truthy(cmd:match("localhost:11434"))
    end)

    it("includes Authorization header when api_key is set", function()
      local cfg = { endpoint = "http://api.example.com/v1/chat",
                    model = "gpt-4", api_key = "sk-abc123", timeout = 10 }
      local cmd = ai._build_curl_cmd("prompt", cfg)
      assert.truthy(cmd:match("Authorization") or cmd:match("Bearer"))
    end)

    it("omits Authorization header when api_key is nil", function()
      local cfg = { endpoint = "http://localhost:11434/api/generate",
                    model = "llama3", api_key = nil, timeout = 5 }
      local cmd = ai._build_curl_cmd("prompt", cfg)
      assert.falsy(cmd:match("Authorization"))
    end)

    it("shell-escapes single quotes in endpoint and api_key", function()
      local cfg = { endpoint = "http://api.example.com/v1/chat?a='x'",
                    model = "llama3", api_key = "sk-quo'te", timeout = 5 }
      local cmd = ai._build_curl_cmd("prompt", cfg)
      assert.truthy(cmd:find("'\\''", 1, true))
      assert.falsy(cmd:find("Bearer sk-quo'te'", 1, true))
    end)
  end)
end)
