# Feature 08 — Enhancements & AI Integration

## Overview

This document covers all planned enhancements to NeoQuest beyond the initial 7-phase build.
Features are ordered by implementation priority: highest player impact first, AI features last.

---

## Priority 1 — Stats Screen (4-Tab)

### What
A full-screen stats panel opened via `:NeoQuest stats`. Four tabs, navigated with `1`–`4` or `Tab`.

### Tabs

**Tab 1: Overview**
```
╭─────────────────────────────────────────────────────╮
│  NEOQUEST STATS                    [1] [2] [3] [4]  │
├─────────────────────────────────────────────────────┤
│  Total missions completed:  34 / 50                 │
│  Total keystrokes logged:   12,430                  │
│  Average efficiency:        72%                     │
│  Current streak:            5 days  🔥              │
│  Longest streak:            12 days                 │
│  Total XP earned:           4,200                   │
│  Level:                     Craftsman               │
│  Badges earned:             7 / 24                  │
╰─────────────────────────────────────────────────────╯
```

**Tab 2: Mission Breakdown**

Scrollable table. Columns: Mission ID · Title · Best Keys · Par · Efficiency · Hints Used · Status.
Sorted by chapter order. Incomplete missions shown as `—`.

**Tab 3: Keyboard Heatmap**

ASCII QWERTY layout. Each key colored by frequency:
- Never used: dim gray
- Low use: white
- Medium: yellow
- High: orange
- Top 3 keys: red + bold

```
  q  w  e  r  t  y  u  i  o  p
  a  s  d  f  g  h  j  k  l  ;
  z  x  c  v  b  n  m
```

**Tab 4: Personal Records**

```
  Fastest mission (keys):    4  ·  Mission 2.2  ·  2024-03-01
  Fastest mission (time):    3.2s  ·  Mission 1.4  ·  2024-03-02
  Best efficiency:           100%  ·  Mission 3.1  ·  2024-03-03
  Longest session:           18 missions  ·  2024-02-28
  Most keys in one session:  847  ·  2024-02-28
  Best daily efficiency:     94%  ·  2024-03-01
```

### Implementation
- File: `lua/neoquest/ui.lua` — `M.stats()` (currently stub)
- Tests: `tests/neoquest/stats_spec.lua`
- Data source: `progress.json` read via `progress.load()`

---

## Priority 2 — Fix `:NeoQuest chapter {n}`

### What
`:NeoQuest chapter 5` should jump to Chapter 5, Mission 1 (if unlocked).

### Current bug
`init.lua` COMMANDS dispatch only checks `args:match("^(%S*)")` — gets `"chapter"` but discards `"5"`.

### Fix
Parse the full args string: `"chapter"` + optional number. Route to `engine.load_chapter(n)`.

### Guard
If chapter is locked (previous chapter not complete), show: `"Chapter N is locked. Complete Chapter N-1 first."`

### Implementation
- File: `lua/neoquest/init.lua`
- Tests: `tests/neoquest/init_spec.lua`

---

## Priority 3 — Combo System

### What
During a mission, detect sequences of "advanced" technique keystrokes back-to-back. Show a live
combo counter in the HUD. Award XP bonus if the mission is completed while combo is active.

### Combo-building keystrokes
`ci"` `ca"` `di{` `da{` `ciw` `daw` `.` `@a` `@@` `*` `#` `%` `f<x>` `t<x>` `F<x>` `T<x>`
`]c` `[c` `]d` `[d` `gd` `gr` `K` any `"<reg>` register operation.

### Combo reset triggers
- Entering insert mode via `i` `a` `o` `O` (not from a text-object operator)
- Pressing `<Esc>` from normal mode
- Using arrow keys
- `u` (undo)

### XP bonus
`+10 XP × combo_multiplier` if the mission is completed while combo ≥ 2 is active.

### HUD display
```
│ COMBO ×4  🔥                │
```
Shown below the par line. Hidden when combo = 0.

### Implementation
- New file: `lua/neoquest/combo.lua`
- `combo.on_key(key, mode)` → updates internal state
- `combo.count()` → current combo value
- `combo.reset()` → called by engine on mission start
- Integrated into `tracker.on_key_cb` and HUD update loop
- Tests: `tests/neoquest/combo_spec.lua`

---

## Priority 4 — Daily Challenge

### What
One mission per calendar day, same for all players at the same chapter level. Marked `[DAILY]`
in the HUD and dashboard. Completing awards +50 XP.

### Algorithm
```lua
local date_str = os.date("%Y-%m-%d")
local seed = 0
for b in date_str:gmatch(".") do seed = seed + b:byte() end
-- pick from all missions up to player's furthest completed chapter
local pool = get_mission_pool(state)
local index = (seed % #pool) + 1
return pool[index]
```

### UI changes
- HUD: shows `[DAILY]` tag when current mission is the daily
- Dashboard: daily challenge row in week stats section
- On completion: `+50 XP DAILY BONUS` shown in success overlay

### Implementation
- New file: `lua/neoquest/daily.lua`
- `daily.get_mission(state)` → mission table for today
- `daily.is_daily(state, mission_id)` → bool
- `daily.mark_complete(state)` → records in `state.player.daily_completed[date]`
- Tests: `tests/neoquest/daily_spec.lua`

---

## Priority 5 — Session Summary + Streak-Break Screen

### Session Summary
On Neovim exit (VimLeavePre), if a session was active, display:
```
NeoQuest · 4 missions · 312 keys · 74% efficiency · +380 XP
Come back tomorrow to keep your 5-day streak!
```
Shown via `vim.notify` (non-blocking, doesn't prevent exit).

### Streak-Break Screen
When the player opens NeoQuest after missing a calendar day:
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
Auto-dismisses after 5 s or on keypress.

### Implementation
- Session summary: `VimLeavePre` autocmd in `lua/neoquest/init.lua` `setup()`
- Streak-break: `progress.update_streak()` already detects breaks — add return value
  `{ broke = true, was = N }` and show the overlay from `engine.start()`
- Tests: `tests/neoquest/session_spec.lua`

---

## Priority 6 — AI Post-Mission Coaching

### What
After completing a mission, `<leader>c` (or `:NeoQuest coach`) opens a floating panel with
AI-generated coaching based on the player's actual keystrokes and anti-patterns.

### Prompt template
```
You are a Neovim expert coach. The player just completed mission "{title}".
Goal: {goal_description}
Their keystrokes: {key_sequence_summary}
Anti-patterns detected: {anti_patterns}
Par keystrokes: {par}  Actual: {used}  Efficiency: {efficiency}%

Give 2–3 sentences of coaching. Be specific and concise.
Mention one concrete alternative keystroke sequence they could have used.
Do not use markdown. Plain text only.
```

### AI Backend (configurable)
Three modes, checked in order:
1. **Local** — `curl` to `localhost:11434/api/generate` (Ollama)
2. **Remote** — `curl` to user-configured `config.ai_endpoint` with `config.ai_key`
3. **Disabled** — show static "No AI backend configured" message

### Configuration
```lua
require("neoquest").setup({
  ai = {
    endpoint = "http://localhost:11434/api/generate",  -- default: Ollama
    model    = "llama3",                               -- default
    api_key  = nil,                                    -- nil = no auth header
    timeout  = 10,                                     -- seconds
  }
})
```

### UI
Floating panel, 60 wide, below the success overlay. Auto-closes on any key.
```
╭───────────────────────────────────────────────────────────╮
│  AI COACH                                                  │
│                                                            │
│  Good use of :%s for the rename. However, you pressed      │
│  Escape 3 extra times after inserting text — in normal     │
│  mode, Escape is a no-op and wastes a keystroke.           │
│                                                            │
│  Optimal route: :%s/fetch_data/fetch_records/g<CR>         │
│  then /v1<CR>ci"v2<Esc> saves 8 keystrokes vs your path.  │
│                                                            │
│  [any key to close]                                        │
╰───────────────────────────────────────────────────────────╯
```

### Implementation
- New file: `lua/neoquest/ai.lua`
  - `ai.coach(mission, result, callback)` → async curl, calls callback(text)
  - `ai.available()` → bool (checks if endpoint reachable)
  - `ai._build_prompt(mission, result)` → string
  - `ai._parse_response(body)` → string
- New function: `ui.show_coach(text)`
- New command: `:NeoQuest coach`
- Tests: `tests/neoquest/ai_spec.lua` (mock HTTP via `vim.fn.system` stub)

---

## Priority 7 — AI Mission Generator

### What
`:NeoQuest create` opens a prompt: *"Describe a mission in plain English."*
The player types e.g.: *"A mission where I rename a Python class and delete a deprecated method."*
Claude/Ollama generates a complete mission table including `initial_buffer`, `validate` logic
description, hints, and `par_keystrokes`.

### Output
The generated mission is:
1. Shown in a preview float for approval
2. Saved to `~/.local/share/nvim/neoquest/custom_missions.json` on `<CR>`
3. Immediately playable via `:NeoQuest start` (injected as next mission)

### Prompt template
```
You are generating a Neovim learning mission.
Player description: "{description}"

Return a JSON object with these exact keys:
  title         — short mission title (string)
  scenario      — 2–3 sentence setup paragraph (string)
  goal_description — one sentence goal (string)
  filetype      — "lua"|"python"|"go"|"typescript"|"javascript"|"text"
  initial_buffer — the starting file content (string, use \n for newlines)
  goal_buffer   — the target file content after edits (string, use \n for newlines)
  par_keystrokes — estimated optimal keystroke count (integer)
  hints         — array of 3 strings, progressive hints
  new_skill     — one skill being practiced (string)

Return only the JSON object. No markdown, no explanation.
```

### Validation of generated missions
Before saving, the generator:
- Checks JSON is parseable
- Checks `initial_buffer` and `goal_buffer` are non-empty
- Checks `par_keystrokes` is a reasonable integer (1–200)
- Runs a dry-run `normalize()` diff to confirm the buffers are actually different

### Implementation
- New file: `lua/neoquest/ai_mission.lua`
  - `ai_mission.generate(description, callback)` → async, calls callback(mission_table)
  - `ai_mission.validate(mission)` → list of error strings (empty = ok)
  - `ai_mission.save(mission)` → appends to custom_missions.json
  - `ai_mission.load_custom()` → returns array of custom missions
- New command: `:NeoQuest create`
- Tests: `tests/neoquest/ai_mission_spec.lua`

---

## Test Infrastructure

All features are implemented TDD-style:
1. Write failing tests in `tests/neoquest/<module>_spec.lua`
2. Implement until tests pass
3. No feature ships without tests

### Framework
[plenary.nvim](https://github.com/nvim-lua/plenary.nvim) — `plenary.busted` runner.

### Running tests
```bash
make test                    # run all tests
make test FILE=badges        # run one spec file
```

### Test helpers
`tests/helpers.lua` provides:
- `stub_vim_api()` — replaces `vim.api.*` with in-memory stubs
- `make_state()` — returns a fresh DEFAULT_STATE for each test
- `make_attempt(overrides)` — returns a minimal tracker result table
- `assert_buf_has(lines, pattern)` — asserts pattern in lines

---

## File Map (new files only)

```
lua/neoquest/
├── combo.lua          ← Priority 3
├── daily.lua          ← Priority 4
├── ai.lua             ← Priority 6
└── ai_mission.lua     ← Priority 7

tests/
├── minimal_init.lua   ← test bootstrap
├── helpers.lua        ← shared test utilities
└── neoquest/
    ├── badges_spec.lua
    ├── progress_spec.lua
    ├── stats_spec.lua
    ├── combo_spec.lua
    ├── daily_spec.lua
    ├── session_spec.lua
    ├── ai_spec.lua
    └── ai_mission_spec.lua

Makefile               ← test runner target
```
