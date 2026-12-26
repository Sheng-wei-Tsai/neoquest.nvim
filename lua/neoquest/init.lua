local M = {}

M.config = {}

local DEFAULT_CONFIG = {}

-- Command dispatch table. Each key maps to :NeoQuest <key>.
-- Empty string = bare :NeoQuest with no subcommand.
local COMMANDS = {
  ["arcade"] = function() require("neoquest.arcade").open() end,
  ["duel"] = function()
    local target = vim.env.NEOQUEST_DUEL_TARGET
    local opts = {}
    if type(target) == "string" and target ~= "" then
      opts.code = target
    end
    require("neoquest.arcade.duel").open(opts)
  end,
  ["learn"] = function() require("neoquest.learn").open() end,
  [""] = function()
    local state = require("neoquest.progress").load()
    -- First-run: go straight to the dashboard so the player can hit 's' to start
    require("neoquest.ui").dashboard(state)
  end,

  ["start"] = function()
    require("neoquest.engine").start()
  end,

  ["dashboard"] = function()
    local state = require("neoquest.progress").load()
    require("neoquest.ui").dashboard(state)
  end,

  ["hint"] = function()
    require("neoquest.hints").reveal()
  end,

  ["skip"] = function()
    require("neoquest.engine").skip()
  end,

  ["stats"] = function()
    require("neoquest.ui").stats()
  end,

  ["scan"] = function()
    local detector = require("neoquest.detector")
    detector.invalidate()
    detector.scan()
    vim.notify("NeoQuest scan complete:\n" .. detector.summary(), vim.log.levels.INFO)
  end,

  ["reset"] = function()
    require("neoquest.progress").reset()
  end,

  ["create"] = function()
    vim.ui.input({ prompt = "Describe your mission: " }, function(input)
      if not input or input == "" then return end
      vim.notify("NeoQuest: generating mission...", vim.log.levels.INFO)
      require("neoquest.ai_mission").generate(input, function(mission, err)
        if err then
          vim.notify("NeoQuest create: " .. err, vim.log.levels.ERROR)
          return
        end
        require("neoquest.ui").preview_custom_mission(mission, function(confirmed)
          if not confirmed then
            vim.notify("NeoQuest: mission discarded.", vim.log.levels.INFO)
            return
          end
          require("neoquest.ai_mission").save(mission)
          vim.notify("NeoQuest: custom mission saved! Use :NeoQuest start to play it.", vim.log.levels.INFO)
        end)
      end)
    end)
  end,

  ["coach"] = function()
    local engine = require("neoquest.engine")
    local last   = engine.last_attempt()
    if not last then
      vim.notify("NeoQuest: complete a mission first to get coaching.", vim.log.levels.INFO)
      return
    end
    vim.notify("NeoQuest: asking AI coach...", vim.log.levels.INFO)
    require("neoquest.ai").coach(last.mission, last.result, function(text)
      require("neoquest.ui").show_coach(text)
    end)
  end,

  ["chapters"] = function()
    local state = require("neoquest.progress").load()
    local ui    = require("neoquest.ui")
    ui.chapter_select(state, function(ch_num)
      if not ch_num then return end
      ui.chapter_intro(ch_num, state, function(proceed)
        if proceed then require("neoquest.engine").load_chapter(ch_num) end
      end)
    end)
  end,

  ["battle"] = function()
    vim.notify("NeoQuest: Battle mode coming in Phase 10.", vim.log.levels.INFO)
  end,

  ["leaderboard"] = function()
    vim.notify("NeoQuest: Leaderboard coming in Phase 10.", vim.log.levels.INFO)
  end,

  ["login"] = function()
    vim.notify("NeoQuest: Login coming in Phase 10.", vim.log.levels.INFO)
  end,
}

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", DEFAULT_CONFIG, opts or {})
  -- Register VimLeavePre session summary (once per session)
  require("neoquest.session").register_exit_autocmd()
end

function M.command(args)
  local subcommand = args:match("^(%S*)") or ""

  -- Special case: :NeoQuest duel [CODE|INVITE]
  if subcommand == "duel" then
    local arg = args:match("^duel%s+(%S+)")
    local opts = {}
    if arg and arg ~= "" then
      opts.code = arg
    elseif vim.env.NEOQUEST_DUEL_TARGET and vim.env.NEOQUEST_DUEL_TARGET ~= "" then
      opts.code = vim.env.NEOQUEST_DUEL_TARGET
    end
    require("neoquest.arcade.duel").open(opts)
    return
  end

  -- Special case: :NeoQuest chapter {n}
  if subcommand == "chapter" then
    local n_str = args:match("^chapter%s+(%S+)")
    local n     = n_str and tonumber(n_str)
    if not n or n < 1 or n > 12 then
      vim.notify(
        "NeoQuest: usage: :NeoQuest chapter {1-12}",
        vim.log.levels.WARN
      )
      return
    end
    require("neoquest.engine").load_chapter(math.floor(n))
    return
  end

  local handler = COMMANDS[subcommand]
  if handler then
    handler()
  else
    vim.notify(
      "NeoQuest: unknown command '" .. subcommand .. "'. Run :NeoQuest for help.",
      vim.log.levels.WARN
    )
  end
end

return M
