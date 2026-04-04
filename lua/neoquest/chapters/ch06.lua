-- Chapter 06 — Registers
-- Theme: Multi-clipboard like a professional. Copy 3 things simultaneously.
-- Cumulative: all Ch01–05 skills
-- New skills: "ayy "ap "+y "+p :reg "0p

return {
  id          = 6,
  title       = "Registers",
  description = "Multi-clipboard like a professional. Copy 3 things simultaneously.",

  missions = {

    -- ------------------------------------------------------------------
    -- 6.1  Two Clipboards  ("ayy, "ap)
    -- ------------------------------------------------------------------
    {
      id    = "6.1",
      title = "Two Clipboards",
      scenario = [[
You need to copy two different import lines and paste them at
the bottom of the file — in order. Use named registers so
both are available simultaneously.
]],
      goal_description = [[Copy line 2 into register `a` and line 3 into register `b`, then paste both at the end in order.]],
      filetype         = "python",
      initial_cursor   = { 2, 0 },

      initial_buffer = [[
# dependencies

import os
import sys

# paste the two imports below this line:
]],

      goal_buffer = [[
# dependencies

import os
import sys

# paste the two imports below this line:
import os
import sys
]],

      par_keystrokes = 14,  -- "ayy j"byy G"ap"bp
      hints = {
        "You can save yanked text into named registers to keep multiple copies.",
        "`\"ayy` yanks the current line into register `a`. `\"ap` pastes from register `a`.",
        "Yank line 2 with `\"ayy`, line 3 with `\"byy`, go to end with `G`, then `\"ap\"bp`.",
      },
      new_skill = [[`"ayy` yank into register a · `"ap` paste from register a]],
    },

    -- ------------------------------------------------------------------
    -- 6.2  System Clipboard  ("+y, "+p)
    -- ------------------------------------------------------------------
    {
      id    = "6.2",
      title = "System Clipboard",
      scenario = [[
You need to copy the connection string from this config file
into the system clipboard so you can paste it into a terminal.
Yank the line into the `+` register.
]],
      goal_description = "Yank the `DATABASE_URL` line into the system clipboard register (`+`).",
      filetype         = "bash",
      initial_cursor   = { 4, 0 },

      initial_buffer = [[
# Database configuration
# Copy the URL below to set in your shell

DATABASE_URL=postgres://admin:s3cr3t@db-prod-01:5432/myapp
REDIS_URL=redis://cache-01:6379/0
]],

      validate = function(bufnr)
        if not vim.fn.has("clipboard") then
          -- If no clipboard support, accept "+yy attempt via register check
          return vim.fn.getreg("+"):match("DATABASE_URL") ~= nil
            or vim.fn.getreg("*"):match("DATABASE_URL") ~= nil
        end
        return vim.fn.getreg("+"):match("DATABASE_URL") ~= nil
      end,

      par_keystrokes = 4,  -- "+yy
      hints = {
        "Neovim has a special register that maps to the system clipboard.",
        "The `+` register is the system clipboard. Prefix any yank with `\"+`.",
        "Press `\"+yy` to yank the current line into the system clipboard.",
      },
      new_skill = [[`"+y` yank to system clipboard · `"+p` paste from system clipboard]],
    },

    -- ------------------------------------------------------------------
    -- 6.3  The Yank Register  ("0p)
    -- ------------------------------------------------------------------
    {
      id    = "6.3",
      title = "The Yank Register",
      scenario = [[
You yanked a function signature, then accidentally deleted a
line (which overwrote the default register). Paste your
original yank — not the deleted line — using the yank register.
]],
      goal_description = "Paste the previously yanked `func connect()` line at the end, not the deleted line.",
      filetype         = "go",
      initial_cursor   = { 3, 0 },

      initial_buffer = [[
package db

func connect() error {
  return nil
}

// paste the function signature here:
]],

      goal_buffer = [[
package db

func connect() error {
  return nil
}

// paste the function signature here:
func connect() error {
]],

      validate = function(bufnr)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        -- Last non-empty line should be the func signature, not "return nil" or "}"
        for i = #lines, 1, -1 do
          if lines[i] ~= "" then
            return lines[i] == "func connect() error {"
          end
        end
        return false
      end,

      par_keystrokes = 9,  -- yy jdd G"0p  (yank, delete a line, paste from yank reg)
      hints = {
        "After a `dd`, the default register `\"` holds the deleted text, not your yank.",
        "Register `0` always holds the last thing you yanked with `y` — never overwritten by `d`.",
        "Yank the func line with `yy`, delete another line with `dd`, then paste with `\"0p`.",
      },
      new_skill = [[`"0p` — paste from yank register (unaffected by deletes)]],
    },

    -- ------------------------------------------------------------------
    -- 6.4  Inspect the Registers  (:reg)
    -- ------------------------------------------------------------------
    {
      id    = "6.4",
      title = "Inspect the Registers",
      scenario = [[
You have been copying text throughout this session but can't
remember which register holds which value. Open the register
listing to inspect all available registers.
]],
      goal_description = "Open the `:reg` register viewer.",
      constraint       = "Use the `:reg` command.",
      filetype         = "text",

      initial_buffer = [[
-- Session notes --
alpha content
beta content
gamma content
]],

      validate = function(bufnr)
        local cmd = vim.b[bufnr]._nq_cmd or ""
        return cmd == "reg" or cmd:match("^reg%s") ~= nil
      end,

      par_keystrokes = 4,  -- :reg<CR>
      hints = {
        "There's a colon command that shows all register contents.",
        "`:reg` or `:registers` displays the contents of every register.",
        "Type `:reg` and press Enter.",
      },
      new_skill = "`:reg` — view all register contents",
    },

  }, -- missions
}
