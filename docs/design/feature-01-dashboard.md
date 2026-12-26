# Feature 01 — Dashboard

## Overview

The Dashboard is a full-screen Neovim buffer that opens via `:NeoQuest dashboard`. It gives the player a real-time view of their learning progress, performance trends, and how they compare to their past self. It is the first screen a returning player sees after their initial session.

---

## Entry Point

```
:NeoQuest dashboard   — open dashboard
:NeoQuest            — if player has completed at least Ch01, default to dashboard
```

---

## Layout (Terminal ASCII)

```
╭──────────────────────────────────────────────────────────────────────────────────╮
│  NEOQUEST DASHBOARD                                  Journeyman ★★★☆☆  XP 4,820 │
├──────────────────────────────────────────────────────────────────────────────────┤
│                                                                                  │
│  ┌─────────────────────────────────┐  ┌────────────────────────────────────────┐ │
│  │  CHAPTER PROGRESS               │  │  THIS WEEK                             │ │
│  │                                 │  │                                        │ │
│  │  Ch01 Survival      ████████ 8/8│  │  Sessions       7                      │ │
│  │  Ch02 Motion        ██████░░ 5/6│  │  Missions done  23                     │ │
│  │  Ch03 Editing       ████░░░░ 3/6│  │  Total keys     4,821                  │ │
│  │  Ch04 Text Objects  ░░░░░░░░ 0/5│  │  Avg efficiency 73%  ▲ +8% vs last wk  │ │
│  │  Ch05 – Ch12        🔒 locked   │  │  Best speed     12 keys / mission      │ │
│  │                                 │  │  Streak         🔥 5 days              │ │
│  └─────────────────────────────────┘  └────────────────────────────────────────┘ │
│                                                                                  │
│  ┌─────────────────────────────────────────────────────────────────────────────┐ │
│  │  KEYSTROKE EFFICIENCY TREND  (last 14 days)                                 │ │
│  │                                                                             │ │
│  │  100% ┤                                                          ╭──        │ │
│  │   80% ┤              ╭───╮     ╭──╮                         ╭───╯          │ │
│  │   60% ┤    ╭──╮  ╭───╯   ╰─────╯  ╰──────────────────╮────╯              │ │
│  │   40% ┤────╯  ╰──╯                                     ╰──                │ │
│  │   20% ┤                                                                    │ │
│  │       └────────────────────────────────────────────────────────────────── │ │
│  │       Mar 18  19  20  21  22  23  24  25  26  27  28  29  30  31           │ │
│  └─────────────────────────────────────────────────────────────────────────────┘ │
│                                                                                  │
│  ┌──────────────────────────────┐  ┌──────────────────────────────────────────┐ │
│  │  TOP MISTAKES               │  │  SKILL BADGES                            │ │
│  │                             │  │                                          │ │
│  │  1. Forgot `.` repeat  ×12  │  │  [✓] Survivor    [✓] Mover   [✗] Editor │ │
│  │  2. Used arrow keys    ×8   │  │  [✗] Surgeon     [✗] Hunter  [✗] ...    │ │
│  │  3. Missed `ci"` chance ×6  │  │                                          │ │
│  │                             │  │  Nearest unlock: complete Ch03 Mission 4  │ │
│  └──────────────────────────────┘  └──────────────────────────────────────────┘ │
│                                                                                  │
│  [r] Resume   [m] Missions   [s] Stats   [b] Battle   [q] Quit                  │
╰──────────────────────────────────────────────────────────────────────────────────╯
```

---

## Sections

### 1. Header Bar
- Player rank + star rating (5 stars, fills as XP milestones hit)
- Total XP displayed at all times

### 2. Chapter Progress Panel
- One row per chapter
- Progress bar: filled blocks = completed missions / total missions
- Lock icon for unreached chapters
- Color: green = complete, yellow = in progress, gray = locked

### 3. This Week Summary
- Sessions: how many times they opened NeoQuest this week
- Missions done: total completed
- Total keys typed across all missions
- Avg efficiency: `par_keystrokes / actual_keystrokes * 100`, averaged across missions
- Arrow + delta vs previous week (red/green)
- Best speed: lowest keycount vs par in any single mission
- Streak: consecutive days with at least one mission completed (fire emoji + count)

### 4. Keystroke Efficiency Trend Chart
- Line chart rendered with ASCII box-drawing characters
- X axis: last 14 calendar days
- Y axis: efficiency % (0–100)
- Plotted per-day average efficiency
- Rendered with `ui.lua` using Neovim virtual text or extmarks

### 5. Top Mistakes Panel
- Tracks every detected "suboptimal" action pattern
- Examples of tracked mistakes:
  - Used arrow keys instead of `hjkl`
  - Typed `dw` when `daw` was more appropriate (detected by diff analysis)
  - Repeated a manual edit when `.` would have worked
  - Opened insert mode in wrong position, then moved in insert mode
- Sorted by frequency, top 5 shown, with count

### 6. Skill Badges Panel
- One badge per chapter completed at 80%+ efficiency average
- Visual grid: unlocked in bright color, locked grayed out
- Shows "nearest unlock" hint

### 7. Footer Keybindings
All interactive — pressing the key while dashboard is focused navigates:
- `r` → resume current mission
- `m` → missions list screen
- `s` → full stats screen (see Feature 02)
- `b` → battle lobby (see Feature 06)
- `q` → close dashboard

---

## Data Sources

All data read from `~/.local/share/nvim/neoquest/progress.json`.

Dashboard is read-only — it never modifies state.

---

## Implementation Notes

- Entire dashboard is a single `nofile` buffer rendered with `nvim_buf_set_lines` + `nvim_buf_add_highlight`
- Trend chart uses a pure-Lua ASCII plotter (no external deps)
- Refreshes automatically when re-focused (`BufEnter` autocommand)
- Navigation keys bound only when cursor is in dashboard buffer (buffer-local mappings)
- Responsive to window width: panels reflow at <120 cols (stack vertically instead of side by side)
