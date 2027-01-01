# NeoQuest: guide for coding agents

NeoQuest teaches Vim through games in a real Neovim buffer. It is a Neovim plugin in Lua with no runtime dependencies, plus a `neoquest` shell command and a small Go helper for Duel. The plan is in `PLAN.md`; current work is in "Phase 7". Read your ticket and its "Rules for every ticket" before you start.

## Modes

| Mode | Shell | In Neovim | Code | State |
| --- | --- | --- | --- | --- |
| Arcade | `neoquest` | `:NeoQuest arcade` | `lua/neoquest/arcade/` | Active |
| Duel (Beta) | `neoquest duel` | `:NeoQuest duel` or `battle` | `duel.lua` and `link.lua` in `lua/neoquest/arcade/`, Go helper in `link/` | Active |
| Vim RPG | `neoquest vim` | `:NeoQuest` | every other file in `lua/neoquest/`, with missions in `chapters/` | Frozen |
| Engineering and The Forge | `neoquest learn` | `:NeoQuest learn` | `learn.lua`, `lessons.lua`, `forge.lua`, `forge_review.lua`, `lab_engine.lua` in `lua/neoquest/` | Frozen |

Frozen modes get bug fixes only. `lua/neoquest/init.lua` routes the commands, `plugin/neoquest.lua` registers them with completion, and `scripts/neoquest` is the shell command.

## Arcade and Duel

- `arcade/chapters/chNN.lua` holds one chapter: lessons, exercises and boss. `chapters/init.lua` finds the files by itself and documents their format. Keep lesson content out of the engine files.
- `arena.lua` is the battle screen, `battle.lua` the rules, `home.lua` the dashboard, `store.lua` the saves. Duel shares `editbox.lua`, `canvas.lua`, `session.lua` and `store.lua`.
- Check a chapter with two commands: `nvim --headless -u NONE -i NONE -n -l scripts/check-chapter.lua 3 --write` fills in goals and pars, runs every solution and checks the rules; the same with `scripts/shorter-ways.lua 3` looks for solutions shorter than par. `make test-arcade` then plays the chapter by itself.
- The Go server decides damage, health and results. `scripts/gen-deck.lua` writes its puzzles to `link/internal/deck/deck.json`. A change under `link/` needs a new helper release; see `docs/DUEL.md`.
- Arcade and the installer need Neovim 0.10. As a plugin, Vim RPG still runs on 0.9. The installer downloads the `stable` branch, not `master`.

## Saves

All are in Neovim's `stdpath('data')`. Old saves must keep loading, and a mode must never write another mode's file.

| File | Used by |
| --- | --- |
| `neoquest_arcade.jsonl` | Arcade and Duel. Append-only; an older `neoquest_arcade.json` is still read. |
| `neoquest_learn.json` | Engineering and The Forge |
| `neoquest/progress.json` | Vim RPG. Missions made with `:NeoQuest create` go to `neoquest/custom_missions.json`. |

## Tests

Run `make link` first (Go 1.26 or newer), then `make test` (Vim RPG and commands, needs plenary.nvim), `make test-engineering`, `make test-forge`, `make test-arcade`, `make test-install`, `make test-deck` and `make test-duel`. `make test FILE=init` runs one file from `tests/neoquest/`. Put new Arcade tests in `tests/arcade/`, one file per feature. If play changed, also run `scripts/arcade-smoke.sh` (needs tmux). Don't start tmux with your own settings. Use `tmux -f /dev/null -L <name>` and a temporary `HOME`, as that script does, because personal settings can reopen a saved Neovim session, which then receives the test's keys. Tests must not touch real saves: specs in `tests/neoquest/` stub file access, and the other suites run in temporary folders. Never weaken a test to make it pass. If the screens changed, `node docs/demo/record.mjs` records the README video again.

## Owner rules

- Chat with the owner in Traditional Chinese. Keep private conversations out of Git and GitHub.
- Use English for new records and for translations or edits of older records in every project. This covers commit and merge subjects, bodies and trailers, branch and tag names, tag annotations, pull request titles and descriptions, issues, reviews, comments, discussions and releases.
- Translate Chinese task titles and names into English. Check generated text before committing or publishing. Preserve attribution, technical identifiers and intentionally Chinese UI text, translations, examples, subtitles and files.
- Include these rules in every new `AGENTS.md`. Preserve project-specific instructions. Obtain separate approval before editing published records, rewriting shared history, force-pushing or merging.
- Pushes, tags, releases, GitHub Pages and launch posts need the owner's approval.
