-- The lessons of every chapter in Duel: what the game tells the helper, the deck against the chapter
-- files, and every exercise of the deck on the real Duel screen.
-- Run via make test-arcade with an isolated user data directory.
-- Keys go through nvim_input to a second Neovim, so they are typed the way a player types them.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local data = vim.env.NQ_TEST_HOME
local repo = fn.getcwd()

local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
  { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8', NEOQUEST_ROOT = '' } })
assert(chan > 0, 'could not start Neovim')

local function lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
local function settle()
  vim.wait(1, function() return false end, 1)
  if fn.rpcrequest(chan, 'nvim_get_mode').blocking then return end -- half a command, such as g
  lua('vim.wait(1)')
end
local function press(...)
  for _, key in ipairs({ ... }) do
    fn.rpcrequest(chan, 'nvim_input', key)
    settle()
  end
end
-- 'A;<Esc>' -> { 'A', ';', '<Esc>' }, spelled for nvim_input
local function keys_of(solution)
  local s, out, i = fn.keytrans(vim.api.nvim_replace_termcodes(solution, true, false, true)), {}, 1
  while i <= #s do
    local key = s:match('^<[^<>]+>', i) or fn.strcharpart(s:sub(i), 0, 1)
    out[#out + 1] = key
    i = i + #key
  end
  return out
end
-- What is really on the screen, windows on top of each other included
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
local function has(s, text, where) assert(s:find(text, 1, true), where .. ': missing "' .. text .. '" in\n' .. s) end
local function lacks(s, text, where) assert(not s:find(text, 1, true), where .. ': unexpected "' .. text .. '" in\n' .. s) end

-- The helper is replaced inside the game: NQ.push() is a message from it, NQ.sent is what it was told.
lua([[
  vim.o.columns, vim.o.lines = 80, 24
  vim.opt.runtimepath:prepend(...)
  NQ = { sent = {} }
  package.loaded['neoquest.arcade.link'] = setmetatable({
    start = function(_, opts)
      NQ.push = opts.on_msg
      vim.schedule(function() opts.on_status('online', 3) end)
      return { send = function(m) NQ.sent[#NQ.sent + 1] = m return true end, stop = function() end }
    end,
  }, { __index = dofile(... .. '/lua/neoquest/arcade/link.lua') })
  function NQ.open()
    NQ.sent = {}
    assert(require('neoquest.arcade.duel').open({ url = 'ws://127.0.0.1:1/v1/duel', nick = 'Ann', no_standalone_quit = true }))
  end
  function NQ.close() require('neoquest.arcade.duel').close() end
  function NQ.state() return require('neoquest.arcade.duel').debug_state() end
  function NQ.last(kind) for i = #NQ.sent, 1, -1 do if NQ.sent[i].t == kind then return NQ.sent[i] end end end
  function NQ.match(mode, lessons)
    NQ.push({ t = 'welcome', v = 2 })
    NQ.push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = mode, lessons = lessons })
    NQ.push({ t = 'countdown', round = 1, ms = 10 })
    NQ.seq = 0
  end
  function NQ.energy(n)
    NQ.seq = NQ.seq + 1
    NQ.push({ t = 'state', seq = NQ.seq, round = 1, sudden_ms = 42000, incoming = {},
      you = { hp = 88, energy = n, combo = 0, shields = 3, round_wins = 0 }, foe = { hp = 64, energy = 0, combo = 0, shields = 3, round_wins = 0 } })
  end]], repo)

local deck = vim.json.decode(table.concat(fn.readfile('link/internal/deck/deck.json'), '\n'))
local fingerprint = vim.trim(fn.system({ 'sh', '-c', 'cat link/internal/deck/deck.json | (shasum -a 256 2>/dev/null || sha256sum)' })):sub(1, 16)
local ALL = lua([[
  local out = {}
  for _, ls in ipairs(require('neoquest.arcade.chapters').lessons) do out[#out + 1] = ls.id end
  return out]])

-- 1) Hello: every cleared lesson, in the form that helper 0.1.0 can still read
do
  local function hello()
    lua('NQ.open()')
    press('1')
    local msg = lua('return NQ.last("hello")')
    local s = screen()
    lua('NQ.close()')
    assert(msg, 'the game never said hello\n' .. s)
    return msg
  end
  -- A new player brings the two starter lessons.
  local msg = hello()
  assert(msg.v == 2 and vim.deep_equal(msg.cleared, { '1.1,1.2', 'deck:0.0.0:' .. fingerprint }), vim.inspect(msg))

  lua([[for _, id in ipairs(...) do require('neoquest.arcade.store').save_round({ lesson = id, ms = 1000, keys = 10 }) end]], ALL)
  msg = hello()
  assert(vim.tbl_count(msg) == 4, '0.1.0 refuses fields it does not know: ' .. vim.inspect(msg))
  assert(#msg.cleared <= 16, '0.1.0 refuses more than 16 entries, got ' .. #msg.cleared)
  local sent = {}
  for i, entry in ipairs(msg.cleared) do
    assert(#entry <= 64, 'the helper refuses entries this long: ' .. entry)
    if i < #msg.cleared then vim.list_extend(sent, vim.split(entry, ',')) end
  end
  assert(vim.deep_equal(sent, ALL), 'every cleared lesson is sent: ' .. vim.inspect(msg))
  print('PASS duel lessons 1: ' .. #ALL .. ' cleared lessons fit in a hello of ' .. #msg.cleared .. ' entries')
end

-- 2) The lobby and the room name the lessons in one short line
do
  local function lobby(ids)
    return lua([[
      vim.fn.delete(require('neoquest.arcade.store').path())
      for _, id in ipairs(...) do require('neoquest.arcade.store').save_round({ lesson = id, ms = 1000, keys = 10 }) end
      NQ.open()
      local clipped = NQ.state().clipped_count
      local line = require('neoquest.arcade.duel').debug_bg_lines()[5]
      NQ.close()
      assert(clipped == 0, line)
      return line]], ids)
  end
  has(lobby(ALL), 'Lessons  : Ch. 1-8 ', 'every lesson')
  has(lobby({}), 'Lessons  : 1.1-1.2 ', 'a new player')
  has(lobby({ '1.3', '1.4', '1.5', '2.1', '2.2', '2.4', '8.6' }), 'Lessons  : Ch. 1, 2.1-2.2, 2.4, 8.6 ', 'some lessons')
  local odd = {}
  for i = 1, #ALL, 2 do odd[#odd + 1] = ALL[i] end
  has(lobby(odd), 'Lessons  : 19 of 36 ', 'too many ranges for the line') -- 18, and starter 1.2

  lua('NQ.open()')
  press('1')
  lua([[NQ.push({ t = 'welcome', v = 2 })
    NQ.push({ t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'hardcore', lessons = ... })]],
    { '1.1', '1.2', '2.1', '8.6' })
  has(screen(), 'Lessons   :  1.1-1.2, 2.1, 8.6 ', 'the room shows the common lessons')
  lua('NQ.close()')
  print('PASS duel lessons 2: a short line for many lessons')
end

-- 3) The deck stands for the exercises in the chapter files, and a changed exercise is noticed
do
  local got = lua([[
    local chapters = require('neoquest.arcade.chapters')
    local duel = require('neoquest.arcade.duel')
    local map = assert(duel.load_deck())
    local fixed = 0
    for _, ls in ipairs(chapters.lessons) do
      for i, rep in ipairs(ls.reps or {}) do
        fixed = fixed + 1
        local entry = assert(map[string.format('%s-%02d', ls.id, i)], ls.id .. ' exercise ' .. i .. ' is not in the deck')
        for _, field in ipairs({ 'lines', 'cursor', 'goal', 'solution', 'coach', 'task', 'skill', 'par' }) do
          assert(vim.deep_equal(entry[field], rep[field]), entry.id .. ': another ' .. field)
        end
        assert(entry.lesson == ls.id)
      end
    end
    -- Every part of an exercise counts for the checksum.
    local rep = vim.deepcopy(chapters.lesson_by_id['7.1'].reps[1])
    local sums, n = { [duel.text_checksum(rep)] = true }, 1
    for _, change in ipairs({
      function(r) r.lines[2] = r.lines[2] .. '!' end, function(r) table.insert(r.lines, '') end, function(r) r.cursor = { 1, 1 } end,
      function(r) r.goal = { cursor = { 1, 2 } } end, function(r) r.goal = { lines = r.lines } end, function(r) r.solution = 'x' end,
      function(r) r.coach = 'x' end, function(r) r.task = nil end, function(r) r.par = 99 end, function(r) r.skill = 'x' end,
    }) do
      local other = vim.deepcopy(rep)
      change(other)
      sums[duel.text_checksum(other)], n = true, n + 1
    end
    assert(vim.tbl_count(sums) == n, 'two different exercises have the same checksum')
    -- The same deck with one changed exercise in the chapter file
    local reps = chapters.lesson_by_id['5.1'].reps
    local coach = reps[3].coach
    reps[3].coach = coach .. ' '
    local bad, err = duel.load_deck(vim.fn.getcwd() .. '/link/internal/deck/deck.json')
    reps[3].coach = coach
    return { fixed = fixed, bad = bad ~= nil, err = err }]])
  local fixed = #vim.tbl_filter(function(r) return r.text ~= nil end, deck)
  assert(got.fixed == fixed, got.fixed .. ' exercises in the chapters, ' .. fixed .. ' in the deck')
  assert(not got.bad and got.err == 'deck_corrupt', vim.inspect(got))
  print('PASS duel lessons 3: ' .. fixed .. ' exercises of the deck match the chapter files')
end

-- 4) Every exercise of the deck in one long match, with look-ahead, as two players get it
local function deal(idx, id) lua([[local idx, id = ... NQ.push({ t = 'deal', round = 1, idx = idx, rep = id })]], idx, id) end
local REP = [[
  local rep = require('neoquest.arcade.duel').load_deck()[NQ.state().cur_rep_id]
  local win = vim.api.nvim_get_current_win()
  local cursor = vim.api.nvim_win_get_cursor(win)
  local wanted = {}
  for i, line in ipairs(rep.goal.lines or {}) do
    if #rep.goal.lines == #rep.lines and line ~= rep.lines[i] then wanted[#wanted + 1] = line end
  end
  return { id = rep.id, par = rep.par, solution = rep.solution, coach = rep.coach, task = rep.task, goal = rep.goal, wanted = wanted,
    top = vim.fn.line('w0'), bottom = vim.fn.line('w$'), height = vim.api.nvim_win_get_height(win), at_start = vim.deep_equal(cursor, rep.cursor),
    clipped = NQ.state().clipped_count, mode = vim.api.nvim_get_mode().mode, recording = vim.fn.reg_recording() }]]

local function play_all(ids, look)
  lua('NQ.open()')
  press('1')
  lua('NQ.match("normal", ...)', ALL)
  deal(1, ids[1])
  for i, id in ipairs(ids) do
    if ids[i + 1] then deal(i + 1, ids[i + 1]) end
    settle()
    local rep = lua(REP)
    assert(rep.id == id and rep.at_start and rep.mode == 'n' and rep.recording == '', id .. ' does not start clean: ' .. vim.inspect(rep) .. '\n' .. screen())
    if look then look(rep, id) end
    for _, key in ipairs(keys_of(rep.solution)) do press(key) end
    vim.wait(1000, function() return lua('return (NQ.last("solve") or {}).idx') == i end, 2)
    local solve = lua('return NQ.last("solve")')
    assert(solve and solve.idx == i and solve.rep == id and solve.keys == rep.par,
      string.format('%s: %s should be solved with %d keys, got %s\n%s', id, rep.solution, rep.par, vim.inspect(solve), screen()))
  end
  lua('NQ.close()')
end

do
  local ids = vim.tbl_map(function(r) return r.id end, deck)
  play_all(ids, function(rep, id)
    local s = screen()
    assert(rep.clipped == 0, id .. ': text is cut off\n' .. s)
    assert(rep.height <= 8, id .. ': every screen shows the same 8 lines at most\n' .. s)
    has(s, rep.coach, id)
    lacks(s, 'more lines', id) -- instead of a line of the goal
    for _, line in ipairs(rep.wanted) do has(s, 'WANTED', id) has(s, (line:gsub('\t.*', '')), id) end
    local row = rep.goal.cursor and rep.goal.cursor[1]
    if row and (row < rep.top or row > rep.bottom) then has(s, rep.task and 'target ' or 'target on line ' .. row, id) end
  end)
  print('PASS duel lessons 4: all ' .. #ids .. ' exercises are solved with par keys, and show their goal at 80x24')
end

-- 5) <C-d> and <C-u> go 4 lines on a big screen too
do
  lua('vim.o.columns, vim.o.lines = 160, 50')
  local ids = vim.tbl_map(function(r) return r.id end, vim.tbl_filter(function(r) return r.lesson:match('^6') end, deck))
  play_all(ids, function(rep, id) assert(rep.height <= 8, id .. ': ' .. rep.height .. ' lines') end)
  lua('vim.o.columns, vim.o.lines = 80, 24')
  print('PASS duel lessons 5: Chapter 6 is the same at 160x50')
end

-- 6) What stays on the screen without the coach: the task, and the way to a target out of view
do
  local function look(mode, id, curse)
    lua('NQ.open()')
    press('1')
    lua('NQ.match(...)', mode, ALL)
    lua([[local id, curse = ... NQ.push({ t = 'deal', round = 1, idx = 1, rep = id, curse = curse })]], id, curse)
    settle()
    local s = screen()
    assert(lua('return NQ.state().clipped_count') == 0, s)
    lua('NQ.close()')
    return s
  end
  for _, mode in ipairs({ 'normal', 'hardcore' }) do
    for _, curse in ipairs({ '', 'FOG' }) do
      if mode == 'hardcore' or curse == 'FOG' then
        local where = mode .. ' ' .. curse
        local s = look(mode, '7.1-02', curse)
        has(s, 'Goal: Find the hot tea.', where)
        has(s, '- target below', where)
        lacks(s, 'Type /tea', where)
        s = look(mode, '6.1-09', curse)
        has(s, curse == 'FOG' and '- target below' or '- target on line 24, below', where)
      end
    end
  end
  print('PASS duel lessons 6: the task and the direction of the target stay in Hardcore and under FOG')
end

-- 7) The keys of Duel next to the new ones
do
  local function start(id, energy)
    lua('NQ.open()')
    press('1')
    lua('NQ.match("normal", ...)', ALL)
    deal(1, id)
    lua('NQ.energy(...)', energy)
    settle()
  end
  local function keys() return lua('return NQ.state().rep_keys') end
  local function casts() return lua([[return #vim.tbl_filter(function(m) return m.t == 'cast' end, NQ.sent)]]) end
  local function play(solution) for _, key in ipairs(keys_of(solution)) do press(key) end end
  local function solved() return lua('return (NQ.last("solve") or {}).keys') end

  -- With full energy, digits are still counts, and the spell menu does not count.
  start('8.6-01', 100)
  local rep = lua(REP)
  press('<Tab>')
  has(screen(), 'CAST:', 'Tab opens the spell menu')
  press('1')
  assert(casts() == 1 and keys() == 0, 'Tab and 1 cast FOG without counting: ' .. keys())
  lua('NQ.energy(100)')
  play(rep.solution)
  assert(casts() == 1 and solved() == rep.par, 'the macro needs ' .. rep.par .. ' keys, got ' .. tostring(solved()))
  lua('NQ.close()')

  -- No spell from inside a recording, or the macro would cast it again.
  start('8.6-01', 100)
  press('q', 'a', '<Tab>')
  has(screen(), 'End the recording with q', 'Tab while recording')
  press('1', '<Esc>', 'q')
  assert(casts() == 0)
  press('@', 'a')
  lacks(screen(), 'CAST:', 'a macro with Tab in it')
  assert(casts() == 0)

  -- The end of the match ends the recording, and its keys do nothing on the result screen.
  press('q', 'b')
  assert(lua('return vim.fn.reg_recording()') == 'b')
  lua([[NQ.push({ t = 'match_end', result = 'win', reason = 'ko', match_id = 'm7' })]])
  settle()
  assert(lua('return vim.fn.reg_recording()') == '', 'the recording goes on after the match')
  has(screen(), 'VICTORY!', 'result')
  lua('NQ.close()')

  -- A search may contain the keys of Duel, and Q as an argument is not a forfeit.
  start('7.1-02', 0)
  press('/', 'Q', '1', '<Esc>')
  press('f', 'Q')
  assert(lua('return NQ.state().confirm_forfeit') == false and lua('return NQ.state().screen') == 'match')
  press('Q')
  assert(lua('return NQ.state().confirm_forfeit') == true, 'Q asks before it gives up')
  lua('NQ.close()')
  print('PASS duel lessons 7: spells, macros, counts and searches do not get in each other\'s way')
end

fn.jobstop(chan)
