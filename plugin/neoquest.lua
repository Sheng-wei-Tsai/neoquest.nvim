if vim.fn.has("nvim-0.9.0") == 0 then
  vim.notify("NeoQuest requires Neovim >= 0.9.0", vim.log.levels.ERROR)
  return
end

-- Prevent double-loading
if vim.g.loaded_neoquest then
  return
end
vim.g.loaded_neoquest = 1

vim.api.nvim_create_user_command("NeoQuest", function(opts)
  require("neoquest").command(opts.args)
end, {
  nargs = "*",
  complete = function()
    return {
      "arcade", "duel", "learn", "start", "hint", "skip", "stats", "dashboard",
      "reset", "scan", "battle", "leaderboard", "login",
      "chapter", "chapters", "coach", "create",
    }
  end,
  desc = "NeoQuest — Neovim learning game",
})
