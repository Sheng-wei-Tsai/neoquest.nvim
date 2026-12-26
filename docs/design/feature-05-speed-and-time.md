# Feature 05 — Speed & Time Tracking

## Overview

Speed is a first-class metric in NeoQuest. Every mission records how long it took (wall time) and how many keystrokes were used. Both are shown in real time during play, and stored for trend analysis. Speed records create a "ghost" system where players race their own past performance.

---

## In-Mission Timer

A live timer is displayed in the HUD during every active mission.

```
╭──────────────────────────────╮
│ NeoQuest  ★ Journeyman       │
│ Ch03 · Mission 4/6           │
│ XP: 2,340  ▓▓▓▓░░░░  58%    │
│ Hints: ●●●  Par: 8 keys      │
│ ⏱  00:23   Keys: 14 / par 8 │
╰──────────────────────────────╯
```

- `⏱ 00:23`: elapsed time in MM:SS
- `Keys: 14 / par 8`: actual keystrokes vs par
- When keys exceed par, the key counter turns red

Timer starts when the mission buffer is first entered (first keypress after the brief is shown). Pauses when `:NeoQuest hint` is invoked (hint reading time is excluded).

---

## Time-Based Par

Some missions have a `par_seconds` in addition to `par_keystrokes`. These are "speed missions" where typing fast matters, not just keystroke count.

```lua
{
  id = "7.4",
  par_keystrokes = 12,
  par_seconds = 20,   -- must finish in under 20 seconds for speed bonus
}
```

Speed missions are marked with a `⚡` icon in the mission list.

If both par conditions are met, award `+20 XP` (keystrokes) + `+20 XP` (time) = `+40 XP` speed bonus.

---

## Ghost System

On retry or second attempt at a mission, the player races their previous best.

A "ghost keycount" is shown alongside the live keycount:

```
Keys: 9 / par 8  👻 best: 14
```

When the player's current keycount is lower than their best at the same stage, the counter turns green. When it's higher, it turns red.

Ghost data is pulled from `missions["3.5"].best_keystrokes` in `progress.json`.

For time-par missions, the ghost shows:
```
⏱ 00:18  👻 best: 00:23
```

---

## Speed Records Tracked

Per mission (stored in `progress.json`):

```json
{
  "best_keystrokes": 8,
  "best_time_ms": 14200,
  "best_keys_per_second": 1.2,
  "attempts": [ ... ]
}
```

Global personal records (stored in `progress.json` top-level):

```json
{
  "records": {
    "fastest_mission_keys": { "value": 4, "mission": "1.1", "date": "2024-03-28" },
    "fastest_mission_time_ms": { "value": 3200, "mission": "1.3", "date": "2024-03-29" },
    "best_keys_per_second": { "value": 2.4, "mission": "7.2", "date": "2024-03-30" }
  }
}
```

---

## WPM-Style Metric: VPM (Vim Moves Per Minute)

A Neovim-native equivalent of WPM. Counts "meaningful moves" per minute during a mission.

**Meaningful moves** = actions that advance toward the goal:
- Operator + motion combos (`d`, `c`, `y` + motion)
- Mode changes that lead to edits
- Ex commands that modify the buffer

**Not counted:**
- Navigation-only moves (`hjkl`, `w`, `b` without an operator)
- Failed searches
- `<Esc>` presses

```
VPM: 42  (this mission)
Your avg VPM: 28
Best VPM: 67 (mission 7.2)
```

VPM is a rough proxy for "how fast are you thinking in Vim". Shown in the mission success screen and stats tab.

---

## Time Trend Charts

In the Stats screen Tab 1, alongside the efficiency trend chart, show a parallel "Speed Trend":

```
VPM over last 14 days:

80 ┤                                                    ╭─
60 ┤             ╭────╮                           ╭─────╯
40 ┤    ╭──╮  ╭──╯    ╰────────────────────╮ ╭───╯
20 ┤────╯  ╰──╯                             ╰─╯
   └────────────────────────────────────────────────────
   Mar 18  19  20  21  22  23  24  25  26  27  28  29
```

Both charts use the same ASCII renderer from `ui.lua`.

---

## Slow Warning (optional, off by default)

If the player takes more than 3× par_seconds on a speed mission, show a non-intrusive nudge:

```
⏱ Running slow — remember: <hint key> for hints
```

Appears as virtual text below the HUD, auto-clears after 5 seconds. Can be disabled in config.

---

## Implementation Notes

- Timer uses `vim.loop.hrtime()` for millisecond precision
- HUD update tick: `vim.defer_fn` loop every 1000ms updates the timer display
- Timer is paused by storing `pause_start_time` and subtracting pause duration from `elapsed`
- `keys_per_second` computed as `actual_keystrokes / elapsed_seconds` at mission end
- VPM computed post-mission by replaying the keystroke log and classifying each key
- Ghost data requires no extra storage — reads from existing `best_keystrokes` field
