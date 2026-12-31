# Contributing

## Report a problem

[Open an issue](https://github.com/Sheng-wei-Tsai/neoquest.nvim/issues/new) with:

- what you pressed, what you expected and what happened
- your operating system, terminal and `nvim --version`
- a screenshot if something looks wrong

Leave out Duel invites, which let someone join your room while it is open.

## Run it from a checkout

```sh
git clone https://github.com/Sheng-wei-Tsai/neoquest.nvim
cd neoquest.nvim
make link            # only for Duel, needs Go 1.26 or newer
./scripts/neoquest
```

## Test your change

| Command | Checks |
| --- | --- |
| `make test` | Vim RPG (needs [plenary.nvim](https://github.com/nvim-lua/plenary.nvim), or set `PLENARY_PATH`) |
| `make test-arcade` | Arcade lessons, saves and dashboard |
| `make test-duel test-deck` | Duel client and shared puzzles (run `make link` first) |
| `make test-engineering test-forge` | Engineering and The Forge |
| `make test-install` | Installer, in a temporary home folder |
| `cd link && go vet ./... && go test -race ./...` | Duel server |
| `scripts/arcade-smoke.sh` | A full Arcade run in a real terminal (needs tmux) |

CI runs everything on Neovim 0.10.4 and stable, and the plugin modes (`make test`, `make test-engineering`, `make test-forge`) on 0.9.5. The smoke test runs only on your computer.

Please add a test for a bug you fix, and write your own exercises instead of copying them from other courses. A change under `link/` also needs a new helper version. See [the helper program](docs/DUEL.md#the-helper-program).
