# Feature 07 — Leaderboard & Public Profiles

## Overview

Every authenticated player has a public profile page (viewable in-terminal and optionally via a web URL). The leaderboard ranks players by multiple dimensions. Both features are read-heavy and designed to fuel social comparison and the drive to climb.

---

## Public Profile (In-Terminal)

```
:NeoQuest profile {username}
:NeoQuest profile              — your own profile
```

```
╭──────────────────────────────────────────────────────────────────╮
│  tsaishengwei                                    Journeyman ★★★  │
│  Member since: Mar 2024   Last active: today                     │
├──────────────────────────────────────────────────────────────────┤
│                                                                  │
│  XP: 4,820       Rank: #3 global   Top 12% of all players       │
│                                                                  │
│  PROGRESS          BATTLE RECORD       SPEED                     │
│  ─────────────     ───────────────     ────────────────────────  │
│  Ch01  ████  8/8   W: 9   L: 5        Best mission: 4 keys      │
│  Ch02  ████  6/6   Win rate:  64%     Best time: 3.2s           │
│  Ch03  ███░  4/6   Streak: 🔥 5 days  Avg VPM: 28               │
│  Ch04  ░░░░  0/5                                                 │
│                                                                  │
│  BADGES                                                          │
│  ─────────────────────────────────────────────────────────────   │
│  ⚑ Survivor  → Mover  ✎ Editor  [✗ Surgeon]  [✗ Hunter]        │
│  ✓ Speed Demon (×10 par beats)   ✓ No Hints Ch01                │
│                                                                  │
│  RECENT ACTIVITY                                                 │
│  ─────────────────────────────────────────────────────────────   │
│  Today     Completed 3.4 · 89% efficiency                       │
│  Today     Lost battle vs nvimchad (Ch03-4)                     │
│  Yesterday Completed 3.3 · 100% efficiency  ★ personal best     │
│  Mar 30    Earned badge: Speed Demon                             │
╰──────────────────────────────────────────────────────────────────╯
```

Public profiles show:
- Username + current level/rank
- Chapter progress
- Battle W/L record
- Speed records
- Earned badges (locked badges shown as `[✗ name]` grayed out)
- Last 10 activity items (missions, battles, badges)

Activity feed is public. Players can choose to hide their profile via `:NeoQuest settings`.

---

## Leaderboard Dimensions

The leaderboard has 5 views, switched with number keys:

### [1] XP Leaderboard (default)
Ranked by total XP. All-time, weekly, monthly switchable with `t`.

### [2] Efficiency Leaderboard
Ranked by average efficiency % across all completed missions (minimum 20 missions to qualify). Filters out players who only did the easy early missions at 100%.

### [3] Speed Leaderboard
Ranked by sum of `(best_keystrokes / par_keystrokes)` ratio across all missions. Lower is better. Shows players who consistently beat par.

### [4] Battle Leaderboard
Ranked by win rate (minimum 10 battles to qualify). Shows W/L/Win% and current win streak.

### [5] Chapter Leaderboard (contextual)
Same chapter as you. Shows your cohort — players at similar progress. Refreshes based on your current chapter.

```
╭──────────────────────────────────────────────────────────────────────────────────╮
│  LEADERBOARD                                                                     │
│  [1] XP   [2] Efficiency   [3] Speed   [4] Battle   [5] My Chapter              │
│  [t] toggle: All-time / This week / This month      [f] friends only             │
├──────────────────────────────────────────────────────────────────────────────────┤
│                                                                                  │
│  # 2 — EFFICIENCY LEADERBOARD (all-time, 20+ missions)                           │
│                                                                                  │
│  Rank  Player           Level       Missions  Avg Eff  Best Eff  Badges          │
│  ────  ───────────────  ──────────  ────────  ───────  ────────  ──────────────  │
│  #1    nvimchad         Vimmaster   301        93%      100%      ★★★★★★★       │
│  #2    prime_fan        Expert      188        89%      100%      ★★★★★★        │
│  #3    learnvim99       Craftsman   94         87%       100%     ★★★★★         │
│ ►#47   tsaishengwei     Journeyman  22         74%       100%     ★★★           │
│  #48   vimnoob2024      Journeyman  18         73%       88%      ★★★           │
│                                                                                  │
│  ► = your position (always shown even if outside top 20)                         │
│                                                                                  │
│  [Enter] view player profile   [c] challenge to battle   [q] back               │
╰──────────────────────────────────────────────────────────────────────────────────╯
```

---

## Friends System

Players can follow other players by GitHub username:

```
:NeoQuest follow tpope_fan
:NeoQuest unfollow tpope_fan
:NeoQuest friends              — list followed players + their recent activity
```

Friends leaderboard (`[f]` in leaderboard view) shows only followed players. No mutual requirement — it's a unidirectional follow.

Friends list stored locally in `progress.json` as an array of usernames. Actual profile data fetched from server when viewing friends list or leaderboard.

---

## Challenge to Battle

From any leaderboard or profile view, press `c` to challenge a player to a battle:

```
Challenge tsaishengwei to a battle? [y/n]
```

Sends a battle invite. If they're online, their NeoQuest shows:

```
╭──────────────────────────────────────╮
│  Battle challenge from tpope_fan!    │
│  [a] Accept   [d] Decline            │
╰──────────────────────────────────────╯
```

Challenge expires after 2 minutes. If declined or expired, challenger is notified.

---

## Activity Feed (Home Screen Widget)

When the dashboard opens, if the player is authenticated, show a brief "Friends Activity" section:

```
  FRIENDS ACTIVITY
  ──────────────────────────────────────────────────────────
  tpope_fan     completed Ch05 · all missions · 88% avg
  nvimchad      reached Vimmaster rank  🎉
  learnvim99    beat you on battle: Ch03-4 (11 keys vs 14)
```

Maximum 3 items. Powered by polling `GET /feed?friends=...` on dashboard open (not on every frame).

---

## Web Profile Page (Optional, v2)

Each player gets a shareable URL: `https://neoquest.gg/u/{username}`

Shows the same profile data as the in-terminal view but rendered as a web page. Useful for sharing badges on GitHub profiles or social media.

Players opt-in to the web profile. Default is terminal-only.

---

## Implementation Notes

- Leaderboard data cached locally for 5 minutes to reduce server calls
- Leaderboard pagination: 20 per page, `n`/`p` to navigate
- Player's own rank always pinned to bottom of visible area even if outside top 20
- Profile fetch: `GET /players/{username}` — 200ms timeout, graceful fallback to "profile unavailable"
- Friends activity feed: `GET /feed` with `?usernames=a,b,c` — batched in one call
- All leaderboard/profile views are read-only buffers, no game state modified
- Challenge invite uses server-side push: client polls `GET /invites/pending` every 30s while NeoQuest is open
