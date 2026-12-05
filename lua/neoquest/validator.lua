-- validator.lua — Mission goal checking for NeoQuest.
--
-- Two check strategies (tried in order):
--   1. mission.validate(bufnr)     — custom Lua function, full flexibility
--   2. mission.goal_buffer         — exact line-by-line diff against goal state
--
-- Autocommands (TextChanged, TextChangedI, BufWritePost) trigger M.check()
-- while a mission is active. On success, the on_success callback fires once.
-- On failure the on_fail callback is available but not automatically called
-- (the player keeps trying until they succeed or explicitly skip).

local M = {}

-- Active autocommand group (cleared on disarm).
local _augroup  = nil
local _mission  = nil
local _bufnr    = nil
local _on_success = nil
local _on_fail    = nil
local _fired      = false  -- prevents double-firing on_success

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Normalize a list of lines: strip trailing whitespace from each line,
-- drop trailing blank lines from the buffer as a whole.
local function normalize(lines)
  local result = {}
  for _, l in ipairs(lines) do
    table.insert(result, (l:gsub("%s+$", "")))
  end
  -- Drop trailing blank lines
  while #result > 0 and result[#result] == "" do
    table.remove(result)
  end
  return result
end

-- Parse the goal_buffer string into a normalized line list.
local function parse_goal(goal_str)
  local lines = vim.split(goal_str, "\n", { plain = true })
  -- Strip the leading blank line that heredoc-style strings often produce
  if #lines > 0 and lines[1] == "" then
    table.remove(lines, 1)
  end
  return normalize(lines)
end

-- Read and normalize the current buffer contents.
local function buf_lines(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  return normalize(lines)
end

-- ---------------------------------------------------------------------------
-- Core check
-- ---------------------------------------------------------------------------

function M.check()
  if _fired or not _mission or not _bufnr then return end
  if not vim.api.nvim_buf_is_valid(_bufnr) then return end

  local passed = false

  -- Strategy 1: custom validate function
  if type(_mission.validate) == "function" then
    local ok, result = pcall(_mission.validate, _bufnr)
    if ok then
      passed = result == true
    else
      -- If the validate function errors, treat as not-yet-passing (not a fail)
      vim.notify("NeoQuest [validator]: " .. tostring(result), vim.log.levels.DEBUG)
    end

  -- Strategy 2: exact buffer match against goal_buffer
  elseif _mission.goal_buffer then
    local goal    = parse_goal(_mission.goal_buffer)
    local current = buf_lines(_bufnr)
    if #goal == #current then
      passed = true
      for i = 1, #goal do
        if goal[i] ~= current[i] then
          passed = false
          break
        end
      end
    end
  end

  if passed then
    _fired = true
    -- Read keystrokes from tracker
    local keystrokes = require("neoquest.tracker").keystrokes()
    if _on_success then
      _on_success(keystrokes)
    end
  end
end

-- ---------------------------------------------------------------------------
-- Public API
-- ---------------------------------------------------------------------------

-- Arm the validator for a mission.
-- on_success(keystrokes)  called once when goal is reached.
-- on_fail(reason)         available for external callers; not auto-triggered.
function M.arm(bufnr, mission, on_success, on_fail)
  M.disarm()  -- clean up any previous session

  _bufnr      = bufnr
  _mission    = mission
  _on_success = on_success
  _on_fail    = on_fail
  _fired      = false

  _augroup = vim.api.nvim_create_augroup("NeoQuestValidator", { clear = true })

  -- Check after every text change (normal and insert mode)
  vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
    group  = _augroup,
    buffer = bufnr,
    callback = function()
      -- Defer by one tick so the buffer has settled
      vim.schedule(M.check)
    end,
  })

  -- BufWritePost: buffer was saved. Set flag for write-required missions.
  vim.api.nvim_create_autocmd("BufWritePost", {
    group  = _augroup,
    buffer = bufnr,
    callback = function()
      vim.b[bufnr]._nq_written = true
      vim.schedule(M.check)
    end,
  })

  -- CursorMoved: check position-based goals (e.g. "navigate to line 42").
  vim.api.nvim_create_autocmd("CursorMoved", {
    group  = _augroup,
    buffer = bufnr,
    callback = function()
      vim.schedule(M.check)
    end,
  })

  -- CmdlineLeave: capture the last Ex command typed by the player.
  -- Only fires for ":" command-line type, not / or ? searches.
  vim.api.nvim_create_autocmd("CmdlineLeave", {
    group    = _augroup,
    pattern  = ":",
    callback = function()
      -- getcmdline() is still valid right at CmdlineLeave
      local cmd = vim.fn.getcmdline()
      if cmd and cmd ~= "" and _bufnr and vim.api.nvim_buf_is_valid(_bufnr) then
        vim.b[_bufnr]._nq_cmd = cmd
      end
      vim.schedule(M.check)
    end,
  })

  -- QuitPre: player attempted to close the buffer (:q, :q!, :wq, :x, ZZ, ZQ).
  -- Set a flag so validate() functions for quit-based missions can detect it.
  vim.api.nvim_create_autocmd("QuitPre", {
    group  = _augroup,
    buffer = bufnr,
    callback = function()
      if _bufnr and vim.api.nvim_buf_is_valid(_bufnr) then
        vim.b[_bufnr]._nq_quit = true
      end
      -- Fire synchronously — QuitPre is about to close the window
      M.check()
    end,
  })

  -- Run an immediate check in case the buffer already matches
  -- (unlikely but handles edge cases in test/replay scenarios)
  vim.schedule(M.check)
end

-- Disarm: remove autocommands and clear state.
function M.disarm()
  if _augroup then
    pcall(vim.api.nvim_del_augroup_by_id, _augroup)
    _augroup = nil
  end
  _mission    = nil
  _bufnr      = nil
  _on_success = nil
  _on_fail    = nil
  _fired      = false
end

-- Manually trigger a fail with a reason string.
-- Used by engine when time limits or explicit skip are hit.
function M.fail(reason)
  if _on_fail then
    _on_fail(reason)
  end
end

-- Expose current goal lines for external use (e.g. debug commands).
function M.goal_lines()
  if not _mission then return {} end
  if _mission.goal_buffer then
    return parse_goal(_mission.goal_buffer)
  end
  return {}
end

-- Expose current buffer lines (normalized) for diffing in tests.
function M.current_lines()
  if not _bufnr or not vim.api.nvim_buf_is_valid(_bufnr) then return {} end
  return buf_lines(_bufnr)
end

return M
