# NeoQuest — Performance Specification

**Goal: Zero perceptible latency. Every keypress feels instant. The game must never be the bottleneck.**

---

## The Cardinal Rule

> The `vim.on_key` callback runs on EVERY keypress in Neovim — including while typing code, writing emails, doing anything. If it is slow, the player's entire editor is slow. This is a hard constraint. The hot path must complete in **under 50 microseconds**.

Everything downstream of a keypress is either on the hot path (must be ultrafast) or deferred (can be async). Never confuse the two.

---

## 1. Critical Path Analysis

### What happens on every keypress during a mission

```
Key pressed
    │
    ▼ (vim.on_key callback — HOT PATH, <50µs budget)
    ├── append to in-memory keystroke ring buffer     ~0.5µs
    ├── increment in-memory key counter               ~0.1µs
    ├── increment in-memory key_frequency[key]        ~0.1µs
    └── return                                        ~0.1µs

    Total hot path: ~1µs actual
```

### What does NOT happen on every keypress

```
❌ NEVER in hot path:
    - JSON file I/O
    - Anti-pattern detection (deferred to mission end)
    - HUD re-render (throttled to 200ms timer)
    - Validation (event-driven, TextChanged autocmd)
    - Leaderboard fetch
    - Any string formatting
    - Any table iteration over large collections
```

### What happens on TextChanged (validation check)

```
Buffer modified
    │
    ▼ (autocmd — runs after Neovim processes the change)
    ├── read buffer lines: nvim_buf_get_lines            ~10µs
    ├── compare with goal_buffer (string equality first) ~2µs
    │   └── if no match: call validate() function        ~5µs
    └── if match: fire mission_complete event            ~1µs

    Total: ~20µs for simple diff, ~50µs for complex validate()
```

### What happens on mission complete

```
Mission complete event
    │  (deferred via vim.schedule — runs after current event loop tick)
    ▼
    ├── stop vim.on_key listener
    ├── compute efficiency score
    ├── run anti-pattern detection (iterate keystroke log)
    ├── compute VPM
    ├── update in-memory game state
    ├── write progress.json (ONCE, not per-keypress)
    ├── render success screen
    └── award XP + check level-up

    Total: ~5ms — acceptable, not on hot path
```

---

## 2. In-Memory Data Structures

### Keystroke Ring Buffer

During a mission, keystrokes are stored in a fixed-size ring buffer, NOT a growing Lua table.

```lua
-- ring buffer: preallocated 4096 slots
-- missions rarely exceed 200 keystrokes; 4096 is safe headroom
local RING_SIZE = 4096
local ring = table.move({}, 1, RING_SIZE, 1, {})  -- preallocate
local ring_head = 0
local ring_count = 0

local function record(key, mode, ts)
  ring_head = (ring_head % RING_SIZE) + 1
  ring[ring_head] = { key, mode, ts }  -- reuse slot, no alloc if slot exists
  ring_count = ring_count + 1
end
```

**Why:** Lua tables that grow via `table.insert` trigger periodic garbage collection. A ring buffer never grows — it reuses slots. No GC pressure during play.

### Key Frequency Map

```lua
-- Simple array indexed by key hash, not a string-keyed table
-- For the ~100 most common vim keys, precompute integer IDs
local KEY_IDS = { h=1, j=2, k=3, l=4, w=5, b=6, e=7, ... }
local freq = {}
for i = 1, 256 do freq[i] = 0 end  -- preallocate

local function record_freq(key)
  local id = KEY_IDS[key]
  if id then freq[id] = freq[id] + 1 end
  -- unknown keys (multi-byte sequences) use a fallback string table
end
```

**Why:** Integer-indexed table lookups in LuaJIT are O(1) array accesses, ~10× faster than string hash map lookups for hot keys.

### Game State Machine

```lua
-- States are integer constants, not strings
local STATE = { IDLE=0, BRIEFING=1, ACTIVE=2, VALIDATING=3, COMPLETE=4, FAILED=5 }
local current_state = STATE.IDLE
```

**Why:** Integer comparison is faster than string comparison. Matters when checked in tight loops.

---

## 3. HUD Rendering

### Problem

Naively re-rendering the HUD buffer on every keypress would call `nvim_buf_set_lines` + `nvim_buf_add_highlight` multiple times per second, causing visible flicker and wasting CPU.

### Solution: Throttled Timer + Dirty Flag

```lua
local hud_dirty = false
local hud_timer = vim.loop.new_timer()

-- Called from mission complete, timer tick, etc.
local function mark_hud_dirty()
  hud_dirty = true
end

-- Timer fires every 200ms — imperceptible lag, 5 renders/sec max
hud_timer:start(0, 200, vim.schedule_wrap(function()
  if hud_dirty and hud_buf and vim.api.nvim_buf_is_valid(hud_buf) then
    render_hud()     -- the only place nvim_buf_set_lines is called for HUD
    hud_dirty = false
  end
end))
```

**Result:** HUD updates at most 5 times per second regardless of typing speed. Imperceptible to humans (we perceive >100ms latency). Zero render calls during fast typing.

### Partial Re-render

The HUD has 5 lines. Track which lines are dirty:

```lua
local hud_line_dirty = { false, false, false, false, false }

-- Only rewrite lines that changed
local function render_hud()
  for i, dirty in ipairs(hud_line_dirty) do
    if dirty then
      vim.api.nvim_buf_set_lines(hud_buf, i-1, i, false, { hud_lines[i] })
      hud_line_dirty[i] = false
    end
  end
end
```

**Why:** `nvim_buf_set_lines` for a single line is ~3µs. For the whole buffer it's ~15µs. Not a huge difference at 5 renders/sec, but this is the right habit for larger UIs.

---

## 4. Lazy Loading

### Chapter Files

All 12 chapter files are NOT loaded at startup. They are loaded on first access:

```lua
-- chapters/init.lua
local loaded = {}
local function get_chapter(n)
  if not loaded[n] then
    loaded[n] = require("neoquest.chapters.ch" .. string.format("%02d", n))
  end
  return loaded[n]
end
```

**Why:** Loading all chapters at startup means parsing ~2000 lines of Lua, allocating all mission table definitions, and running all `require` calls before the player sees anything. Lazy loading means startup is instant and each chapter loads only when the player reaches it.

### Mission Buffers

Mission initial buffers (the `initial_buffer` string in each mission definition) are NOT pre-processed at chapter load time. They are parsed once when the mission starts.

### Dashboard Charts

The trend chart data (14-day history) is NOT computed on dashboard open if the data hasn't changed since last open. Cache the last render:

```lua
local chart_cache = { data_hash = nil, rendered = nil }

local function render_trend_chart(data)
  local h = hash(data)
  if chart_cache.data_hash == h then
    return chart_cache.rendered  -- return cached ASCII, no recompute
  end
  local rendered = compute_chart(data)
  chart_cache = { data_hash = h, rendered = rendered }
  return rendered
end
```

---

## 5. Progress.json I/O

### Problem

`vim.fn.json_encode` + file write is ~500µs. Calling it on every keypress would add ~50ms/second overhead.

### Solution: Write-Behind Cache

```lua
local state_dirty = false
local write_timer = vim.loop.new_timer()

-- Called any time in-memory state changes
local function mark_state_dirty()
  state_dirty = true
end

-- Debounced write: only write after 2 seconds of no changes
-- (resets the timer on every state change)
local function schedule_save()
  mark_state_dirty()
  write_timer:stop()
  write_timer:start(2000, 0, vim.schedule_wrap(function()
    if state_dirty then
      write_progress_json()
      state_dirty = false
    end
  end))
end

-- Force-write on: mission complete, Neovim exit (VimLeavePre autocmd)
vim.api.nvim_create_autocmd("VimLeavePre", {
  callback = function()
    if state_dirty then write_progress_json() end
  end
})
```

**Result:** At most one file write per 2 seconds. Never mid-keystroke. Data is never lost because `VimLeavePre` forces a final flush.

### JSON Parsing

`progress.json` is read ONCE at startup and kept in memory. Never re-read from disk during play.

```lua
-- init.lua
local M = {}
M.state = nil  -- loaded once in setup()

function M.setup()
  M.state = progress.load()  -- single disk read
  -- all subsequent reads use M.state in memory
end
```

---

## 6. Validation Performance

### Simple Case: Buffer Diff

For missions where `goal_buffer` is a static string:

```lua
-- Fast path: compare line count first (cheap)
local function validate_simple(bufnr, goal_lines)
  local actual = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  if #actual ~= #goal_lines then return false end  -- early exit
  for i = 1, #actual do
    if actual[i] ~= goal_lines[i] then return false end  -- early exit
  end
  return true
end
```

`nvim_buf_get_lines` for a 10-line buffer takes ~5µs. The string comparison loop exits on the first mismatch. Mission validation on `TextChanged` adds <20µs per buffer change.

### Autocmd Throttle

`TextChanged` fires on every character insertion. For missions where validation is expensive (regex patterns, line count checks), throttle:

```lua
local last_validate_time = 0
local VALIDATE_INTERVAL_MS = 100  -- max 10 validations per second

vim.api.nvim_create_autocmd("TextChanged", {
  buffer = mission_buf,
  callback = function()
    local now = vim.loop.hrtime() / 1e6  -- ms
    if now - last_validate_time < VALIDATE_INTERVAL_MS then return end
    last_validate_time = now
    validate_mission()
  end,
})
```

For most missions (simple buffer diff), this throttle is not needed. For complex `validate()` functions, it prevents redundant calls.

---

## 7. Battle Server Performance

### Go Concurrency Model

Each WebSocket connection gets its own goroutine. Go's scheduler multiplexes these onto OS threads automatically.

```go
// One goroutine per match — simple, no shared state
func handleMatch(matchID string, a, b *websocket.Conn) {
    aMessages := make(chan Message, 32)  // buffered channel
    bMessages := make(chan Message, 32)

    go relay(a, bMessages, matchID, "a")  // reads from A, writes to bMessages
    go relay(b, aMessages, matchID, "b")  // reads from B, writes to aMessages

    // goroutines clean up when connections close
}
```

**Why buffered channels:** If player B's connection is slow to receive, player A's goroutine doesn't block. The channel absorbs the burst. Buffer of 32 is more than enough for the message rate.

### Redis Pipelining

Match state reads/writes use pipelining — send multiple Redis commands in one network round trip:

```go
pipe := rdb.Pipeline()
pipe.HSet(ctx, matchKey, "a_complete", "true")
pipe.HSet(ctx, matchKey, "a_keystrokes", keystrokes)
pipe.Expire(ctx, matchKey, 10*time.Minute)
_, err := pipe.Exec(ctx)
```

**Why:** Each Redis command over network takes ~0.5ms RTT. Pipelining 3 commands = 0.5ms total instead of 1.5ms.

### Message Rate Limiting

Clients send `progress` updates every 5 keystrokes, not every keypress. Fast typists do ~5 keys/sec → 1 message/sec to the server. At 500 concurrent battles (1000 connections), that's ~1000 messages/sec — trivial for Go.

If a client sends faster than 10 messages/sec, the server drops the excess and logs a warning. Not a disconnect — anti-cheat is not the priority here.

### Postgres Connection Pool

```go
dbpool, _ := pgxpool.New(ctx, os.Getenv("DATABASE_URL"))
// pgxpool defaults: 4 min connections, (NumCPU * 4) max connections
// At 500 concurrent battles, leaderboard queries are rare (user requests only)
// Default pool is sufficient
```

Leaderboard and profile reads are cached in-process for 5 minutes with a simple `sync.Map` keyed by query string + timestamp bucket. No Redis needed for this — the Go process memory is sufficient.

---

## 8. Plugin Startup Time

Target: `require("neoquest")` completes in **under 2ms**.

### Measurements (targets)

| Step | Budget |
|---|---|
| `require("neoquest.init")` | <0.5ms |
| `require("neoquest.progress")` | <0.2ms |
| Read progress.json from disk | <1ms (SSD read, ~2KB file) |
| Register `:NeoQuest` command | <0.1ms |
| **Total** | **<2ms** |

### What is NOT done at startup

- Loading any chapter files (lazy)
- Opening any buffers or windows (deferred until `:NeoQuest`)
- Fetching any network data
- Running environment detector (runs when player first opens `:NeoQuest`)
- Starting any timers (only started when a mission is active)

### Measuring Startup

```lua
-- In setup(), profile startup time
local t = vim.loop.hrtime()
progress.load()
local elapsed_us = (vim.loop.hrtime() - t) / 1000
if elapsed_us > 2000 then
  vim.notify("NeoQuest: slow startup " .. elapsed_us .. "µs", vim.log.levels.WARN)
end
```

---

## 9. Memory Footprint

### Targets

| Component | Budget |
|---|---|
| Base plugin (loaded modules) | <500KB Lua heap |
| Active mission state | <100KB |
| Keystroke ring buffer (4096 entries) | ~400KB worst case |
| Dashboard render cache | <50KB |
| **Total** | **<1.1MB** |

LuaJIT's allocator is efficient. The ring buffer is the largest single allocation; everything else is small tables.

### No Memory Leaks

Critical: `vim.on_key` listeners and `vim.loop` timers MUST be explicitly stopped when a mission ends. Failing to do so creates global listeners that run forever and leak memory across sessions.

```lua
-- Cleanup checklist — run on every mission end, skip, or NeoQuest close:
local function cleanup_mission()
  vim.on_key(nil, tracker_ns)       -- detach keystroke listener
  hud_timer:stop()                  -- stop HUD render timer
  write_timer:stop()                -- stop debounced save timer
  vim.api.nvim_clear_autocmds({ buffer = mission_buf })  -- remove autocmds
  if vim.api.nvim_buf_is_valid(mission_buf) then
    vim.api.nvim_buf_delete(mission_buf, { force = true })
  end
end
```

---

## 10. Performance Benchmarks (CI)

A `spec/bench/` directory contains micro-benchmarks for critical paths:

```lua
-- bench/tracker_bench.lua
local tracker = require("neoquest.tracker")
tracker.start_mission("bench")

local t = vim.loop.hrtime()
for i = 1, 10000 do
  tracker.record("j", "n", t + i)
end
local elapsed_us = (vim.loop.hrtime() - t) / 1000
assert(elapsed_us < 500, "tracker.record too slow: " .. elapsed_us .. "µs for 10k calls")
-- Target: 10,000 records in <500µs = 50ns per record
```

These benchmarks run in CI on every PR to catch performance regressions before they ship.

---

## 11. Summary: Fast By Design

| Design Choice | Why It's Fast |
|---|---|
| Ring buffer for keystrokes | No GC pressure, O(1) append |
| Integer state machine | Integer compare vs string compare |
| Dirty flag + 200ms HUD timer | 5 renders/sec max, never blocks keypress |
| Write-behind JSON save (2s debounce) | File I/O never on hot path |
| Lazy chapter loading | Startup < 2ms regardless of chapter count |
| Single progress.json read at startup | No disk I/O during play |
| TextChanged throttle (100ms) | Validation max 10× per second |
| Go goroutines per match | True concurrency, no event loop blocking |
| Redis pipelines | 3 writes = 1 RTT |
| In-process leaderboard cache | No Redis round-trip on every view |
| Buffered Go channels | Slow connections don't block fast ones |
