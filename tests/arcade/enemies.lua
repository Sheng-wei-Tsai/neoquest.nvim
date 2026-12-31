-- Every chapter can bring its own small enemies: chapter.enemies in the arena.
-- Run via make test-arcade with an isolated user data directory.
-- Keys go through nvim_input to a second Neovim, so they are typed the way a player types them.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local data = vim.env.NQ_TEST_HOME
local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
  { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8' } })
assert(chan > 0, 'could not start Neovim')

local function lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
local function settle()
  vim.wait(4, function() return false end, 2)
  lua('vim.wait(1)')
  lua('return 1')
end
local function press(key)
  fn.rpcrequest(chan, 'nvim_input', key)
  settle()
end
local function screen()
  return lua([[
    vim.cmd('redraw')
    local out = {}
    for r = 1, vim.o.lines do
      local row = {}
      for col = 1, vim.o.columns do row[col] = vim.fn.screenstring(r, col) end
      out[r] = table.concat(row)
    end
    return table.concat(out, '\n')]])
end

-- The name and the picture as the widest ones allowed: 16 characters, every line different
local function enemy(name)
  local e = { name = (name .. ' of the Test Lab'):sub(1, 16) }
  for _, pose in ipairs({ 'idle', 'hurt', 'ko' }) do
    e[pose] = {}
    for i = 1, 4 do e[pose][i] = string.format('<%s %s %d', name, pose, i) .. ('='):rep(9 - #name - #pose + 2) .. '>' end
    for _, l in ipairs(e[pose]) do assert(#l == 16, l) end
  end
  return e
end
local OWN = { enemy('Ann'), enemy('Bob'), enemy('Cid') }

-- Shows that this enemy stands there in this pose, and no other picture
local function shows(e, pose, where)
  local s = screen()
  assert(s:find('  ' .. e.name .. '  (Defeated: ', 1, true), where .. ': not ' .. e.name .. '\n' .. s)
  for i, l in ipairs(e[pose]) do
    local row = vim.split(s, '\n')[3 + i]
    assert(row:find('│  ' .. l .. '  ', 1, true), string.format('%s: line %d of %s is not "%s"\n%s', where, i, pose, l, s))
  end
end

lua([[
  vim.o.columns, vim.o.lines = 80, 24
  vim.opt.runtimepath:prepend(...)
  vim.cmd('runtime plugin/neoquest.lua')
  local chapters = require('neoquest.arcade.chapters')
  for _, c in ipairs(chapters.list) do c.enemies = nil end
  local reps = {}
  for i = 1, 10 do
    reps[i] = { lines = { 'a', 'b' }, cursor = { 1, 0 }, solution = 'j', par = 1, skill = 'j', coach = 'x', goal = { cursor = { 2, 0 } } }
  end
  for _, id in ipairs({ '1.1', '2.1' }) do chapters.lesson_by_id[id].rep, chapters.lesson_by_id[id].reps = nil, reps end]], fn.getcwd())

local function own(chapter, enemies)
  lua('local n, e = ... require("neoquest.arcade.chapters").list[n].enemies = e', chapter, enemies)
end
-- Without motion a hit stays on the screen until the next one, so its picture can be checked.
local function play(id, motion)
  lua([[
    local id, motion = ...
    local store = require('neoquest.arcade.store')
    local load = store.load
    store.load = function(...)
      local st = load(...)
      st.settings.motion = motion
      return st
    end
    assert(require('neoquest.arcade.arena').play(id, { seed = 1, no_standalone_quit = true }))
    store.load = load]], id, motion)
  settle()
end
local function close() lua('require("neoquest.arcade.arena").close()') end

-- Every enemy falls after two perfect answers: 25 damage each, 30 health.
-- 1) Order, start over, and the picture for a hit and a K.O.
own(2, OWN)
play('2.1', false)
shows(OWN[1], 'idle', 'start')
for kill = 1, 4 do
  local e = OWN[(kill - 1) % 3 + 1]
  press('j')
  shows(e, 'hurt', 'hit ' .. kill)
  press('j')
  shows(e, 'ko', 'K.O. ' .. kill) -- its own picture, although the next one is already waiting
end
press('j')
shows(OWN[2], 'hurt', 'after the fourth K.O.')
close()
print('PASS enemies 1: a chapter brings its own enemies, in order and over again')

-- 2) With motion the next enemy steps up after the K.O.
play('2.1', true)
for kill = 1, 4 do
  press('j')
  press('j')
  local e = OWN[kill % 3 + 1]
  vim.wait(3000, function() return screen():find(e.idle[1], 1, true) ~= nil end, 20)
  shows(e, 'idle', 'after K.O. ' .. kill)
end
close()
print('PASS enemies 2: the next enemy steps up after a K.O.')

-- 3) Without the field, or with an empty one, the lesson has the six that every chapter had before
for _, case in ipairs({ { '1.1', nil }, { '2.1', nil }, { '2.1', {} } }) do
  own(2, case[1] == '1.1' and OWN or case[2])
  play(case[1], false)
  local s = screen()
  assert(s:find("│     .------.       Cursor Slime  (Defeated: 0)", 1, true), case[1] .. '\n' .. s)
  for _, name in ipairs({ 'Cursor Slime', 'Arrow Imp', 'Tab Goblin', 'Mode Beetle' }) do
    press('j')
    press('j')
    assert(screen():find('  ' .. name .. '  (Defeated: ', 1, true), case[1] .. ': no ' .. name .. '\n' .. screen())
  end
  close()
end
print('PASS enemies 3: a chapter without its own enemies looks as before')

-- 4) A weak-spot drill uses the chapter of its lesson, a boss fight only the boss
own(1, { OWN[3] })
own(2, { OWN[2] })
play('skill:j', false)
shows(OWN[3], 'idle', 'drill for j')
close()
play('skill:yy', false)
shows(OWN[2], 'idle', 'drill for yy')
close()
play('boss2', false)
assert(not screen():find(OWN[2].name, 1, true) and screen():find('Echo Crab  [', 1, true), screen())
close()
print('PASS enemies 4: a weak-spot drill uses the chapter of its lesson')

fn.jobstop(chan)
