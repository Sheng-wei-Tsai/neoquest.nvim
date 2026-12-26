# Feature 02 — Keystroke Tracker & Efficiency Engine

## Overview

Every key the player presses during a mission is recorded. The tracker computes efficiency, detects suboptimal patterns, awards speed bonuses, and feeds all downstream features (dashboard, stats, anti-patterns, battle scoring).

This is the data backbone of the entire game.

---

## What Gets Recorded Per Keypress

```lua
{
  key       = "<C-w>",       -- raw key as nvim_feedkeys string
  mode      = "n",           -- n/i/v/c at time of press
  timestamp = 1711900234123, -- ms since epoch (vim.loop.hrtime())
  mission   = "3.5",
  sequence  = 47,            -- keypress #47 in this mission attempt
}
```

Stored in memory during the mission. Written to progress.json only on mission end (complete or abandon).

---

## Efficiency Score

```
efficiency = par_keystrokes / actual_keystrokes * 100
```

Capped at 100%. Stored per mission attempt.

Examples:
- Par 8, used 8 → 100%
- Par 8, used 12 → 66%
- Par 8, used 6 (found faster route) → 100% (capped, but speed bonus awarded)

---

## Par Keystrokes

Each mission definition sets `par_keystrokes` — the intended "clean" solution keycount. Determined during mission authoring by playing the mission using the taught skill optimally.

Par is not the theoretical minimum (which would require obscure tricks). It is the clean solution using only skills taught so far.

---

## Speed Bonus

If actual keystrokes < par, award `+20 XP` and record as "beat par". Shown in the success screen with a "Speed Bonus!" indicator.

Under-par solutions are also tracked to detect players who already know advanced techniques.

---

## Suboptimal Pattern Detection

The tracker runs heuristics after each mission attempt to classify mistakes. These feed the "Top Mistakes" panel in the dashboard.

### Pattern Library

| Pattern ID | Name | Detection Method |
|---|---|---|
| `arrow_keys` | Used arrow keys | Key sequence contains `<Up>/<Down>/<Left>/<Right>` |
| `insert_move` | Moved in insert mode | `<Left>/<Right>/<Up>/<Down>` while mode = `i` |
| `missed_dot` | Could have used `.` | Same edit repeated 2+ times consecutively without `.` |
| `missed_ci_quote` | Manual quote edit | Deleted quote content char by char instead of `ci"` |
| `missed_daw` | Manual word delete | Multiple `x` presses to delete a word instead of `dw`/`daw` |
| `escape_spam` | Unnecessary `<Esc>` | `<Esc>` pressed when already in normal mode |
| `undo_redo` | Excessive undo/redo | `u` count > 3 in a single mission |
| `dd_then_p` | Cut then paste same line | `dd` followed by `p` within 2 keys (should use `yy` to preserve) |

Detection is best-effort heuristic. False positives are possible and that's acceptable — the data is for trends, not scoring.

### Pattern Storage

```lua
-- In progress.json, per mission attempt:
anti_patterns = {
  { id = "arrow_keys", count = 3 },
  { id = "missed_dot", count = 2 },
}
```

Aggregated across all attempts to produce the dashboard "Top Mistakes" list.

---

## Keystroke Heatmap Data

Beyond per-mission data, the tracker maintains a global key frequency map:

```lua
key_frequency = {
  ["h"] = 234,
  ["j"] = 412,
  ["k"] = 198,
  ["l"] = 301,
  ["w"] = 89,
  ["dd"] = 23,
  -- etc.
}
```

This powers the Stats screen (Feature 03) heatmap view.

---

## Time Tracking

Per mission attempt:
- `started_at`: timestamp when mission buffer was focused
- `completed_at`: timestamp when validator confirmed success
- `elapsed_ms`: difference
- `keys_per_second`: `actual_keystrokes / (elapsed_ms / 1000)`

Used for:
- Speed display on success screen
- Time-based leaderboards in battle mode
- Personal speed records in stats

---

## Session Tracking

A "session" starts when `:NeoQuest start` or `:NeoQuest` is invoked and ends when Neovim exits or `:NeoQuest` is closed.

Session record:
```lua
{
  date = "2024-03-31",
  missions_attempted = 5,
  missions_completed = 4,
  total_keystrokes = 621,
  avg_efficiency = 74,
  duration_ms = 1823000,
}
```

Sessions are the unit for the "This Week" dashboard panel and the streak system.

---

## Implementation

### Hook Points

```lua
-- In engine.lua, when mission becomes active:
vim.on_key(function(key)
  tracker.record(key, vim.fn.mode())
end, tracker.namespace)

-- On mission end:
vim.on_key(nil, tracker.namespace)  -- detach
tracker.finalize(mission_id)        -- compute scores, detect patterns, save
```

`vim.on_key` captures every keypress globally. The tracker namespace lets us attach/detach cleanly per mission.

### Performance

`vim.on_key` callbacks must be fast (<1ms). The record function just appends to an in-memory array. All heavy analysis (pattern detection, scoring) happens in `tracker.finalize()` after the mission ends, not during play.

---

## Data Written to progress.json

```json
{
  "missions": {
    "3.5": {
      "attempts": [
        {
          "date": "2024-03-31",
          "keystrokes": 14,
          "par": 8,
          "efficiency": 57,
          "elapsed_ms": 23400,
          "hints_used": 1,
          "xp_earned": 80,
          "beat_par": false,
          "anti_patterns": [
            { "id": "missed_dot", "count": 2 }
          ]
        }
      ],
      "best_efficiency": 57,
      "best_keystrokes": 14,
      "completed": true
    }
  }
}
```

Multiple attempts per mission are kept so the player can see improvement over time.
