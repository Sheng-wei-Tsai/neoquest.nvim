-- Finds the Arcade chapters. Each chapter is one file, chNN.lua, in this folder; adding
-- a file is all it takes to add a chapter. A file returns:
--
--   id, name
--   lessons = { { id, name, desc, skills, goal_seconds, goal_keys, reps | rep }, ... }
--     reps          fixed exercises, easiest first: { lines, cursor, solution, skill, coach,
--                   goal, par, task }. scripts/check-chapter.lua --write fills in goal and
--                   par. A round plays one of each pair in order, so exercises 1 and 2 are
--                   one step told in two ways, with the same par.
--                   task is optional and says what to do, such as 'Find the lantern', without
--                   a period, at most 51 wide. The arena shows it while the coach text is hidden.
--     rep           or a generator, function(n, rng, skill). skill is set for weak-spot drills.
--     duel_starter  optional: every Duel player gets this lesson, cleared or not
--     duel_lock     optional: the Duel LOCK spell may ban a key in this lesson
--   enemies = { { name, idle, hurt, ko }, ... }
--                   the chapter's own small enemies, three or more. Each pose is 4 lines of
--                   plain ASCII, at most 16 wide. Without it the arena uses its own six, as
--                   Chapter 1 does.
--   boss = { id, name, hp, phases, phase_skills = { { label, skills, desc } x3 },
--            art = { idle, hurt, phase }, attack }
--     reps          { {...}, {...}, {...} }, one list of fixed exercises for each phase. A
--                   fight plays one of each pair in order; here their par may differ. Nothing
--                   comes up twice if a phase has a pair for every 10 HP it lasts.
--     rep           or a generator, function(n, rng, phase). Without either, each phase uses
--                   the chapter's own exercises for that phase's skills.
local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local uv = vim.uv or vim.loop
-- This file's own folder, so two installed copies of the game never mix their chapters.
local DIR = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h')

M.list = {}
M.lessons = {}
M.lesson_by_id = {}
M.boss_by_id = {}
M.lesson_by_skill = {}

-- Can a weak-spot drill for this skill draw on this lesson?
local function practices(lesson, skill)
  if not lesson.reps then return true end
  for _, rep in ipairs(lesson.reps) do
    if rep.skill == skill then return true end
  end
  return false
end

for n = 1, 99 do
  local path = string.format('%s/ch%02d.lua', DIR, n)
  if uv.fs_stat(path) then
    local chapter = assert(loadfile(path))()
    assert(type(chapter) == 'table' and chapter.id == n, path .. ' must return a chapter with id = ' .. n)
    M.list[#M.list + 1] = chapter
    for _, ls in ipairs(chapter.lessons) do
      assert(not M.lesson_by_id[ls.id], path .. ' reuses lesson id ' .. ls.id)
      M.lessons[#M.lessons + 1] = ls
      M.lesson_by_id[ls.id] = ls
      for _, skill in ipairs(ls.skills) do
        -- The first lesson with exercises for the skill. 2.5 lists I, but only 4.6 trains it.
        local first = M.lesson_by_skill[skill]
        if not first or (practices(ls, skill) and not practices(first, skill)) then
          M.lesson_by_skill[skill] = ls
        end
      end
    end
    assert(not M.boss_by_id[chapter.boss.id], path .. ' reuses boss id ' .. chapter.boss.id)
    M.boss_by_id[chapter.boss.id] = chapter.boss
  end
end
assert(#M.list > 0, 'No Arcade chapters found in ' .. DIR)

-- Every skill taught up to and including this lesson, in teaching order.
function M.taught(lesson_id)
  local out = {}
  for _, ls in ipairs(M.lessons) do
    vim.list_extend(out, ls.skills)
    if ls.id == lesson_id then break end
  end
  return out
end

return M
