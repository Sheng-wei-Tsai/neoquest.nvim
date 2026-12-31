-- Exercises for the arena, the dashboard and the Duel deck. The content is in chapters/.
local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local battle = require('neoquest.arcade.battle')
local chapters = require('neoquest.arcade.chapters')

local ROUND_REPS = 10 -- keep in step with total_reps in battle.lua

local function make_rng(seed)
  local state = (tonumber(seed) or 1) % 2147483647
  if state <= 0 then state = 1 end
  return function(lo, hi)
    state = (state * 48271) % 2147483647
    if not lo then return state end
    if not hi then return (state % lo) + 1 end
    return lo + (state % (hi - lo + 1))
  end
end

local function hash_str(s)
  local h = 2166136261
  for i = 1, #s do
    h = (h * 16777619 + s:byte(i)) % 2147483647
  end
  return h
end

M.chapters = chapters.list
M.lessons = chapters.lessons
M.lesson_by_id = chapters.lesson_by_id
M.boss_by_id = chapters.boss_by_id
M.boss = chapters.list[1].boss

function M.skill_lesson(skill)
  return (chapters.lesson_by_skill[skill] or chapters.lessons[1]).id
end

-- Goes through a fixed list in order over one round, so easy exercises stay first.
-- A list longer than a round is split into ten groups and the seed picks one from each.
local function from_list(reps, n, rng)
  local i = (n - 1) % #reps + 1
  if #reps > ROUND_REPS then
    local slot = (n - 1) % ROUND_REPS + 1
    i = rng(math.floor((slot - 1) * #reps / ROUND_REPS) + 1, math.floor(slot * #reps / ROUND_REPS))
  end
  return vim.deepcopy(reps[i])
end

local function skill_rep(skill, n, rng)
  local lesson = chapters.lesson_by_skill[skill]
  if lesson.rep then return lesson.rep(n, rng, skill) end
  local reps = vim.tbl_filter(function(r) return r.skill == skill end, lesson.reps)
  return from_list(#reps > 0 and reps or lesson.reps, n, rng)
end

-- The earliest exercise of each phase: a fight without mistakes, where every solve is a crit.
local function first_n(boss)
  local b, first = battle.new('boss', boss.phases, boss.hp), {}
  while not b.finished do
    first[b.phase] = first[b.phase] or b.solved_reps + 1
    battle.start_rep(b, 1)
    battle.apply(b, { type = 'solve', keys = 1 })
  end
  return first
end

-- n counts on through the whole fight. The best player starts each phase with its first pair.
local function from_pairs(boss, n, rng, phase)
  local reps = boss.reps[phase]
  local pair = (n - first_n(boss)[phase]) % math.floor(#reps / 2)
  return vim.deepcopy(reps[2 * pair + rng(1, 2)])
end

local function boss_rep(boss, n, rng, phase)
  if boss.rep then return boss.rep(n, rng, phase) end
  if boss.reps then return from_pairs(boss, n, rng, phase) end
  local skills = boss.phase_skills[phase].skills
  return skill_rep(skills[(n - 1) % #skills + 1], math.floor((n - 1) / #skills) + 1, rng)
end

-- source_id is a lesson id, a boss id (with a phase, or with '.<phase>' added) or
-- 'skill:<key>'. It is part of the seed, so renaming a lesson changes the Duel deck.
function M.rep(source_id, n, seed, phase)
  local idx = math.max(1, math.floor(n or 1))
  local id = tostring(source_id)
  local mixed_seed = (tonumber(seed) or 1) * 131 + idx * 977 + hash_str(id)
  local rng = make_rng(mixed_seed)

  local lesson = chapters.lesson_by_id[id]
  if lesson then
    if lesson.rep then return lesson.rep(idx, rng) end
    return from_list(lesson.reps, idx, rng)
  end

  local boss = chapters.boss_by_id[id]
  if boss then
    phase = phase or (idx - 1) % #boss.phase_skills + 1
  else
    local boss_id, suffix = id:match('^(.+)%.(%d+)$')
    boss, phase = chapters.boss_by_id[boss_id], tonumber(suffix)
  end
  if boss and boss.phase_skills[phase] then
    return boss_rep(boss, idx, rng, phase)
  end

  local skill = id:gsub('^skill:', '')
  if chapters.lesson_by_skill[skill] then
    return skill_rep(skill, idx, rng)
  end

  error('Unknown drill source: ' .. id)
end

return M
