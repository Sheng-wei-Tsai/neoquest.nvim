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
  local job = fn.jobstart(cmd, { env = env, on_stdout = collect, on_stderr = collect, cwd = '/',
    stdout_buffered = true, stderr_buffered = true })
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
for _, name in ipairs({ 'check-chapter.lua', 'shorter-ways.lua', 'neoquest' }) do
  copy(repo .. '/scripts/' .. name, game .. '/scripts/' .. name)
end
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

  -- A weak-spot drill uses the first lesson with exercises for the skill, not one that only lists it.
  -- Without any such lesson it is the first that lists the skill.
  local third = chapter_dir .. '/ch03.lua'
  fn.writefile(vim.split([[
    local two = assert(loadfile(vim.env.NQ_CHAPTER_2))()
    local function lesson(id, skills, skill)
      local rep = vim.tbl_extend('force', vim.deepcopy(two.lessons[1].reps[1]), { skill = skill })
      return { id = id, name = id, desc = id, skills = skills, goal_seconds = 9, goal_keys = 9, reps = { rep } }
    end
    two.id, two.boss.id = 3, 'boss3'
    two.lessons = { lesson('3.1', { 'R', 'X', 'p' }, 'X'), lesson('3.2', { 'R', 'U', 'p' }, 'R'), lesson('3.3', { 'R', 'U' }, 'R') }
    return two]], '\n'), third)
  probe = 'local d = require("neoquest.arcade.drills"); io.write(table.concat(vim.tbl_map(d.skill_lesson, { "R", "U", "p", "j" }), " "), " ", d.rep("skill:R", 1, 1).skill)'
  code, out = run(with('-c', 'lua vim.opt.runtimepath:prepend(vim.env.NQ_GAME); ' .. probe, '-c', 'qa!'),
    { NQ_GAME = (game:gsub('([%[%]])', '\\%1')), NQ_CHAPTER_2 = chapter_dir .. '/ch02.lua' })
  fn.delete(third)
  assert(code == 0 and out:find('3.2 3.2 2.1 1.1 R', 1, true), 'lessons for R, U, p and j: ' .. out)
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

local env -- for the scripts. With NQ_TEST_HOME set, the checker expects a tiny chapter.
local function script(name, ...)
  return run({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', game .. '/scripts/' .. name .. '.lua', ... }, env)
end

-- 5) check-chapter.lua accepts the sample and rejects each kind of mistake
do
  local sample = table.concat(fn.readfile(repo .. '/tests/arcade/sample/ch02.lua'), '\n')
  local path = chapter_dir .. '/ch02.lua'
  local function check(text, ...)
    fn.writefile(vim.split(text, '\n'), path)
    return script('check-chapter', ...)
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
  { lines = { 'e', 'f' }, cursor = { 1, 0 }, solution = 'qaA;<Esc>jq@a', skill = 'q', coach = 'x' },
  { lines = { 'a', 'two' }, cursor = { 1, 0 }, solution = '/two<CR>', skill = '/', coach = 'x' },
  { lines = { 'a', 'b', 'c' }, cursor = { 1, 0 }, solution = '3G', skill = '5G', coach = 'x' },
  { lines = { 'say "hi"' }, cursor = { 1, 6 }, solution = 'ci"it\'s \\ | < <Esc>', skill = 'ci"', coach = 'x' },
  { lines = { '<b>x</b>' }, cursor = { 1, 3 }, solution = 'dit', skill = 'dit', coach = 'x' },
  { lines = { 'f(a)' }, cursor = { 1, 2 }, solution = 'ct)b<Esc>', skill = 'ct', coach = 'x' },
  { lines = { 'cat' }, cursor = { 1, 0 }, solution = 'rh', skill = 'r', coach = 'x' },
  { lines = { 'c', 'd' }, cursor = { 1, 0 }, solution = '<C-v>jI-<Esc>', skill = '<C-v>', coach = 'x' },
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
  code, out = script('check-chapter', '2')
  assert(code == 0, out)
  print('PASS chapters 5: check-chapter.lua rejects bad exercises and fills in goal and par')
end

-- 6) The rules for a real chapter. Each case breaks one of them in a copy of Chapter 2.
do
  local path = chapter_dir .. '/ch02.lua'
  local function check(change, ...)
    local chapter = assert(loadfile(repo .. '/lua/neoquest/arcade/chapters/ch02.lua'))()
    change(chapter)
    fn.writefile(vim.split('return ' .. vim.inspect(chapter), '\n'), path)
    return script('check-chapter', '2', ...)
  end
  local function first(c) return c.lessons[1].reps end
  local function last_phase(c) return c.boss.reps[3] end
  local function lines(n)
    local out = {}
    for i = 1, n do out[i] = 'line ' .. i end
    return out
  end
  -- Two exercises in one text: the pair 1 and 2 of the first lesson, with par 3
  local function same_text(n)
    return function(c)
      for i = 1, 2 do
        first(c)[i] = { lines = lines(n), cursor = { i, 0 }, solution = 'yyp', skill = 'yy', coach = 'x' }
      end
    end
  end

  env = { NQ_TEST_HOME = '' }
  assert(check(function() end) == 0, 'Chapter 2 must pass')
  for _, case in ipairs({
    { '2.1: has 18 exercises, needs at least 20', function(c) first(c)[20], first(c)[19] = nil, nil end },
    { 'write an even number', function(c) first(c)[21] = vim.deepcopy(first(c)[1]) end },
    { 'boss2 phase 3: has 12 exercises, needs at least 14', function(c) last_phase(c)[14], last_phase(c)[13] = nil, nil end },
    { 'boss2 phase 1: has 0 exercises', function(c) c.boss.reps = nil end },
    { '2.1: #1 and #2 are a pair, but have par 3 and 4', function(c) first(c)[2], first(c)[3] = first(c)[3], first(c)[2] end },
    { 'boss2 phase 3 #5 (<<): par is 2, not 9', function(c) last_phase(c)[5].par = 9 end },
    { 'boss2 phase 3 #14 (<C-v>jjdp): misses its goal', function(c) last_phase(c)[14].goal.lines[1] = 'no' end },
    { 'changes 5 lines', function(c) first(c)[1].solution = 'yyppppp'; first(c)[1].goal, first(c)[1].par = nil, nil end, '--write' },
    { 'has a space at the end of goal line 2', function(c) first(c)[1].lines[2] = 'la '; first(c)[1].goal = nil end, '--write' },
    { 'keys and coach text are 62 wide, 61 fit', function(c) first(c)[1].coach = ('x'):rep(59) end },
    { '2.1 #2 (yyp): is the same exercise as 2.1 #1 (yyp)', function(c) first(c)[2] = vim.deepcopy(first(c)[1]) end },
    { 'boss2 phase 3 #1 (<C-v>jjd): is the same exercise as 2.5', function(c) last_phase(c)[1] = vim.deepcopy(c.lessons[5].reps[1]) end },
    { '2.1 #2 (yyp): has the same text as 2.1 #1 (yyp)', same_text(8), '--write' },
    { 'a period at the end', function(c) first(c)[1].task = 'Find the lantern.' end },
    { 'task over 51 wide', function(c) first(c)[1].task = ('x'):rep(52) end },
    { 'chapter 2: has 2 enemies of its own, needs at least 3', function(c) c.enemies[3] = nil end },
    { 'enemy 2: has the same name as enemy 1', function(c) c.enemies[2].name = c.enemies[1].name end },
    { 'enemy 1: does not fit 80 columns: name over 16', function(c) c.enemies[1].name = ('x'):rep(17) end },
    { 'enemy 3: ko needs 4 lines', function(c) c.enemies[3].ko[4] = nil end },
    { 'enemy 3: does not fit 80 columns: hurt over 16', function(c) c.enemies[3].hurt[1] = ('x'):rep(17) end },
    { 'enemy 1: idle may only use printable ASCII', function(c) c.enemies[1].idle[1] = '\226\152\133' end },
  }) do
    local code, out
    -- vim.inspect writes solution = "...", so --write finds each one
    if case[3] then code, out = check(case[2], case[3]) else code, out = check(case[2]) end
    assert(code == 1 and out:find(case[1], 1, true), string.format('expected "%s", got %s: %s', case[1], code, out))
  end
  -- What just fits is accepted, and so is a text over 8 lines that comes back
  local code, out = check(function(c)
    same_text(9)(c)
    first(c)[1].coach = ('x'):rep(58)
    first(c)[1].task = ('x'):rep(51)
  end, '--write')
  assert(code == 0, out)
  -- --write fills in the boss too, wherever it stands: vim.inspect puts it before the lessons
  code, out = check(function(c)
    for _, reps in ipairs(c.boss.reps) do for _, rep in ipairs(reps) do rep.goal, rep.par = nil, nil end end
    first(c)[7].goal = nil
  end, '--write')
  assert(code == 0 and out:find('Filled in 43 exercises', 1, true), out)
  local real = assert(loadfile(repo .. '/lua/neoquest/arcade/chapters/ch02.lua'))()
  assert(vim.deep_equal(assert(loadfile(path))().boss, real.boss), '--write must give the boss the same goals and pars')
  -- As a real chapter, the sample is far too small
  copy(repo .. '/tests/arcade/sample/ch02.lua', path)
  code, out = script('check-chapter', '2')
  assert(code == 1 and out:find('2.1: has 3 exercises, needs at least 20', 1, true), out)
  env = nil
  print('PASS chapters 6: check-chapter.lua knows the rules for a real chapter and fills in its boss')
end

-- 7) shorter-ways.lua finds a way with fewer keys, through each kind of command, and stays
-- quiet about an exercise that has none
do
  local path = chapter_dir .. '/ch02.lua'
  -- Skills of a lesson of its own, text, cursor, a long way, and the short way to find.
  -- A lesson knows the skills of those above it.
  local cases = {
    { 'a move', { 'x' }, { 'one two' }, { 1, 0 }, 'llllx', 'wx' },
    { 'an operator before it is taught', { 'yy', 'dd', 'p' }, { 'one two three' }, { 1, 0 }, 'xxxx', nil },
    { 'a paste', {}, { 'la' }, { 1, 0 }, 'yypyyp', 'yypp' },
    { 'a paste over a selection', { 'v', 'y', 'd', 'V' }, { 'big', 'x small', 'end' }, { 1, 0 }, 'yyjpkdd', 'yyjVp' },
    { 'a shift that turns spaces into a tab', { '>' }, { '        a b' }, { 1, 8 }, 'vl>', 'v>' },
    { 'a selection of lines', {}, { 'a', 'b', 'c', 'd' }, { 1, 0 }, 'jdddd', 'jVjd' },
    { 'a block, as long as the solution', { '<C-v>' }, { '-a', '-b' }, { 1, 0 }, 'xjx', nil },
    { 'an operator with a move', { 'dw' }, { 'one two' }, { 1, 0 }, 'vwhd', 'dw' },
    { 'an operator with a text object', { 'cw', 'ci"' }, { 'say "hi you" now' }, { 1, 8 }, 'bdwcwme<Esc>', 'ci"me<Esc>' },
    { 'f', { 'f' }, { 'a.b.c.d.e(f)' }, { 1, 0 }, 'wwwwwwwww', 'f(' },
    { 'an operator with f', {}, { 'a.b.c.d.e(f)' }, { 1, 0 }, 'vf(d', 'df(' },
    { 'a repeated f', { ';' }, { 'a-a-a-a-a-a-a-a' }, { 1, 0 }, 'f-f-f-', 'lf-;' },
    { 'one letter', { 'r' }, { 'cat' }, { 1, 0 }, 'xih<Esc>', 'rh' },
    { 'an open line', { 'A', 'o' }, { 'a', 'b' }, { 1, 0 }, 'A<CR>new<Esc>', 'onew<Esc>' },
    { '.', { '.' }, { 'a cat', 'a dog', 'a bee', 'a cow' }, { 1, 0 }, 'ddjdd', 'ddj.' },
    { '. after typed text', {}, { 'one', 'two' }, { 1, 0 }, 'A;<Esc>jA;<Esc>', 'A;<Esc>j.' },
    { 'the word under the cursor', { '/', '*' }, { 'cat a b c', 'd e f cat' }, { 1, 0 }, '/cat<CR>', '*' },
    { '<C-d>', { '<C-d>' }, { 'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h' }, { 1, 0 }, 'jjjjj', 'j<C-d>' },
    { 'a count', { '5G' }, { 'a', 'b', 'c', 'd' }, { 1, 0 }, 'dddddd', '3dd' },
    { 'a count with typed text', {}, { 'song:' }, { 1, 0 }, 'ola<Esc>ola<Esc>', '2ola<Esc>' },
    { 'the next number', { '<C-a>' }, { '5 cats' }, { 1, 0 }, 'r6', '<C-a>' },
    { 'a sum', { 'q' }, { 'x = 5;' }, { 1, 0 }, 'wwcw17<Esc>', '12<C-a>' },
  }
  local lessons = {}
  for i, c in ipairs(cases) do
    lessons[i] = string.format('{ id = "2.%d", name = %q, desc = "x", skills = %s, goal_seconds = 1, goal_keys = 1, reps = {\n'
      .. '{ lines = %s, cursor = { %d, %d }, solution = \'%s\', skill = "x", coach = "x" } } }',
      i, c[1], vim.inspect(c[2]), vim.inspect(c[3]), c[4][1], c[4][2], c[5])
  end
  local boss = table.concat(fn.readfile(repo .. '/tests/arcade/sample/ch02.lua'), '\n'):match('boss = (%b{})')
  fn.writefile(vim.split('return { id = 2, name = "Long Ways", lessons = {\n' .. table.concat(lessons, ',\n') .. ' }, boss = ' .. boss .. ' }', '\n'), path)
  local _, out = script('check-chapter', '2', '--write')
  assert(out:find('Filled in ' .. #cases .. ' exercises', 1, true), out)
  local code
  code, out = script('shorter-ways', '2')
  assert(code == 1, out)
  for i, c in ipairs(cases) do
    local line = out:match(string.format('[^\n]*2%%.%d #1 [^\n]*', i))
    if c[6] then
      assert(line and line:find(': ' .. c[6] .. ' takes', 1, true), string.format('%s: expected %s, got %s', c[1], c[6], tostring(line)))
    else
      assert(not line, c[1] .. ': ' .. tostring(line))
    end
  end
  assert(out:find('NOT TRIED: q', 1, true) and out:find(#cases .. ' searched to the end, 0 not', 1, true), out)
  print('PASS chapters 7: shorter-ways.lua finds shorter solutions with every kind of command')
end
