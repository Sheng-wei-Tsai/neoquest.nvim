-- Chapter 04 — Text Objects
-- Theme: Edit a JSON API response — change values without retyping structure.
-- Cumulative: all Ch01–03 skills
-- New skills: ci" ca" di{ da{ cit dat ciw daw

return {
  id          = 4,
  title       = "Text Objects",
  description = "Edit a JSON API response — change values without retyping structure.",

  missions = {

    -- ------------------------------------------------------------------
    -- 4.1  Change the Value  (ci")
    -- ------------------------------------------------------------------
    {
      id    = "4.1",
      title = "Change the Value",
      scenario = [[
An API response has the wrong environment tag. The `"env"`
field says `"staging"` but this is production. Change only
the string content — keep the quotes intact.
]],
      goal_description = [[Change `"staging"` to `"production"` on line 3.]],
      filetype         = "json",
      initial_cursor   = { 3, 10 },

      initial_buffer = [[
{
  "service": "payment-api",
  "env": "staging",
  "version": "2.4.1",
  "healthy": true
}
]],

      goal_buffer = [[
{
  "service": "payment-api",
  "env": "production",
  "version": "2.4.1",
  "healthy": true
}
]],

      par_keystrokes = 13,  -- ci" production <Esc>
      hints = {
        "You want to replace what's inside the quotes without deleting the quotes.",
        "`ci\"` changes the content Inside the nearest double-quote pair.",
        "With cursor anywhere inside `\"staging\"`, press `ci\"` then type `production` and `<Esc>`.",
      },
      new_skill = [[`ci"` — change inside double quotes]],
    },

    -- ------------------------------------------------------------------
    -- 4.2  Remove the Block  (da{)
    -- ------------------------------------------------------------------
    {
      id    = "4.2",
      title = "Remove the Block",
      scenario = [[
The `"metadata"` object in this JSON should not be in the
response payload. Delete the entire block including its
surrounding braces.
]],
      goal_description = [[Delete the entire `"metadata": { ... }` block including the braces.]],
      filetype         = "json",
      initial_cursor   = { 4, 16 },

      initial_buffer = [[
{
  "id": "usr_8f3k2",
  "name": "Alice",
  "metadata": {
    "created_at": "2024-01-15",
    "source": "oauth",
    "tier": "pro"
  },
  "active": true
}
]],

      goal_buffer = [[
{
  "id": "usr_8f3k2",
  "name": "Alice",
  "metadata": ,
  "active": true
}
]],

      -- da{ deletes the block including braces, leaving "metadata": ,
      validate = function(bufnr)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        -- Check that metadata line exists but inner keys are gone
        local has_metadata = false
        local has_created = false
        for _, l in ipairs(lines) do
          if l:match("metadata") then has_metadata = true end
          if l:match("created_at") then has_created = true end
        end
        return has_metadata and not has_created
      end,

      par_keystrokes = 3,  -- da{
      hints = {
        "You want to delete the block and its surrounding braces in one operation.",
        "`da{` deletes Around the nearest `{...}` block, including the braces themselves.",
        "With cursor inside the metadata block, press `da{`.",
      },
      new_skill = "`da{` delete around block · `di{` delete inside block",
    },

    -- ------------------------------------------------------------------
    -- 4.3  Replace the Word  (ciw)
    -- ------------------------------------------------------------------
    {
      id    = "4.3",
      title = "Replace the Word",
      scenario = [[
The variable name `retries` throughout this config snippet
should be `attempts`. Your cursor is somewhere in the middle
of the word. Change it without moving to the start first.
]],
      goal_description = "Change the word `retries` to `attempts` on line 4.",
      filetype         = "yaml",
      initial_cursor   = { 4, 4 },

      initial_buffer = [[
connection:
  host: db-primary
  port: 5432
  retries: 5
  timeout: 10
]],

      goal_buffer = [[
connection:
  host: db-primary
  port: 5432
  attempts: 5
  timeout: 10
]],

      par_keystrokes = 10,  -- ciw attempts <Esc>
      hints = {
        "You can change an entire word without moving to its start first.",
        "`ciw` changes the Inner Word under the cursor, regardless of cursor position within it.",
        "Press `ciw`, type `attempts`, then `<Esc>`.",
      },
      new_skill = "`ciw` — change inner word (cursor anywhere in word)",
    },

    -- ------------------------------------------------------------------
    -- 4.4  Empty the Tag  (cit)
    -- ------------------------------------------------------------------
    {
      id    = "4.4",
      title = "Empty the Tag",
      scenario = [[
This HTML template has a stale error message inside a `<p>`
tag. Clear the content of the tag but keep the tag itself —
a new message will be injected at runtime.
]],
      goal_description = "Clear the content inside `<p class=\"error\">...</p>`, leaving the tags empty.",
      filetype         = "html",
      initial_cursor   = { 6, 12 },

      initial_buffer = [[
<!DOCTYPE html>
<html>
<body>
  <div class="container">
    <h1>Login</h1>
    <p class="error">Invalid credentials. Please try again.</p>
    <form method="post" action="/login">
    </form>
  </div>
</body>
</html>
]],

      goal_buffer = [[
<!DOCTYPE html>
<html>
<body>
  <div class="container">
    <h1>Login</h1>
    <p class="error"></p>
    <form method="post" action="/login">
    </form>
  </div>
</body>
</html>
]],

      par_keystrokes = 3,  -- cit <Esc>
      hints = {
        "You need to delete the content between the HTML tags but keep the tags.",
        "`cit` changes the content Inside a Tag — works on HTML and XML.",
        "With cursor anywhere inside the `<p>` content, press `cit` then `<Esc>`.",
      },
      new_skill = "`cit` change inside tag · `dat` delete around tag",
    },

    -- ------------------------------------------------------------------
    -- 4.5  Precision Strike  (motion + ci")
    -- ------------------------------------------------------------------
    {
      id    = "4.5",
      title = "Precision Strike",
      scenario = [[
You're on line 1. The `api_url` value on line 5 needs to be
updated to point to the new endpoint. Navigate there using
only motions learned so far, then change the string value.
]],
      goal_description = [[Navigate to line 5 and change the URL value to `"https://api.example.com/v2"`.]],
      filetype         = "python",

      initial_buffer = [[
import requests

CONFIG = {
    "timeout": 30,
    "api_url": "https://api.example.com/v1",
    "retries": 3,
}
]],

      goal_buffer = [[
import requests

CONFIG = {
    "timeout": 30,
    "api_url": "https://api.example.com/v2",
    "retries": 3,
}
]],

      par_keystrokes = 10,  -- 4j + ci" + v2 + <Esc> = 1+3+2+1+1 = 8-ish
      hints = {
        "First navigate to line 5, then use a text object to change the URL.",
        "Use `j` motions to reach line 5, then `ci\"` to change the string.",
        "Try `4j` to jump to line 5, then `f\"ci\"` and type the new URL.",
      },
      new_skill = "Chaining motions with text objects: `f` + `ci\"`",
    },

  }, -- missions
}
