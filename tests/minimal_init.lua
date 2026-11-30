-- tests/minimal_init.lua
-- Minimal Neovim init for running NeoQuest tests via plenary.busted.
--
-- Usage:
--   nvim --headless -u tests/minimal_init.lua \
--        -c "PlenaryBustedDirectory tests/neoquest {sequential=true}"

-- Locate plenary (must be on runtimepath). Adjust the path if your plugin
-- manager installs it elsewhere.
-- PLENARY_PATH (set in CI) wins over the plugin-manager defaults.
local plenary_path = vim.env.PLENARY_PATH or vim.fn.expand("~/.local/share/nvim/lazy/plenary.nvim")
if vim.fn.isdirectory(plenary_path) == 0 then
  -- Fallback: packer location
  plenary_path = vim.fn.expand("~/.local/share/nvim/site/pack/packer/start/plenary.nvim")
end

vim.opt.runtimepath:prepend(plenary_path)

-- Add the project root so `require("neoquest.*")` works.
local project_root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h")
vim.opt.runtimepath:prepend(project_root)

-- Suppress startup output noise.
vim.opt.termguicolors = false
vim.opt.swapfile      = false
