# Changelog

## 0.9.0 (Beta)

First tagged release of the game. Everything below is playable today. It stays in beta until people new to Vim have played it through and Duel has been tested between two computers.

### Play

- **Arcade:** five short lessons and a three-phase boss. A coach shows the next key when you are stuck, and a dashboard tracks time, best run, fewest keys and weakest key.
- **Duel (Beta):** real-time 1v1 against five bot levels, or a friend on the same Wi-Fi. LAN matches use TLS 1.3 with the host's certificate pinned in the invite.
- **Vim RPG:** twelve chapters, from quitting Vim to macros, LSP and Git.
- **Engineering and The Forge:** 25 levels and five skill tracks.

### Install

- One command on macOS and Linux, ARM and x86-64. No `sudo`, no account, no telemetry.
- Uses your Neovim if it is 0.9 or newer, or downloads its own copy and checks the SHA-256.

### Known limits

- Arcade has one chapter so far.
- Duel has not been tested between two physical computers on a home Wi-Fi network. There is no public server or matchmaking.
- Windows and WSL are not tested.
