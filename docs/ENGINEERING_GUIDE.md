# Engineering and The Forge

Two more ways to play. Both work offline and keep one shared save, separate from Arcade and the Vim missions.

## Engineering campaign

Run `neoquest learn` (or `./scripts/neoquest learn` from a checkout), or type
`:NeoQuest learn` in the plugin. Press **e** on the Vim dashboard to switch
to the campaign. The standalone launcher skips user plugins. Use an 80×24
or larger terminal.

| Levels | Practice |
| --- | --- |
| 01–05 | Python values, branches, loops, functions and tests |
| 06–10 | Lists, stacks, maps, sets and queues |
| 11–15 | Scaling, binary search, sliding windows, BFS and memoization |
| 16–20 | Cache freshness, load spikes, retry ordering, outages and authorization |
| 21–25 | Retrieval, untrusted input, tool permissions, evaluations and approval gates |

**Enter** continues. Type a choice number, press **a** to fill a code blank,
or enter the four actions in order. Backspace undoes a step. **?** gives a hint,
**j/k** scroll, **m** opens the map and **g** shows earned relics. First clears
award 100 XP plus 25 for no misses in that attempt. **d** starts up to three
unlocked drills for 75 XP once per local day. Any correct answer keeps the
streak alive. **Q** exits. Code answers use exact text after trimming whitespace.
The game never runs your input or calls a model.

Progress lives in `stdpath('data')/neoquest_learn.json`, separate from Vim
missions. If a save changes externally or is damaged, keep a backup and reopen
after checking the file. Read-only sessions cannot persist new progress.
Use `make test-engineering` to run the isolated campaign checks.

## The Forge

Press **f** from the engineering campaign to open the skill tree. Select a track
with **1–5**, press **Enter** to fight, then **e** to type the expression after
`return`. Try **h** for a hint, **g** for syntax, **S** to reveal the solution,
**n** for the next stage, **b** for the tree and **q** to close the Forge.
Use **j/k** to scroll in a lab.

Defeat Syntax Hydra to unlock both Data Structures and Systems. Algorithms
follows Data Structures. Clear Algorithms and Systems to unlock Agent
Engineering. Each stage awards 50 XP once. The three stages in a track
earn a trophy. The Forge shares campaign XP, streaks and the local save.

**r** on the tree opens due exercises. Passing a due review advances the
interval from 1 to 3, 7, 14 and finally 30 local calendar days. Missing
a mastered exercise resets it to tomorrow. Early practice grants no extra XP.

The evaluator accepts a Python subset with integer arithmetic, comparisons,
boolean logic, indexing, len, min and max. Use up to 180 bytes. Submitted
expressions are parsed in Lua with bounded depth and integer magnitude.
The game checks examples, so a pass cannot prove correctness for every input.

**c** after an attempt optionally requests advice from a running local Ollama
with deepseek-r1:7b installed. This sends only the prompt for that exercise,
your expression and the test verdict to 127.0.0.1 on port 11434. No automatic
model download. Model feedback can be wrong and cannot change grades.
The rest of the game works without Ollama. Run `make test-forge` for offline
regression checks.
