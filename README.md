# NeoQuest

**Learn Vim by fighting monsters, in your own terminal.** Every move you make is a real Neovim command in a real buffer.

**[Try a 20-second mini-game in your browser](https://sheng-wei-tsai.github.io/neoquest.nvim/demo/summit-sprint/)**, on a phone or a computer. It uses only `j` and `k`, and needs no sign-in. Then [install the real game](#install).

[![Tests](https://github.com/Sheng-wei-Tsai/neoquest.nvim/actions/workflows/test.yml/badge.svg)](https://github.com/Sheng-wei-Tsai/neoquest.nvim/actions/workflows/test.yml) [![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

![NeoQuest in a terminal: editing text to defeat monsters, beating the boss Echo Crab, casting a spell in a Duel against a bot, then the dashboard and the chapter map](docs/demo/neoquest.gif)

*Recorded from real 96×28 terminals. A script pressed the keys, and the practice history is sample data.*

## Install

```sh
curl -fsSL https://raw.githubusercontent.com/Sheng-wei-Tsai/neoquest.nvim/master/install.sh | sh
neoquest
```

You don't need to know Vim or have Neovim. The first launch starts with `j` and `k`.

- Works on macOS and Linux, on ARM and x86-64. Needs `curl`, `tar` and `gzip`, and a terminal of 80×24 or larger.
- Uses your Neovim if it is 0.10 or newer. Otherwise it downloads its own copy and checks the SHA-256.
- Never uses `sudo`, and never edits your shell profile or Neovim config.
- No account and no telemetry. Your progress stays on your computer.

If your shell cannot find `neoquest`, run `~/.local/bin/neoquest`. To update, run the installer again. `neoquest uninstall` removes the command and shows how to delete the rest.

## What you can play

| Mode | Start it with | What it is |
| --- | --- | --- |
| **Arcade** | `neoquest` | Eight chapters with 36 short lessons, each chapter with its own boss. Solve a move in the fewest keys for a critical hit. |
| **Duel** (Beta) | `neoquest duel` | Real-time 1v1. Practise against five bot levels, or invite a friend on the same Wi-Fi. |
| **Vim RPG** | `neoquest vim` | Twelve chapters of editing missions, from quitting Vim to macros, LSP and Git. |
| **Engineering** | `neoquest learn` | Python basics, data structures, system design and AI agent safety, plus coding labs in The Forge. |

### Arcade

![Arcade dashboard with three progress rings, history charts and the weakest key](docs/proof/arcade/dashboard-96x28.png)

Ten quick reps make a round. A coach tells you the next key when you get stuck, and the dashboard tracks your time, best run, fewest keys and weakest key. It also works in 256 colours and plain ASCII.

| Chapter | What you learn | Boss |
| --- | --- | --- |
| 1. First Moves | `h` `j` `k` `l`, words, Insert mode | Null Wyrm |
| 2. The First Show | Copy, paste, delete, select, indent | Echo Crab |
| 3. The Morning Paper | Delete and change words, and text in quotes or brackets | Ink Moth |
| 4. The Busy Kitchen | New lines, replacing letters, typing at either end of a line | Grumble Stew |
| 5. The Night Train | Jump to a letter, or to either end of a line | Iron Centipede |
| 6. The Deep Dive | Move through long texts | Lantern Angler |
| 7. The Lost Lantern | Search | Masked Magpie |
| 8. The Big Parade | Join lines, change case, count numbers up and down, repeat, record macros | Overwound Giant |

Already know some Vim? Press `c` for the chapter map, then `u` to unlock every chapter. `neoquest cheatsheet` prints every command the lessons teach.

### Duel

![A Duel in progress: health bars, energy, an incoming attack and the shared text](docs/proof/duel/vs-bot-96x28.png)

Both players get the same puzzles, taken from the lessons both have cleared. Clean solves deal damage, combos block attacks, and energy pays for spells that fog, lock or speed up the fight. The host sends an invite, the friend joins with one command, and the match is encrypted. [How to host, join and fix connection problems](docs/DUEL.md)

## Where it stands

| Part | Status |
| --- | --- |
| Arcade | All eight chapters are playable. Chapters 2 to 8 are new and have not been tested by beginners yet. |
| Duel | Beta, on the same Wi-Fi only. Both players need the same version. There is no public server or matchmaking. |
| Vim RPG | All 12 chapters are playable. Chapters 9 to 11 adapt to your plugins, so they suit the plugin install below. |
| Engineering and The Forge | 25 levels and five skill tracks are playable. |

## Use it as a Neovim plugin

```lua
-- lazy.nvim
{
  "Sheng-wei-Tsai/neoquest.nvim",
  config = function()
    require("neoquest").setup()
  end,
}
```

Then run `:NeoQuest`, `:NeoQuest arcade` or `:NeoQuest duel`. For Duel in the plugin, first run `make link` in the plugin folder (needs Go 1.26 or newer). The [user guide](docs/USER_GUIDE.md) covers other plugin managers, every command and the optional AI coach.

## How it's built

- **Game:** Lua on Neovim's own API, with no runtime dependencies. Dashboards are drawn with text characters.
- **Duel:** a small Go program runs the match over WebSocket. The server decides damage, health and results.
- **LAN security:** TLS 1.3 with the host's certificate fingerprint inside the invite. A test runs a real man-in-the-middle proxy against it and checks that every attack fails.
- **Saves:** an append-only journal. Tests kill the game mid-write and run eight writers at once to check that finished rounds survive.
- **Installer:** the Go program is rebuilt from source in CI and must match the SHA-256 pinned in `install.sh`.

More detail: [engineering case study](docs/ENGINEERING_CASE_STUDY.md) · [Duel security review](docs/reviews/2026-12-26-duel-release-security-review.md) · [design docs](docs/design)

## Contributing

Bug reports and ideas are welcome. If you are new to Vim, telling me where you got stuck is the most useful thing you can send. See [CONTRIBUTING.md](CONTRIBUTING.md) for setup and tests.

## License

[MIT](LICENSE)
