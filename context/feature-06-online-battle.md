# Feature 06 — Online Battle Mode

## Overview

Two players race to complete the same mission simultaneously. First to complete wins. The match is scored on both speed and efficiency. Players are matched by chapter progress level. Results feed a global leaderboard.

This is the most complex feature in NeoQuest and requires a backend service.

---

## Architecture

```
Player A (Neovim)                    Battle Server                  Player B (Neovim)
      │                                    │                               │
      │── POST /battle/find ──────────────►│                               │
      │                                    │◄──── POST /battle/find ───────│
      │                                    │                               │
      │◄── 200 { match_id, mission } ──────│                               │
      │                                    │──── 200 { match_id, mission } ►│
      │                                    │                               │
      │  [mission starts locally]          │      [mission starts locally] │
      │                                    │                               │
      │── WS /battle/{match_id} ──────────►│◄──── WS /battle/{match_id} ───│
      │                                    │                               │
      │  send: { keystrokes: N }           │                               │
      │  send: { keystrokes: N }           │  forward opponent progress ──►│
      │◄─────────────────────────────────── opponent: { keystrokes: N }    │
      │                                    │                               │
      │── POST /battle/{match_id}/complete ►│                              │
      │◄── 200 { winner, scores, xp }      │                              │
```

### Components

| Component | Technology | Notes |
|---|---|---|
| Battle server | Go or Node.js | Lightweight matchmaking + WebSocket relay |
| Client (Neovim) | Lua + `vim.loop` TCP/WebSocket | `plenary.nvim` curl for HTTP, raw TCP for WS |
| Matchmaking | Simple queue per chapter level | No Elo initially |
| State storage | Redis (match sessions) + Postgres (results, leaderboard) | Redis TTL 10min per match |
| Auth | GitHub OAuth → JWT | Players identified by GitHub username |

---

## Battle Flow

### Step 1 — Find a Match

```
:NeoQuest battle
```

Opens the battle lobby screen:

```
╭──────────────────────────────────────────────────────╮
│  BATTLE MODE                                         │
│                                                      │
│  Your rank:  Journeyman  (Ch03 progress)             │
│                                                      │
│  [f] Find match         Searching for opponents...   │
│  [p] Private match      Enter code: _____            │
│  [l] Leaderboard                                     │
│  [q] Back                                            │
│                                                      │
│  Online now:  143 players                            │
╰──────────────────────────────────────────────────────╯
```

Pressing `f` sends `POST /battle/find` with the player's chapter level. The server queues the player and waits for a match. Lobby shows a spinner and "Searching..." while waiting.

Match timeout: 30 seconds. If no match found, offer to play vs a "ghost" (recorded replay from another player).

### Step 2 — Match Found Screen

```
╭──────────────────────────────────────────────────────╮
│  MATCH FOUND!                                        │
│                                                      │
│  You         vs      tsaishengwei                   │
│  Journeyman  vs      Journeyman                     │
│                                                      │
│  Mission: Ch03-4 · "The Repeater"                    │
│  Par: 8 keystrokes                                   │
│                                                      │
│  Starting in: 3...                                   │
╰──────────────────────────────────────────────────────╯
```

3-second countdown, then both players' mission buffers open simultaneously.

### Step 3 — Live Battle

The battle HUD extends the standard HUD with opponent progress:

```
╭────────────────────────────────╮
│ NeoQuest BATTLE                │
│ Ch03 · Mission 4               │
│ ⏱ 00:18   Keys: 11 / par 8    │
│ ─────────────────────────────  │
│ YOU        ████████░░  80% ✓   │
│ opponent   █████░░░░░  50%     │
│            Keys: 14  ⏱ 00:18  │
╰────────────────────────────────╝
```

Opponent's keycount and elapsed time update in real time via WebSocket.

The opponent's buffer state is NOT shared (that would be cheating-enablement). Only their keycount and completion status are transmitted.

### Step 4 — Match Complete

First player to complete the mission triggers `POST /battle/{match_id}/complete`.

```
╭──────────────────────────────────────────────────────╮
│                                                      │
│   🏆  YOU WIN!                                       │
│                                                      │
│   You       14 keys  00:23  74% efficiency           │
│   Opponent  18 keys  00:31  44% efficiency           │
│                                                      │
│   Scoring:                                           │
│   Completion first:   +50 XP                         │
│   Better efficiency:  +30 XP                         │
│   Base mission XP:   +100 XP                         │
│   Total:             +180 XP                         │
│                                                      │
│  [r] Rematch   [b] Back to lobby   [q] Quit          │
╰──────────────────────────────────────────────────────╯
```

If the opponent disconnects mid-match, the remaining player wins by default with +50 XP.

---

## Battle Scoring

| Condition | XP |
|---|---|
| Complete first | +50 |
| Better efficiency than opponent | +30 |
| Both complete — base mission XP | +60 (reduced from solo 100) |
| Win with 100% efficiency | +20 bonus |
| Win streak (2 in a row) | +10 per win above 1 |
| Loss — consolation | +20 |

Losing is never punishing. XP only goes up.

---

## Private Match

Players can create a private match with a 6-character code to share with a friend:

```
:NeoQuest battle private
```

```
╭──────────────────────────────────────────────────────╮
│  PRIVATE MATCH                                       │
│                                                      │
│  Share this code with your opponent:                 │
│                                                      │
│              XK-7F2A                                 │
│                                                      │
│  Waiting for opponent to join...  ◌                  │
│                                                      │
│  [q] Cancel                                          │
╰──────────────────────────────────────────────────────╯
```

Private match lets players pick the chapter/mission (subject to both players having unlocked it).

---

## Spectator Mode (v2, not in initial release)

Players can watch a live battle:
- See both players' keycount and time updating live
- No buffer content visible (anti-cheat)
- Spectators can react with emoji that appear briefly on both players' HUD

---

## Global Leaderboard

```
:NeoQuest leaderboard
```

```
  GLOBAL LEADERBOARD                          [f] filter by chapter

  Rank  Player           Level         Battles  W/L    Avg Eff  XP
  ────  ───────────────  ────────────  ───────  ─────  ───────  ──────
  #1    nvimchad         Vimmaster     312       287/25   91%    84,210
  #2    tpope_fan        Expert        201       176/25   88%    41,030
  #3    tsaishengwei     Journeyman    14        9/5      74%    4,820  ← YOU
  ...

  YOUR RANK: #3 (top 12% of active players)
```

Leaderboard filters:
- All time / This week / This month
- By chapter level (compare against players at same level)
- Friends only (GitHub following list)

---

## Authentication

Players authenticate once via GitHub OAuth:

```
:NeoQuest login
```

Opens the browser to `https://neoquest.gg/auth/github`. After auth, a JWT is written to `~/.local/share/nvim/neoquest/auth.json`. All battle API calls include this JWT as a Bearer token.

Offline (unauthenticated) players can still play all solo missions. Battle mode is locked without auth.

---

## Anti-Cheat

- Server validates that mission completion time is physically plausible (minimum time per keypress: 50ms → minimum mission time = `par_keystrokes * 50ms`)
- Keycount submitted by client is the authoritative score, not server-computed
- Flagged submissions (impossibly fast) are quarantined from leaderboard pending manual review
- No buffer content is ever transmitted — the server can't verify the solution, only timing

This is a learning game, not a competitive tournament. Anti-cheat is lightweight by design.

---

## Backend API (Summary)

```
POST /battle/find          — join matchmaking queue
POST /battle/private       — create private lobby
POST /battle/join/{code}   — join private lobby
WS   /battle/{match_id}    — live battle WebSocket
POST /battle/{match_id}/complete   — submit completion
GET  /leaderboard          — global leaderboard
GET  /leaderboard/friends  — friends leaderboard
POST /auth/github/callback — OAuth callback
GET  /players/{username}   — public player profile
```

---

## Implementation Notes

- WebSocket client in Lua using `vim.loop` (libuv) TCP socket with HTTP upgrade handshake
- Alternatively: use `plenary.nvim` curl for polling if WS proves too complex initially
- Match state machine: `waiting` → `ready` → `active` → `complete`
- Server-side match timeout: 5 minutes max (then both players get base XP)
- Battle server is stateless per-request; match state lives entirely in Redis
- Suggested hosting: single $5 VPS for the battle server (Go binary, minimal resources)
- Battle feature is optional — the game is fully functional offline without it
