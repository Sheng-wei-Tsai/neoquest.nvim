# Phase 3 · Arcade Verification Audit

Date: 2026-12-25  
Host tested: macOS arm64 · Neovim `v0.13.0` · `tmux` · `shellcheck`

## Completion Conditions vs Evidence

| # | Spec Completion Condition | Command / Evidence | Result & Limits |
| --- | --- | --- | --- |
| 1 | Fresh user data dir, no `nvim` on PATH: install and play 1.1 | `make test-install` (Test 1 uses isolated `HOME`, `XDG_DATA_HOME`, minimal `PATH` with no `nvim`, verifies SHA-256 bundled Neovim, runs `--version` and `--self-test`) + `scripts/arcade-smoke.sh` (fresh `HOME`, first launch plays 1.1) | **PASS locally.** Bundled Neovim tarball in `tests/install.sh` wraps host `nvim` offline via `file://` to test download/checksum/extract/launch without network; live GitHub download of `v0.12.7` and `install.sh` from `master` remain unverified until pushed to public `master`. |
| 2 | Every exercise's official solution runs in real Neovim and hits par (plus BFS optimality) | `make test-arcade` (Task 3: 200 seeds across `1.1`–`1.5` and `boss1.1`–`boss1.3` executed in real Neovim buffers + BFS up to `par - 1` using keys taught so far + all 10 rep slots of seed 42) | **PASS.** Zero shorter solutions found across all tested movement reps; load-time assertion prevents edit-template offset mismatches. |
| 3 | Real terminal playthrough from first launch through 1.1–1.5, Boss win, and Dashboard | `scripts/arcade-smoke.sh` (real `tmux -L` sessions at `80x24` and `120x35`, querying solutions dynamically from `drills.lua`, sending real keystrokes via `tmux send-keys`, verifying save file) | **PASS** at both `80x24` and `120x35`. |
| 4 | Screenshots for all 3 graphics modes and both sizes, inspected visually | `docs/proof/arcade/*.png` (6 real-terminal ANSI captures rendered on a fixed-cell grid and visually inspected) | **PASS.** Dashboard screenshots use **invented sample practice data** so rings, curves, and weak spots are populated. |
| 5 | All existing tests pass | `make test && make test-engineering && make test-forge` | **PASS** (all 151 plenary specs + engineering + forge + 2700 signed arithmetic cases). |
| 6 | Playtest gate before Chapters 2–8 | Hand-played Lesson 1.1, 1.3, Null Wyrm Boss, and Dashboard in `tmux`; fixed `WANTED` row overlap at `80x24`, non-space target selection in `1.1`, `1 key` grammar, result-card border corner, ASCII bar label duplication, edit-template index in `fire spak now`, and floating window `winhighlight`. | **Ready for user playtest** before Chapters 2–8. |

## Screenshots

> **Caption note:** All Dashboard screenshots below use **invented sample practice data** (15 rounds of 1.1, 1 round each of 1.2 & 1.3, 4-day streak) so the rings, history curves, and weak-spot card are demonstrated clearly.

- [Dashboard — Wide 116×34 (`full` truecolor braille)](proof/arcade/dashboard-wide.png)
- [Dashboard — Compact 80×24 (`full` truecolor braille)](proof/arcade/dashboard-80x24.png)
- [Dashboard — 104×30 (`256`-color braille)](proof/arcade/dashboard-256.png)
- [Dashboard — Compact 80×24 (`ascii` mode)](proof/arcade/dashboard-ascii.png)
- [Arena — Lesson 1.1 CRIT (`96x26`)](proof/arcade/arena-1-1-crit.png)
- [Arena — Boss: Null Wyrm Phase 1 (`100x28`)](proof/arcade/arena-boss.png)

## Static & Regression Checks

- `shellcheck install.sh scripts/neoquest scripts/arcade-smoke.sh tests/install.sh` — **PASS** (0 warnings, 0 errors)
- `make test` — **PASS** (151/151 specs)
- `make test-engineering` — **PASS**
- `make test-forge` — **PASS**
- `make test-arcade` — **PASS** (Store, Battle, Drills, Arena, Canvas, Dashboard, `:NeoQuest arcade`)
- `make test-install` — **PASS** (9/9 isolated installer & launcher tests)
- `scripts/arcade-smoke.sh` — **PASS** (`80x24` and `120x35`)

## Environments Not Tested

- **Linux (`x86_64` and `arm64`, glibc and musl/Alpine)**: `v0.12.7` tarball SHA-256 values are pinned from upstream releases, and musl/glibc failure handling is simulated in `tests/install.sh` Test 4, but no live Linux host or Docker container was run locally (GitHub Actions CI covers `ubuntu-latest` with Neovim `v0.9.5` and `stable` once pushed).
- **macOS `x86_64` (Intel)**: Tested on macOS `arm64` only.
- **Neovim `0.9.5` locally**: Tested locally on Neovim `v0.13.0`; `vim.on_key` fallback for missing `typed` arg and `vim.uv or vim.loop` compatibility are implemented and covered in `.github/workflows/test.yml` (`v0.9.5` matrix entry).
- **Live public network `curl | sh` download**: Requires merging this branch to public `master` first; installer download, checksum, staging, swap, and rollback paths were tested offline using local `file://` archives.
- **Native Windows / WSL**: Native Windows is explicitly out of scope per the spec; WSL was not tested.
- **Physical terminal emulators beyond tmux**: Verified via `tmux` (`TERM=xterm-256color`, `COLORTERM=truecolor`, `256`, and `ascii`); raw Terminal.app, Linux VT (`TERM=linux`), and SSH latency were not tested on hardware.
