# Changelog

## 0.10.0 (Beta)

Arcade grows from one chapter to eight, and Duel uses all of them. Your 0.9.0 progress carries over.

### New

- **Arcade, Chapters 2 to 8:** 31 more lessons, for 36 in total, and seven more bosses. They go from copy and paste to search, repeat and macros. Each new chapter tells its own small story and has its own enemies.
- **Duel:** exercises from all eight chapters. A match uses only the lessons both players have cleared.
- **Chapter map:** press `c` on the dashboard to see every chapter and your best times. If you already know Vim, press `u` there to unlock everything.
- **Cheat sheet:** `neoquest cheatsheet` prints every command the lessons teach.

### Fixed

- In the plugin, keys such as `<C-w>w`, `gt` and `<C-o>` could send your next keys into your own open file while you played Arcade or Duel. They now stay in the game.
- `:NeoQuest battle` opens Duel.

### Changed

- **Duel needs 0.10.0 on both computers.** If the versions differ, the game says who has to update.
- Arcade and Duel in the plugin need Neovim 0.10 or newer. The one-line installer still brings its own Neovim if yours is older.
- The game download is about 0.4 MB. It was 4.25 MB.

### Known limits

- Chapters 2 to 8 have not been tested by beginners yet. If you get stuck or bored, please open an issue and say where.
- Duel has not been tested between two physical computers on a home Wi-Fi network. There is no public server or matchmaking.
- Windows and WSL are not tested.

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
