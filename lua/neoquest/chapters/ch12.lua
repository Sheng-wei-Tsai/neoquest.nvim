-- Chapter 12 — Master Missions
-- Theme: Real-world compound scenarios that require the full skill tree.
-- No new skills introduced — pure application of everything learned.
-- Each mission is deliberately hard to brute-force and rewards mastery.

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

local function buf_has(bufnr, pattern)
  for _, l in ipairs(vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)) do
    if l:match(pattern) then return true end
  end
  return false
end

local function buf_lacks(bufnr, pattern)
  return not buf_has(bufnr, pattern)
end

return {
  id          = 12,
  title       = "Master Missions",
  description = "Real-world compound scenarios requiring the full skill tree.",

  missions = {

    -- ------------------------------------------------------------------
    -- 12.1  The Refactor  (Ch02 + Ch04 + Ch05 + Ch10)
    -- ------------------------------------------------------------------
    {
      id    = "12.1",
      title = "The Refactor",
      scenario = [[
A legacy module needs three changes before the code review:
1. Rename `fetch_data` → `fetch_records` (every occurrence)
2. Delete the entire `_debug_dump` function block
3. Change the string `"v1"` to `"v2"` in the API path

Skills needed: :%s, da{, ci", motions.
]],
      goal_description = [[Rename `fetch_data`, delete `_debug_dump`, change `"v1"` to `"v2"`.]],
      filetype = "python",

      initial_buffer = [[
import requests
import json

BASE_URL = "https://api.example.com/v1"

def fetch_data(endpoint, params=None):
    url = f"{BASE_URL}/{endpoint}"
    resp = requests.get(url, params=params)
    resp.raise_for_status()
    return resp.json()

def _debug_dump(data):
    print("=== DEBUG DUMP ===")
    print(json.dumps(data, indent=2))
    print("==================")

def get_users():
    return fetch_data("users")

def get_user(user_id):
    return fetch_data(f"users/{user_id}")

def update_user(user_id, payload):
    url = f"{BASE_URL}/users/{user_id}"
    resp = requests.put(url, json=payload)
    resp.raise_for_status()
    return resp.json()
]],

      validate = function(bufnr)
        local renamed  = buf_lacks(bufnr, "fetch_data") and buf_has(bufnr, "fetch_records")
        local dumped   = buf_lacks(bufnr, "_debug_dump")
        local upgraded = buf_lacks(bufnr, [["v1"]]) and buf_has(bufnr, [["v2"]])
        return renamed and dumped and upgraded
      end,

      par_keystrokes = 48,
      hints = {
        "Break it into three sub-tasks: rename with `:%s`, delete the function with `da{`, update the string with `ci\"`.",
        "For the rename: `:%s/fetch_data/fetch_records/g`. For delete: navigate to `_debug_dump {` and use `da{`. For the URL: find `v1` with `/v1` then `ci\"` and type `v2`.",
        "Order matters: rename first (all occurrences), then delete the debug block, then fix the URL string.",
      },
      new_skill = "Compound refactor: `:%s` + `da{` + `ci\"` in sequence",
    },

    -- ------------------------------------------------------------------
    -- 12.2  The Commit  (Ch08 + Ch11)
    -- ------------------------------------------------------------------
    {
      id    = "12.2",
      title = "The Commit",
      scenario = [[
Two files are open in splits. The left file has two changes:
one is a real fix, one is debug noise. Stage only the fix
hunk, then write a proper commit message.

Skills needed: splits, hunk navigation, partial staging, :Git commit.
]],
      goal_description = "Stage only the bug-fix hunk (not the debug line), then commit.",
      filetype = "go",
      setup_cmd = "vsp",

      initial_buffer = [[
package auth

import "errors"

var ErrInvalidToken = errors.New("invalid token")

func ValidateToken(token string) error {
	if token == "" {
		return ErrInvalidToken
	}
	// FIX: check token length (was not validated before)
	if len(token) < 32 {
		return errors.New("token too short")
	}
	// DEBUG: remove before commit
	println("DEBUG token:", token)
	return nil
}
]],

      validate = function(bufnr)
        -- Accept when a commit was attempted (COMMIT_EDITMSG opened or git log advanced)
        for _, buf in ipairs(vim.api.nvim_list_bufs()) do
          if vim.api.nvim_buf_get_name(buf):match("COMMIT_EDITMSG") then
            return true
          end
        end
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        return cmd:match("commit") ~= nil
      end,

      par_keystrokes = 35,
      hints = {
        "Use `]c` to navigate to each hunk, `<leader>hs` to stage the fix, skip the debug hunk, then `:Git commit`.",
        "Navigate to the fix hunk with `]c`, stage it with your gitsigns keymap, then skip to the debug hunk and leave it unstaged. Finally `:Git commit`.",
        "Jump to first hunk (`]c`), stage it (`<leader>hs`), jump to next hunk (`]c`), skip it, then `:Git commit` and write your message.",
      },
      new_skill = "Selective staging: hunk nav + `<leader>hs` + `:Git commit`",
    },

    -- ------------------------------------------------------------------
    -- 12.3  The Macro+Grep  (Ch05 + Ch07)
    -- ------------------------------------------------------------------
    {
      id    = "12.3",
      title = "The Macro+Grep",
      scenario = [[
A 20-line data file needs two transforms:
1. Wrap every value in quotes: apple → "apple"
2. Then verify with :%s that no unquoted values remain

Skills needed: macros (qa/@a/count), :%s//gc, *.
]],
      goal_description = "Wrap all 20 values in double quotes using a macro, then confirm with `:%s`.",
      filetype = "text",

      initial_buffer = [[
apple
banana
cherry
date
elderberry
fig
grape
honeydew
kiwi
lemon
mango
nectarine
orange
papaya
quince
raspberry
strawberry
tangerine
ugli
vanilla
]],

      goal_buffer = [[
"apple"
"banana"
"cherry"
"date"
"elderberry"
"fig"
"grape"
"honeydew"
"kiwi"
"lemon"
"mango"
"nectarine"
"orange"
"papaya"
"quince"
"raspberry"
"strawberry"
"tangerine"
"ugli"
"vanilla"
]],

      par_keystrokes = 18,  -- qaI"<Esc>A"<Esc>jq then 19@a
      hints = {
        "Record a macro that wraps one line in quotes and moves to the next, then replay it 19 times.",
        "Record with `qaI\"<Esc>A\"<Esc>jq`, then run `19@a` to process the remaining lines.",
        "After the macro, use `:%s/^\\([^\"]*\\)$/\"\\1\"/` to catch any lines the macro missed.",
      },
      new_skill = "Macro bulk transform + `:%s` verification pass",
    },

    -- ------------------------------------------------------------------
    -- 12.4  The Navigation  (Ch08 + Ch09 + Ch10)
    -- ------------------------------------------------------------------
    {
      id    = "12.4",
      title = "The Navigation",
      scenario = [[
You're exploring a codebase across multiple files. Open a
vertical split, jump to a symbol definition via LSP, then
rename the type you find there — all without the mouse.

Skills needed: :vsp, gd, <leader>rn, window motions.
]],
      goal_description = "Open a split, use `gd` to jump to a definition, then use `<leader>rn` to rename the symbol.",
      filetype = "typescript",

      initial_buffer = [[
import { ApiResponse } from "./types";
import { fetchUser } from "./api";

async function loadProfile(userId: string): Promise<ApiResponse> {
  const user = await fetchUser(userId);
  return {
    data: user,
    status: 200,
    timestamp: Date.now(),
  };
}

export { loadProfile };
]],

      validate = function(bufnr)
        -- Accept if: multiple windows open AND buffer content changed (rename happened)
        local wins = 0
        for _, w in ipairs(vim.api.nvim_list_wins()) do
          if vim.api.nvim_win_get_config(w).relative == "" then
            wins = wins + 1
          end
        end
        local renamed = buf_lacks(bufnr, "ApiResponse") or buf_has(bufnr, "loadProfile")
        -- Also accept pure LSP-rename evidence
        local jumped = vim.api.nvim_get_current_buf() ~= bufnr
        return (wins >= 2) and (renamed or jumped)
      end,

      par_keystrokes = 30,
      hints = {
        "Start with `:vsp` to open a second window. Then `gd` on `ApiResponse` to jump to its definition. Then `<leader>rn` to rename.",
        "`:vsp` → `gd` on `ApiResponse` → `<leader>rn` → type new name → `<CR>`.",
        "Full sequence: `:vsp<CR>` to split, navigate to `ApiResponse` with `/ApiResponse<CR>`, press `gd`, then `<leader>rn` and type the new name.",
      },
      new_skill = "Multi-window LSP workflow: `:vsp` + `gd` + `<leader>rn`",
    },

    -- ------------------------------------------------------------------
    -- 12.5  The Speed Run  (Everything — under 30 keystrokes)
    -- ------------------------------------------------------------------
    {
      id    = "12.5",
      title = "The Speed Run",
      scenario = [[
A production hotfix needs to land in under 30 keystrokes.
Four targeted edits, all in one file. No wasted motion.

Changes needed:
1. Line  3: change `"error"` to `"critical"`
2. Line  7: delete the `console.log(...)` line entirely
3. Line 12: change `retries = 3` to `retries = 5`
4. Line 16: append `, timeout: 0` after `enabled: true`

Par: 28 keystrokes. Can you beat it?
]],
      goal_description = "Make all 4 edits using at most 30 keystrokes total.",
      constraint       = "Complete in ≤30 keystrokes. Every key counts.",
      filetype         = "javascript",

      initial_buffer = [[
const config = {
  level:   "error",
  format:  "json",
};

function init() {
  console.log("initializing...");
  setup(config);
}

const retry = {
  retries: 3,
  backoff:  "exponential",
};

const feature = {
  enabled: true,
  name:    "rate-limiting",
};
]],

      goal_buffer = [[
const config = {
  level:   "critical",
  format:  "json",
};

function init() {
  setup(config);
}

const retry = {
  retries: 5,
  backoff:  "exponential",
};

const feature = {
  enabled: true, timeout: 0,
  name:    "rate-limiting",
};
]],

      validate = function(bufnr)
        local ok1 = buf_has(bufnr, '"critical"')   and buf_lacks(bufnr, '"error"')
        local ok2 = buf_lacks(bufnr, "console%.log")
        local ok3 = buf_has(bufnr, "retries: 5")   and buf_lacks(bufnr, "retries: 3")
        local ok4 = buf_has(bufnr, "timeout: 0")
        return ok1 and ok2 and ok3 and ok4
      end,

      par_keystrokes = 28,
      hints = {
        "Plan your route before typing. Each edit should use the most efficient operator.",
        "Edit 1: `3Gci\"critical<Esc>`. Edit 2: `7Gdd`. Edit 3: `12Gf3r5`. Edit 4: `16G$i, timeout: 0<Esc>`.",
        "Use line-number jumps (`7G`) + text objects (`ci\"`) + `r` replace + `$i` append. Every wasted keystroke costs.",
      },
      new_skill = "Speed editing: combine all learned skills with zero wasted motion",
    },

  }, -- missions
}
