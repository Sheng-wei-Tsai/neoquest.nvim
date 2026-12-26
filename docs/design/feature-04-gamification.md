# Feature 04 — Gamification & Addiction Loop

## Overview

The game must be addictive. Every session should end with the player thinking "just one more mission." This feature defines the full reward psychology system: streaks, XP levels, badges, daily challenges, and the feedback loops that keep players coming back.

---

## XP & Leveling

### XP Sources

| Action | XP |
|---|---|
| Complete mission (no hints) | 100 |
| Complete mission (1 hint) | 80 |
| Complete mission (2 hints) | 60 |
| Complete mission (3 hints) | 40 |
| Beat par (keystrokes < par) | +20 bonus |
| First attempt completion | +10 bonus |
| Daily challenge completed | +50 bonus |
| Chapter cleared (all missions) | +200 bonus |
| Perfect chapter (all 100% efficiency) | +500 bonus |
| Streak milestone (see below) | variable |

### Level Thresholds

| Level | Title | XP Required |
|---|---|---|
| 1 | Novice | 0 |
| 2 | Apprentice | 500 |
| 3 | Journeyman | 1,500 |
| 4 | Craftsman | 4,000 |
| 5 | Expert | 10,000 |
| 6 | Vimmaster | 25,000 |
| 7 | Legend | 60,000 |

### Level-Up Screen

When XP crosses a threshold, play a level-up animation (ASCII flash, centered float):

```
╭─────────────────────────────────╮
│                                 │
│   ★  LEVEL UP!                  │
│                                 │
│   Apprentice  →  Journeyman     │
│                                 │
│   New chapter unlocked: Ch04    │
│   New badge: "Word Surgeon"     │
│                                 │
╰─────────────────────────────────╯
```

Auto-dismisses after 3 seconds or on any keypress.

---

## Streak System

A streak increments when the player completes at least one mission per calendar day.

### Streak Milestones

| Days | Reward |
|---|---|
| 3 | +30 XP + "Consistent" badge |
| 7 | +100 XP + "Week Warrior" badge |
| 14 | +250 XP + "Fortnight" badge |
| 30 | +500 XP + "Monthly" badge |
| 100 | +2000 XP + "Centurion" badge + special title |

### Streak Lost

When the player opens NeoQuest after missing a day, show a streak-break screen:

```
╭──────────────────────────────────╮
│  💔 Streak broken                │
│                                  │
│  You had a 12-day streak.        │
│  Miss: yesterday                 │
│                                  │
│  Your longest streak: 12 days    │
│  Start a new one today!          │
╰──────────────────────────────────╯
```

### Streak Freeze (1 per week)

Player earns one "streak freeze" per 7 consecutive days. Freeze is consumed automatically if a day is missed, preserving the streak. Shown in HUD as a snowflake icon.

---

## Badges

Badges are permanent unlocks. They appear in the dashboard and stats screen. Each badge has a name, icon character, and unlock condition.

### Skill Badges (one per chapter)

| Badge | Icon | Condition |
|---|---|---|
| Survivor | ⚑ | Complete Ch01 |
| Mover | → | Complete Ch02 |
| Editor | ✎ | Complete Ch03 |
| Surgeon | ✂ | Complete Ch04 (text objects) |
| Hunter | ⌖ | Complete Ch05 (search/replace) |
| Archivist | ❑ | Complete Ch06 (registers) |
| Automator | ⟳ | Complete Ch07 (macros) |
| Architect | ▦ | Complete Ch08 (windows) |
| Plugged In | ⚡ | Complete Ch09 (plugins) |
| Diagnostician | ⊕ | Complete Ch10 (LSP) |
| Committer | ⎇ | Complete Ch11 (git) |
| Vimmaster | ★ | Complete Ch12 |

### Performance Badges

| Badge | Icon | Condition |
|---|---|---|
| Speed Demon | ⚡ | Beat par on 10 missions |
| Perfectionist | ◈ | Complete 5 missions at 100% efficiency |
| No Hints | ◉ | Complete an entire chapter without using any hints |
| The Repeater | ⟳ | Use `.` to beat par on 3 missions |
| Macro God | ⊞ | Complete a macro mission in under 5 keystrokes |
| First Blood | ✓ | Complete first mission |

### Social Badges (Battle mode)

| Badge | Icon | Condition |
|---|---|---|
| Gladiator | ⚔ | Win first battle |
| Champion | 🏆 | Win 10 battles |
| Undefeated | ◈ | Win 5 battles in a row |

---

## Daily Challenge

Every calendar day, one mission is selected as the "Daily Challenge." All players see the same mission.

- Completing it awards `+50 XP` bonus
- If you beat it faster than your previous daily attempt: `+10 XP` per 10% improvement
- Daily challenge is marked with `[DAILY]` in the mission list and on the HUD

### Daily Challenge Selection Algorithm

```
daily_seed = sha256(date_string)  -- same for all players on same day
mission_pool = all_unlocked_missions(player)
index = daily_seed % #mission_pool
```

Same seed = same mission for players at the same chapter level. Players in battle mode with equal chapter progress see the same daily challenge.

---

## Combo System

During a mission, if the player uses more than one "advanced" technique back to back (as opposed to basic character edits), a combo counter increments.

Examples of combo-building actions: `ci"`, `.`, `@a`, `*`, `f<char>`, `%`, text object operators.

```
  COMBO ×3   +30 XP bonus if mission completed while combo is active
```

Combo resets on: entering insert mode manually, using arrow keys, pressing `<Esc>` from normal mode, or undo.

Combo counter shown in HUD during mission. Max possible combo recorded in stats.

---

## "Just One More" Loop

The following design decisions are intentional addiction mechanics:

1. **Incomplete bar**: Chapter progress bar always shows the next locked mission grayed out. The player can always see what they're about to unlock.

2. **XP always moves**: Even a 40% efficiency run earns 40 XP. Progress never goes backward.

3. **Streak anxiety**: The streak counter is visible in the HUD at all times. Losing a streak stings.

4. **Retry pull**: After a failed/sub-par attempt, the success screen shows "Your best: 57% — try again for 100%?" with a one-key retry.

5. **Session summary**: When `:NeoQuest` is closed, show a session summary:
   ```
   Session over · 4 missions · 312 keys · 74% efficiency · +380 XP
   Come back tomorrow to keep your 5-day streak!
   ```

6. **Personal bests**: Stats screen shows every record in a "to beat" format. Players compete against themselves.

7. **Unread notifications**: On game open, show "2 badges available to earn" or "Daily challenge not done today!" to nudge action.

---

## Implementation Notes

- Streak calculated from `sessions[].date` array in `progress.json`
- Badges stored as `badges = ["survivor", "mover"]` array in `progress.json`
- Combo counter is in-memory only (not persisted between sessions)
- Daily challenge seed uses `os.date("%Y-%m-%d")` as the seed string
- Level-up animation: `vim.defer_fn` chain that updates a float buffer every 100ms for ~500ms
- All reward screens use the same float component from `ui.lua` with different content templates
