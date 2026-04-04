-- Chapter 05 — Search & Replace
-- Theme: You inherited a legacy codebase. Rename everything.
-- Cumulative: all Ch01–04 skills
-- New skills: / ? n N * # :%s/old/new/g :%s/old/new/gc :g/pattern/d

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

return {
  id          = 5,
  title       = "Search & Replace",
  description = "You inherited a legacy codebase. Rename everything.",

  missions = {

    -- ------------------------------------------------------------------
    -- 5.1  Find the TODOs  (/, n, N)
    -- ------------------------------------------------------------------
    {
      id    = "5.1",
      title = "Find the TODOs",
      scenario = [[
This file has several TODO comments scattered throughout.
Search for `TODO` and navigate to the third occurrence.
]],
      goal_description = "Land the cursor on the third `TODO` in the file (line 13).",
      constraint       = "Use `/` to search, then `n` to jump to occurrences.",
      filetype         = "python",

      initial_buffer = [[
import os
import sys

def connect():
    # TODO: add retry logic
    return db.connect()

def process(data):
    result = transform(data)
    return result

def cleanup():
    # TODO: flush cache before exit
    # TODO: close all connections
    pass

def main():
    connect()
    process(load_data())
    cleanup()
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] == 14
      end,

      par_keystrokes = 8,  -- /TODO<CR> nn  (search + 2 next)
      hints = {
        "Use `/` to open a search prompt, type your pattern, and press Enter.",
        "`/TODO<CR>` jumps to the first match. Press `n` to go to the next one.",
        "Type `/TODO<CR>`, then press `n` twice to reach the third occurrence.",
      },
      new_skill = "`/pattern` search forward · `n` next match · `N` previous match",
    },

    -- ------------------------------------------------------------------
    -- 5.2  Global Rename  (:%s/old/new/g)
    -- ------------------------------------------------------------------
    {
      id    = "5.2",
      title = "Global Rename",
      scenario = [[
The codebase uses `userID` everywhere but the style guide
requires `userId` (camelCase). Rename every occurrence in
this file in one command.
]],
      goal_description = "Replace every occurrence of `userID` with `userId`.",
      filetype         = "javascript",

      initial_buffer = [[
function getUser(userID) {
  const user = db.find(userID);
  if (!user) {
    log.warn("userID not found", { userID });
    return null;
  }
  return formatUser(userID, user);
}

function deleteUser(userID) {
  audit.log("delete", userID);
  db.delete(userID);
}
]],

      goal_buffer = [[
function getUser(userId) {
  const user = db.find(userId);
  if (!user) {
    log.warn("userId not found", { userId });
    return null;
  }
  return formatUser(userId, user);
}

function deleteUser(userId) {
  audit.log("delete", userId);
  db.delete(userId);
}
]],

      par_keystrokes = 18,  -- :%s/userID/userId/g<CR>
      hints = {
        "There's a single Ex command that replaces all occurrences at once.",
        "`:%s/old/new/g` substitutes every occurrence of `old` with `new` in the whole file.",
        "Type `:%s/userID/userId/g` and press Enter.",
      },
      new_skill = "`:%s/old/new/g` — replace all occurrences in file",
    },

    -- ------------------------------------------------------------------
    -- 5.3  Confirm Each  (:%s/old/new/gc)
    -- ------------------------------------------------------------------
    {
      id    = "5.3",
      title = "Confirm Each",
      scenario = [[
The word `foo` appears in this file — but only the ones in
function names should be renamed to `bar`. Use interactive
substitution to confirm each replacement.
]],
      goal_description = "Replace `foo` with `bar` in function names only (lines 1, 5). Reject the one in the comment (line 3).",
      filetype         = "lua",

      initial_buffer = [[
local function foo_init()
  -- foo is just a placeholder name here, ignore
  return {}
end

local function foo_handler(req, res)
  return res:send("ok")
end
]],

      goal_buffer = [[
local function bar_init()
  -- foo is just a placeholder name here, ignore
  return {}
end

local function bar_handler(req, res)
  return res:send("ok")
end
]],

      par_keystrokes = 22,  -- :%s/foo/bar/gc<CR> then y n y
      hints = {
        "You need to replace some but not all occurrences — use interactive mode.",
        "`:%s/foo/bar/gc` asks you to confirm each replacement with `y` or `n`.",
        "Run `:%s/foo/bar/gc`, then press `y`, `n`, `y` for the three occurrences.",
      },
      new_skill = "`:%s/old/new/gc` — interactive replace with confirmation",
    },

    -- ------------------------------------------------------------------
    -- 5.4  Purge Blank Lines  (:g/^$/d)
    -- ------------------------------------------------------------------
    {
      id    = "5.4",
      title = "Purge Blank Lines",
      scenario = [[
This CSV export has spurious blank lines between records from
a broken export script. Delete all blank lines in one command.
]],
      goal_description = "Remove all blank lines from the file.",
      filetype         = "csv",

      initial_buffer = [[
id,name,email,plan

1,Alice,alice@example.com,pro

2,Bob,bob@example.com,free
3,Carol,carol@example.com,pro

4,Dave,dave@example.com,free

5,Eve,eve@example.com,enterprise
]],

      goal_buffer = [[
id,name,email,plan
1,Alice,alice@example.com,pro
2,Bob,bob@example.com,free
3,Carol,carol@example.com,pro
4,Dave,dave@example.com,free
5,Eve,eve@example.com,enterprise
]],

      par_keystrokes = 10,  -- :g/^$/d<CR>
      hints = {
        "There's a global command that can delete every line matching a pattern.",
        "`:g/pattern/d` deletes all lines matching the pattern. `^$` matches empty lines.",
        "Type `:g/^$/d` and press Enter.",
      },
      new_skill = "`:g/pattern/d` — delete all lines matching pattern",
    },

    -- ------------------------------------------------------------------
    -- 5.5  Word Under Cursor  (* search)
    -- ------------------------------------------------------------------
    {
      id    = "5.5",
      title = "Word Under Cursor",
      scenario = [[
You suspect `handleError` is called in multiple places but you
want to see all occurrences quickly. Your cursor is already
on the word. Search for it without typing it out.
]],
      goal_description = "Jump to the second occurrence of `handleError` (line 11) using `*`.",
      filetype         = "javascript",
      initial_cursor   = { 2, 9 },

      initial_buffer = [[
function handleError(err) {
  if (err.fatal) handleError(err.cause);
  log.error(err.message);
  notify(err);
}

function processRequest(req) {
  try {
    return handler(req);
  } catch (err) {
    handleError(err);
  }
}
]],

      validate = function(bufnr)
        local c = cur(bufnr)
        return c ~= nil and c[1] == 11
      end,

      par_keystrokes = 2,  -- *n
      hints = {
        "There's a way to search for the word under the cursor without typing it.",
        "`*` searches forward for the exact word under the cursor.",
        "Press `*` to find the next occurrence of `handleError`, then `n` to jump to line 11.",
      },
      new_skill = "`*` search word under cursor forward · `#` search backward",
    },

  }, -- missions
}
