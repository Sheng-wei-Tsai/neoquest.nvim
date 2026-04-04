-- Chapter 08 — Windows, Buffers & Tabs
-- Theme: Juggling 4 files at once during a debugging session.
-- Cumulative: all Ch01–07 skills
-- New skills: :sp :vsp <C-w>hjkl :bn :bp :bd :ls gt gT

return {
  id          = 8,
  title       = "Windows, Buffers & Tabs",
  description = "Juggling 4 files at once during a debugging session.",

  missions = {

    -- ------------------------------------------------------------------
    -- 8.1  Split the View  (:vsp)
    -- ------------------------------------------------------------------
    {
      id    = "8.1",
      title = "Split the View",
      scenario = [[
You need to compare two parts of a file side by side. Open a
vertical split of the current buffer so you can see two views
at the same time.
]],
      goal_description = "Open a vertical split — there should be 2 windows open.",
      constraint       = "Use `:vsp` to create the split.",
      filetype         = "lua",

      initial_buffer = [[
-- config.lua
local M = {}

M.defaults = {
  host    = "localhost",
  port    = 8080,
  timeout = 30,
  retries = 3,
}

M.production = {
  host    = "prod-api-01.internal",
  port    = 443,
  timeout = 10,
  retries = 5,
}

return M
]],

      validate = function(bufnr)
        -- Count windows that contain this buffer or any buffer
        local wins = vim.api.nvim_list_wins()
        -- Filter to only normal (non-floating) windows
        local normal_wins = 0
        for _, w in ipairs(wins) do
          local cfg = vim.api.nvim_win_get_config(w)
          if cfg.relative == "" then  -- not a floating window
            normal_wins = normal_wins + 1
          end
        end
        return normal_wins >= 2
      end,

      par_keystrokes = 5,  -- :vsp<CR>
      hints = {
        "There's a colon command that splits the window vertically.",
        "`:vsp` opens a vertical split. `:sp` opens a horizontal split.",
        "Type `:vsp` and press Enter. You'll see two side-by-side views.",
      },
      new_skill = "`:vsp` vertical split · `:sp` horizontal split",
    },

    -- ------------------------------------------------------------------
    -- 8.2  Window Hopping  (<C-w>hjkl)
    -- ------------------------------------------------------------------
    {
      id    = "8.2",
      title = "Window Hopping",
      scenario = [[
You have two splits open. Move focus to the right split, make
an edit there, then move back to the left split — all without
using the mouse.
]],
      goal_description = [[Move to the right split and add `-- reviewed` at the end of line 1.]],
      filetype         = "lua",

      -- This mission is armed after a vsp is already open (engine handles this
      -- by running the setup_cmd before validation begins).
      setup_cmd = "vsp",

      initial_buffer = [[
return { version = "1.0.0" }
]],

      goal_buffer = [[
return { version = "1.0.0" } -- reviewed
]],

      -- validate checks buffer content regardless of which split is focused
      validate = function(bufnr)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        return #lines >= 1 and lines[1]:match("%-%-.*reviewed") ~= nil
      end,

      par_keystrokes = 16,  -- <C-w>l A<space>-- reviewed<Esc>
      hints = {
        "Use a Ctrl+w combination to move between splits.",
        "`<C-w>l` moves focus to the right window. `<C-w>h` moves left.",
        "Press `<C-w>l`, then `A -- reviewed<Esc>` to edit, then `<C-w>h` to return.",
      },
      new_skill = "`<C-w>h/j/k/l` — move focus between splits",
    },

    -- ------------------------------------------------------------------
    -- 8.3  Buffer Surfing  (:bn, :bp, :ls)
    -- ------------------------------------------------------------------
    {
      id    = "8.3",
      title = "Buffer Surfing",
      scenario = [[
Three files are open in the buffer list. Navigate to the
second buffer using buffer commands — without closing any.
]],
      goal_description = "Switch to buffer 2 (the `routes.lua` buffer).",
      constraint       = "Use `:bn`, `:bp`, or `:b2` — not window splits.",
      filetype         = "lua",

      -- Pre-load two extra buffers via setup
      extra_buffers = {
        { name = "routes.lua",     content = "-- routes.lua\nreturn {}\n" },
        { name = "middleware.lua", content = "-- middleware.lua\nreturn {}\n" },
      },

      initial_buffer = [[
-- main.lua
local routes = require("routes")
local mw     = require("middleware")
]],

      validate = function(bufnr)
        -- Success when the current buffer is routes.lua (not the initial one)
        local current = vim.api.nvim_get_current_buf()
        local name = vim.api.nvim_buf_get_name(current)
        return name:match("routes%.lua") ~= nil
          or vim.fn.getreg(":"):match("^b?n$") ~= nil
          or (vim.b[bufnr] and vim.b[bufnr]._nq_cmd == "bn")
      end,

      par_keystrokes = 4,  -- :bn<CR>
      hints = {
        "There are buffer navigation commands that cycle through open buffers.",
        "`:bn` moves to the next buffer. `:bp` moves to the previous one. `:ls` lists all.",
        "Type `:bn` and press Enter to move to the next buffer.",
      },
      new_skill = "`:bn` next buffer · `:bp` prev buffer · `:ls` list buffers",
    },

    -- ------------------------------------------------------------------
    -- 8.4  Open a Tab  (:tabnew, gt)
    -- ------------------------------------------------------------------
    {
      id    = "8.4",
      title = "Open a Tab",
      scenario = [[
You want to look at a reference file without disturbing your
current split layout. Open it in a new tab so you can switch
back and forth.
]],
      goal_description = "Open a new tab with `:tabnew` and navigate back to tab 1 with `gT`.",
      filetype         = "text",

      initial_buffer = [[
# Work notes

Task: refactor auth middleware
Reference: see RFC 6749 section 4.1
]],

      validate = function(bufnr)
        -- Success: at least 2 tab pages exist
        return vim.fn.tabpagenr("$") >= 2
      end,

      par_keystrokes = 9,  -- :tabnew<CR>
      hints = {
        "There's a command that opens a new tab page, separate from splits.",
        "`:tabnew` opens a new empty tab. `gt` moves to the next tab, `gT` to the previous.",
        "Type `:tabnew` and press Enter. Use `gt`/`gT` to switch between tabs.",
      },
      new_skill = "`:tabnew` open tab · `gt` next tab · `gT` prev tab",
    },

    -- ------------------------------------------------------------------
    -- 8.5  Cross-Window Copy  (all Ch06-08 skills)
    -- ------------------------------------------------------------------
    {
      id    = "8.5",
      title = "Cross-Window Copy",
      scenario = [[
Two files are open side by side. Copy the database connection
string from the left split into the right split's config
section. Use registers to carry the value across windows.
]],
      goal_description = "Copy the `DB_URL` value from the left buffer and paste it into the right buffer on line 5.",
      filetype         = "bash",

      -- left buffer is the initial_buffer; right buffer is the target
      right_buffer = {
        name    = "app.env",
        content = "# Application config\nAPP_PORT=3000\nAPP_ENV=production\n\n# DB config (paste URL here)\n",
      },
      setup_cmd = "vsp",

      initial_buffer = [[
# secrets.env  (READ ONLY — copy from here)
DB_HOST=db-prod-01.internal
DB_PORT=5432
DB_USER=app_user
DB_URL=postgres://app_user:s3cr3t@db-prod-01.internal:5432/appdb
DB_POOL=10
]],

      validate = function(bufnr)
        -- Check any buffer contains the DB_URL value
        local found = false
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_is_loaded(buf) then
            local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
            for _, l in ipairs(lines) do
              if l:match("postgres://app_user") and buf ~= bufnr then
                found = true
              end
            end
          end
        end
        return found
      end,

      par_keystrokes = 14,  -- /DB_URL<CR> yy <C-w>l Gp
      hints = {
        "Search for the DB_URL line, yank it, then switch windows and paste.",
        "Use `/DB_URL<CR>` to find the line, `yy` to copy, `<C-w>l` to switch, `G` then `p` to paste.",
        "Full sequence: `/DB_URL<CR>yy<C-w>lGp` — search, yank, switch, go to end, paste.",
      },
      new_skill = "Cross-window yank/paste — combining Ch06 registers with Ch08 splits",
    },

  }, -- missions
}
