-- Edits that take several steps: key counts, the coach, the layout, and the player's own
-- mappings and options. Run via make test-arcade with an isolated user data directory.
-- Keys go through nvim_input to a second Neovim, so they are typed the way a player types them.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local tmp = vim.env.NQ_TEST_HOME
local repo = fn.getcwd()

-- A copy of the game whose Chapter 2 holds the exercises for this test.
local game = tmp .. '/game'
fn.mkdir(game .. '/scripts', 'p')
for _, dir in ipairs({ 'lua', 'plugin' }) do
  fn.system({ 'cp', '-R', repo .. '/' .. dir, game .. '/' .. dir })
  assert(vim.v.shell_error == 0, 'could not copy ' .. dir)
end
fn.system({ 'cp', repo .. '/scripts/check-chapter.lua', game .. '/scripts/' })
for n = 2, 8 do fn.delete(string.format('%s/lua/neoquest/arcade/chapters/ch%02d.lua', game, n)) end

-- { solution, lines, cursor }
local EXERCISES = {
  { 'A;<Esc>j.', { 'alpha', 'beta' } },
  { 'qaA;<Esc>jq@a', { 'alpha', 'beta' } },
  { '/two<CR>', { 'one', 'two', 'six' } },
  { '/two<CR>n', { 'one', 'two', 'six two' } },
  { 'yyp', { 'one', 'two' } },
  { 'ddp', { 'second', 'first', 'third' } },
  { 'jddkP', { 'oak', 'elm', 'ash' } },
  { 'Vjd', { 'drop', 'drop too', 'keep' } },
  { 'viwd', { 'big red kite' }, { 1, 4 } },
  { '<C-v>jI-<Esc>', { 'milk', 'eggs' } },
  { 'D', { 'keep, drop' }, { 1, 4 } },
  { 'sx<Esc>', { 'bat' } },
  { 'Yp', { 'tik' } },
  { 'xp', { 'hte' } },
  { 'f:', { 'port: 80' } },
  { 'f?', { 'ready? go' } },
  { 'dt:', { 'port: 80' } },
  { 'r:', { 'a-b' }, { 1, 1 } },
  { 'd/two<CR>', { 'one two' } },
  { 'ciwred<Esc>', { 'blue door' } },
  { '"ayyj"ap', { 'one', 'two' } },
  { '>>j.', { 'one', 'two' } },
  { '3G', { 'one', 'two', 'six' } },
  { '*', { 'fig', 'plum', 'fig' } },
  { '%', { '(a + b)' } },
  { 'J', { 'left', 'right' } },
  { '~', { 'anna' } },
  { '<C-a>', { 'port 80' } },
  { 'Rcow<Esc>', { 'pig pen' } },
  { 'Aé<Esc>', { 'caf' } },
  { 'Ared two<Esc>', { 'a ' } },
  { '3dd', { 'a', 'b', 'c', 'd' } },
  { 'dap', { 'a', 'b', 'c', '', 'd' } },
  { '3>>', { 'a', 'b', 'c', 'd' } },
  { 'V2j>', { 'a', 'b', 'c', 'd' } },
}
do
  local reps = {}
  for _, e in ipairs(EXERCISES) do
    reps[#reps + 1] = string.format("      { lines = %s, cursor = %s, solution = '%s', skill = 'A', coach = 'Try it.' },",
      vim.inspect(e[2]):gsub('\n', ' '), vim.inspect(e[3] or { 1, 0 }), e[1])
  end
  local art = "{ 'x', 'x', 'x', 'x' }"
  local phase = "{ label = 'A', skills = { 'A' }, desc = 'x' }"
  fn.writefile(vim.split(table.concat({
    "return { id = 2, name = 'Test', lessons = { { id = '2.1', name = 'Many Steps', desc = 'x', goal_seconds = 1, goal_keys = 1,",
    "    skills = { 'A', '.', 'q', '@', '/', 'n', 'yy', 'p', 'P', 'dd', 'V', 'v', 'd', 'iw', '<C-v>', 'I', 'D', 's', 'Y',",
    "      'x', 'f', 'dt', 'r', 'ciw', '\"', '>>', '5G', 'dap', '>', '*', '%', 'J', '~', '<C-a>', 'R' },",
    '    reps = {', table.concat(reps, '\n'), '    } } },',
    string.format("  boss = { id = 'boss2', name = 'Test Boss', hp = 90, phases = { 60, 30 }, phase_skills = { %s, %s, %s },", phase, phase, phase),
    string.format('    art = { idle = %s, hurt = %s, phase = %s } } }', art, art, art),
  }, '\n'), '\n'), game .. '/lua/neoquest/arcade/chapters/ch02.lua')

  local out = fn.system({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', game .. '/scripts/check-chapter.lua', '2', '--write' })
  assert(out:find('Filled in ' .. #EXERCISES .. ' exercises', 1, true), out)
  for line in out:gmatch('[^\r\n]*FAIL[^\r\n]*') do assert(line:find('goal_keys', 1, true), line) end
end
local exercises = assert(loadfile(game .. '/lua/neoquest/arcade/chapters/ch02.lua'))().lessons[1].reps

-- ------------------------------------------------------------------------
-- A second Neovim to play in
-- ------------------------------------------------------------------------
local function start(before)
  local data = fn.tempname()
  fn.mkdir(data, 'p')
  local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
    { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8', NQ_SENT = data .. '/sent', NQ_SERVER = data .. '/server' } })
  assert(chan > 0, 'could not start Neovim')
  local c = { data = data }
  function c.lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
  function c.blocking() return fn.rpcrequest(chan, 'nvim_get_mode').blocking end
  function c.settle()
    vim.wait(4, function() return false end, 2)
    if c.blocking() then return false end -- half a command, such as f
    c.lua('vim.wait(1)')
    c.lua('return 1')
    return true
  end
  function c.type(keys)
    fn.rpcrequest(chan, 'nvim_input', keys)
    return c.settle()
  end
  -- What is really on the screen, windows on top of each other included
  function c.screen()
    return c.lua([[
      vim.cmd('redraw')
      local out = {}
      for r = 1, vim.o.lines do
        local row = {}
        for col = 1, vim.o.columns do row[col] = vim.fn.screenstring(r, col) end
        out[r] = table.concat(row)
      end
      return table.concat(out, '\n')]])
  end
  function c.state() return c.lua('return require("neoquest.arcade.arena").debug_state()') end
  -- Plays one exercise of your own as lesson 2.1
  function c.play(rep, seed)
    c.lua([[
      local rep, seed = ...
      require('neoquest.arcade.chapters').lesson_by_id['2.1'].reps = rep[1] and rep or { rep }
      assert(require('neoquest.arcade.arena').play('2.1', { seed = seed or 1, no_standalone_quit = true }))]], rep, seed)
    c.settle()
  end
  function c.close() c.lua('require("neoquest.arcade.arena").close()') end
  function c.stop() fn.jobstop(chan) end
  c.lua([[
    vim.o.columns, vim.o.lines = 80, 24
    vim.opt.runtimepath:prepend(...)
    vim.cmd('runtime plugin/neoquest.lua')]], game)
  if before then c.lua(before) end
  return c
end

local function split(solution)
  local out = {}
  for key in solution:gsub('<[^<>]+>', '\1%0\1'):gmatch('[^\1]+') do
    if key:match('^<.+>$') then
      out[#out + 1] = key
    else
      for i = 0, fn.strchars(key) - 1 do out[#out + 1] = fn.strcharpart(key, i, 1) end
    end
  end
  return out
end

local MISTAKES = { 'mistake', 'Wrong', 'From here', 'undo', 'to leave', 'OVER PAR', 'overrun' }
local function assert_no_mistake(c, where)
  local s = c.screen()
  for _, text in ipairs(MISTAKES) do
    assert(not s:find(text, 1, true), where .. ' was called a mistake (' .. text .. '):\n' .. s)
  end
end

local function play_keys(c, solution, where)
  local typed = ''
  for _, key in ipairs(split(solution)) do
    typed = typed .. key
    if c.type(key) then assert_no_mistake(c, where .. ' after ' .. typed) end
  end
end

-- 1) One key at a time, no official solution looks like a mistake, and the count matches par
do
  local want = { ['A;<Esc>j.'] = 5, ['qaA;<Esc>jq@a'] = 9, ['/two<CR>'] = 5 }
  local c = start()
  for _, rep in ipairs(exercises) do
    if want[rep.solution] then assert(rep.par == want[rep.solution], rep.solution .. ' par ' .. rep.par) end
    c.play(rep)
    play_keys(c, rep.solution, rep.solution)
    local st = c.state()
    assert(st.rep_index == 2 and st.crits == 1 and st.combo == 1, rep.solution .. ' must score exactly one crit: ' .. vim.inspect(st) .. c.screen())
    assert(not c.screen():match('[^\n]*$'):find('%S'), rep.solution .. ' left a message for the next exercise')
    assert(st.total_keys == rep.par, string.format('%s counted %d keys, par is %d', rep.solution, st.total_keys, rep.par))
    c.close()
  end
  c.stop()
  print('PASS editing 1: ' .. #exercises .. ' several-step solutions count like par and never look like a mistake')
end

-- 2) Every official Chapter 1 solution in the real arena, one key at a time
do
  local c, reps = start(), 0
  for _, id in ipairs({ '1.1', '1.2', '1.3', '1.4', '1.5', 'boss1' }) do
    for _, seed in ipairs({ 3, 42 }) do
      c.lua('assert(require("neoquest.arcade.arena").play(..., { seed = ' .. seed .. ', no_standalone_quit = true }))', id)
      local par = 0
      for n = 1, 40 do
        local rep = c.lua('return require("neoquest.arcade.arena").current_rep()')
        play_keys(c, rep.solution, id .. ' #' .. n .. ' ' .. rep.solution)
        par = par + rep.par
        reps = reps + 1
        local st = c.state()
        assert(st.total_keys == par and st.crits == n, string.format('%s #%d %s: %d keys, par %d, %d crits', id, n, rep.solution, st.total_keys, par, st.crits))
        if st.showing_result then break end
      end
      assert(c.state().showing_result, id .. ' never finished')
      c.close()
    end
  end
  c.stop()
  print('PASS editing 2: ' .. reps .. ' Chapter 1 solutions count exactly par and never look like a mistake')
end

-- 3) Fast typing: a whole round arrives at once. A replay must not run on into the next exercise.
do
  local c = start()
  local ten, keys, par = {}, {}, 0
  for i = 1, 10 do
    ten[i] = exercises[i]
    keys[i] = exercises[i].solution
    par = par + exercises[i].par
  end
  c.play(ten)
  c.type(table.concat(keys))
  vim.wait(100, function() return false end, 20)
  local st = c.state()
  assert(st.showing_result and st.crits == 10 and st.total_keys == par, 'burst: ' .. vim.inspect(st) .. ' par ' .. par)
  c.close()

  -- The macro ends one move after the text is right. That move belongs to this exercise.
  local rep = { lines = { 'a', 'b', 'c' }, cursor = { 1, 0 }, solution = 'qaA;<Esc>jq@a', par = 9, skill = 'A', coach = 'x',
    goal = { lines = { 'a;', 'b;', 'c' } } }
  for _, one_by_one in ipairs({ true, false }) do
    c.play(rep)
    if one_by_one then play_keys(c, rep.solution, 'macro') else c.type(rep.solution) end
    st = c.state()
    assert(st.rep_index == 2 and st.total_keys == 9 and st.crits == 1, vim.inspect(st))
    assert(vim.deep_equal(c.lua('return vim.api.nvim_win_get_cursor(0)'), { 1, 0 }), 'the macro ran on into the next exercise')
    c.close()
  end
  c.stop()
  print('PASS editing 3: fast typing keeps every key, and a replay never runs into the next exercise')
end

-- 4) Another way to the same goal works and is not called a mistake
do
  local c = start()
  local by_solution = {}
  for _, rep in ipairs(exercises) do by_solution[rep.solution] = rep end
  for _, case in ipairs({
    { 'ddp', 'jddkP' }, { 'ddp', 'yyjpkkdd' }, { 'A;<Esc>j.', 'jA;<Esc>kA;<Esc>' }, { 'yyp', 'Vyp' },
    { 'ciwred<Esc>', 'cwred<Esc>' }, { 'D', 'xxxxxx' }, { '3G', 'jj' }, { 'f:', 'llll' }, { 'viwd', 'diw' },
    { '/two<CR>', 'vj<Esc>' }, { 'Aé<Esc>', 'llaé<Esc>' }, { 'A;<Esc>j.', 'qaA;<Esc>qj@a' },
  }) do
    local rep = by_solution[case[1]]
    c.play(rep)
    play_keys(c, case[2], case[1] .. ' solved with ' .. case[2])
    local st = c.state()
    assert(st.rep_index == 2 and st.total_keys == #split(case[2]), case[2] .. ': ' .. vim.inspect(st) .. c.screen())
    c.close()
  end

  -- Past par the coach says what is still different, without calling it a mistake
  c.play(by_solution['A;<Esc>j.'])
  for _, k in ipairs(split('A,<Esc>jx')) do c.type(k) end
  assert(c.screen():find('Coach: Try it.', 1, true), 'within par there is only the coach text')
  c.type('l') c.type('h')
  assert(c.screen():find('Line 1 is not as wanted yet. Press u to take back a change.', 1, true), c.screen())
  c.close()

  -- Changing text in a movement exercise is still a mistake, and Chapter 1 keeps its own coach
  c.play(by_solution['f:'])
  c.type('x')
  assert(c.screen():find('Line 1 changed by mistake. Press u to undo.', 1, true), c.screen())
  c.close()

  -- While a macro is being recorded the exercise waits for q
  c.play({ lines = { 'a' }, cursor = { 1, 0 }, solution = 'A;<Esc>', par = 3, skill = 'A', coach = 'x', goal = { lines = { 'a;' } } })
  for _, k in ipairs(split('qaA;<Esc>')) do c.type(k) end
  assert(c.state().rep_index == 1 and c.screen():find('Press q to stop recording', 1, true), c.screen())
  c.type('q')
  assert(c.state().rep_index == 2 and c.state().total_keys == 6, vim.inspect(c.state()))
  c.close()

  -- Keys after : never count. ? stays the help key.
  c.play(by_solution['3G'])
  for _, k in ipairs(split(':set<Esc>?')) do c.type(k) end
  assert(c.state().total_keys == 0 and c.screen():find('Solution: 3G', 1, true), c.screen())
  c.close()

  -- The panel keeps up while a search is typed, without waiting for Enter
  c.play(by_solution['/two<CR>'])
  for _, k in ipairs({ '/', 't', 'w' }) do c.type(k) end
  local status = c.lua([[
    local row = {}
    for col = 1, vim.o.columns do row[col] = vim.fn.screenstring(2, col) end
    return table.concat(row)]])
  assert(status:find('Keys 3/5', 1, true), 'the key count waits for the search to end: ' .. status)
  c.type('<Esc>')
  c.close()
  c.stop()
  print('PASS editing 4: other solutions work, and the coach only points out what is still different')
end

-- 5) The player's mappings, abbreviations and options cannot change a lesson, and come back
local HOSTILE = [[
  local map = vim.keymap.set
  map({ 'n', 'x', 'o' }, 'j', 'gjzz')
  map('n', 'jk', '<Cmd>let g:leaked = 1<CR>')
  map('n', 'Y', 'yy', { desc = 'mine' })
  map('n', ';', ':')
  map('n', '<C-a>', 'ggVG')
  map('x', 'I', '<Nop>')
  map('o', 'iw', 'aw')
  map('i', 'jj', '<Esc>')
  map('i', ';', function() return '!!' end, { expr = true, replace_keycodes = false })
  map('i', '<Esc>', 'x<Esc>')
  map('c', 't', 'zz')
  map('c', '<Esc>', '<CR>')
  map('n', '<C-v>', 'V')
  map('n', '<C-w>x', 'dd')
  map('n', 'Zx', 'dd')
  map('n', 'Z', 'dd')
  map('i', '<M-j>', 'gone')
  map('n', '<Plug>(mine)', 'dd')
  map('n', 'g', 'x')
  map('n', 'À', 'x')
  map('l', 'w', 'q')
  vim.cmd('nnoremap <silent> <script> gz :echo 1<CR>')
  vim.cmd('inoreabbrev red green')
  vim.cmd('cnoreabbrev two three')
  vim.api.nvim_create_autocmd({ 'BufEnter', 'InsertEnter' }, { callback = function(ev)
    pcall(map, 'n', 'p', 'P', { buffer = ev.buf })
    pcall(map, 'i', 'r', '((', { buffer = ev.buf })
    pcall(map, 'i', '<C-c>', '??', { buffer = ev.buf })
    pcall(map, 'n', 'x', 'dd')
    vim.cmd('inoreabbrev <buffer> red blue')
  end })
  vim.g.clipboard = { name = 'test', cache_enabled = 0,
    copy = { ['+'] = function() vim.g.copied = 1 end, ['*'] = function() vim.g.copied = 1 end },
    paste = { ['+'] = function() return { { 'system' }, 'v' } end, ['*'] = function() return { { 'system' }, 'v' } end } }
  vim.api.nvim_create_autocmd('TextYankPost', { callback = function() vim.g.yanked = 1 end })
  local o = vim.o
  o.clipboard = 'unnamedplus' o.tildeop = true o.ignorecase = true o.whichwrap = 'b,s,h,l,<,>,[,]' o.virtualedit = 'all'
  o.selection = 'exclusive' o.startofline = true o.wrapscan = false o.magic = false o.scrolloff = 99 o.cmdheight = 2
  o.cpoptions = 'aABceFs' o.backspace = '' o.shiftround = true o.joinspaces = true o.langmap = 'dj,jd' o.keymodel = 'startsel'
  o.selectmode = 'key,cmd' o.iskeyword = '@' o.nrformats = '' o.expandtab = true o.shiftwidth = 2 o.textwidth = 4
  o.formatoptions = 'ta' o.autoindent = false o.matchpairs = '<:>' o.foldmethod = 'indent' o.rightleft = true o.tabstop = 3
  vim.cmd('enew')
]]
local SNAPSHOT = [[
  local maps = vim.list_extend(vim.fn.maplist(), vim.fn.maplist(true))
  for i, m in ipairs(maps) do
    m.callback = m.callback and tostring(m.callback) or nil
    maps[i] = vim.inspect(m)
  end
  table.sort(maps)
  local opts = {}
  for name, info in pairs(vim.api.nvim_get_all_options_info()) do
    local ok, value = pcall(vim.api.nvim_get_option_value, name, { scope = 'global' })
    if ok then opts[name] = tostring(value) end
  end
  for _, name in ipairs({ 'virtualedit', 'scrolloff', 'rightleft', 'foldmethod' }) do opts['local ' .. name] = tostring(vim.wo[name]) end
  opts['local iskeyword'] = vim.bo.iskeyword
  return { maps = maps, opts = opts }]]

local function assert_restored(before, c, where)
  local after = c.lua(SNAPSHOT)
  for name, value in pairs(before.opts) do
    assert(after.opts[name] == value, string.format('%s: option %s was %s, now %s', where, name, value, tostring(after.opts[name])))
  end
  for i = 1, math.max(#before.maps, #after.maps) do
    assert(before.maps[i] == after.maps[i], string.format('%s: mapping changed from %s to %s', where, tostring(before.maps[i]), tostring(after.maps[i])))
  end
end

do
  local c = start(HOSTILE)
  -- The autocommand above maps x for the whole editor as soon as a buffer is entered
  c.lua('vim.cmd("doautocmd BufEnter")')
  local before = c.lua(SNAPSHOT)
  for _, rep in ipairs(exercises) do
    c.play(rep)
    play_keys(c, rep.solution, 'own mappings: ' .. rep.solution)
    local st = c.state()
    assert(st.rep_index == 2 and st.total_keys == rep.par and st.crits == 1, 'own mappings changed ' .. rep.solution .. ': ' .. vim.inspect(st) .. c.screen())
    c.close()
    assert_restored(before, c, rep.solution)
  end
  assert(c.lua('return vim.g.copied == nil and vim.g.yanked == nil and vim.g.leaked == nil'), 'a lesson reached the system clipboard')

  c.lua('require("neoquest.arcade.arena").play("1.1", { seed = 3, no_standalone_quit = true })')
  for _ = 1, 3 do
    local rep = c.lua('return require("neoquest.arcade.arena").current_rep()')
    play_keys(c, rep.solution, '1.1 with own mappings')
  end
  assert(c.state().crits == 3, 'a mapping on j broke lesson 1.1')
  c.type('Q')
  assert(c.lua('return not require("neoquest.arcade.arena").is_open()'), 'Q must still leave')
  assert_restored(before, c, 'Q')

  -- After an error while opening, while playing, and in the function that runs on the way out
  local err = c.lua([[
    local arena, drills = require('neoquest.arcade.arena'), require('neoquest.arcade.drills')
    local rep = drills.rep
    drills.rep = function() error('boom') end
    local ok, err = pcall(arena.play, '1.1', {})
    drills.rep = rep
    assert(not ok)
    arena.play('1.1', { seed = 3, no_standalone_quit = true, on_exit = function() error('bang') end })
    local ok2, err2 = pcall(arena.close)
    assert(not ok2)
    return err .. err2]])
  assert(err:find('boom', 1, true) and err:find('bang', 1, true), err)
  assert_restored(before, c, 'errors')

  c.lua('local d = require("neoquest.arcade.duel") assert(d.open({ nick = "Ann", prompt_nick = false, no_standalone_quit = true })) d.close()')
  assert_restored(before, c, 'Duel')
  c.lua('local h = require("neoquest.arcade.home") h.open({ instant = true, no_standalone_quit = true }) h.close()')
  assert_restored(before, c, 'dashboard')

  -- Settings that a plugin makes late, while the game is open, still reach the player
  c.play(exercises[1])
  c.lua('vim.o.clipboard = "unnamed" vim.keymap.set("n", "j", "3j", { desc = "late" })')
  c.type('A') c.type(';') c.type('<Esc>') c.type('j') c.type('.')
  assert(c.state().rep_index == 2, 'a late mapping changed the lesson')
  c.close()
  assert(c.lua('return vim.o.clipboard == "unnamed" and vim.fn.maparg("j", "n") == "3j" and vim.fn.maparg("j", "x") == "gjzz"'), 'late settings were lost')
  c.stop()
  print('PASS editing 5: own mappings, abbreviations and options cannot change a lesson, and all come back')
end

-- 5b) A plugin that wraps the mapping it finds, the way nvim-cmp does, keeps finding the player's
do
  -- fell_back holds what the plugin would run after its own work
  local WRAPPER = [[
    local function find(lhs)
      for _, m in ipairs(vim.api.nvim_buf_get_keymap(0, 'i')) do if m.lhs == lhs then return m, true end end
      for _, m in ipairs(vim.api.nvim_get_keymap('i')) do if m.lhs == lhs then return m, false end end
      return { rhs = 'nothing' }, false
    end
    function wrap()
      local old, is_local = find('<CR>')
      if old.desc == 'wrapper' then return end
      vim.keymap.set('i', '<CR>', function()
        vim.g.fell_back = old.rhs
        vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes(old.rhs, true, false, true), 'in', true)
      end, { desc = 'wrapper', buffer = is_local })
    end
    function load_wrapper() vim.api.nvim_create_autocmd('InsertEnter', { callback = wrap }) wrap() end]]
  local split_line = { lines = { 'ab' }, cursor = { 1, 0 }, solution = 'a<CR><Esc>', par = 3, skill = 'A', coach = 'x', goal = { lines = { 'a', 'b' } } }
  for _, when in ipairs({ 'before', 'during' }) do
    local c = start('vim.keymap.set("i", "<CR>", "[enter]") vim.cmd("enew")')
    c.lua(WRAPPER)
    if when == 'before' then c.lua('vim.api.nvim_create_autocmd("InsertEnter", { callback = wrap })') end
    c.play({ split_line, split_line, split_line })
    play_keys(c, 'a<CR><Esc>', 'Enter with a wrapper loaded ' .. when)
    if when == 'during' then
      c.type('i')
      c.lua('load_wrapper()')
      c.type('<Esc>')
      c.type('u')
    end
    for _ = 1, 9 do
      if c.state().rep_index == 3 then break end
      c.type('0') c.type('a') c.type('<CR>') c.type('<Esc>')
    end
    assert(c.state().rep_index >= 2 and c.lua('return vim.g.fell_back') == vim.NIL, 'the wrapper took over Enter in a lesson')
    c.close()
    c.type('i') c.type('<CR>') c.type('<Esc>')
    assert(c.lua('return vim.g.fell_back') == '[enter]', when .. ': Enter falls back to ' .. tostring(c.lua('return vim.g.fell_back')))
    assert(c.lua('return vim.api.nvim_get_current_line()') == '[enter]', when .. ': Enter lost what the player mapped it to')
    c.stop()
  end

  -- While the game is open, the player's global mappings are all still there, for every other window
  local c = start(HOSTILE)
  local GLOBAL = [[
    local out = {}
    for _, m in ipairs(vim.list_extend(vim.fn.maplist(), vim.fn.maplist(true))) do
      if m.buffer == 0 then
        m.callback = m.callback and tostring(m.callback) or nil
        out[#out + 1] = vim.inspect(m)
      end
    end
    table.sort(out)
    return out]]
  c.lua('vim.cmd("doautocmd BufEnter")')
  local before = c.lua(GLOBAL)
  c.play(exercises[1])
  assert(vim.deep_equal(before, c.lua(GLOBAL)), 'a global mapping changed when the game opened')
  c.type('A') c.type(';')
  assert(vim.deep_equal(before, c.lua(GLOBAL)), 'a global mapping changed during the game')
  c.type('<M-j>') -- like Neovim without a mapping: <Esc>, then j
  c.type('.')
  assert(c.state().rep_index == 2, 'Alt with a letter must work as if it was not mapped')

  -- The game's own keys still win, and the <Esc> that cancels a search does not run it
  c.play({ lines = { 'one', 'two' }, cursor = { 1, 0 }, solution = 'j', par = 1, skill = 'A', coach = 'x', goal = { cursor = { 2, 0 } } })
  for _, k in ipairs(split('/two<Esc>')) do c.type(k) end
  assert(c.state().rep_index == 1 and vim.deep_equal(c.lua('return vim.api.nvim_win_get_cursor(0)'), { 1, 0 }), '<Esc> ran the search')
  for _, quit in ipairs({ 'ZZ', 'ZQ', '<C-w>c', '<C-w>q' }) do
    if not c.lua('return require("neoquest.arcade.arena").is_open()') then c.play(exercises[1]) end
    for _, k in ipairs(split(quit)) do c.type(k) end
    assert(c.lua('return not require("neoquest.arcade.arena").is_open()'), quit .. ' must leave the game')
  end
  c.stop()
  print("PASS editing 5b: plugins that wrap a mapping still find the player's, and global mappings stay in place")
end

-- 6) The defaults that stay on are the ones that check-chapter.lua plays with
do
  local c = start()
  local y = c.lua('return vim.fn.maparg("Y", "n") .. vim.fn.maparg("<C-u>", "i") .. vim.fn.maparg("<C-w>", "i")')
  c.play(exercises[1])
  assert(c.lua('return vim.fn.maparg("Y", "n") .. vim.fn.maparg("<C-u>", "i") .. vim.fn.maparg("<C-w>", "i")') == y, 'Neovim defaults changed')
  c.stop()
  print("PASS editing 6: Neovim's own Y, <C-u> and <C-w> stay")
end

-- 7) The layout at 80x24
do
  local c = start()
  local function lines(n)
    local out = {}
    for i = 1, n do out[i] = string.format('row %02d of the long list', i) end
    return out
  end
  local function goal(from, edit)
    local out = vim.deepcopy(from)
    edit(out)
    return out
  end
  local function rep_of(from, edit, cursor)
    return { lines = from, cursor = cursor or { 1, 0 }, solution = 'A;<Esc>j.j.', par = 7, skill = 'A', coach = 'Try it.', goal = { lines = goal(from, edit) } }
  end
  for _, size in ipairs({ { 80, 24 }, { 100, 24 }, { 120, 35 }, { 80, 35 } }) do
    c.lua('vim.o.columns, vim.o.lines = ...', size[1], size[2])
    local where = size[1] .. 'x' .. size[2]
    for _, n in ipairs({ 3, 5, 7, 20 }) do
      for _, first in ipairs({ 1, n - 2 }) do
        c.play(rep_of(lines(n), function(l) for i = first, first + 2 do l[i] = 'NEW TEXT ' .. i end end, { first, 0 }))
        local s = c.screen()
        for i = first, first + 2 do assert(s:find('NEW TEXT ' .. i, 1, true), string.format('%s, %d lines: goal line %d is hidden\n%s', where, n, i, s)) end
        assert(s:find(string.format('row %02d', first), 1, true), 'the cursor line must be visible\n' .. s)
        c.close()
      end
    end
    -- Wide text does not fit next to the buffer
    c.play(rep_of({ ('x'):rep(59), 'b', 'c' }, function(l) for i = 1, 3 do l[i] = ('y'):rep(58) .. i end end))
    for i = 1, 3 do assert(c.screen():find(('y'):rep(58) .. i, 1, true), where .. ' cuts wide goal lines\n' .. c.screen()) end
    c.close()
  end

  c.lua('vim.o.columns, vim.o.lines = 80, 24')
  c.play(rep_of({ 'a', 'b' }, function(l) table.insert(l, 2, 'a') end))
  assert(c.screen():find('ADD (line 2): a', 1, true), c.screen())
  c.close()
  c.play(rep_of({ 'keep', 'drop', 'stay' }, function(l) table.remove(l, 2) end))
  assert(c.screen():find('REMOVE (line 2): drop', 1, true), c.screen())
  c.close()
  c.play(rep_of({ 'a', 'b' }, function(l) l[1] = '\ta' end))
  for _, row in ipairs(vim.list_slice(vim.split(c.screen(), '\n'), 1, 23)) do
    assert(fn.strdisplaywidth(row) == 80 and row:match('[│╮╯┤]$'), 'a tab in the goal breaks the frame: ' .. row)
  end
  c.close()

  -- A target out of view: its line number and direction, until it is in view
  c.play({ lines = lines(30), cursor = { 1, 0 }, solution = '25G', par = 3, skill = 'A', coach = 'x', goal = { cursor = { 25, 0 } } })
  assert(c.screen():find('target on line 25, below', 1, true), c.screen())
  c.type('G')
  c.type('gg')
  assert(c.screen():find('target on line 25, below', 1, true), c.screen())
  c.type('18G')
  assert(c.screen():find('target on line 25, below', 1, true), c.screen())
  c.type('zt') -- scrolls without moving the cursor
  assert(not c.screen():find('target on line', 1, true), 'the target is in view now\n' .. c.screen())
  c.close()
  c.play({ lines = lines(30), cursor = { 28, 0 }, solution = 'gg', par = 2, skill = 'A', coach = 'x', goal = { cursor = { 1, 0 } } })
  assert(c.screen():find('target on line 1, above', 1, true), c.screen())
  c.close()
  c.play(rep_of(lines(30), function(l) l[20] = 'new' end))
  assert(c.screen():find('target on line 20, below', 1, true), c.screen())
  c.close()
  c.stop()
  print('PASS editing 7: goals of three changed lines are visible, and a target out of view has a pointer')
end

-- 8) Duel counts, detects and shows the same way
do
  local c = start(HOSTILE)
  local deck = {}
  for i, rep in ipairs(exercises) do
    deck[i] = vim.tbl_extend('force', rep, { id = 't-' .. i, lesson = '1.1', tier = 1, locks = vim.empty_dict() })
  end
  deck[#deck + 1] = { id = 'three', lesson = '1.1', tier = 1, skill = 'A', coach = 'x', par = 7, solution = 'A;<Esc>j.j.', cursor = { 9, 0 },
    lines = { '1', '2', '3', '4', '5', '6', '7', '8', '9', '10', '11' }, goal = { lines = { '1', '2', '3', '4', '5', '6', '7', '8', '9;', '10;', '11;' } }, locks = vim.empty_dict() }
  fn.writefile({ vim.json.encode(deck) }, c.data .. '/deck.json')
  fn.writefile({ '#!/bin/sh', 'read -r target', 'cat "$NQ_SERVER"', 'while IFS= read -r line; do printf \'%s\\n\' "$line" >> "$NQ_SENT"; done' }, c.data .. '/link')
  fn.setfperm(c.data .. '/link', 'rwxr-xr-x')
  local server = {
    { t = 'link', status = 'online', rtt_ms = 3 }, { t = 'welcome', v = 1 },
    { t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'normal', lessons = { '1.1' } },
    { t = 'countdown', round = 1, ms = 10 },
  }
  local before = c.lua(SNAPSHOT)

  for i, rep in ipairs(deck) do
    -- One match for each exercise: deal it as the current one
    local msgs = vim.list_slice(server, 1, 4)
    msgs[5] = { t = 'deal', round = 1, idx = 1, rep = rep.id, par = rep.par }
    msgs[6] = { t = 'state', seq = 5, round = 1, sudden_ms = 42000, incoming = {},
      you = { hp = 88, energy = 0, combo = 0, shields = 3, round_wins = 0 }, foe = { hp = 64, energy = 0, combo = 0, shields = 3, round_wins = 0 } }
    fn.writefile(vim.tbl_map(vim.json.encode, msgs), c.data .. '/server')
    fn.writefile({}, c.data .. '/sent')
    c.lua([[
      local dir = ...
      local duel = require('neoquest.arcade.duel')
      assert(duel.open({ url = 'ws://127.0.0.1:1/v1/duel', nick = 'Ann', link_bin = dir .. '/link', deck_path = dir .. '/deck.json', no_standalone_quit = true }))]], c.data)
    c.type('1')
    assert(vim.wait(4000, function() return (c.lua('return require("neoquest.arcade.duel").debug_state()') or {}).cur_rep_id == rep.id end, 10), 'no match for ' .. rep.solution .. '\n' .. c.screen())
    if rep.id == 'three' then
      local s = c.screen()
      for _, text in ipairs({ '9;', '10;', '11;' }) do assert(s:find(text, 1, true), 'Duel hides ' .. text .. '\n' .. s) end
    end
    play_keys(c, rep.solution, 'Duel ' .. rep.solution)
    local solve
    vim.wait(2000, function()
      for _, line in ipairs(fn.readfile(c.data .. '/sent')) do
        local ok, m = pcall(vim.json.decode, line)
        if ok and m.t == 'solve' then solve = m end
      end
      return solve ~= nil
    end, 10)
    assert(solve and solve.keys == rep.par and solve.rep == rep.id, rep.solution .. ' in Duel: ' .. vim.inspect(solve) .. '\n' .. c.screen())
    assert(vim.tbl_count(solve) == 5, 'the message to the server must not change: ' .. vim.inspect(solve))
    c.lua('require("neoquest.arcade.duel").close()')
    if i % 10 == 0 then assert_restored(before, c, 'Duel match') end
  end
  assert_restored(before, c, 'Duel matches')
  c.stop()
  print('PASS editing 8: Duel counts the same keys and shows three changed lines')
end

-- 9) Before Neovim 0.10, every way in explains itself and opens nothing
do
  local c = start()
  local got = c.lua([[
    local has, notes, wins = vim.fn.has, {}, #vim.api.nvim_list_wins()
    vim.fn.has = function(f) if f == 'nvim-0.10' then return 0 end return has(f) end
    vim.notify = function(msg) notes[#notes + 1] = msg end
    for _, standalone in ipairs({ false, true }) do
      vim.g.neoquest_standalone = standalone or nil
      assert(require('neoquest.arcade').open() == false)
      assert(require('neoquest.arcade.home').open() == false)
      assert(require('neoquest.arcade.arena').play('1.1') == false)
      assert(require('neoquest.arcade.duel').open() == false)
    end
    assert(#vim.api.nvim_list_wins() == wins)
    return notes]])
  assert(#got == 8, vim.inspect(got))
  for _, msg in ipairs(got) do
    for _, text in ipairs({ '0.10', 'which keys you typed', ':NeoQuest' }) do assert(msg:find(text, 1, true), msg) end
  end
  c.stop()
  print('PASS editing 9: an older Neovim gets the reason and a way to Vim RPG')
end
