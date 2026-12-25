-- Shared session guard for Arcade (Home + Arena):
-- Snapshots and restores editor options, stops stray macro recording, and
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

local depth = 0
local saved_opts = nil
local saved_regs = nil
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

-- Decline opening as a Neovim plugin if the player is actively recording a macro,
-- leaving their in-progress recording untouched.
function M.can_open()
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

function M.enter()
  if depth == 0 then
    saved_opts = {
      mouse = vim.o.mouse,
      showmode = vim.o.showmode,
      ruler = vim.o.ruler,
      showcmd = vim.o.showcmd,
      laststatus = vim.o.laststatus,
    }
    saved_regs = snapshot_regs()
    pcall(function()
      vim.o.mouse = ''
      vim.o.showmode = false
      vim.o.ruler = false
      vim.o.showcmd = false
      vim.o.laststatus = 0
    end)
  end
  depth = depth + 1
end

function M.leave()
  M.stop_recording()
  if saved_regs then
    restore_regs(saved_regs)
  end
  if depth > 0 then
    depth = depth - 1
  end
  if depth == 0 then
    if saved_opts then
      pcall(function()
        vim.o.mouse = saved_opts.mouse
        vim.o.showmode = saved_opts.showmode
        vim.o.ruler = saved_opts.ruler
        vim.o.showcmd = saved_opts.showcmd
        vim.o.laststatus = saved_opts.laststatus
      end)
      saved_opts = nil
    end
    saved_regs = nil
  end
end

return M
