# NeoQuest — A Terminal Neovim Learning Game

## Vision

NeoQuest is a Neovim plugin (written in Lua) that turns your actual Neovim installation into a progressive RPG-style learning game. You practice real Neovim skills inside real buffers, in your real environment, with your real plugins. Every mission is a real-world coding scenario. Every chapter builds on the last.

No sandboxing. No fake editor. The whole game runs inside your Neovim.

---

## Feature Specs (context/)

Each feature has a detailed spec in the `context/` folder. Read these before implementing any feature.

| File | Feature |
|---|---|
| `context/feature-01-dashboard.md` | Full-screen dashboard: chapter progress, efficiency trend chart, top mistakes, badges |
| `context/feature-02-keystroke-tracker.md` | Keystroke recording, efficiency engine, anti-pattern detection, VPM metric |
| `context/feature-03-stats-screen.md` | 4-tab stats screen: overview, mission breakdown table, keyboard heatmap, personal records |
| `context/feature-04-gamification.md` | XP/leveling, streak system, badges, daily challenge, combo system, addiction loop design |
| `context/feature-05-speed-and-time.md` | Live timer, par_seconds, ghost system (race your best), speed records |
| `context/feature-06-online-battle.md` | Real-time 1v1 race via WebSocket, matchmaking, private matches, anti-cheat |
| `context/feature-07-leaderboard-and-profiles.md` | 5-dimension global leaderboard, public profiles, friends/follow, challenge-to-battle |

Resources referenced during design are in `resources/`.

---

## Architecture

### Technology Stack

| Layer | Choice | Reason |
|---|---|---|
| Language | Lua | Native Neovim plugin language, zero deps |
| UI | Neovim floating windows + virtual text | Native, no external library needed |
| State | JSON file (`~/.local/share/nvim/neoquest/progress.json`) | Human-readable, portable |
| Plugin detection | Parse `~/.config/nvim/` + `require("lazy").plugins()` / packer | Adapts game content to your installed plugins |
| Validation | Neovim autocommands + buffer diff | Checks goal state after each action |
| Battle server | Go or Node.js + WebSocket + Redis + Postgres | Real-time 1v1 matchmaking and relay |
| Auth | GitHub OAuth → JWT stored in `~/.local/share/nvim/neoquest/auth.json` | Optional, only for battle/leaderboard |

### File Structure

```
neovim-game/
├── CLAUDE.md                   ← This file
├── context/                    ← Feature specs (one file per feature)
│   ├── feature-01-dashboard.md
│   ├── feature-02-keystroke-tracker.md
│   ├── feature-03-stats-screen.md
│   ├── feature-04-gamification.md
│   ├── feature-05-speed-and-time.md
│   ├── feature-06-online-battle.md
│   └── feature-07-leaderboard-and-profiles.md
├── resources/                  ← Reference materials
│   └── summary.pdf
├── lua/
│   └── neoquest/
│       ├── init.lua            ← Entry point, setup(), :NeoQuest command
│       ├── engine.lua          ← Game loop, state machine
│       ├── ui.lua              ← HUD, floating panels, progress bar
│       ├── validator.lua       ← Mission success/fail checking
│       ├── detector.lua        ← Local env scanner (plugins, keymaps, LSP)
│       ├── progress.lua        ← Save/load player state to JSON
│       ├── hints.lua           ← Progressive hint system (3 levels per mission)
│       └── chapters/
│           ├── init.lua        ← Chapter registry
│           ├── ch01_survival.lua
│           ├── ch02_motion.lua
│           ├── ch03_editing.lua
│           ├── ch04_text_objects.lua
│           ├── ch05_search.lua
│           ├── ch06_registers.lua
│           ├── ch07_macros.lua
│           ├── ch08_windows.lua
│           ├── ch09_plugins.lua   ← dynamic, based on detector.lua
│           ├── ch10_lsp.lua
│           ├── ch11_git.lua
│           └── ch12_master.lua
├── plugin/
│   └── neoquest.lua            ← Registers :NeoQuest command
└── README.md
```

---

## Game Design

### Core Loop

```
Open Neovim
    ↓
:NeoQuest  →  HUD appears (floating window: chapter, mission, XP, hints left)
    ↓
Mission brief appears in a split buffer (scenario context, goal, constraints)
    ↓
Player edits in the WORKING buffer using real Neovim
    ↓
Validator watches via autocommands (TextChanged, BufWritePost, CursorMoved)
    ↓
Goal reached? → XP gained, cinematic flash, next mission unlocked
Goal failed?  → Retry with optional hint consumption (-10 XP per hint)
    ↓
Chapter complete? → Summary screen, new skill badge, chapter unlocked
```

### Cumulative Skill Law

Every mission `N` in chapter `C` requires:
- All skills from chapters `1..C-1` to reach the solution
- Exactly one **new** skill introduced in chapter `C`

The game never gives you a shortcut. If chapter 3 is about text objects, the mission file is deliberately constructed so that raw character-by-character editing would take 40 keystrokes, but `ci"` solves it in 3.

### XP & Progression System

| Action | XP |
|---|---|
| Complete mission (no hints) | 100 |
| Complete mission (1 hint) | 80 |
| Complete mission (2 hints) | 60 |
| Complete mission (3 hints) | 40 |
| Speed bonus (under par keystrokes) | +20 |
| First attempt | +10 |

Levels: Novice → Apprentice → Journeyman → Craftsman → Expert → Vimmaster

---

## Chapters & Missions (Full Specification)

---

### Chapter 01 — Survival Mode
**Theme:** You just SSHed into a prod server. Vim is the only editor. Survive.
**New skills:** `:q!`, `:wq`, `i`, `<Esc>`, `h j k l`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 1.1 | A file is open and you need to quit without saving | Exit vim without saving | `:q!` |
| 1.2 | You need to add your name to a config line | Insert text, save, quit | `i`, `<Esc>`, `:wq` |
| 1.3 | Navigate to line 42 of a log file | Move cursor to specific line | `hjkl` |
| 1.4 | Fix a typo on line 7 of a Makefile | Navigate + replace a character | `r` |

---

### Chapter 02 — Motion Mastery
**Theme:** A codebase review — move fast without touching the mouse.
**Cumulative:** All Ch01 skills required
**New skills:** `w b e gg G 0 $ f F t T { } %`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 2.1 | Jump to the start of each function name in a file | Land cursor on 5 function names | `w`, `b` |
| 2.2 | Go to the last line of a 200-line config | Navigate to EOF and BOF | `gg`, `G` |
| 2.3 | Find the opening `{` matching a closing `}` | Jump to matching bracket | `%` |
| 2.4 | Jump to the first `(` on a line | Use character search | `f` |
| 2.5 | Navigate between paragraphs in a markdown doc | Paragraph motion | `{`, `}` |

---

### Chapter 03 — Editing Fundamentals
**Theme:** Refactor a small config file under time pressure.
**Cumulative:** All Ch01-02 skills
**New skills:** `x dd yy p P o O a A u <C-r> .`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 3.1 | Delete the current line from a YAML config | Remove a line | `dd` |
| 3.2 | Duplicate a function signature | Yank and paste a line | `yy`, `p` |
| 3.3 | Add a new config entry below the cursor | Open new line below | `o` |
| 3.4 | Undo a bad edit, then redo it | Undo/redo | `u`, `<C-r>` |
| 3.5 | Apply the same edit to 5 identical lines | Repeat last action | `.` |

---

### Chapter 04 — Text Objects
**Theme:** Edit a JSON API response — change values without retyping structure.
**Cumulative:** All Ch01-03 skills
**New skills:** `ci" ca" di{ da{ cit dat ciw daw cs"' (requires surround or native)`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 4.1 | Change a quoted string value in JSON | Replace string content, keep quotes | `ci"` |
| 4.2 | Delete an entire JSON key-value block `{...}` | Remove block including braces | `da{` |
| 4.3 | Replace a word anywhere in a line | Change inner word | `ciw` |
| 4.4 | Delete an HTML tag's content | Change inside tag | `cit` |
| 4.5 | Combine: navigate to a function, change its arg string | Ch02 motion + `ci"` | Ch02 + `ci"` |

---

### Chapter 05 — Search & Replace
**Theme:** You inherited a legacy codebase. Rename everything.
**Cumulative:** All Ch01-04
**New skills:** `/` `?` `n` `N` `*` `#` `:%s/old/new/gc` `:g/pattern/d`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 5.1 | Find all occurrences of `TODO` in a file | Navigate between matches | `/`, `n`, `N` |
| 5.2 | Rename `userID` to `userId` everywhere | Global substitute | `:%s/userID/userId/g` |
| 5.3 | Confirm each replacement of `foo` with `bar` | Interactive substitute | `:%s/foo/bar/gc` |
| 5.4 | Delete all blank lines from a file | Global delete | `:g/^$/d` |
| 5.5 | Find word under cursor across whole file | Search current word | `*` |

---

### Chapter 06 — Registers
**Theme:** Multi-clipboard like a professional. Copy 3 things simultaneously.
**Cumulative:** All Ch01-05
**New skills:** `"ayy` `"ap` `"+y` `"+p` `:reg` `"0p`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 6.1 | Copy two different lines and paste both in order | Named registers | `"ayy`, `"ap` |
| 6.2 | Copy code from Neovim and paste into terminal | System clipboard | `"+y`, `"+p` |
| 6.3 | After a `dd`, paste the last yank (not the delete) | Yank register | `"0p` |
| 6.4 | Inspect what's in all registers | View registers | `:reg` |

---

### Chapter 07 — Macros
**Theme:** 50 repetitive edits in a CSV. Do it in under 5 keystrokes.
**Cumulative:** All Ch01-06
**New skills:** `qa` ... `q` `@a` `@@` `5@a` `qA` (append to macro)

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 7.1 | Wrap every line in quotes | Record and play basic macro | `qa`, `q`, `@a` |
| 7.2 | Repeat the macro 20 times | Count prefix with macro | `20@a` |
| 7.3 | Fix a macro you recorded wrong | Append to macro | `qA` |
| 7.4 | Transform a CSV column format | Combine motion + text objects inside macro | All previous |

---

### Chapter 08 — Windows, Buffers & Tabs
**Theme:** Juggling 4 files at once during a debugging session.
**Cumulative:** All Ch01-07
**New skills:** `:sp` `:vsp` `<C-w>hjkl` `:bn` `:bp` `:bd` `:ls` `gt` `gT`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 8.1 | Open a second file side by side | Vertical split | `:vsp` |
| 8.2 | Move between splits fluidly | Window navigation | `<C-w>hjkl` |
| 8.3 | Switch between 3 open buffers | Buffer navigation | `:bn`, `:bp`, `:ls` |
| 8.4 | Open a reference file in a tab | Tab workflow | `:tabnew`, `gt` |
| 8.5 | Edit two files simultaneously (copy from one to other) | Cross-window yank/paste | All Ch06-08 |

---

### Chapter 09 — Your Plugins (Dynamic)
**Theme:** The game scans your `~/.config/nvim/` and generates missions based on what you have installed.
**This chapter is personalized.** The detector reads your plugin list and selects from a library of plugin-specific mission templates.

**Plugin mission library (examples):**

| Plugin | Mission | Skill |
|---|---|---|
| telescope.nvim | Find a file by fuzzy name | `<leader>ff` |
| telescope.nvim | Live grep for a function across the project | `<leader>fg` |
| nvim-tree / neo-tree | Navigate project tree, open a nested file | `<leader>e`, `hjkl` in tree |
| harpoon | Mark 3 files, jump between them instantly | `<leader>a`, `<C-h/j/k/l>` |
| leap.nvim / flash.nvim | Jump to any visible word in 2 keystrokes | `s` + label |
| oil.nvim | Rename a file by editing the directory buffer | Edit filename in oil buffer |
| mini.surround | Surround a word with brackets | `gsa`, `gsd` |
| comment.nvim | Comment out a block | `gc` + motion |
| nvim-spectre | Project-wide search and replace with preview | Spectre workflow |
| zen-mode.nvim | Enter focus mode for distraction-free editing | `:ZenMode` |

If a plugin is not installed, its missions are skipped or replaced with native-equivalent missions.

---

### Chapter 10 — LSP Workflows
**Theme:** Navigate and refactor a real TypeScript/Python/Go codebase using LSP.
**Prerequisite:** At least one LSP configured via Mason or nvim-lspconfig.
**New skills:** `gd` `gr` `K` `<leader>ca` `<leader>rn` `[d` `]d`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 10.1 | Jump to a function definition | Go to definition | `gd` |
| 10.2 | Find all usages of a variable | Go to references | `gr` |
| 10.3 | Read the type signature without opening the file | Hover docs | `K` |
| 10.4 | Rename a symbol project-wide via LSP | Rename refactor | `<leader>rn` |
| 10.5 | Apply a code action to fix a lint error | Code action | `<leader>ca` |
| 10.6 | Jump between diagnostic errors | Diagnostic navigation | `[d`, `]d` |

---

### Chapter 11 — Git Integration
**Theme:** A full feature branch workflow without leaving Neovim.
**Prerequisite:** fugitive or lazygit or gitsigns installed.
**New skills:** `:Git status`, `:Git diff`, `]c [c` (hunk nav), `:Git blame`

| Mission | Scenario | Goal | New Skill |
|---|---|---|---|
| 11.1 | Stage a hunk (not the whole file) | Partial staging | `<leader>hs` (gitsigns) |
| 11.2 | View what changed in the last commit | Git diff | `:Git diff HEAD~1` |
| 11.3 | Navigate between changed hunks | Hunk navigation | `]c`, `[c` |
| 11.4 | Write a commit message in Neovim | Commit with message | `:Git commit` |
| 11.5 | Blame a specific line to find who broke it | Git blame | `:Git blame` |

---

### Chapter 12 — Master Missions
**Theme:** Real-world compound scenarios that require everything.
**No new skills introduced.** Pure application of the full skill tree.

| Mission | Scenario | Skills Used |
|---|---|---|
| 12.1 | Refactor a 100-line file: rename 3 symbols, remove dead code, fix formatting | Ch02 + Ch04 + Ch05 + Ch10 |
| 12.2 | Review a git diff, stage only the relevant hunks, write a commit | Ch08 + Ch11 |
| 12.3 | Use a macro to transform a 50-line data file, then search/replace validate | Ch05 + Ch07 |
| 12.4 | Open 4 files, use harpoon, navigate via LSP, rename a type | Ch08 + Ch09 + Ch10 |
| 12.5 | Speed run: complete a full feature edit in under 30 keystrokes | Everything |

---

## Local Environment Detection

`detector.lua` runs on game start and produces a capability profile:

```lua
{
  plugin_manager = "lazy" | "packer" | "vim-plug" | nil,
  plugins = { "telescope.nvim", "nvim-treesitter", ... },
  lsp_servers = { "ts_ls", "pyright", "gopls", ... },
  colorscheme = "catppuccin",
  leader = " ",          -- read from init.lua/options.lua
  keymaps = { ... },     -- parsed from keymaps.lua
  has_clipboard = true,  -- checks if +clipboard compiled
  has_treesitter = true,
}
```

This profile:
1. Enables/disables plugin missions in Ch09
2. Enables/disables LSP missions in Ch10
3. Shows your actual `<leader>` key in all HUD hints
4. Personalizes hint text ("your `telescope` is bound to `<Space>ff`")

---

## UI Design

### HUD (always visible, top-right floating window)

```
╭─────────────────────────────╮
│ NeoQuest  ★ Journeyman      │
│ Ch03 · Mission 4/6          │
│ XP: 2,340  ▓▓▓▓▓░░░░  68%  │
│ Hints: ●●●  Par: 8 keys     │
╰─────────────────────────────╯
```

### Mission Brief (left split, read-only)

```
╭─────────────────────────────────────────────╮
│ MISSION 3.5 · The Repeater                  │
│                                             │
│ SCENARIO                                    │
│ You're cleaning up a config file.           │
│ Five lines all need the same edit:          │
│ add a trailing comma.                       │
│                                             │
│ GOAL                                        │
│ All 5 lines end with ","                    │
│                                             │
│ CONSTRAINT                                  │
│ Use at most 10 keystrokes total.            │
│                                             │
│ HINT  [press <leader>? to reveal]           │
│ ░░░░░░░░░░░░░░░░░░░░░░░░░░░░               │
╰─────────────────────────────────────────────╯
```

### Success Screen (centered float, auto-dismisses)

```
╭──────────────────────────╮
│                          │
│   ✓  MISSION COMPLETE    │
│                          │
│   Keystrokes used:  6    │
│   Par:              8    │
│   Speed bonus!    +20    │
│                          │
│   XP gained:      +120   │
│   Total XP:      2,460   │
│                          │
│   New skill unlocked:    │
│   「 . repeat last action」│
│                          │
╰──────────────────────────╯
```

---

## Commands

| Command | Action |
|---|---|
| `:NeoQuest` | Open dashboard (or main menu on first run) |
| `:NeoQuest start` | Resume current mission |
| `:NeoQuest chapter {n}` | Jump to chapter (if unlocked) |
| `:NeoQuest hint` | Reveal next hint level (-10 XP) |
| `:NeoQuest skip` | Skip current mission (no XP, stays unlocked) |
| `:NeoQuest stats` | Full stats screen (4 tabs) |
| `:NeoQuest dashboard` | Full dashboard view |
| `:NeoQuest battle` | Open battle lobby |
| `:NeoQuest leaderboard` | Global leaderboard |
| `:NeoQuest profile {user}` | View a player's public profile |
| `:NeoQuest login` | GitHub OAuth login (enables battle/leaderboard) |
| `:NeoQuest scan` | Re-run environment detector |
| `:NeoQuest reset` | Wipe progress and start over |

---

## Implementation Plan

### Phase 1 — Foundation
- [ ] `plugin/neoquest.lua` — register `:NeoQuest` command
- [ ] `lua/neoquest/init.lua` — `setup()`, command dispatch
- [ ] `lua/neoquest/progress.lua` — save/load JSON state
- [ ] `lua/neoquest/ui.lua` — HUD float, mission brief split, success/fail screens

### Phase 2 — Engine
- [ ] `lua/neoquest/engine.lua` — state machine: idle → briefing → active → validating → complete
- [ ] `lua/neoquest/validator.lua` — generic goal checking (buffer diff, cursor pos, keycount)
- [ ] `lua/neoquest/hints.lua` — 3-level hint system per mission

### Phase 3 — Environment
- [ ] `lua/neoquest/detector.lua` — plugin list, LSP servers, leader key, keymaps

### Phase 4 — Chapters 01–08
- [ ] Write all missions for Ch01–Ch08 (pure vanilla Neovim, no plugin dependency)
- [ ] Validate each mission definition format

### Phase 5 — Dynamic Chapters 09–11
- [ ] Plugin mission library with feature flags per plugin
- [ ] LSP mission templates with server detection
- [ ] Git mission templates with plugin detection (fugitive vs lazygit vs gitsigns)

### Phase 6 — Master Chapter & Polish
- [ ] Ch12 compound missions
- [ ] Keycount tracker (par system)
- [ ] Badge/achievement system
- [ ] README and installation instructions

---

## Mission Definition Format

Each mission is a Lua table:

```lua
{
  id = "3.5",
  title = "The Repeater",
  scenario = "You're cleaning up a config file...",
  goal_description = "All 5 lines end with ','",

  -- The buffer content the player starts with
  initial_buffer = [[
host = "localhost"
port = 8080
debug = true
timeout = 30
retries = 3
  ]],

  -- The exact buffer state that counts as success
  goal_buffer = [[
host = "localhost",
port = 8080,
debug = true,
timeout = 30,
retries = 3,
  ]],

  -- Or a validation function instead of exact match
  validate = function(bufnr)
    local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
    for _, line in ipairs(lines) do
      if line ~= "" and not line:match(",$") then return false end
    end
    return true
  end,

  par_keystrokes = 8,

  hints = {
    "Think about repeating your last action",
    "The `.` key repeats the last change",
    "Make the edit once, then use `.` on each remaining line",
  },

  new_skill = "`.` — repeat last change",

  -- optional: only show if plugin installed
  requires_plugin = nil,
}
```

---

## Non-Goals

- No fake/simulated Neovim — the game runs in your real Neovim
- No cloud sync — progress is local only
- No multiplayer — this is solo learning
- No Windows support (Mac/Linux only, at least initially)
- No Vimscript — Lua only

---

## Installation (target)

```lua
-- lazy.nvim
{
  "your-username/neoquest.nvim",
  config = function()
    require("neoquest").setup()
  end,
}
```

Then: `:NeoQuest`
