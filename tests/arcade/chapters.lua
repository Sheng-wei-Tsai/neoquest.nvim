-- Adds a sample chapter as one file and checks that the whole game picks it up.
-- Run via make test-arcade with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local api, fn = vim.api, vim.fn
local repo = fn.getcwd()
-- A copy of the game in a path with spaces, holding only Chapter 1 and the sample.
local game = vim.env.NQ_TEST_HOME .. '/game copy [1]'
local chapter_dir = game .. '/lua/neoquest/arcade/chapters'

local function run(cmd, env)
  local out = {}
  local function collect(_, data) vim.list_extend(out, data or {}) end
  local job = fn.jobstart(cmd, { env = env, on_stdout = collect, on_stderr = collect, cwd = '/' })
  local code = fn.jobwait({ job }, 60000)[1]
  vim.wait(20)
  return code, table.concat(out, '\n')
end

local function copy(from, to)
  assert(fn.writefile(fn.readfile(from, 'b'), to, 'b') == 0, 'copy failed: ' .. to)
end

fn.mkdir(game .. '/scripts', 'p')
for _, dir in ipairs({ 'lua', 'plugin' }) do
  fn.system({ 'cp', '-R', repo .. '/' .. dir, game .. '/' .. dir })
  assert(vim.v.shell_error == 0, 'could not copy ' .. dir)
end
for n = 2, 8 do fn.delete(string.format('%s/ch%02d.lua', chapter_dir, n)) end
copy(repo .. '/scripts/check-chapter.lua', game .. '/scripts/check-chapter.lua')
copy(repo .. '/scripts/neoquest', game .. '/scripts/neoquest')
fn.setfperm(game .. '/scripts/neoquest', 'rwxr-xr-x')
copy(repo .. '/tests/arcade/sample/ch02.lua', chapter_dir .. '/ch02.lua')

vim.opt.runtimepath:prepend(game:gsub('([,\\%[%]])', '\\%1'))
vim.cmd('runtime plugin/neoquest.lua')

-- 1) The registry finds the file, whichever way the game is started
local chapters = require('neoquest.arcade.chapters')
local drills = require('neoquest.arcade.drills')
do
  assert(debug.getinfo(drills.rep, 'S').source:find(game, 1, true), 'the test must run the copy')
  assert(#chapters.list == 2 and chapters.list[2].name == 'Sample Stack', 'sample chapter not found')
  assert(drills.lesson_by_id['2.1'].name == 'Copy a Line' and drills.boss_by_id.boss2, 'sample not reachable from drills')
  assert(drills.boss.id == 'boss1' and drills.skill_lesson('dd') == '2.2' and drills.skill_lesson('j') == '1.1')

  local probe = 'local c = require("neoquest.arcade.chapters"); if #c.list ~= 2 then os.exit(3) end; os.exit(0)'
  local nvim = { vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n' }
  local function with(...) return vim.list_extend(vim.deepcopy(nvim), { ... }) end
  -- Installer: scripts/neoquest prepends NEOQUEST_ROOT
  local code, out = run(with('-c', 'lua vim.opt.runtimepath:prepend(vim.env.NQ_GAME); ' .. probe), { NQ_GAME = (game:gsub('([%[%]])', '\\%1')) })
  assert(code == 0, 'installer folder: ' .. out)
  -- Scripts: package.path only, as in scripts/gen-deck.lua
  code, out = run(with('-c', 'lua local r = vim.env.NQ_GAME; package.path = r .. "/lua/?.lua;" .. r .. "/lua/?/init.lua;" .. package.path; ' .. probe), { NQ_GAME = game })
  assert(code == 0, 'package.path: ' .. out)
  -- Plugin: a package directory, with the Lua loader that lazy.nvim turns on
  local pack = vim.env.NQ_TEST_HOME .. '/my packs'
  fn.mkdir(pack .. '/pack/x/start', 'p')
  assert((vim.uv or vim.loop).fs_symlink(game, pack .. '/pack/x/start/neoquest.nvim'))
  code, out = run(with('--cmd', 'lua if vim.loader then vim.loader.enable() end; vim.opt.packpath:prepend(vim.env.NQ_PACK)',
    '-c', 'lua ' .. probe), { NQ_PACK = pack })
  assert(code == 0, 'plugin: ' .. out)
  print('PASS chapters 1: the registry finds a new file as an install, a plugin and a script, in a path with spaces')
end

local store = require('neoquest.arcade.store')
local home = require('neoquest.arcade.home')
local arena = require('neoquest.arcade.arena')

local function feed(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), 'xt', false)
end

local function screen()
  local out = {}
  for _, w in ipairs(api.nvim_list_wins()) do
    vim.list_extend(out, api.nvim_buf_get_lines(api.nvim_win_get_buf(w), 0, -1, false))
  end
  return table.concat(out, '\n')
end

local function has(text, label)
  local s = screen()
  assert(s:find(text, 1, true), label .. ': missing "' .. text .. '" in\n' .. s)
end

local function solve_until_result()
  for _ = 1, 60 do
    if arena.debug_state().showing_result then return end
    feed(arena.current_rep().solution)
    vim.wait(20, function() return false end, 5)
  end
  error('round never finished: ' .. vim.inspect(arena.debug_state()))
end

-- 2) Fixed exercises: easy ones first, no repeats while there are enough, and a new pick per seed
do
  local ls = drills.lesson_by_id['2.1']
  assert(drills.rep('2.1', 1, 5).solution == 'yyp' and drills.rep('2.1', 3, 5).solution == 'jyyp', 'short list keeps its order')
  local saved = ls.reps
  ls.reps = {}
  for i = 1, 25 do ls.reps[i] = { n = i, skill = 'yy' } end
  local picks = {}
  for seed = 1, 20 do
    local last = 0
    for n = 1, 10 do
      local rep = drills.rep('2.1', n, seed)
      assert(rep.n > last, 'a round must go through the list in order without repeats')
      last = rep.n
      picks[rep.n] = true
    end
  end
  assert(vim.tbl_count(picks) == 25, 'every exercise must come up, got ' .. vim.tbl_count(picks))
  ls.reps = saved
  local rep = drills.rep('2.1', 1, 1)
  rep.lines[1] = 'changed'
  assert(drills.rep('2.1', 1, 1).lines[1] == 'one', 'a round must not change the chapter')
  assert(drills.rep('skill:p', 4, 9).skill == 'p', 'weak-spot drills use exercises for that skill')
end

-- 3) Unlock: the new chapter opens when the previous boss is beaten, and not before
vim.o.columns, vim.o.lines = 80, 24
do
  for i = 1, 5 do store.save_round({ lesson = '1.' .. i, ms = 9000, keys = 20, crits = 1, kills = 1 }) end
  store.save_boss({ boss = 'boss1', won = false, shield = 0 })
  local st = store.load()
  assert(not store.unlocked(st, '2.1') and not store.unlocked(st, 'boss2'), 'Chapter 2 must wait for boss1')
  assert(home.continue_target(st).id == 'boss1')

  home.open({ instant = true, no_standalone_quit = true })
  feed('c<CR>')
  has('CHAPTER 1', 'map starts on the open chapter')
  feed('l')
  has('CHAPTER 2', 'l shows the next chapter')
  has('[h/l] Chapter   [Enter] Play   [c / Esc] Back   [Q] Quit', 'footer must fit 80 columns')
  has('LOCKED (beat Null Wyrm)', 'locked chapter names the boss in the way')
  feed('<CR>')
  has('Beat Null Wyrm first.', 'locked chapter explains itself')
  home.close()

  st = store.save_boss({ boss = 'boss1', won = true, shield = 2 })
  assert(store.unlocked(st, '2.1') and not store.unlocked(st, '2.2') and not store.unlocked(st, 'boss2'))
  assert(home.continue_target(st).id == '2.1', 'Continue must move on to Chapter 2')
end

-- 4) Play and save both lessons and the boss, then see them on the dashboard
do
  home.open({ instant = true, no_standalone_quit = true })
  has('CONTINUE: 2.1 Copy a Line', 'dashboard offers the new lesson')
  has('Chapter 2 Lessons (0/2 cleared, Boss wins: 0)', 'dashboard shows the new chapter')
  home.close()

  for _, id in ipairs({ '2.1', '2.2' }) do
    arena.play(id, { seed = 3, no_standalone_quit = true })
    has(id .. ' ' .. drills.lesson_by_id[id].name, 'arena title')
    solve_until_result()
    has('ROUND COMPLETE!', id)
    arena.close()
    local rec = store.load().lessons[id]
    assert(rec and rec.clears == 1 and rec.rounds[1].crits == 10, id .. ' not saved: ' .. vim.inspect(rec))
  end

  assert(store.unlocked(store.load(), 'boss2'))
  arena.play('boss2', { seed = 3, no_standalone_quit = true })
  has('BOSS: Paper Golem', 'boss title')
  has('HP  90/90', 'boss HP comes from the chapter')
  has('[ o    o ]', 'boss art comes from the chapter')
  has('Weak: yy (copy a page)', 'boss phase text')
  assert(arena.current_rep().skill == 'yy', 'phase 1 uses its own skills')
  solve_until_result()
  has('VICTORY! Paper Golem defeated!', 'boss result')
  arena.close()

  local st = store.load()
  assert(st.bosses.boss2.wins == 1 and st.bosses.boss1.wins == 1, 'each boss keeps its own record')
  local target = home.continue_target(st)
  assert(target.kind == 'boss' and target.id == 'boss2' and target.label == 'Rematch: Paper Golem', vim.inspect(target))

  home.open({ instant = true, no_standalone_quit = true })
  has('< 2.2 Drop a Line >', 'dashboard rings show the new lesson')
  has('Chapter 2 Lessons (2/2 cleared, Boss wins: 1)', 'dashboard progress')
  feed('c<CR>')
  has('BOSS  Paper Golem', 'chapter list shows the boss')
  has('Wins: 1', 'chapter list shows the win')
  home.close()

  -- A weak spot in the new chapter leads back to its lesson
  for _ = 1, 5 do store.save_round({ lesson = '2.2', ms = 9000, keys = 20, reps = { { skill = 'dd', ok = false } } }) end
  st = store.load()
  target = home.continue_target(st)
  assert(target.id == 'skill:dd' or target.skill == 'dd', vim.inspect(target))
  assert(target.record_lesson == '2.2')
  arena.play(target.id, { record_lesson = target.record_lesson, no_standalone_quit = true })
  assert(arena.current_rep().skill == 'dd')
  arena.close()
  print('PASS chapters 2-4: a one-file chapter is unlocked, played, saved and shown on the dashboard')
end

-- 5) check-chapter.lua accepts the sample and rejects each kind of mistake
do
  local sample = table.concat(fn.readfile(repo .. '/tests/arcade/sample/ch02.lua'), '\n')
  local path = chapter_dir .. '/ch02.lua'
  local function check(text, ...)
    fn.writefile(vim.split(text, '\n'), path)
    return run({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', game .. '/scripts/check-chapter.lua', ... })
  end
  local function edit(from, to)
    local s, e = sample:find(from, 1, true)
    assert(s, 'sample no longer contains ' .. from)
    return sample:sub(1, s - 1) .. to .. sample:sub(e + 1)
  end

  local code, out = check(sample, '2')
  assert(code == 0, 'the sample must pass: ' .. out)
  assert(check(sample) == 0, 'no number checks every chapter')

  local long = string.rep('x', 75)
  for _, case in ipairs({
    { 'misses its goal', edit("solution = 'yyp', skill = 'yy'", "solution = 'yypp', skill = 'yy'") },
    { 'par is 3', edit('par = 3', 'par = 2') },
    { 'not taught yet', edit("solution = 'jyyp'", "solution = '2Gyyp'") },
    { 'not taught yet', edit("solution = 'yyp', skill = 'yy'", "solution = 'yypdd', skill = 'yy'") },
    { 'starts already solved', edit("goal = { lines = { 'keep' } }, par = 2", "goal = { lines = { 'keep', 'drop' } }, par = 2") },
    { '80 columns', edit("{ lines = { 'keep', 'drop' }", "{ lines = { '" .. long .. "', 'drop' }"):gsub("goal = { lines = { 'keep' } }", "goal = { lines = { '" .. long .. "' } }") },
    { '80 columns', edit('dd deletes the line.', long) },
  }) do
    code, out = check(case[2], '2')
    assert(code == 1 and out:find(case[1], 1, true), string.format('expected "%s", got %s: %s', case[1], code, out))
  end
  code, out = check(sample, '7')
  assert(code == 1 and out:find('no chapter 7', 1, true), out)

  -- Keys that later chapters need: replays count once, and typed text is free
  local keys_chapter = [[
return { id = 2, name = 'Keys', lessons = { { id = '2.1', name = 'Keys', desc = 'Keys',
  skills = { 'A', '.', 'q', '@', '/', '5G', 'ci"', 'dit', 'ct', 'r', '<C-v>', 'I' }, goal_seconds = 1, goal_keys = %d, reps = {
  { lines = { 'a', 'b' }, cursor = { 1, 0 }, solution = 'A;<Esc>j.', skill = '.', coach = 'x' },
  { lines = { 'a', 'b' }, cursor = { 1, 0 }, solution = 'qaA;<Esc>jq@a', skill = 'q', coach = 'x' },
  { lines = { 'a', 'two' }, cursor = { 1, 0 }, solution = '/two<CR>', skill = '/', coach = 'x' },
  { lines = { 'a', 'b', 'c' }, cursor = { 1, 0 }, solution = '3G', skill = '5G', coach = 'x' },
  { lines = { 'say "hi"' }, cursor = { 1, 6 }, solution = 'ci"it\'s \\ | < <Esc>', skill = 'ci"', coach = 'x' },
  { lines = { '<b>x</b>' }, cursor = { 1, 3 }, solution = 'dit', skill = 'dit', coach = 'x' },
  { lines = { 'f(a)' }, cursor = { 1, 2 }, solution = 'ct)b<Esc>', skill = 'ct', coach = 'x' },
  { lines = { 'cat' }, cursor = { 1, 0 }, solution = 'rh', skill = 'r', coach = 'x' },
  { lines = { 'a', 'b' }, cursor = { 1, 0 }, solution = '<C-v>jI-<Esc>', skill = '<C-v>', coach = 'x' },
} } }, boss = ]]
  local boss = sample:match('boss = (%b{})'):gsub(' skills = %b{}', " skills = { 'A' }")
  code, out = check(keys_chapter:format(5 + 9 + 5 + 2 + 15 + 3 + 5 + 2 + 5 + 5) .. boss .. ' }', '2', '--write')
  assert(code == 0, 'later chapters need these keys: ' .. out)
  assert(assert(loadfile(path))().lessons[1].reps[5].goal.lines[1] == [[say "it's \ | < "]], 'typed text must be written back exactly')

  -- --write fills in goal and par, and gives back exactly the sample
  local bare, cuts = sample:gsub("\n +goal = (%b{}), par = %d+,", '')
  assert(cuts >= 4, 'could not strip goals')
  code, out = check(bare, '2')
  assert(code == 1 and out:find('--write', 1, true), 'a missing goal must point to --write: ' .. out)
  code, out = check(bare, '2', '--write')
  assert(code == 0, out)
  local filled = assert(loadfile(path))()
  assert(vim.deep_equal(filled, assert(loadstring(sample))()), '--write must fill in the same goals')
  code, out = run({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', game .. '/scripts/check-chapter.lua', '2' })
  assert(code == 0, out)
  print('PASS chapters 5: check-chapter.lua rejects bad exercises and fills in goal and par')
end
