# NeoQuest — User Guide

Everything you need to know to install, play, and master NeoQuest.

---

## Table of Contents

1. [What Is NeoQuest?](#1-what-is-neoquest)
2. [Why NeoQuest?](#2-why-neoquest)
3. [Requirements](#3-requirements)
4. [Installation](#4-installation)
5. [Your First Session](#5-your-first-session)
6. [The Game Loop](#6-the-game-loop)
7. [The HUD](#7-the-hud)
8. [The Mission Brief](#8-the-mission-brief)
9. [Completing a Mission](#9-completing-a-mission)
10. [XP and Leveling](#10-xp-and-leveling)
11. [The Streak System](#11-the-streak-system)
12. [Badges](#12-badges)
13. [The Combo System](#13-the-combo-system)
14. [Daily Challenge](#14-the-daily-challenge)
15. [Hints](#15-hints)
16. [All Chapters Explained](#16-all-chapters-explained)
17. [Stats Screen](#17-the-stats-screen)
18. [AI Features](#18-ai-features)
19. [All Commands](#19-all-commands)
20. [In-Mission Keymaps](#20-in-mission-keymaps)
21. [Configuration](#21-configuration)
22. [Environment Detection](#22-environment-detection)
23. [Progress Storage](#23-progress-storage)
24. [Tips and Strategy](#24-tips-and-strategy)
25. [Frequently Asked Questions](#25-frequently-asked-questions)
26. [Troubleshooting](#26-troubleshooting)
27. [NeoQuest Arcade](#27-neoquest-arcade)

---

## 1. What Is NeoQuest?

NeoQuest is a **Neovim plugin that turns your editor into a learning game**.

Every mission is a real-world coding scenario you edit in a real buffer, using your real Neovim, with your real plugins and keymaps. There is no fake editor, no simulation, no separate app. When the game tells you to rename a symbol with `<leader>rn`, it is asking you to use your actual LSP.

The game is structured as 12 progressive chapters, each introducing one new set of Neovim skills. Every chapter builds on all the skills from every chapter before it. By the time you finish, you will be a fast, fluent Neovim user — not because you memorized a cheat sheet, but because you practiced in context until the motions became instinct.

---

## 2. Why NeoQuest?

### The problem with learning Neovim

Most people learn Neovim in one of two ways:

1. **Reading docs or watching videos.** You understand everything in the moment, but retention is poor. Without practice, the knowledge fades within days.

2. **Using it daily and slowly picking things up.** Progress is real, but it is random. You end up with large gaps — you know `ci"` but have never used `*`, or you use macros but never thought to append to one with `qA`.

Both approaches lack the key ingredient that drives real skill acquisition: **deliberate practice with immediate feedback**.

### What NeoQuest does differently

- **Missions are scenario-driven.** You are not asked to "press `w` 10 times." You are asked to rename a function across a file before the code review. The motion is a tool, not the lesson.

- **The environment is yours.** Your leader key, your plugins, your LSP. If you have Telescope mapped to `<Space>ff`, the game knows and tells you to press `<Space>ff`. No generic placeholder instructions.

- **Efficiency is measured.** Every mission has a `par` (the optimal keystroke count). You can see how close you are. The game rewards you for beating par with bonus XP and tracks your personal efficiency trend over time.

- **Anti-patterns are caught.** The keystroke tracker detects habits like using arrow keys in normal mode, pressing `<Esc>` repeatedly for no reason, or forgetting the `.` repeat operator. Your top mistakes are surfaced on the dashboard and stats screen.

- **Progress never goes backward.** Even a 40% efficiency run earns XP. The game is designed to make you feel momentum, not shame.

---

## 3. Requirements

| Requirement | Details |
|---|---|
| Neovim | 0.10 or newer for Arcade and Duel, 0.9 or newer for Vim RPG, Engineering and The Forge. The one-line installer brings its own Neovim when needed. |
| OS | macOS or Linux (Windows not currently supported) |
| Git | Required for Chapter 11 missions |
| curl | Required for AI coaching and mission generation features |

### Optional plugins (game adapts to what you have)

| Plugin | Used in |
|---|---|
| gitsigns.nvim | Chapter 11 (hunk staging) |
| vim-fugitive | Chapter 11 (`:Git commit`, `:Git blame`) |
| lazygit.nvim | Chapter 11 (alternative git workflow) |
| telescope.nvim | Chapter 09 (fuzzy find missions) |
| nvim-tree / neo-tree | Chapter 09 (file tree missions) |
| harpoon | Chapter 09 (file marking missions) |
| leap.nvim / flash.nvim | Chapter 09 (motion missions) |
| oil.nvim | Chapter 09 (file renaming missions) |
| mini.surround | Chapter 09 (surround missions) |
| comment.nvim | Chapter 09 (commenting missions) |
| Any LSP server | Chapter 10 (LSP workflow missions) |

If none of the optional plugins are installed, Chapters 09–11 will either use native-equivalent fallback missions or display a warning and skip those chapters.

---

## 4. Installation

### lazy.nvim (recommended)

```lua
{
  "Sheng-wei-Tsai/neoquest.nvim",
  config = function()
    require("neoquest").setup()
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

Add to your config:
```vim
Plug 'Sheng-wei-Tsai/neoquest.nvim'
```

Then in your `init.lua` (or a `lua/` block):
```lua
require("neoquest").setup()
```

### Verifying the install

After restarting Neovim, run:
```
:NeoQuest
```

If the dashboard opens, the install succeeded.

---

## 5. Your First Session

1. Open Neovim.
2. Run `:NeoQuest` — the dashboard opens.
3. Press `r` to start the first mission (or `:NeoQuest start`).
4. Read the mission brief on the left side of the screen.
5. Make the edits in the working buffer on the right.
6. The game detects when you have reached the goal and shows the success screen automatically.
7. Wait ~3.5 seconds — the next mission loads automatically.

That is the entire loop. There are no menus to navigate during play.

---

## 6. The Game Loop

```
:NeoQuest
    │
    ▼
Dashboard (chapter progress, XP, badges)
    │
    r / :NeoQuest start
    │
    ▼
Mission Brief appears (left panel)
Working buffer opens (right panel)
HUD appears (top-right corner)
    │
    ▼
Player edits the working buffer using real Neovim
    │
    ▼
Validator watches via autocommands (every keystroke, cursor move, save)
    │
    ├── Goal reached? ──► Success screen (3.5 s) ──► Next mission (auto)
    │
    └── Not yet? ──────► Keep editing (no penalty)
                              │
                              └── Hint needed? ──► <leader>? (−10 XP)
```

### Key points

- You are never "timed out" of a mission. Take as long as you need.
- Failing to beat par costs you no XP — you still earn the base amount for completion.
- You can retry any completed mission; the game will offer it again after you finish all unlocked missions, or you can jump to it with `:NeoQuest chapter {n}`.

---

## 7. The HUD

The HUD (Heads-Up Display) is a small floating window in the top-right corner of your screen. It is visible during active missions and shows:

```
╭────────────────────────────────╮
│ NeoQuest  ★★★☆☆ Journeyman    │
│ Ch03 · Mission 4  [DAILY]     │
│ XP ▓▓▓▓▓░░░░░  52%  4,820    │
│ Hints: ●●●  Par: 8 keys       │
│ COMBO ×3  🔥                  │
╰────────────────────────────────╯
```

| Field | Meaning |
|---|---|
| Level display | Your current level and star rating |
| Ch## · Mission N | Which chapter and mission you are on |
| `[DAILY]` | This mission is today's daily challenge (bonus XP available) |
| XP bar | Progress toward next level |
| `Hints: ●●●` | Filled dots = hints remaining (3 total). Using one costs −10 XP. |
| `Par: N keys` | The target keystroke count for this mission |
| `COMBO ×N 🔥` | Active combo counter (only visible when combo ≥ 2) |

The HUD refreshes live — the combo counter updates as you type.

---

## 8. The Mission Brief

The mission brief is a read-only floating panel that appears alongside the working buffer. It contains:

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

The **Scenario** gives context — why this edit matters in a real codebase.
The **Goal** is the exact condition the validator checks.
The **Constraint** (when present) adds an extra challenge — usually a keystroke limit.
The **Hint** section reveals progressively more specific guidance when you ask for it.

---

## 9. Completing a Mission

The validator watches your buffer using Neovim autocommands. It checks after every:
- Keystroke (TextChanged)
- Cursor move (CursorMoved)
- File save (BufWritePost)
- Ex command (CmdlineLeave)

When the goal condition is met, the success screen appears automatically:

```
╭──────────────────────────────╮
│                              │
│   ✓  MISSION COMPLETE        │
│                              │
│   Keystrokes used:  6        │
│   Par:              8        │
│   Speed bonus!    +20        │
│   Combo bonus!    +30        │
│   Daily bonus!    +50        │
│                              │
│   XP gained:      +200       │
│   Total XP:      4,820       │
│                              │
│   New skill unlocked:        │
│   「 . repeat last action 」  │
│                              │
╰──────────────────────────────╯
```

After ~3.5 seconds (or sooner if a level-up occurs), the next mission loads automatically.

---

## 10. XP and Leveling

### XP sources

| Action | XP |
|---|---|
| Complete mission (no hints) | 100 |
| Complete mission (1 hint used) | 80 |
| Complete mission (2 hints used) | 60 |
| Complete mission (3 hints used) | 40 |
| Beat par (keystrokes ≤ par) | +20 bonus |
| First attempt completion | +10 bonus |
| Active combo on completion (×N) | +10 × combo count |
| Daily challenge | +50 bonus |
| Streak milestone badge XP | varies (see Badges) |

XP never goes backward. A poor run still earns the base amount.

### Levels

| Level | Title | XP Required |
|---|---|---|
| 1 | Novice | 0 |
| 2 | Apprentice | 500 |
| 3 | Journeyman | 1,500 |
| 4 | Craftsman | 4,000 |
| 5 | Expert | 10,000 |
| 6 | Vimmaster | 25,000 |
| 7 | Legend | 60,000 |

When you level up, a centered overlay appears:

```
╭─────────────────────────────────╮
│                                 │
│   ★  LEVEL UP!                  │
│                                 │
│   Apprentice  →  Journeyman     │
│                                 │
│   New chapter unlocked: Ch04    │
│                                 │
╰─────────────────────────────────╯
```

---

## 11. The Streak System

A streak increments when you complete at least one mission per calendar day.

### Viewing your streak

The streak counter is always visible in the HUD during missions and on the dashboard.

### Streak milestones

Reaching a milestone earns a badge **and** an XP bonus:

| Days | Badge | XP Bonus |
|---|---|---|
| 3 | Consistent | +30 |
| 7 | Week Warrior | +100 |
| 14 | Fortnight | +250 |
| 30 | Monthly | +500 |
| 100 | Centurion | +2,000 |

### Streak freeze

Every 7 consecutive days you earn one **streak freeze**. If you miss a day, the freeze is consumed automatically, preserving your streak. The freeze is shown in the HUD as a snowflake.

### Streak break screen

If you miss a day without a freeze available, the next time you start a mission NeoQuest shows a streak-break notification:

```
╭──────────────────────────────────╮
│  Streak broken                   │
│                                  │
│  You had a 12-day streak.        │
│  Missed: yesterday               │
│                                  │
│  Longest streak: 12 days         │
│  Start a new one today!          │
╰──────────────────────────────────╯
```

---

## 12. Badges

Badges are permanent unlocks displayed on the dashboard and stats screen.

### Skill badges (one per chapter)

Earned by completing all missions in a chapter.

| Badge | Icon | Earned by |
|---|---|---|
| Survivor | ⚑ | Complete Chapter 01 |
| Mover | → | Complete Chapter 02 |
| Editor | ✎ | Complete Chapter 03 |
| Surgeon | ✂ | Complete Chapter 04 |
| Hunter | ⌖ | Complete Chapter 05 |
| Archivist | ❑ | Complete Chapter 06 |
| Automator | ⟳ | Complete Chapter 07 |
| Architect | ▦ | Complete Chapter 08 |
| Plugged In | ⚡ | Complete Chapter 09 |
| Diagnostician | ⊕ | Complete Chapter 10 |
| Committer | ⎇ | Complete Chapter 11 |
| Vimmaster | ★ | Complete Chapter 12 |

### Performance badges

| Badge | Icon | Condition |
|---|---|---|
| First Blood | ✓ | Complete your first mission |
| Speed Demon | ⚡ | Beat par on 10 missions |
| Perfectionist | ◈ | Complete 5 missions at 100% efficiency |
| No Hints | ◉ | Complete an entire chapter without using any hints |
| The Repeater | ⟳ | Beat par using the `.` operator on 3 missions |
| Macro God | ⊞ | Complete a macro mission in under 5 keystrokes |

### Streak badges

Earned at streak milestones — see [The Streak System](#11-the-streak-system).

---

## 13. The Combo System

The combo system rewards chaining "advanced" Neovim techniques back-to-back.

### What builds a combo

Using any of these in sequence (without a reset trigger in between):

| Key(s) | Technique |
|---|---|
| `.` | Repeat last change |
| `*` / `#` | Search word under cursor |
| `%` | Jump to matching bracket |
| `ci"` `ca{` `daw` etc. | Text object operations |
| `@a` `@@` | Macro replay |
| `f<x>` `t<x>` | Character search |
| `]c` `[c` | Hunk navigation |
| `]d` `[d` | Diagnostic navigation |
| `gd` `gr` `K` | LSP operations |

### What resets a combo

- Pressing `i`, `a`, `o`, `O`, `I`, `A` from normal mode (entering insert)
- Pressing `<Esc>` from normal mode
- Using any arrow key
- Pressing `u` (undo)

### Combo rewards

- **HUD display:** `COMBO ×N 🔥` appears when combo ≥ 2
- **XP bonus:** +10 × combo count when the mission is completed while combo is active
  - Combo ×3 = +30 XP bonus
  - Combo ×7 = +70 XP bonus

Combos are in-memory only and reset at the start of each mission.

---

## 14. The Daily Challenge

Every calendar day, one mission is designated as the **Daily Challenge**. It is the same mission for all players at a similar chapter level. Completing it earns +50 XP bonus.

### How to know if a mission is the daily

- The HUD shows `[DAILY]` next to the mission name
- The daily challenge cannot be the same mission two days in a row

### Rules

- The bonus only applies once per day (even if you replay the mission)
- If you already completed the daily mission earlier in the day, the `[DAILY]` tag is not shown when you encounter it again

---

## 15. Hints

Each mission has three progressive hints. They are hidden by default.

### Requesting a hint

- Press `<leader>?` in the working buffer
- Or run `:NeoQuest hint`

Each hint revealed costs **−10 XP** from your mission reward.

### Hint levels

| Level | Label | Content |
|---|---|---|
| 1 | Nudge | A conceptual direction without revealing the answer |
| 2 | Clue | The relevant operator or motion to use |
| 3 | Solution | The exact keystroke sequence |

**Example** (Mission 3.5 — The Repeater):
- Nudge: "Think about repeating your last action."
- Clue: "The `.` key repeats the last change."
- Solution: "Make the edit once, then use `.` on each remaining line."

### Strategy

Try to solve missions with 0 hints. The `No Hints` badge requires completing an **entire chapter** without using any hints.

---

## 16. All Chapters Explained

### Chapter 01 — Survival Mode
**Theme:** You just SSH'd into a production server. Vim is the only editor available. Survive.

You learn the absolute minimum to not be stuck in Vim: how to quit, how to insert text, how to save, how to move, how to fix a single character. These are the skills every Vim user needs before anything else.

**New skills:** `:q!` `:wq` `i` `<Esc>` `h j k l` `r`

---

### Chapter 02 — Motion Mastery
**Theme:** A codebase review — move fast without touching the mouse.

You learn to navigate efficiently: jumping by word, going to specific lines, matching brackets, searching for characters on a line, and moving between paragraphs. By the end, you never use `h j k l` for anything more than small adjustments.

**New skills:** `w b e` `gg G` `0 $` `f F t T` `{ }` `%`

---

### Chapter 03 — Editing Fundamentals
**Theme:** Refactor a small config file under time pressure.

Deleting lines, yanking and pasting, opening new lines, undoing and redoing, and the most important single key in all of Vim: `.` (repeat last change). Once you truly internalize `.`, your editing speed doubles.

**New skills:** `x dd yy p P o O a A u <C-r> .`

---

### Chapter 04 — Text Objects
**Theme:** Edit a JSON API response — change values without retyping structure.

Text objects are one of Vim's most powerful ideas. Instead of navigating to the start of a word and deleting forward, you say "change inside quotes" (`ci"`) and Vim does exactly that, no matter where your cursor is within the quotes. This chapter makes text objects feel natural.

**New skills:** `ci" ca"` `di{ da{` `ciw daw` `cit dat`

---

### Chapter 05 — Search & Replace
**Theme:** You inherited a legacy codebase. Rename everything.

Forward and backward search, jumping between matches, searching the word under your cursor, global substitution, interactive substitution, and deleting all lines matching a pattern. After this chapter, you never manually hunt for text.

**New skills:** `/ ? n N *` `:%s/old/new/g` `:%s/foo/bar/gc` `:g/^$/d`

---

### Chapter 06 — Registers
**Theme:** Multi-clipboard like a professional. Copy 3 things simultaneously.

Vim has 26 named registers (`"a` through `"z`) plus the system clipboard (`"+`), the yank register (`"0`), and more. You learn to copy multiple pieces of text independently and paste them in any order — a skill that makes complex refactors trivial.

**New skills:** `"ayy "ap` `"+y "+p` `"0p` `:reg`

---

### Chapter 07 — Macros
**Theme:** 50 repetitive edits in a CSV. Do it in under 5 keystrokes.

Macros record your keystrokes and replay them. The key insight is that a well-written macro is idempotent and position-independent: it does the right thing regardless of which line you are on. You learn to record, replay, count-replay, and append to a macro.

**New skills:** `qa ... q` `@a @@` `5@a` `qA` (append to macro)

---

### Chapter 08 — Windows, Buffers & Tabs
**Theme:** Juggling 4 files at once during a debugging session.

Real work involves multiple files. You learn to split the screen, navigate between splits, switch between open buffers, use tabs, and copy text from one file to another — all without the mouse and without breaking your flow.

**New skills:** `:vsp :sp` `<C-w>hjkl` `:bn :bp :bd :ls` `:tabnew gt gT`

---

### Chapter 09 — Your Plugins (Dynamic)
**Theme:** The game scans your `~/.config/nvim/` and generates missions for the plugins you have.

This chapter is personalized. If you have Telescope, you get missions that require `<leader>ff` and `<leader>fg`. If you have harpoon, you mark files and jump between them. If you have no plugins, native-equivalent missions are substituted.

**Skills:** Whatever your plugins provide — the game tells you the exact keys.

---

### Chapter 10 — LSP Workflows
**Theme:** Navigate and refactor a real codebase using the Language Server Protocol.

The game detects your configured LSP server and uses the appropriate language (Lua, TypeScript, Python, or Go). You learn to jump to definitions, find all references, read hover docs, rename a symbol across the entire project, apply code actions, and navigate between diagnostic errors.

**New skills:** `gd gr K <leader>rn <leader>ca [d ]d`

---

### Chapter 11 — Git Integration
**Theme:** A full feature branch workflow without leaving Neovim.

The game detects whether you have fugitive, gitsigns, or lazygit and adapts its keymaps accordingly. You stage individual hunks (not whole files), view diffs against previous commits, navigate between changed sections, write commit messages, and blame specific lines.

**New skills:** `<leader>hs` `]c [c` `:Git diff HEAD~1` `:Git commit` `:Git blame`

---

### Chapter 12 — Master Missions
**Theme:** Real-world compound scenarios that require the full skill tree.

No new skills. Five challenging missions that combine everything you have learned:

| Mission | Skills Required |
|---|---|
| 12.1 The Refactor | `:%s` + `da{` + `ci"` in sequence |
| 12.2 The Commit | Hunk navigation + selective staging + `:Git commit` |
| 12.3 The Macro+Grep | Macro bulk transform + `:%s` verification |
| 12.4 The Navigation | `:vsp` + `gd` + `<leader>rn` |
| 12.5 The Speed Run | All skills, under 30 keystrokes (par: 28) |

---

## 17. The Stats Screen

Open with `:NeoQuest stats`. Navigate tabs with `1`–`4` or `Tab`/`Shift-Tab`. Close with `q`.

### Tab 1 — Overview

A summary of your entire progress: missions completed, total keystrokes logged, average efficiency, streak, XP, level, and badge count.

### Tab 2 — Mission Breakdown

A scrollable table of every mission in the game. For each mission: best keystroke count vs par, best efficiency percentage, number of hints used on your best run, and completion status.

Use this to find missions where you can still improve — look for low efficiency scores or missions where you used hints.

### Tab 3 — Keyboard Heatmap

An ASCII QWERTY keyboard where each key is shaded by how frequently you have used it across all missions:

```
  [ ]q  [ ]w  [▓]e  [▒]r  [░]t ...
```

- `[ ]` — never used (or very rare)
- `[░]` — low frequency
- `[▒]` — medium frequency
- `[▓]` — high frequency
- `[█]` — your most-used keys

If `h j k l` are your hottest keys, that is a sign you are over-relying on character navigation. Efficient Vim players have hot keys spread across `w b e f t * . ci da`.

### Tab 4 — Personal Records

Your fastest mission by keystrokes, fastest by time, best efficiency, longest streak, longest session (by mission count), and most keystrokes in one session.

---

## 18. AI Features

NeoQuest has two AI-powered features that require `curl` and a configured AI endpoint.

### 18.1 AI Post-Mission Coaching

After completing a mission, press `<leader>c` (or `:NeoQuest coach`) to open the coaching panel.

The AI analyses your actual keystrokes and anti-patterns and gives you specific, actionable feedback:

```
╭────────────────────────────────────────────────────────────╮
│  AI COACH                                                   │
│                                                             │
│  Good use of :%s for the rename. However, you pressed       │
│  Escape 3 extra times — in normal mode, Escape is a no-op  │
│  and costs keystrokes.                                      │
│                                                             │
│  Optimal route: :%s/fetch_data/fetch_records/g<CR>          │
│  then /v1<CR>ci"v2<Esc> saves 8 keystrokes vs your path.   │
│                                                             │
│  [any key to close]                                         │
╰────────────────────────────────────────────────────────────╯
```

Close the panel with any key.

**Configuring the AI backend:**

```lua
require("neoquest").setup({
  ai = {
    endpoint = "http://localhost:11434/api/generate",  -- Ollama (default)
    model    = "llama3",                               -- default
    api_key  = nil,                                    -- nil = no Authorization header
    timeout  = 10,                                     -- seconds
  }
})
```

For OpenAI-compatible APIs:
```lua
require("neoquest").setup({
  ai = {
    endpoint = "https://api.openai.com/v1/chat/completions",
    model    = "gpt-4o-mini",
    api_key  = os.getenv("OPENAI_API_KEY"),
    timeout  = 15,
  }
})
```

**Installing Ollama (local, free, private):**
1. Install from [ollama.ai](https://ollama.ai)
2. Run `ollama pull llama3`
3. Start the server: `ollama serve`
4. NeoQuest will connect automatically (no config needed — Ollama is the default)

### 18.2 AI Mission Generator

Create your own missions in plain English with `:NeoQuest create`.

**Example:**
```
:NeoQuest create
Describe your mission: A Python file with a class that needs to be renamed and a deprecated method that should be deleted
```

NeoQuest sends your description to the AI, which generates:
- A realistic initial buffer with Python code
- A goal buffer showing the desired result
- Three progressive hints
- An estimated par keystroke count
- The primary skill being practiced

A preview panel opens:

```
╭──────────────────────────────────────────────────────────────╮
│  GENERATED MISSION PREVIEW                                   │
│                                                              │
│  Title:    Rename and Clean                                  │
│  Filetype: python                                            │
│  Par:      18 keystrokes                                     │
│                                                              │
│  SCENARIO                                                    │
│    The UserManager class is being renamed to AccountService. │
│    A deprecated sync_legacy() method must also be removed.   │
│                                                              │
│  GOAL                                                        │
│    Class renamed and deprecated method deleted.              │
│                                                              │
│  SKILL: :%s + da{                                            │
│                                                              │
│──────────────────────────────────────────────────────────────│
│  [y] Save and play · [n] Discard                             │
╰──────────────────────────────────────────────────────────────╯
```

Press `y` to save and play, or `n` to discard.

Saved missions appear as a virtual "Chapter 13 — Custom Missions" and are served after Chapter 12 is complete. They are stored in `~/.local/share/nvim/neoquest/custom_missions.json`.

**Ideas for custom missions:**
- "A Go file where I need to add error handling to three functions"
- "A TypeScript interface that needs two fields renamed and one removed"
- "A YAML config file where all indentation uses 2 spaces and needs to be changed to 4"
- "A JavaScript file with three console.log statements that need to be deleted"

---

## 19. All Commands

| Command | Description |
|---|---|
| `:NeoQuest` | Open the dashboard (or resume if a mission is active) |
| `:NeoQuest start` | Resume the current mission, or start the next uncompleted one |
| `:NeoQuest chapter {n}` | Jump to Chapter N, Mission 1 (chapters 1–12) |
| `:NeoQuest hint` | Reveal the next hint level (−10 XP) |
| `:NeoQuest skip` | Skip the current mission (no XP awarded, mission stays unlocked) |
| `:NeoQuest stats` | Open the 4-tab stats screen |
| `:NeoQuest dashboard` | Open the full dashboard |
| `:NeoQuest coach` | Open AI coaching for the last completed mission |
| `:NeoQuest create` | Generate a custom mission with AI |
| `:NeoQuest scan` | Re-run the environment detector (after installing new plugins) |
| `:NeoQuest reset` | Wipe all progress and start over (prompts for confirmation) |

---

## 20. In-Mission Keymaps

These keymaps are active only while a working buffer is open.

| Key | Action |
|---|---|
| `<leader>?` | Reveal next hint (−10 XP) |
| `<leader>c` | Open AI coaching panel |
| `<leader>nq` | Skip this mission (no XP) |

All other keys work exactly as they do in your normal Neovim session. NeoQuest does not intercept or remap any standard keys during a mission.

---

## 21. Configuration

Full configuration with all defaults:

```lua
require("neoquest").setup({
  -- AI backend for coaching and mission generation
  ai = {
    endpoint = "http://localhost:11434/api/generate",
    model    = "llama3",
    api_key  = nil,
    timeout  = 10,
  },
})
```

### Minimal setup (no AI)

```lua
require("neoquest").setup()
```

All AI features are gracefully degraded: `:NeoQuest coach` and `:NeoQuest create` will show a message if no backend is reachable, but all game missions work without AI.

---

## 22. Environment Detection

When NeoQuest starts, it scans your Neovim configuration to build a **capability profile**:

- **Plugin manager** — detects lazy.nvim, packer, vim-plug, or rocks.nvim
- **Installed plugins** — queries your plugin manager for the full list
- **LSP servers** — checks `vim.lsp.get_clients()` and Mason's registry
- **Leader key** — reads your actual `<leader>` setting
- **Plugin keymaps** — probes what key you have bound to Telescope, harpoon, etc.
- **System capabilities** — checks for clipboard support, tree-sitter, git, curl

This profile is used to:
1. Personalize all hint text (shows your actual `<leader>` key, not `<leader>`)
2. Enable/disable dynamic chapters 09–11 based on what you have installed
3. Adapt Chapter 10 to use the language your LSP server supports

**Updating the profile after installing new plugins:**
```
:NeoQuest scan
```

---

## 23. Progress Storage

All progress is stored locally in:
```
~/.local/share/nvim/neoquest/progress.json
```

The file is human-readable JSON. It stores:
- Player XP, level, streak, badges
- Per-mission records (best keystrokes, time, efficiency, hints used)
- Session history (date, missions completed, keystrokes, avg efficiency)
- Global key frequency heatmap
- Anti-pattern totals
- Personal records

**No data is ever sent to a server.** NeoQuest has no telemetry, no cloud sync, and no account requirements. The AI features are opt-in and send data only to the endpoint you configure.

**Backing up your progress:**
```bash
cp ~/.local/share/nvim/neoquest/progress.json ~/neoquest-backup.json
```

**Resetting progress:**
```
:NeoQuest reset
```
This prompts for confirmation before wiping the file.

---

## 24. Tips and Strategy

### General

**Read the goal before the scenario.** The scenario is context; the goal is what the validator actually checks. Read the goal first, then the scenario for motivation.

**Don't reach for hints immediately.** Struggling with a mission is how learning happens. The frustration of not knowing how to do something efficiently is what makes the solution stick when you eventually find it. Try for at least 5 minutes before using a hint.

**Replay missions.** After completing a chapter, go back to earlier missions and try to beat your efficiency record. The first time you did Mission 3.5 you probably used 15 keystrokes. With everything you've learned by Chapter 7, you might do it in 4.

**Watch your anti-patterns.** Open `:NeoQuest stats` → Tab 1 → look at the Dashboard's "Top Mistakes" section. If "Forgot . repeat" is your top mistake, actively think about `.` on your next mission.

### For beating par

**Plan before typing.** For missions with tight par constraints (like 12.5 The Speed Run), read the goal, visualize the exact sequence, then execute. Exploratory editing is expensive.

**Use line-number jumps.** `7G` (go to line 7) is almost always faster than `jjjjjjj`. For any target more than 3 lines away, use a number jump.

**Learn when to use `f` vs `/`.** `f<char>` is for targets on the current line. `/pattern<CR>` is for targets elsewhere in the file. Mixing them up wastes keystrokes.

**Combine motions with operators.** `dw` deletes a word. `d3w` deletes 3 words. `d/function<CR>` deletes from cursor to the next occurrence of "function". The operator + motion or operator + count combinations are where Vim's composability shines.

### For the combo system

Combos reward chaining advanced techniques. The best way to build a long combo is:
1. Use `*` to find all occurrences
2. Use `n` to navigate
3. Use `.` to repeat the change at each location

This gives you at least `* . . .` → COMBO ×4 before the mission ends.

### For no-hints completions

Hints decay quickly — you will forget that you used them. But the `No Hints` badge requires a full chapter clean. Strategy: do each chapter twice. First pass: use hints freely to learn. Second pass: zero hints. Your muscle memory from the first pass makes the second pass feasible.

---

## 25. Frequently Asked Questions

**Q: Does NeoQuest change my keymaps or settings permanently?**

No. Keymaps added by NeoQuest (`<leader>?`, `<leader>c`, `<leader>nq`) are buffer-local and only exist in the working buffer while a mission is active. They are removed when the mission ends. Your global configuration is never modified.

**Q: What happens if I accidentally quit Neovim during a mission?**

The mission is not counted as completed. When you run `:NeoQuest start` next time, it will offer the same mission again. No XP is lost. (Note: for Mission 1.1, quitting *is* the goal — that one is intentional.)

**Q: Can I play missions out of order?**

Yes, but only missions in chapters you have already reached. Use `:NeoQuest chapter {n}` to jump to any chapter you have unlocked. The game does not lock you into sequential progression once chapters are unlocked.

**Q: What if I have a plugin installed but the game doesn't detect it?**

Run `:NeoQuest scan` to force a re-scan of your environment. If the plugin is still not detected, check that it is properly loaded (i.e., it appears in your plugin manager's list). Some plugins that load lazily may not be visible until their trigger event fires.

**Q: How are custom missions stored and can I share them?**

Custom missions are stored as JSON in `~/.local/share/nvim/neoquest/custom_missions.json`. You can copy this file and share it with others. To use someone else's missions, merge their entries into your own file (it is a JSON array).

**Q: Does the AI coaching work offline?**

Yes, if you are using Ollama with a locally hosted model. Run `ollama serve` and `ollama pull llama3` — no internet connection is needed after the initial model download.

**Q: Can I skip AI setup and still use all the game features?**

Yes. All 12 chapters, the combo system, the daily challenge, the streak system, badges, the stats screen, and the dashboard all work without any AI configuration. Only `:NeoQuest coach` and `:NeoQuest create` require an AI backend.

**Q: The game says "No LSP detected" for Chapter 10. What do I do?**

Chapter 10 requires at least one Language Server Protocol server to be configured in Neovim. Install one via Mason (`:MasonInstall <server-name>`) or configure one directly in nvim-lspconfig. Common choices: `lua_ls` for Lua, `pyright` for Python, `gopls` for Go, `ts_ls` for TypeScript.

**Q: What is the difference between `:NeoQuest` and `:NeoQuest start`?**

`:NeoQuest` (bare) opens the dashboard. `:NeoQuest start` immediately begins the next uncompleted mission, skipping the dashboard. Use `start` when you want to jump straight into play.

---

## 26. Troubleshooting

### "No missions available" or game does not start

Run `:NeoQuest scan` to re-detect your environment. If Chapter 09/10/11 missions are not appearing, check that the required plugins are installed and loaded.

### Dashboard shows wrong chapter progress

Progress is cached in memory. Run `:NeoQuest reset` if your `progress.json` is corrupt (NeoQuest will warn you with a notification on startup if the file is corrupt).

### HUD is in the wrong position or too large

The HUD anchors to the top-right corner of the editor. If it overlaps with another window, resize the editor or close other floating windows.

### Stats screen is empty

The stats screen reads directly from `progress.json`. If you have just started, there will be little data. Play a few missions and return.

### AI coaching returns "backend unreachable"

1. Check that `curl` is in your PATH: `:!curl --version`
2. Check that your AI endpoint is running: `:!curl -s http://localhost:11434`
3. Verify your endpoint URL in setup: `:lua print(require("neoquest").config.ai.endpoint)`

### Session summary does not appear on exit

The session summary uses a `VimLeavePre` autocmd registered in `setup()`. Make sure you called `require("neoquest").setup()` in your config. Check with `:autocmd VimLeavePre` to see if `NeoQuestSessionSummary` is listed.

### Custom missions are not appearing after `:NeoQuest create`

Check that the file was saved: `:!cat ~/.local/share/nvim/neoquest/custom_missions.json`

If the file exists but missions don't show, run `:NeoQuest start` — custom missions appear as Chapter 13 and are only offered after Chapter 12 is complete (or if you have no unlocked regular missions remaining).

---

## 27. NeoQuest Arcade

NeoQuest Arcade is a beginner-friendly, battle-driven Vim trainer powered by real Neovim buffers.

### Launching Arcade

- **Standalone CLI** (after installing via `install.sh` or running `./scripts/neoquest`):
  - `neoquest` — Start Arcade (first launch drops straight into Lesson 1.1)
  - `neoquest learn` — Open the Engineering & Forge curriculum
  - `neoquest vim` — Open the 12-chapter Vim RPG campaign
  - `neoquest cheatsheet` — Print every command the game teaches (see [Cheat Sheet](#cheat-sheet))
  - `neoquest uninstall` — Remove only the `neoquest` command symlink (never deletes folders itself), then print the program folder, its size, save locations, and the exact `rm -rf` command if you want to remove the program folder
- **Inside Neovim (plugin users)**: run `:NeoQuest arcade`. Your existing windows, buffers, options, and writable registers are restored when you exit (note: Neovim's read-only last-insert register `.` cannot be restored via `setreg` and reflects edits made during play).

### Chapter 1 Lessons & Boss

| ID | Lesson | Keys |
| --- | --- | --- |
| `1.1` | First Steps | `j` `k` (reps 1–3 only need `j`; rep 1 has par 1) |
| `1.2` | Side Step | `h` `l` |
| `1.3` | Switch Modes | `i` `<Esc>` |
| `1.4` | Word Hopper | `w` `b` |
| `1.5` | Word Edges | `e` `W` `B` `E` |
| `boss1` | **Null Wyrm** | 3-phase boss weak to `h j k l`, then `w b e`, then `i <Esc>` |

Clearing each lesson once unlocks the next; clearing all five unlocks the Null Wyrm boss. Beating a boss unlocks the next chapter.

### Chapter Map

Press `c` on the Dashboard to see every chapter in the game, with the lessons you have cleared, whether you have beaten the boss, and your best time. A chapter's best time adds up the best times of its lessons, so it appears once you have cleared them all.

- `j` / `k` — Choose a chapter
- `Enter` — Open its lessons. Each cleared lesson shows its best time, and `★` (`*` in `ascii` mode) marks one you have finished at least once without help. Weak Spot drills and rounds saved before the game counted help do not earn the mark.
- `u` — Unlock every chapter, if you already know Vim. The game asks once, and you cannot undo it. All lessons and bosses open, but you get no XP, clears or wins, and **Continue** still suggests the first lesson you have not cleared.
- `c` or `Esc` — Go back: from the lessons to the map, then to the Dashboard. `Q` quits from anywhere.

### Cheat Sheet

`neoquest cheatsheet` prints each chapter, its lessons, their commands and what they do. It is plain text, at most 80 columns wide, so you can save or print it:

```sh
neoquest cheatsheet > vim.txt
```

### Combat Rules

- Every rep is a real scratch Neovim buffer with a highlighted target (and a side-by-side/inline wanted result for text-edit reps).
- Solving a rep deals **10 damage**, or **15 (CRIT)** when solved within `par` keystrokes.
- Combo streaks add **+5** damage starting at 3 consecutive solves and **+10** starting at 6.
- Lesson rounds have 10 reps, no countdown clock, and 30 HP enemies (overkill does not carry over). Going past `2 * par + 6` keys costs 1 shield and retries the rep; if shields reach 0 in a lesson, they refill with a tip — beginners can never fail a lesson.
- In the **Null Wyrm** boss fight (200 HP, phases at 130 and 65 HP), boss charge ticks on your keystrokes: `par + 8` unsolved keys cost 1 shield. Changing phase heals 1 shield (up to 3). Losing costs 0 XP and can be retried immediately with `r` or `Enter`.
- Arrow keys and mouse are disabled inside the arena and gently remind you of the corresponding Vim key without penalty. Press `?` anytime to see the full solution without penalty.
- Leave anytime with `Q`, `:q`, `:q!`, `:wq`, `ZZ`, or `<C-c>` (mid-round exits save nothing).

### Dashboard Controls & Graphics Modes

- `j` / `k` — Move between Continue, Weak Spot, and the chapter map
- `Enter` — Start the highlighted item (defaults to **Continue**)
- `h` / `l` — Switch which lesson's rings and last-20 history charts are displayed
- `c` — Open the [chapter map](#chapter-map)
- `g` — Cycle graphics mode (`auto`, `full`, `256`, `ascii`) and save preference
- `m` — Toggle animations on/off (`NO_COLOR` disables colour automatically)
- `q` — Quit Dashboard

### Save Isolation

Arcade stores progress in an append-only journal at `stdpath('data')/neoquest_arcade.jsonl` (lock-free single `O_APPEND` write + `fsync`), reading legacy `neoquest_arcade.json` read-only if present so older copies never conflict. Corrupt legacy files or unreadable journal lines are never overwritten; the Dashboard warns you and stays playable. Unsaved queued events stay visible in the Dashboard marked as not saved and require a second confirmation before discarding on quit. Existing `progress.json` and `neoquest_learn.json` saves are never touched.
