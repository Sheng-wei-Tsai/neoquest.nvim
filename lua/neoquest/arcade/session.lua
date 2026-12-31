-- Shared session guard for Arcade (Home + Arena) and Duel:
-- Keeps the player's own mappings and options out of the lessons, keeps the cursor inside the game,
-- stops stray macro recording, and
-- preserves player registers (including restoring unset registers as unset where
-- Neovim allows it; note that Neovim's read-only '.' register cannot be set via setreg).
local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local api = vim.api
local fn = vim.fn

local SAVED_REGS = {
  '"', '-', '/', '0', '1', '2', '3', '4', '5', '6', '7', '8', '9',
  'a', 'b', 'c', 'd', 'e', 'f', 'g', 'h', 'i', 'j', 'k', 'l', 'm',
  'n', 'o', 'p', 'q', 'r', 's', 't', 'u', 'v', 'w', 'x', 'y', 'z',
}

-- Options that change what a taught command does. They go to Neovim's defaults, which is also
-- what scripts/check-chapter.lua plays with.
local DEFAULT_OPTS = {
  'backspace', 'clipboard', 'cmdheight', 'cpoptions', 'digraph', 'hlsearch', 'ignorecase', 'incsearch',
  'joinspaces', 'keymodel', 'langmap', 'magic', 'paragraphs', 'report', 'revins', 'scrolloff', 'sections',
  'selection', 'selectmode', 'shiftround', 'showmatch', 'sidescrolloff', 'smartcase', 'startofline',
  'tildeop', 'virtualedit', 'whichwrap', 'wrapscan',
}
-- The same for the edit buffer and its window. Those are thrown away, so nothing to restore.
local BUF_OPTS = {
  'autocomplete', 'autoindent', 'cindent', 'comments', 'copyindent', 'expandtab', 'formatexpr', 'formatoptions',
  'iminsert', 'imsearch', 'indentexpr', 'iskeyword', 'lisp', 'matchpairs', 'nrformats', 'preserveindent',
  'quoteescape', 'shiftwidth', 'smartindent', 'softtabstop', 'tabstop', 'textwidth', 'varsofttabstop',
  'vartabstop', 'wrapmargin',
}
local WIN_OPTS = {
  'arabic', 'conceallevel', 'cursorbind', 'diff', 'foldmethod', 'rightleft', 'scrollbind', 'scrolloff',
  'sidescrolloff', 'smoothscroll', 'virtualedit',
}

-- Neovim's own mappings that change text. They stay, whatever the player has on these keys.
local DEFAULT_MAPS = { { 'n', 'Y', 'y$' }, { 'i', '<C-U>', '<C-G>u<C-U>' }, { 'i', '<C-W>', '<C-G>u<C-W>' } }

local depth = 0
local session_opts = nil -- the values the game needs
local saved_opts = nil   -- the player's values
local guarded = {}       -- the game's buffers and their mappings, see M.own_maps
local augroup = nil
local saved_regs = nil
local saved_search = nil
local discard_armed = false
local active_quit_handler = nil

local QUIT_CMDS = {
  q = 'q', ['q!'] = 'q!', quit = 'q', ['quit!'] = 'q!',
  qa = 'qa', ['qa!'] = 'qa!', qall = 'qa', ['qall!'] = 'qa!',
  wq = 'q', ['wq!'] = 'q!', wqa = 'qa', ['wqa!'] = 'qa!',
  x = 'q', ['x!'] = 'q!', xa = 'qa', ['xa!'] = 'qa!',
  clo = 'q', ['clo!'] = 'q!', close = 'q', ['close!'] = 'q!',
  bd = 'q', ['bd!'] = 'q!', bw = 'q', ['bw!'] = 'q!',
}

function M.is_discard_armed()
  return discard_armed
end

function M.arm_discard(v)
  discard_armed = (v == true)
end

function M.clear_quit_handler(fn_ref)
  if fn_ref == nil or active_quit_handler == fn_ref then
    active_quit_handler = nil
  end
end

-- After <C-w>. Only the keys that close a window do something, and what they do is leave the game.
local function window_key(on_quit)
  local ok, key
  repeat ok, key = pcall(fn.getcharstr) until not ok or not key:match('^%d$')
  if not ok then key = '\3' end -- <C-c> interrupts the wait
  if key == 'g' then
    pcall(fn.getcharstr)
  elseif key == 'c' or key == 'q' or key == '\3' or key == '\17' then
    on_quit('q')
  end
end

function M.attach_quit_guard(buf, on_quit, opts)
  opts = opts or {}
  active_quit_handler = on_quit
  pcall(api.nvim_create_user_command, 'NeoQuestArcadeQuit', function(cmd_opts)
    local h = active_quit_handler
    if h then
      h(cmd_opts.args ~= '' and cmd_opts.args or 'q')
    end
  end, { bang = true, nargs = '?' })

  vim.keymap.set('c', '<CR>', function()
    if fn.getcmdtype() == ':' then
      local line = (fn.getcmdline() or ''):match('^%s*(.-)%s*$')
      local kind = QUIT_CMDS[line]
      if kind then
        return '<C-u>NeoQuestArcadeQuit ' .. kind .. '<CR>'
      end
    end
    return '<CR>'
  end, { buffer = buf, expr = true, silent = true, nowait = true })

  local modes = opts.visual and { 'n', 'x' } or { 'n' }
  local kopts = { buffer = buf, silent = true, nowait = true }
  for _, lhs in ipairs({ 'ZZ', 'ZQ', '<C-w>c', '<C-w>q', '<C-w><C-c>', '<C-w><C-q>' }) do
    vim.keymap.set(modes, lhs, function()
      on_quit('q')
    end, kopts)
  end

  -- The guard below also stops these. Here they stop before the player's autocommands see anything.
  local function map(mode, lhs, rhs) vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, nowait = true }) end
  local function nothing() end
  map({ 'n', 'x' }, '<C-w>', function() window_key(on_quit) end)
  for _, lhs in ipairs({ '<C-^>', 'K' }) do map({ 'n', 'x' }, lhs, nothing) end
  for _, lhs in ipairs({ '<C-PageDown>', '<C-PageUp>', '<F1>', '<Help>' }) do map({ 'n', 'x', 'i' }, lhs, nothing) end
  map('c', '<C-f>', '<Nop>')
  -- Tab pages, a restart of Neovim, and the player's spell file
  local used = {}
  for _, m in ipairs(api.nvim_buf_get_keymap(buf, 'n')) do used[m.lhs] = true end
  for lhs in ('gt gT g<Tab> ZR zg zG zw zW zug zuG zuw zuW'):gmatch('%S+') do
    if not used[lhs:sub(1, 1)] then map({ 'n', 'x' }, lhs, nothing) end -- g alone is a key of the dashboard
  end
end

-- Decline opening on a Neovim that cannot count keys, or as a Neovim plugin while the
-- player is recording a macro, leaving their in-progress recording untouched.
function M.can_open()
  if fn.has('nvim-0.10') == 0 then
    local v = vim.version()
    vim.notify(string.format('NeoQuest Arcade and Duel need Neovim 0.10 or newer. This is %d.%d.%d, which\n'
      .. 'cannot tell which keys you typed. Vim RPG works here: type :NeoQuest', v.major, v.minor, v.patch),
      vim.log.levels.WARN)
    return false
  end
  if vim.g.neoquest_standalone then
    return true
  end
  local rec = ''
  pcall(function() rec = fn.reg_recording() end)
  if rec ~= '' then
    vim.notify(
      string.format('NeoQuest Arcade: finish macro recording (@%s) with q before opening.', rec),
      vim.log.levels.WARN
    )
    return false
  end
  return true
end

local function snapshot_regs()
  local snap = {}
  for _, r in ipairs(SAVED_REGS) do
    local ok, info = pcall(fn.getreginfo, r)
    if ok and type(info) == 'table' and info.regcontents ~= nil then
      snap[r] = info
    else
      snap[r] = false -- explicitly unset
    end
  end
  return snap
end

local function restore_regs(snap)
  if not snap then return end
  for _, r in ipairs(SAVED_REGS) do
    local info = snap[r]
    if info and type(info) == 'table' and info.regcontents ~= nil then
      pcall(fn.setreg, r, info)
    else
      -- Passing {} restores an unset register back to truly unset in Neovim
      pcall(fn.setreg, r, {})
    end
  end
end

function M.stop_recording()
  local rec = ''
  pcall(function() rec = fn.reg_recording() end)
  if rec == '' then return end
  M.to_normal()
  if fn.reg_recording() ~= '' then
    -- 'nx' = noremap + execute synchronously so buffer-local `q` maps never interfere
    pcall(api.nvim_feedkeys, 'q', 'nx', false)
  end
end

-- 'jk' -> { 'j', 'k' }. A special key is three bytes that start with 0x80, and one with a
-- modifier (0x80 0xFC and the modifier) is followed by the key itself.
function M.split_keys(raw)
  local out, i = {}, 1
  while i <= #raw do
    local start, b = i, raw:byte(i)
    if b == 0x80 and raw:byte(i + 1) == 0xFC then
      i = i + 3
      b = raw:byte(i) or 0
    end
    i = i + ((b == 0x80 or (b >= 0xE0 and b < 0xF0)) and 3 or b >= 0xF0 and 4 or b >= 0xC0 and 2 or 1)
    out[#out + 1] = raw:sub(start, i - 1)
  end
  return out
end

-- Neovim reports a mapped <C-a> as Ctrl plus A, and an unmapped one as the byte 1.
function M.plain_key(key)
  local letter = key:match('^\128\252\4([@-_a-z])$')
  return letter and string.char(letter:byte() % 32) or key
end

local EACH_MODE = { [' '] = 'nxso', v = 'xs', ['!'] = 'ic' }
local COVERED_MODES = 'nxsoic'

local function buffer_maps(buf)
  local out = {}
  for mode in COVERED_MODES:gmatch('.') do vim.list_extend(out, api.nvim_buf_get_keymap(buf, mode)) end
  return out
end

-- Every mapping and abbreviation: those of the buffer, and the global ones.
local function all_maps(buf)
  local own, global = {}, {}
  for _, m in ipairs(api.nvim_buf_call(buf, function() return vim.list_extend(fn.maplist(), fn.maplist(true)) end)) do
    table.insert(m.buffer == 1 and own or global, m)
  end
  return own, global
end

local function clear_buffer_maps(buf)
  api.nvim_buf_call(buf, function()
    for _, cmd in ipairs({ 'mapclear', 'mapclear!', 'abclear' }) do vim.cmd(cmd .. ' <buffer>') end
  end)
end

-- What a key does when nothing is mapped to it
local function unmapped(key, mode)
  local rhs = key:gsub('^<M%-(.)>$', '<Esc>%1')
  -- A mapped <Esc> would run the command line instead of leaving it.
  return mode == 'c' and rhs:gsub('^<Esc>', '<C-C>'):gsub('^<C%-%[>$', '<C-C>') or rhs
end

local function plain_keys(raw) return table.concat(vim.tbl_map(M.plain_key, M.split_keys(raw))) end

-- Neovim looks at the newest mapping first, and 'nowait' only counts when it is found before a
-- longer mapping. So the single keys are created again after all others.
local function raise_single_keys(guarded)
  for _, k in pairs(guarded.firsts) do
    if k.set then api.nvim_buf_del_keymap(guarded.buf, k.mode, k.lhs) end
    k.set = true
    api.nvim_buf_set_keymap(guarded.buf, k.mode, k.lhs, unmapped(k.lhs, k.mode), { noremap = true, nowait = true })
  end
  api.nvim_buf_call(guarded.buf, function()
    for _, m in ipairs(guarded.singles) do fn.mapset(m) end
  end)
end

-- Makes each global mapping do in the game's buffer what its keys do in plain Neovim: the first key,
-- and the whole mapping, because Neovim takes the longest one when the keys arrive together. The
-- global mappings stay as they are: other windows need them, and plugins such as nvim-cmp remember
-- the mapping they find. Returns true when a key was added.
local function cover(guarded, global)
  local changed = false
  local function add(id, mode, lhs, rhs, remap)
    if guarded.covered[id] then return end
    guarded.covered[id] = true
    changed = true
    api.nvim_buf_set_keymap(guarded.buf, mode, lhs, rhs, { noremap = not remap })
  end
  for _, m in ipairs(global) do
    -- lhsraw has 0x80 inside a character written as 0x80 0xFE X.
    local raw = m.lhsraw:gsub('\128\254X', '\128')
    local first = M.split_keys(raw)[1] or ''
    local name = fn.keytrans(first:byte(1) == 0x80 and first or first:gsub('\128', '\128\254X'))
    local whole, keys = fn.keytrans(m.lhsraw), plain_keys(raw)
    for mode in m.mode:gsub('.', EACH_MODE):gmatch('[' .. COVERED_MODES .. ']') do
      if m.abbr == 1 then
        add(mode .. 'a' .. whole, mode .. 'a', whole, whole)
      elseif first:sub(1, 2) ~= '\128\253' and not guarded.keys[mode .. keys] then -- <Plug> is not typed
        local id = mode .. M.plain_key(first)
        if guarded.keys[id] then
          -- The game's own key. After <C-w> it reads one more, and must not get the one of the mapping.
          add(mode .. raw, mode, whole, name:upper() == '<C-W>' and name .. '<Esc>' or name, true)
        else
          -- When the game has a longer mapping such as ZZ, Neovim must go on waiting for that.
          if #raw > #first or guarded.starts[id] then add(mode .. raw, mode, whole, unmapped(whole, mode)) end
          if not guarded.starts[id] and not guarded.firsts[id] then
            guarded.firsts[id] = { mode = mode, lhs = name }
            changed = true
          end
        end
      end
    end
  end
  return changed
end

-- Only the game's own mappings may work in its buffers. Looking at every mapping takes a
-- while in a big setup, so after a key that happens once a second at most.
local function hold_maps(full, buf)
  local guarded = guarded[buf or api.nvim_get_current_buf()]
  if not guarded then return end
  local now = vim.uv.now()
  local intruder = not vim.deep_equal(buffer_maps(guarded.buf), guarded.maps)
  if not (full or intruder or now - guarded.checked > 1000) then return end
  local own, global = all_maps(guarded.buf)
  local reset = intruder or not vim.deep_equal(own, guarded.all)
  if reset then
    clear_buffer_maps(guarded.buf)
    api.nvim_buf_call(guarded.buf, function()
      for _, m in ipairs(guarded.own) do fn.mapset(m) end
    end)
    guarded.covered, guarded.firsts = {}, {}
  end
  if cover(guarded, global) or reset then
    raise_single_keys(guarded)
    guarded.maps, guarded.all = buffer_maps(guarded.buf), (all_maps(guarded.buf))
  end
  guarded.checked = now
end

local function set_opt(name, value, scope)
  pcall(api.nvim_set_option_value, name, value, scope or { scope = 'global' })
end

local function default_of(name)
  local ok, info = pcall(api.nvim_get_option_info2, name, {})
  if ok then return info.default end -- nil when this Neovim does not have the option
end

local function hold_opts()
  local changed = {}
  for name, want in pairs(session_opts) do
    local now = api.nvim_get_option_value(name, { scope = 'global' })
    if now ~= want then
      saved_opts[name] = now
      changed[name] = want
    end
  end
  -- A plugin that copies every yank to the system clipboard would do so with the lesson's text.
  local ignored = vim.o.eventignore
  saved_opts.eventignore = saved_opts.eventignore or ignored
  if not ignored:find('TextYankPost', 1, true) then
    saved_opts.eventignore = ignored
    ignored = (ignored == '' and '' or ignored .. ',') .. 'TextYankPost'
    vim.o.eventignore = ignored
  end
  if next(changed) then
    vim.o.eventignore = 'all'
    for name, want in pairs(changed) do set_opt(name, want) end
    vim.o.eventignore = ignored
  end
end

-- Keeps out mappings and options from the player's setup, also those that a plugin adds while
-- the game is open. full also looks for new global mappings, which is too slow for every key.
function M.hold(full)
  if depth == 0 then return end
  hold_opts()
  hold_maps(full)
end

-- A new window copies the player's window options. These would fold, mirror or shift the text.
function M.plain_window(win)
  for _, name in ipairs(WIN_OPTS) do set_opt(name, default_of(name), { win = win, scope = 'local' }) end
  set_opt('foldenable', false, { win = win, scope = 'local' })
end

-- Call this once the game's own mappings are in a new edit buffer: only those stay.
function M.guard_edit(buf, win)
  local ignored = vim.o.eventignore
  vim.o.eventignore = 'all'
  for _, name in ipairs(BUF_OPTS) do
    local value = default_of(name)
    if value ~= nil then set_opt(name, value, { buf = buf }) end
  end
  M.plain_window(win)
  vim.o.eventignore = ignored
  M.hold(true)
end

M.clear_maps = clear_buffer_maps

-- Starts a clean mapping table for a buffer of the game, with only what add() puts in it. Without
-- add, the mappings that are in the buffer now are the game's.
function M.own_maps(buf, add)
  if add then
    clear_buffer_maps(buf)
    for _, m in ipairs(DEFAULT_MAPS) do vim.keymap.set(m[1], m[2], m[3], { buffer = buf, nowait = true }) end
    add(buf)
  end
  local own = all_maps(buf)
  local keys, starts, singles = {}, {}, {} -- mode and lhs of each mapping, mode and first key of the longer ones
  for _, m in ipairs(own) do
    local parts = M.split_keys(m.lhsraw)
    if #parts == 1 then singles[#singles + 1] = m end
    for mode in m.mode:gsub('.', EACH_MODE):gmatch('.') do
      keys[mode .. plain_keys(m.lhsraw)] = true
      if #parts > 1 then starts[mode .. M.plain_key(parts[1])] = true end
    end
  end
  for old in pairs(guarded) do
    if not api.nvim_buf_is_valid(old) then guarded[old] = nil end
  end
  guarded[buf] = { buf = buf, own = own, keys = keys, starts = starts, singles = singles, covered = {}, firsts = {},
    checked = 0 }
  raise_single_keys(guarded[buf])
  guarded[buf].maps, guarded[buf].all = buffer_maps(buf), (all_maps(buf))
  hold_maps(true, buf)
end

-- The player's files are open behind the game. The rest of this part keeps the cursor out of them:
-- 'winfixbuf' keeps other buffers out of the game's window, and the cursor comes back when it
-- enters a window that is not the game's.
local KEY_NS = api.nvim_create_namespace('neoquest_session_key')
local MAX_RETURNS = 3

local focus = nil     -- the game's window that has the cursor, nil while the game changes windows
local outside = nil   -- what was there before the game: the windows, file marks, the last error
local key_mode = nil  -- the mode in which the running key was typed, nil between keys
local fresh = nil     -- the newest window
local returns = 0     -- since the last typed key, so that a plugin that wants the cursor back wins
local returning = false

-- Commands that change only the exercise. Everything else could reach a file or a window.
local EX_CMDS = { [''] = true }
for name in ('substitute & && ~ delete yank put move copy t join < > undo redo mark k nohlsearch registers display'):gmatch('%S+') do
  EX_CMDS[name] = true
end
local EX_QUITS = {
  quit = 'q', close = 'q', hide = 'q', exit = 'q', xit = 'q', wq = 'q', bdelete = 'q', bwipeout = 'q',
  quitall = 'qa', qall = 'qa', wqall = 'qa', xall = 'qa',
}
-- What Neovim says about a key that 'winfixbuf' stopped, that had nowhere to go, or that would change
-- a screen without an exercise
local BLOCKED_ERRORS = {}
for code in ('E1513 E20 E21 E23 E42 E73 E163 E349 E426 E433 E447 E776'):gmatch('%S+') do BLOCKED_ERRORS[code] = true end

local function fix_buffer(win, on)
  local ignored = vim.o.eventignore
  vim.o.eventignore = 'all'
  set_opt('winfixbuf', on, { win = win, scope = 'local' })
  vim.o.eventignore = ignored
end

-- Leaves every mode for Normal mode, also when the player is in the middle of a command.
function M.to_normal()
  local function mode() return api.nvim_get_mode().mode end
  local function feed(keys, how) api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), how, false) end
  if mode():find('^[vVsS\22\19]') then pcall(feed, '<Esc>', 'nx') end
  -- In the other modes, :stopinsert would end the next Insert mode as soon as it starts.
  if mode():find('^[iR]') or mode():find('^ni') then pcall(vim.cmd, 'stopinsert') end
  -- A command line, or an operator that waits for a motion, only ends when it reads a key. The second
  -- time is for Insert mode, which goes on when the command line was opened after <C-o>.
  if mode():find('^c') or mode():find('^no') then pcall(feed, '<C-Bslash><C-n><C-Bslash><C-n>', 'ni') end
end

-- Keeps the cursor in this window of the game. Call it with nil before closing the window.
function M.focus(win)
  focus = win
  if not win then return M.to_normal() end
  fix_buffer(win, true)
  -- A new window copies the jump list, which leads to the player's files.
  api.nvim_win_call(win, function() vim.cmd('clearjumps') end)
end

-- Puts another buffer of the game into its window.
function M.show(win, buf)
  fix_buffer(win, false)
  api.nvim_win_set_buf(win, buf)
  fix_buffer(win, true)
end

local function clear_message()
  if api.nvim_get_mode().mode:sub(1, 1) ~= 'c' then api.nvim_echo({ { '' } }, false, {}) end
end

local function come_back()
  if returning or not focus or not api.nvim_win_is_valid(focus) or fn.getcmdwintype() ~= '' then return end
  local win = api.nvim_get_current_win()
  if win == focus then return end
  -- A floating window that opens during the game belongs to a plugin, which gives the cursor back.
  if api.nvim_win_get_config(win).relative ~= '' and not outside.wins[win] then return end
  returns = returns + 1
  if returns > MAX_RETURNS then return end
  returning = true
  pcall(api.nvim_set_current_win, focus)
  if key_mode and key_mode:match('^[vV\22]') then pcall(vim.cmd, 'normal! gv') end
  vim.schedule(clear_message)
  returning = false
end

-- Whether a command line may run, and how to leave the game if that is what it does
local function judge(line)
  while line:find('%S') do
    if line:find('^[%s:%d$.,+-]*$') then return true end -- only a line number
    local ok, cmd = pcall(api.nvim_parse_cmd, line, {})
    if not ok then return false end
    local quit = EX_QUITS[cmd.cmd]
    if quit and #cmd.args == 0 and #(cmd.range or {}) == 0 then return false, quit .. (cmd.bang and '!' or '') end
    if not EX_CMDS[cmd.cmd] then return false end
    line = cmd.nextcmd or ''
  end
  return true
end

local function check_command()
  if fn.getcmdtype() ~= ':' or api.nvim_get_current_win() ~= focus or vim.v.event.abort then return end
  local line = fn.getcmdline()
  if line:find('^NeoQuestArcadeQuit') or (fn.mode(1) == 'cv' and line == 'visual') then return end
  local ok, quit = judge(line)
  if ok then return end
  vim.cmd('let v:event.abort = v:true')
  local handler = active_quit_handler
  if quit and handler then vim.schedule(function() handler(quit) end) end
  vim.schedule(clear_message)
end

local function after_key()
  key_mode = nil
  if focus and api.nvim_get_current_win() == focus and BLOCKED_ERRORS[vim.v.errmsg:match('^E%d+') or ''] then
    vim.v.errmsg = outside.errmsg
    clear_message()
  end
end

-- Runs these keys before the ones the player has already typed.
local function feed_first(keys)
  api.nvim_feedkeys(api.nvim_replace_termcodes(keys, true, false, true), 'ni', false)
end

-- After <C-o> the command-line window opens in Insert mode, and Neovim 0.10 carries out :quit only
-- when that ends. Newer versions have left the window by now, and are back in the mode before <C-o>.
function M.leave_cmdwin()
  if fn.getcmdwintype() ~= '' then feed_first('<C-Bslash><C-n>') end
end

local function last_places()
  return fn.win_getid(fn.winnr('#')), api.nvim_list_tabpages()[fn.tabpagenr('#')]
end

local function watch_focus()
  local last_win, last_tab = last_places()
  outside = { win = api.nvim_get_current_win(), last_win = last_win, last_tab = last_tab, wins = {},
    marks = fn.getmarklist(), errmsg = vim.v.errmsg }
  vim.v.errmsg = ''
  for _, win in ipairs(api.nvim_list_wins()) do outside.wins[win] = true end

  local function on(event, callback, nested)
    api.nvim_create_autocmd(event, { group = augroup, nested = nested, callback = function() if focus then callback() end end })
  end
  on('WinNew', function() fresh = api.nvim_get_current_win() end)
  -- nested, so that a plugin that saw a window being entered also sees it being left
  on('WinEnter', function()
    -- A plugin may need the window for a moment, and a command such as :copen goes on to load a buffer
    -- into the current window. The next key still finds the cursor in the game.
    local by_key = key_mode and api.nvim_get_current_win() ~= fresh
    if by_key then come_back() else vim.schedule(come_back) end
    fresh = nil
  end, true)
  -- Nothing else works in the command-line window before Neovim has left it.
  on('CmdwinEnter', function()
    feed_first('<Cmd>quit<CR><Cmd>lua require("neoquest.arcade.session").leave_cmdwin()<CR>')
  end)
  on('CmdlineLeave', check_command)
  on('CmdlineEnter', function()
    if fn.mode(1) == 'cv' then feed_first('visual<CR>') end -- gQ
  end)
  vim.on_key(function(_, typed)
    if not focus or typed == '' then return end
    if not key_mode then vim.schedule(after_key) end
    key_mode = nil
    returns = 0
    come_back()
    key_mode = api.nvim_get_mode().mode
  end, KEY_NS)
end

local function restore_marks()
  local now = {}
  for _, m in ipairs(fn.getmarklist()) do now[m.mark] = m end
  for _, m in ipairs(outside.marks) do
    if not vim.deep_equal(now[m.mark], m) then
      if m.pos[1] == 0 then m.pos[1] = fn.bufadd(m.file) end
      fn.setpos(m.mark, m.pos)
    end
    now[m.mark] = nil
  end
  for mark in pairs(now) do vim.cmd('delmarks ' .. mark:sub(2)) end
end

-- For <C-w>p and g<Tab>, which go to the last window and tab page
local function restore_last_places()
  if api.nvim_get_current_win() ~= outside.win then return end
  local win, tab = last_places()
  if tab ~= outside.last_tab and outside.last_tab and api.nvim_tabpage_is_valid(outside.last_tab) then
    api.nvim_set_current_tabpage(outside.last_tab)
    api.nvim_set_current_win(outside.win)
  end
  if win ~= outside.last_win and api.nvim_win_is_valid(outside.last_win) then
    api.nvim_set_current_win(outside.last_win)
    api.nvim_set_current_win(outside.win)
  end
end

local function stop_watching()
  vim.on_key(nil, KEY_NS)
  pcall(restore_marks)
  focus, key_mode, fresh, returns, returning = nil, nil, nil, 0, false
end

function M.enter()
  if depth == 0 then
    saved_regs = snapshot_regs()
    saved_search = { hlsearch = vim.v.hlsearch, searchforward = vim.v.searchforward }
    saved_opts = {}
    session_opts = { cedit = '', mouse = '', showmode = false, ruler = false, showcmd = false, laststatus = 0 }
    for _, name in ipairs(DEFAULT_OPTS) do session_opts[name] = default_of(name) end
    augroup = api.nvim_create_augroup('NeoQuestArcadeSession', { clear = true })
    -- After the player's own autocommands, and once more for what those put off until later
    api.nvim_create_autocmd({ 'BufEnter', 'InsertEnter', 'CmdlineEnter' }, {
      group = augroup,
      callback = function()
        M.hold(true)
        vim.schedule(function() M.hold(true) end)
      end,
    })
    watch_focus()
  end
  depth = depth + 1
  M.hold()
end

local function restore_setup()
  local ok, err = pcall(M.hold) -- picks up what changed since the last look
  pcall(api.nvim_del_augroup_by_id, augroup)
  vim.o.eventignore = 'all'
  stop_watching()
  for name, value in pairs(saved_opts) do
    if name ~= 'eventignore' then set_opt(name, value) end
  end
  -- After the options, because a tab page takes its height from them when it is entered
  pcall(restore_last_places)
  vim.v.errmsg = outside.errmsg
  outside = nil
  vim.o.eventignore = saved_opts.eventignore
  pcall(function()
    vim.v.searchforward = saved_search.searchforward
    vim.v.hlsearch = saved_search.hlsearch
  end)
  session_opts, saved_opts, guarded, augroup, saved_search = nil, nil, {}, nil, nil
  if not ok then error(err, 0) end
end

function M.leave()
  pcall(M.stop_recording)
  if saved_regs then
    restore_regs(saved_regs)
  end
  if depth == 1 then
    saved_regs = nil
    local ok, err = pcall(restore_setup)
    depth = 0
    if not ok then error(err, 0) end
  elseif depth > 1 then
    depth = depth - 1
  end
end

return M
