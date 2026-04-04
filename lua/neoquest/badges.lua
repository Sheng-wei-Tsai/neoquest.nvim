-- badges.lua — Badge checking and award system for NeoQuest.
--
-- Badge categories:
--   skill        — one per chapter (earned when chapter is complete)
--   performance  — earned via gameplay metrics
--   streak       — earned at streak milestones (3/7/14/30/100 days)
--
-- Public API:
--   M.check(state, mission_id, attempt)  → list of newly-earned badge IDs
--   M.award(state, badge_id)             → true if new (mutates state.badges)
--   M.all()                              → full badge definition table
--   M.get(badge_id)                      → single badge definition or nil

local M = {}

-- ---------------------------------------------------------------------------
-- Badge definitions
-- ---------------------------------------------------------------------------

-- Skill badges: one per chapter. Condition is always "complete the chapter."
local SKILL_BADGES = {
  { id = "survivor",     chapter = 1,  icon = "⚑", name = "Survivor",      desc = "Complete Chapter 01 — Survival Mode" },
  { id = "mover",        chapter = 2,  icon = "→", name = "Mover",         desc = "Complete Chapter 02 — Motion Mastery" },
  { id = "editor",       chapter = 3,  icon = "✎", name = "Editor",        desc = "Complete Chapter 03 — Editing Fundamentals" },
  { id = "surgeon",      chapter = 4,  icon = "✂", name = "Surgeon",       desc = "Complete Chapter 04 — Text Objects" },
  { id = "hunter",       chapter = 5,  icon = "⌖", name = "Hunter",        desc = "Complete Chapter 05 — Search & Replace" },
  { id = "archivist",    chapter = 6,  icon = "❑", name = "Archivist",     desc = "Complete Chapter 06 — Registers" },
  { id = "automator",    chapter = 7,  icon = "⟳", name = "Automator",     desc = "Complete Chapter 07 — Macros" },
  { id = "architect",    chapter = 8,  icon = "▦", name = "Architect",     desc = "Complete Chapter 08 — Windows & Buffers" },
  { id = "plugged_in",   chapter = 9,  icon = "⚡", name = "Plugged In",    desc = "Complete Chapter 09 — Your Plugins" },
  { id = "diagnostician",chapter = 10, icon = "⊕", name = "Diagnostician", desc = "Complete Chapter 10 — LSP Workflows" },
  { id = "committer",    chapter = 11, icon = "⎇", name = "Committer",     desc = "Complete Chapter 11 — Git Integration" },
  { id = "vimmaster",    chapter = 12, icon = "★", name = "Vimmaster",     desc = "Complete Chapter 12 — Master Missions" },
}

-- Performance badges: earned via mission attempt metrics.
local PERF_BADGES = {
  {
    id   = "first_blood",
    icon = "✓",
    name = "First Blood",
    desc = "Complete your first mission",
  },
  {
    id   = "speed_demon",
    icon = "⚡",
    name = "Speed Demon",
    desc = "Beat par on 10 missions",
  },
  {
    id   = "perfectionist",
    icon = "◈",
    name = "Perfectionist",
    desc = "Complete 5 missions at 100% efficiency",
  },
  {
    id   = "no_hints",
    icon = "◉",
    name = "No Hints",
    desc = "Complete an entire chapter without using any hints",
  },
  {
    id   = "the_repeater",
    icon = "⟳",
    name = "The Repeater",
    desc = "Beat par using the dot operator on 3 missions",
  },
  {
    id   = "macro_god",
    icon = "⊞",
    name = "Macro God",
    desc = "Complete a macro mission in under 5 keystrokes",
  },
}

-- Streak milestone badges.
local STREAK_BADGES = {
  { id = "consistent",    streak = 3,   icon = "◦", name = "Consistent",   desc = "Maintain a 3-day streak",   xp = 30 },
  { id = "week_warrior",  streak = 7,   icon = "◦", name = "Week Warrior", desc = "Maintain a 7-day streak",   xp = 100 },
  { id = "fortnight",     streak = 14,  icon = "◦", name = "Fortnight",    desc = "Maintain a 14-day streak",  xp = 250 },
  { id = "monthly",       streak = 30,  icon = "◦", name = "Monthly",      desc = "Maintain a 30-day streak",  xp = 500 },
  { id = "centurion",     streak = 100, icon = "★", name = "Centurion",    desc = "Maintain a 100-day streak", xp = 2000 },
}

-- ---------------------------------------------------------------------------
-- Build lookup tables
-- ---------------------------------------------------------------------------

local _all_by_id = {}
local _skill_by_chapter = {}

for _, b in ipairs(SKILL_BADGES) do
  _all_by_id[b.id] = b
  _skill_by_chapter[b.chapter] = b
end
for _, b in ipairs(PERF_BADGES) do
  _all_by_id[b.id] = b
end
for _, b in ipairs(STREAK_BADGES) do
  _all_by_id[b.id] = b
end

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- True when the player already holds this badge.
local function has(state, badge_id)
  local badges = (state.player and state.player.badges) or {}
  for _, id in ipairs(badges) do
    if id == badge_id then return true end
  end
  return false
end

-- Return number of missions with beat_par == true across all chapters.
local function count_par_beats(state)
  local n = 0
  local missions = state.missions or {}
  for _, m in pairs(missions) do
    if m.best_beat_par then n = n + 1 end
  end
  return n
end

-- Return number of missions completed with efficiency == 100.
local function count_perfect(state)
  local n = 0
  local missions = state.missions or {}
  for _, m in pairs(missions) do
    if (m.best_efficiency or 0) >= 100 then n = n + 1 end
  end
  return n
end

-- True when the given chapter has all missions completed.
local function chapter_complete(state, ch_num)
  local chapters = require("neoquest.chapters")
  local info = chapters.info(ch_num)
  if not info then return false end

  -- Dynamic chapters (total == 0) need a loaded chapter to count missions.
  local total = info.total
  if total == 0 then
    local ch = chapters.get(ch_num)
    if not ch or not ch.missions then return false end
    total = #ch.missions
    if total == 0 then return false end
  end

  local missions = state.missions or {}
  for i = 1, total do
    local mid = string.format("%d.%d", ch_num, i)
    if not (missions[mid] and missions[mid].completed) then
      return false
    end
  end
  return true
end

-- True when the given chapter was completed with zero hints used (ever).
local function chapter_no_hints(state, ch_num)
  if not chapter_complete(state, ch_num) then return false end
  local chapters = require("neoquest.chapters")
  local info = chapters.info(ch_num)
  if not info then return false end

  local total = info.total
  if total == 0 then
    local ch = chapters.get(ch_num)
    if not ch or not ch.missions then return false end
    total = #ch.missions
  end

  local missions = state.missions or {}
  for i = 1, total do
    local mid = string.format("%d.%d", ch_num, i)
    local m = missions[mid]
    if not m or (m.hints_used_best or 0) > 0 then
      return false
    end
  end
  return true
end

-- Extract chapter number from mission id string like "7.3".
local function chapter_of(mission_id)
  local ch = mission_id:match("^(%d+)%.")
  return ch and tonumber(ch) or nil
end

-- True when this attempt used the dot operator (tracked in anti_patterns absence
-- or in key_frequency). We look for "." key in key_frequency.
local function attempt_used_dot(attempt)
  local kf = attempt.key_frequency or {}
  return (kf["."] or 0) > 0
end

-- True when this is a macro chapter mission (ch07) under 5 keystrokes.
local function is_macro_speedrun(mission_id, attempt)
  local ch = chapter_of(mission_id)
  return ch == 7 and (attempt.keystrokes or 999) < 5
end

-- ---------------------------------------------------------------------------
-- M.award — add a badge id to state.badges if not already present.
-- Returns true when newly awarded, false if already held.
-- ---------------------------------------------------------------------------
function M.award(state, badge_id)
  if has(state, badge_id) then return false end
  state.player = state.player or {}
  state.player.badges = state.player.badges or {}
  table.insert(state.player.badges, badge_id)
  return true
end

-- ---------------------------------------------------------------------------
-- M.check — evaluate all badge conditions after a mission completion.
--
-- Parameters:
--   state      — full player state (mutated: state.badges grows)
--   mission_id — string like "7.3"
--   attempt    — table returned by tracker.finalize() (keystrokes, efficiency,
--                beat_par, key_frequency, anti_patterns, ...)
--
-- Returns a list of badge IDs that were newly awarded this call.
-- ---------------------------------------------------------------------------
function M.check(state, mission_id, attempt)
  local newly_earned = {}

  local function maybe_award(badge_id)
    if M.award(state, badge_id) then
      table.insert(newly_earned, badge_id)
    end
  end

  -- ------------------------------------------------------------------
  -- Performance badges
  -- ------------------------------------------------------------------

  -- First Blood: first ever mission completed.
  local missions = state.missions or {}
  local completed_count = 0
  for _, m in pairs(missions) do
    if m.completed then completed_count = completed_count + 1 end
  end
  if completed_count >= 1 then
    maybe_award("first_blood")
  end

  -- Speed Demon: beat par on 10+ missions.
  if count_par_beats(state) >= 10 then
    maybe_award("speed_demon")
  end

  -- Perfectionist: 100% efficiency on 5+ missions.
  if count_perfect(state) >= 5 then
    maybe_award("perfectionist")
  end

  -- The Repeater: beat par while using "." on this attempt.
  -- Track a counter in state.perf_counters.dot_par_beats.
  if (attempt.beat_par) and attempt_used_dot(attempt) then
    state.perf_counters = state.perf_counters or {}
    state.perf_counters.dot_par_beats = (state.perf_counters.dot_par_beats or 0) + 1
    if state.perf_counters.dot_par_beats >= 3 then
      maybe_award("the_repeater")
    end
  end

  -- Macro God: macro mission in under 5 keystrokes.
  if is_macro_speedrun(mission_id, attempt) then
    maybe_award("macro_god")
  end

  -- ------------------------------------------------------------------
  -- Skill badges — check after each mission (chapter may now be done)
  -- ------------------------------------------------------------------
  local ch_num = chapter_of(mission_id)
  if ch_num then
    -- Check the chapter just completed first.
    if chapter_complete(state, ch_num) then
      local sb = _skill_by_chapter[ch_num]
      if sb then
        maybe_award(sb.id)
      end

      -- No Hints: chapter fully done with zero hints across all missions.
      if chapter_no_hints(state, ch_num) then
        maybe_award("no_hints")
      end
    end
  end

  -- ------------------------------------------------------------------
  -- Streak badges
  -- ------------------------------------------------------------------
  local streak = (state.player and state.player.streak_days) or 0
  for _, sb in ipairs(STREAK_BADGES) do
    if streak >= sb.streak then
      maybe_award(sb.id)
    end
  end

  return newly_earned
end

-- ---------------------------------------------------------------------------
-- M.all — return flat list of all badge definitions.
-- ---------------------------------------------------------------------------
function M.all()
  local out = {}
  for _, b in ipairs(SKILL_BADGES) do table.insert(out, b) end
  for _, b in ipairs(PERF_BADGES)  do table.insert(out, b) end
  for _, b in ipairs(STREAK_BADGES) do table.insert(out, b) end
  return out
end

-- ---------------------------------------------------------------------------
-- M.get — return a single badge definition by id, or nil.
-- ---------------------------------------------------------------------------
function M.get(badge_id)
  return _all_by_id[badge_id]
end

-- ---------------------------------------------------------------------------
-- M.streak_xp — return XP bonus for a newly earned streak badge, or 0.
-- ---------------------------------------------------------------------------
function M.streak_xp(badge_id)
  local def = _all_by_id[badge_id]
  return (def and def.xp) or 0
end

return M
