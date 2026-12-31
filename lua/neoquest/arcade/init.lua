local M = {}
-- LuaJIT bundled with Neovim 0.9 miscompiles this module (values swap type mid-loop).
if jit and vim.fn.has('nvim-0.10') == 0 then jit.off(true, true) end

local chapters = require('neoquest.arcade.chapters')
local store = require('neoquest.arcade.store')
local arena = require('neoquest.arcade.arena')
local home = require('neoquest.arcade.home')
local session = require('neoquest.arcade.session')

function M.open(opts)
  opts = opts or {}
  if not session.can_open() then
    return false
  end
  local st, err = store.load()
  local has_clears = false
  for _, rec in pairs(st.lessons or {}) do
    if rec.clears and rec.clears > 0 then
      has_clears = true
      break
    end
  end

  if err == nil and not st.onboarded and not has_clears then
    return arena.play(chapters.lessons[1].id, {
      seed = opts.seed,
      on_exit = function()
        home.open(opts)
      end,
    })
  end

  return home.open(opts)
end

return M
