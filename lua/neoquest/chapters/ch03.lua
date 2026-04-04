-- Chapter 03 — Editing Fundamentals
-- Theme: Refactor a small config file under time pressure.
-- Cumulative: all Ch01–02 skills
-- New skills: x dd yy p P o O a A u <C-r> .

return {
  id          = 3,
  title       = "Editing Fundamentals",
  description = "Refactor a small config file under time pressure.",

  missions = {

    -- ------------------------------------------------------------------
    -- 3.1  Delete the Line  (dd)
    -- ------------------------------------------------------------------
    {
      id    = "3.1",
      title = "Delete the Line",
      scenario = [[
A YAML deploy config has a stale `debug: true` line that must
be removed before deploying to production. Delete that entire
line — don't just clear its content.
]],
      goal_description = "Delete the `debug: true` line entirely.",
      filetype         = "yaml",
      initial_cursor   = { 4, 0 },

      initial_buffer = [[
service:
  name: api-gateway
  port: 8080
  debug: true
  workers: 4
  timeout: 30
]],

      goal_buffer = [[
service:
  name: api-gateway
  port: 8080
  workers: 4
  timeout: 30
]],

      par_keystrokes = 2,  -- dd
      hints = {
        "There's a Normal-mode command that deletes an entire line in one go.",
        "`dd` deletes the line the cursor is on.",
        "With the cursor anywhere on `debug: true`, press `dd`.",
      },
      new_skill = "`dd` — delete current line",
    },

    -- ------------------------------------------------------------------
    -- 3.2  Duplicate the Signature  (yy, p)
    -- ------------------------------------------------------------------
    {
      id    = "3.2",
      title = "Duplicate the Signature",
      scenario = [[
You're adding a second handler that reuses the same function
signature. Copy the existing signature line and paste it
directly below to use as a starting point.
]],
      goal_description = "Duplicate line 3 (the `func handleRequest` line) so it appears on line 4 as well.",
      filetype         = "go",
      initial_cursor   = { 3, 0 },

      initial_buffer = [[
package handlers

func handleRequest(w http.ResponseWriter, r *http.Request) {
}
]],

      goal_buffer = [[
package handlers

func handleRequest(w http.ResponseWriter, r *http.Request) {
func handleRequest(w http.ResponseWriter, r *http.Request) {
}
]],

      par_keystrokes = 3,  -- yyp
      hints = {
        "You need to copy a line and then paste it below.",
        "`yy` yanks (copies) the current line. `p` pastes below the cursor.",
        "Press `yy` to yank the line, then `p` to paste it below.",
      },
      new_skill = "`yy` yank line · `p` paste below · `P` paste above",
    },

    -- ------------------------------------------------------------------
    -- 3.3  New Entry  (o)
    -- ------------------------------------------------------------------
    {
      id    = "3.3",
      title = "New Entry",
      scenario = [[
The environment config is missing a required `LOG_LEVEL` entry.
Open a new line below the `PORT` line and add it.
]],
      goal_description = "Add `LOG_LEVEL=info` on a new line after `PORT=3000`.",
      filetype         = "bash",
      initial_cursor   = { 3, 0 },

      initial_buffer = [[
# Application environment
NODE_ENV=production
PORT=3000
DATABASE_URL=postgres://localhost/myapp
]],

      goal_buffer = [[
# Application environment
NODE_ENV=production
PORT=3000
LOG_LEVEL=info
DATABASE_URL=postgres://localhost/myapp
]],

      par_keystrokes = 14,  -- o LOG_LEVEL=info <Esc>
      hints = {
        "You need to insert a new line below the current one and type into it.",
        "`o` opens a new line below the cursor and enters Insert mode.",
        "Press `o`, type `LOG_LEVEL=info`, then press `<Esc>`.",
      },
      new_skill = "`o` open new line below · `O` open new line above",
    },

    -- ------------------------------------------------------------------
    -- 3.4  Undo the Damage  (u, <C-r>)
    -- ------------------------------------------------------------------
    {
      id    = "3.4",
      title = "Undo the Damage",
      scenario = [[
A bad edit was just applied to the Makefile — three lines were
deleted by accident. Undo all three deletions to restore the
file, then redo one of them (it was actually correct).
]],
      goal_description = "Undo 3 times to restore deleted lines, then redo once.",
      filetype         = "make",

      initial_buffer = [[
.PHONY: build test clean

build:
	go build -o bin/server ./cmd/server

test:
	go test ./...
]],

      -- We need the player to type: uuu<C-r> which restores 2 of the 3 undos.
      -- Since we can't pre-apply the "bad edits" automatically, we'll use a
      -- validate function that checks they performed the undo/redo sequence
      -- by watching for the undo anti-pattern counter and the _nq_cmd flag.
      -- Simpler: provide a pre-damaged buffer and validate restored content.
      -- Pre-damage: last 3 lines removed. Player undoes 3 times.

      -- Override: give a damaged buffer, player restores with u u u
      -- But we can't force prior edits onto the undo stack.
      -- Pragmatic solution: player must dd three specific lines then undo them.

      -- Redesign: player deliberately deletes 3 lines (dd dd dd), then
      -- undoes them (u u u), which restores the file. Then they redo once
      -- (<C-r>) which re-deletes the last line. Goal: only 2 bottom lines exist.
      goal_buffer = [[
.PHONY: build test clean

build:
	go build -o bin/server ./cmd/server

test:
]],

      validate = function(bufnr)
        -- Check the buffer matches the expected post-redo state
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        -- Trailing blank lines stripped by validator; check key lines
        local has_test_colon = false
        local no_go_test = true
        for _, l in ipairs(lines) do
          if l == "test:" then has_test_colon = true end
          if l:match("go test") then no_go_test = false end
        end
        return has_test_colon and no_go_test
      end,

      par_keystrokes = 12,  -- 3×dd then 3×u then <C-r>: GddGkddGkdd uuu <C-r>
      hints = {
        "Use `dd` to delete lines, then `u` to undo each deletion.",
        "`u` undoes the last change. `<C-r>` redoes the last undone change.",
        "Delete the last 3 lines with `dd`, undo all 3 with `uuu`, then redo once with `<C-r>`.",
      },
      new_skill = "`u` undo · `<C-r>` redo",
    },

    -- ------------------------------------------------------------------
    -- 3.5  The Repeater  (.)
    -- ------------------------------------------------------------------
    {
      id    = "3.5",
      title = "The Repeater",
      scenario = [[
Five config lines all need the same fix: a trailing comma must
be added to each. Make the edit once on the first line, then
use repetition to apply it to the remaining four.
]],
      goal_description = "All 5 lines must end with a comma.",
      constraint       = "Use at most 10 keystrokes total.",
      filetype         = "lua",
      initial_cursor   = { 1, 0 },

      initial_buffer = [[
host = "localhost"
port = 8080
debug = true
timeout = 30
retries = 3
]],

      goal_buffer = [[
host = "localhost",
port = 8080,
debug = true,
timeout = 30,
retries = 3,
]],

      par_keystrokes = 9,  -- A,<Esc> j.j.j.j.
      hints = {
        "Make the edit on the first line, then think about how to repeat it.",
        "The `.` key repeats your last change exactly.",
        "Use `A,<Esc>` on line 1, then `j.` four times for the rest.",
      },
      new_skill = "`.` — repeat last change",
    },

  }, -- missions
}
