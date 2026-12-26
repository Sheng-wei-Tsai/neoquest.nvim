# NeoQuest.nvim

[![Tests](https://github.com/Sheng-wei-Tsai/neoquest.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/Sheng-wei-Tsai/neoquest.nvim/actions/workflows/test.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A Neovim plugin and standalone terminal game that turns real Neovim into a progressive Vim learning adventure — from complete beginner **Arcade** battles to **12-chapter RPG missions**, **Engineering**, and **The Forge**.

Practice real Neovim skills inside real buffers, without touching your editor config.

## Quick Install (One Line — Arcade & Standalone CLI)

```sh
curl -fsSL https://raw.githubusercontent.com/Sheng-wei-Tsai/neoquest.nvim/master/install.sh | sh
```

- Needs `curl`, `tar` and `gzip`. If your shell cannot find `neoquest` afterwards, run `~/.local/bin/neoquest`.
- Requires **no `sudo`** and **never edits your shell profile or Neovim config**.
- Reuses your system Neovim (`>= 0.9`) when present, or downloads a SHA-256-verified Neovim `v0.12.7` into NeoQuest's own data folder (`${XDG_DATA_HOME:-$HOME/.local/share}/neoquest`).
- Includes the SHA-256-verified **Duel** helper for macOS and Linux (arm64 and x86-64). If its download fails, single-player still installs.
- Re-running the installer updates cleanly and preserves the previous version if a download fails.

| Command | Action |
| --- | --- |
| `neoquest` | Start **Arcade** (first launch enters Lesson 1.1: `j` and `k`) |
| `neoquest duel` | Open **Duel** lobby: **`[b]` Practice vs Bot** (1–5) or **`[w]` Host on this Wi-Fi** (TLS 1.3 LAN) |
| `neoquest learn` | Open the **Engineering & Forge** curriculum |
| `neoquest vim` | Open the **12-chapter Vim RPG** missions |
| `neoquest uninstall` | Remove the `neoquest` command symlink and print the program folder, size, save paths, and exact removal command (deletes no folders itself) |

Plugin users can also run `:NeoQuest arcade` or `:NeoQuest duel` inside Neovim (`:NeoQuest` stays unchanged). See [`docs/DUEL.md`](docs/DUEL.md) for local, Wi-Fi LAN, and bot Duel details.

### NeoQuest Arcade (Chapter 1)

Learn real Vim through short 10-rep battles and a 3-phase Boss fight (`Null Wyrm`), with a live terminal Dashboard featuring braille rings, history curves, and weak-spot drills (`full`, `256`, and `ascii` graphics modes):

- **1.1 First Steps** (`j` `k`) · **1.2 Side Step** (`h` `l`) · **1.3 Switch Modes** (`i` `<Esc>`) · **1.4 Word Hopper** (`w` `b`) · **1.5 Word Edges** (`e` `W` `B` `E`) · **Boss: Null Wyrm**
- Progress is appended cleanly to `stdpath('data')/neoquest_arcade.jsonl` (lock-free, single append write + fsync; legacy `neoquest_arcade.json` is read read-only if present), separate from existing saves.

![NeoQuest Arcade Dashboard (wide, full mode — invented sample practice data)](docs/proof/arcade/dashboard-wide.png)
*Screenshot captured from real tmux terminal output using invented sample practice data. See [`docs/ARCADE_AUDIT.md`](docs/ARCADE_AUDIT.md) for all modes (`80x24`, `256`, `ascii`, battle CRIT, and Boss).*

- **26-Second Live Neovim Terminal Demo**: [`docs/demo/neoquest-demo.mp4`](docs/demo/neoquest-demo.mp4)
- **Engineering Case Study (Architecture + 5 Real Challenges Solved)**: [`docs/ENGINEERING_CASE_STUDY.md`](docs/ENGINEERING_CASE_STUDY.md)
- **Arcade Verification Audit**: [`docs/ARCADE_AUDIT.md`](docs/ARCADE_AUDIT.md)
- **User Guide**: [`docs/USER_GUIDE.md`](docs/USER_GUIDE.md)

![NeoQuest.nvim Live Dashboard in Neovim](docs/demo/neoquest-poster.png)

---

## Engineering campaign

Run `neoquest learn` (or `./scripts/neoquest learn` from a checkout), or type
`:NeoQuest learn` in the plugin. Press **e** on the Vim dashboard to switch
to the campaign. The standalone launcher skips user plugins. Use an 80×24
or larger terminal.

| Levels | Practice |
| --- | --- |
| 01–05 | Python values, branches, loops, functions and tests |
| 06–10 | Lists, stacks, maps, sets and queues |
| 11–15 | Scaling, binary search, sliding windows, BFS and memoization |
| 16–20 | Cache freshness, load spikes, retry ordering, outages and authorization |
| 21–25 | Retrieval, untrusted input, tool permissions, evaluations and approval gates |

**Enter** continues. Type a choice number, press **a** to fill a code blank,
or enter the four actions in order. Backspace undoes a step. **?** gives a hint,
**j/k** scroll, **m** opens the map and **g** shows earned relics. First clears
award 100 XP plus 25 for no misses in that attempt. **d** starts up to three
unlocked drills for 75 XP once per local day. Any correct answer keeps the
streak alive. **Q** exits. Code answers use exact text after trimming whitespace.
The game never runs your input or calls a model.

Progress lives in `stdpath('data')/neoquest_learn.json`, separate from Vim
missions. If a save changes externally or is damaged, keep a backup and reopen
after checking the file. Read-only sessions cannot persist new progress.
Use `make test-engineering` to run the isolated campaign checks.

## Requirements

- Neovim >= 0.9.0 (tested on Neovim 0.9.5 & 0.12.7 in CI)
- Git (for Chapter 11 missions)
- Optional: any combination of your existing plugins — missions adapt to what you have installed (plugin install only; the standalone `neoquest` command skips your plugins):
  - [gitsigns.nvim](https://github.com/lewis6991/gitsigns.nvim), [vim-fugitive](https://github.com/tpope/vim-fugitive), or [lazygit.nvim](https://github.com/kdheepak/lazygit.nvim) (Chapter 11)
  - telescope.nvim, nvim-tree, harpoon, leap.nvim, oil.nvim, mini.surround, comment.nvim (Chapter 09)
  - Any LSP server configured via nvim-lspconfig or Mason (Chapter 10)
- Optional: `curl` + Ollama (`http://localhost:11434/api/generate`) or any OpenAI-compatible endpoint for `:NeoQuest coach` and `:NeoQuest create`

---

## Installation

### lazy.nvim

```lua
{
  "Sheng-wei-Tsai/neoquest.nvim",
  config = function()
    require("neoquest").setup({
      -- Optional: configure local Ollama or OpenAI-compatible coaching
      ai = {
        endpoint = "http://localhost:11434/api/generate",
        model = "llama3",
        timeout = 10,
      },
    })
  end,
}
```

### packer.nvim

```lua
use {
  "Sheng-wei-Tsai/neoquest.nvim",
  config = function()
    require("neoquest").setup()
  end,
}
```

### vim-plug

```vim
Plug 'Sheng-wei-Tsai/neoquest.nvim'
```

Then in your `init.lua`:

```lua
require("neoquest").setup()
```

---

## Quick Start

```vim
:NeoQuest
```

Opens the interactive RPG dashboard (`r` to resume, `c` for chapters, `s` for stats, `q` to close). To jump straight into your next mission:

```vim
:NeoQuest start
```

---

## Commands

| Command | Action |
|---|---|
| `:NeoQuest` | Open the RPG dashboard |
| `:NeoQuest arcade` | Open **NeoQuest Arcade** (first run starts Lesson 1.1) |
| `:NeoQuest learn` | Open the Engineering & Forge curriculum |
| `:NeoQuest start` | Resume your current mission |
| `:NeoQuest chapters` | Open the interactive 12-chapter selector |
| `:NeoQuest chapter {1-12}` | Jump directly to a specific chapter |
| `:NeoQuest hint` | Reveal the next progressive hint level (−20 XP each) |
| `:NeoQuest skip` | Skip the current mission (no XP awarded) |
| `:NeoQuest stats` | Open analytics, efficiency metrics, key heatmap & badges |
| `:NeoQuest coach` | Ask the async AI coach for tailored post-mission keystroke tips |
| `:NeoQuest create` | Generate & validate a custom mission from a plain-English prompt |
| `:NeoQuest scan` | Re-run the environment & plugin detector |
| `:NeoQuest reset` | Reset RPG progress (Arcade, Engineering and Forge saves are kept) |

### In-mission keymaps (working buffer only)

| Key | Action |
|---|---|
| `<leader>?` | Reveal next hint |
| `<leader>nq` | Skip this mission |
| `<leader>c` | Open AI coach for last completed mission |

---

## Chapters (12 Progressive Skill Tiers)

| # | Title | Theme |
|---|---|---|
| 01 | Survival Mode | You just SSH'd into a prod server. Vim is the only editor. Survive. |
| 02 | Motion Mastery | Move fast without touching the mouse. |
| 03 | Editing Fundamentals | Refactor a config file under time pressure. |
| 04 | Text Objects | Edit a JSON API response without retyping structure. |
| 05 | Search & Replace | You inherited a legacy codebase. Rename everything. |
| 06 | Registers | Multi-clipboard like a professional. |
| 07 | Macros | 50 repetitive edits in a CSV. Do it in under 5 keystrokes. |
| 08 | Windows & Buffers | Juggling 4 files during a debugging session. |
| 09 | Your Plugins | Personalized missions based on your installed plugins. |
| 10 | LSP Workflows | Navigate and refactor using the Language Server Protocol. |
| 11 | Git Integration | A full feature branch workflow without leaving Neovim. |
| 12 | Master Missions | Real-world compound scenarios requiring the full skill tree. |

---

## Design Decisions

- **Real buffers, not a sandbox.** Missions run in your own Neovim with your own config, so skills transfer directly. Validation handles both custom `validate(bufnr)` predicates and normalized line diffs against `goal_buffer`, triggered by `TextChanged`, `BufWritePost`, `CursorMoved`, `CmdlineLeave`, and `QuitPre`.
- **Keystroke tracking stays cheap.** The `vim.on_key` callback does only light bookkeeping. Scoring and 8 anti-pattern detectors run once in `tracker.finalize()` after the mission ends.
- **Adapt to the player's setup.** `detector.lua` scans the plugin manager, installed plugins, LSP servers, and `<leader>` when first needed and caches the profile.
- **Local-first progress.** State is stored as portable JSON under `~/.local/share/nvim/neoquest/progress.json` with a `schema_version` and fallback to fresh state if corrupt. No account, no telemetry.
- **Optional non-blocking AI coaching.** Calls local Ollama or OpenAI-compatible endpoints via async `jobstart` + shell-escaped `curl`, so the editor never blocks and the game works 100% offline.

---

## Running the Tests

Tests use [plenary.nvim](https://github.com/nvim-lua/plenary.nvim)'s busted runner (**151 specs across 10 files**, including floating-window & validator smoke tests) and run across Neovim `v0.9.5` and `stable` in GitHub Actions:

```bash
make test               # all 151 specs
make test-engineering   # Engineering campaign checks
make test-forge         # Forge skill tree & interpreter checks
make test-arcade        # Arcade store, battle, 200-seed drills, arena, canvas & dashboard
make test-install       # Isolated installer & launcher tests (file:// sources, temp HOME)
scripts/arcade-smoke.sh # Real-terminal tmux playthrough (80x24 and 120x35)
```

If plenary isn't installed by lazy.nvim or packer, point to it: `PLENARY_PATH=/path/to/plenary.nvim make test`.

---

## License

MIT. See [LICENSE](LICENSE).

## The Forge

Press **f** from the engineering campaign to open the skill tree. Select a track
with **1–5**, press **Enter** to fight, then **e** to type the expression after
`return`. Try **h** for a hint, **g** for syntax, **S** to reveal the solution,
**n** for the next stage, **b** for the tree and **q** to close the Forge.
Use **j/k** to scroll in a lab.

Defeat Syntax Hydra to unlock both Data Structures and Systems. Algorithms
follows Data Structures. Clear Algorithms and Systems to unlock Agent
Engineering. Each stage awards 50 XP once. The three stages in a track
earn a trophy. The Forge shares campaign XP, streaks and the local save.

**r** on the tree opens due exercises. Passing a due review advances the
interval from 1 to 3, 7, 14 and finally 30 local calendar days. Missing
a mastered exercise resets it to tomorrow. Early practice grants no extra XP.

The evaluator accepts a Python subset with integer arithmetic, comparisons,
boolean logic, indexing, len, min and max. Use up to 180 bytes. Submitted
expressions are parsed in Lua with bounded depth and integer magnitude.
The game checks examples, so a pass cannot prove correctness for every input.

**c** after an attempt optionally requests advice from a running local Ollama
with deepseek-r1:7b installed. This sends only the prompt for that exercise,
your expression and the test verdict to 127.0.0.1 on port 11434. No automatic
model download. Model feedback can be wrong and cannot change grades.
The rest of the game works without Ollama. Run `make test-forge` for offline
regression checks.
