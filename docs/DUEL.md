# NeoQuest Duel — User Guide

Fight a friend in real Vim across two terminals. Every keystroke counts: hit par for crits, build x3+ combos to counter incoming attacks, and spend 100 energy on `FOG`, `LOCK`, or `SURGE`.

## Building the Helper

Until a release with prebuilt `neoquest-link` binaries is published, build the helper locally:

```sh
make link
```

## 1. Same Machine (Two Terminals)

Terminal 1 (server):

```sh
neoquest serve
```

Terminal 2 (Player 1):

```sh
neoquest duel --server ws://127.0.0.1:8787/v1/duel
```

Terminal 3 (Player 2):

```sh
neoquest duel <ROOM_CODE> --server ws://127.0.0.1:8787/v1/duel
```

## 2. Same Wi-Fi (LAN, TLS 1.3 Pinned)

On the host machine:

```sh
neoquest serve --lan
```

This generates an ephemeral TLS 1.3 certificate and prints an invite `nq1.<ip:port>.<pin>.<code>` along with the exact command for your friend.

Host opens Duel on the same machine:

```sh
neoquest duel nq1.<ip:port>.<pin>.<code>
```

Friend pastes the invite from a trusted chat:

```sh
neoquest duel nq1.<ip:port>.<pin>.<code>
```

## 3. Practice Against the Bot

Start a local server (`neoquest serve`), create a room in `neoquest duel --server ws://127.0.0.1:8787/v1/duel`, and have a skill 1–5 bot join by passing the target JSON on stdin:

```sh
printf '{"url":"ws://127.0.0.1:8787/v1/duel","code":"XK7F2A"}\n' | ./link/neoquest-link bot --skill 1 --name Bot1
```

## Controls

- **Lobby**: `1` Normal room, `2` Hardcore room, `j` Join by code/invite, `n` Nickname, `q` Home
- **Room**: `y`/`n` Accept or decline challenger, `Enter`/`Space` Ready
- **In Match**: real Vim motions/edits; `Tab` then `1` (`FOG`), `2` (`LOCK`), or `3` (`SURGE`) at 100 energy (Normal mode only); `Q` or `:q` twice to forfeit
- **Result**: `r` Rematch, `l` Lobby, `Enter`/`q` Home
