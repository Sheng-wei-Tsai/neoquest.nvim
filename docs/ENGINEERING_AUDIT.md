# Engineering campaign release review

Local beta candidate · 88/100 against PLAN.md. This score measures the scoped terminal campaign, not test coverage or teaching effectiveness. Google Gemini Neon High supplied the engine and lesson drafts. Codex integrated them, audited the answers, added ordering challenges, fixed display and save issues and tested the result.

| Area | Points | Evidence and remaining limits |
| --- | --- | --- |
| Curriculum | 17/20 | Five sequential tracks. Advanced cases introduce tradeoffs. No independent learner study or full project assessment. |
| Practice | 17/20 | 13 choices, 10 Python blanks and two action sequences. Hints, retry and explanations. No arbitrary program execution or open-ended grading. |
| Daily and collection | 14/15 | 25 relics, rank progression, local streaks, daily XP cap. Rotation does not adapt to weak areas. |
| Persistence and safety | 14/15 | Local atomic replacement, changed and corrupt save protection. Simultaneous writes from multiple editors are not serialized. |
| Terminal | 14/15 | Tested at 80×24 and 114×33 with real keys and a resize. Smaller displays unsupported. |
| Regression and release | 12/15 | Local macOS Neovim 0.13.0 only. Linux and minimum-version CI pending. |

## Verification

Run from the checkout. The campaign harness uses a temporary data directory.
The standalone walkthrough used a fresh tmux server, an isolated data directory and the same answer sequence as tests/engineering.lua.

```text
make test                    151 successes, 0 failures, 0 errors
shellcheck scripts/neoquest  exit 0
make test-engineering
PASS 25 levels, hints, locks, code input, relics, editor restoration
PASS daily replay, XP cap, streak rollover and gap
PASS changed and damaged saves preserved

NEOQUEST │ Grandmaster │ 3125 XP │ ★ 1d │ 25/25
✦ Relic unlocked: Crown of Gated Autonomy
```

[Code blank](proof/code.png) · [Collection](proof/relic.png) · [Final sequence](proof/capstone.png)

Before a public release, run the CI matrix on the proposed commit and test the first lesson and the two ordering exercises with new learners. Keep simultaneous sessions on separate data directories.
