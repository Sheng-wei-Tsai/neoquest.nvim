# NeoQuest Duel — User Guide

Fight a friend (or practice against a bot) in real Vim. Every keystroke counts: hit par for crits, build x3+ combos to counter incoming attacks, and spend 100 energy on `FOG`, `LOCK`, or `SURGE`.

## Quick Start (Inside NeoQuest — No Extra Commands Needed)

Open NeoQuest (`neoquest` or `:NeoQuest arcade`) and press **`d`** for Duel (or run `neoquest duel` / `:NeoQuest duel`).

### 1. Practice vs Bot

1. In the Duel lobby, press **`b`**.
2. Pick a skill level from **`1`** (Beginner, beatable right after Lesson 1.2) to **`5`** (Master).
3. NeoQuest starts a local server and bot automatically and drops you straight into the match. Practice matches do not award Duel XP or change your win/loss record.

### 2. Host on this Wi-Fi (LAN, TLS 1.3 Pinned)

1. On the host machine, press **`w`** in the Duel lobby.
2. NeoQuest starts an encrypted TLS 1.3 LAN server on a free port, creates the room, and shows the exact `neoquest duel nq1.<ip:port>.<pin>.<code>` command for your friend.
3. Press **`c`** to copy the command and send it to your friend over a trusted chat.
4. Your friend runs `neoquest duel nq1.<ip:port>.<pin>.<code>` (or presses **`j`** in their Duel lobby and pastes the invite).
5. You see your friend's nickname and press **`y`** to accept, then both press **`Enter`** to start!

### Which exercises you get

Duel has the exercises of all eight chapters. A match uses only the lessons that both players have cleared in Arcade, plus Lessons 1.1 and 1.2. The room shows that list before you press `Enter`. Against a bot, it is your own list.

### If Duel asks you to update

Both computers need the same exercises. If they differ, Duel says who has to update:

- **The host has an older NeoQuest**: the host updates.
- **Your NeoQuest is older than the host's**: you update.
- **The helper does not fit this NeoQuest**: your own `neoquest-link` is from another version. Run the installer again, or `make link` in a checkout.

### If your friend cannot connect

- Both computers must be on the same Wi-Fi. Guest networks often block computers from seeing each other.
- Allow the connection if the host's firewall asks about `neoquest-link`. On macOS, also allow your terminal app under **System Settings > Privacy & Security > Local Network**, on both computers.
- Invites stop working when the host leaves the room. Ask for a new one.

## The Helper Program

Duel uses a small helper, `neoquest-link`. The installer downloads the version pinned in `install.sh` and checks its SHA-256. If that fails, single-player still works; run the installer again to retry.

From a checkout, or to build it yourself (Go 1.26 or newer):

```sh
make link              # build for this computer
make check-link-pins   # rebuild every platform and compare with the pins in install.sh
```

Any change under `link/` changes those bytes, so it needs a new helper version: bump `Build` in `link/internal/proto/proto.go` and the version and SHA-256 pins in `install.sh`, then publish the files as release `link-v<version>`.

### The Exercise Deck

`link/internal/deck/deck.json` is made from the chapter files. After you change an exercise or a lesson, run `nvim --headless -u NONE -i NONE -n -l scripts/gen-deck.lua`. `make test-deck` fails if you forget.

The deck is part of the helper, so a new deck needs a new helper version too. Both games and the server compare the SHA-256 of their decks, so two different decks never meet in a match. Bump `Version` in `proto.go` and `PROTOCOL` in `lua/neoquest/arcade/duel.lua` only when the messages themselves change.

## Security

- LAN matches use TLS 1.3. The invite carries the host's full certificate fingerprint, so nobody on the network can read or change the match without it. Send invites over a chat you trust.
- The host must accept each player, and the server decides damage, health and results.
- The server trusts each player's own game to report solved reps, within speed limits. A modified game can cheat, so play with friends.

## Advanced: Manual CLI Server

If you want to run a standalone server manually on loopback or LAN:

```sh
# Local loopback server:
neoquest serve
# Then in two terminals:
neoquest duel --server ws://127.0.0.1:8787/v1/duel

# Manual LAN server (host must create from the same machine):
neoquest serve --lan
```

## Controls

- **Lobby**: `b` Practice vs Bot, `w` Host on this Wi-Fi, `j` Join by code/invite, `1`/`2` Create room on custom server, `n` Nickname, `q` Home
- **Room**: `c` Copy LAN friend command, `y`/`n` Accept or decline challenger, `Enter`/`Space` Ready
- **In Match**: real Vim motions/edits; `Tab` then `1` (`FOG`), `2` (`LOCK`), or `3` (`SURGE`) at 100 energy (Normal mode only); `Q` or `:q` twice to forfeit
- **Result**: `r` Rematch, `l` Lobby, `Enter`/`q` Home
