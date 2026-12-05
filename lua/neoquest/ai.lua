-- ai.lua — AI post-mission coaching for NeoQuest.
--
-- Calls a local (Ollama) or remote (OpenAI-compatible) LLM endpoint via curl.
-- All network I/O is async (vim.loop / vim.fn.jobstart).
--
-- Configuration (set via require("neoquest").setup({ ai = {...} })):
--   endpoint  — full URL, default "http://localhost:11434/api/generate" (Ollama)
--   model     — model name, default "llama3"
--   api_key   — optional Bearer token (nil = no auth header)
--   timeout   — seconds before curl gives up, default 10
--
-- Public API:
--   ai.coach(mission, result, callback)  → async; callback(text) when done
--   ai.available(cfg)                    → bool (synchronous ping)
--   ai._build_prompt(mission, result)    → string  (exposed for tests)
--   ai._parse_response(body)             → string  (exposed for tests)
--   ai._build_curl_cmd(prompt, cfg)      → string  (exposed for tests)

local M = {}

local DEFAULT_CFG = {
  endpoint = "http://localhost:11434/api/generate",
  model    = "llama3",
  api_key  = nil,
  timeout  = 10,
}

-- ---------------------------------------------------------------------------
-- _get_cfg() → merged config table
-- ---------------------------------------------------------------------------
local function get_cfg()
  local ok, nq = pcall(require, "neoquest")
  local user_ai = (ok and nq.config and nq.config.ai) or {}
  return vim.tbl_extend("force", DEFAULT_CFG, user_ai)
end

-- ---------------------------------------------------------------------------
-- _build_prompt(mission, result) → string
-- ---------------------------------------------------------------------------
function M._build_prompt(mission, result)
  -- Summarise key_frequency as top-5 keys
  local kf    = result.key_frequency or {}
  local pairs_list = {}
  for k, v in pairs(kf) do table.insert(pairs_list, { k = k, v = v }) end
  table.sort(pairs_list, function(a, b) return a.v > b.v end)
  local top_keys = {}
  for i = 1, math.min(5, #pairs_list) do
    table.insert(top_keys, pairs_list[i].k .. "×" .. pairs_list[i].v)
  end

  -- Summarise non-zero anti-patterns
  local ap_lines = {}
  for name, count in pairs(result.anti_patterns or {}) do
    if count > 0 then
      table.insert(ap_lines, name:gsub("_", " ") .. ": " .. count)
    end
  end

  return table.concat({
    'You are a Neovim expert coach. The player just completed a mission.',
    'Mission title: "' .. (mission.title or "") .. '"',
    'Goal: ' .. (mission.goal_description or ""),
    'Par keystrokes: ' .. (mission.par_keystrokes or 0),
    'Actual keystrokes: ' .. (result.keystrokes or 0),
    'Efficiency: ' .. (result.efficiency or 0) .. '%',
    #top_keys > 0
      and ('Most used keys: ' .. table.concat(top_keys, ', '))
      or  'Most used keys: (none recorded)',
    #ap_lines > 0
      and ('Anti-patterns detected: ' .. table.concat(ap_lines, '; '))
      or  'No anti-patterns detected.',
    '',
    'Give 2-3 sentences of specific, actionable coaching.',
    'Mention one concrete alternative keystroke sequence when relevant.',
    'Plain text only. No markdown.',
  }, '\n')
end

-- ---------------------------------------------------------------------------
-- _parse_response(body) → string
-- ---------------------------------------------------------------------------
-- Handles Ollama format: { "response": "..." }
-- and OpenAI format:     { "choices": [{ "message": { "content": "..." } }] }
function M._parse_response(body)
  if not body or body == "" then
    return "No response from AI backend."
  end

  local ok, decoded = pcall(vim.fn.json_decode, body)
  if not ok or type(decoded) ~= "table" then
    -- Return raw body (may be a plain-text stream or error)
    return (body:gsub("^%s+", ""):gsub("%s+$", ""))
  end

  -- Ollama style
  if type(decoded.response) == "string" then
    return decoded.response
  end

  -- OpenAI style
  if type(decoded.choices) == "table" then
    local first = decoded.choices[1]
    if first and first.message and type(first.message.content) == "string" then
      return first.message.content
    end
  end

  -- Fallback: stringify
  return body
end

-- ---------------------------------------------------------------------------
-- _build_curl_cmd(prompt, cfg) → shell command string
-- ---------------------------------------------------------------------------
function M._build_curl_cmd(prompt, cfg)
  cfg = cfg or get_cfg()

  -- Determine if this looks like an Ollama endpoint or OpenAI-compatible
  local is_ollama = cfg.endpoint:match("11434") or cfg.endpoint:match("ollama")

  local payload
  if is_ollama then
    -- Ollama /api/generate format
    payload = vim.fn.json_encode({
      model  = cfg.model,
      prompt = prompt,
      stream = false,
    })
  else
    -- OpenAI /v1/chat/completions format
    payload = vim.fn.json_encode({
      model    = cfg.model,
      messages = { { role = "user", content = prompt } },
      stream   = false,
    })
  end

  -- Escape payload, endpoint, and auth header for POSIX shell
  local function sh_escape(s)
    return tostring(s):gsub("'", "'\\''")
  end

  local escaped = sh_escape(payload)
  local safe_endpoint = sh_escape(cfg.endpoint)

  local auth_header = ""
  if cfg.api_key then
    auth_header = string.format("-H 'Authorization: Bearer %s' ", sh_escape(cfg.api_key))
  end

  return string.format(
    "curl -s --max-time %d -X POST '%s' "
      .. "-H 'Content-Type: application/json' %s"
      .. "-d '%s'",
    cfg.timeout or 10,
    safe_endpoint,
    auth_header,
    escaped
  )
end

-- ---------------------------------------------------------------------------
-- available(cfg) → bool  (synchronous, fast — just pings the host)
-- ---------------------------------------------------------------------------
function M.available(cfg)
  cfg = cfg or get_cfg()
  if vim.fn.executable("curl") == 0 then return false end
  -- Extract host:port from endpoint URL
  local host = cfg.endpoint:match("https?://([^/]+)")
  if not host then return false end
  local safe_endpoint = tostring(cfg.endpoint):gsub("'", "'\\''")
  local _ = vim.fn.system(string.format("curl -s --max-time 1 -o /dev/null '%s'", safe_endpoint))
  return vim.v.shell_error == 0
end

-- ---------------------------------------------------------------------------
-- coach(mission, result, callback)  → async
-- ---------------------------------------------------------------------------
-- callback(text) is called on the main thread when the response arrives.
-- If the AI backend is unavailable, callback is called with a fallback message.
function M.coach(mission, result, callback)
  if vim.fn.executable("curl") == 0 then
    callback("AI coaching requires curl. Install curl and configure an AI endpoint.")
    return
  end

  local cfg    = get_cfg()
  local prompt = M._build_prompt(mission, result)
  local cmd    = M._build_curl_cmd(prompt, cfg)

  local output_lines = {}

  vim.fn.jobstart(cmd, {
    stdout_buffered = true,
    on_stdout = function(_, data)
      for _, line in ipairs(data or {}) do
        if line ~= "" then table.insert(output_lines, line) end
      end
    end,
    on_exit = function(_, exit_code)
      vim.schedule(function()
        if exit_code ~= 0 or #output_lines == 0 then
          callback("AI backend unreachable. Check your endpoint configuration (:NeoQuest coach).")
          return
        end
        local body = table.concat(output_lines, "\n")
        callback(M._parse_response(body))
      end)
    end,
  })
end

return M
