-- Chapter 11 — Git Integration
-- Theme: A full feature branch workflow without leaving Neovim.
-- Prerequisite: fugitive, lazygit, or gitsigns installed.
-- New skills: stage hunk, :Git diff, ]c/[c, :Git commit, :Git blame
--
-- build(profile) detects which git plugin is available and adapts keymaps.

local M = {}

M.id          = 11
M.title       = "Git Integration"
M.description = "A full feature branch workflow without leaving Neovim."

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function has_float()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    if vim.api.nvim_win_get_config(win).relative ~= "" then return true end
  end
  return false
end

local function has_qf()
  return vim.fn.getqflist({ size = 0 }).size > 0
end

-- Run a git command and return stdout (empty string on failure).
local function git(cmd)
  if vim.fn.executable("git") == 0 then return "" end
  local out = vim.fn.system("git " .. cmd .. " 2>/dev/null")
  return (vim.v.shell_error == 0) and out or ""
end

-- True when we're inside a git repo.
local function in_git_repo()
  return git("rev-parse --is-inside-work-tree"):match("true") ~= nil
end

-- ---------------------------------------------------------------------------
-- Git-tool detection
-- ---------------------------------------------------------------------------

local function detect_git_tools(profile)
  local p = profile.plugins_set
  return {
    has_fugitive  = p["vim-fugitive"]  or p["fugitive.vim"] or false,
    has_gitsigns  = p["gitsigns.nvim"] or false,
    has_lazygit   = p["lazygit.nvim"]  or p["lazygit"]      or false,
    has_diffview  = p["diffview.nvim"] or false,
    git_available = vim.fn.executable("git") == 1,
  }
end

-- ---------------------------------------------------------------------------
-- build(profile)
-- ---------------------------------------------------------------------------

function M.build(profile)
  local tools   = detect_git_tools(profile)
  local leader  = profile.leader

  if not tools.git_available then
    vim.notify("NeoQuest Ch11: git not found in PATH. Install git to unlock Git missions.",
      vim.log.levels.WARN)
    return {}
  end

  if not tools.has_fugitive and not tools.has_gitsigns and not tools.has_lazygit then
    vim.notify(
      "NeoQuest Ch11: No git plugin detected (fugitive/gitsigns/lazygit).\n" ..
      "Install one to unlock Git missions.",
      vim.log.levels.WARN)
    return {}
  end

  -- Resolve keymap for staging a hunk
  local stage_hunk_km = tools.has_gitsigns
    and (profile.keymaps.gitsigns_stage_hunk or (leader .. "hs"))
    or  (leader .. "hs")

  -- Keymap display helpers
  local function lmap(k) return k:gsub("<leader>", leader) end

  return {

    -- ------------------------------------------------------------------
    -- 11.1  Stage a Hunk  (gitsigns <leader>hs)
    -- ------------------------------------------------------------------
    {
      id    = "11.1",
      title = "Stage the Hunk",
      scenario = string.format([[
You changed two sections of a file but only want to stage
one change for the next commit. Use gitsigns to stage just
the hunk under the cursor — not the whole file.
]], ""),
      goal_description = tools.has_gitsigns
        and string.format("Stage the current hunk with `%s`.", lmap(stage_hunk_km))
        or  "Stage a hunk using `:Git add -p` and accepting one hunk.",
      filetype = "lua",

      initial_buffer = [[
-- config.lua
local M = {}

-- CHANGED: new timeout value
M.timeout = 60

M.host = "localhost"
M.port = 8080

-- CHANGED: added debug flag
M.debug = true

return M
]],

      validate = function(bufnr)
        if tools.has_gitsigns then
          -- gitsigns stages hunks; check the index diff shrank
          local staged = git("diff --cached --stat")
          return staged ~= ""
        end
        -- fugitive: check :Git add -p was run
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        return cmd:match("Git") ~= nil or cmd:match("git") ~= nil
          or git("diff --cached --stat") ~= ""
      end,

      par_keystrokes = tools.has_gitsigns and 3 or 10,
      hints = {
        "You can stage individual chunks of a file rather than the whole thing.",
        tools.has_gitsigns
          and string.format("With gitsigns, `%s` stages the hunk under the cursor.", lmap(stage_hunk_km))
          or  "Use `:Git add -p` to interactively choose which hunks to stage.",
        tools.has_gitsigns
          and string.format("Navigate to a changed line and press `%s`.", lmap(stage_hunk_km))
          or  "Run `:Git add -p`, then press `y` to stage the first hunk.",
      },
      new_skill = tools.has_gitsigns
        and string.format("`%s` — stage hunk under cursor (gitsigns)", lmap(stage_hunk_km))
        or  "`:Git add -p` — interactive partial staging",
    },

    -- ------------------------------------------------------------------
    -- 11.2  View the Diff  (:Git diff)
    -- ------------------------------------------------------------------
    {
      id    = "11.2",
      title = "What Changed?",
      scenario = [[
You want to review exactly what changed in the last commit
before pushing. Open the diff view without leaving Neovim.
]],
      goal_description = tools.has_fugitive
        and "Open the diff with `:Git diff HEAD~1`."
        or tools.has_diffview
        and "Open DiffView with `:DiffviewOpen HEAD~1`."
        or "Show the last commit's changes with `:Git diff HEAD~1`.",
      filetype = "text",

      initial_buffer = "-- Run the diff command to see what changed in the last commit.",

      validate = function(bufnr)
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        -- Accept any diff-related command
        if cmd:match("diff") or cmd:match("Diff") then return true end
        -- Or a fugitive/diffview buffer was opened
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_loaded(buf) then
            local name = vim.api.nvim_buf_get_name(buf)
            local ft   = vim.api.nvim_get_option_value("filetype", { buf = buf })
            if name:match("^fugitive://") or ft == "fugitive" or ft == "diff"
              or name:match("DiffviewFile") then
              return true
            end
          end
        end
        return false
      end,

      par_keystrokes = 18,
      hints = {
        "There's a git command that shows changes relative to a previous commit.",
        tools.has_fugitive
          and "`:Git diff HEAD~1` opens a diff split showing the last commit's changes."
          or  "`:Git diff HEAD~1` or `:DiffviewOpen HEAD~1` shows the last commit.",
        tools.has_fugitive
          and "Type `:Git diff HEAD~1` and press Enter."
          or  "Type `:Git diff HEAD~1` and press Enter.",
      },
      new_skill = "`:Git diff HEAD~1` — diff against a previous commit",
    },

    -- ------------------------------------------------------------------
    -- 11.3  Hunk Navigation  (]c, [c)
    -- ------------------------------------------------------------------
    {
      id    = "11.3",
      title = "Jump the Hunks",
      scenario = [[
A file has several changed hunks scattered throughout it.
Navigate directly between them using hunk-jump motions —
no manual searching.
]],
      goal_description = "Use `]c` to jump to the next changed hunk.",
      filetype         = "python",

      initial_buffer = [[
# app.py

import os
import sys  # CHANGED: added sys

def connect():
    return db.connect()

def process(data):
    # CHANGED: added validation
    if data is None:
        raise ValueError("data required")
    return transform(data)

def shutdown():
    pass
]],

      validate = function(bufnr)
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        if cmd == "]c" or cmd == "[c" then return true end

        -- Check cursor moved to a changed line (gitsigns sets signs)
        if tools.has_gitsigns then
          local ok, gs = pcall(require, "gitsigns")
          if ok and gs then
            -- Any cursor movement while gitsigns is active counts
            local win = vim.fn.bufwinid(bufnr)
            if win ~= -1 then
              local c = vim.api.nvim_win_get_cursor(win)
              return c[1] == 4 or c[1] == 10  -- the changed lines
            end
          end
        end
        return false
      end,

      par_keystrokes = 2,
      hints = {
        "There are motions for jumping directly to the next or previous git change.",
        "`]c` jumps to the next hunk (changed section). `[c` jumps to the previous.",
        "Press `]c` to jump to the first changed hunk in the file.",
      },
      new_skill = "`]c` next hunk · `[c` prev hunk",
    },

    -- ------------------------------------------------------------------
    -- 11.4  Commit from Neovim  (:Git commit)
    -- ------------------------------------------------------------------
    {
      id    = "11.4",
      title = "Commit the Work",
      scenario = [[
Your changes are staged. Write a commit message and commit
them without leaving Neovim. The commit buffer will open
for you to type the message.
]],
      goal_description = tools.has_fugitive
        and "Open the commit buffer with `:Git commit`, write a message, and save."
        or  "Run a git commit command from inside Neovim.",
      filetype = "text",

      initial_buffer = "-- Stage some changes first, then run the commit command.",

      validate = function(bufnr)
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        if cmd:match("commit") then return true end
        -- Check if a COMMIT_EDITMSG buffer was opened
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          local name = vim.api.nvim_buf_get_name(buf)
          if name:match("COMMIT_EDITMSG") then return true end
        end
        -- Check recent git log for a new commit
        local log = git("log --oneline -1")
        return log ~= "" and log ~= M._last_log
      end,

      par_keystrokes = 14,
      hints = {
        "You can commit directly from Neovim with a single command.",
        tools.has_fugitive
          and "`:Git commit` opens a split where you type the commit message, then `:wq` to commit."
          or  "`:!git commit -m 'your message'` commits from the command line.",
        tools.has_fugitive
          and "Type `:Git commit`, write your message, then `:wq`."
          or  "Type `:Git commit -m 'message'` and press Enter.",
      },
      new_skill = "`:Git commit` — write commit message and commit from Neovim",
    },

    -- ------------------------------------------------------------------
    -- 11.5  Blame the Line  (:Git blame)
    -- ------------------------------------------------------------------
    {
      id    = "11.5",
      title = "Who Did This?",
      scenario = [[
A bug was introduced on line 8 of this file. Find out who
wrote that line and when — without leaving Neovim.
]],
      goal_description = "Open git blame for this file using `:Git blame`.",
      filetype         = "lua",
      initial_cursor   = { 8, 0 },

      initial_buffer = [[
local M = {}

function M.setup(opts)
  opts = opts or {}
  M.config = vim.tbl_deep_extend("force", M.defaults, opts)
end

M.defaults = { timeout = 0 }  -- BUG: timeout should be 30

function M.run()
  vim.defer_fn(M.execute, M.config.timeout)
end

return M
]],

      validate = function(bufnr)
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        if cmd:match("blame") then return true end
        -- A blame buffer was opened
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_loaded(buf) then
            local ft   = vim.api.nvim_get_option_value("filetype", { buf = buf })
            local name = vim.api.nvim_buf_get_name(buf)
            if ft == "fugitiveblame" or name:match("blame") then
              return true
            end
          end
        end
        return false
      end,

      par_keystrokes = 12,
      hints = {
        "There's a git command that shows who last changed each line of a file.",
        "`:Git blame` opens an annotated view showing commit, author, and date per line.",
        "Type `:Git blame` and press Enter.",
      },
      new_skill = "`:Git blame` — annotate file with commit authorship per line",
    },

  }
end

return M
