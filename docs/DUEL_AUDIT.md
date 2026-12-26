# NeoQuest Duel Audit (Phase 4)

Against the 10 completion conditions in `docs/superpowers/specs/2026-12-25-duel-design.md`.

| # | Spec Completion Condition | Status | Evidence |
| --- | --- | --- | --- |
| 1 | Two real terminals play Normal and Hardcore from room creation to finish and rematch | PASS | `scripts/duel-smoke.sh` (Steps 1–2, real tmux panes, separate temp HOME/XDG, both screens & saves agree) |
| 2 | Every spell (`FOG`, `LOCK`, `SURGE`), cancel, comeback, Sudden Death, draw, and forfeit tested | PASS | `link/internal/duel/match_test.go`, `tests/duel.lua`, `docs/proof/duel/spell-*.png`, `sudden-death.png` |
| 3 | Mid-match disconnect resumes within 15 s; timeout loses; 3rd disconnect loses; both void | PASS | `TestDisconnectGraceResumeThirdDisconnectAndBothVoid`, `TestBothDisconnectedPerPlayerDeadline`, `TestBridgeReconnectsThroughDroppingProxyAndRechecksPin`, `scripts/duel-smoke.sh` (Step 2) |
| 4 | Under 200 ms simulated latency, typing and rep swap do not stall | PASS | `scripts/duel-smoke.sh` (Step 3: look-ahead rep draws in ~2.8 ms <= 50 ms under 200 ms proxy) |
| 5 | Malformed/hostile messages never crash server or draw control chars on client | PASS | `FuzzParseClientMessage` (60 s, 7.46M execs), `TestHostileMessagesExpiredRoomAndSeatIsolation`, `TestBridgeRejectsHostileServerMessagesAndBotHardening`, `tests/duel.lua` (Test 2) |
| 6 | Without network or helper binary, single-player works normally | PASS | `make test-arcade`, `make test-install` (Test 17: unpinned & bad-checksum fallback preserve single-player), `tests/duel.lua` (missing helper screen) |
| 7 | All existing tests pass; leaving Duel does not affect Neovim buffers/options | PASS | `make test`, `make test-engineering`, `make test-forge`, `make test-arcade`, `make test-install`, `tests/duel.lua` (10x leak check + round-end typing isolation) |
| 8 | Real MITM proxy: rogue cert, wrong pin, plaintext downgrade, byte-flip, and replay all blocked | PASS | `scripts/duel-mitm.sh --prove` (genuine client passes all 5 checks + controls; broken-pin client caught and fails), `TestRepeatedCastAfterRechargeRejected` |
| 9 | Independent security review with no unresolved high-risk findings | Stage 1 DONE; Stage 2 PENDING | Stage 1 reviewed & all 21 findings fixed (`323199c`, `ded65ac`); Stage 2 awaits independent review |
| 10 | User playtest before discussing public deployment | PENDING | Awaiting user approval after Stage 2 review |

## Proof Screenshots (`docs/proof/duel/`)

All screenshots below are captured from real matches against `neoquest-link serve` in real `tmux` panes:

- `lobby.png`
- `mid-match-80x24.png`
- `mid-match-wide.png`
- `spell-fog.png`
- `spell-lock.png`
- `spell-surge.png`
- `after-reconnect.png`
- `sudden-death.png`
- `vs-bot-96x28.png` (bot level 2, current 150 HP rules)
- `result.png` (win against bot level 2, current 150 HP rules)

The other screenshots predate the HP change from 100 to 150.

## Notes & Limitations

- Verified locally on both Neovim `v0.13.0` and Neovim `v0.9.5`.
- Public server deployment and GitHub release binary publishing remain intentionally unconfigured until approved.
