-- Chapter 07 — Macros
-- Theme: 50 repetitive edits in a CSV. Do it in under 5 keystrokes.
-- Cumulative: all Ch01–06 skills
-- New skills: qa ... q  @a  @@  5@a  qA (append to macro)

return {
  id          = 7,
  title       = "Macros",
  description = "50 repetitive edits in a CSV. Do it in under 5 keystrokes.",

  missions = {

    -- ------------------------------------------------------------------
    -- 7.1  Record and Play  (qa, q, @a)
    -- ------------------------------------------------------------------
    {
      id    = "7.1",
      title = "Record and Play",
      scenario = [[
Every line of this CSV needs to be wrapped in double quotes.
Record a macro that wraps one line, then play it on the rest.
]],
      goal_description = "Wrap every value on lines 1–5 in double quotes.",
      filetype         = "text",
      initial_cursor   = { 1, 0 },

      initial_buffer = [[
alice
bob
carol
dave
eve
]],

      goal_buffer = [[
"alice"
"bob"
"carol"
"dave"
"eve"
]],

      par_keystrokes = 12,  -- qaI"<Esc>A"<Esc>jq  then 4@a
      hints = {
        "Record a macro to make one edit, then replay it for the other lines.",
        "`qa` starts recording into register `a`. `q` stops recording. `@a` plays it back.",
        "Record with `qaI\"<Esc>A\"<Esc>jq`, then run `4@a` for the remaining lines.",
      },
      new_skill = "`qa` record macro · `q` stop · `@a` play macro in register a",
    },

    -- ------------------------------------------------------------------
    -- 7.2  Run it 20 Times  (20@a)
    -- ------------------------------------------------------------------
    {
      id    = "7.2",
      title = "Run It 20 Times",
      scenario = [[
You recorded a macro that uppercases the first letter of each
line and moves to the next. Run it across all 20 lines at once
using a count prefix.
]],
      goal_description = "Apply the macro in register `a` to all 20 lines using a single count-prefixed command.",
      filetype         = "text",

      -- Pre-load register a with a macro that does: gUl j
      -- (uppercase first char, move down)
      -- We use vim.fn.setreg in a setup hook via initial_register field.
      initial_register = { name = "a", value = "gUlj" },

      initial_buffer = [[
alice smith
bob jones
carol white
dave brown
eve davis
frank miller
grace wilson
henry moore
iris taylor
jack anderson
karen thomas
leo jackson
mary harris
ned martin
olivia thompson
paul garcia
quinn martinez
rose robinson
sam clark
tina rodriguez
]],

      goal_buffer = [[
Alice smith
Bob jones
Carol white
Dave brown
Eve davis
Frank miller
Grace wilson
Henry moore
Iris taylor
Jack anderson
Karen thomas
Leo jackson
Mary harris
Ned martin
Olivia thompson
Paul garcia
Quinn martinez
Rose robinson
Sam clark
Tina rodriguez
]],

      par_keystrokes = 4,  -- 20@a
      hints = {
        "You can run a macro multiple times by prefixing `@a` with a count.",
        "Typing `20@a` runs the macro in register `a` exactly 20 times.",
        "Press `20@a` to apply the macro to all 20 lines at once.",
      },
      new_skill = "`20@a` — run macro N times with count prefix",
    },

    -- ------------------------------------------------------------------
    -- 7.3  Fix the Macro  (qA — append)
    -- ------------------------------------------------------------------
    {
      id    = "7.3",
      title = "Fix the Macro",
      scenario = [[
You recorded a macro that adds a trailing semicolon to each
line, but forgot to add the newline motion (`j`) at the end.
Append the missing `j` to the macro without re-recording.
]],
      goal_description = "Append `j` to the macro in register `a`, then run it on all 5 lines.",
      filetype         = "javascript",

      -- Register a has: A;<Esc>  (missing j at end)
      initial_register = { name = "a", value = "A;\27" },  -- \27 = Esc

      initial_buffer = [[
const host = "localhost"
const port = 8080
const debug = false
const timeout = 30
const retries = 3
]],

      goal_buffer = [[
const host = "localhost";
const port = 8080;
const debug = false;
const timeout = 30;
const retries = 3;
]],

      par_keystrokes = 7,  -- qAjq  then 4@a (or @@)
      hints = {
        "You can add keystrokes to an existing macro without starting over.",
        "`qA` (capital A) appends new keystrokes to the macro in register `a`.",
        "Press `qAjq` to append `j` to register `a`, then `4@a` to run it.",
      },
      new_skill = "`qA` — append to existing macro in register a",
    },

    -- ------------------------------------------------------------------
    -- 7.4  CSV Transform  (macro + motions + text objects)
    -- ------------------------------------------------------------------
    {
      id    = "7.4",
      title = "CSV Transform",
      scenario = [[
This pipe-delimited data needs to become a proper CSV: replace
every ` | ` separator with `,` and strip leading/trailing spaces
from each field. Record one macro and replay it for all rows.
]],
      goal_description = "Transform all 5 data rows from pipe-delimited to comma-delimited format.",
      filetype         = "text",

      initial_buffer = [[
id | name | email | plan
1 | alice | alice@example.com | pro
2 | bob | bob@example.com | free
3 | carol | carol@example.com | pro
4 | dave | dave@example.com | free
5 | eve | eve@example.com | enterprise
]],

      goal_buffer = [[
id,name,email,plan
1,alice,alice@example.com,pro
2,bob,bob@example.com,free
3,carol,carol@example.com,pro
4,dave,dave@example.com,free
5,eve,eve@example.com,enterprise
]],

      par_keystrokes = 18,  -- record: qa :%s/ | /,/g<CR>q on line 1, then 5@a
      hints = {
        "Think about what single edit you'd need to repeat on each line.",
        "Record a macro that runs a substitution on the current line: `:s/ | /,/g`.",
        "Try `qa:s/ | /,/g<CR>jq` then `5@a` to process all rows.",
      },
      new_skill = "Combining `:s` substitution inside a macro",
    },

  }, -- missions
}
