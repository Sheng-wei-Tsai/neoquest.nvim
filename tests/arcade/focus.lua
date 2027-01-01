-- While the game is open, no key the player types may reach their own files, and afterwards their
-- Neovim is as it was. Run via make test-arcade with an isolated user data directory.
-- Keys go through nvim_input to a second Neovim that has three real files open behind the game.
assert(vim.env.NQ_TEST_HOME and vim.env.NQ_TEST_HOME == vim.env.XDG_DATA_HOME,
  'Run via make test-arcade with isolated NQ_TEST_HOME == XDG_DATA_HOME')

local fn = vim.fn
local repo = fn.getcwd()
local has_bracket_maps = fn.has('nvim-0.11') == 1

local TEXT = { 'abcdefghijklmnopqrstuvwxyz', 'second line', 'third line' }

-- a.txt and b.txt share the first tab, c.txt is in the second. The cursor is in a.txt, which has an
-- unsaved change and an undo history.
local SETUP = [[
  local dir = ...
  vim.o.columns, vim.o.lines = 80, 24
  for _, name in ipairs({ 'a', 'b', 'c' }) do
    local lines = {}
    for i = 1, 60 do lines[i] = name .. ' line ' .. i end
    vim.fn.writefile(lines, dir .. '/' .. name .. '.txt')
  end
  vim.cmd('cd ' .. dir)
  vim.cmd('edit c.txt | 7 | mark C | edit b.txt | 9 | mark B | edit a.txt | 5 | mark A')
  for _, cmd in ipairs({ 'normal! 20Gdd30Gx', 'normal! u', 'belowright split b.txt', 'normal! 12G', 'tabnew c.txt', 'normal! 40G',
    'tabprevious', 'wincmd k' }) do vim.cmd(cmd) end

  vim.g.seen = {}
  vim.api.nvim_create_autocmd({ 'WinEnter', 'WinLeave', 'WinNew', 'WinClosed', 'BufEnter', 'BufLeave', 'BufWinEnter', 'TabEnter',
    'TabLeave', 'TabNew', 'OptionSet' }, { callback = function(ev)
    if ev.event == 'OptionSet' and ev.match ~= 'winfixbuf' then return end -- the game draws with 'modifiable'
    local seen = vim.g.seen
    seen[#seen + 1] = ev.event
    vim.g.seen = seen
  end })
  -- A common setup that goes wrong when a plugin sees a window entered but never left
  vim.api.nvim_create_autocmd('WinEnter', { callback = function() vim.w.lit = 1 end })
  vim.api.nvim_create_autocmd('WinLeave', { callback = function() vim.w.lit = nil end })
  vim.w.lit = 1
  -- The player's own keys for the same things
  vim.keymap.set('n', '<Tab>', '<Cmd>bnext<CR>')
  vim.keymap.set('n', '<C-l>', '<C-w>l')
  vim.keymap.set('n', '<C-k>', '<C-w>k')
]]

-- Everything of the player that a key could change. in_game leaves out what the game holds for now.
local SNAPSHOT = [[
  local in_game = ...
  local api, fn = vim.api, vim.fn
  local out = {}
  for t, tab in ipairs(api.nvim_list_tabpages()) do
    for _, w in ipairs(api.nvim_tabpage_list_wins(tab)) do
      if api.nvim_win_get_config(w).relative == '' then
        local jumps = fn.getjumplist(w)
        out['window ' .. t .. '.' .. w] = {
          buf = api.nvim_win_get_buf(w), cursor = api.nvim_win_get_cursor(w), jumps = jumps, lit = vim.w[w].lit,
          alternate = api.nvim_win_call(w, function() return fn.expand('#') end), fixed = vim.wo[w].winfixbuf,
          view = not in_game and api.nvim_win_call(w, fn.winsaveview) or nil,
          size = not in_game and { api.nvim_win_get_width(w), api.nvim_win_get_height(w) } or nil,
        }
        if in_game then out['window ' .. t .. '.' .. w].lit = nil end
      elseif not in_game then
        out['float ' .. w] = true
      end
    end
  end
  for _, b in ipairs(api.nvim_list_bufs()) do
    local name = api.nvim_buf_get_name(b)
    if vim.bo[b].buftype ~= 'nofile' or not in_game then
      out['buffer ' .. b] = { name = name, tick = api.nvim_buf_get_changedtick(b), modified = vim.bo[b].modified,
        listed = vim.bo[b].buflisted, lines = api.nvim_buf_get_lines(b, 0, -1, false),
        undo = api.nvim_buf_is_loaded(b) and api.nvim_buf_call(b, function() return fn.undotree().seq_cur end) or 0 }
    end
  end
  for _, name in ipairs({ 'a', 'b', 'c' }) do out['file ' .. name] = fn.readfile(name .. '.txt') end
  if not in_game then
    out.current = { api.nvim_get_current_tabpage(), api.nvim_get_current_win(), fn.winnr('#'), fn.tabpagenr('#') }
    out.layout = fn.winlayout()
    out.marks = fn.getmarklist()
    out.cedit = vim.o.cedit
    out.tabline = vim.o.showtabline
  end
  return out]]

local function same(before, after, where)
  for _, key in ipairs(vim.tbl_keys(vim.tbl_extend('keep', {}, before, after))) do
    if not vim.deep_equal(before[key], after[key]) then
      error(string.format('%s: %s was\n%s\nnow\n%s', where, key, vim.inspect(before[key]), vim.inspect(after[key])), 0)
    end
  end
end

local function start(standalone)
  local data = fn.tempname()
  fn.mkdir(data, 'p')
  data = vim.uv.fs_realpath(data)
  local chan = fn.jobstart({ vim.v.progpath, '--embed', '--headless', '-u', 'NONE', '-i', 'NONE', '-n' },
    { rpc = true, env = { XDG_DATA_HOME = data, HOME = data, LANG = 'en_US.UTF-8', NQ_SENT = data .. '/sent', NQ_SERVER = data .. '/server' } })
  assert(chan > 0, 'could not start Neovim')
  local c = { data = data }
  function c.lua(code, ...) return fn.rpcrequest(chan, 'nvim_exec_lua', code, { ... }) end
  function c.mode() return fn.rpcrequest(chan, 'nvim_get_mode') end
  function c.settle()
    vim.wait(4, function() return false end, 2)
    if c.mode().blocking then return false end
    c.lua('vim.wait(1)')
    return true
  end
  function c.type(keys)
    fn.rpcrequest(chan, 'nvim_input', (keys:gsub('<lt>', '<LT>')))
    return c.settle()
  end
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
  function c.stop() fn.jobstop(chan) end
  c.lua('vim.opt.runtimepath:prepend(...) vim.cmd("runtime plugin/neoquest.lua")', repo)
  if standalone then
    c.lua('vim.o.columns, vim.o.lines = 80, 24')
  else
    c.lua(SETUP, data)
    -- For @: in the game. Twice, so the cursor is back where it was.
    c.type(':wincmd w<CR>:wincmd w<CR>')
    c.lua('vim.api.nvim_echo({ { "" } }, false, {})')
  end
  return c
end

local PAR = 100000
local REP = { lines = TEXT, cursor = { 1, 4 }, solution = 'Gx', par = PAR, skill = 'A', coach = 'x', goal = { lines = { 'never' } } }

local OPEN = {
  dashboard = function(c)
    c.lua('assert(require("neoquest.arcade.home").open({ instant = true, no_standalone_quit = true }))')
  end,
  lesson = function(c)
    c.lua([[
      require('neoquest.arcade.chapters').lesson_by_id['1.1'].rep = function() return vim.deepcopy(NQ_REP) end
      assert(require('neoquest.arcade.arena').play('1.1', { seed = 1, no_standalone_quit = true }))]])
  end,
  lobby = function(c)
    c.lua('assert(require("neoquest.arcade.duel").open({ nick = "Ann", prompt_nick = false, no_standalone_quit = true }))')
  end,
  fight = function(c)
    local rep = vim.tbl_extend('force', REP, { id = 't-1', lesson = '1.1', tier = 1, locks = vim.empty_dict() })
    fn.writefile({ vim.json.encode({ rep }) }, c.data .. '/deck.json')
    fn.writefile(vim.tbl_map(vim.json.encode, {
      { t = 'link', status = 'online', rtt_ms = 3 }, { t = 'welcome', v = 2 },
      { t = 'room', code = 'XK7F2A', token = 'tok1234567890123456', you = 0, players = { 'Ann', 'Ben' }, mode = 'normal', lessons = { '1.1' } },
      { t = 'countdown', round = 1, ms = 10 },
      { t = 'deal', round = 1, idx = 1, rep = 't-1', par = PAR },
    }), c.data .. '/server')
    fn.writefile({ '#!/bin/sh', 'read -r target', 'cat "$NQ_SERVER"',
      'while [ ! -f "$HOME/more" ]; do sleep 0.02; done; cat "$HOME/more"', 'while IFS= read -r line; do :; done' }, c.data .. '/link')
    fn.setfperm(c.data .. '/link', 'rwxr-xr-x')
    c.lua([[
      local dir = ...
      assert(require('neoquest.arcade.duel').open({ url = 'ws://127.0.0.1:1/v1/duel', nick = 'Ann', link_bin = dir .. '/link',
        deck_path = dir .. '/deck.json', no_standalone_quit = true }))]], c.data)
    c.type('1')
    assert(vim.wait(4000, function() return c.lua('return (require("neoquest.arcade.duel").debug_state() or {}).cur_rep_id') == 't-1' end, 10),
      'no match\n' .. c.screen())
  end,
}
local MODULE = { dashboard = 'home', lesson = 'arena', lobby = 'duel', fight = 'duel' }
local EDITS = { lesson = true, fight = true }

local function open(c, screen)
  c.lua('NQ_REP = ...', REP)
  OPEN[screen](c)
  c.settle()
end
local function is_open(c, screen) return c.lua('return require("neoquest.arcade." .. ...).is_open()', MODULE[screen]) end
local function close(c, screen) c.lua('require("neoquest.arcade." .. ...).close()', MODULE[screen]) c.settle() end

local KEYS = {
  -- windows
  '<C-w>w', '<C-w><C-w>', '<C-w>W', '<C-w>p', '<C-w>j', '<C-w>k', '<C-w>t', '<C-w>b', '<C-w>2w', '2<C-w>w', '<C-w>s', '<C-w>v', '<C-w>n',
  '<C-w>H', '<C-w>T', '<C-w>o', '<C-w>x', '<C-w>r', '<C-w>=', '<C-w>^', '<C-w>f', '<C-w>]', '<C-w>d', '<C-w>P', '<C-w><Down>', '<C-w><Esc>',
  -- tabs
  '<C-w>gt', '<C-w>gT', '<C-w>g<Tab>', 'gt', 'gT', '2gt', 'g<Tab>', '<C-PageDown>', '<C-PageUp>',
  -- buffers, marks and jumps
  '<C-o>', '3<C-o>', '<C-^>', "'B", '`B', "'C", '`C', "'Z", 'gf', 'K', '<F1>', '<Help>', 'ZR', 'zg', 'zug', 'zW', '<C-l>', '<C-k>', '<Tab>',
  -- the command-line window
  'q:', 'q/', 'q?', ':<C-f><Esc>', '/<C-f><Esc>',
  -- commands
  ':bnext<CR>', ':bnext!<CR>', ':b1<CR>', ':b!1<CR>', ':e b.txt<CR>', ':e! b.txt<CR>', ':tabnext<CR>', ':wincmd w<CR>', ':wincmd H<CR>',
  ':split<CR>', ':new<CR>', ':vnew<CR>', ':tabnew<CR>', ':help<CR>', ':terminal<CR>', ':only<CR>', ':tabonly<CR>', ':bd 2<CR>', ':%bd!<CR>',
  ':wa<CR>', ':w! b.txt<CR>', ':bnext<C-j>', ':s/zz/y/e|bnext<CR>', ':normal! \22\23w<CR>', ':normal! \22\23n<CR>',
  ':sil! tab split<CR>', ':windo d<CR>', ':bufdo d<CR>', ':!rm b.txt<CR>', ':cq<CR>', '@:', 'gQ',
}
if has_bracket_maps then vim.list_extend(KEYS, { ']b', '[b', ']B', '[B', ']q', ']t', ']a' }) end

-- What the player's autocommands may see for a blocked key: nothing, except for these
local MAY_ENTER = { ['q:'] = true, ['q/'] = true, ['q?'] = true }

local failures = {}
local function check(where, f)
  local ok, err = pcall(f)
  if not ok then failures[#failures + 1] = where .. ': ' .. tostring(err) end
  return ok
end

local function reset_text(c)
  c.lua([[
    vim.api.nvim_buf_set_lines(0, 0, -1, false, ...)
    vim.api.nvim_win_set_cursor(0, { 1, 4 })
    vim.g.seen = {}]], TEXT)
  c.settle()
end

-- Types prefix and key, then xx, which must land in the exercise in the mode it was in.
local function press(c, screen, prefix, key, mode, before)
  local where = screen .. ' ' .. prefix .. key
  if EDITS[screen] then reset_text(c) else c.lua('vim.g.seen = {}') end
  local buf, win = unpack(c.lua('return { vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win() }'))
  c.type(prefix .. key)
  if key == 'q:' or key == 'q/' or key == 'q?' or key == 'gQ' then c.settle() end
  local m = c.mode()
  assert(not m.blocking, where .. ' waits for a key in mode ' .. m.mode)
  assert(is_open(c, screen), where .. ' closed the game')
  assert(m.mode == mode, where .. ' went on in mode ' .. m.mode)
  assert(vim.deep_equal(c.lua('return { vim.api.nvim_get_current_buf(), vim.api.nvim_get_current_win() }'), { buf, win }), where .. ' left the game')
  local last = c.lua([[
    vim.cmd('redraw')
    local row = {}
    for col = 1, vim.o.columns do row[col] = vim.fn.screenstring(vim.o.lines, col) end
    return table.concat(row)]])
  assert(not last:find('%S'), where .. ' left text: ' .. last)
  if not MAY_ENTER[key] then
    local seen = c.lua('return vim.g.seen')
    assert(#seen == 0, where .. ' was seen by the autocommands: ' .. table.concat(seen, ' '))
  end
  -- All at once, so nothing can run between the key and xx
  if EDITS[screen] and mode == 'n' then
    reset_text(c)
    c.type(prefix .. key .. 'xx')
    assert(c.lua('return vim.api.nvim_get_current_line()') == 'abcdghijklmnopqrstuvwxyz',
      where .. 'xx gave ' .. c.lua('return vim.api.nvim_get_current_line()'))
  else
    c.type('xx')
    local want = ({ v = TEXT[1]:gsub('ef', ''), i = 'abcdxxefghijklmnopqrstuvwxyz', R = 'abcdxxghijklmnopqrstuvwxyz' })[mode]
    if EDITS[screen] then
      local got = c.lua('return vim.api.nvim_get_current_line()')
      assert(got == (mode == 'v' and 'abcdghijklmnopqrstuvwxyz' or want), where .. 'xx gave ' .. got)
    end
  end
  c.type(mode == 'n' and '' or '<Esc>')
  same(before, c.lua(SNAPSHOT, true), where)
end

-- One process for each screen, all at the same time
local ONLY = vim.env.NQ_FOCUS_SCREEN
if not ONLY then
  local codes, output = {}, {}
  for i, screen in ipairs({ 'dashboard', 'lesson', 'lobby', 'fight', 'leaving', 'plugins', 'together' }) do
    local function keep(_, data) output[i] = (output[i] or '') .. table.concat(data, '\n') end
    fn.jobstart({ vim.v.progpath, '--headless', '-u', 'NONE', '-i', 'NONE', '-n', '-l', 'tests/arcade/focus.lua' },
      { env = { NQ_FOCUS_SCREEN = screen }, on_stdout = keep, on_stderr = keep,
        on_exit = function(_, code) codes[i] = code end })
  end
  vim.wait(100000, function() return vim.tbl_count(codes) == 7 end, 20)
  vim.wait(50, function() return false end)
  for i = 1, 7 do
    local code = codes[i] or 'nothing, it hangs'
    print(vim.trim(output[i] or ''))
    if code ~= 0 then failures[#failures + 1] = 'screen ' .. i .. ' exited with ' .. code end
  end
end

for _, screen in ipairs({ OPEN[ONLY] and ONLY }) do
  local c = start()
  local before = c.lua(SNAPSHOT)
  local inside
  local function again()
    if c.mode().mode ~= 'gone' then
      open(c, screen)
      inside = c.lua(SNAPSHOT, true)
    end
  end
  again()
  local count = 0
  local function try(prefix, key, mode)
    count = count + 1
    if not check('KEY', function() press(c, screen, prefix, key, mode, inside) end) then
      pcall(c.stop)
      c = start()
      before = c.lua(SNAPSHOT)
      again()
    end
  end
  for _, key in ipairs(KEYS) do
    -- These are keys of the game: g and q on the dashboard, q in the lobby, Tab in a fight
    if not (screen == 'dashboard' and key:find('^2?[gq]') or screen == 'lobby' and key:find('^q')
        or screen == 'fight' and key == '<Tab>') then try('', key, 'n') end
  end
  if EDITS[screen] then
    for _, key in ipairs(KEYS) do
      -- : leaves Visual mode by itself, and in Visual mode these do something else
      if key ~= '<Tab>' and not (key:find('^[:@\'`/q]') or key:find('[fK]$') or key == 'gQ') then try('v', key, 'v') end
      -- After an error in <C-o>, Neovim itself waits up to 4 seconds, so one mark and one mapping are enough.
      if key ~= '<Tab>' and not key:find('^[qg@`%]%[]') and key ~= "'C" and key ~= "'Z" or key:find('^g[tT]$') or key == ']b' then try('i<C-o>', key, 'i') end
    end
    for _, key in ipairs({ '<C-w>w', 'gt', '<C-o>', ':bnext<CR>' }) do try('i<C-Bslash><C-o>', key, 'i') end
    for _, key in ipairs({ '<C-PageDown>', '<C-PageUp>', '<F1>', '<Help>' }) do try('i', key, 'i') end
    -- Neovim 0.10 opens the command-line window in Insert or Replace mode here, where :quit alone does not close it.
    for _, key in ipairs({ 'q:', 'q/', 'q?' }) do try('i<C-o>', key, 'i') try('R<C-o>', key, 'R') end
  end
  check(screen .. ' closes', function()
    close(c, screen)
    same(before, c.lua(SNAPSHOT), screen .. ' after the game')
  end)
  c.stop()
  print(string.format('%s focus: %d keys on the %s', #failures == 0 and 'PASS' or 'DONE', count, screen))
end
-- The rest types one thing after another in a single game.
local function current(c) return c.lua('return vim.api.nvim_get_current_win()') end
local function line(c) return c.lua('return vim.api.nvim_get_current_line()') end
local function lesson(before_open)
  local c = start()
  if before_open then c.lua(before_open) end
  local before = c.lua(SNAPSHOT)
  open(c, 'lesson')
  reset_text(c)
  return c, before
end

if ONLY == 'leaving' then
  -- The keys that leave still do, from every screen, and the player gets everything back
  for _, screen in ipairs({ 'dashboard', 'lesson', 'lobby', 'fight' }) do
    local c = start()
    local before = c.lua(SNAPSHOT)
    for _, key in ipairs({ ':q<CR>', ':q!<CR>', ':quita<CR>', ':q<C-j>', 'ZZ', 'ZQ', '<C-w>c', '<C-w>q', '<C-w><C-q>' }) do
      check('LEAVE', function()
        open(c, screen)
        c.type(key)
        if screen == 'fight' then
          assert(c.lua('return require("neoquest.arcade.duel").debug_state().confirm_forfeit'), key .. ' must ask before it gives up a match')
          close(c, screen)
        end
        c.settle()
        assert(not is_open(c, screen), key .. ' must leave the ' .. screen)
        same(before, c.lua(SNAPSHOT), screen .. ' left with ' .. key)
      end)
    end
    c.stop()
  end

  -- Neovim must not go back to Insert or Replace mode in the player's file
  for _, screen in ipairs({ 'lesson', 'fight' }) do
    local c = start()
    local before = c.lua(SNAPSHOT)
    for _, prefix in ipairs({ 'i<C-o>', 'R<C-o>', 'v' }) do
      for _, key in ipairs({ ':q<CR>', ':qa<CR>', 'ZZ', 'ZQ', '<C-w>c', 'Q' }) do
        if not (prefix == 'v' and key:sub(1, 1) == ':') then
          check('LEAVE', function()
            open(c, screen)
            c.type(prefix)
            c.type(key)
            if screen == 'fight' then close(c, screen) end
            c.settle()
            assert(not is_open(c, screen), prefix .. key .. ' must leave the ' .. screen)
            assert(c.mode().mode == 'n', prefix .. key .. ' leaves the player in mode ' .. c.mode().mode)
            c.type('l')
            c.type('h')
            same(before, c.lua(SNAPSHOT), screen .. ' left with ' .. prefix .. key)
          end)
        end
      end
    end
    -- One key after the other, <C-c> interrupts Neovim while it waits for the key after <C-w>
    check('LEAVE', function()
      open(c, screen)
      c.type('<C-w>')
      vim.wait(30, function() return false end)
      c.type('<C-c>')
      vim.wait(30, function() return false end)
      if screen == 'fight' then
        assert(c.lua('return require("neoquest.arcade.duel").debug_state().confirm_forfeit'), '<C-w> <C-c> must ask first')
        close(c, screen)
      end
      assert(not is_open(c, screen), '<C-w> <C-c> must leave the ' .. screen)
      same(before, c.lua(SNAPSHOT), screen .. ' left with <C-w> <C-c>')
    end)
    -- Insert mode works as usual afterwards
    c.type('iab')
    assert(c.mode().mode == 'i' and line(c):sub(1, 2) == 'ab', 'Insert mode ends by itself after the game')
    c.stop()
  end

  -- A lesson and a match that end by themselves
  check('ENDS', function()
    local c, before = lesson()
    c.lua('NQ_REP.goal = { cursor = { 1, 5 } } NQ_REP.mark = { 1, 5 }')
    -- The last key ends the lesson, and the player has already typed on
    for _, more in ipairs({ '', 'iab', 'R', 'v', 'i<C-o>', 'A', ':', '/', 'd' }) do
      close(c, 'lesson')
      c.lua('require("neoquest.arcade.arena").play("1.1", { seed = 1, no_standalone_quit = true })')
      c.type(('l'):rep(9))
      c.type('i<Esc>ll' .. more)
      assert(c.mode().blocking or c.lua('return require("neoquest.arcade.arena").debug_state().showing_result'), 'the lesson must end before ' .. more)
      if c.mode().blocking then c.type('<Esc>') end
      close(c, 'lesson')
      assert(c.mode().mode == 'n', 'l' .. more .. ' leaves the player in mode ' .. c.mode().mode)
      same(before, c.lua(SNAPSHOT), 'after l' .. more)
    end
    c.stop()
  end)
  local modes = { 'i', 'iab', 'R', 'v', 'i<C-o>', 'R<C-o>', 'i<C-o>v', ':', ':bn', '/ab', 'i<C-o>/ab', 'd', '<C-w>', 'i<C-r>' }
  local ends = { { t = 'countdown', round = 2, ms = 3000 }, { t = 'match_end', winner = 'foe', reason = 'forfeit' } }
  for _, message in ipairs(ends) do
    local c = start()
    local before = c.lua(SNAPSHOT)
    for _, keys in ipairs(modes) do
      check('ENDS', function()
        fn.delete(c.data .. '/more')
        open(c, 'fight')
        c.type(keys)
        fn.writefile({ vim.json.encode(message) }, c.data .. '/more')
        vim.wait(120, function() return false end)
        local where = keys .. ' when a ' .. message.t .. ' arrives'
        if c.mode().blocking then c.type('l') c.settle() vim.wait(30, function() return false end) end
        assert(c.lua('return require("neoquest.arcade.duel").debug_state().screen') ~= 'match', where .. ': still in the match')
        assert(c.mode().mode == 'n', where .. ': mode ' .. c.mode().mode)
        assert(c.lua('return vim.api.nvim_win_get_config(0).relative') == 'editor', where .. ': the cursor is not in the game')
        close(c, 'fight')
        assert(c.mode().mode == 'n', where .. ': mode ' .. c.mode().mode .. ' after the game')
        c.type('l')
        c.type('h')
        same(before, c.lua(SNAPSHOT), where)
        c.type('i')
        assert(c.mode().mode == 'i', where .. ': the next Insert mode ends by itself')
        c.type('<Esc>')
      end)
    end
    c.stop()
  end

  check('ROUND TRIP', function()
    -- Dashboard, lesson, dashboard, Duel, dashboard, and out
    local c = start()
    local before = c.lua(SNAPSHOT)
    c.lua('NQ_REP = ... require("neoquest.arcade.chapters").lesson_by_id["1.1"].rep = function() return vim.deepcopy(NQ_REP) end', REP)
    OPEN.dashboard(c)
    c.type('<CR>')
    assert(is_open(c, 'lesson'), 'Enter must open the lesson\n' .. c.screen())
    c.type('xx')
    assert(line(c) == 'abcdghijklmnopqrstuvwxyz', line(c))
    c.type('<C-w>wgt')
    c.type('Q')
    assert(is_open(c, 'dashboard'), 'Q must go back to the dashboard')
    c.type('d')
    assert(is_open(c, 'lobby'), 'd must open Duel')
    c.type('<C-w>w')
    c.type('q')
    assert(is_open(c, 'dashboard'), 'q must go back to the dashboard')
    c.type('q')
    assert(not is_open(c, 'dashboard'), 'q must leave')
    same(before, c.lua(SNAPSHOT), 'after a round trip')
    c.stop()
  end)

  check('RESULT AND PAUSE', function()
    local c, before = lesson()
    c.lua('vim.o.columns = 60 vim.cmd("doautocmd VimResized")')
    c.type('<C-w>wgt<C-o>xx')
    c.lua('vim.o.columns = 80 vim.cmd("doautocmd VimResized")')
    assert(is_open(c, 'lesson') and line(c) == TEXT[1], 'the exercise must be as it was after a pause')
    c.lua('NQ_REP.goal = { cursor = { 1, 5 } } NQ_REP.mark = { 1, 5 }')
    close(c, 'lesson')
    c.lua('require("neoquest.arcade.arena").play("1.1", { seed = 1, no_standalone_quit = true })')
    c.type(('l'):rep(10))
    assert(c.lua('return require("neoquest.arcade.arena").debug_state().showing_result'), c.screen())
    local win = current(c)
    c.type("<C-w>wgt<C-^>'B<Tab>xx")
    assert(current(c) == win, 'the result screen lost the cursor')
    close(c, 'lesson')
    same(before, c.lua(SNAPSHOT), 'after the result screen')
    c.stop()
  end)

  check('COUNTDOWN', function()
    -- Before round 2 the cursor waited in the player's file
    local c = start()
    local before = c.lua(SNAPSHOT)
    c.lua('NQ_REP = ...', REP)
    local server = fn.writefile
    fn.writefile = function(lines, path)
      if path:find('/server$') then
        lines = vim.list_extend(vim.deepcopy(lines), { vim.json.encode({ t = 'countdown', round = 2, ms = 3000 }) })
        fn.writefile = server
      end
      return server(lines, path)
    end
    local link_wait = vim.wait
    vim.wait = function(ms, cond, step) -- the deal is over before anyone could look at it
      if ms == 4000 then
        return link_wait(ms, function() return (c.lua('return (require("neoquest.arcade.duel").debug_state() or {}).screen')) == 'countdown' end, step)
      end
      return link_wait(ms, cond, step)
    end
    local ok, err = pcall(OPEN.fight, c)
    vim.wait, fn.writefile = link_wait, server
    assert(ok, err)
    c.settle()
    c.type('xx<C-w>wxx')
    assert(c.lua('return vim.api.nvim_win_get_config(0).relative') == 'editor', 'the cursor is not in the game')
    close(c, 'fight')
    same(before, c.lua(SNAPSHOT), 'after a countdown')
    c.stop()
  end)

  check('ERROR', function()
    local c = start()
    local before = c.lua(SNAPSHOT)
    c.lua([[
      local arena, drills = require('neoquest.arcade.arena'), require('neoquest.arcade.drills')
      local rep = drills.rep
      drills.rep = function() error('boom') end
      assert(not pcall(arena.play, '1.1', {}))
      drills.rep = rep
      arena.play('1.1', { seed = 3, no_standalone_quit = true, on_exit = function() error('bang') end })
      assert(not pcall(arena.close))]])
    same(before, c.lua(SNAPSHOT), 'after errors')
    c.type('<C-w>w')
    assert(current(c) ~= before.current[2], 'the guard is still on after the game')
    c.stop()
  end)

  check('MARKS', function()
    local c, before = lesson()
    c.type('mAmBmZ')
    close(c, 'lesson')
    same(before, c.lua(SNAPSHOT), 'after mA')
    c.stop()
  end)

  check('KEYS THAT STAY', function()
    local c = lesson('vim.o.timeoutlen = 60000')
    c.type('qa')
    c.type('x')
    c.type('q')
    assert(c.lua('return vim.fn.reg_recording()') == '', 'q must end a recording at once')
    reset_text(c)
    c.type('A two')
    c.type('<C-w>')
    assert(line(c) == TEXT[1] .. ' ' and c.mode().mode == 'i', '<C-w> must delete a word in Insert mode: ' .. line(c))
    c.type('<Esc>')
    reset_text(c)
    -- Jumps inside the exercise still work, and ? is counted as before
    c.type('G')
    c.type('<C-o>')
    assert(c.lua('return vim.fn.line(".")') == 1, '<C-o> must go back inside the exercise')
    c.type('gg')
    c.type('guu')
    c.type(':s/a/b/<CR>')
    assert(line(c):sub(1, 3) == 'bbc', ':s must still work: ' .. line(c))
    local keys = c.lua('return require("neoquest.arcade.arena").debug_state().total_keys')
    c.type('g')
    c.type('g')
    assert(c.lua('return require("neoquest.arcade.arena").debug_state().total_keys') == keys + 2, 'gg counts as two keys')
    c.stop()
  end)

  check('LAUNCHER', function()
    local c = start(true)
    c.lua('vim.g.neoquest_standalone = 1')
    open(c, 'lesson')
    local win, wins = current(c), c.lua('return #vim.api.nvim_list_wins()')
    for _, key in ipairs({ '<C-w>s', '<C-w>n', ':new<CR>', ':tabnew<CR>', ':help<CR>', 'q:', ':<C-f><Esc>', 'gt' }) do
      reset_text(c)
      c.type(key .. 'xx')
      c.settle()
      assert(current(c) == win and line(c) == 'abcdghijklmnopqrstuvwxyz', key .. ' in the launcher')
      assert(c.lua('return #vim.api.nvim_list_wins()') == wins, key .. ' left a window')
    end
    c.stop()
  end)
  print((#failures == 0 and 'PASS' or 'DONE') .. ' focus: leaving gives everything back')
end

if ONLY == 'plugins' then
  check('SLOW KEYS', function()
    -- With a short 'timeoutlen' the game's mapping for gt gives up, and only the guard is left.
    local c, before = lesson('vim.o.timeoutlen = 1')
    local inside = c.lua(SNAPSHOT, true)
    for _, case in ipairs({ { '', 'n' }, { 'v', 'v' }, { 'i<C-o>', 'i' } }) do
      for _, keys in ipairs({ { 'g', 't' }, { 'g', '<Tab>' }, { '<C-w>', 'w' }, { '<C-w>', 'g', 't' }, { 'g', 'Q' } }) do
        if not (keys[2] == 'Q' and case[1] ~= '') then
          local where = case[1] .. table.concat(keys, ' ')
          reset_text(c)
          local win = current(c)
          c.type(case[1])
          for _, key in ipairs(keys) do
            c.type(key)
            vim.wait(20, function() return false end)
          end
          c.settle()
          assert(current(c) == win and c.mode().mode == case[2], where .. ' slowly: mode ' .. c.mode().mode)
          c.type(case[2] == 'i' and 'x<Esc>' or 'x')
          assert(line(c) ~= TEXT[1], where .. ' slowly: x went nowhere')
          same(inside, c.lua(SNAPSHOT, true), where .. ' slowly')
        end
      end
    end
    close(c, 'lesson')
    same(before, c.lua(SNAPSHOT), 'after slow keys')
    c.stop()
  end)

  check('POPUP', function()
    local c = lesson()
    local win = current(c)
    -- A notification that never takes the cursor, and a popup that does
    c.lua([[
      NOTE = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), false, { relative = 'editor', row = 1, col = 1, width = 9, height = 1 })
      POPUP = vim.api.nvim_open_win(vim.api.nvim_create_buf(false, true), true, { relative = 'editor', row = 5, col = 5, width = 20, height = 1 })]])
    c.type('ihello<Esc>')
    assert(line(c) == 'hello', 'the popup must get the keys')
    assert(c.lua('return vim.api.nvim_get_current_win() == POPUP'), 'the popup must keep the cursor')
    c.type('<C-w>w')
    c.type('<C-w>w')
    local at = c.lua('return vim.api.nvim_win_get_config(0).relative')
    assert(at ~= '', 'the way out of a popup led to a file')
    c.lua('vim.api.nvim_set_current_win(POPUP) vim.api.nvim_win_close(POPUP, true)')
    c.settle()
    c.lua('if vim.api.nvim_get_current_win() == NOTE then vim.api.nvim_set_current_win(...) end', win)
    assert(current(c) == win and c.lua('return vim.api.nvim_win_is_valid(NOTE)'), 'after the popup the exercise goes on')
    c.type('xx')
    assert(line(c) == 'abcdghijklmnopqrstuvwxyz', line(c))
    -- A plugin that looks into another window and comes back by itself
    local visited = c.lua([[
      local here, there = vim.api.nvim_get_current_win(), vim.fn.bufwinid('b.txt')
      vim.api.nvim_set_current_win(there)
      local visited = vim.api.nvim_get_current_win() == there
      vim.api.nvim_set_current_win(here)
      return visited]])
    assert(visited and current(c) == win, 'a plugin cannot use another window for a moment')
    c.stop()
  end)

  check('SPLIT', function()
    -- A plugin that opens a list below, the way :copen does after a build
    local c = lesson()
    local win, tick = current(c), c.lua('return vim.fn.getbufinfo("a.txt")[1].changedtick')
    c.lua('vim.fn.setqflist({ { filename = "b.txt", lnum = 3 } }) vim.cmd("botright copen") vim.cmd("botright new")')
    c.type('xx')
    assert(current(c) == win and line(c) == 'abcdghijklmnopqrstuvwxyz', 'the exercise must survive: ' .. line(c))
    assert(c.lua([[return vim.fn.getqflist({ winid = 0 }).winid ~= 0]]), "the plugin's window must stay")
    c.type(']q')
    c.settle()
    assert(current(c) == win and tick == c.lua('return vim.fn.getbufinfo("a.txt")[1].changedtick'), 'the list led to a file')
    c.stop()
  end)

  check('TUG OF WAR', function()
    -- A plugin that takes the cursor back each time must not hang Neovim, and must not get the keys
    local c = lesson()
    local before, win = c.lua(SNAPSHOT, true), current(c)
    c.lua([[
      N = 0
      local home = vim.fn.bufwinid('b.txt')
      vim.api.nvim_create_autocmd('WinLeave', { callback = function()
        if vim.api.nvim_get_current_win() == home then
          N = N + 1
          vim.schedule(function() vim.api.nvim_set_current_win(home) end)
        end
      end })
      vim.api.nvim_set_current_win(home)]])
    vim.wait(100, function() return false end)
    assert(c.lua('return N') < 20, 'the two windows fight over the cursor: ' .. c.lua('return N'))
    c.type('xx')
    same(before, c.lua(SNAPSHOT, true), 'a plugin that wants the cursor')
    assert(c.lua('return vim.api.nvim_buf_get_lines(vim.api.nvim_win_get_buf(...), 0, 1, false)[1]', win) == 'abcdghijklmnopqrstuvwxyz', 'xx went nowhere')
    c.stop()
  end)
  print((#failures == 0 and 'PASS' or 'DONE') .. ' focus: slow keys and windows of other plugins')
end
if ONLY == 'together' then
  -- Keys that arrive together: Neovim takes the longest mapping, so nowait on the first key does not help
  local OWN = [[
    local map = vim.keymap.set
    for _, lhs in ipairs({ '<Space>tn', 'gx', 'gt', 'qx', 'ZZ', 'ZR', 'zgg', '<C-w>d', '<C-w>c', '<C-w>xx', '<Esc>x', 'jx' }) do
      map({ 'n', 'x' }, lhs, '<Cmd>tabnew<CR>')
    end
    map('n', 'dd', '<Cmd>let g:leaked = "dd"<CR>')
    map('n', 'gg', '<Cmd>let g:leaked = "gg"<CR>')
    map('i', 'jk', '<Cmd>let g:leaked = "jk"<CR>')
    map('i', '<F1>x', '<Cmd>tabnew<CR>')
    map('c', 'bn', '<Cmd>let g:leaked = "bn"<CR>')]]
  for _, screen in ipairs({ 'dashboard', 'lesson', 'lobby', 'fight' }) do
    local c = start()
    c.lua(OWN)
    local before = c.lua(SNAPSHOT)
    open(c, screen)
    local inside = c.lua(SNAPSHOT, true)
    local function together(keys, mode, text)
      check('TOGETHER', function()
        local where = screen .. ' ' .. keys .. ' in one go'
        if EDITS[screen] then reset_text(c) end
        c.type(keys)
        assert(is_open(c, screen), where .. ' closed the game')
        assert(c.mode().mode == mode, where .. ' went on in mode ' .. c.mode().mode)
        if text then assert(line(c) == text, where .. ' gave ' .. line(c)) end
        if mode ~= 'n' then c.type('<C-Bslash><C-n>') end
        assert(c.lua('return vim.g.leaked') == vim.NIL, where .. ' ran a mapping of the player')
        same(inside, c.lua(SNAPSHOT, true), where)
      end)
    end
    together('<Space>tn', 'n')
    for _, keys in ipairs({ '<C-w>d', '<C-w>xx', ':bn<C-u><C-c>' }) do together(keys, 'n') end
    if screen ~= 'lobby' and screen ~= 'dashboard' then
      for _, keys in ipairs({ 'gx', 'gt', 'ZR' }) do together(keys, 'n', TEXT[1]) end
      together('dd', 'n', TEXT[2])
      together('Ggg', 'n', TEXT[1])
      together('ijk', 'i', 'abcdjkefghijklmnopqrstuvwxyz')
      together('ijkl', 'i', 'abcdjklefghijklmnopqrstuvwxyz')
      together('i<C-o><C-w>d', 'i', TEXT[1])
      together('i<C-o>gt', 'i', TEXT[1])
      together('i<F1>x', 'i')
      together('jx', 'n', 'secod line')
    end
    if screen == 'dashboard' then
      -- The game's own key acts at once, alone and with more keys behind it
      check('AT ONCE', function()
        c.lua('vim.o.timeoutlen = 60000')
        local graphics = 'return require("neoquest.arcade.store").load().settings.graphics or "auto"'
        for _, keys in ipairs({ 'g', 'gx', 'gt', 'g' }) do
          local was = c.lua(graphics)
          c.type(keys)
          assert(c.lua(graphics) ~= was, keys .. ' must change the graphics at once')
          same(inside, c.lua(SNAPSHOT, true), 'dashboard ' .. keys)
        end
      end)
    end
    check('AT ONCE', function()
      c.lua('vim.o.timeoutlen = 60000')
      local leave = ({ dashboard = 'q', lobby = 'q', lesson = 'ZZ', fight = 'ZZ' })[screen]
      c.type(leave)
      if screen == 'fight' then
        assert(c.lua('return require("neoquest.arcade.duel").debug_state().confirm_forfeit'), 'ZZ of the player won over the game')
        close(c, screen)
      end
      assert(not is_open(c, screen), leave .. ' must leave the ' .. screen .. ' at once')
      same(before, c.lua(SNAPSHOT), screen .. ' left with ' .. leave)
    end)
    c.stop()
  end

  check('SPELL FILE', function()
    local c = lesson('vim.o.spellfile = vim.fn.getcwd() .. "/words.utf-8.add"')
    for _, keys in ipairs({ 'zg', 'zw', 'zG', 'zW', 'zug', 'zuw', 'zuG', 'zuW', '3zg', 'viwzg' }) do c.type(keys) c.type('<Esc>') end
    assert(fn.filereadable(c.data .. '/words.utf-8.add') == 0, 'the spell file was written')
    c.lua([[local l = {} for i = 1, 60 do l[i] = 'line ' .. i end vim.api.nvim_buf_set_lines(0, 0, -1, false, l) vim.api.nvim_win_set_cursor(0, { 30, 0 })]])
    local top = {}
    for _, keys in ipairs({ 'zt', 'zz', 'zb' }) do c.type(keys) top[#top + 1] = c.lua('return vim.fn.line("w0")') end
    assert(top[1] == 30 and top[1] > top[2] and top[2] > top[3], 'zt, zz and zb must still scroll: ' .. vim.inspect(top))
    c.stop()
  end)
  print((#failures == 0 and 'PASS' or 'DONE') .. ' focus: keys that arrive together')
end
assert(#failures == 0, #failures .. ' failures\n' .. table.concat(failures, '\n'))
