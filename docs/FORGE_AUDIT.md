# Phase 2 · Forge review

Local candidate 90/100 against PLAN.md. This is a review score for a scoped terminal game. It does not quantify learner outcomes or guarantee production reliability.

| Area | Score | Evidence and limits |
| --- | --- | --- |
| Curriculum | 18/20 | Five branching tracks. Short expression tasks, no multi-file projects. |
| Practice | 18/20 | 76 examples, counterexamples, hints, manual local advice. Finite tests and variable AI quality. |
| Progress | 15/15 | Five trophies, 750 XP cap, daily streak and review intervals verified. |
| Persistence | 14/15 | Phase 1 save replayed, sparse branches restored, corrupt state protected. Concurrent writers remain unsupported. |
| Terminal | 13/15 | Neovim 0.13 on macOS, 80×24 and 114×33. Narrow windows and other terminals unverified. |
| Release | 12/15 | 151 existing checks and both campaigns pass locally. Phase 2 Linux CI and learner trial pending. |

Gemini Neon High authored the lab interpreter, exercises and boss interface.
Codex integrated saves, streaks and local review, corrected task lookup, trophy serialization, syntax help and feedback rendering, and independently tested alternate answers.
Review used the local 7B model after a smaller model gave an incorrect explanation.
A real failed pagination attempt produced a useful explanation. The UI labels advice separately from the deterministic verdict.

[First boss cleared](proof/forge.png) · [Counterexample and local review](proof/counterexample.png)

Run `shellcheck scripts/neoquest && make test && make test-engineering && make test-forge`.

```text
PASS 25 levels, hints, locks, code input, relics, editor restoration
PASS daily replay, XP cap, streak rollover and gap
PASS changed and damaged saves preserved
PASS 15 reference solutions, invalid candidates, operator semantics and limits
PASS local review response isolation
PASS old save, 15 alternate answers, branch locks, trophies, XP and replay
PASS 1/3/7/14/30 scheduling, same-day cap and miss reset
PASS malformed review save remains untouched
PASS signed arithmetic and comparison cases: 2700
```
