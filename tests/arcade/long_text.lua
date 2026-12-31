-- Long texts: the size of the edit window, <C-d> and <C-u>, scattered changes, the optional
-- task text, and long key lists on the lesson list.
-- Run via make test-arcade with an isolated user data directory.
-- Keys go through nvim_input to a second Neovim, so they are typed the way a player types them.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local data = vim.env.NQ_TEST_HOME
local SIZES = { { 80, 24 }, { 96, 28 }, { 120, 35 }, { 200, 60 } }

local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
  { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8' } })
assert(chan > 0, 'could not start Neovim')

local function lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
local function settle()
  vim.wait(4, function() return false end, 2)
  if fn.rpcrequest(chan, 'nvim_get_mode').blocking then return end -- half a command, such as g
  lua('vim.wait(1)')
  lua('return 1')
end
local function press(...)
  for _, key in ipairs({ ... }) do
    fn.rpcrequest(chan, 'nvim_input', key)
    settle()
  end
end
local function resize(size)
  fn.rpcrequest(chan, 'nvim_exec_lua', 'vim.o.columns, vim.o.lines = ...', { size[1], size[2] })
  settle()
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
local function has(text, where)
  local s = screen()
  assert(s:find(text, 1, true), where .. ': missing "' .. text .. '" in\n' .. s)
end
local function lacks(text, where)
  local s = screen()
  assert(not s:find(text, 1, true), where .. ': unexpected "' .. text .. '" in\n' .. s)
end
local function line() return lua('return vim.api.nvim_win_get_cursor(0)[1]') end
local function height() return lua('return vim.api.nvim_win_get_height(0)') end
local function close() lua('require("neoquest.arcade.arena").close()') end

lua([[
  vim.o.columns, vim.o.lines = 80, 24
  vim.opt.runtimepath:prepend(...)
  vim.cmd('runtime plugin/neoquest.lua')]], fn.getcwd())

-- Plays one exercise of your own. With hidden, it is the ninth one, whose coach text is hidden.
local function play(rep, hidden)
  local reps = { rep }
  if hidden then
    for i = 1, 10 do
      reps[i] = i < 9 and { lines = { 'a', 'b' }, cursor = { 1, 0 }, solution = 'j', par = 1, skill = 'j', coach = 'x', goal = { cursor = { 2, 0 } } } or rep
    end
  end
  lua([[
    local lesson = require('neoquest.arcade.chapters').lesson_by_id['1.1']
    lesson.rep, lesson.reps = nil, ...
    assert(require('neoquest.arcade.arena').play('1.1', { seed = 1, no_standalone_quit = true }))]], reps)
  settle()
  if hidden then
    for _ = 1, 8 do press('j') end
    assert(lua('return require("neoquest.arcade.arena").debug_state().rep_index') == 9, screen())
  end
end

local function text(n)
  local out = {}
  for i = 1, n do out[i] = string.format('row %02d of the text', i) end
  return out
end
-- edit gets a copy of the text and changes it to the goal
local function edit_rep(lines, edit, more)
  local goal = vim.deepcopy(lines)
  edit(goal)
  return vim.tbl_extend('force', { lines = lines, cursor = { 1, 0 }, solution = 'ddjdd', par = 5, skill = 'j',
    coach = 'Try it.', goal = { lines = goal } }, more or {})
end
local function move_rep(lines, row, more)
  return vim.tbl_extend('force', { lines = lines, cursor = { 1, 0 }, solution = row .. 'G', par = 3, skill = 'j',
    coach = 'Try it.', goal = { cursor = { row, 0 } } }, more or {})
end
local function remove(...)
  local rows = { ... }
  return function(l) for i = #rows, 1, -1 do table.remove(l, rows[i]) end end
end

-- 1) The same window and the same <C-d> and <C-u> on every screen
do
  local function scrolls(where)
    press('g', 'g', '<C-d>')
    assert(line() == 5, string.format('%s: <C-d> from line 1 ends on line %d\n%s', where, line(), screen()))
    press('G', '<C-u>')
    assert(line() == 36, string.format('%s: <C-u> from line 40 ends on line %d\n%s', where, line(), screen()))
  end
  local function four(l) for _, i in ipairs({ 5, 12, 20, 33 }) do l[i] = 'new ' .. i end end
  for i, size in ipairs(SIZES) do
    local where = size[1] .. 'x' .. size[2]
    resize(size)
    -- par is high enough for all the keys below
    for _, rep in ipairs({ move_rep(text(40), 23, { par = 40 }), edit_rep(text(40), four, { par = 40 }) }) do
      local is_edit = rep.goal.lines ~= nil
      -- At 80x24 four lines of the goal take their room from the edit window.
      local function check(at, small)
        local want = is_edit and small and 4 or 8
        assert(height() == want, string.format('%s: the edit window has %d lines, not %d\n%s', at, height(), want, screen()))
        scrolls(at)
      end
      play(rep)
      check(where, i == 1)
      local other = SIZES[i % #SIZES + 1]
      resize(other)
      check(where .. ' resized', other == SIZES[1])
      resize({ 70, 20 }) -- too small: the exercise is paused
      resize(size)
      check(where .. ' after a pause', i == 1)
      close()
    end
  end
  resize({ 120, 35 })
  play(move_rep(text(6), 5))
  assert(height() == 6, 'a short text keeps its own height')
  close()
  print('PASS long text 1: at most 8 lines, and <C-d> and <C-u> move 4 on every screen')
end

-- 2) Scattered changes are all named
do
  local milk = { 'milk', 'old milk', 'eggs', 'old eggs', 'tea' }
  local function both(rep, small, wide, not_there)
    for i, want in ipairs({ small, wide }) do
      resize(i == 1 and SIZES[1] or SIZES[3])
      play(rep)
      for _, t in ipairs(want) do has(t, i == 1 and 'small' or 'wide') end
      for _, t in ipairs(not_there or {}) do lacks(t, i == 1 and 'small' or 'wide') end
      close()
    end
  end
  -- How many lines of the goal next to the buffer are green
  local function green()
    return lua([[
      local rows = {}
      for _, win in ipairs(vim.api.nvim_list_wins()) do
        local buf = vim.api.nvim_win_get_buf(win)
        for _, m in ipairs(vim.api.nvim_buf_get_extmarks(buf, -1, 0, -1, { details = true })) do
          local l = vim.api.nvim_buf_get_lines(buf, m[2], m[2] + 1, false)[1]
          local goal = l:match('  | (.-) *│$') or l:match('  | (.-) *|$')
          if m[4].hl_group == 'NeoQuestArcadeGood' and goal then rows[#rows + 1] = goal end
        end
      end
      return rows]])
  end

  both(edit_rep(milk, remove(2, 4)),
    { 'REMOVE (line 2): old milk', 'REMOVE (line 4): old eggs' }, { 'WANTED RESULT (without lines 2 and 4):' }, { 'WANTED (line' })
  both(edit_rep(milk, remove(2)), { 'REMOVE (line 2): old milk' }, { 'WANTED RESULT (without line 2):' })
  both(edit_rep(milk, remove(2, 3, 4)), { 'REMOVE (line 2):', 'REMOVE (line 3):', 'REMOVE (line 4):' }, { '(without lines 2-4):' })
  both(edit_rep(text(8), remove(1, 3, 4, 5, 8)), {}, { '(without lines 1, 3-5 and 8):' })
  both(edit_rep({ 'one', 'two', 'three' }, function(l) table.insert(l, 2, 'new') table.insert(l, 4, 'more') end),
    { 'ADD (line 2):    new', 'ADD (line 4):    more' }, { 'WANTED RESULT (Normal mode):', '| new', '| more' }, { 'WANTED (line', 'REMOVE' })
  local change_and_remove = edit_rep({ 'one', 'two', 'three', 'four', 'five' }, function(l) l[2] = 'TWO' table.remove(l, 4) end)
  both(change_and_remove, { 'WANTED (line 2): TWO', 'REMOVE (line 4): four' }, { 'WANTED RESULT (without line 4):', '| TWO' }, { 'ADD' })

  play(change_and_remove)
  assert(vim.deep_equal(green(), { 'TWO' }), 'only the changed line is green: ' .. vim.inspect(green()))
  close()

  -- Every line gone, and an empty line gone
  both(edit_rep({ 'a', 'b' }, function(l) l[1] = '' table.remove(l, 2) end, { solution = 'dG' }), { 'WANTED (line 1):' }, { 'WANTED RESULT' })
  both(edit_rep({ 'a', '', 'b' }, remove(2)), { 'REMOVE (line 2):' }, { '(without line 2):' }, { 'WANTED (line' })

  -- As before: moved lines and joined lines
  both(edit_rep({ 'second', 'first', 'third' }, function(l) l[1], l[2] = l[2], l[1] end, { solution = 'ddp' }),
    { 'WANTED (line 1): first', 'WANTED (line 2): second' }, { 'WANTED RESULT (Normal mode):' }, { 'REMOVE', 'ADD' })
  both(edit_rep({ 'left', 'right', 'end' }, function(l) l[1] = 'left right' table.remove(l, 2) end, { solution = 'J' }),
    { 'WANTED (line 1): left right' }, { 'WANTED RESULT (Normal mode):' }, { 'REMOVE' })

  -- A long goal next to the buffer: as many lines as the buffer, from the one before the change
  resize(SIZES[3])
  play(edit_rep(text(40), function(l) l[20] = 'new' table.remove(l, 22) end))
  has('WANTED RESULT (from line 19, without line 22):', 'long goal')
  has('| row 27 of the text', 'long goal')
  lacks('| row 18 of the text', 'long goal')
  lacks('| row 28 of the text', 'long goal')
  close()
  -- Changes too far apart for that are listed below the buffer instead
  play(edit_rep(text(40), function(l) l[3] = 'new three' l[30] = 'new thirty' table.remove(l, 35) end))
  for _, t in ipairs({ 'WANTED (line 3): new three', 'WANTED (L30):    new thirty', 'REMOVE (L35):    row 35' }) do has(t, 'far apart') end
  close()
  -- Removed lines are in the title, however far apart, and the title is never cut off
  for _, size in ipairs({ { 96, 28 }, { 120, 35 } }) do
    resize(size)
    play(edit_rep(text(40), remove(12, 25)))
    has('without lines 12 and 25):', size[1] .. ' columns')
    close()
    play(edit_rep(text(40), remove(12, 18, 25, 31)))
    has('without lines 12, 18, 25 and 31):', size[1] .. ' columns')
    close()
  end
  print('PASS long text 2: every added, changed and removed line is named in both layouts')
end

-- 3) The optional task
do
  for _, size in ipairs({ SIZES[1], SIZES[3] }) do
    resize(size)
    local where = size[1] .. ' columns'
    local task = { task = 'Find the lantern' }
    play(move_rep(text(30), 25, task), true)
    has('Goal: Find the lantern. Press ? for hint.', where)
    has('Vim Arena - target below ', where)
    lacks('line 25', where)
    lacks('L25', where)
    press('G', 'z', 't')
    has('Vim Arena - target above ', where)
    press('?')
    has('Solution: 25G', where)
    close()

    play(edit_rep(text(30), function(l) l[20] = 'new' end, task), true)
    has('Goal: Find the lantern. Press ? for hint.', where)
    has('Edit Buffer - target below ', where)
    lacks('target on line', where)
    press('i')
    has('Goal: Find the lantern. Press ? for hint.', where .. ' in Insert mode')
    press('<Esc>')
    close()

    -- With the coach text on, the task is not needed, but the number stays hidden
    play(move_rep(text(30), 25, task))
    has('Coach: Try it.', where)
    has('Vim Arena - target below ', where)
    lacks('lantern', where)
    close()

    -- Without a task
    play(move_rep(text(30), 25), true)
    has('Goal: Move to "r" (L25, C1). Press ? for hint.', where)
    has('Vim Arena - target on line 25, below ', where)
    close()
    play(edit_rep(text(30), function(l) l[20] = 'new' end), true)
    has('Goal: Match WANTED in Normal mode. (? for hint)', where)
    has('Edit Buffer - target on line 20, below ', where)
    close()
    play(move_rep({ 'one', 'two', '', 'four' }, 3), true)
    has('Goal: Move to the empty line 3. Press ? for hint.', where)
    close()
  end
  print('PASS long text 3: a task replaces the goal text and hides the line number')
end

-- 4) The lesson list with 24 characters of keys
do
  resize(SIZES[1])
  lua([[
    local chapters = require('neoquest.arcade.chapters')
    local keys = { 'gg G <C-d> <C-u> <C-f> {', 'diw ciw daw yiw di" ci" ', '/ n N * #', '. q @ % J ~ <C-a> <C-x> ', 'f F t T ; , 0 ^ $ A I o ' }
    for i, ls in ipairs(chapters.list[2].lessons) do
      ls.name = ('Sixteen letters '):sub(1, 15) .. i
      ls.skills = vim.split(vim.trim(keys[i] or 'x'), ' ')
      if i == 1 then ls.skills[#ls.skills] = '{' end
    end
    chapters.list[1].boss.name = 'Sixteen Letterer'
    chapters.list[2].boss.name = 'Another Sixteen!']])
  local lessons = lua([[return vim.tbl_map(function(ls) return { id = ls.id, name = ls.name, keys = table.concat(ls.skills, ' ') } end,
    require('neoquest.arcade.chapters').list[2].lessons)]])
  assert(#lessons[1].keys == 24, 'the test needs 24 characters, not ' .. #lessons[1].keys)

  -- On the chapter map: up to the first chapter, then down. It works for any number of chapters.
  local function select_chapter(n)
    for _, step in ipairs({ { 'k', 1 }, { 'j', n } }) do
      for _ = 1, 8 do
        if not screen():find('▶ ' .. step[2] .. ' ', 1, true) then press(step[1]) end
      end
    end
    has('▶ ' .. n .. ' ', 'chapter map')
  end

  local function rows(where)
    lua('require("neoquest.arcade.home").open({ instant = true, no_standalone_quit = true })')
    settle()
    press('c')
    select_chapter(2)
    press('<CR>')
    has('CHAPTER 2', where)
    local s = screen()
    local out = {}
    for _, ls in ipairs(lessons) do
      for _, l in ipairs(vim.split(s, '\n')) do if l:find(ls.id .. ' ', 1, true) then out[#out + 1] = l end end
      local l = out[#out] or ''
      assert(l:find(ls.name, 1, true) and l:find('[' .. ls.keys, 1, true), where .. ': the name or the keys are cut off: ' .. l)
    end
    out[#out + 1] = s:match('[^\n]*BOSS[^\n]*')
    for _, l in ipairs(out) do assert(fn.strdisplaywidth(l) == 80 and l:match('│$'), where .. ': ' .. l) end
    lua('require("neoquest.arcade.home").close()')
    return out, s
  end

  local list, s = rows('locked')
  assert(list[1]:find('LOCKED (beat boss 1)', 1, true), s)
  for i = 2, #lessons do assert(list[i]:find('LOCKED (clear previous)', 1, true), s) end
  assert(list[#list]:find('LOCKED (clear all 6)', 1, true), s)

  lua([[
    local store = require('neoquest.arcade.store')
    for c, chapter in ipairs(require('neoquest.arcade.chapters').list) do
      for _, ls in ipairs(chapter.lessons) do
        for _ = 1, c == 1 and 1 or 12 do store.save_round({ lesson = ls.id, ms = 754000, keys = 123, alone = 10, helped = 0 }) end
      end
      for _ = 1, c == 1 and 1 or 12 do store.save_boss({ boss = chapter.boss.id, won = true, shield = 3 }) end
    end]])
  list, s = rows('cleared')
  for i = 1, #lessons do assert(list[i]:find('12x  12m34s / 123 keys', 1, true), s) end
  assert(list[#list]:find('Wins: 12  Shield: 3/3', 1, true), s)
  assert(s:find('3x = cleared 3 times, then your best  ', 1, true), 'the short form is explained\n' .. s)

  -- Chapter 1 has short keys and keeps the long form
  lua('require("neoquest.arcade.home").open({ instant = true, no_standalone_quit = true })')
  settle()
  press('c')
  select_chapter(1)
  press('<CR>')
  has('[j k       ]  Clears: 1   Best 12m34s / 123 keys', 'Chapter 1')
  has('Wins: 1  Best Shield: 3/3', 'Chapter 1')
  print('PASS long text 4: the lesson list has room for 24 characters of keys')
end

fn.jobstop(chan)
