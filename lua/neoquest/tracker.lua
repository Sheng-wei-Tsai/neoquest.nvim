-- tracker.lua — Keystroke recording, efficiency engine, and anti-pattern detection.
--
-- Design constraints (from feature-02 spec):
--   • vim.on_key callback must be <1ms — only appends to an in-memory array.
--   • All heavy analysis (pattern detection, scoring) runs in finalize(),
--     called once after the mission ends.
--   • Key log is never written to disk directly; engine passes finalize()
--     results to progress.record_attempt().

local M = {}
local uv = vim.uv or vim.loop

-- ---------------------------------------------------------------------------
-- Internal state (reset on every M.start())
-- ---------------------------------------------------------------------------

local _log       = {}    -- { key, mode, ts_ms, seq } records
local _running   = false
local _ns        = nil   -- vim.on_key namespace handle
local _start_ms  = nil   -- hrtime at mission start (ms)
local _mission_id = nil

-- ---------------------------------------------------------------------------
-- Arrow-key byte sequences (terminal escape codes Neovim passes to on_key)
-- ---------------------------------------------------------------------------

local ARROW_KEYS = {
  ["\27[A"] = "Up",
  ["\27[B"] = "Down",
  ["\27[C"] = "Right",
  ["\27[D"] = "Left",
  -- Some terminals / Neovim internals use these representations too:
  ["\27OA"] = "Up",
  ["\27OB"] = "Down",
  ["\27OC"] = "Right",
  ["\27OD"] = "Left",
}

-- Human-readable key name for single bytes (used in frequency map)
local function key_name(key)
  if ARROW_KEYS[key] then return "<" .. ARROW_KEYS[key] .. ">" end
  if key == "\27"  then return "<Esc>" end
  if key == "\r"   then return "<CR>"  end
  if key == "\t"   then return "<Tab>" end
  if key == "\8" or key == "\127" then return "<BS>" end
  -- Control characters: byte < 0x20
  if #key == 1 then
    local b = key:byte(1)
    if b < 0x20 then
      return "<C-" .. string.char(b + 0x40) .. ">"
    end
  end
  return key
end

-- ---------------------------------------------------------------------------
-- on_key callback — kept minimal for performance
-- ---------------------------------------------------------------------------

local function on_key_cb(key, typed)
  if not _running then return end
  local kname = key_name(key)
  local mode  = vim.fn.mode()
  local entry = {
    key  = kname,
    raw  = key,
    mode = mode,
    ts   = math.floor(uv.hrtime() / 1e6),  -- ms since epoch
    seq  = #_log + 1,
  }
  _log[#_log + 1] = entry
  -- Feed into combo detector (non-blocking; combo resets itself on break keys)
  pcall(function()
    require("neoquest.combo").on_key(kname, mode)
  end)
end

-- ---------------------------------------------------------------------------
-- Public: start / stop
-- ---------------------------------------------------------------------------

function M.start(bufnr, mission_id)
  M.stop()
  _log        = {}
  _running    = true
  _start_ms   = math.floor(uv.hrtime() / 1e6)
  _mission_id = mission_id
  -- Attach to the specific buffer's namespace so we can detach cleanly
  _ns = vim.on_key(on_key_cb, bufnr)
end

function M.stop()
  _running = false
  if _ns ~= nil then
    -- vim.on_key(nil, ns) detaches. Wrap in pcall in case ns is stale.
    pcall(vim.on_key, nil, _ns)
    _ns = nil
  end
end

-- Raw keystroke count (used by validator during active mission).
function M.keystrokes()
  return #_log
end

-- ---------------------------------------------------------------------------
-- Anti-pattern detection (runs in finalize, never during play)
-- ---------------------------------------------------------------------------

-- Helper: count occurrences of a key in the log, optionally filtered by mode.
local function count_key(log, key_str, mode_filter)
  local n = 0
  for _, e in ipairs(log) do
    if e.key == key_str then
      if not mode_filter or e.mode == mode_filter then
        n = n + 1
      end
    end
  end
  return n
end

-- Pattern: arrow_keys — arrow presses in normal mode (hjkl should be used)
local function detect_arrow_keys(log)
  local count = 0
  for _, e in ipairs(log) do
    if e.mode == "n" and (
      e.key == "<Up>"   or e.key == "<Down>" or
      e.key == "<Left>" or e.key == "<Right>"
    ) then
      count = count + 1
    end
  end
  return count
end

-- Pattern: insert_move — arrow keys used while in insert mode
local function detect_insert_move(log)
  local count = 0
  for _, e in ipairs(log) do
    if e.mode == "i" and (
      e.key == "<Up>"   or e.key == "<Down>" or
      e.key == "<Left>" or e.key == "<Right>"
    ) then
      count = count + 1
    end
  end
  return count
end

-- Pattern: missed_dot — same sequence of keys repeated 2+ times without `.`
-- Heuristic: look for runs of identical single-key edits in normal mode
-- without an intervening `.` between them.
local function detect_missed_dot(log)
  -- Collect normal-mode edit keys (changes that could be repeated with `.`)
  local edit_keys = { ["x"] = true, ["s"] = true, ["r"] = true,
                      ["cc"] = true, ["dd"] = true, ["C"] = true, ["D"] = true }
  local misses = 0
  local last_edit = nil
  local same_count = 0
  local dot_since_last = false

  for _, e in ipairs(log) do
    if e.mode == "n" then
      if e.key == "." then
        dot_since_last = true
        last_edit = nil
        same_count = 0
      elseif edit_keys[e.key] then
        if e.key == last_edit and not dot_since_last then
          same_count = same_count + 1
          if same_count == 2 then
            -- Repeated the same edit without `.` — missed opportunity
            misses = misses + 1
          end
        else
          last_edit = e.key
          same_count = 1
          dot_since_last = false
        end
      end
    end
  end
  return misses
end

-- Pattern: missed_ci_quote — consecutive `x` or `dl` to delete chars inside
-- quotes rather than using `ci"` or `ci'`.
-- Heuristic: ≥3 consecutive `x` presses in normal mode.
local function detect_missed_ci_quote(log)
  local misses = 0
  local run = 0
  for _, e in ipairs(log) do
    if e.mode == "n" and e.key == "x" then
      run = run + 1
      if run == 3 then
        misses = misses + 1
      end
    else
      run = 0
    end
  end
  return misses
end

-- Pattern: missed_daw — multiple `x` to delete a word instead of `dw`/`daw`.
-- Heuristic: run of ≥4 consecutive `x` without a word-motion between them.
local function detect_missed_daw(log)
  local misses = 0
  local run = 0
  for _, e in ipairs(log) do
    if e.mode == "n" and e.key == "x" then
      run = run + 1
      if run == 4 then
        misses = misses + 1
      end
    elseif e.mode == "n" and (e.key == "w" or e.key == "b" or e.key == "e") then
      run = 0
    else
      run = 0
    end
  end
  return misses
end

-- Pattern: escape_spam — <Esc> while already in normal mode.
local function detect_escape_spam(log)
  local count = 0
  for _, e in ipairs(log) do
    if e.key == "<Esc>" and e.mode == "n" then
      count = count + 1
    end
  end
  return count
end

-- Pattern: undo_redo — more than 3 undo (`u`) presses in one attempt.
local function detect_undo_redo(log)
  return math.max(0, count_key(log, "u", "n") - 3)
end

-- Pattern: dd_then_p — `dd` immediately followed by `p` (should use `yy` if
-- intent was to duplicate rather than move). Detect `d` then `d` then `p`
-- within 3 keypresses.
local function detect_dd_then_p(log)
  local count = 0
  local i = 1
  while i <= #log - 2 do
    if log[i].mode == "n"     and log[i].key == "d" and
       log[i+1].mode == "n"   and log[i+1].key == "d" and
       log[i+2].mode == "n"   and log[i+2].key == "p" then
      count = count + 1
      i = i + 3
    else
      i = i + 1
    end
  end
  return count
end

-- Run all detectors and return a table of { id → count } (zero counts omitted).
local function run_detectors(log)
  local results = {}
  local function add(id, n)
    if n > 0 then results[id] = n end
  end
  add("arrow_keys",       detect_arrow_keys(log))
  add("insert_move",      detect_insert_move(log))
  add("missed_dot",       detect_missed_dot(log))
  add("missed_ci_quote",  detect_missed_ci_quote(log))
  add("missed_daw",       detect_missed_daw(log))
  add("escape_spam",      detect_escape_spam(log))
  add("undo_redo",        detect_undo_redo(log))
  add("dd_then_p",        detect_dd_then_p(log))
  return results
end

-- ---------------------------------------------------------------------------
-- Key frequency map (for heatmap in stats screen)
-- ---------------------------------------------------------------------------

local function build_key_frequency(log)
  local freq = {}
  for _, e in ipairs(log) do
    freq[e.key] = (freq[e.key] or 0) + 1
  end
  return freq
end

-- ---------------------------------------------------------------------------
-- Metrics
-- ---------------------------------------------------------------------------

-- VPM: vim presses per minute over the mission duration.
local function compute_vpm(keystrokes, elapsed_ms)
  if elapsed_ms <= 0 then return 0 end
  return math.floor(keystrokes / (elapsed_ms / 60000))
end

-- Keys per second
local function compute_kps(keystrokes, elapsed_ms)
  if elapsed_ms <= 0 then return 0 end
  return string.format("%.2f", keystrokes / (elapsed_ms / 1000))
end

-- ---------------------------------------------------------------------------
-- finalize() — called once by engine after validator confirms success/skip
-- ---------------------------------------------------------------------------

-- Returns a structured table that engine passes to progress.record_attempt().
-- par_keystrokes: from mission definition (0 if none).
function M.finalize(par_keystrokes)
  M.stop()

  local end_ms     = math.floor(uv.hrtime() / 1e6)
  local elapsed_ms = _start_ms and (end_ms - _start_ms) or 0
  local keystrokes = #_log
  local par        = par_keystrokes or 0

  -- Efficiency: par/actual*100, capped at 100
  local eff = 0
  if par > 0 and keystrokes > 0 then
    eff = math.min(100, math.floor(par / keystrokes * 100))
  end

  local anti_patterns = run_detectors(_log)
  local key_freq      = build_key_frequency(_log)
  local vpm           = compute_vpm(keystrokes, elapsed_ms)
  local kps           = compute_kps(keystrokes, elapsed_ms)

  return {
    keystrokes    = keystrokes,
    elapsed_ms    = elapsed_ms,
    efficiency    = eff,
    beat_par      = par > 0 and keystrokes <= par,
    vpm           = vpm,
    keys_per_second = kps,
    anti_patterns = anti_patterns,
    key_frequency = key_freq,
  }
end

-- ---------------------------------------------------------------------------
-- Accessors (used by engine during active play for HUD updates)
-- ---------------------------------------------------------------------------

function M.get_key_frequency()
  return build_key_frequency(_log)
end

function M.get_anti_patterns()
  return run_detectors(_log)
end

return M
