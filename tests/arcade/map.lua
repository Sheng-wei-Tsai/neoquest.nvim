-- The chapter map, unlocking every chapter, and neoquest cheatsheet.
-- Run via make test-arcade with an isolated user data directory.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local api, fn = vim.api, vim.fn
local uv = vim.uv or vim.loop
local repo = fn.getcwd()
local V090 = 'dc523201b321d7ca837b4b50ce1a549ce8fd641d' -- the commit tagged v0.9.0
local sample = table.concat(fn.readfile(repo .. '/tests/arcade/sample/ch02.lua'), '\n')

-- Chapter and boss names as long as check-chapter.lua allows, so the layout is tested at its widest.
local function chapter_name(n) return 'Sixteen Letters' .. n end
local function boss_name(n) return 'Sixteen Wide Go' .. n end

-- A copy of the game with Chapter 1 and samples up to Chapter `count`, laid out like an
-- installed one: lua/, plugin/ and only the launcher from scripts/. The path has spaces.
local function make_game(count)
  local game = string.format('%s/game copy [%d]', vim.env.NQ_TEST_HOME, count)
  fn.mkdir(game .. '/scripts', 'p')
  for _, dir in ipairs({ 'lua', 'plugin' }) do
    fn.system({ 'cp', '-R', repo .. '/' .. dir, game .. '/' .. dir })
    assert(vim.v.shell_error == 0, 'could not copy ' .. dir)
  end
  fn.system({ 'cp', repo .. '/scripts/neoquest', game .. '/scripts/neoquest' })
  assert(vim.v.shell_error == 0, 'could not copy the launcher')
  for n = 2, 8 do
    local path = string.format('%s/lua/neoquest/arcade/chapters/ch%02d.lua', game, n)
    fn.delete(path)
    if n <= count then
      local text = sample:gsub('id = 2,', 'id = ' .. n .. ','):gsub("'2%.", "'" .. n .. '.'):gsub('boss2', 'boss' .. n)
        :gsub('Sample Stack', chapter_name(n)):gsub('Paper Golem', boss_name(n))
      fn.writefile(vim.split(text, '\n'), path)
    end
  end
  return game
end

local GAME = { [1] = make_game(1), [8] = make_game(8) }
local base_rtp = vim.o.runtimepath
local store, home, arena, chapters

-- Reloads the game from one of the copies, with an empty save.
local function use_game(count)
  if home then home.close() end
  for name in pairs(package.loaded) do
    if name:find('^neoquest') then package.loaded[name] = nil end
  end
  vim.o.runtimepath = base_rtp
  vim.opt.runtimepath:prepend((GAME[count]:gsub('([,\\%[%]])', '\\%1')))
  chapters = require('neoquest.arcade.chapters')
  store = require('neoquest.arcade.store')
  home = require('neoquest.arcade.home')
  arena = require('neoquest.arcade.arena')
  assert(#chapters.list == count, 'the test must run the copy')
  fn.delete(store.path())
end

local function feed(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), 'xt', false)
end

local function lines() return api.nvim_buf_get_lines(0, 0, -1, false) end

local function has(text, label)
  local s = table.concat(lines(), '\n')
  assert(s:find(text, 1, true), label .. ': missing "' .. text .. '" in\n' .. s)
end

local function lacks(text, label)
  local s = table.concat(lines(), '\n')
  assert(not s:find(text, 1, true), label .. ': unexpected "' .. text .. '" in\n' .. s)
end

-- The one line that contains text
local function row(text)
  local found
  for _, l in ipairs(lines()) do
    if l:find(text, 1, true) then
      assert(not found, 'more than one line has ' .. text)
      found = l
    end
  end
  return assert(found, 'no line has "' .. text .. '" in\n' .. table.concat(lines(), '\n'))
end

local function fits(label)
  local ls = lines()
  assert(#ls <= vim.o.lines - vim.o.cmdheight, label .. ': ' .. #ls .. ' lines do not fit')
  for _, l in ipairs(ls) do
    assert(fn.strdisplaywidth(l) <= vim.o.columns, label .. ': too wide: ' .. l)
  end
  assert(ls[#ls]:find('╯', 1, true) or ls[#ls]:find('%+%s*$'), label .. ': the bottom border is missing')
end

local function open() home.open({ instant = true, no_standalone_quit = true }) end
local function save_bytes()
  return fn.filereadable(store.path()) == 1 and table.concat(fn.readfile(store.path(), 'b'), '\n') or ''
end
local function round(id, extra)
  store.save_round(vim.tbl_extend('force', { lesson = id, ms = 9000, keys = 20 }, extra or {}))
end

local MAP, LESSONS = 'CHAPTER MAP', 'Select a lesson or Boss'

-- 1) One chapter: map, lessons and back again
use_game(1)
for _, size in ipairs({ { 80, 24 }, { 120, 35 } }) do
  vim.o.columns, vim.o.lines = size[1], size[2]
  open()
  feed('c')
  has(MAP, 'c opens the map')
  has('First Moves', 'the chapter')
  assert(row('First Moves'):find('0/5', 1, true), row('First Moves'))
  assert(row('First Moves'):find('Null Wyrm%s+not beaten'), row('First Moves'))
  lacks('Chapter 2', 'chapters that do not exist')
  fits('map with one chapter')
  feed('<CR>')
  has(LESSONS, 'Enter opens the lessons')
  has('CHAPTER 1', 'lessons title')
  has('1.5', 'lessons')
  fits('lessons')
  for _, sep in ipairs({ '[', ']' }) do
    assert(row(' 1.2 '):find(sep, 1, true) == row('BOSS'):find(sep, 1, true),
      'the boss lines up with the lessons:\n' .. row(' 1.2 ') .. '\n' .. row('BOSS'))
  end
  feed('<Esc><Esc>')
  for _, back in ipairs({ '<Esc>', 'c', 'q' }) do
    feed('jj<CR><CR>')
    has(LESSONS, 'the chapter row on the dashboard opens the map too')
    feed(back)
    has(MAP, back .. ' goes from the lessons to the map')
    feed(back)
    has('CONTINUE:', back .. ' goes from the map to the dashboard')
    feed('kk')
  end
  feed('c')
  feed('Q')
  assert(not home.is_open(), 'Q quits from the map')
end
print('PASS map 1: the map opens with c, Enter shows the lessons and going back retraces the steps')

-- 2) The mark for a lesson solved without help is worked out from the whole journal
use_game(8)
vim.o.columns, vim.o.lines = 80, 24
do
  round('1.1', { ms = 61500, alone = 10, helped = 0 })
  for _ = 1, 55 do round('1.1', { ms = 125000, alone = 9, helped = 1 }) end
  round('1.2', { alone = 9, helped = 1 })
  round('1.3')                                         -- saved before 0.9.0 counted help
  round('1.4', { alone = 0, helped = 10 })
  round('1.4', { alone = 10, helped = 0, drill = true }) -- a weak-spot drill
  round('1.5', { alone = 10, helped = 0 })
  local st = store.load()
  assert(#st.lessons['1.1'].rounds == 50, 'only the last 50 rounds stay in memory')
  for id, want in pairs({ ['1.1'] = true, ['1.2'] = false, ['1.3'] = false, ['1.4'] = false, ['1.5'] = true }) do
    assert((st.lessons[id].solo == true) == want, id .. ' solo should be ' .. tostring(want))
  end
  -- The state kept while playing agrees with the state read from disk
  local live = store.default_state()
  store.record_round(live, { lesson = '1.1', ms = 1, keys = 1, alone = 10, helped = 0 })
  assert(live.lessons['1.1'].solo == true)

  for _, mode in ipairs({ { 'full', '★' }, { 'ascii', '*' } }) do
    store.save_settings({ graphics = mode[1] })
    open()
    feed('c<CR>')
    for id, want in pairs({ ['1.1'] = true, ['1.2'] = false, ['1.3'] = false, ['1.4'] = false, ['1.5'] = true }) do
      local l = row(' ' .. id .. ' ')
      assert((l:find(id .. ' ' .. mode[2], 1, true) ~= nil) == want, id .. ' mark is wrong: ' .. l)
    end
    assert(row(' 1.1 '):find('Best 1m01s', 1, true), 'best time: ' .. row(' 1.1 '))
    has(mode[2] .. ' = solved without help', 'the mark is explained')
    fits('lessons ' .. mode[1])
    home.close()
  end
  store.save_settings({ graphics = 'auto' })
end
print('PASS map 2: a lesson solved without help keeps its mark after 55 more rounds')

-- 3) Eight chapters fit without scrolling
fn.delete(store.path())
for _, size in ipairs({ { 80, 24 }, { 120, 35 } }) do
  vim.o.columns, vim.o.lines = size[1], size[2]
  fn.delete(store.path())
  for i = 1, 5 do round('1.' .. i, { ms = 20500 }) end
  store.save_boss({ boss = 'boss1', won = true, shield = 2 })
  round('2.1', { ms = 7000 })
  open()
  feed('c')
  fits('map with eight chapters')
  for _, ch in ipairs(chapters.list) do
    local l = row(ch.name)
    assert(l:find(ch.boss.name, 1, true), 'boss name is cut off: ' .. l)
  end
  assert(row('First Moves'):find('5/5', 1, true) and row('First Moves'):find('Null Wyrm%s+beaten'), row('First Moves'))
  assert(row('First Moves'):find('1m42s', 1, true), 'the best times of all five lessons: ' .. row('First Moves'))
  local two = row(chapter_name(2))
  assert(two:find('▶', 1, true) or two:find('>', 1, true), 'the map starts on the chapter in progress: ' .. two)
  assert(two:find('1/2', 1, true) and two:find('not beaten', 1, true) and two:find('--', 1, true), two)
  assert(row(chapter_name(3)):find('locked', 1, true) and not two:find('locked', 1, true), row(chapter_name(3)))
  feed('j')
  has('Beat ' .. boss_name(2) .. ' to open this chapter', 'a locked chapter says what to do')
  feed('<CR>')
  has('CHAPTER 3', 'Enter opens the selected chapter')
  has('LOCKED (beat ' .. boss_name(2) .. ')', 'the reason is not cut off')
  fits('lessons of a locked chapter')
  feed('l<Esc>')
  assert(row(chapter_name(4)):find('▶', 1, true) or row(chapter_name(4)):find('>', 1, true), 'the map follows h and l')
  feed('jjjjj')
  assert(row('First Moves'):find('▶', 1, true) or row('First Moves'):find('>', 1, true), 'the cursor wraps around')
  home.close()
end
print('PASS map 3: eight chapters fit at 80x24 and 120x35')

-- 4) Unlock every chapter after one question
vim.o.columns, vim.o.lines = 80, 24
fn.delete(store.path())
do
  open()
  feed('u')
  has('CONTINUE:', 'u does nothing on the dashboard')
  feed('c')
  has('[u] Unlock', 'the map offers it')
  local before = save_bytes()
  for _, no in ipairs({ 'n', '<Esc>', 'q', 'c' }) do
    feed('u')
    has('Unlock every chapter?', 'u asks first')
    has('[y]', 'the question names its keys')
    fits('unlock question')
    feed('j<CR>u')
    has('Unlock every chapter?', 'other keys do not answer')
    feed(no)
    has(MAP, no .. ' stays on the map')
    lacks('Unlock every chapter?', no .. ' closes the question')
  end
  feed('y')
  assert(save_bytes() == before and not store.unlocked(store.load(), '1.2'), 'nothing may change without a yes')

  feed('uy')
  has('Every chapter is unlocked', 'confirmation')
  lacks('locked  ', 'no chapter is locked any more')
  lacks('[u] Unlock', 'nothing left to unlock')
  local st = store.load()
  for _, ch in ipairs(chapters.list) do
    for _, ls in ipairs(ch.lessons) do assert(store.unlocked(st, ls.id), ls.id .. ' is still locked') end
    assert(store.unlocked(st, ch.boss.id), ch.boss.id .. ' is still locked')
  end
  assert(not store.unlocked(st, '9.9'), 'an unknown id stays locked')
  assert(st.xp == 0 and st.streak == 0 and next(st.lessons) == nil and next(st.bosses) == nil,
    'no XP, streak, clears or wins: ' .. vim.inspect(st))
  assert(home.continue_target(st).id == '1.1', 'Continue still starts at the first lesson')
  local once = save_bytes()
  feed('uy')
  assert(save_bytes() == once, 'unlocking twice writes nothing')

  feed('k<CR>')
  has('CHAPTER 8', 'the last chapter')
  lacks('LOCKED', 'its lessons and boss are open')
  feed('jj<CR>')
  assert(arena.is_open(), 'the last boss can be played')
  feed('Q')
  assert(vim.wait(500, function() return home.is_open() end, 5), 'leaving the arena opens the dashboard')
  has('Chapter 8 Lessons (0/2 cleared', 'back in the chapter that was played, not the one Continue is in')
  feed('c')
  assert(row(chapter_name(8)):find('▶', 1, true) or row(chapter_name(8)):find('>', 1, true), 'the map is still on it')
  feed('c<CR>')
  assert(arena.is_open() and arena.current_rep(), 'Continue starts')
  feed('Q')
  assert(vim.wait(500, function() return home.is_open() end, 5), 'leaving the arena opens the dashboard')
  has('Chapter 1 Lessons (0/5 cleared', 'Continue comes back to its own chapter')
  home.close()

  -- The next launch opens the dashboard, which still points at the first lesson
  require('neoquest.arcade').open({ instant = true, no_standalone_quit = true })
  assert(home.is_open(), 'someone who unlocked everything is not sent back to lesson 1.1')
  has('CONTINUE: 1.1', 'Continue')
  has('Chapter 1 Lessons (0/5 cleared', 'the dashboard shows the chapter Continue is in')
  home.close()

  -- 0.9.0 reads the same save, ignores the unlock and keeps it
  round('1.1')
  local text = fn.system({ 'git', '-C', repo, 'show', V090 .. ':lua/neoquest/arcade/store.lua' })
  assert(vim.v.shell_error == 0, 'needs the full git history: ' .. text)
  local old = assert(loadstring(text))()
  local ost, oerr, ometa = old.load()
  assert(oerr == nil and ometa.bad_lines == 0, '0.9.0 must load the save without a warning')
  assert(ost.xp == 50 and ost.lessons['1.1'].clears == 1)
  assert(old.unlocked(ost, '1.2') and not old.unlocked(ost, '1.3'), '0.9.0 keeps its own rule')
  local kept = save_bytes()
  old.save_round({ lesson = '1.2', ms = 9000, keys = 20 })
  assert(vim.startswith(save_bytes(), kept), '0.9.0 only appends')
  st = store.load()
  assert(store.unlocked(st, 'boss8') and st.lessons['1.2'].clears == 1, 'still unlocked after playing in 0.9.0')
end

-- 5) A save that cannot be written: open for now, and clearly not saved
do
  fn.delete(store.path())
  open()
  store._write_fn = function() return nil, 'ENOSPC', 'ENOSPC' end
  feed('cuy')
  has('not saved', 'the player is told')
  feed('k<CR>')
  lacks('LOCKED', 'open in this session')
  assert(store.pending_summary():find('unlock', 1, true), store.pending_summary())
  store._write_fn = nil
  feed('s')
  has('Saved!', 'retry')
  home.close()
  assert(store.unlocked(store.load(), 'boss8'))
end
print('PASS map 4-5: one yes opens everything, gives nothing else, and 0.9.0 still loads the save')

-- 6) neoquest cheatsheet
do
  local tmp = vim.env.NQ_TEST_HOME .. '/cheat home'
  fn.mkdir(tmp .. '/cwd', 'p')
  local env = { HOME = tmp, XDG_DATA_HOME = tmp .. '/data', XDG_STATE_HOME = tmp .. '/state', XDG_CONFIG_HOME = tmp .. '/config',
    XDG_CACHE_HOME = tmp .. '/cache' }
  -- Runs in a shell without a terminal; $1 is the launcher
  local function sh(script, count)
    local out = {}
    local job = fn.jobstart({ 'sh', '-c', script, 'sh', GAME[count or 8] .. '/scripts/neoquest' }, {
      env = env, cwd = tmp .. '/cwd', stdout_buffered = true, on_stdout = function(_, d) out = d end,
    })
    return fn.jobwait({ job }, 30000)[1], table.concat(out, '\n')
  end

  local code, err = sh('"$1" cheatsheet > vim.txt 2> err.txt < /dev/null; echo $?; cat err.txt')
  assert(code == 0 and err == '0\n', 'exit code or messages: ' .. err)
  local text = table.concat(fn.readfile(tmp .. '/cwd/vim.txt', 'b'), '\n')
  assert(text:sub(-1) == '\n' and not text:find('[\27\r]'), 'plain text that ends its last line')
  for _, l in ipairs(vim.split(text, '\n')) do
    assert(fn.strdisplaywidth(l) <= 80, 'wider than 80: ' .. l)
    assert(not l:find('%s$'), 'trailing space: ' .. l)
  end
  local flat = text:gsub('%s+', ' ')
  local at = 0
  local function next_up(want)
    local s, e = flat:find(want, at + 1, true)
    assert(s, 'missing or out of order: ' .. want .. '\n' .. text)
    at = e
  end
  for _, ch in ipairs(chapters.list) do
    next_up('Chapter ' .. ch.id .. ': ' .. ch.name)
    for _, ls in ipairs(ch.lessons) do
      next_up(ls.id .. ' ' .. ls.name)
      next_up(table.concat(ls.skills, ' '))
      next_up(ls.desc)
    end
  end

  local _, piped = sh('echo typed | "$1" cheatsheet | cat')
  assert(piped == text, 'a pipe gets the same text')
  code = sh('"$1" cheatsheet | head -n 1 >/dev/null')
  assert(code == 0)
  local _, one = sh('"$1" cheatsheet', 1)
  assert(one:find('First Moves', 1, true) and not one:find('Chapter 2', 1, true), one)
  -- Through a symlink, as installed
  assert(uv.fs_symlink(GAME[8] .. '/scripts/neoquest', tmp .. '/neoquest'))
  local _, linked = sh('"$HOME/neoquest" cheatsheet')
  assert(linked == text, 'the installed command is a symlink')

  code, err = sh('"$1" cheatsheet extra 2>&1')
  assert(code == 2 and err:find('neoquest cheatsheet', 1, true), 'usage lists it: ' .. err)
  assert(#fn.glob(tmp .. '/data/**/*neoquest*', true, true) == 0, 'the save folder must stay empty')

  -- Long commands and descriptions wrap
  local path = GAME[8] .. '/lua/neoquest/arcade/chapters/ch08.lua'
  local long = 'word ' .. string.rep('another word ', 12) .. 'end'
  local many = "'i', 'a', 'I', 'A', 'o', 'O', 'p', 'P', 'r', 's', 'D', 'C', '<C-v>', '<C-a>', '<C-x>', 'ci\"', 'da(', 'gUU', 'g~~'"
  fn.writefile(vim.split((table.concat(fn.readfile(path), '\n'):gsub("skills = { 'yy', 'p' }", function() return 'skills = { ' .. many .. ' }' end)
    :gsub('Copy with yy and paste with p', long)), '\n'), path)
  local _, wide = sh('"$1" cheatsheet')
  assert(wide:gsub('%s+', ' '):find(long, 1, true), 'long text is complete')
  assert(wide:find('g~~', 1, true), 'every command is listed')
  for _, l in ipairs(vim.split(wide, '\n')) do assert(fn.strdisplaywidth(l) <= 80, 'wider than 80: ' .. l) end
end
print('PASS map 6: neoquest cheatsheet prints every command in a pipe, a file and a folder with spaces')
