-- Chapter 01 — Survival Mode
-- Theme: You just SSHed into a prod server. Vim is the only editor. Survive.
-- New skills: :q!  i  <Esc>  :wq  hjkl  r

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

return {
  id          = 1,
  title       = "Survival Mode",
  description = "You just SSHed into a prod server. Vim is the only editor. Survive.",

  missions = {

    -- ------------------------------------------------------------------
    -- 1.1  The Escape  (:q!)
    -- ------------------------------------------------------------------
    {
      id    = "1.1",
      title = "The Escape",
      scenario = [[
You SSHed into a production server to check logs, but your
colleague's unfinished edit is sitting open in vi. The file
has unsaved garbage in it. You MUST NOT save — just get out.
]],
      goal_description = "Exit without saving the file.",
      constraint       = "Do not save. Discard all changes.",
      filetype         = "conf",
      start_modified   = true,

      initial_buffer = [[
# /etc/nginx/nginx.conf  [UNSAVED EDITS — DO NOT SAVE]
worker_processes auto;
asdf asdf asdf CORRUPTED LINE DO NOT SAVE
events {
    worker_connections 1024;
}
http {
    include /etc/nginx/mime.types;
    sendfile on;
}
]],

      validate = function(bufnr)
        return vim.b[bufnr]._nq_quit == true
      end,

      par_keystrokes = 4,  -- : q ! <CR>
      hints = {
        "You need a colon command that quits without saving.",
        "`:q!` forces Vim to quit and discard all changes.",
        "Type `:q!` and press Enter.",
      },
      new_skill = "`:q!` — force quit, discard changes",
    },

    -- ------------------------------------------------------------------
    -- 1.2  Leave Your Mark  (i, <Esc>, :wq)
    -- ------------------------------------------------------------------
    {
      id    = "1.2",
      title = "Leave Your Mark",
      scenario = [[
The server needs an operator name in its identification file.
The file is empty. Enter the hostname and save your changes.
]],
      goal_description = "Add the text `webserver-01` to the empty file and save.",
      filetype         = "text",

      initial_buffer = "",

      validate = function(bufnr)
        if not vim.b[bufnr]._nq_written then return false end
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        for _, l in ipairs(lines) do
          if l:match("webserver%-01") then return true end
        end
        return false
      end,

      par_keystrokes = 18,  -- i webserver-01 <Esc> :wq<CR>
      hints = {
        "Press `i` to enter Insert mode, then type your text.",
        "After typing, press `<Esc>` to return to Normal mode, then save.",
        "Type `i`, enter `webserver-01`, press `<Esc>`, then `:wq<CR>`.",
      },
      new_skill = "`i` insert · `<Esc>` normal mode · `:wq` save and quit",
    },

    -- ------------------------------------------------------------------
    -- 1.3  The Long Walk  (hjkl)
    -- ------------------------------------------------------------------
    {
      id    = "1.3",
      title = "The Long Walk",
      scenario = [[
A 10-line config file is open. Line 7 has an incorrect access
log path that needs to be reviewed. Navigate there using only
the keyboard — no mouse, no arrow keys.
]],
      goal_description = "Move the cursor to line 7.",
      constraint       = "Use h j k l to move.",
      filetype         = "conf",

      initial_buffer = [[
# /etc/nginx/nginx.conf

user  nginx;
worker_processes  auto;
pid   /run/nginx.pid;

access_log  /var/log/nginx/accesss.log;
error_log   /var/log/nginx/error.log warn;

events { worker_connections 1024; }
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] == 7
      end,

      par_keystrokes = 6,  -- jjjjjj (6 downs from line 1)
      hints = {
        "Use `j` to move down one line at a time.",
        "`j` moves down, `k` moves up, `h` moves left, `l` moves right.",
        "Press `j` six times to reach line 7.",
      },
      new_skill = "`h j k l` — left / down / up / right",
    },

    -- ------------------------------------------------------------------
    -- 1.4  One Wrong Letter  (r)
    -- ------------------------------------------------------------------
    {
      id    = "1.4",
      title = "One Wrong Letter",
      scenario = [[
The server's welcome message has a single typo: `Welcxme`.
The `x` should be an `o`. Navigate to it and fix just that
one character without entering Insert mode.
]],
      goal_description = "Fix the typo: change `Welcxme` to `Welcome`.",
      filetype         = "text",

      initial_buffer = [[
Welcxme to prod-web-01.
Authorised access only.
Last login: Mon Mar 31 09:14:02 2025
]],

      goal_buffer = [[
Welcome to prod-web-01.
Authorised access only.
Last login: Mon Mar 31 09:14:02 2025
]],

      par_keystrokes = 6,  -- llllro  (4×l to col 4, r, o)
      hints = {
        "Navigate to the wrong character first, then replace it.",
        "`r` replaces the character under the cursor with the next key you press.",
        "Use `llll` to reach the `x`, then press `r` followed by `o`.",
      },
      new_skill = "`r<char>` — replace character under cursor",
    },

  }, -- missions
}
