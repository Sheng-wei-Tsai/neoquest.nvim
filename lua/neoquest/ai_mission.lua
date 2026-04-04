-- ai_mission.lua — AI-powered custom mission generator for NeoQuest.
--
-- Player describes a mission in plain English via :NeoQuest create.
-- An LLM generates a complete mission table (buffers, hints, par, etc.).
-- Generated missions are saved to ~/.local/share/nvim/neoquest/custom_missions.json
-- and immediately playable.
--
-- Public API:
--   ai_mission.generate(description, callback)  → async; callback(mission, err)
--   ai_mission.validate(mission)                → list of error strings
--   ai_mission.save(mission)                    → appends to custom_missions.json
--   ai_mission.load_custom()                    → array of custom missions
--   ai_mission.assign_id(existing)              → next "custom.N" id string
--   ai_mission._build_prompt(description)       → string (exposed for tests)
--   ai_mission._parse_ai_response(body)         → mission, err

local M = {}

local DATA_DIR         = vim.fn.stdpath("data") .. "/neoquest"
local CUSTOM_FILE      = DATA_DIR .. "/custom_missions.json"

local ALLOWED_FILETYPES = {
  lua = true, python = true, go = true,
  typescript = true, javascript = true, text = true,
}

-- ---------------------------------------------------------------------------
-- validate(mission) → list of error strings (empty = ok)
-- ---------------------------------------------------------------------------
function M.validate(mission)
  local errs = {}
  local function require_field(field, label)
    if not mission[field] or mission[field] == "" then
      table.insert(errs, "Missing field: " .. (label or field))
    end
  end

  require_field("title",           "title")
  require_field("scenario",        "scenario")
  require_field("goal_description","goal_description")
  require_field("initial_buffer",  "initial_buffer")
  require_field("goal_buffer",     "goal_buffer")
  require_field("new_skill",       "new_skill")

  -- Buffers must differ
  if mission.initial_buffer and mission.goal_buffer
    and mission.initial_buffer == mission.goal_buffer then
    table.insert(errs, "initial_buffer and goal_buffer must be different")
  end

  -- par_keystrokes range
  local par = mission.par_keystrokes
  if not par or type(par) ~= "number" or par < 1 or par > 200 then
    table.insert(errs, "par_keystrokes must be an integer between 1 and 200")
  end

  -- hints: must have exactly 3
  local hints = mission.hints
  if type(hints) ~= "table" or #hints < 3 then
    table.insert(errs, "hints must be an array of at least 3 strings")
  end

  -- filetype
  if not ALLOWED_FILETYPES[mission.filetype] then
    table.insert(errs, "filetype must be one of: lua, python, go, typescript, javascript, text")
  end

  return errs
end

-- ---------------------------------------------------------------------------
-- assign_id(existing) → "custom.N" string
-- ---------------------------------------------------------------------------
-- existing: array of already-saved custom missions (may be empty)
function M.assign_id(existing)
  local max_n = 0
  for _, m in ipairs(existing or {}) do
    local n = tonumber((m.id or ""):match("^custom%.(%d+)$"))
    if n and n > max_n then max_n = n end
  end
  return "custom." .. (max_n + 1)
end

-- ---------------------------------------------------------------------------
-- _build_prompt(description) → string
-- ---------------------------------------------------------------------------
function M._build_prompt(description)
  return table.concat({
    'You are generating a Neovim learning mission for NeoQuest.',
    'Player description: "' .. (description or "") .. '"',
    '',
    'Return a JSON object with EXACTLY these keys:',
    '  title           — short mission title (string)',
    '  scenario        — 2-3 sentence setup paragraph (string)',
    '  goal_description — one sentence goal (string)',
    '  filetype        — one of: lua, python, go, typescript, javascript, text',
    '  initial_buffer  — starting file content (string, use \\n for newlines)',
    '  goal_buffer     — target file content after correct edits (string)',
    '  par_keystrokes  — estimated optimal keystroke count (integer 1-100)',
    '  hints           — array of exactly 3 strings, progressive hints from vague to specific',
    '  new_skill       — the primary Neovim skill being practiced (string)',
    '',
    'Rules:',
    '  - initial_buffer and goal_buffer MUST be different',
    '  - goal_buffer must be reachable from initial_buffer with a small number of Neovim edits',
    '  - hints[3] should give a near-complete solution using Neovim keystrokes',
    '  - Return ONLY the JSON object. No markdown fences, no explanation.',
  }, '\n')
end

-- ---------------------------------------------------------------------------
-- _parse_ai_response(body) → mission_table, err_string
-- ---------------------------------------------------------------------------
function M._parse_ai_response(body)
  if not body or body == "" then
    return nil, "Empty response from AI backend"
  end

  -- Strip markdown code fences if the model wrapped the JSON
  local cleaned = body:gsub("^```%a*%s*", ""):gsub("```%s*$", ""):gsub("^%s+", ""):gsub("%s+$", "")

  -- Ollama wraps the JSON string inside a "response" field — unwrap it
  local ok1, outer = pcall(vim.fn.json_decode, cleaned)
  if ok1 and type(outer) == "table" and type(outer.response) == "string" then
    cleaned = outer.response
  elseif ok1 and type(outer) == "table" and outer.choices then
    -- OpenAI style
    local content = outer.choices[1] and outer.choices[1].message
                    and outer.choices[1].message.content
    if content then cleaned = content end
  end

  local ok, decoded = pcall(vim.fn.json_decode, cleaned)
  if not ok or type(decoded) ~= "table" then
    return nil, "Could not parse AI response as JSON: " .. tostring(cleaned):sub(1, 120)
  end

  -- Coerce par_keystrokes to number
  if type(decoded.par_keystrokes) == "string" then
    decoded.par_keystrokes = tonumber(decoded.par_keystrokes)
  end

  return decoded, nil
end

-- ---------------------------------------------------------------------------
-- load_custom() → array of mission tables
-- ---------------------------------------------------------------------------
function M.load_custom()
  if vim.fn.filereadable(CUSTOM_FILE) == 0 then return {} end
  local lines = vim.fn.readfile(CUSTOM_FILE)
  if #lines == 0 then return {} end
  local ok, data = pcall(vim.fn.json_decode, table.concat(lines, "\n"))
  return (ok and type(data) == "table") and data or {}
end

-- ---------------------------------------------------------------------------
-- save(mission) → bool
-- ---------------------------------------------------------------------------
-- Appends the mission to custom_missions.json.
function M.save(mission)
  vim.fn.mkdir(DATA_DIR, "p")
  local existing = M.load_custom()
  if not mission.id then
    mission.id = M.assign_id(existing)
  end
  table.insert(existing, mission)
  local ok, encoded = pcall(vim.fn.json_encode, existing)
  if not ok then
    vim.notify("NeoQuest: failed to encode custom mission.", vim.log.levels.ERROR)
    return false
  end
  vim.fn.writefile({ encoded }, CUSTOM_FILE)
  return true
end

-- ---------------------------------------------------------------------------
-- generate(description, callback)  → async
-- ---------------------------------------------------------------------------
-- callback(mission_table, err_string)
-- On success: mission_table is populated, err_string is nil.
-- On failure: mission_table is nil, err_string describes the problem.
function M.generate(description, callback)
  if vim.fn.executable("curl") == 0 then
    callback(nil, "AI mission generation requires curl in PATH.")
    return
  end

  local ai  = require("neoquest.ai")
  local prompt = M._build_prompt(description)

  -- Re-use ai._build_curl_cmd for consistency (same endpoint/auth config)
  local cmd = ai._build_curl_cmd(prompt)
  local out  = {}

  vim.fn.jobstart(cmd, {
    stdout_buffered = true,
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do
        if line ~= "" then table.insert(out, line) end
      end
    end,
    on_exit = function(_, code)
      vim.schedule(function()
        if code ~= 0 or #out == 0 then
          callback(nil, "AI backend unreachable. Check :NeoQuest coach config.")
          return
        end
        local mission, err = M._parse_ai_response(table.concat(out, "\n"))
        if err then callback(nil, err); return end

        local errs = M.validate(mission)
        if #errs > 0 then
          callback(nil, "Generated mission has validation errors:\n" .. table.concat(errs, "\n"))
          return
        end

        callback(mission, nil)
      end)
    end,
  })
end

return M
