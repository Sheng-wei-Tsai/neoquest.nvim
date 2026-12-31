# NeoQuest Engineering
Separate opt-in Neovim terminal adventure. Offline English lessons with hands-on coding, algorithm reasoning, systems design and safe agent workflows. Daily practice and a persistent collectible shelf. Keep existing Vim missions intact.
Readiness rubric before implementation (100 points). 20 curriculum progression and accuracy, 20 interactive practice and feedback, 15 daily progression and collection, 15 persistence and safety, 15 terminal usability, 15 regression and release evidence. Require >85 plus passing existing tests, no known data loss or untrusted code execution and a playable terminal journey. Withhold points for unverified environments.

## Phase 2 · Forge

Neon implements a restricted expression interpreter, 15 labs and the terminal game. Codex integrates the shared save, optional local review and evidence. Unlock two branches after the first boss. Converge on the final agent boss. Preserve old progress and never execute player input as host code. Test against independently written answers, cross-day review, UI actions, bad saves and asynchronous failures. Keep the Phase 1 rubric and >85 gate.

## Phase 3 · Arcade

> **For agentic workers:** work task by task, in order, ticking the checkboxes. If you have the superpowers skills, use superpowers:executing-plans.

**Goal:** A beginner installs NeoQuest with one command in any macOS or Linux terminal and learns real Vim through battles, with a good-looking terminal dashboard.

**Architecture:** New code lives in `lua/neoquest/arcade/`. Game rules are pure functions with no UI. The arena observes a real Neovim buffer and feeds events to them. Existing campaigns are untouched.

**Tech stack:** Lua, stock Neovim API, POSIX sh. No new runtime dependency.

**Spec:** `docs/superpowers/specs/2026-12-25-arcade-design.md`. Read it first. Its numbers and "絕對不能發生" list are binding.

### Global constraints

- Works on Neovim 0.9.5 and later. On 0.9 `vim.on_key` has no `typed` argument, so count `typed` when present and non-empty, otherwise `key`.
- Never emulate Vim. Goals are checked against real buffer text, cursor and mode.
- Never modify `progress.json`, `neoquest_learn.json` or user editor config.
- `:NeoQuest` and all existing subcommands keep their behaviour. Existing tests must not be weakened.
- Game text is short plain English, like the rest of the game. Write original exercises. Do not copy Vimified text or exercises.
- No network access in the game. Only `install.sh` downloads.
- Define both `gui` and `cterm` colours for every highlight.
- Do not push, open a PR, publish a release or merge into `master`.

### Review focus

- Fast typing or a held `j` when a rep ends: leftover keys must not count against the next rep (Task 4).
- `:q`, `ZZ`, `<C-c>` or closing the window mid-round: return home, save nothing, leave no stray autocmds or key listeners (Task 4).
- Resizing below 80x24 mid-round and back: the round survives (Task 4).
- Two terminals finishing rounds: both rounds are kept (Task 2).
- Interrupted or corrupted download: the installed version still runs (Task 7).

### Files

| File | Responsibility |
| --- | --- |
| `lua/neoquest/arcade/init.lua` | `open()`: first run goes to lesson 1.1, otherwise home |
| `lua/neoquest/arcade/store.lua` | Safe save, round recording, derived stats |
| `lua/neoquest/arcade/battle.lua` | Pure combat rules |
| `lua/neoquest/arcade/drills.lua` | Chapter 1 lessons, rep generators, boss phases |
| `lua/neoquest/arcade/arena.lua` | Battle screen around the real edit buffer |
| `lua/neoquest/arcade/canvas.lua` | Graphics mode, braille rings and line charts |
| `lua/neoquest/arcade/home.lua` | Dashboard |
| `install.sh`, `scripts/neoquest` | Install and launch |
| `tests/arcade.lua` | Headless tests, same style as `tests/forge.lua` |
| `scripts/arcade-smoke.sh` | Real-terminal playthrough using tmux |

### Task 1: Baseline

- [x] Merge local `master` into this branch. `lua/neoquest/learn.lua` conflicts on one home-screen subtitle: keep master's "New to Vim? Press v" line and keep all Forge behaviour. Check that no key is bound twice on that screen.
- [x] Run `make test && make test-engineering && make test-forge`. All must pass before continuing. Report any failure that already exists on `master`.
- [x] Add `make test-arcade`, isolated like `test-forge`, and add it to `.github/workflows/test.yml`. Commit.

### Task 2: Store

**Produces:**

- `store.load() -> state, err`. `err` is `nil`, `"corrupt"` or `"newer"`; state is always usable.
- `store.update(fn) -> state, ok`. Reloads from disk, applies `fn(state)`, writes atomically. Never writes over a corrupt or newer file.
- `store.record_round(state, r)`, where `r = {lesson, ms, keys, crits, kills, reps = {{skill, ok}}, day}`.
- `store.record_boss(state, {boss, won, shield, day})`
- `store.unlocked(state, lesson_id) -> boolean`, `store.level(xp) -> integer` = `floor(sqrt(xp / 50)) + 1`
- `store.weak_spot(state) -> skill|nil, pct|nil`

Save shape: `{version=1, xp, streak, best_streak, last_day, onboarded, settings={graphics="auto", motion=true}, lessons={[id]={clears, sum_ms, sum_keys, best_ms, fewest_keys, rounds={...last 50}}}, skills={[skill]={...last 30 booleans}}, bosses={[id]={wins, best_shield}}}`.
Follow the safe-write approach in `learn.lua` (`load_state`, `write_state`): temp file, fsync, rename. Use a lock directory with stale-lock recovery so two processes cannot lose a round.

- [x] Write failing tests:
  - A round with 4 crits and 3 kills gives `50 + 20 + 15 = 85` XP.
  - First boss win gives 200 XP, the second gives 50, a loss gives 0.
  - Same-day rounds keep the streak at 1, the next local day gives 2, a gap gives 1. Include a month boundary.
  - 60 rounds keep 50 in `rounds` while `clears`, `sum_ms` and `sum_keys` still cover all 60.
  - 1.2 is locked until 1.1 has a clear. The boss needs all five.
  - `weak_spot` ignores a skill with 4 samples and returns `nil` when everything is 100%.
  - Truncated JSON, an empty file, wrong field types and `version=2` leave the file byte-for-byte unchanged.
  - Two separate `nvim` processes recording at once keep both rounds.
- [x] See them fail, implement, see them pass, commit.

### Task 3: Battle rules and lessons

**Produces:**

- `battle.new(kind, phases?) -> b`, `kind` is `"lesson"` or `"boss"`
- `battle.start_rep(b, par)`
- `battle.apply(b, ev) -> effects`. `ev` is `{type="key"}` or `{type="solve", keys=n}`. Effects are a list of `{type="hit"|"crit"|"kill"|"miss"|"shield"|"refill"|"phase"|"win"|"lose", value=n}`.
- `drills.lessons`, `drills.boss`, `drills.rep(source_id, n, seed) -> {lines, cursor, goal={lines?|cursor?}, mode="n", skill, par, solution, coach}`. Each lesson also has `goal_seconds`; its key goal is the sum of its ten pars.

Rules: values in the spec's 戰鬥規則. The current rep counts toward the combo threshold. In a lesson, a miss fires when keys exceed `2 * par + 6`. In a boss fight only the charge rule (`par + 8`) costs shield.

- [x] Write failing tests:
  - Ten crits in a row: damages are `15,15,20,20,20,25,25,25,25,25`; the enemy has 30 HP, overkill is not carried, giving 5 kills.
  - A miss resets combo and costs one shield. The third miss in a lesson emits `refill` and never `lose`.
  - Boss at 135 HP hit for 25 stops at 130 and emits `phase`.
  - Boss charge emits `shield` at exactly `par + 8` unsolved keys, then restarts. Phase change heals one, capped at 3.
  - For 200 seeds of every lesson and boss phase: running `solution` through a real Neovim buffer reaches the goal in Normal mode, uses exactly `par` keys, and the start does not already satisfy the goal.
  - No shorter solution exists using keys taught so far. Breadth-first search over movement reps, up to `par - 1`.
  - Reps 1-3 of lesson 1.1 only need `j`. Rep 1 has par 1.
  - Boss phases need `hjkl`, then `w b e`, then `i <Esc>`, with the phase skill required to reach par.
- [x] See them fail, implement, see them pass, commit.

### Task 4: Arena

**Produces:** `arena.play(id, {on_exit=function(result|nil)})` for a lesson id or `"boss1"`.

Layout: status row on top (lesson, rep n/10, combo, shield), enemy with HP bar, the real edit buffer in the middle, one coach line at the bottom with the next useful key. The target is marked in the buffer with an extmark and also named in the coach line. Text-edit reps show the wanted result beside the buffer.

- Lessons show no clock. The result card shows time and keys afterwards.
- Hit effects last at most 250 ms and never block input. With motion off they become a static word such as `CRIT 15`.
- Use a fresh scratch buffer per rep so undo cannot cross reps. On a new rep, drop typed-ahead keys.
- `?` shows the full solution without penalty. Arrow keys and mouse are disabled and name the Vim key instead.
- `Q`, `:q`, `:q!`, `:wq` and `ZZ` leave the arena. `<C-c>` acts like Esc or leaves cleanly. The coach line always shows how to leave.
- Restore every option, mapping, autocmd, `on_key` handler and timer on exit, including after an error. In plugin use, the player's windows and buffers must be exactly as before.

- [x] Write failing headless tests for: a full 1.1 round recorded once; exit mid-round records nothing; each quit command; leftover keys after a solve; `u` after a solve; resize to 60x20 and back; ten open/close cycles leaving the window, buffer, autocmd and option counts unchanged.
- [x] See them fail, implement, see them pass, commit.
- [x] Play 1.1 and the boss by hand in tmux. Fix anything confusing before going on.

### Task 5: Canvas

**Produces:**

- `canvas.mode(settings, env) -> "full"|"256"|"ascii", colour:boolean`. `NEOQUEST_GRAPHICS` overrides settings, settings override detection. `NO_COLOR` turns colour off.
- `canvas.ring(pct, cols, rows, stops, mode) -> {lines, spans}`
- `canvas.line(values, cols, rows, stops, mode) -> {lines, spans}`. `spans` are byte ranges `{row, start_col, end_col, hl}`.

Braille dots are 2x4 per cell, which is close to square, so rings are drawn on a dot grid. Rings start at 12 o'clock, run clockwise and show the unfilled track. ASCII mode returns a labelled bar.

- [x] Write failing tests: every row has the requested display width; 0, 50 and 100 percent fill none, the right half and all of the ring; values are clamped outside 0-100; charts accept 0, 1, 20 and all-equal values; ASCII output has only bytes 32-126; spans fall on UTF-8 character boundaries; the mode table in the spec.
- [x] See them fail, implement, see them pass, commit.

### Task 6: Dashboard

**Consumes:** `store`, `canvas`, `arena.play`. **Produces:** `home.open()`.

Follow the approved layout: header with level and streak, Continue, three rings, two charts with averages, weak spot. Ring colours: blue, purple to magenta, orange to red. Charts are green. Continue has the strongest emphasis. Rings and charts fill once in at most 600 ms, and any key finishes the animation at once.

Keys: `j/k` move, `Enter` run, `h/l` lesson, `g` graphics, `m` motion, `c` chapter list, `q` quit. Show them in a footer. The weak spot starts a 10-rep drill of that skill, recorded under the lesson that teaches it.

- [x] Write failing tests: fresh state shows invitations and no invented numbers; 82 s best with a 20 s goal draws 24%; no line exceeds the window at 80x24, 100x30 and 200x50; 80x24 shows Continue, all metrics, weak spot and footer without scrolling; 79x23 shows the resize message; a corrupt save shows a warning and stays playable; Continue targets the first uncleared lesson, then the boss, then the weak spot.
- [x] See them fail, implement, see them pass, commit.
- [x] Add `:NeoQuest arcade` in `init.lua` and to completion in `plugin/neoquest.lua`.

### Task 7: Launcher and installer

- [x] `scripts/neoquest`: route `""`, `learn`, `vim`, `uninstall`, `--version` and `--help`. Unknown words print help and exit 2. It must work through a symlink. Use system `nvim` when it is 0.9 or later, otherwise the bundled one. Keep the current `-u NONE -i NONE -n --noplugin` isolation and save location.
- [x] `install.sh`, POSIX sh, no sudo. Program files go in `${XDG_DATA_HOME:-$HOME/.local/share}/neoquest`, the command in `$HOME/.local/bin/neoquest`. Refuse to replace a command it did not create. If the bin folder is not on PATH, print the line to add and do not edit shell files.
- [x] Download game files as a tarball of `NEOQUEST_REF` (default `master`) from the public repo. `NEOQUEST_SOURCE_URL` overrides it for tests. Support `curl` or `wget`. Stage in a temp folder, check that it launches, then swap. Any failure keeps the old version.
- [x] Pin Neovim v0.12.7 from `https://github.com/neovim/neovim/releases/download/v0.12.7/<file>` with these SHA-256 values:

```text
465d836c7a5bf950f026c4f2debc4764f5699a26e56f431da098bcbbfeab2c70  nvim-macos-arm64.tar.gz
1a50e1483158dd5a12e7ebdbdef194848950e25589e948ddfa00ec02fd49c7b5  nvim-macos-x86_64.tar.gz
30a7b798b35426f6d3197c6b780f6f3860125c14f8cc12d10df1d43e60aee4eb  nvim-linux-arm64.tar.gz
bb488a65a18b75c4bf35f128ac91b962eab845ba0e89685f33609b70f6090a12  nvim-linux-x86_64.tar.gz
```

- [x] If the bundled Neovim cannot run, such as on musl or old glibc, say so and suggest the system package. Do not leave a broken command behind.
- [x] `uninstall` deletes only folders the installer marked as its own, and prints where saves remain.
- [x] `tests/install.sh`, run by `make test-install`, using temp HOME folders and local `file://` sources: fresh install without `nvim` on PATH; reuse of system `nvim`; bad checksum; interrupted download; update; paths with spaces; uninstall keeps saves. `shellcheck` passes on all shell files. Commit.

### Task 8: Proof

- [x] `scripts/arcade-smoke.sh`: in tmux with a temp HOME, send real keys through first launch, lessons 1.1-1.5, boss win and dashboard. Solutions come from `drills`, not hard-coded screens. Exit non-zero on failure. Run it at 80x24 and 120x35.
- [x] Save screenshots of real terminal output under `docs/proof/arcade/`: dashboard at 80x24 and wide, `256` and `ascii` modes, a crit in 1.1, and the boss. Use invented practice data and say so in the caption. Look at every image and fix misalignment.
- [x] Update README: put the one-line install first and note that it works only once this is on the public `master`. Add Arcade to the user guide.
- [x] Write `docs/ARCADE_AUDIT.md`: each completion condition in the spec with command, result and limits. List environments not tested.
- [x] Run every test target and `shellcheck` one last time. Commit. Report the SHA, results, screenshots and anything unfinished.

## Phase 7 · Eight chapters and launch

**Goal:** Arcade teaches 34 topics in eight chapters, each ending in a boss, in any macOS or Linux terminal. People new to Vim can start without help. Reaching v1.0 ends feature work.

**State on 2026-12-31:** Chapter 1 of 8 is playable, with 5 topics and one boss. Duel is a beta for two players on the same Wi-Fi. Version 0.9.0 (Beta) is tagged, and the `stable` branch starts at that tag.

**Architecture:** Each chapter becomes one file that holds only content. The arena, coach, dashboard, saves and Duel read chapters from a registry and name no lesson themselves. Authors write the starting text, the cursor and the solution keys. A script runs those keys in real Neovim to work out the goal and par, so a chapter cannot teach a command wrongly.

### Rules for every ticket

- Claude Opus 5.6 at medium effort builds every ticket. Someone other than the builder reviews the diff and the test output. At most two tickets run at once.
- One ticket, one branch. Change only the listed files. If another file has to change, stop and say so.
- The Phase 3 global constraints still apply, except the Neovim minimum (see Decisions).
- Vim RPG, Engineering and The Forge are frozen: bug fixes only.
- Before handing over, run `make link`, `make test`, `make test-engineering`, `make test-forge`, `make test-arcade`, `make test-install`, `make test-deck` and `make test-duel`. If play changed, also run `scripts/arcade-smoke.sh` in a real terminal.
- Report the commit, test results, a screenshot of anything visible, and what is unfinished.
- Do not push, merge, tag, publish or turn on GitHub Pages. The owner does that.

### Order

| Step | Tickets | Starts when |
| --- | --- | --- |
| 1 | NQ-20 and NQ-01, then NQ-11 and NQ-10 | Now. They change different files. |
| 2 | NQ-21 and NQ-30 | NQ-20 and NQ-11 are merged |
| 2 | NQ-02, then NQ-03, then NQ-04 | NQ-01 is merged |
| 3 | NQ-12, then NQ-22, the pilot chapter | NQ-21 is merged |
| Gate A | The owner plays Chapter 2 and says it is fun | Approved 2027-01-01 |
| 4 | NQ-13 and NQ-14 | Gate A is passed |
| 5 | NQ-23 to NQ-28, two at a time | NQ-13 and NQ-14 are merged |
| 6 | NQ-29 | Chapters 2 to 8 are merged |
| Gate B | v1.0: 34 topics, 8 bosses, NQ-31 passed, release approved | NQ-29 is merged |
| 7 | NQ-05 | v1.0 is out |

NQ-31 (real people) can start now with Chapter 1 and Duel.

### Decisions

1. **Neovim 0.10 is the Arcade minimum (approved 2026-12-31).** Before 0.10, `vim.on_key` cannot tell typed keys from replayed ones, so lessons on `.`, macros, `s` and `D` would show wrong key counts. People who use the installer get the bundled 0.12.7. Plugin users on 0.9 keep Vim RPG but lose Arcade. NQ-11 and NQ-21 make the change.
2. **Expedition mode comes after Chapters 3 to 8 (approved 2027-01-01).** Chapter 2 needed no change to the engine, so adding the mode later costs no more.

### NQ-10 · Remove dead ends and outdated instructions

Files: `lua/neoquest/init.lua`, `plugin/neoquest.lua`, `tests/neoquest/`, `AGENTS.md` (new), `CLAUDE.md`, `docs/design/`.

- [ ] `:NeoQuest battle` opens Duel. `leaderboard` and `login` are removed from the commands and from completion. All three only say "coming in Phase 10" today (`init.lua:103-113`).
- [ ] A short `AGENTS.md` covers the four modes, the file map, the test commands, the frozen modes and the owner's language and approval rules.
- [ ] `CLAUDE.md` points to `AGENTS.md`. Its 500 lines describe only Vim RPG and still say "No multiplayer". Move that text to `docs/design/vim-rpg.md`; do not delete it.

### NQ-11 · Install only approved releases

Files: `install.sh`, `scripts/neoquest`, `tests/install.sh`, `.gitattributes` (new), `.github/workflows/test.yml`.

- [ ] The installer downloads the `stable` branch by default. Today it downloads `master`, so every push reaches new players at once (`install.sh:11`). The owner moves `stable` forward for each release. `NEOQUEST_REF` can still select another branch for testing.
- [ ] `docs/` and `tests/` are left out of the source archive. The game download drops from 4.25 MB to 0.4 MB or less, starting with the first release that includes this change.
- [ ] The installer and launcher use the bundled Neovim when the system one is older than 0.10, and CI runs the Arcade tests on 0.10 and stable.

### NQ-12 · Keep the player's keys inside the game

Files: `session.lua`, `arena.lua`, `home.lua`, `duel.lua` and `editbox.lua` in `lua/neoquest/arcade/`, plus `tests/arcade/focus.lua` (new) and `docs/USER_GUIDE.md`.

When NeoQuest runs as a plugin, the player's files are open behind the game. Since 0.9.0, keys such as `<C-w>w`, `gt` and `<C-o>` could send the next keys into one of them.

- [ ] While Arcade or Duel is open, no key changes a file of the player or leaves the game, except the keys that close it. This covers windows, tabs, buffers, marks, the jump list and the command-line window.
- [ ] After a blocked key the exercise goes on where it was, with no error text on the screen.
- [ ] `:q`, `ZZ`, `ZQ`, `<C-w>c` and `<C-w>q` still leave the game.
- [ ] After the game, the player's windows, tabs, cursor positions, jump list and unsaved changes are the same as before.

### NQ-13 · Long texts and clear goals

Files: `arena.lua`, `editbox.lua` and `home.lua` in `lua/neoquest/arcade/`, plus `tests/arcade/long_text.lua` (new) and `tests/arcade/enemies.lua` (new).

- [ ] The edit window shows at most 8 lines on every screen, and `<C-d>` and `<C-u>` always move 4, so an exercise has one answer. Today the distance depends on the size of the terminal.
- [ ] The screen names every line to add or remove, also when they are not next to each other. On a wide screen the title says which lines have to go.
- [ ] An exercise can have a `task`, such as "Find the lantern". It is shown when the coach text is hidden, and the title then keeps the line number of the target to itself.
- [ ] The lesson list is complete at 80 columns when a lesson lists keys such as `gg G <C-d> <C-u>`.
- [ ] A chapter can have its own small enemies. Without them the arena uses the six it has today.

### NQ-14 · Tools for writing chapters

Files: `scripts/check-chapter.lua`, `scripts/shorter-ways.lua` (new), `lua/neoquest/arcade/drills.lua`, `lua/neoquest/arcade/chapters/`, `tests/arcade/play.lua` (new, replaces `tests/arcade/ch02.lua`), `tests/arcade.lua`, `AGENTS.md`.

- [ ] A boss can list fixed exercises for each phase. The code that picks them is in `drills.lua`, and Chapter 2 plays exactly as before.
- [ ] `check-chapter.lua --write` also fills in the exercises of the boss, and the checker knows every rule below that can be checked without playing.
- [ ] `scripts/shorter-ways.lua` looks in real Neovim for a way to solve an exercise with fewer keys than par, with the commands taught so far.
- [ ] One test plays every chapter with fixed exercises. A new chapter needs no test file.
- [ ] The held-key tests do not depend on the speed of the computer.

### NQ-20 · Separate chapters from the engine

Files: `lua/neoquest/arcade/`, `scripts/gen-deck.lua`, `scripts/check-chapter.lua` (new), `tests/arcade.lua`, `tests/arcade/` (new), `Makefile`. Players should see no change.

```lua
-- lua/neoquest/arcade/chapters/ch02.lua
return {
  id = 2,
  name = 'Cut and Copy',
  lessons = {
    {
      id = '2.1', name = 'Copy a Line', desc = 'Copy with yy and paste with p',
      skills = { 'yy', 'p' }, goal_seconds = 20, goal_keys = 25,
      reps = {
        { lines = { 'one', 'two' }, cursor = { 1, 0 }, solution = 'yyp', skill = 'yy',
          coach = 'yy copies the line. p puts it below.' },
      },
    },
  },
  boss = { id = 'boss2', name = '...', hp = 200, phases = { 130, 65 }, phase_skills = {}, art = {} },
}
```

A lesson has either a fixed `reps` list or a `rep(n, rng, skill)` function. Chapter 1 keeps its generators as `rep`. `scripts/check-chapter.lua` fills in `goal` and `par`.

- [ ] The registry finds `ch01.lua` to `ch08.lua` by itself, so adding a chapter edits no shared file.
- [ ] Regenerating the Duel deck leaves `link/internal/deck/deck.json` identical byte for byte, so no new helper release is needed.
- [ ] No lesson id, boss name or "Chapter 1" text is left in the engine files, apart from the `boss1` default that old saves need (`store.lua:306,666`).
- [ ] A sample chapter in the tests, added as one file, can be played, saved, unlocked and seen on the dashboard.
- [ ] A player with 34 cleared lessons can start a Duel. The helper refuses more than 16 (`proto.go:303`), so the client sends only lessons that are in the deck.
- [ ] `scripts/check-chapter.lua 2` fails when a solution misses its goal, uses a key not taught yet, starts already solved, or does not fit 80 columns. `make test-arcade` runs it for every chapter.
- [ ] `make test-arcade` also runs every file in `tests/arcade/`, so later tickets add a file instead of editing a shared one.
- [ ] Old saves load unchanged.

### NQ-21 · Support edits that take several steps

Files: `arena.lua`, `editbox.lua`, `session.lua`, `init.lua` and `duel.lua` in `lua/neoquest/arcade/`, plus `tests/arcade/editing.lua` (new).

- [ ] Only keys the player types are counted: `A;<Esc>j.` is 5, `qaA;<Esc>jq@a` is 9 and `/two<CR>` is 5. Today replayed keys count and search keys do not (`arena.lua:1287`, `editbox.lua:494`).
- [ ] Playing any official solution one key at a time never shows a mistake. Today the coach calls the first `dd` of `ddp` a mistake (`editbox.lua:63`).
- [ ] A player's own key mappings cannot change a lesson. Today a global mapping on `j` breaks lesson 1.1 when NeoQuest runs as a plugin.
- [ ] At 80x24, a goal that changes three lines is fully visible.
- [ ] When the target is off screen, the arena shows its line number and direction.
- [ ] Opening Arcade on a Neovim older than 0.10 explains why it cannot run and points to Vim RPG.

### NQ-22 to NQ-28 · Chapters 2 to 8

Files per ticket: only `lua/neoquest/arcade/chapters/chNN.lua`. NQ-22 also added `tests/arcade/ch02.lua` and changed `scripts/arcade-smoke.sh`, so that it can play any chapter. A topic can have more than one lesson.

| Ticket | Chapter | Topics to cover |
| --- | --- | --- |
| NQ-22 | 2, pilot | copy and paste, delete, Visual by character, Visual by line, Visual block, indent |
| NQ-23 | 3 | operator with a motion (`dw`, `cw`); operator with `i` or `a` and an object (`ciw`, `da"`) |
| NQ-24 | 4 | open a line, paste in the right place, replace, substitute, insert and append, insert and append at line ends, delete and change to the line end |
| NQ-25 | 5 | `f` `F` `t` `T`; operators with them; line start and end |
| NQ-26 | 6 | move through a file, go to a line number, move by paragraph |
| NQ-27 | 7 | search with `/` `n` `N`; search the word under the cursor with `*` `#` |
| NQ-28 | 8 | change numbers, macros, matching brackets, repeat with `.`, join lines, change case |

- [ ] `scripts/check-chapter.lua` passes. Each lesson has at least 20 exercises and uses only keys taught so far.
- [ ] Every exercise, name and piece of boss art is original.
- [ ] The boss has three phases built from the chapter's own skills.
- [ ] The chapter is played from start to finish in a real terminal at 80x24 and 120x35.
- [ ] NQ-27 only: `?` stays the help key. Teach `N` for going back.
- [ ] An exercise changes at most 4 lines, because that is what fits at 80x24.
- [ ] Solutions do not use `<BS>`. The command that shifts a line to the left is written `<<`, not `<lt><lt>`.
- [ ] The keys of a solution and its coach text together have at most 61 characters. At 80x24 the rest is cut off after `?`.
- [ ] No goal depends on something the player cannot see, such as a space at the end of a line.
- [ ] NQ-24 only: a weak-spot drill for `I` uses Chapter 4's exercises. Lesson 2.5 already lists `I`, and `lesson_by_skill` keeps the first lesson that lists a key.
- [ ] `scripts/shorter-ways.lua NN` finds nothing. A shorter search pattern does not count.
- [ ] The chapter has at least three small enemies of its own that fit its story.

### NQ-29 · Bring the new lessons to Duel

Files: `link/`, `scripts/gen-deck.lua`, `lua/neoquest/arcade/duel.lua`, `install.sh`, `tests/duel.lua`, `tests/deck.lua`. The owner publishes the helper release.

- [ ] The deck includes Chapters 2 to 8, and a match uses only lessons both players have cleared.
- [ ] The helper reads lesson ids from the deck instead of a fixed list, and accepts every lesson.
- [ ] Players with different versions see a message telling them to update.
- [ ] In Duel `<C-d>` and `<C-u>` move 4 lines, as in Arcade.

### NQ-30 · Chapter map and command summary

Files: `lua/neoquest/arcade/home.lua`, `scripts/neoquest`, `tests/arcade/map.lua` (new).

- [ ] The dashboard shows all eight chapters, with progress, best time and a mark for lessons solved without help.
- [ ] A chapter opens when the previous boss is beaten. People who already know Vim can unlock every chapter from the map after confirming once.
- [ ] `neoquest cheatsheet` prints every command taught, generated from the chapter files, so it can be saved or printed.

### NQ-01 to NQ-05 · Bring people in

| Ticket | Result |
| --- | --- |
| NQ-01 | Summit Sprint, a browser demo in `docs/demo/summit-sprint/`, tested and free of known bugs |
| NQ-02 | The demo works on phones and has a share button |
| NQ-03 | The demo is live on GitHub Pages, so its link can be used to find testers for NQ-31. Publish only that folder. The owner turns Pages on. |
| NQ-04 | The README leads with the demo link, a short video and the install command |
| NQ-05 | Launch posts, each approved by the owner before it goes out |

### NQ-31 · Test with real people

Owner only.

- [ ] Browser demo: at least 4 of 5 people new to Vim collect the first gem within 10 seconds.
- [ ] Terminal: at least 4 of 5 people new to Vim install the game and finish lesson 1.1 without help. Note where each person hesitates.
- [ ] Duel: two physical computers on one home Wi-Fi finish two matches, each hosting once.

### After v1.0

- NQ-40 Expedition mode, with choices and risk. Write the design first.
- NQ-41 Public Duel server. Only if people play on Wi-Fi, and only after a new security review.
