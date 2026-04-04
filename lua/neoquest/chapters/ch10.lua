-- Chapter 10 — LSP Workflows
-- Theme: Navigate and refactor a real codebase using LSP.
-- Prerequisite: at least one LSP server configured.
-- New skills: gd  gr  K  <leader>rn  <leader>ca  [d  ]d
--
-- build(profile) selects a filetype matching the player's first detected LSP,
-- so all missions use code the player's LSP can actually analyse.

local M = {}

M.id          = 10
M.title       = "LSP Workflows"
M.description = "Navigate and refactor a codebase using the Language Server Protocol."

-- ---------------------------------------------------------------------------
-- Filetype → sample code tables
-- Each entry: { ft, lsp_names, buffers = { ... } }
-- buffers.main  = the working buffer content
-- buffers.def   = a "definition" buffer (simulates gd result)
-- ---------------------------------------------------------------------------

-- Lua sample (lua_ls / sumneko_lua)
local LUA_CODE = {
  ft = "lua",
  lsp_names = { "lua_ls", "sumneko_lua" },
  main = [[
local utils = require("utils")

local function process(items)
  local result = {}
  for _, item in ipairs(items) do
    result[#result + 1] = utils.transform(item)
  end
  return result
end

local function validate(input)
  if type(input) ~= "table" then
    vim.notify("invalid input", vim.log.levels.ERROR)
    return false
  end
  return true
end

return { process = process, validate = validate }
]],
  rename_target = "process",
  rename_new    = "transform_all",
}

-- TypeScript sample (ts_ls / tsserver / vtsls)
local TS_CODE = {
  ft = "typescript",
  lsp_names = { "ts_ls", "tsserver", "vtsls", "typescript-language-server" },
  main = [[
import { createServer } from "./server";
import { Logger } from "./logger";

interface Config {
  host: string;
  port: number;
  debug: boolean;
}

function bootstrap(config: Config): void {
  const logger = new Logger(config.debug);
  const server = createServer(config.host, config.port);
  logger.info("Starting server...");
  server.listen();
}

export { bootstrap, Config };
]],
  rename_target = "bootstrap",
  rename_new    = "startApplication",
}

-- Python sample (pyright / pylsp / python-lsp-server)
local PY_CODE = {
  ft = "python",
  lsp_names = { "pyright", "pylsp", "python-lsp-server", "jedi_language_server" },
  main = [[
from dataclasses import dataclass
from typing import List, Optional

@dataclass
class User:
    id: int
    name: str
    email: str
    active: bool = True

def find_user(users: List[User], user_id: int) -> Optional[User]:
    for user in users:
        if user.id == user_id:
            return user
    return None

def deactivate_user(users: List[User], user_id: int) -> bool:
    user = find_user(users, user_id)
    if user:
        user.active = False
        return True
    return False
]],
  rename_target = "find_user",
  rename_new    = "get_user_by_id",
}

-- Go sample (gopls)
local GO_CODE = {
  ft = "go",
  lsp_names = { "gopls" },
  main = [[
package api

import (
	"fmt"
	"net/http"
)

type Handler struct {
	logger Logger
	db     Database
}

func NewHandler(logger Logger, db Database) *Handler {
	return &Handler{logger: logger, db: db}
}

func (h *Handler) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if err := h.db.Ping(); err != nil {
		h.logger.Error(fmt.Sprintf("db unreachable: %v", err))
		http.Error(w, "service unavailable", http.StatusServiceUnavailable)
		return
	}
	w.WriteHeader(http.StatusOK)
}
]],
  rename_target = "NewHandler",
  rename_new    = "CreateHandler",
}

-- Fallback (generic) when no specific LSP detected
local GENERIC_CODE = {
  ft = "lua",
  lsp_names = {},
  main = LUA_CODE.main,
  rename_target = LUA_CODE.rename_target,
  rename_new    = LUA_CODE.rename_new,
}

-- Pick the best code sample for the player's LSP setup.
local function pick_code(lsp_servers)
  local candidates = { LUA_CODE, TS_CODE, PY_CODE, GO_CODE }
  local server_set = {}
  for _, s in ipairs(lsp_servers) do server_set[s] = true end
  for _, c in ipairs(candidates) do
    for _, name in ipairs(c.lsp_names) do
      if server_set[name] then return c end
    end
  end
  return GENERIC_CODE
end

-- ---------------------------------------------------------------------------
-- Shared validate helpers
-- ---------------------------------------------------------------------------

local function cur(bufnr)
  local win = vim.fn.bufwinid(bufnr)
  if win == -1 then return nil end
  return vim.api.nvim_win_get_cursor(win)
end

-- True when the cursor moved to a different buffer (gd / gr jumped).
local function jumped_away(bufnr)
  return vim.api.nvim_get_current_buf() ~= bufnr
end

-- True when a floating window exists (K hover docs).
local function has_float()
  for _, win in ipairs(vim.api.nvim_list_wins()) do
    local cfg = vim.api.nvim_win_get_config(win)
    if cfg.relative ~= "" then return true end
  end
  return false
end

-- True when the quickfix or location list is non-empty (gr references).
local function has_qf_or_loclist()
  local qf = vim.fn.getqflist({ size = 0 })
  if qf.size > 0 then return true end
  local ll = vim.fn.getloclist(0, { size = 0 })
  return ll.size > 0
end

-- ---------------------------------------------------------------------------
-- build(profile)
-- ---------------------------------------------------------------------------

function M.build(profile)
  if #profile.lsp_servers == 0 then
    vim.notify(
      "NeoQuest Ch10: No LSP detected. Configure an LSP server to unlock LSP missions.",
      vim.log.levels.WARN)
    return {}
  end

  local code   = pick_code(profile.lsp_servers)
  local ft     = code.ft
  local leader = profile.leader

  local function lmap(key)
    return key:gsub("<leader>", leader == "<Space>" and " " or leader)
  end

  return {

    -- ------------------------------------------------------------------
    -- 10.1  Go to Definition  (gd)
    -- ------------------------------------------------------------------
    {
      id    = "10.1",
      title = "Go to Definition",
      scenario = string.format([[
Your cursor is on a function call. Use LSP to jump directly
to where that function is defined — even if it's in another
file. No searching, no scrolling.
]], ""),
      goal_description = "Press `gd` with the cursor on a symbol to jump to its definition.",
      filetype         = ft,
      initial_buffer   = code.main,

      validate = function(bufnr)
        -- Success: jumped to a different buffer (definition was in another file)
        -- OR cursor moved significantly (definition was in same file, different line)
        if jumped_away(bufnr) then return true end
        local c = cur(bufnr)
        return c ~= nil and c[1] <= 3  -- jumped to top (import/definition area)
      end,

      par_keystrokes = 2,  -- gd
      hints = {
        "Position your cursor on a function or variable name first.",
        "`gd` (go to definition) asks the LSP where this symbol is defined.",
        "Place cursor on a function name and press `gd`.",
      },
      new_skill = "`gd` — LSP go to definition",
    },

    -- ------------------------------------------------------------------
    -- 10.2  Find All References  (gr)
    -- ------------------------------------------------------------------
    {
      id    = "10.2",
      title = "Find All References",
      scenario = [[
You want to know everywhere a function is called before
renaming it. Use LSP to find all references — the results
will appear in a quickfix or location list.
]],
      goal_description = "Use `gr` to find all references to a symbol.",
      filetype         = ft,
      initial_buffer   = code.main,

      validate = function(bufnr)
        return jumped_away(bufnr) or has_qf_or_loclist()
      end,

      par_keystrokes = 2,  -- gr
      hints = {
        "LSP can show you every place a symbol is used across the codebase.",
        "`gr` (go to references) lists all usages of the symbol under the cursor.",
        "Place cursor on a function name and press `gr`.",
      },
      new_skill = "`gr` — LSP find all references",
    },

    -- ------------------------------------------------------------------
    -- 10.3  Hover Documentation  (K)
    -- ------------------------------------------------------------------
    {
      id    = "10.3",
      title = "Hover Docs",
      scenario = [[
You're reading unfamiliar code and want to see the type
signature and documentation for a function without opening
its definition file. Use LSP hover.
]],
      goal_description = "Press `K` over a symbol to view its hover documentation.",
      filetype         = ft,
      initial_buffer   = code.main,

      validate = function(bufnr)
        -- A floating window appeared (hover popup)
        return has_float()
      end,

      par_keystrokes = 1,  -- K
      hints = {
        "LSP can show inline documentation without leaving your current buffer.",
        "`K` (capital K) triggers LSP hover, showing type info and docs in a float.",
        "Place cursor on any symbol and press `K`.",
      },
      new_skill = "`K` — LSP hover documentation",
    },

    -- ------------------------------------------------------------------
    -- 10.4  Rename Symbol  (<leader>rn)
    -- ------------------------------------------------------------------
    {
      id    = "10.4",
      title = "Rename Everywhere",
      scenario = string.format([[
The function `%s` needs a better name. Use LSP rename to
update every reference in one operation — no search/replace,
no missing occurrences.
]], code.rename_target),
      goal_description = string.format(
        "Rename `%s` to `%s` using `%srn`.",
        code.rename_target, code.rename_new,
        leader == "<Space>" and "<Space>" or leader),
      filetype = ft,
      initial_buffer = code.main,

      validate = function(bufnr)
        -- Check buffer no longer contains the old name (or new name present)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        local found_old = false
        local found_new = false
        for _, l in ipairs(lines) do
          if l:match(code.rename_target) then found_old = true end
          if l:match(code.rename_new)    then found_new = true end
        end
        -- New name present and old function definition replaced
        return found_new and (not found_old or found_new)
      end,

      par_keystrokes = #code.rename_new + 4,
      hints = {
        "LSP rename updates all references to a symbol across the whole project.",
        string.format("`%srn` triggers LSP rename on the symbol under the cursor.", leader),
        string.format("Place cursor on `%s`, press `%srn`, type `%s`, press Enter.",
          code.rename_target, leader, code.rename_new),
      },
      new_skill = string.format("`%srn` — LSP rename symbol project-wide", leader),
    },

    -- ------------------------------------------------------------------
    -- 10.5  Code Action  (<leader>ca)
    -- ------------------------------------------------------------------
    {
      id    = "10.5",
      title = "Fix with Code Action",
      scenario = [[
The LSP has detected an issue and is offering an automatic
fix. Trigger the code action menu to apply it — no manual
editing required.
]],
      goal_description = string.format("Open the code action menu with `%sca`.", leader),
      filetype         = ft,
      initial_buffer   = code.main,

      validate = function(bufnr)
        -- A float or prompt appeared (code action menu)
        return has_float()
          or (vim.b[bufnr] and (
            vim.b[bufnr]._nq_cmd == "lua vim.lsp.buf.code_action()" or
            has_qf_or_loclist()
          ))
      end,

      par_keystrokes = 3,
      hints = {
        "LSP can suggest and automatically apply fixes for detected issues.",
        string.format("`%sca` opens the code action menu for the symbol under the cursor.", leader),
        string.format("Place cursor on a symbol with a diagnostic, then press `%sca`.", leader),
      },
      new_skill = string.format("`%sca` — LSP code actions (auto-fix)", leader),
    },

    -- ------------------------------------------------------------------
    -- 10.6  Navigate Diagnostics  ([d, ]d)
    -- ------------------------------------------------------------------
    {
      id    = "10.6",
      title = "Jump the Errors",
      scenario = [[
This buffer has multiple diagnostic errors. Navigate between
them using jump-to-diagnostic motions — no mouse, no `:lnext`.
]],
      goal_description = "Use `]d` to jump to the next diagnostic, then `[d` to go back.",
      filetype         = ft,
      initial_buffer   = code.main,

      validate = function(bufnr)
        -- Check cursor moved to a diagnostic location
        local c = cur(bufnr)
        if not c then return false end
        local diags = vim.diagnostic.get(bufnr)
        for _, d in ipairs(diags) do
          -- diagnostic row is 0-indexed
          if d.lnum + 1 == c[1] then return true end
        end
        -- Also accept if they typed the command
        local cmd = vim.b[bufnr] and vim.b[bufnr]._nq_cmd or ""
        return cmd:match("diagnostic") ~= nil
      end,

      par_keystrokes = 2,
      hints = {
        "LSP diagnostics can be navigated with bracket motions.",
        "`]d` jumps to the next diagnostic. `[d` jumps to the previous one.",
        "Press `]d` to jump to the first diagnostic in the file.",
      },
      new_skill = "`]d` next diagnostic · `[d` previous diagnostic",
    },

  }
end

return M
