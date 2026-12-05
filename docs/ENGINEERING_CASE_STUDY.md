# Engineering Case Study — NeoQuest.nvim

> **Install (`lazy.nvim`)**: `{ "Sheng-wei-Tsai/neoquest.nvim", config = function() require("neoquest").setup() end }`  
> **26-Second Real Neovim Terminal Demo**: [`docs/demo/neoquest-demo.mp4`](./demo/neoquest-demo.mp4)  
> **Stack**: Lua (LuaJIT), Neovim >= 0.9.0 (verified on Neovim 0.12.7), Plenary Busted TDD Suite (151 tests across 10 specs), GitHub Actions CI, Optional Ollama / OpenAI-compatible AI Coaching

---

## 1. What It Does & The Problem It Solves

Developers trying to master Neovim usually hit one of two walls:
1. **Disconnected web games / sandboxes** teach toy keybindings outside your real editor, plugins, `<leader>` key, and LSP setup — so muscle memory evaporates the moment you return to actual work.
2. **Reading cheatsheets or `vimtutor`** gives zero real-time feedback on efficiency, keystroke anti-patterns (arrow-key spam, missed `.` repeat, `dd`+`p` instead of `yy`, repeated `x` instead of `ci"` / `daw`), or progression.

**NeoQuest.nvim** turns your actual Neovim instance into a 12-chapter progressive RPG:
- Runs natively inside real Neovim buffers with your real plugins, keymaps, and syntax highlighting.
- Tracks every keystroke at sub-millisecond overhead via `vim.on_key()`, detects 8 Vim anti-patterns post-mission, awards par-efficiency XP, combos, daily quests, and badges, and persists portable JSON progress locally.
- Includes optional async local-first AI post-mission coaching (`:NeoQuest coach`) and natural-language custom mission generation (`:NeoQuest create`) backed by strict Lua schema validation.

---

## 2. System Architecture

```mermaid
flowchart LR
  Cmd[":NeoQuest Commands (init.lua)"] --> Engine["Game Loop State Machine (engine.lua)"]
  Engine --> Chapters["12 Chapters + Dynamic Env Scan (detector.lua)"]
  Engine --> WorkBuf["Live Editable Neovim Buffer"]
  WorkBuf --> Tracker["Sub-1ms Keystroke Logger (tracker.lua)"]
  Tracker --> Combo["Live Combo Detector (combo.lua)"]
  WorkBuf --> Validator["Autocmd Goal Validator (validator.lua)"]
  Validator --> Engine
  Engine --> Progress["Local JSON Progress & Streaks (progress.lua)"]
  Engine --> UI["Floating Windows & Catppuccin HUD (ui.lua)"]
  Engine --> AI["Async Curl AI Coach & Mission Gen (ai.lua / ai_mission.lua)"]
```

Key architectural boundaries:
- **Zero UI mutation of game state**: `ui.lua` only reads state and renders tracked floating windows (`_hud`, `_brief`, `_overlay`, `_dashboard`, `_stats`, `_select`, `_intro`).
- **Hot-path vs. cold-path split**: `vim.on_key()` in `tracker.lua` only appends a tiny table in memory (`< 1ms`); all 8 anti-pattern detectors, VPM/KPS calculations, and heatmaps run once inside `finalize()`.

---

## 3. Real Engineering Challenges & How I Solved Them

### Challenge 1: Sub-Millisecond Keystroke Capture Without Lagging Neovim Typing
- **What broke**: Running regex/pattern analysis or disk writes inside `vim.on_key()` introduces perceptible input lag during fast Vim editing (`jjjj`, macro playback, rapid insert typing). Additionally, `vim.loop.hrtime()` began emitting deprecation warnings in Neovim 0.10–0.12.
- **How I solved it** ([`lua/neoquest/tracker.lua`](../lua/neoquest/tracker.lua), [`lua/neoquest/combo.lua`](../lua/neoquest/combo.lua)):
  - Kept `on_key_cb` strictly O(1): normalize raw terminal escape sequences (`\27[A` / `\27OA` → `<Up>`), record `{ key, raw, mode, ts, seq }` in an in-memory array, and notify the lightweight combo counter.
  - Deferred all 8 anti-pattern detectors (`arrow_keys`, `insert_move`, `missed_dot`, `missed_ci_quote`, `missed_daw`, `escape_spam`, `undo_redo`, `dd_then_p`) and frequency heatmaps to `tracker.finalize()`.
  - Adopted `local uv = vim.uv or vim.loop` so high-resolution timing stays warning-free across Neovim 0.9 through 0.12+.

### Challenge 2: Validating Heterogeneous Vim Goals (Edits, Cursor Position, Ex Commands, Force-Quit)
- **What broke**: Not all Vim missions end with a buffer diff — Chapter 1.1 (*The Escape*) requires `:q!` on a dirty buffer without saving, navigation missions check cursor coordinates, and save missions require `:wq`. Naïve `TextChanged` listeners also double-fired completion callbacks when multiple autocmds triggered back-to-back.
- **How I solved it** ([`lua/neoquest/validator.lua`](../lua/neoquest/validator.lua)):
  - Built a dual-strategy validator supporting both exact normalized `goal_buffer` diffs (stripping trailing whitespace/blank lines) and custom Lua `validate(bufnr)` predicates.
  - Wired buffer-local `TextChanged`, `TextChangedI`, `BufWritePost`, `CursorMoved`, `CmdlineLeave`, and synchronous `QuitPre` autocmds inside a single managed `NeoQuestValidator` augroup.
  - Guarded completion with a `_fired` latch so `on_success(keystrokes)` executes strictly once per mission, preventing duplicate XP awards.

### Challenge 3: Safe Async LLM Integration Without Blocking the Editor or Exposing Shell Injection
- **What broke**: Synchronous HTTP requests freeze Neovim's single-threaded UI, while passing user-configured `endpoint` or `api_key` strings directly into `vim.fn.jobstart("curl ...")` creates a POSIX shell-quoting vulnerability if values contain single quotes or shell metacharacters. LLM-generated custom missions can also return malformed JSON or trivial no-op buffers (`initial_buffer == goal_buffer`).
- **How I solved it** ([`lua/neoquest/ai.lua`](../lua/neoquest/ai.lua), [`lua/neoquest/ai_mission.lua`](../lua/neoquest/ai_mission.lua)):
  - Executed all Ollama and OpenAI-compatible requests asynchronously via `vim.fn.jobstart(..., { stdout_buffered = true })` with `vim.schedule()` UI callbacks.
  - Hardened `_build_curl_cmd()` and `available()` with POSIX single-quote escaping (`sh_escape`) across payload, endpoint, and Bearer token, verified by a dedicated regression test.
  - Built deterministic schema validation (`ai_mission.validate`) checking required fields, non-identical initial/goal buffers, bounded `par_keystrokes` (`1..200`), `>= 3` progressive hints, and allowlisted filetypes before saving or playing any AI-generated mission.

### Challenge 4: Making Headless Plenary Tests Reproducible in CI & Fresh Environments
- **What broke**: Originally `tests/minimal_init.lua` only looked in hardcoded `~/.local/share/nvim/lazy/plenary.nvim` and packer paths, wrote to user ShaDa state, and `make test` silently exited `0` even when `plenary.nvim` was missing (`E492: Not an editor command`). A subtle Lua `ipairs` pitfall also surfaced when `os.getenv("PLENARY_DIR")` returned `nil` at index 1, halting candidate iteration prematurely.
- **How I solved it** ([`tests/minimal_init.lua`](../tests/minimal_init.lua), [`Makefile`](../Makefile), [`.github/workflows/test.yml`](../.github/workflows/test.yml)):
  - Honored both `PLENARY_PATH` and `PLENARY_DIR` (with `or ""` so the Lua sequence never has a `nil` hole), plus fail-fast `vim.cmd("cq!")` when `plenary.nvim` is absent.
  - Passed `-i NONE` and `vim.opt.shada = ""` so headless test runs never touch host Neovim state.
  - Verified GitHub Actions CI ([`.github/workflows/test.yml`](../.github/workflows/test.yml)) runs the full 151-test Plenary suite across both Neovim `v0.9.5` and `stable` on every push and PR.

### Challenge 5: Fixing Four Live Neovim 0.12 Runtime Bugs Caught by End-to-End Visual QA
- **What broke**: Running `:NeoQuest` live on Neovim 0.12.7 exposed four real bugs invisible to mocked unit tests: (1) `nvim_open_win: invalid key: scroll` crashed the RPG dashboard, (2) `fit()` / `center()` and `open_overlay()` measured strings with Lua byte length (`#s` / `s:sub`) instead of display columns — splitting 3-byte UTF-8 progress bars (`░`) into garbled `<e2><96>` bytes and skewing borders on emoji lines, (3) `engine.load_chapter(n)` set `_state.chapter = n` and then called `M.start()`, overwriting it back to Chapter 1.1, and (4) `table.insert(result, l:gsub("%s+$", ""))` in `validator.lua` passed `gsub`'s second return value (`count`) as the insert index, crashing every `goal_buffer` mission with `bad argument #2 to 'insert'`.
- **How I solved it** ([`lua/neoquest/ui.lua`](../lua/neoquest/ui.lua), [`lua/neoquest/engine.lua`](../lua/neoquest/engine.lua), [`lua/neoquest/validator.lua`](../lua/neoquest/validator.lua), [`tests/neoquest/ui_spec.lua`](../tests/neoquest/ui_spec.lua)):
  - Removed `scroll = true` from `dashboard()`, replaced byte-slicing with UTF-8 display-width helpers (`vim.fn.strdisplaywidth` + `vim.fn.strcharpart`), passed explicit `{ chapter, mission, mission_index }` opts from `load_chapter()` into `M.start(opts)`, and parenthesized `(l:gsub("%s+$", ""))` in `validator.lua` to discard the extra return value.
  - Added [`tests/neoquest/ui_spec.lua`](../tests/neoquest/ui_spec.lua) to smoke-test every floating window, assert uniform UTF-8 display width across all dashboard lines, and exercise live `goal_buffer` validation on headless Neovim in CI.

---

## 4. Verification Snapshot

| Check | Command | Result |
|---|---|---|
| Full Plenary TDD Suite (10 spec files) | `make test` | **151 / 151 PASS** (0 failed, 0 errors on Neovim 0.12.7) |
| Floating-Window & Validator Smoke Tests | `make test FILE=ui` | **5 / 5 PASS** |
| AI Coach & Shell-Escape Tests | `make test FILE=ai` | **13 / 13 PASS** |
| Real Live Neovim Gameplay Recording | `node scripts/record-neoquest-demo.mjs` | **PASS** (`docs/demo/neoquest-demo.mp4`, H.264 1280×800, 24fps) |
| Portfolio Showcase Evals | `python3 .../eval_showcase.py .` | **PASS** (zero secrets, zero deprecated models, grounded docs, CI present) |
