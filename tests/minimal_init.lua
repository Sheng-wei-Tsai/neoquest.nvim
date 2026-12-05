-- tests/minimal_init.lua
-- Minimal Neovim init for running NeoQuest tests via plenary.busted.
--
-- Usage:
--   PLENARY_PATH=/path/to/plenary.nvim nvim --headless -i NONE -u tests/minimal_init.lua \
--        -c "PlenaryBustedDirectory tests/neoquest {sequential=true}"

local project_root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h")

local candidates = {
  vim.env.PLENARY_PATH or "",
  vim.env.PLENARY_DIR or "",
  project_root .. "/.deps/plenary.nvim",
  vim.fn.expand("~/.local/share/nvim/lazy/plenary.nvim"),
  vim.fn.expand("~/.local/share/nvim/site/pack/packer/start/plenary.nvim"),
}

local plenary_path
for _, path in ipairs(candidates) do
  if path ~= "" and vim.fn.isdirectory(path) == 1 then
    plenary_path = path
    break
  end
end

if not plenary_path then
  io.stderr:write("NeoQuest tests: plenary.nvim not found. Set PLENARY_PATH or install plenary.nvim.\n")
  vim.cmd("cq!")
end

vim.opt.runtimepath:prepend(plenary_path)
vim.opt.runtimepath:prepend(project_root)

-- Suppress startup output noise and avoid touching user ShaDa files.
vim.opt.termguicolors = false
vim.opt.swapfile      = false
vim.opt.shada         = ""
