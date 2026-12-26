# NeoQuest — Technical Specification

This document defines every software tool, library, protocol, and infrastructure component used to build NeoQuest, and explains exactly why each was chosen.

---

## 1. System Overview

NeoQuest has two distinct subsystems:

```
┌─────────────────────────────────────────────┐
│  SUBSYSTEM A: Neovim Plugin (local, offline) │
│  Language: Lua 5.1 (LuaJIT via Neovim)      │
│  Runs entirely inside the user's Neovim      │
│  No network needed for core gameplay         │
└─────────────────────────────────────────────┘
                        │
                        │ HTTP + WebSocket (optional, battle only)
                        ▼
┌─────────────────────────────────────────────┐
│  SUBSYSTEM B: Battle Server (remote)         │
│  Language: Go                                │
│  Handles matchmaking, leaderboard, profiles  │
│  Required only for battle/leaderboard        │
└─────────────────────────────────────────────┘
```

---

## 2. Subsystem A — Neovim Plugin

### 2.1 Language: Lua 5.1 (LuaJIT)

**What it is:** Lua is Neovim's native scripting language. Plugins written in Lua run inside the same LuaJIT process as Neovim itself — no subprocess, no FFI overhead, no dependencies.

**Why Lua and not Python/TypeScript/Rust:**
- Zero install friction. The player already has Neovim; they already have Lua.
- Direct access to the full Neovim API (`vim.api.*`, `vim.fn.*`, `vim.loop`, `vim.on_key`).
- No language server or external process needed.
- The Neovim plugin ecosystem is entirely Lua-first (telescope, lazy.nvim, etc.).

**Version:** LuaJIT 2.1 (bundled with Neovim ≥0.5). No compatibility work needed.

### 2.2 Neovim API Surface Used

| API | Used For |
|---|---|
| `vim.api.nvim_create_buf` | Create mission, HUD, dashboard buffers |
| `vim.api.nvim_open_win` | Open floating windows (HUD, success screen) |
| `vim.api.nvim_buf_set_lines` | Render all UI content |
| `vim.api.nvim_buf_add_highlight` | Color coding in dashboard, heatmap, progress bars |
| `vim.api.nvim_set_keymap` / `nvim_buf_set_keymap` | Mission controls, dashboard nav |
| `vim.api.nvim_create_autocmd` | Watch TextChanged, BufWritePost for validation |
| `vim.on_key` | Capture every keypress for the tracker |
| `vim.loop.hrtime()` | Millisecond-precision timestamps |
| `vim.loop.new_timer()` | HUD clock tick (1s interval) |
| `vim.defer_fn` | Animations (level-up flash, countdown) |
| `vim.fn.json_encode` / `json_decode` | Read/write progress.json |
| `vim.fn.stdpath("data")` | Locate `~/.local/share/nvim/` for save files |
| `vim.fn.executable` | Detect installed tools (git, curl) |

**Minimum Neovim version:** 0.9.0 (for stable `vim.on_key` and extmarks API).

### 2.3 No External Lua Dependencies

The plugin is intentionally zero-dependency. Every component is hand-rolled:

| Component | Approach |
|---|---|
| UI rendering | Pure `nvim_buf_set_lines` + `nvim_buf_add_highlight` |
| ASCII line chart | Custom Lua plotter (50 lines of math) |
| JSON persistence | `vim.fn.json_encode` / `vim.fn.json_decode` |
| HTTP client (for battle) | `vim.loop` TCP socket (raw HTTP/1.1) or `curl` subprocess |
| WebSocket client (for battle) | `vim.loop` TCP socket with HTTP Upgrade handshake |

**Why no plenary.nvim dependency?** plenary is widely installed but forcing it as a dependency is bad plugin hygiene. If the player doesn't have plenary, the plugin fails to load. Raw `vim.loop` TCP is ~80 lines and covers everything needed.

### 2.4 File Layout

```
lua/neoquest/
├── init.lua          Entry point. Exports setup(). Registers :NeoQuest command.
├── engine.lua        State machine: idle → briefing → active → validating → complete
├── ui.lua            All visual components: HUD, floats, dashboard, stats, charts
├── validator.lua     Mission success/fail checking. Buffer diff + custom validate()
├── tracker.lua       Keystroke recording, efficiency calc, anti-pattern detection
├── detector.lua      Local env scanner: plugins, LSP, leader key, keymaps
├── progress.lua      Save/load progress.json. Schema migration.
├── hints.lua         3-level hint system. Insight engine for heatmap.
├── battle.lua        HTTP + WebSocket client for battle server
├── auth.lua          GitHub OAuth flow. JWT storage.
└── chapters/
    ├── init.lua      Chapter registry. Loads chapter files on demand.
    ├── ch01.lua      ... ch12.lua
```

### 2.5 Plugin Manager Compatibility

The plugin is compatible with all major Neovim plugin managers:

| Manager | Install method |
|---|---|
| lazy.nvim | `{ "username/neoquest.nvim", config = function() require("neoquest").setup() end }` |
| packer.nvim | `use { "username/neoquest.nvim", config = function() require("neoquest").setup() end }` |
| vim-plug | `Plug 'username/neoquest.nvim'` + `lua require("neoquest").setup()` in vimrc |
| Manual | Clone repo, add to `runtimepath` |

---

## 3. Subsystem B — Battle Server

### 3.1 Language: Go 1.22+

**Why Go:**
- Single static binary. Deploy to a $5 VPS with `scp` and `systemctl`. No runtime, no VM.
- Excellent standard library for HTTP servers and WebSocket (`net/http`, `golang.org/x/net/websocket`).
- `goroutines` make per-connection concurrency trivial — each match gets its own goroutine.
- Fast cold-start — WebSocket connections established in <10ms.
- Easy to write correct concurrent code compared to Node.js callback hell.

### 3.2 Go Libraries

| Library | Version | Purpose |
|---|---|---|
| `net/http` | stdlib | HTTP server for REST endpoints |
| `gorilla/websocket` | v1.5 | WebSocket server (more battle-tested than stdlib) |
| `redis/go-redis` | v9 | Redis client for match session state |
| `jackc/pgx` | v5 | PostgreSQL driver for leaderboard/profiles |
| `golang-jwt/jwt` | v5 | JWT validation for authenticated requests |
| `google/uuid` | v1 | Match IDs, player session IDs |

**Why not Node.js/TypeScript:**
Node.js is fine for this scale but Go is simpler to deploy, has lower memory footprint, and the goroutine model is a better fit for holding open WebSocket connections than Node's single-threaded event loop.

**Why not Rust:**
Rust would be faster but the compile times and complexity are not justified for a game server handling a few hundred concurrent connections.

### 3.3 Data Stores

#### Redis 7+
**Purpose:** Ephemeral match state.

Each active match is stored as a Redis hash with a 10-minute TTL:

```
match:{match_id}  →  {
  player_a: "tsaishengwei",
  player_b: "nvimchad",
  mission:  "3.5",
  state:    "active",
  started_at: "1711900234",
  a_complete: "false",
  b_complete: "false",
}
```

Match queue (waiting for opponent):

```
queue:ch3  →  LIST of player IDs waiting for a Ch03 match
```

**Why Redis over Postgres for match state:** Match state is high-write, short-lived (~5 min), and must be extremely fast. Redis gives sub-millisecond reads/writes. Postgres would be overkill and slower.

#### PostgreSQL 15+
**Purpose:** Durable data: player profiles, battle results, leaderboard.

**Schema (simplified):**

```sql
CREATE TABLE players (
  id           UUID PRIMARY KEY,
  username     TEXT UNIQUE NOT NULL,   -- GitHub username
  github_id    TEXT UNIQUE NOT NULL,
  xp           INT DEFAULT 0,
  level        TEXT DEFAULT 'novice',
  created_at   TIMESTAMPTZ DEFAULT now()
);

CREATE TABLE battle_results (
  id            UUID PRIMARY KEY,
  match_id      UUID NOT NULL,
  winner        UUID REFERENCES players(id),
  loser         UUID REFERENCES players(id),
  mission_id    TEXT NOT NULL,
  winner_keys   INT,
  loser_keys    INT,
  winner_time_ms INT,
  loser_time_ms  INT,
  played_at     TIMESTAMPTZ DEFAULT now()
);

CREATE INDEX ON battle_results (winner);
CREATE INDEX ON battle_results (loser);
CREATE INDEX ON battle_results (played_at);
```

Leaderboard queries run against `players` and aggregate over `battle_results`.

**Why Postgres over SQLite:** The battle server is a remote service shared by multiple players. SQLite is single-writer and doesn't support concurrent connections well. Postgres handles this trivially.

### 3.4 Authentication: GitHub OAuth 2.0

**Flow:**

```
1. Player runs :NeoQuest login
2. Plugin opens: https://neoquest.gg/auth/github
   (uses vim.fn.system("open URL") on Mac, xdg-open on Linux)
3. Player authorizes NeoQuest on GitHub
4. GitHub redirects to: https://neoquest.gg/auth/github/callback?code=XXX
5. Battle server exchanges code for GitHub access token
6. Battle server fetches player's GitHub username
7. Battle server creates/updates player record in Postgres
8. Battle server returns JWT signed with HS256
9. Plugin receives JWT via polling: GET /auth/poll?session_id=XXX
10. JWT saved to ~/.local/share/nvim/neoquest/auth.json
```

**JWT Payload:**

```json
{
  "sub": "uuid-player-id",
  "username": "tsaishengwei",
  "exp": 1743436800
}
```

JWT expires in 30 days. Refresh token stored alongside it for silent renewal.

**Why GitHub OAuth:**
- No password management. Players already have GitHub accounts.
- GitHub usernames are the natural identity for a developer tool.
- OAuth is a standard flow; no custom auth logic needed.

### 3.5 WebSocket Protocol

Messages are JSON objects. All messages have a `type` field.

**Client → Server:**

```json
{ "type": "progress", "keystrokes": 14 }
{ "type": "complete", "keystrokes": 14, "time_ms": 23400, "efficiency": 57 }
{ "type": "ping" }
```

**Server → Client:**

```json
{ "type": "opponent_progress", "keystrokes": 11 }
{ "type": "opponent_complete", "keystrokes": 11, "time_ms": 18200 }
{ "type": "match_result", "winner": "tsaishengwei", "your_xp": 180 }
{ "type": "pong" }
{ "type": "opponent_disconnected" }
```

Client sends `progress` every 5 keystrokes (not every keypress — reduces server load). On mission complete, sends `complete` once.

### 3.6 Infrastructure

| Component | Choice | Spec |
|---|---|---|
| VPS | Hetzner CX22 or DigitalOcean $6/mo | 2 vCPU, 4GB RAM, Ubuntu 24.04 |
| Reverse proxy | Caddy 2 | Automatic HTTPS via Let's Encrypt |
| Process manager | systemd | Auto-restart on crash |
| Redis | Redis 7, same VPS | Default config, persistence disabled |
| Postgres | Postgres 15, same VPS | With daily pg_dump backups to S3 |
| Domain | neoquest.gg (example) | A record → VPS IP |

**Estimated capacity:** A single CX22 VPS can handle ~500 concurrent WebSocket connections. Sufficient for initial launch.

**Scaling path:** If load grows, extract Redis/Postgres to managed services (Upstash Redis, Neon Postgres) and run the Go binary on multiple instances behind a load balancer.

---

## 4. Development Tools

### Local Development

| Tool | Version | Purpose |
|---|---|---|
| Neovim | ≥0.9.0 | Plugin runtime |
| Go | 1.22+ | Battle server |
| Docker | any | Run Postgres + Redis locally |
| `docker-compose` | v2 | One-command local infra start |
| `just` (justfile) | any | Dev task runner (build, test, deploy) |

### Testing

| Layer | Tool | Notes |
|---|---|---|
| Lua plugin | `busted` (Lua test framework) | Unit tests for tracker, validator, progress |
| Go server | `testing` stdlib + `testify` | Unit + integration tests |
| End-to-end | Manual (Neovim can't be headlessly automated easily) | Scripted test sessions |

**Running tests:**

```bash
# Lua tests
cd lua && busted

# Go tests
cd server && go test ./...

# Local infra
docker-compose up -d   # starts Postgres + Redis
```

### CI/CD

| Step | Tool |
|---|---|
| Lua lint | `luacheck` |
| Go lint | `golangci-lint` |
| Go tests | `go test ./...` |
| Deploy | GitHub Actions → SSH into VPS → `systemctl restart neoquest-server` |

---

## 5. Data Formats

### progress.json Schema

Stored at `~/.local/share/nvim/neoquest/progress.json`.

```json
{
  "schema_version": 1,
  "player": {
    "username": null,
    "xp": 4820,
    "level": "journeyman",
    "streak_days": 5,
    "streak_freeze_available": true,
    "badges": ["survivor", "mover", "editor", "speed_demon"],
    "last_session_date": "2024-03-31"
  },
  "sessions": [
    {
      "date": "2024-03-31",
      "missions_completed": 3,
      "total_keystrokes": 312,
      "avg_efficiency": 74,
      "duration_ms": 1823000
    }
  ],
  "missions": {
    "1.1": {
      "completed": true,
      "best_keystrokes": 4,
      "best_time_ms": 3200,
      "best_efficiency": 100,
      "attempts": [
        {
          "date": "2024-03-28",
          "keystrokes": 4,
          "efficiency": 100,
          "time_ms": 3200,
          "hints_used": 0,
          "xp_earned": 110,
          "beat_par": false,
          "anti_patterns": []
        }
      ]
    }
  },
  "key_frequency": {
    "h": 234, "j": 412, "k": 198, "l": 301, "w": 89
  },
  "anti_pattern_totals": {
    "missed_dot": 47,
    "arrow_keys": 31,
    "insert_move": 18
  },
  "records": {
    "fastest_mission_keys": { "value": 4, "mission": "1.1", "date": "2024-03-28" },
    "fastest_mission_time_ms": { "value": 3200, "mission": "1.3", "date": "2024-03-29" },
    "longest_streak": 12,
    "most_missions_one_session": 12,
    "best_daily_efficiency": 94
  }
}
```

### auth.json Schema

Stored at `~/.local/share/nvim/neoquest/auth.json`.

```json
{
  "jwt": "eyJ...",
  "refresh_token": "rft_...",
  "username": "tsaishengwei",
  "expires_at": 1743436800
}
```

---

## 6. Build & Release

### Plugin Release

- Hosted on GitHub: `username/neoquest.nvim`
- Versioned with git tags: `v0.1.0`, `v0.2.0`, etc.
- Changelog maintained in `CHANGELOG.md`
- No compiled artifacts — pure Lua, installs directly from git

### Server Release

```bash
# Build
go build -o neoquest-server ./cmd/server

# Deploy
scp neoquest-server user@vps:/usr/local/bin/
ssh user@vps "systemctl restart neoquest-server"
```

Binary versioned by git tag. Server version reported in `GET /health` response.

---

## 7. What Is NOT Used

| Thing | Why Excluded |
|---|---|
| Python / Node.js for the plugin | External runtime, install friction |
| plenary.nvim dependency | Forced dependency on players who don't have it |
| SQLite for local save | `vim.fn.json_encode/decode` is sufficient for this data volume |
| Electron / web UI | This is a terminal game, not a web app |
| Rust for server | Justified complexity for this scale |
| gRPC | WebSocket is sufficient; gRPC adds proto compilation step |
| Cloud functions | Match state needs persistent WebSocket connections; serverless doesn't fit |
| Neovim remote plugin (Python/Node host) | Adds subprocess complexity; pure Lua is simpler |
