-- detector.lua — Local environment scanner for NeoQuest.
--
-- Produces a capability profile that personalises game content:
--   • Enables/disables plugin missions in Ch09
--   • Enables/disables LSP missions in Ch10
--   • Shows the player's actual <leader> key in HUD hints
--   • Personalises hint text ("your telescope is bound to <Space>ff")
--
-- scan() is called once at startup (or manually via :NeoQuest scan).
-- Results are cached in _profile for the session lifetime.

local M = {}

local _profile = nil  -- cached after first scan

-- ---------------------------------------------------------------------------
-- Task 8 — Plugin manager detection
-- ---------------------------------------------------------------------------

-- Each detector returns the manager name if found, or nil.

local function detect_lazy()
  local ok, lazy = pcall(require, "lazy")
  if ok and lazy and type(lazy.plugins) == "function" then
    return "lazy"
  end
end

local function detect_packer()
  -- packer exposes _G.packer_plugins after it loads
  if type(_G.packer_plugins) == "table" then
    return "packer"
  end
  -- Also check if packer module exists
  local ok = pcall(require, "packer")
  if ok then return "packer" end
end

local function detect_vim_plug()
  -- vim-plug populates vim.g.plugs
  if type(vim.g.plugs) == "table" then
    return "vim-plug"
  end
end

local function detect_rocks()
  local ok = pcall(require, "rocks")
  if ok then return "rocks.nvim" end
end

local function find_plugin_manager()
  return detect_lazy()
    or detect_rocks()
    or detect_packer()
    or detect_vim_plug()
    or nil
end

-- ---------------------------------------------------------------------------
-- Task 9 — Installed plugin list
-- ---------------------------------------------------------------------------

-- Normalise a raw plugin name/path to a bare "name.nvim" style slug.
-- e.g. "nvim-telescope/telescope.nvim" → "telescope.nvim"
--      "telescope.nvim"                → "telescope.nvim"
local function normalise_plugin_name(raw)
  if not raw or raw == "" then return nil end
  -- Strip leading path component (owner/repo)
  local name = raw:match("[^/]+$") or raw
  -- Lower-case for consistent comparison
  return name:lower()
end

-- Build the plugin list from lazy.nvim.
local function plugins_from_lazy()
  local ok, lazy = pcall(require, "lazy")
  if not ok then return {} end
  local list = {}
  local ok2, plugins = pcall(lazy.plugins)
  if not ok2 or type(plugins) ~= "table" then return {} end
  for _, spec in ipairs(plugins) do
    local name = normalise_plugin_name(spec.name or spec[1] or "")
    if name then list[#list + 1] = name end
  end
  return list
end

-- Build the plugin list from packer.nvim.
local function plugins_from_packer()
  if type(_G.packer_plugins) ~= "table" then return {} end
  local list = {}
  for name in pairs(_G.packer_plugins) do
    local n = normalise_plugin_name(name)
    if n then list[#list + 1] = n end
  end
  return list
end

-- Build the plugin list from vim-plug.
local function plugins_from_vim_plug()
  if type(vim.g.plugs) ~= "table" then return {} end
  local list = {}
  for name in pairs(vim.g.plugs) do
    local n = normalise_plugin_name(name)
    if n then list[#list + 1] = n end
  end
  return list
end

-- Fallback: scan runtimepath for directories that look like plugins.
local function plugins_from_rtp()
  local list = {}
  local rtp = vim.opt.runtimepath:get()
  for _, path in ipairs(rtp) do
    -- Skip built-in Neovim paths and the user's config root
    if not path:match("/nvim/runtime")
       and not path:match("%.config/nvim$")
       and not path:match("%.local/share/nvim$") then
      local name = path:match("([^/]+)$")
      if name and name ~= "" then
        local n = normalise_plugin_name(name)
        if n and n:match("%.n?vim$") or n:match("n?vim%-") then
          list[#list + 1] = n
        end
      end
    end
  end
  return list
end

local function get_plugin_list(manager)
  if manager == "lazy"     then return plugins_from_lazy()    end
  if manager == "packer"   then return plugins_from_packer()  end
  if manager == "vim-plug" then return plugins_from_vim_plug() end
  return plugins_from_rtp()
end

-- ---------------------------------------------------------------------------
-- Task 10 — LSP servers, leader key, system capabilities
-- ---------------------------------------------------------------------------

local function get_lsp_servers()
  local servers = {}
  -- vim.lsp.get_clients() is the modern API (0.10+); fall back for 0.9.x
  local clients
  if vim.lsp.get_clients then
    clients = vim.lsp.get_clients()
  else
    clients = vim.lsp.get_active_clients()  -- 0.9.x
  end
  local seen = {}
  for _, client in ipairs(clients or {}) do
    if client.name and not seen[client.name] then
      seen[client.name] = true
      servers[#servers + 1] = client.name
    end
  end
  -- Also check mason-lspconfig if available, to list *configured* servers
  -- (not just the ones active in the current buffer)
  local ok, mlsp = pcall(require, "mason-lspconfig")
  if ok and mlsp and type(mlsp.get_installed_servers) == "function" then
    local installed = mlsp.get_installed_servers() or {}
    for _, name in ipairs(installed) do
      if not seen[name] then
        seen[name] = true
        servers[#servers + 1] = name
      end
    end
  end
  return servers
end

local function get_leader()
  local leader = vim.g.mapleader
  if not leader or leader == "" then
    return "\\"
  end
  -- Show <Space> instead of a raw space character for readability
  if leader == " " then return "<Space>" end
  return leader
end

local function get_capabilities()
  return {
    has_clipboard  = vim.fn.has("clipboard") == 1 or vim.fn.has("xclip") == 1
                     or vim.fn.has("wl-clipboard") == 1,
    has_treesitter = (function()
      local ok = pcall(require, "nvim-treesitter")
      return ok
    end)(),
    has_git        = vim.fn.executable("git") == 1,
    has_curl       = vim.fn.executable("curl") == 1,
    neovim_version = vim.version and tostring(vim.version()) or "unknown",
  }
end

-- ---------------------------------------------------------------------------
-- Task 11 — Relevant keymap detection for personalised hints
-- ---------------------------------------------------------------------------

-- For each well-known plugin, define the canonical keymap(s) we care about.
-- maparg returns "" if the map doesn't exist.
local PLUGIN_KEYMAPS = {
  ["telescope.nvim"] = {
    telescope_find_files  = { lhs = "<leader>ff", mode = "n" },
    telescope_live_grep   = { lhs = "<leader>fg", mode = "n" },
    telescope_buffers     = { lhs = "<leader>fb", mode = "n" },
    telescope_help        = { lhs = "<leader>fh", mode = "n" },
  },
  ["neo-tree.nvim"] = {
    neotree_toggle = { lhs = "<leader>e", mode = "n" },
  },
  ["nvim-tree.lua"] = {
    nvimtree_toggle = { lhs = "<leader>e", mode = "n" },
  },
  ["harpoon"] = {
    harpoon_add    = { lhs = "<leader>a", mode = "n" },
    harpoon_menu   = { lhs = "<C-e>",     mode = "n" },
  },
  ["leap.nvim"] = {
    leap_forward  = { lhs = "s",  mode = "n" },
    leap_backward = { lhs = "S",  mode = "n" },
  },
  ["flash.nvim"] = {
    flash_jump = { lhs = "s", mode = "n" },
  },
  ["oil.nvim"] = {
    oil_open = { lhs = "-", mode = "n" },
  },
  ["mini.surround"] = {
    mini_surround_add    = { lhs = "gsa", mode = "n" },
    mini_surround_delete = { lhs = "gsd", mode = "n" },
  },
  ["nvim-surround"] = {
    surround_normal = { lhs = "ys", mode = "n" },
  },
  ["comment.nvim"] = {
    comment_toggle = { lhs = "gcc", mode = "n" },
  },
  ["zen-mode.nvim"] = {
    zenmode_toggle = { lhs = "<leader>z", mode = "n" },
  },
  ["gitsigns.nvim"] = {
    gitsigns_stage_hunk  = { lhs = "<leader>hs", mode = "n" },
    gitsigns_next_hunk   = { lhs = "]c",          mode = "n" },
    gitsigns_prev_hunk   = { lhs = "[c",          mode = "n" },
  },
  ["vim-fugitive"] = {
    fugitive_status = { lhs = "<leader>gs", mode = "n" },
  },
}

-- Resolve <leader> placeholder in an lhs string.
local function resolve_leader(lhs, leader_raw)
  -- leader_raw is the actual mapleader value (space, comma, etc.)
  local raw = vim.g.mapleader or "\\"
  return lhs:gsub("<leader>", raw)
end

-- Check what key a plugin action is actually bound to.
-- Returns the lhs string that works, or the default if unbound.
local function probe_keymap(lhs, mode)
  local resolved = resolve_leader(lhs, vim.g.mapleader)
  local result = vim.fn.maparg(resolved, mode, false, true)
  if result and result.lhs and result.lhs ~= "" then
    -- Return a display-friendly version
    return lhs  -- keep the <leader>-style version for hints
  end
  return nil  -- not bound
end

local function get_plugin_keymaps(plugins_set)
  local keymaps = {}
  for plugin, maps in pairs(PLUGIN_KEYMAPS) do
    if plugins_set[plugin] then
      for action_id, map in pairs(maps) do
        local bound = probe_keymap(map.lhs, map.mode)
        keymaps[action_id] = bound or map.lhs  -- use default if not explicitly bound
      end
    end
  end
  return keymaps
end

-- ---------------------------------------------------------------------------
-- Task 12 — M.scan(), caching, convenience helpers
-- ---------------------------------------------------------------------------

function M.scan()
  local manager  = find_plugin_manager()
  local raw_list = get_plugin_list(manager)

  -- Build a set for O(1) lookup
  local plugins_set = {}
  for _, name in ipairs(raw_list) do
    plugins_set[name] = true
  end

  local lsp_servers  = get_lsp_servers()
  local leader       = get_leader()
  local caps         = get_capabilities()
  local keymaps      = get_plugin_keymaps(plugins_set)
  local colorscheme  = vim.g.colors_name or "default"

  _profile = {
    plugin_manager = manager,
    plugins        = raw_list,       -- ordered list
    plugins_set    = plugins_set,    -- set for fast lookup
    lsp_servers    = lsp_servers,
    colorscheme    = colorscheme,
    leader         = leader,
    keymaps        = keymaps,
    has_clipboard  = caps.has_clipboard,
    has_treesitter = caps.has_treesitter,
    has_git        = caps.has_git,
    has_curl       = caps.has_curl,
    neovim_version = caps.neovim_version,
  }

  return _profile
end

-- Return the cached profile, scanning first if needed.
function M.profile()
  if not _profile then M.scan() end
  return _profile
end

-- Invalidate cache (used after :NeoQuest scan or plugin changes).
function M.invalidate()
  _profile = nil
end

-- ---------------------------------------------------------------------------
-- Convenience helpers (used by chapter files to gate missions)
-- ---------------------------------------------------------------------------

-- Check whether a plugin is installed (normalised name match).
function M.has_plugin(name)
  local p = M.profile()
  local n = normalise_plugin_name(name)
  return p.plugins_set[n] == true
end

-- Check whether an LSP server is configured.
function M.has_lsp(server_name)
  local p = M.profile()
  for _, s in ipairs(p.lsp_servers) do
    if s == server_name then return true end
  end
  return false
end

-- Check whether any LSP server is available at all.
function M.has_any_lsp()
  return #M.profile().lsp_servers > 0
end

-- Return the bound keymap for an action, or the default fallback string.
-- e.g. M.keymap("telescope_find_files", "<leader>ff")
function M.keymap(action_id, fallback)
  local p = M.profile()
  return p.keymaps[action_id] or fallback or ""
end

-- Return the leader key as a display string (e.g. "<Space>" or ",").
function M.leader()
  return M.profile().leader
end

-- Build a human-readable summary for the :NeoQuest scan notification.
function M.summary()
  local p = M.profile()
  local lines = {
    string.format("Plugin manager: %s", p.plugin_manager or "none detected"),
    string.format("Plugins: %d installed", #p.plugins),
    string.format("LSP servers: %s",
      #p.lsp_servers > 0 and table.concat(p.lsp_servers, ", ") or "none"),
    string.format("Leader key: %s", p.leader),
    string.format("Clipboard: %s  Treesitter: %s  Git: %s",
      p.has_clipboard  and "yes" or "no",
      p.has_treesitter and "yes" or "no",
      p.has_git        and "yes" or "no"),
  }
  return table.concat(lines, "\n")
end

return M
