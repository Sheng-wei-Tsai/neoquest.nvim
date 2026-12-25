-- Shared session guard for Arcade (Home + Arena):
-- Snapshots and restores editor options, stops stray macro recording, and
-- preserves player registers (including restoring unset registers as unset where
-- Neovim allows it; note that Neovim's read-only '.' register cannot be set via setreg).
local M = {}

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
