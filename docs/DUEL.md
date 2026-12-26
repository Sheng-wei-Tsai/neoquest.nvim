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

## Building the Helper

Until a release with prebuilt `neoquest-link` binaries is published, build the helper locally:

```sh
make link
```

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
