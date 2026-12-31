-- Shared session guard for Arcade (Home + Arena) and Duel:
-- Keeps the player's own mappings and options out of the lessons, stops stray macro recording, and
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
local guarded = nil      -- the edit buffer and its mappings, see M.own_maps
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
  local mode = api.nvim_get_mode().mode
  if mode ~= 'n' then
    pcall(vim.cmd, 'stopinsert')
    if api.nvim_get_mode().mode ~= 'n' then
      pcall(api.nvim_feedkeys, api.nvim_replace_termcodes('<Esc>', true, false, true), 'nx', false)
    end
  end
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

-- Makes each key that starts a global mapping do in the edit buffer what it does in plain
-- Neovim. The global mappings stay as they are: other windows need them, and plugins such as
-- nvim-cmp remember the mapping they find. Returns true when a key was added.
local function cover(global)
  local changed = false
  local function add(id, mode, lhs, rhs, nowait)
    if guarded.covered[id] then return end
    guarded.covered[id] = true
    changed = true
    api.nvim_buf_set_keymap(guarded.buf, mode, lhs, rhs, { noremap = true, nowait = nowait })
  end
  for _, m in ipairs(global) do
    -- lhsraw has 0x80 inside a character written as 0x80 0xFE X.
    local raw = m.lhsraw:gsub('\128\254X', '\128')
    local first = M.split_keys(raw)[1] or ''
    local name = first:byte(1) == 0x80 and first or first:gsub('\128', '\128\254X')
    for mode in m.mode:gsub('.', EACH_MODE):gmatch('[' .. COVERED_MODES .. ']') do
      if m.abbr == 1 then
        local word = fn.keytrans(m.lhsraw)
        add(mode .. 'a' .. word, mode .. 'a', word, word)
      elseif first:sub(1, 2) ~= '\128\253' then -- <Plug> and the like, which nobody types
        local id = mode .. M.plain_key(first)
        if guarded.starts[id] then
          -- The game has a longer mapping such as ZZ, so Neovim must go on waiting for that.
          local whole = fn.keytrans(m.lhsraw)
          add(mode .. raw, mode, whole, whole)
        elseif not guarded.keys[id] then
          add(mode .. first, mode, fn.keytrans(name), unmapped(fn.keytrans(name), mode), true)
        end
      end
    end
  end
  return changed
end

-- Only the game's own mappings may work in the edit buffer. Looking at every mapping takes a
-- while in a big setup, so after a key that happens once a second at most.
local function hold_maps(full)
  if not guarded or not api.nvim_buf_is_valid(guarded.buf) then return end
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
    guarded.covered = {}
  end
  if cover(global) or reset then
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

-- Starts a clean mapping table for an edit buffer, with only what add() puts in it.
function M.own_maps(buf, add)
  clear_buffer_maps(buf)
  for _, m in ipairs(DEFAULT_MAPS) do vim.keymap.set(m[1], m[2], m[3], { buffer = buf, nowait = true }) end
  add(buf)
  local own = all_maps(buf)
  local keys, starts = {}, {} -- mode and lhs of each mapping, and mode and first key of the longer ones
  for _, m in ipairs(own) do
    local parts = M.split_keys(m.lhsraw)
    for mode in m.mode:gsub('.', EACH_MODE):gmatch('.') do
      if #parts == 1 then keys[mode .. M.plain_key(parts[1])] = true else starts[mode .. M.plain_key(parts[1])] = true end
    end
  end
  guarded = { buf = buf, own = own, keys = keys, starts = starts, covered = {},
    maps = buffer_maps(buf), all = own, checked = 0 }
  hold_maps(true)
end

function M.enter()
  if depth == 0 then
    saved_regs = snapshot_regs()
    saved_search = { hlsearch = vim.v.hlsearch, searchforward = vim.v.searchforward }
    saved_opts = {}
    session_opts = { mouse = '', showmode = false, ruler = false, showcmd = false, laststatus = 0 }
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
  end
  depth = depth + 1
  M.hold()
end

local function restore_setup()
  local ok, err = pcall(M.hold) -- picks up what changed since the last look
  pcall(api.nvim_del_augroup_by_id, augroup)
  vim.o.eventignore = 'all'
  for name, value in pairs(saved_opts) do
    if name ~= 'eventignore' then set_opt(name, value) end
  end
  vim.o.eventignore = saved_opts.eventignore
  pcall(function()
    vim.v.searchforward = saved_search.searchforward
    vim.v.hlsearch = saved_search.hlsearch
  end)
  session_opts, saved_opts, guarded, augroup, saved_search = nil, nil, nil, nil, nil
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
