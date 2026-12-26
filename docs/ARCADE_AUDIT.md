# Phase 3 · Arcade Verification Audit

Date: 2026-12-25  
Host tested: macOS arm64 · Neovim `v0.13.0` & official `v0.9.5` · `tmux` · `shellcheck`

## Review History

### First Review (`1599270`) — FAILED (Held)

An independent QA review of `1599270` held the installer and beginner playtest due to 12 defects and 2 test reliability gaps:

1. **Critical (`install.sh`)**: Overwrote and deleted an unmarked existing `$XDG_DATA_HOME/neoquest` directory containing unrelated user files.
2. **High (`install.sh`)**: Receiving `TERM` immediately after moving `$INSTALL_DIR` to `backup` deleted both `backup` and staging on `EXIT` trap, leaving a dangling launcher symlink.
3. **High (`scripts/neoquest`, `install.sh`)**: Trailing `-c 'qa!'` in `--self-test` masked failed Lua assertions (exiting 0 even when `lua/neoquest/arcade` was missing), allowing broken updates to replace working installs.
4. **High (`store.lua`, `home.lua`, `arena.lua`)**: On a read-only (`0555`) save directory, synchronous `uv.sleep` never advanced cached `uv.now()` and retried `EACCES` forever, freezing the UI until `SIGKILL`.
5. **High (`store.lua`)**: Nested invalid round fields (`"crits":"bad"`, `"kills":"bad"`, non-string `day`) were silently coerced to defaults and rewritten instead of rejected as corrupt.
6. **High (`store.lua`)**: Age-based stale-lock removal evicted live lock owners after 5 seconds, allowing concurrent writers to overwrite each other while both reported success.
7. **High (`arena.lua`)**: HUD showed `NORMAL` while in Visual mode, Insert-mode arrow nudges didn't tell beginners to press `<Esc>` first, Insert/Visual footers advertised keys (`?`, `Q`, `:q`) that typed text or raised `E354` in Visual mode.
8. **High (`arena.lua`, `home.lua`)**: Starting macro recording (`qa`) and exiting via `Q` / `:q` / `ZZ` / `<C-c>` leaked active recording (`reg_recording() == "a"`) and clobbered player registers on return to the editor.
9. **Medium (`arena.lua`)**: Sustained timed repeats (40 ms intervals mimicking held keys) spilled past rep 2 and cost combo/shield.
10. **Medium (`arena.lua`)**: Pressing editing keys (`x`, `dd`) during the `60x20` resize pause edited the hidden buffer.
11. **Medium (`drills.lua`, `tests/arcade.lua`)**: Boss Phase 2 reps used plain space-separated words so `WW`/`BB`/`EEE` solved them at par without `w`/`b`/`e`, and the test only checked `{h,j,k,l}` on 1 rep per seed.
12. **Low (`canvas.lua`, `arena.lua`)**: `canvas.mode` fell back to Neovim's internal `vim.o.encoding` (`utf-8`), returning `256` instead of `ascii` under `LC_ALL=C`.
- **Test reliability gaps**: `scripts/arcade-smoke.sh` save verification also had a trailing `-c 'qa!'` that masked failed Lua assertions (exiting 0 on empty saves); `tests/install.sh` relied on the broken `--self-test`; several `tests/arcade.lua` checks did not cover all 10 reps per seed, timed repeats, pause edits, or macro state.

### Second Pass (`ef6d83e`) — All 12 First-Review Defects Fixed, Visuals Upgraded (Held on Retest)

| Finding | Fix Summary | Verification Test & Result |
| --- | --- | --- |
| F1 | `install.sh` checks `$INSTALL_DIR/.neoquest-installed` before touching existing dir; refuses with clear message | `tests/install.sh` Test 10 (**PASS** on 0.13.0 & 0.9.5) |
| F2 | Versioned releases under `$INSTALL_DIR/releases/<id>` + single atomic `rename(2)` file-symlink swap; old releases pruned only after swap | `tests/install.sh` Test 11 (`TERM` injected at `mv_release`, `ln_link`, `mv_bin`, `rm_old` — **PASS** on 0.13.0 & 0.9.5) |
| F3 | `--self-test` uses `pcall(...)` + explicit `os.exit(1)` / `os.exit(0)` (no `-c 'qa!'`) | `tests/install.sh` Test 12 (missing `arcade` rejected; direct `--self-test` exits non-zero — **PASS** on 0.13.0 & 0.9.5) |
| F4 | `store.lua` uses monotonic `uv.hrtime()`, fails immediately on non-`EEXIST` errors (`EACCES`/`EPERM`), caps lock wait at `900 ms`, surfaces `"not saved"` in Dashboard & Arena | `tests/arcade.lua` F4 (`< 500 ms` fail + Dashboard `"not saved"` UI check — **PASS** on 0.13.0 & 0.9.5) |
| F5 | Strict recursive validation of all top-level and nested fields (`crits`, `kills`, `day`, `skills`, `settings`, dense arrays); zero coercion | `tests/arcade.lua` F5 (mutated `crits`/`kills`/`day`/skills stay byte-identical — **PASS** on 0.13.0 & 0.9.5) |
| F6 | Lock records `pid:hrtime:seq` in `lock_dir/owner`; checks `uv.kill(pid, 0)` (`ESRCH` only) and never evicts live owners; releases only matching token; non-reentrant with `uv.sleep` | `tests/arcade.lua` F6 (live 1500 ms holder never evicted; dead PID 999999 reclaimed `< 500 ms` — **PASS** on 0.13.0 & 0.9.5) |
| F7 | Real mode detection (`NORMAL`/`INSERT`/`VISUAL`/`V-LINE`/`V-BLOCK`/`REPLACE`/`SELECT`), `<Esc>`-first coach & arrow nudges, mode-accurate footers, Visual `Q` exit; `i`/`v` remain real Vim | `tests/arcade.lua` F7 (**PASS** on 0.13.0 & 0.9.5) |
| F8 | Shared `session.lua` stops active macro recording (`reg_recording()`) and snapshots/restores all player registers & editor options across every exit path | `tests/arcade.lua` F8 (`qaQ`, `qa:q`, `qaZZ`, `qa<C-c>`, full `:NeoQuest arcade` → `qaQ` → `q`, Dashboard `qaq` — **PASS** on 0.13.0 & 0.9.5) |
| F9 | Replaced in Third Pass (see Item 6 below) | Superseded by Item 6 |
| F10 | `too_small` sets `modifiable = false`, exits Insert mode, and blocks all non-quit keys until resized back (hardened for 0.9.5 in Third Pass, see Item 9) | `tests/arcade.lua` F10 (`xdd` at `60x20` leaves buffer unchanged — **PASS** on 0.13.0 & 0.9.5) |
| F11 | Boss Phase 2 uses compound punctuated single-WORD lines (`word.word:word/word-word`) with interior `ww`/`bb`/`we` targets; expanded to all 200 seeds × 10 reps in Third Pass | `tests/arcade.lua` Task 3 & Item 9 (**PASS** on 0.13.0 & 0.9.5) |
| F12 | `canvas.mode` inspects `LC_ALL` > `LC_CTYPE` > `LANG` strictly (never `vim.o.encoding`); `arena.lua` delegates directly to `canvas.mode` | `tests/arcade.lua` F12 (`LC_ALL=C` child `nvim` returns `ascii` — **PASS** on 0.13.0 & 0.9.5) |
| Hollow smoke check | `scripts/arcade-smoke.sh --verify-save` uses `pcall` + `os.exit(1)` / `os.exit(0)` without `-c 'qa!'` | `tests/install.sh` Test 13 (empty dir fails non-zero — **PASS** on 0.13.0 & 0.9.5) |

### Third Pass (Retest of `ef6d83e`) — All 9 Retest Items & `tmux` Isolation Fixed

An independent QA retest of `ef6d83e` found the checkout playable but held `install.sh` and flagged 9 remaining defects (plus `tmux -f /dev/null` isolation). Every item was reproduced with a failing test first, fixed, and re-verified:

| Item | Defect & Fix Summary | Verification Test & Result |
| --- | --- | --- |
| 1 | `install.sh` & `scripts/neoquest uninstall` refused symlinks on `INSTALL_DIR`, `releases`, `.neoquest-installed`, and managed legacy dirs; prune/uninstall deletes **only** real `rel-*` dirs directly inside `releases` containing a real `.neoquest-installed` file (and removes legacy `lua`/`plugin`/`scripts`/`nvim` only when the old flat layout is positively recognised), leaving foreign files/subdirs untouched with a notice. | `tests/install.sh` Test 14 (**PASS** on 0.13.0 & 0.9.5) |
| 2 | Serialized install/update/uninstall via `$DATA_HOME/.neoquest-install.lock` (PID + `ps -o lstart=` identity, dead/unrenamed-owner recovery) acquired before ownership checks and held until after pruning; keeps both active and previous releases, never prunes the release `$BIN_PATH` points to, and rechecks `$BIN_PATH --version` before reporting success. | `tests/install.sh` Test 15 (**PASS** on 0.13.0 & 0.9.5) |
| 3 | Added installer-owned `verify_staged_release` in `install.sh`: runs the staged launcher directly via a temporary `nvim` shim in disposable `HOME`/`XDG` dirs, verifying `:NeoQuest` exists (`exists(':NeoQuest') == 2`) and the Arcade screen opens, without touching real saves. Rejects missing `plugin/neoquest.lua` and old broken packages that lie in `--self-test`. | `tests/install.sh` Test 16 (**PASS** on 0.13.0 & 0.9.5) |
| 4 | First install prepares the complete marked root (`$TMP_ROOT/init_root` containing `.neoquest-installed` and `releases/<id>`) and atomically `mv`s it into `$INSTALL_DIR`, so `SIGKILL` at any point of a first install never leaves an unmarked folder and always allows a clean retry. | `tests/install.sh` Test 17 (**PASS** on 0.13.0 & 0.9.5) |
| 5 | `store.lua` records `pid\|lstart\|hrtime:seq` (detecting PID reuse via `ps -o lstart=`), scans & unlinks `.owner.*` temp files during `remove_lock_dir`, recovers immediately from crashes before `owner` rename (`has_dead_temp_owner`), and queues failed-on-lock rounds in memory (`pending_ops`) with result-card `[s]` / 500 ms auto-retry / next-save flush so overlapping rounds are both preserved. | `tests/arcade.lua` Item 5a/5b/5c (**PASS** on 0.13.0 & 0.9.5) |
| 6 | Removed the 135 ms input-dropping suppression completely (input is never dropped). Replaced with the overrun-reset rule (`HELD_GAP_MS = 120`): keys after a solve act normally, and if the next rep overruns while every key in it was the same key continuing without a `> 120 ms` gap from the solving key, the rep resets cleanly with zero shield or combo loss. | `tests/arcade.lua` Item 6a/6b/6c/6d (80 ms taps, 18-key burst, 30/60/90 ms repeats, deliberate wrong-key miss — **PASS** on 0.13.0 & 0.9.5) |
| 7 | `session.can_open()` declines opening Arcade as a plugin when `fn.reg_recording() ~= ''` (notifying the user to finish recording first and leaving the recording active). `restore_regs()` uses `fn.setreg(r, {})` to restore previously unset registers as truly unset (`next(getreginfo(r)) == nil`). **Note:** Neovim's read-only `.` (last-insert) register cannot be written via `setreg` (`E354: Invalid register name: '.'`) and is therefore left untouched. | `tests/arcade.lua` Item 7 (**PASS** on 0.13.0 & 0.9.5) |
| 8 | Shortened Boss phase weakness descriptions (`Weak: h j k l (step inside scales)`, `Weak: w b e (leap across symbols)`, `Weak: i <Esc> (patch wyrm core)`) so all lines fit `80x24` with zero truncation across Dashboard, Arena 1.1–1.5, Boss Phases 1–3, and Map overlay. Adjusted compact small-ring inner radius and enforced a clear 1-cell space margin on both sides of centered numbers. | `tests/arcade.lua` Item 8 + re-captured `dashboard-80x24.png` & `arena-boss.png` visually inspected (**PASS** on 0.13.0 & 0.9.5) |
| 9 | Expanded 200-seed verification to cover **all 10 reps × 200 seeds × 8 drill sources = 16,000 cases** (real Neovim solutions, full BFS optimality, boss weak-spot exclusions, coach width `<= 70`) across 4 parallel `vim.v.progpath` child workers. **Root cause of `0.9.5` `E21`:** Neovim `0.9.5` ignores returning `''` from `vim.on_key`, so `xdd` during `too_small` reached the `modifiable = false` arena buffer; fixed by swapping `edit_win` to a dedicated `pause_buf` with silent `<Nop>` edit mappings while paused (**zero `E21`** on `0.9.5`). | `tests/arcade.lua` Task 3 & Item 9 (**PASS** on 0.13.0 & 0.9.5, 0 `E21`) |
| `tmux` isolation | Every `tmux` server started in `scripts/arcade-smoke.sh` and screenshot captures passes `-f /dev/null` on `new-session` (preventing user tmux config / continuum from loading) and cleans up on `EXIT`/`INT`/`TERM`. | `scripts/arcade-smoke.sh` (`80x24` & `120x35` — **PASS**, 0 lingering test tmux servers) |

### Fourth Pass (Redesign after Third QA Round on `bbd95d5`) — Lock-Free & Zero-Deletion Architecture

The third independent QA review of `bbd95d5` traced the remaining blockers to two root mechanisms — recursive file deletion and lock directories — plus burst/overrun scoring edge cases. Both mechanisms were removed completely:

- **Installer (`install.sh`, `scripts/neoquest`)**: Removed all locks, pruning, legacy cleanup, and directory deletion. Every install publishes a uniquely named folder (`releases/rel-<time>-<pid>-<random>`, reusing pinned bundled Neovim under `releases/nvim-v0.12.7-<time>-<pid>-<random>` without ever `mv`-ing onto an existing name) and atomically switches `$HOME/.local/bin/neoquest` via a symlink staged in a run-local `mktemp` directory. Never replaces a command that is not a symlink into `releases/rel-*/scripts/neoquest`, never follows symlinks at `INSTALL_DIR` or `releases`, and leaves all foreign files/symlinks untouched. `neoquest uninstall` removes only the verified command symlink and prints the program folder, its size, save locations, and exact `rm -rf` command.
- **Saves (`lua/neoquest/arcade/store.lua`, `home.lua`, `arena.lua`)**: Removed all lock files, PID checks, and `ps` calls. Replaced with an append-only JSONL journal (`neoquest_arcade.jsonl`) beside the read-only legacy `neoquest_arcade.json`. Each finished round, boss result, or settings change is appended in a single `O_APPEND` write (`offset = -1`) with a leading `\n` if needed, followed by `fsync` and short-write checking. Replay deduplicates by event `id`, orders streak days chronologically (`YYYY-MM-DD`), skips unknown event types silently and unreadable lines with a small warning (preserving bytes), and keeps working alongside corrupt legacy saves. Unsaved queued events stay visible in Dashboard numbers marked `[NOT SAVED]` and require an explicit second quit key press showing what will be lost; result cards always report each round's own XP.
- **Keys & Scoring (`lua/neoquest/arcade/arena.lua`, `battle.lua`)**: Removed `drain_typeahead` and all gameplay input dropping (including bursts, flushing `curswant` via `winrestview` between synchronous burst solves). Held-key overruns keep all pressed keys in `total_keys`, disqualify crit on that rep (`no_crit = true`), preserve shield & combo, and in boss fights refund only continuous held-chain keys back to the pre-chain `charge_keys` (breaking the chain with a different key or `> 120 ms` gap charges the boss normally).

#### Line Counts (`bbd95d5` -> Redesign)

| File | Before (`bbd95d5`) | After | Delta |
| --- | ---: | ---: | ---: |
| `install.sh` | 490 | 349 | -141 |
| `scripts/neoquest` | 266 | 173 | -93 |
| `lua/neoquest/arcade/store.lua` | 754 | 679 | -75 |
| **Total** | **1510** | **1201** | **-309 (-20.5%)** |

#### Third QA Round Findings (`bbd95d5`) & New Stress Tests

| Finding / Requirement | Resolution | Verification Test & Result |
| --- | --- | --- |
| F1: Lock symlinks deleted unrelated files | All lock code removed from `install.sh`, `scripts/neoquest`, and `store.lua` | `tests/install.sh` Test 10 + `tests/arcade.lua` Finding 1 (**PASS** on 0.13.0 & 0.9.5) |
| F2: Legacy cleanup deleted unrelated user files | All legacy cleanup & directory deletion removed | `tests/install.sh` Test 10 (**PASS** on 0.13.0 & 0.9.5) |
| F3: Completed round lost silently on quit | Dashboard shows queued rounds marked `[NOT SAVED]`; leaving with queued events requires a second quit press showing what will be lost; `[s]` retries save | `tests/arcade.lua` Task 6 Finding 3 (**PASS** on 0.13.0 & 0.9.5) |
| F4: Live `ef6d83e` writer could be evicted | Legacy `neoquest_arcade.json` is read-only; new code appends only to `neoquest_arcade.jsonl` so both coexist with zero loss | `tests/arcade.lua` Task 2 Finding 4 (`ef6d83e` + new concurrent writers — **PASS** on 0.13.0 & 0.9.5) |
| F5: Overrun erased keys, granted full crits, bursts dropped input | Removed `drain_typeahead` and input dropping; flushed `curswant` on burst rep transitions; held-key overruns keep `total_keys`, disable crit, and refund only continuous held boss charge | `tests/arcade.lua` Task 4 C1–C7 (8-j burst, 15-j+k, boss 11-l+jjh, boss broken chain via diff key & >120ms gap — **PASS** on 0.13.0 & 0.9.5) |
| F6: Preserved foreign files blocked reinstall after uninstall | Unmarked `INSTALL_DIR` is allowed (only adds new unique `releases/rel-*`); `uninstall` removes only symlink | `tests/install.sh` Test 9 & Test 10 (**PASS** on 0.13.0 & 0.9.5) |
| F7: Retry misreported XP as queued sum | `save_round` / `save_boss` always return that round's own XP | `tests/arcade.lua` Task 2 Finding 7 (**PASS** on 0.13.0 & 0.9.5) |
| F8: Last-insert register `.` changes in plugin mode | **Accepted limitation** (Neovim's read-only `.` register raises `E354` on `setreg`); documented in spec, `USER_GUIDE.md`, and audit | Documented |
| Foreign tree + symlinks at every managed path | Byte-identical across install, update, failed install, and uninstall | `tests/install.sh` Test 10 (**PASS** on 0.13.0 & 0.9.5) |
| 3 overlapping installs + random `SIGKILL` | Always preserves a runnable command when one existed; fresh `SIGKILL` allows clean retry | `tests/install.sh` Test 11 (**PASS** on 0.13.0 & 0.9.5) |
| 8 processes × 50 rounds = 400 rounds | Lock-free `O_APPEND` single write + `fsync` yields exact 400 clears, 0 bad lines | `tests/arcade.lua` Task 2 8×50 (**PASS** on 0.13.0 & 0.9.5) |
| `SIGKILL` during writing | Loses at most the round being written; subsequent writes recover cleanly | `tests/arcade.lua` Task 2 SIGKILL (**PASS** on 0.13.0 & 0.9.5) |
| 10,000-round load time `< 100 ms` | Measured **16.1 ms** on Neovim `0.13.0` and **15.3 ms** on Neovim `0.9.5` | `tests/arcade.lua` Task 2 10k benchmark (**PASS** on 0.13.0 & 0.9.5) |

### Fifth Pass (Fourth QA Round on `35880bc`) — Final Targeted Fixes & Accepted Limitations

The fourth independent QA review of `35880bc` confirmed the lock-free installer and JSONL journal redesign worked and reported 5 remaining items to fix plus 2 accepted known limitations:

| Finding | Fix Summary | Verification Test & Result |
| --- | --- | --- |
| F3: Concurrent partial write joined onto intact event | `store.lua` always writes `"\n" .. json .. "\n"` in a single `O_APPEND` `write(2)` call without pre-checking the last byte; `load()` skips empty lines | `tests/arcade.lua` Task 2 Finding 3 (**PASS** on `0.13.0` & `0.9.5`) |
| F4: `:q` / `:q!` / `:qa` / `:wq` / `ZZ` / `ZQ` / `<C-w>c` / window close bypassed unsaved confirmation | Shared `session.attach_quit_guard` + `discard_armed` guard wired into Dashboard, Result Card, Arena, and `pause_buf` plus `WinClosed` Dashboard reopen with warning; 2nd attempt leaves cleanly in both standalone and plugin modes | `tests/arcade.lua` Task 6 Finding 4a–4f (**PASS** on `0.13.0` & `0.9.5`) |
| F5: Appending past `MAX_JOURNAL_SIZE` (64 MiB) reported success while `load()` skipped the file | `store.lua` checks `fstat.size + #payload > MAX_JOURNAL_SIZE` before appending, refuses with `'file_too_large'`, keeps event queued, and reports not saved | `tests/arcade.lua` Task 2 Finding 5 (**PASS** on `0.13.0` & `0.9.5`) |
| F6: Updating with system `nvim` dropped link to existing bundled `nvim` | `install.sh` always links an existing runnable pinned bundled Neovim into new releases even when system `nvim` is used; `scripts/neoquest` error includes the exact `curl -fsSL ... install.sh \| sh` reinstall command | `tests/install.sh` Test 14 (**PASS** on `0.13.0` & `0.9.5`) |
| F7: Partial boss hold charged the boss before overrun | `arena.lua` tracks held-chain keys in a FIFO `pending_queue`; continuous hold keys carried over from the previous solve never charge the boss (including partial holds ending before overrun) while still counting in `total_keys` | `tests/arcade.lua` Task 4 C5b Finding 7 (**PASS** on `0.13.0` & `0.9.5`) |

#### Accepted Known Limitations

- **Save path symlinks (4th QA Finding 1)**: The journal path follows a symlink because users legitimately symlink their XDG data folders; the game only appends.
- **TOCTOU command replacement during final swap (4th QA Finding 2)**: A foreign file appearing at `$HOME/.local/bin/neoquest` in the instant between the ownership check and the atomic symlink rename is accepted as an unpreventable POSIX filesystem race.
- **Read-only last-insert register `.` (3rd QA Finding 8)**: Neovim does not allow writing the read-only `.` register via `setreg` (`E354`), so edits made in plugin mode remain in `.`.

### Part 2 Visual Upgrades

- **Solid 2×2 quadrant-block rings** with value & goal centered inside each ring and clearly visible unfilled track (`NO_COLOR` uses `░` track for non-color distinction).
- **Bold interpolated 2×2 quadrant-block line charts** with left Y-axis min/max labels and baseline (no dashed look).
- **Dynamic wide-layout height fill**: expands rings and charts to fill available terminal height with zero empty void below Weak Spot while keeping exact 80×24 fit.
- **Hidden Neovim ruler, `showcmd`, `showmode`, and `laststatus`** while Arcade is active, fully restored on exit (verified in 10× open/close leak check).
- **Stronger Arena feedback**: larger 4-row enemy & Null Wyrm sprites, visible hurt & KO poses, bold full-width `★ ★ CRIT 15! ★ ★` and `⚡ PHASE` banners (`230 ms` <= `250 ms` limit, static words when motion is off, clean `80x24` layout).

## Completion Conditions vs Evidence

| # | Spec Completion Condition | Command / Evidence | Result & Limits |
| --- | --- | --- | --- |
| 1 | Fresh user data dir, no `nvim` on PATH: install and play 1.1 | `make test-install` (Tests 1–13 on Nvim `0.13.0` & `0.9.5`) + `scripts/arcade-smoke.sh` | **PASS locally.** Bundled Neovim tarball in `tests/install.sh` uses local `file://` archives; live GitHub download of `install.sh` from `master` requires merge to public `master`. |
| 2 | Every exercise's official solution runs in real Neovim and hits par (plus BFS optimality) | `make test-arcade` on Nvim `0.13.0` and `0.9.5` (all 200 seeds × 10 reps × 8 sources = 16,000 real Neovim solutions + full BFS optimality + boss weak-spot exclusions + seed-42 full-slot regression) | **PASS** on both `0.13.0` and `0.9.5` (0 `E21` messages). |
| 3 | Real terminal playthrough from first launch through 1.1–1.5, Boss win, and Dashboard | `scripts/arcade-smoke.sh` (`80x24` and `120x35`, isolated with `tmux -f /dev/null`, non-hollow `--verify-save` exit gate) | **PASS** at both `80x24` and `120x35`. |
| 4 | Screenshots for all 3 graphics modes and both sizes, inspected visually | `docs/proof/arcade/*.png` (re-captured `dashboard-80x24.png` & `arena-boss.png` after Item 8 fixes with `tmux -f /dev/null`, visually inspected) | **PASS.** Dashboard screenshots use **invented sample practice data**. |
| 5 | All existing tests pass | `make test && make test-engineering && make test-forge` | **PASS** (151 plenary specs + engineering + forge + 2700 signed arithmetic cases). |
| 6 | Playtest gate before Chapters 2–8 | Lock-free installer & JSONL journal redesign complete; all QA findings closed with regression tests | **Ready for final sign-off and user playtest.** |

## Screenshots

> **Caption note:** All Dashboard screenshots below use **invented sample practice data** (15 rounds of 1.1, 1 round each of 1.2 & 1.3, 4-day streak) so the rings, history curves, and weak-spot card are demonstrated clearly.

- [Dashboard — Wide 116×34 (`full` truecolor)](proof/arcade/dashboard-wide.png)
- [Dashboard — Compact 80×24 (`full` truecolor)](proof/arcade/dashboard-80x24.png)
- [Dashboard — 104×30 (`256`-color)](proof/arcade/dashboard-256.png)
- [Dashboard — Compact 80×24 (`ascii` mode)](proof/arcade/dashboard-ascii.png)
- [Arena — Lesson 1.1 CRIT (`96x26`)](proof/arcade/arena-1-1-crit.png)
- [Arena — Boss: Null Wyrm Phase 1 (`100x28`)](proof/arcade/arena-boss.png)

## Final Verification Run Results

- `shellcheck install.sh scripts/neoquest scripts/arcade-smoke.sh tests/install.sh` — **PASS** (0 warnings, 0 errors)
- `make test` — **PASS** (151/151 specs)
- `make test-engineering` — **PASS**
- `make test-forge` — **PASS**
- `make test-arcade` (Neovim `0.13.0`) — **PASS** (all 16,000 drill cases, 10k load in 17.7 ms, 8×50=400, SIGKILL, ef6d83e+new, 4th QA F3/F4/F5/F7)
- `make NVIM=.../v0.9.5/bin/nvim test-arcade` (Neovim `0.9.5`) — **PASS** (all 16,000 drill cases, 10k load in 15.2 ms, 0 `E21`)
- `make test-install` (Neovim `0.13.0` & `0.9.5`, Tests 1–14) — **PASS**
- `scripts/arcade-smoke.sh` (`80x24` and `120x35`, `tmux -f /dev/null`) — **PASS**

## Environments Not Tested

- **Linux (`x86_64` and `arm64`, glibc and musl/Alpine)**: `v0.12.7` SHA-256 values are pinned from upstream releases and unrunnable-binary handling is tested via simulation in `tests/install.sh` Test 4; no live Linux container was run locally (covered by GitHub Actions `ubuntu-latest` matrix once pushed).
- **macOS `x86_64` (Intel)**: Tested on macOS `arm64` only.
- **Live public network `curl | sh` download**: Requires merging this branch to public `master` first; installer paths were tested offline via `file://` archives.
- **Native Windows / WSL**: Native Windows is out of scope per spec; WSL was not tested.
- **Physical terminal emulators beyond `tmux` & physical OS keyboard autorepeat**: Verified via `tmux -f /dev/null`, bursts, and timed 30/35/60/80/90 ms repeat tests; raw Terminal.app, Linux VT (`TERM=linux`), and hardware keyboard repeat were not tested.

## Coordinator check after b18137b

- `make test-arcade` failed in a UTF-8 terminal: the 80x24 dashboard no longer showed percentages, and the test only passed where the locale selected ASCII mode. Compact titles now carry the percent and goal, and the dashboard test runs in `ascii`, `256` and `full`. `dashboard-80x24.png` predates this title change.
- On Neovim 0.9.5 the suite failed at changing lines with impossible type errors. It passed 3 of 3 with the JIT off. Arcade modules now turn the JIT off for themselves on 0.9 only. Afterwards 0.9.5 passed 5 of 5 and 0.13.0 passed 2 of 2, in both C and UTF-8 locales.
- Confirmed in a real terminal: with an unwritable save folder, `:q` warns and stays, and `s` saves the round once after permissions return.

## Beginner playtest, 2026-12-26

Gemini 4 Neon played from an empty save to the boss win at 80x24 and 160x45 with real keys, including wrong keys, a mid-lesson quit and one boss loss. No blocker was found. Two findings were fixed before merging, each with a regression test:

- A stray edit on another line silently blocked the rep. The coach now says what changed and to press `u`.
- Weak-spot drills overwrote the lesson's fewest keys and history. They now keep XP, skill samples and practice time only. Drill rounds saved by earlier builds are not marked, so they stay in lesson records.

Still open, by expected gain in fun: hide exact answers in later reps, vary the words in boss phase 3, mix keys in weak-spot drills, let short lessons reach the weak-spot threshold (five samples), centre the arena on wide screens, and buffer extra keys between reps.

## Release check, 2026-12-26

GPT-6.3 Astra tested independently: clean Ubuntu 22.04 (arm64, emulated amd64) and Debian 12 (arm64) containers installed the bundled Neovim as a normal user, played lesson 1.1 with real keys and kept progress after reopening. No blocker. Fixed before release:

- Neovim 0.13 could stop at an E1568 "Press ENTER" prompt when the terminal answered slowly. The launcher now sets `NVIM_NOTTYFAST`.
- An installer cut off mid-download now runs nothing and fails.
- RPG mission text no longer shows the buffer behind it, and `q` on the standalone RPG dashboard leaves the game.
- `neoquest uninstall` prints the right RPG save path, and several README statements were corrected.

Known: on Alpine the installer stops with a clear message but leaves two empty folders, `~/.local/bin` and `~/.local/share`.
