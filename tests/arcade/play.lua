-- Plays every chapter with fixed exercises: each exercise typed in the real arena, the boss, and
-- the way there on the dashboard. A new chapter file is picked up without a change here.
-- Run via make test-arcade, or play one chapter:
--   nvim --headless -u NONE -i NONE -n -l tests/arcade/play.lua 3
-- What can be checked without playing is in scripts/check-chapter.lua.
local fn = vim.fn
local script = fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p')
local repo = fn.fnamemodify(script, ':h:h:h')
package.path = repo .. '/lua/?.lua;' .. repo .. '/lua/?/init.lua;' .. package.path

local drills = require('neoquest.arcade.drills')
local NUMBER = tonumber(arg[1])

-- Each chapter is played by a process of its own with its own empty save, four at once.
if not vim.env.NQ_PLAY_CHAPTER then
  local AT_ONCE, MINUTES = 4, 10
  local chapters = vim.tbl_filter(function(c)
    local fixed = vim.iter(c.lessons):any(function(ls) return ls.reps ~= nil end)
    return fixed and (not NUMBER or c.id == NUMBER)
  end, drills.chapters)
  assert(#chapters > 0 and (NUMBER or not arg[1]), 'no chapter with fixed exercises: ' .. tostring(arg[1]))
  local jobs, failed = {}, false
  local function start(i)
    local home = fn.tempname()
    fn.mkdir(home, 'p')
    local job = { home = home, out = {} }
    local function collect(_, data) vim.list_extend(job.out, data) end
    job.id = fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', script, tostring(chapters[i].id) }, {
      cwd = repo,
      env = { NQ_PLAY_CHAPTER = '1', NQ_TEST_HOME = home, XDG_DATA_HOME = home },
      stdout_buffered = true, stderr_buffered = true, on_stdout = collect, on_stderr = collect,
      on_exit = function(_, code) job.code = code end,
    })
    jobs[i] = job
  end
  local function running()
    return #vim.tbl_filter(function(job) return not job.code end, jobs)
  end
  local in_time = vim.wait(MINUTES * 60000, function()
    while #jobs < #chapters and running() < AT_ONCE do start(#jobs + 1) end
    return #jobs == #chapters and running() == 0
  end, 20)
  vim.wait(20)
  for i, job in ipairs(jobs) do
    if not job.code then fn.jobstop(job.id) end
    fn.delete(job.home, 'rf')
    print((table.concat(job.out, '\n'):gsub('%s+$', '')))
    if job.code ~= 0 then
      failed = true
      print(string.format('FAIL chapter %d%s', chapters[i].id, job.code and '' or ': not finished in ' .. MINUTES .. ' minutes'))
    end
  end
  os.exit(in_time and not failed and 0 or 1)
end
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME, 'a chapter needs its own empty save')

local battle = require('neoquest.arcade.battle')
local home = require('neoquest.arcade.home')
local store = require('neoquest.arcade.store')

local chapter, previous
for _, c in ipairs(drills.chapters) do
  if c.id == NUMBER then chapter = c elseif c.id < NUMBER then previous = c end
end
local boss = chapter.boss
assert(previous and boss.reps, 'a chapter with fixed exercises needs a chapter before it and boss.reps')

local function id_of(rep) return vim.inspect({ rep.lines, rep.cursor, rep.goal }) end

-- Plays a boss fight on paper. is_crit(n) says how well the player does, and is_hit(n) whether
-- the boss attacks first, which ends a combo and makes a fight longer.
local function fight(seed, is_crit, is_hit)
  local b, reps = battle.new('boss', boss.phases, boss.hp), {}
  while not b.finished do
    local rep = drills.rep(boss.id, #reps + 1, seed, b.phase)
    reps[#reps + 1] = { rep = rep, phase = b.phase }
    battle.start_rep(b, rep.par)
    if b.shield > 1 and is_hit(#reps) then
      for _ = 1, b.charge_limit do battle.apply(b, { type = 'key' }) end
    end
    battle.apply(b, { type = 'solve', keys = rep.par + (is_crit(#reps) and 0 or 1) })
  end
  assert(b.won and b.phase == 3)
  return reps
end

-- 1) Nothing repeats within a fight, and every exercise of the boss can come up
do
  local shortest, longest = math.huge, 0
  local met = { {}, {}, {} }
  for seed = 1, 300 do
    for style = 1, 6 do
      local reps = fight(seed, function(n)
        if style <= 2 then return style == 1 end
        return (seed * 7 + n * style) % 4 >= style - 2
      end, function(n)
        return style % 2 == 0 and (n + seed) % 3 == 0
      end)
      shortest, longest = math.min(shortest, #reps), math.max(longest, #reps)
      local seen = {}
      for n, r in ipairs(reps) do
        local id = id_of(r.rep)
        assert(not seen[id], string.format('seed %d: exercise %d of a fight repeats: %s', seed, n, r.rep.solution))
        seen[id] = true
        met[r.phase][id] = true
      end
    end
  end
  for phase, reps in ipairs(boss.reps) do
    for i, rep in ipairs(reps) do
      assert(met[phase][id_of(rep)], string.format('phase %d #%d (%s) never comes up in a fight', phase, i, rep.solution))
    end
  end
  print(string.format('PASS chapter %d, 1: fights of %d to %d exercises, none twice, and every one can come up', NUMBER, shortest, longest))
end

-- Every fixed exercise of the chapter
local all = {}
for _, ls in ipairs(chapter.lessons) do vim.list_extend(all, ls.reps or {}) end
for _, reps in ipairs(boss.reps) do vim.list_extend(all, reps) end

-- 2) The dashboard leads from the boss before to this chapter and on to its boss
do
  for _, c in ipairs(drills.chapters) do
    if c.id < NUMBER then
      for _, ls in ipairs(c.lessons) do store.save_round({ lesson = ls.id, ms = 9000, keys = 20 }) end
      if c ~= previous then store.save_boss({ boss = c.boss.id, won = true, shield = 3 }) end
    end
  end
  local first = chapter.lessons[1].id
  assert(home.continue_target(store.load()).id == previous.boss.id and not store.unlocked(store.load(), first))
  store.save_boss({ boss = previous.boss.id, won = true, shield = 3 })
  for _, ls in ipairs(chapter.lessons) do
    local st = store.load()
    assert(home.continue_target(st).id == ls.id and store.unlocked(st, ls.id), 'Continue must lead to ' .. ls.id)
    assert(not store.unlocked(st, boss.id), boss.id .. ' opens too early')
    store.save_round({ lesson = ls.id, ms = 9000, keys = 20 })
  end
  assert(home.continue_target(store.load()).id == boss.id and store.unlocked(store.load(), boss.id))
  print(string.format('PASS chapter %d, 2: Continue goes from %s to %s, and after the last lesson to %s', NUMBER, previous.boss.id, first, boss.id))
end

-- ------------------------------------------------------------------------
-- A second Neovim to play in. Keys go through nvim_input, the way a player types them.
-- ------------------------------------------------------------------------
local data = fn.tempname()
fn.mkdir(data, 'p')
local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
  { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8' } })
assert(chan > 0, 'could not start Neovim')
local function lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
local function state() return lua('return require("neoquest.arcade.arena").debug_state()') end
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
local function settle()
  vim.wait(4, function() return false end, 2)
  if fn.rpcrequest(chan, 'nvim_get_mode').blocking then return false end -- half a command, such as y
  lua('vim.wait(1)')
  return true
end
lua([[
  vim.o.columns, vim.o.lines = 80, 24
  vim.opt.runtimepath:prepend(...)
  vim.cmd('runtime plugin/neoquest.lua')]], repo)

local SPECIAL = { Esc = true, CR = true, Tab = true, Space = true }
local function split(solution)
  local out, i = {}, 1
  while i <= #solution do
    local name = solution:match('^<([%w-]+)>', i)
    local key = name and (SPECIAL[name] or name:match('^C%-.$')) and '<' .. name .. '>' or fn.strcharpart(solution:sub(i), 0, 1)
    out[#out + 1] = key
    i = i + #key
  end
  return out
end

local MISTAKES = { 'mistake', 'Wrong', 'From here', 'undo', 'to leave', 'OVER PAR', 'overrun', 'take back' }
local function type_keys(solution, where)
  local typed = ''
  for _, key in ipairs(split(solution)) do
    typed = typed .. key
    fn.rpcrequest(chan, 'nvim_input', key == '<' and '<lt>' or key)
    if settle() then
      local s = screen()
      for _, text in ipairs(MISTAKES) do
        assert(not s:find(text, 1, true), where .. ' was called a mistake (' .. text .. ') after ' .. typed .. ':\n' .. s)
      end
    end
  end
end

-- Types the solutions until the round or fight ends. Every one has to be a crit with par keys.
local function play(id, seed)
  lua('assert(require("neoquest.arcade.arena").play(..., { seed = ' .. seed .. ', no_standalone_quit = true }))', id)
  settle()
  local par, solved, phases = 0, {}, {}
  repeat
    local rep = lua('return require("neoquest.arcade.arena").current_rep()')
    local n = #solved + 1
    solved[n] = rep
    phases[state().phase] = true
    local where = string.format('%s seed %d, exercise %d (%s)', id, seed, n, rep.solution)
    type_keys(rep.solution, where)
    par = par + rep.par
    local st = state()
    assert(st.crits == n and st.total_keys == par, string.format('%s: %d crits, %d keys, par %d\n%s', where, st.crits, st.total_keys, par, screen()))
  until state().showing_result or #solved == 40
  assert(state().showing_result, id .. ' never finished')
  local last = screen()
  lua('require("neoquest.arcade.arena").close()')
  return solved, phases, last
end

-- 3) Every exercise, one key at a time, ten in a round
do
  for first = 1, #all, 10 do
    local ten = {}
    for i = first, first + 9 do ten[#ten + 1] = all[(i - 1) % #all + 1] end
    lua([[require('neoquest.arcade.chapters').lesson_by_id['1.1'].rep = nil
      require('neoquest.arcade.chapters').lesson_by_id['1.1'].reps = ...]], ten)
    local solved = play('1.1', 1)
    for i, rep in ipairs(ten) do assert(vim.deep_equal(solved[i].lines, rep.lines), 'round ' .. first) end
  end
  print(string.format('PASS chapter %d, 3: all %d exercises are crits with par keys, and no key looks like a mistake', NUMBER, #all))
end

-- 4) The boss falls after all three phases
do
  local solved, phases, last = play(boss.id, 42)
  assert(phases[1] and phases[2] and phases[3], vim.inspect(phases))
  assert(last:find('VICTORY! ' .. boss.name .. ' defeated!', 1, true), last)
  print(string.format('PASS chapter %d, 4: %s is beaten in %d exercises', NUMBER, boss.name, #solved))
end
fn.jobstop(chan)
os.exit(0)
