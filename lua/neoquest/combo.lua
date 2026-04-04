-- combo.lua — In-mission combo counter for NeoQuest.
--
-- A combo increments each time the player uses an "advanced" Neovim technique
-- back-to-back. It resets on basic entry points: plain i/a/o/O in normal mode,
-- Escape from normal, arrow keys, or undo.
--
-- The combo count is in-memory only and is reset at the start of each mission.
--
-- Public API:
--   combo.on_key(key, mode)  — call from tracker.on_key_cb for every keystroke
--   combo.count()            — current combo level (0 = no combo)
--   combo.reset()            — zero the counter (called by engine on mission start)
--   combo.xp_bonus()         — XP bonus to award when mission completes with combo active

local M = {}

-- ---------------------------------------------------------------------------
-- Advanced keys that BUILD the combo when pressed in normal mode.
-- Each entry is either a literal key string or a Lua pattern (prefixed "p:").
-- ---------------------------------------------------------------------------

-- Single-key advanced techniques
local ADVANCE_KEYS = {
  ["."]  = true,   -- repeat last change
  ["*"]  = true,   -- search word under cursor
  ["#"]  = true,   -- search word under cursor (backward)
  ["%"]  = true,   -- jump to matching bracket
  ["n"]  = true,   -- next search match
  ["N"]  = true,   -- prev search match
  ["]c"] = true,   -- next hunk
  ["[c"] = true,   -- prev hunk
  ["]d"] = true,   -- next diagnostic
  ["[d"] = true,   -- prev diagnostic
  ["gd"] = true,   -- go to definition
  ["gr"] = true,   -- go to references
  ["K"]  = true,   -- hover docs
  ["@"]  = true,   -- macro replay prefix (counted on @)
  ["@@"] = true,   -- repeat last macro
}

-- Two-key operator sequences that signal a text-object combo.
-- We track the first char here; if the next char is one of the object starters
-- we count it as advanced. This is a lightweight approximation.
local OP_FIRST = { c = true, d = true, y = true }
local OBJ_SECOND = { i = true, a = true }

-- ---------------------------------------------------------------------------
-- State
-- ---------------------------------------------------------------------------

local _count        = 0
local _pending_op   = nil   -- first char of a potential ci/di/yi sequence
local _pending_reg  = false -- true after @, waiting for register name (not insert)

-- ---------------------------------------------------------------------------
-- Break triggers — reset combo when these occur in normal mode.
-- ---------------------------------------------------------------------------

local RESET_KEYS = {
  ["<Esc>"] = true,
  ["<Up>"]  = true,
  ["<Down>"]= true,
  ["<Left>"]= true,
  ["<Right>"]=true,
  ["u"]     = true,
}

-- Keys that enter insert mode from normal (combo break).
local INSERT_ENTER_NORMAL = { i = true, a = true, o = true, O = true, A = true, I = true }

-- ---------------------------------------------------------------------------
-- on_key(key, mode)
-- ---------------------------------------------------------------------------
-- Called by the tracker for every recorded keystroke.
-- key  — display name (same format as tracker.key_name())
-- mode — vim mode string from vim.fn.mode()

function M.on_key(key, mode)
  -- Only react to normal / operator-pending mode for combo logic
  if mode == "i" or mode == "c" or mode == "R" then
    -- In insert/command/replace: don't advance or reset combo
    _pending_op  = nil
    _pending_reg = false
    return
  end

  -- ── Check for break triggers ────────────────────────────────────────────
  if RESET_KEYS[key] then
    _count       = 0
    _pending_op  = nil
    _pending_reg = false
    return
  end

  -- ── Consume register name after @ (e.g. @a, @b) — not an insert entry ──
  if _pending_reg then
    _pending_reg = false
    return  -- combo was already counted on @; just consume the register char
  end

  -- ── Check for text-object sequences (ci", da{, etc.) ────────────────────
  -- Must run BEFORE INSERT_ENTER_NORMAL so that the "i" in "ci" isn't
  -- mistaken for entering insert mode while we're in operator-pending state.
  if _pending_op then
    if OBJ_SECOND[key] then
      -- e.g. c then i — text object operator sequence → advance combo
      _count      = _count + 1
      _pending_op = nil
      return
    else
      -- Not a recognized text-object second key; cancel and fall through
      _pending_op = nil
    end
  end

  -- Entering insert mode from normal = break (checked after operator-pending)
  if mode == "n" and INSERT_ENTER_NORMAL[key] then
    _count       = 0
    _pending_op  = nil
    _pending_reg = false
    return
  end

  -- ── Check for single-key advances ───────────────────────────────────────
  if ADVANCE_KEYS[key] then
    _count = _count + 1
    if key == "@" then _pending_reg = true end  -- next char is register name
    return
  end

  -- ── Check if this starts a potential text-object sequence ────────────────
  if mode == "n" and OP_FIRST[key] then
    _pending_op = key
    return
  end

  -- ── Any other normal-mode key = neutral (no advance, no reset) ───────────
end

-- ---------------------------------------------------------------------------
-- Public accessors
-- ---------------------------------------------------------------------------

function M.count()
  return _count
end

function M.reset()
  _count       = 0
  _pending_op  = nil
  _pending_reg = false
end

-- XP bonus awarded when mission completes while combo is active.
-- +10 XP per combo level, only when combo >= 2.
function M.xp_bonus()
  if _count < 2 then return 0 end
  return _count * 10
end

return M
