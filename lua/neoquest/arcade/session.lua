-- Shared session guard for Arcade (Home + Arena) and Duel:
-- Puts the player's own mappings and options aside, stops stray macro recording, and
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

-- Neovim's own mappings that change text. Clearing the player's mappings removes them too.
local DEFAULT_MAPS = { { 'n', 'Y', 'y$' }, { 'i', '<C-U>', '<C-G>u<C-U>' }, { 'i', '<C-W>', '<C-G>u<C-W>' } }

local depth = 0
local session_opts = nil -- the values the game needs
local saved_opts = nil   -- the player's values
local saved_maps = nil   -- the player's mappings and abbreviations, oldest first
local session_maps = nil -- what mappings() returns while only DEFAULT_MAPS exist
local guarded = nil      -- { buf, maps } of the edit buffer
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
  end, { buffer = buf, expr = true, silent = true })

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

local function mappings(buf)
  local function get()
    return vim.tbl_filter(function(m)
      return (m.buffer == 1) == (buf ~= nil) and m.mode ~= 't' and m.mode ~= 'l'
    end, vim.list_extend(fn.maplist(), fn.maplist(true)))
  end
  return buf and api.nvim_buf_call(buf, get) or get()
end

local function clear_maps(arg)
  for _, cmd in ipairs({ 'mapclear', 'mapclear!', 'abclear' }) do vim.cmd(cmd .. (arg or '')) end
end

-- Puts aside every mapping that is not part of the game. Mappings that a plugin adds later
-- end up behind the older ones, so they win when all come back, as they would have without us.
local function hold_maps()
  local now = mappings()
  if session_maps and vim.deep_equal(now, session_maps) then return end
  for _, m in ipairs(now) do
    local ours = false
    for _, own in ipairs(session_maps or {}) do ours = ours or vim.deep_equal(m, own) end
    if not ours then
      for i, old in ipairs(saved_maps) do
        if old.lhs == m.lhs and old.mode == m.mode and old.abbr == m.abbr then table.remove(saved_maps, i) break end
      end
      saved_maps[#saved_maps + 1] = m
    end
  end
  clear_maps()
  for _, m in ipairs(DEFAULT_MAPS) do vim.keymap.set(m[1], m[2], m[3]) end
  session_maps = mappings()
end

local function hold_buffer_maps()
  if not guarded or not api.nvim_buf_is_valid(guarded.buf) then return end
  if vim.deep_equal(mappings(guarded.buf), guarded.maps) then return end
  api.nvim_buf_call(guarded.buf, function()
    clear_maps(' <buffer>')
    for _, m in ipairs(guarded.maps) do fn.mapset(m) end
  end)
  guarded.maps = mappings(guarded.buf) -- the same ones, listed in their new order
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

-- Mappings and options from the player's setup, also those that a plugin adds while the game
-- is open, go back to where they were put aside. Cheap when nothing changed.
function M.hold()
  if depth == 0 then return end
  hold_opts()
  hold_maps()
  hold_buffer_maps()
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
  M.hold()
end

-- Starts a clean mapping table for an edit buffer, and remembers what add() puts in it.
function M.own_maps(buf, add)
  api.nvim_buf_call(buf, function() clear_maps(' <buffer>') end)
  add(buf)
  guarded = { buf = buf, maps = mappings(buf) }
end

function M.enter()
  if depth == 0 then
    saved_regs = snapshot_regs()
    saved_search = { hlsearch = vim.v.hlsearch, searchforward = vim.v.searchforward }
    saved_opts, saved_maps = {}, {}
    session_opts = { mouse = '', showmode = false, ruler = false, showcmd = false, laststatus = 0 }
    for _, name in ipairs(DEFAULT_OPTS) do session_opts[name] = default_of(name) end
    augroup = api.nvim_create_augroup('NeoQuestArcadeSession', { clear = true })
    -- After the player's own autocommands, and once more for what those put off until later
    api.nvim_create_autocmd({ 'BufEnter', 'InsertEnter', 'CmdlineEnter' }, {
      group = augroup,
      callback = function()
        M.hold()
        vim.schedule(M.hold)
      end,
    })
  end
  depth = depth + 1
  M.hold()
end

local function restore_setup()
  local ok, err = pcall(M.hold) -- picks up what changed since the last look
  pcall(api.nvim_del_augroup_by_id, augroup)
  clear_maps()
  for _, m in ipairs(saved_maps) do pcall(fn.mapset, m) end
  vim.o.eventignore = 'all'
  for name, value in pairs(saved_opts) do
    if name ~= 'eventignore' then set_opt(name, value) end
  end
  vim.o.eventignore = saved_opts.eventignore
  pcall(function()
    vim.v.searchforward = saved_search.searchforward
    vim.v.hlsearch = saved_search.hlsearch
  end)
  session_opts, saved_opts, saved_maps, session_maps, guarded, augroup, saved_search = nil, nil, nil, nil, nil, nil, nil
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
