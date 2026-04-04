-- Chapter 02 — Motion Mastery
-- Theme: A codebase review — move fast without touching the mouse.
-- Cumulative: all Ch01 skills
-- New skills: w b e gg G 0 $ f F t T { } %

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

-- Return the word under the cursor in the given buffer/window.
local function word_under_cursor(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return "" end
  -- Save current window, switch to the mission window to use expand()
  local cur_win = vim.api.nvim_get_current_win()
  vim.api.nvim_set_current_win(win)
  local word = vim.fn.expand("<cword>")
  vim.api.nvim_set_current_win(cur_win)
  return word
end

return {
  id          = 2,
  title       = "Motion Mastery",
  description = "A codebase review — move fast without touching the mouse.",

  missions = {

    -- ------------------------------------------------------------------
    -- 2.1  Word Jumper  (w, b)
    -- ------------------------------------------------------------------
    {
      id    = "2.1",
      title = "Word Jumper",
      scenario = [[
You're skimming a line of variable declarations looking for
the `timeout` parameter. Jump word-by-word to land on it.
]],
      goal_description = "Move the cursor to the word `timeout`.",
      constraint       = "Use `w` or `b` to jump between words.",
      filetype         = "lua",

      initial_buffer = [[
local host, port, retries, delay, timeout, callback = parse_args(args)
]],

      validate = function(bufnr)
        return word_under_cursor(bufnr) == "timeout"
      end,

      par_keystrokes = 5,  -- wwwww (5 words forward)
      hints = {
        "Use `w` to jump forward one word at a time.",
        "`w` moves to the start of the next word.",
        "Press `w` five times to land on `timeout`.",
      },
      new_skill = "`w` next word · `b` previous word · `e` end of word",
    },

    -- ------------------------------------------------------------------
    -- 2.2  Top and Bottom  (gg, G)
    -- ------------------------------------------------------------------
    {
      id    = "2.2",
      title = "Top and Bottom",
      scenario = [[
You're reviewing a 20-line server config. Jump to the very
last line to check the final directive, then back to the top.
]],
      goal_description = "Navigate to the last line of the file (line 20).",
      constraint       = "Get there in 1 keystroke.",
      filetype         = "conf",

      initial_buffer = [[
# server.conf — production web server configuration

[server]
host     = 0.0.0.0
port     = 443
workers  = 4

[tls]
cert     = /etc/ssl/certs/server.crt
key      = /etc/ssl/private/server.key
ciphers  = TLS_AES_256_GCM_SHA384

[logging]
level    = warn
path     = /var/log/server/app.log
rotate   = daily
max_size = 100M

[shutdown]
timeout  = 30
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] == 20
      end,

      par_keystrokes = 1,  -- G
      hints = {
        "There's a single key that jumps directly to the last line.",
        "`G` (capital G) jumps to the end of the file.",
        "Press `G` to jump to line 20. Use `gg` to return to the top.",
      },
      new_skill = "`G` jump to last line · `gg` jump to first line",
    },

    -- ------------------------------------------------------------------
    -- 2.3  Find the Match  (%)
    -- ------------------------------------------------------------------
    {
      id    = "2.3",
      title = "Find the Match",
      scenario = [[
A function body spans many lines and its closing brace is
off-screen. Your cursor is on the closing `}` at the bottom.
Jump to its matching opening `{` in one keystroke.
]],
      goal_description = "Jump to the `{` that matches the closing `}` on line 14.",
      constraint       = "Use `%` to jump to the matching bracket.",
      filetype         = "go",
      initial_cursor   = { 14, 0 },

      initial_buffer = [[
package main

import "fmt"

func processRequest(req *Request) error {
    if req == nil {
        return fmt.Errorf("nil request")
    }
    if err := req.Validate(); err != nil {
        return err
    }
    return nil
}

}
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] == 5
      end,

      par_keystrokes = 1,  -- %
      hints = {
        "There's a motion that jumps directly between matching brackets.",
        "`%` jumps to the bracket, paren, or brace that matches the one under the cursor.",
        "With cursor on the `}` at line 14, press `%` to jump to line 5.",
      },
      new_skill = "`%` — jump to matching bracket / paren / brace",
    },

    -- ------------------------------------------------------------------
    -- 2.4  Find the Paren  (f)
    -- ------------------------------------------------------------------
    {
      id    = "2.4",
      title = "Find the Paren",
      scenario = [[
You need to inspect the arguments of a function call buried
in the middle of a long line. Jump directly to the opening
parenthesis using a character search.
]],
      goal_description = "Move the cursor to the first `(` on the line.",
      constraint       = "Use `f` to jump directly to the character.",
      filetype         = "python",

      initial_buffer = [[
result = some_module.process_data(input_df, config=cfg, validate=True)
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        if not c then return false end
        local line = vim.api.nvim_buf_get_lines(bufnr, c[1]-1, c[1], false)[1] or ""
        -- col is 0-indexed; check the char at cursor is '('
        return line:sub(c[2]+1, c[2]+1) == "("
      end,

      par_keystrokes = 2,  -- f(
      hints = {
        "You can jump to any character on the current line without pressing it multiple times.",
        "`f<char>` moves the cursor forward to the next occurrence of `<char>` on the line.",
        "Press `f` then `(` to jump directly to the opening parenthesis.",
      },
      new_skill = "`f<char>` — jump to next occurrence of char on line",
    },

    -- ------------------------------------------------------------------
    -- 2.5  Paragraph Hopper  ({, })
    -- ------------------------------------------------------------------
    {
      id    = "2.5",
      title = "Paragraph Hopper",
      scenario = [[
You're reading a multi-section API reference in Markdown.
Jump forward through the paragraphs to land anywhere inside
the fourth section (the `## Errors` section).
]],
      goal_description = "Move the cursor into the `## Errors` section (lines 19–23).",
      constraint       = "Use `}` to jump between paragraphs.",
      filetype         = "markdown",

      initial_buffer = [[
# API Reference

## Authentication

All requests require a Bearer token in the Authorization header.
Tokens expire after 24 hours. Refresh using the /auth/refresh endpoint.

## Endpoints

POST /api/v1/users       Create a new user account
GET  /api/v1/users/:id  Retrieve a user by ID
DELETE /api/v1/users/:id  Remove a user account

## Rate Limits

Requests are limited to 100 per minute per API key.
Exceeding the limit returns HTTP 429. Use exponential backoff.

## Errors

All errors follow RFC 7807 Problem Details format.
Common codes: 400 Bad Request, 401 Unauthorized, 404 Not Found.
500 means something is broken on our end — open a ticket.
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] >= 19 and c[1] <= 23
      end,

      par_keystrokes = 4,  -- }}}} (4 paragraph jumps)
      hints = {
        "There's a motion that jumps to the next blank line (paragraph boundary).",
        "`}` jumps forward to the next empty line / paragraph break.",
        "Press `}` four times to land in the Errors section.",
      },
      new_skill = "`}` next paragraph · `{` previous paragraph",
    },

  }, -- missions
}
