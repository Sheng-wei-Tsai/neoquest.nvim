-- chapters/init.lua — Chapter registry for NeoQuest.
--
-- Chapter files are loaded lazily on first access.
-- The REGISTRY table gives the dashboard all it needs (name, total missions)
-- without loading every chapter file at startup.

local M = {}

-- Static metadata — must match what each chapter file returns.
-- total = 0 means the chapter is dynamic (Ch09–11).
local REGISTRY = {
  { id = 1,  title = "Survival Mode",        total = 4 },
  { id = 2,  title = "Motion Mastery",       total = 5 },
  { id = 3,  title = "Editing Fundamentals", total = 5 },
  { id = 4,  title = "Text Objects",         total = 5 },
  { id = 5,  title = "Search & Replace",     total = 5 },
  { id = 6,  title = "Registers",            total = 4 },
  { id = 7,  title = "Macros",               total = 4 },
  { id = 8,  title = "Windows & Buffers",    total = 5 },
  { id = 9,  title = "Your Plugins",         total = 0 },
  { id = 10, title = "LSP Workflows",        total = 6 },
  { id = 11, title = "Git Integration",      total = 5 },
  { id = 12, title = "Master Missions",      total = 5 },
}

local _cache = {}

-- Load a chapter by number (1–12). Returns the chapter table or nil.
-- Chapters that export build(profile) instead of a static missions table are
-- treated as dynamic: build() is called once with the detector profile and
-- its return value is stored as ch.missions before the chapter is cached.
function M.get(ch_num)
  if _cache[ch_num] then return _cache[ch_num] end
  local mod = string.format("neoquest.chapters.ch%02d", ch_num)
  local ok, ch = pcall(require, mod)
  if not ok or type(ch) ~= "table" then return nil end

  if type(ch.build) == "function" then
    local profile = require("neoquest.detector").profile()
    local ok2, missions = pcall(ch.build, profile)
    if ok2 and type(missions) == "table" then
      ch.missions = missions
    else
      ch.missions = {}
      if not ok2 then
        vim.notify("NeoQuest: ch" .. ch_num .. " build() error: " .. tostring(missions),
          vim.log.levels.WARN)
      end
    end
  end

  _cache[ch_num] = ch
  return ch
end

-- Return the static metadata row for a chapter (no file I/O).
function M.info(ch_num)
  return REGISTRY[ch_num]
end

-- Return the full registry list (for dashboard rendering).
function M.all_info()
  return REGISTRY
end

-- Total number of chapters defined.
function M.count()
  return #REGISTRY
end

-- Invalidate the lazy-load cache (useful for hot-reload in development).
function M.reload()
  _cache = {}
end

-- Return any custom AI-generated missions as a synthetic chapter entry.
-- Returns nil when no custom missions have been saved.
function M.custom()
  local ok, aim = pcall(require, "neoquest.ai_mission")
  if not ok then return nil end
  local missions = aim.load_custom()
  if #missions == 0 then return nil end
  return {
    id          = 13,
    title       = "Custom Missions",
    description = "AI-generated missions created with :NeoQuest create.",
    missions    = missions,
  }
end

return M
