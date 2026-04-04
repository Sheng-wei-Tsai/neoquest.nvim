-- Chapter 09 — Your Plugins (Dynamic)
-- Theme: The game scans your config and generates missions for what you have.
-- This chapter is personalised: build(profile) is called at runtime.
-- Each plugin has a mission template. Uninstalled plugins are skipped or
-- replaced with a native-equivalent mission so the chapter always has content.

local M = {}

M.id          = 9
M.title       = "Your Plugins"
M.description = "Missions personalised to the plugins you have installed."

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

-- Replace <leader> placeholder with the player's actual leader display string.
local function sub_leader(s, leader)
  return s:gsub("<leader>", leader)
end

-- ---------------------------------------------------------------------------
-- Plugin mission templates
-- Each entry: { plugin = "name.nvim", mission = { ... } }
-- mission.keymap: display string shown in hints (uses <leader> placeholder)
-- ---------------------------------------------------------------------------

local PLUGIN_MISSIONS = {

  -- Telescope ---------------------------------------------------------------
  {
    plugin = "telescope.nvim",
    mission = function(profile)
      local km = profile.keymaps.telescope_find_files or "<leader>ff"
      return {
        id    = "9.tel.1",
        title = "Fuzzy File Finder",
        scenario = sub_leader(string.format([[
Telescope is installed. Use `%s` to open the fuzzy file
finder and navigate to any file in your project by name.
]], km), profile.leader),
        goal_description = sub_leader(
          string.format("Open Telescope file finder with `%s` and select any file.", km),
          profile.leader),
        filetype = "text",
        initial_buffer = "-- Open Telescope and pick any file to complete this mission.",
        validate = function(bufnr)
          -- Success: a different buffer is now current (they picked a file)
          local current = vim.api.nvim_get_current_buf()
          return current ~= bufnr
        end,
        par_keystrokes = 3,
        hints = {
          "Open the fuzzy finder with your leader key shortcut.",
          sub_leader(string.format("`%s` opens Telescope's file picker.", km), profile.leader),
          sub_leader(string.format("Press `%s`, start typing a filename, and press Enter.", km), profile.leader),
        },
        new_skill = sub_leader(string.format("`%s` — fuzzy find files with Telescope", km), profile.leader),
        requires_plugin = "telescope.nvim",
      }
    end,
  },

  {
    plugin = "telescope.nvim",
    mission = function(profile)
      local km = profile.keymaps.telescope_live_grep or "<leader>fg"
      return {
        id    = "9.tel.2",
        title = "Live Grep",
        scenario = sub_leader(string.format([[
Use Telescope's live grep (`%s`) to search for the string
`TODO` across your entire project without leaving Neovim.
]], km), profile.leader),
        goal_description = sub_leader(
          string.format("Open Telescope live grep with `%s` and search for `TODO`.", km),
          profile.leader),
        filetype = "text",
        initial_buffer = "-- Use live grep to search your project.",
        validate = function(bufnr)
          -- Accept if telescope buffer was opened (any Telescope prompt)
          for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            local bt = vim.api.nvim_get_option_value("buftype", { buf = buf })
            if bt == "prompt" then return true end
          end
          -- Or if they completed and landed in a new buffer
          return vim.api.nvim_get_current_buf() ~= bufnr
        end,
        par_keystrokes = 4,
        hints = {
          "Use your live grep shortcut to search project-wide.",
          sub_leader(string.format("`%s` opens Telescope live grep.", km), profile.leader),
          sub_leader(string.format("Press `%s`, type `TODO`, and press Enter.", km), profile.leader),
        },
        new_skill = sub_leader(string.format("`%s` — live grep across project with Telescope", km), profile.leader),
        requires_plugin = "telescope.nvim",
      }
    end,
  },

  -- File tree (neo-tree or nvim-tree) ---------------------------------------
  {
    plugin = "neo-tree.nvim",
    fallback_plugin = "nvim-tree.lua",
    mission = function(profile)
      local has_neotree = profile.plugins_set["neo-tree.nvim"]
      local km = has_neotree
        and (profile.keymaps.neotree_toggle or "<leader>e")
        or  (profile.keymaps.nvimtree_toggle or "<leader>e")
      local plugin_name = has_neotree and "Neo-tree" or "nvim-tree"
      return {
        id    = "9.tree.1",
        title = "File Tree Navigation",
        scenario = sub_leader(string.format([[
%s is installed. Open the file tree with `%s`, navigate
to a nested file using `hjkl`, and open it.
]], plugin_name, km), profile.leader),
        goal_description = sub_leader(
          string.format("Open the file tree with `%s` and open any file.", km),
          profile.leader),
        filetype = "text",
        initial_buffer = "-- Open the file tree and navigate to any file.",
        validate = function(bufnr)
          return vim.api.nvim_get_current_buf() ~= bufnr
        end,
        par_keystrokes = 4,
        hints = {
          "Open your file tree panel with its toggle shortcut.",
          sub_leader(string.format("`%s` toggles the file tree.", km), profile.leader),
          sub_leader(string.format("Press `%s`, navigate with `hjkl`, and press Enter to open.", km), profile.leader),
        },
        new_skill = sub_leader(string.format("`%s` — toggle file tree", km), profile.leader),
        requires_plugin = has_neotree and "neo-tree.nvim" or "nvim-tree.lua",
      }
    end,
  },

  -- Harpoon -----------------------------------------------------------------
  {
    plugin = "harpoon",
    mission = function(profile)
      local km_add  = profile.keymaps.harpoon_add  or "<leader>a"
      local km_menu = profile.keymaps.harpoon_menu or "<C-e>"
      return {
        id    = "9.harpoon.1",
        title = "Mark and Jump",
        scenario = sub_leader(string.format([[
Harpoon is installed. Mark the current file with `%s`,
then open the Harpoon menu with `%s` to see your marks.
]], km_add, km_menu), profile.leader),
        goal_description = sub_leader(
          string.format("Add the current buffer to Harpoon with `%s`.", km_add),
          profile.leader),
        filetype = "lua",
        initial_buffer = "-- Mark this file with Harpoon, then view your marks list.",
        validate = function(bufnr)
          -- Check if harpoon has this file marked
          local ok, harpoon = pcall(require, "harpoon")
          if not ok then return false end
          -- harpoon v2 API
          if harpoon.get_mark_config then
            local marks = harpoon:list()
            return marks and marks:length() > 0
          end
          -- harpoon v1 API
          local ok2, mark = pcall(require, "harpoon.mark")
          if ok2 then
            local marks = mark.get_current_list()
            return marks and #marks > 0
          end
          -- Fallback: accept if menu was opened (any Telescope-like prompt)
          local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
          return cmd:match("harpoon") ~= nil
        end,
        par_keystrokes = 3,
        hints = {
          "Mark files with Harpoon to jump between them instantly.",
          sub_leader(string.format("`%s` adds the current file to your Harpoon list.", km_add), profile.leader),
          sub_leader(string.format("Press `%s` to mark, then `%s` to open the menu.", km_add, km_menu), profile.leader),
        },
        new_skill = sub_leader(string.format("`%s` mark file · `%s` open Harpoon menu", km_add, km_menu), profile.leader),
        requires_plugin = "harpoon",
      }
    end,
  },

  -- Leap / Flash ------------------------------------------------------------
  {
    plugin = "leap.nvim",
    fallback_plugin = "flash.nvim",
    mission = function(profile)
      local has_leap  = profile.plugins_set["leap.nvim"]
      local km        = has_leap
        and (profile.keymaps.leap_forward or "s")
        or  (profile.keymaps.flash_jump   or "s")
      local plugin_name = has_leap and "Leap" or "Flash"
      return {
        id    = "9.leap.1",
        title = "Two-Key Jump",
        scenario = string.format([[
%s is installed. Use `%s` followed by two label characters
to jump to any visible word on screen in 2-3 keystrokes.
]], plugin_name, km),
        goal_description = string.format(
          "Use `%s` to jump to a word at least 5 lines away.", km),
        filetype = "markdown",
        initial_buffer = [[
# Section One

First paragraph with some content here.
Another line of text in this section.

# Section Two

More content in the second section.
Target word: **destination** — jump here.

# Section Three

Final section with closing remarks.
This mission is complete once you land on `destination`.
]],
        validate = function(bufnr)
          local c = cur(bufnr)
          if not c then return false end
          -- Success if cursor is on line 9 (the destination line)
          return c[1] == 9
        end,
        par_keystrokes = 3,
        hints = {
          string.format("Use `%s` to start a jump, then type the first two characters of your target.", km),
          string.format("`%s` opens leap/flash mode. Type the first 2 chars of `destination`.", km),
          string.format("Press `%sde` and select the label to jump to `destination`.", km),
        },
        new_skill = string.format("`%s<chars>` — jump to any visible word in 2 keystrokes", km),
        requires_plugin = has_leap and "leap.nvim" or "flash.nvim",
      }
    end,
  },

  -- Oil.nvim ----------------------------------------------------------------
  {
    plugin = "oil.nvim",
    mission = function(profile)
      local km = profile.keymaps.oil_open or "-"
      return {
        id    = "9.oil.1",
        title = "Edit the Filesystem",
        scenario = string.format([[
Oil.nvim lets you edit the filesystem like a buffer. Press
`%s` to open the parent directory, then rename any file by
editing its name directly in the buffer.
]], km),
        goal_description = string.format(
          "Open Oil with `%s` and navigate the directory buffer.", km),
        filetype = "text",
        initial_buffer = "-- Open Oil and explore the filesystem as a buffer.",
        validate = function(bufnr)
          -- Oil buffers have filetype "oil" or scheme "oil://"
          for _, buf in ipairs(vim.api.nvim_list_bufs()) do
            if vim.api.nvim_buf_is_loaded(buf) then
              local ft = vim.api.nvim_get_option_value("filetype", { buf = buf })
              local name = vim.api.nvim_buf_get_name(buf)
              if ft == "oil" or name:match("^oil://") then return true end
            end
          end
          return false
        end,
        par_keystrokes = 1,
        hints = {
          "Open the parent directory as an editable buffer.",
          string.format("`%s` opens Oil in the current file's directory.", km),
          string.format("Press `%s` to open the Oil buffer.", km),
        },
        new_skill = string.format("`%s` — open parent dir in Oil (edit filesystem as buffer)", km),
        requires_plugin = "oil.nvim",
      }
    end,
  },

  -- mini.surround / nvim-surround -------------------------------------------
  {
    plugin = "mini.surround",
    fallback_plugin = "nvim-surround",
    mission = function(profile)
      local has_mini = profile.plugins_set["mini.surround"]
      local km_add   = has_mini
        and (profile.keymaps.mini_surround_add    or "gsa")
        or  (profile.keymaps.surround_normal       or "ys")
      local plugin_name = has_mini and "mini.surround" or "nvim-surround"
      local example     = has_mini and "gsaiw(" or "ysiw("
      return {
        id    = "9.surround.1",
        title = "Wrap It Up",
        scenario = string.format([[
%s is installed. Wrap the word `config` on line 2 in
parentheses using the surround operator.
]], plugin_name),
        goal_description = "Surround the word `config` with parentheses: `(config)`.",
        filetype = "lua",
        initial_cursor = { 2, 7 },
        initial_buffer = [[
local M = {}
local config = require("config")
return M
]],
        goal_buffer = [[
local M = {}
local (config) = require("config")
return M
]],
        par_keystrokes = 5,
        hints = {
          "Use your surround plugin to wrap the word without entering Insert mode.",
          string.format("`%s` is the add-surround operator. Follow it with a motion and the delimiter.", km_add),
          string.format("Try `%s` with cursor on `config`.", example),
        },
        new_skill = string.format("`%s` — add surround around motion/text object", km_add),
        requires_plugin = has_mini and "mini.surround" or "nvim-surround",
      }
    end,
  },

  -- comment.nvim / mini.comment ---------------------------------------------
  {
    plugin = "comment.nvim",
    fallback_plugin = "mini.comment",
    mission = function(profile)
      local has_comment = profile.plugins_set["comment.nvim"]
                       or profile.plugins_set["mini.comment"]
      return {
        id    = "9.comment.1",
        title = "Toggle the Comment",
        scenario = [[
Your comment plugin is installed. Comment out the three
`debug_*` lines in this config using the `gc` operator and
a motion — in a single command.
]],
        goal_description = "Comment out lines 4–6 (the three `debug_` lines) using `gc`.",
        filetype = "lua",
        initial_cursor = { 4, 0 },
        initial_buffer = [[
local config = {
  host    = "localhost",
  port    = 8080,
  debug_sql   = true,
  debug_http  = true,
  debug_cache = false,
  timeout = 30,
}
]],
        goal_buffer = [[
local config = {
  host    = "localhost",
  port    = 8080,
  -- debug_sql   = true,
  -- debug_http  = true,
  -- debug_cache = false,
  timeout = 30,
}
]],
        par_keystrokes = 5,  -- gc2j (comment operator + 2j motion)
        hints = {
          "Use the comment operator with a motion to comment multiple lines at once.",
          "`gc` is the comment toggle operator. Follow it with a motion like `j` or `2j`.",
          "Try `gc2j` with cursor on line 4 to comment 3 lines at once.",
        },
        new_skill = "`gc<motion>` — toggle comment over motion range",
        requires_plugin = has_comment and "comment.nvim" or "mini.comment",
      }
    end,
  },

  -- zen-mode ----------------------------------------------------------------
  {
    plugin = "zen-mode.nvim",
    mission = function(profile)
      return {
        id    = "9.zen.1",
        title = "Enter the Zone",
        scenario = [[
zen-mode.nvim is installed. Enter focus mode to remove all
distractions while you work on a critical document.
]],
        goal_description = "Open Zen Mode with `:ZenMode`.",
        filetype = "markdown",
        initial_buffer = [[
# Critical Review Notes

This document requires your full attention.
Open Zen Mode to remove all distractions.
]],
        validate = function(bufnr)
          -- zen-mode sets a global or creates a specific window
          local ok, zen = pcall(require, "zen-mode")
          if ok and zen and zen.is_open then
            return zen.is_open()
          end
          -- Fallback: check if the window count dropped (zen hides UI)
          local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
          return cmd == "ZenMode"
        end,
        par_keystrokes = 8,  -- :ZenMode<CR>
        hints = {
          "There's a command that enters a distraction-free writing mode.",
          "`:ZenMode` toggles the zen-mode focus layout.",
          "Type `:ZenMode` and press Enter.",
        },
        new_skill = "`:ZenMode` — distraction-free focus mode",
        requires_plugin = "zen-mode.nvim",
      }
    end,
  },
}

-- ---------------------------------------------------------------------------
-- Native fallback missions (used when no plugin-specific missions fire)
-- ---------------------------------------------------------------------------

local NATIVE_FALLBACKS = {
  {
    id    = "9.native.1",
    title = "Command Palette",
    scenario = [[
No fuzzy finder plugin was detected. Use the built-in
`:find` command to open a file by partial name.
]],
    goal_description = "Use `:find` to open any Lua file in the project.",
    filetype = "text",
    initial_buffer = "-- Use :find <partial-name><Tab> to open a file.",
    validate = function(bufnr)
      local current = vim.api.nvim_get_current_buf()
      if current == bufnr then return false end
      local name = vim.api.nvim_buf_get_name(current)
      return name:match("%.lua$") ~= nil
    end,
    par_keystrokes = 10,
    hints = {
      "`:find` searches the path for files matching a pattern.",
      "`:find *.lua` lists Lua files. Press Tab to cycle through matches.",
      "Type `:find *.lua` and press Tab, then Enter to open.",
    },
    new_skill = "`:find <pattern>` — open file by name with path search",
  },
  {
    id    = "9.native.2",
    title = "Quickfix Navigation",
    scenario = [[
Use `:vimgrep` to search for `TODO` across all Lua files,
then navigate the results in the quickfix list.
]],
    goal_description = "Run `:vimgrep /TODO/ **/*.lua` and navigate results with `:cn`.",
    filetype = "lua",
    initial_buffer = [[
-- TODO: improve error handling
local M = {}

-- TODO: add tests
function M.run() end

return M
]],
    validate = function(bufnr)
      local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
      return cmd:match("vimgrep") ~= nil or vim.fn.getqflist({ size = 0 }).size > 0
    end,
    par_keystrokes = 22,
    hints = {
      "`:vimgrep` searches files and populates the quickfix list.",
      "`:vimgrep /TODO/ **/*.lua` finds all TODOs in Lua files.",
      "Run the vimgrep command, then use `:cn` and `:cp` to navigate results.",
    },
    new_skill = "`:vimgrep /pattern/ files` — project search into quickfix list",
  },
}

-- ---------------------------------------------------------------------------
-- build(profile) — assembles missions at runtime
-- ---------------------------------------------------------------------------

function M.build(profile)
  local missions = {}
  local plugins_set = profile.plugins_set or {}
  local added_ids = {}

  local function add(m)
    if not added_ids[m.id] then
      added_ids[m.id] = true
      table.insert(missions, m)
    end
  end

  -- Walk the plugin mission templates
  for _, entry in ipairs(PLUGIN_MISSIONS) do
    local primary  = entry.plugin
    local fallback = entry.fallback_plugin
    if plugins_set[primary] or (fallback and plugins_set[fallback]) then
      local ok, m = pcall(entry.mission, profile)
      if ok and type(m) == "table" then
        add(m)
      end
    end
  end

  -- If fewer than 3 plugin missions, pad with native fallbacks
  local native_idx = 1
  while #missions < 3 and native_idx <= #NATIVE_FALLBACKS do
    add(NATIVE_FALLBACKS[native_idx])
    native_idx = native_idx + 1
  end

  -- Always include at least the native fallbacks if nothing was detected
  if #missions == 0 then
    for _, m in ipairs(NATIVE_FALLBACKS) do add(m) end
  end

  return missions
end

return M
