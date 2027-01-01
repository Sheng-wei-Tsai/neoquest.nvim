package duel_test

import (
	"math/rand"
	"sort"
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
)

// Simulation assumptions (documented per beta-balance spec):
//   - Human players are modeled with a keystroke rate (1, 3, 4, or 6 keys/s),
//     plus realistic per-rep reading/reaction time to scan a fresh Vim buffer,
//     timing jitter, non-crit overshoots, and occasional over-par misses:
//       * 1 key/s (beginner):     think 1200ms, perKey 1000ms, jitter 600ms, crit 0.72, miss 0.10, cast 0.60
//       * 3 keys/s (average):     think 1000ms, perKey  333ms, jitter 450ms, crit 0.84, miss 0.05, cast 0.85
//       * 4 keys/s (fast):        think  850ms, perKey  250ms, jitter 380ms, crit 0.88, miss 0.04, cast 0.90
//       * 6 keys/s (skilled):     think  650ms, perKey  167ms, jitter 300ms, crit 0.92, miss 0.02, cast 0.95
//   - Curses affect both humans and bots distinctly via duel.DecideBotRep:
//       * FOG:   extra reading time + lower crit rate + higher miss rate (hints hidden)
//       * LOCK:  higher EffectivePar (locked key banned) + extra planning time + lower crit/higher miss
//       * SURGE: tier-3 rep (higher par, no tier bonus) + extra reading time
//   - All matches use Normal mode, once with the 5 lessons of Chapter 1 and once with every lesson,
//     fixed deterministic seeds, and >= 200 matches per pairing.

func humanProfile(keysPerSec int) duel.BotProfile {
	switch keysPerSec {
	case 1:
		return duel.BotProfile{
			ThinkBase:    1200 * time.Millisecond,
			PerKey:       1000 * time.Millisecond,
			Jitter:       600 * time.Millisecond,
			CritProb:     0.72,
			MissProb:     0.10,
			CastProb:     0.60,
			FogPenalty:   900 * time.Millisecond,
			LockPenalty:  800 * time.Millisecond,
			SurgePenalty: 500 * time.Millisecond,
		}
	case 3:
		return duel.BotProfile{
			ThinkBase:    1000 * time.Millisecond,
			PerKey:       333 * time.Millisecond,
			Jitter:       450 * time.Millisecond,
			CritProb:     0.84,
			MissProb:     0.05,
			CastProb:     0.85,
			FogPenalty:   700 * time.Millisecond,
			LockPenalty:  650 * time.Millisecond,
			SurgePenalty: 400 * time.Millisecond,
		}
	case 4:
		return duel.BotProfile{
			ThinkBase:    850 * time.Millisecond,
			PerKey:       250 * time.Millisecond,
			Jitter:       380 * time.Millisecond,
			CritProb:     0.88,
			MissProb:     0.04,
			CastProb:     0.90,
			FogPenalty:   600 * time.Millisecond,
			LockPenalty:  600 * time.Millisecond,
			SurgePenalty: 350 * time.Millisecond,
		}
	default: // 6 keys/s
		return duel.BotProfile{
			ThinkBase:    650 * time.Millisecond,
			PerKey:       167 * time.Millisecond,
			Jitter:       300 * time.Millisecond,
			CritProb:     0.92,
			MissProb:     0.02,
			CastProb:     0.95,
			FogPenalty:   500 * time.Millisecond,
			LockPenalty:  550 * time.Millisecond,
			SurgePenalty: 300 * time.Millisecond,
		}
	}
}

type simOutcome struct {
	winner      duel.Winner
	duration    time.Duration
	p0Damage    int
	p1Damage    int
	p0Cancelled int
	p1Cancelled int
	aheadAt10s  duel.Winner // WinnerP0, WinnerP1, or WinnerDraw
}

func simulateMatch(p0Prof, p1Prof duel.BotProfile, seed uint64, lessons []string) simOutcome {
	t0 := time.Date(2026, 12, 26, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, seed, lessons, t0)
	rng0 := rand.New(rand.NewSource(int64(seed)*2 + 1))
	rng1 := rand.New(rand.NewSource(int64(seed)*2 + 2))
	rngs := [2]*rand.Rand{rng0, rng1}
	profs := [2]duel.BotProfile{p0Prof, p1Prof}

	var nextAct [2]time.Time
	var pendingDec [2]duel.BotDecision
	var castSeq [2]int

	schedule := func(p int, now time.Time) {
		snap := m.Snapshot(duel.Player(p))
		rep := snap.CurrentRep
		dec := duel.DecideBotRep(profs[p], rep.EffectivePar, rep.Curse, rngs[p])
		pendingDec[p] = dec
		nextAct[p] = now.Add(dec.Delay)
	}

	schedule(0, t0)
	schedule(1, t0)

	now := t0
	at10s := t0.Add(10 * time.Second)
	recorded10s := false
	aheadAt10s := duel.WinnerDraw

	check10s := func(cur time.Time) {
		if recorded10s || cur.Before(at10s) {
			return
		}
		m.Tick(at10s)
		recorded10s = true
		s0 := m.Snapshot(duel.P0)
		if s0.You.HP > s0.Foe.HP {
			aheadAt10s = duel.WinnerP0
		} else if s0.Foe.HP > s0.You.HP {
			aheadAt10s = duel.WinnerP1
		} else {
			aheadAt10s = duel.WinnerDraw
		}
	}

	maxTime := t0.Add(5 * time.Minute)
	for !m.Finished() && now.Before(maxTime) {
		p := 0
		if nextAct[1].Before(nextAct[0]) {
			p = 1
		}
		evTime := nextAct[p]
		if !recorded10s && !evTime.Before(at10s) {
			check10s(evTime)
			if m.Finished() {
				now = at10s
				break
			}
		}
		now = evTime
		m.Tick(now)
		if m.Finished() {
			break
		}

		snap := m.Snapshot(duel.Player(p))
		// Cast if energy full
		if snap.You.Energy >= duel.CastCost && rngs[p].Float64() < profs[p].CastProb {
			choices := []deck.Curse{deck.CurseFog, deck.CurseSurge}
			if m.HasLockable() {
				choices = append(choices, deck.CurseLock)
			}
			c := choices[rngs[p].Intn(len(choices))]
			castSeq[p]++
			_, _ = m.Apply(duel.Player(p), duel.Event{
				Kind:     duel.EvCast,
				CastKind: c,
				CastSeq:  castSeq[p],
			}, now)
		}

		rep := snap.CurrentRep
		dec := pendingDec[p]
		if dec.Miss {
			_, _ = m.Apply(duel.Player(p), duel.Event{
				Kind:  duel.EvMiss,
				Round: rep.Round,
				Idx:   rep.Idx,
				RepID: rep.ID,
				Keys:  dec.Keys,
			}, now)
		} else {
			_, _ = m.Apply(duel.Player(p), duel.Event{
				Kind:  duel.EvSolve,
				Round: rep.Round,
				Idx:   rep.Idx,
				RepID: rep.ID,
				Keys:  dec.Keys,
			}, now)
		}
		if !m.Finished() {
			schedule(p, now)
		}
	}

	if !recorded10s {
		aheadAt10s = m.Winner()
	}
	st := m.Stats()
	return simOutcome{
		winner:      m.Winner(),
		duration:    now.Sub(t0),
		p0Damage:    st.P0Damage,
		p1Damage:    st.P1Damage,
		p0Cancelled: st.P0Cancelled,
		p1Cancelled: st.P1Cancelled,
		aheadAt10s:  aheadAt10s,
	}
}

type simSummary struct {
	n             int
	p0WinPct      float64
	p1WinPct      float64
	medDur        time.Duration
	medP0Dmg      int
	medP1Dmg      int
	ahead10WinPct float64
}

func runPairing(p0Prof, p1Prof duel.BotProfile, n int, baseSeed uint64, lessons []string) simSummary {
	var p0Wins, p1Wins int
	var aheadDecided, aheadWon int
	durs := make([]time.Duration, n)
	p0Dmgs := make([]int, n)
	p1Dmgs := make([]int, n)

	for i := 0; i < n; i++ {
		out := simulateMatch(p0Prof, p1Prof, baseSeed+uint64(i), lessons)
		if out.winner == duel.WinnerP0 {
			p0Wins++
		} else if out.winner == duel.WinnerP1 {
			p1Wins++
		}
		if out.aheadAt10s == duel.WinnerP0 || out.aheadAt10s == duel.WinnerP1 {
			aheadDecided++
			if out.winner == out.aheadAt10s {
				aheadWon++
			}
		}
		durs[i] = out.duration
		p0Dmgs[i] = out.p0Damage
		p1Dmgs[i] = out.p1Damage
	}
	sort.Slice(durs, func(i, j int) bool { return durs[i] < durs[j] })
	sort.Ints(p0Dmgs)
	sort.Ints(p1Dmgs)

	aheadPct := 0.0
	if aheadDecided > 0 {
		aheadPct = 100.0 * float64(aheadWon) / float64(aheadDecided)
	}
	return simSummary{
		n:             n,
		p0WinPct:      100.0 * float64(p0Wins) / float64(n),
		p1WinPct:      100.0 * float64(p1Wins) / float64(n),
		medDur:        durs[n/2],
		medP0Dmg:      p0Dmgs[n/2],
		medP1Dmg:      p1Dmgs[n/2],
		ahead10WinPct: aheadPct,
	}
}

// The same targets with only Chapter 1 and with every lesson, where an exercise takes up to 17 keys.
func TestDuelBalanceSimulation(t *testing.T) {
	t.Run("chapter 1", func(t *testing.T) { checkBalance(t, allLessons(), 400) })
	t.Run("every lesson", func(t *testing.T) { checkBalance(t, deck.Lessons(), 2000) })
}

func checkBalance(t *testing.T, lessons []string, n int) {
	// 1. 1 key/s vs 4 keys/s (Normal)
	s1v4 := runPairing(humanProfile(1), humanProfile(4), n, 10000, lessons)
	t.Logf("1k/s vs 4k/s:  p0Win=%.1f%% p1Win=%.1f%% medP0Dmg=%d medP1Dmg=%d medDur=%s",
		s1v4.p0WinPct, s1v4.p1WinPct, s1v4.medP0Dmg, s1v4.medP1Dmg, s1v4.medDur.Round(100*time.Millisecond))

	// 2. Equal speed & accuracy (3k/s vs 3k/s, and 1k/s vs 1k/s)
	s3v3 := runPairing(humanProfile(3), humanProfile(3), n, 20000, lessons)
	t.Logf("3k/s vs 3k/s:  p0Win=%.1f%% p1Win=%.1f%% ahead10sWin=%.1f%% medDur=%s",
		s3v3.p0WinPct, s3v3.p1WinPct, s3v3.ahead10WinPct, s3v3.medDur.Round(100*time.Millisecond))

	s1v1 := runPairing(humanProfile(1), humanProfile(1), n, 25000, lessons)
	t.Logf("1k/s vs 1k/s:  p0Win=%.1f%% p1Win=%.1f%% ahead10sWin=%.1f%% medDur=%s",
		s1v1.p0WinPct, s1v1.p1WinPct, s1v1.ahead10WinPct, s1v1.medDur.Round(100*time.Millisecond))

	// 3. Humans vs Bots
	s1b1 := runPairing(humanProfile(1), duel.ProfileForSkill(1), n, 30000, lessons)
	s1b2 := runPairing(humanProfile(1), duel.ProfileForSkill(2), n, 40000, lessons)
	s3b3 := runPairing(humanProfile(3), duel.ProfileForSkill(3), n, 50000, lessons)
	s4b4 := runPairing(humanProfile(4), duel.ProfileForSkill(4), n, 55000, lessons)
	s3b5 := runPairing(humanProfile(3), duel.ProfileForSkill(5), n, 60000, lessons)
	s6b5 := runPairing(humanProfile(6), duel.ProfileForSkill(5), n, 70000, lessons)

	t.Logf("1k/s vs Bot1:  win=%.1f%% medDur=%s", s1b1.p0WinPct, s1b1.medDur.Round(100*time.Millisecond))
	t.Logf("1k/s vs Bot2:  win=%.1f%% medDur=%s", s1b2.p0WinPct, s1b2.medDur.Round(100*time.Millisecond))
	t.Logf("3k/s vs Bot3:  win=%.1f%% medDur=%s", s3b3.p0WinPct, s3b3.medDur.Round(100*time.Millisecond))
	t.Logf("4k/s vs Bot4:  win=%.1f%% medDur=%s", s4b4.p0WinPct, s4b4.medDur.Round(100*time.Millisecond))
	t.Logf("3k/s vs Bot5:  win=%.1f%% medDur=%s", s3b5.p0WinPct, s3b5.medDur.Round(100*time.Millisecond))
	t.Logf("6k/s vs Bot5:  win=%.1f%% medDur=%s", s6b5.p0WinPct, s6b5.medDur.Round(100*time.Millisecond))

	// Assertions against Beta Balance targets:
	if s1v4.medP0Dmg < 20 {
		t.Errorf("1k/s vs 4k/s: slower side median dmg = %d, want >= 20", s1v4.medP0Dmg)
	}
	if s1v4.p1WinPct < 85.0 {
		t.Errorf("1k/s vs 4k/s: faster side win%% = %.1f%%, want >= 85%%", s1v4.p1WinPct)
	}
	if s3v3.p0WinPct < 45.0 || s3v3.p0WinPct > 55.0 {
		t.Errorf("3k/s vs 3k/s: p0 win%% = %.1f%%, want 45-55%%", s3v3.p0WinPct)
	}
	if s3v3.ahead10WinPct > 75.0 {
		t.Errorf("3k/s vs 3k/s: ahead at 10s win%% = %.1f%%, want <= 75%%", s3v3.ahead10WinPct)
	}
	if s1v1.p0WinPct < 45.0 || s1v1.p0WinPct > 55.0 {
		t.Errorf("1k/s vs 1k/s: p0 win%% = %.1f%%, want 45-55%%", s1v1.p0WinPct)
	}
	if s1v1.ahead10WinPct > 75.0 {
		t.Errorf("1k/s vs 1k/s: ahead at 10s win%% = %.1f%%, want <= 75%%", s1v1.ahead10WinPct)
	}
	if s1v1.medDur < 40*time.Second || s1v1.medDur > 120*time.Second {
		t.Errorf("1k/s vs 1k/s: median duration = %s, want 40s-120s", s1v1.medDur)
	}
	// Bleed-through makes hits count more, so MaxHP is 150: at 100 HP this pairing lasted only ~30s.
	if s3v3.medDur < 40*time.Second || s3v3.medDur > 120*time.Second {
		t.Errorf("3k/s vs 3k/s: median duration = %s, want 40s-120s", s3v3.medDur)
	}
	if s1b1.p0WinPct < 70.0 || s1b1.p0WinPct > 90.0 {
		t.Errorf("1k/s vs Bot1: win%% = %.1f%%, want ~80%% (70-90%%)", s1b1.p0WinPct)
	}
	if s1b2.p0WinPct < 40.0 || s1b2.p0WinPct > 60.0 {
		t.Errorf("1k/s vs Bot2: win%% = %.1f%%, want 40-60%%", s1b2.p0WinPct)
	}
	if s3b3.p0WinPct < 45.0 || s3b3.p0WinPct > 65.0 {
		t.Errorf("3k/s vs Bot3: win%% = %.1f%%, want 45-65%%", s3b3.p0WinPct)
	}
	if s4b4.p0WinPct < 45.0 || s4b4.p0WinPct > 65.0 {
		t.Errorf("4k/s vs Bot4: win%% = %.1f%%, want 45-65%%", s4b4.p0WinPct)
	}
	if s6b5.p0WinPct < 40.0 || s6b5.p0WinPct > 65.0 {
		t.Errorf("6k/s vs Bot5: win%% = %.1f%%, want 40-65%%", s6b5.p0WinPct)
	}
	// Documented Conflict A: A single static Bot 5 calibrated so 6k/s wins 40-65% (~52%)
	// is ~1.68x faster than 3k/s, so 3k/s wins <5% (cannot simultaneously hit 15-35% and 40-65% for 6k/s).
	t.Logf("NOTE Conflict A (Bot5): 6k/s=%.1f%% (in 40-65%%), 3k/s=%.1f%% (target 15-35%% conflicts with 6k/s target)", s6b5.p0WinPct, s3b5.p0WinPct)
}

func TestBotSpellsVisiblyAffectBot(t *testing.T) {
	prof := duel.ProfileForSkill(3)
	const samples = 400
	measure := func(par int, curse deck.Curse) (avgDelay time.Duration, missRate float64, avgKeys float64) {
		rng := rand.New(rand.NewSource(9999))
		var totalD time.Duration
		var misses, keysSum, solves int
		for i := 0; i < samples; i++ {
			dec := duel.DecideBotRep(prof, par, curse, rng)
			totalD += dec.Delay
			if dec.Miss {
				misses++
			} else {
				keysSum += dec.Keys
				solves++
			}
		}
		return totalD / samples, float64(misses) / samples, float64(keysSum) / float64(solves)
	}

	baseD, baseMiss, baseKeys := measure(2, deck.CurseNone)
	fogD, fogMiss, _ := measure(2, deck.CurseFog)
	// LOCK increases EffectivePar (e.g. from 2 to 5) AND adds lock planning penalty.
	lockD, lockMiss, lockKeys := measure(5, deck.CurseLock)
	surgeD, surgeMiss, _ := measure(5, deck.CurseSurge)

	t.Logf("Bot3 spell effects: base=(%s, miss=%.1f%%, keys=%.2f) FOG=(%s, miss=%.1f%%) LOCK=(%s, miss=%.1f%%, keys=%.2f) SURGE=(%s, miss=%.1f%%)",
		baseD.Round(time.Millisecond), baseMiss*100, baseKeys,
		fogD.Round(time.Millisecond), fogMiss*100,
		lockD.Round(time.Millisecond), lockMiss*100, lockKeys,
		surgeD.Round(time.Millisecond), surgeMiss*100)

	if fogD < baseD+800*time.Millisecond || fogMiss <= baseMiss+0.05 {
		t.Errorf("FOG must visibly slow bot and raise miss rate: base=(%s, %.2f) fog=(%s, %.2f)", baseD, baseMiss, fogD, fogMiss)
	}
	if lockD < baseD+1500*time.Millisecond || lockKeys <= baseKeys+2.0 || lockMiss <= baseMiss+0.04 {
		t.Errorf("LOCK must visibly slow bot, raise keys, and raise miss rate: base=(%s, %.2f, %.2f) lock=(%s, %.2f, %.2f)",
			baseD, baseMiss, baseKeys, lockD, lockMiss, lockKeys)
	}
	if surgeD < baseD+1000*time.Millisecond || surgeMiss <= baseMiss+0.02 {
		t.Errorf("SURGE must visibly slow bot and raise miss rate: base=(%s, %.2f) surge=(%s, %.2f)", baseD, baseMiss, surgeD, surgeMiss)
	}
}
