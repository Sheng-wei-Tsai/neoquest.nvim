package duel_test

import (
	"testing"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
)

func allLessons() []string {
	return []string{"1.1", "1.2", "1.3", "1.4", "1.5"}
}

func currentRep(m *duel.Match, p duel.Player) duel.DealtRep {
	return m.Snapshot(p).CurrentRep
}

func TestCritDamageSequenceAndTier3NonCrit(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	// Use 1.1+1.2 so idx 1..5 are tier 1; check 6 crits in a row by checking damage on tier 1 reps.
	// Wait: idx 6 might be tier 2, so let's verify Damage() directly AND via Match.
	wantCrits := []int{8, 8, 10, 10, 10, 12}
	for i, want := range wantCrits {
		combo := i + 1
		got := duel.CalcDamage(1, true, combo, 100, false, 0)
		if got != want {
			t.Errorf("tier 1 crit combo %d: got %d, want %d", combo, got, want)
		}
	}

	gotT3NonCrit := duel.CalcDamage(3, false, 1, 100, false, 0)
	if gotT3NonCrit != 9 {
		t.Errorf("tier 3 non-crit at combo 1: got %d, want 9", gotT3NonCrit)
	}

	// Also verify through Match for first 5 tier-1 crits
	m := duel.New(duel.ModeNormal, 42, allLessons(), t0)
	now := t0
	wantFirst5 := []int{8, 8, 10, 10, 10}
	for i, want := range wantFirst5 {
		now = now.Add(500 * time.Millisecond)
		rep := currentRep(m, duel.P0)
		if rep.Tier != 1 {
			t.Fatalf("idx %d expected tier 1, got %d", rep.Idx, rep.Tier)
		}
		outs, err := m.Apply(duel.P0, duel.Event{
			Kind:  duel.EvSolve,
			Round: 1,
			Idx:   rep.Idx,
			RepID: rep.ID,
			Keys:  rep.EffectivePar,
		}, now)
		if err != nil {
			t.Fatalf("solve %d err: %v", i+1, err)
		}
		var dmg int
		for _, o := range outs {
			if o.Kind == duel.OutEvent && o.EventKind == "attack" {
				dmg = o.Value
			}
		}
		if dmg != want {
			t.Errorf("match crit %d: got dmg %d, want %d", i+1, dmg, want)
		}
	}
}

func TestComebackDoublesOnlyCritAtOrBelow25HP(t *testing.T) {
	if got := duel.CalcDamage(1, true, 1, 25, false, 0); got != 16 {
		t.Errorf("25 HP tier1 crit combo1: got %d, want 16", got)
	}
	if got := duel.CalcDamage(1, true, 1, 26, false, 0); got != 8 {
		t.Errorf("26 HP tier1 crit combo1: got %d, want 8", got)
	}
	if got := duel.CalcDamage(1, false, 1, 25, false, 0); got != 5 {
		t.Errorf("25 HP tier1 non-crit combo1: got %d, want 5 (never doubled)", got)
	}
	if got := duel.CalcDamage(3, false, 1, 10, false, 0); got != 9 {
		t.Errorf("10 HP tier3 non-crit combo1: got %d, want 9 (never doubled)", got)
	}
}

func TestHitLandsAt1500msNot1499ms(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 1, allLessons(), t0)

	t1 := t0.Add(200 * time.Millisecond)
	rep := currentRep(m, duel.P0)
	if _, err := m.Apply(duel.P0, duel.Event{
		Kind: duel.EvSolve, Round: 1, Idx: rep.Idx, RepID: rep.ID, Keys: rep.EffectivePar,
	}, t1); err != nil {
		t.Fatalf("solve err: %v", err)
	}

	m.Tick(t1.Add(1499 * time.Millisecond))
	if hp := m.Snapshot(duel.P1).You.HP; hp != duel.MaxHP {
		t.Fatalf("at 1499ms: P1 HP = %d, want %d", hp, duel.MaxHP)
	}

	m.Tick(t1.Add(1500 * time.Millisecond))
	if hp := m.Snapshot(duel.P1).You.HP; hp != duel.MaxHP-8 {
		t.Fatalf("at 1500ms: P1 HP = %d, want MaxHP-8", hp)
	}
}

func TestCancelAtCombo3NotCombo2(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 5, allLessons(), t0)
	now := t0

	// Helper to solve a rep for player p with crit or non-crit
	solve := func(p duel.Player, crit bool) {
		now = now.Add(200 * time.Millisecond)
		rep := currentRep(m, p)
		keys := rep.EffectivePar
		if !crit {
			keys = rep.EffectivePar + 1
		}
		if _, err := m.Apply(p, duel.Event{
			Kind: duel.EvSolve, Round: 1, Idx: rep.Idx, RepID: rep.ID, Keys: keys,
		}, now); err != nil {
			t.Fatalf("solve err: %v", err)
		}
	}

	// Build P0 to combo 1, then P1 sends a 5-dmg non-crit, then P0 solves at combo 2 (should NOT cancel).
	solve(duel.P0, true) // P0 combo 1
	// Let P0's hit land on P1 so board is clean
	now = now.Add(2 * time.Second)
	m.Tick(now)

	solve(duel.P1, false) // P1 sends 5 dmg to P0 (tier 1 non-crit)
	solve(duel.P0, true)  // P0 combo 2 -> 8 dmg, NO cancel!
	s0 := m.Snapshot(duel.P0)
	if len(s0.Incoming) != 1 || s0.Incoming[0].Damage != 5 {
		t.Fatalf("at combo 2: expected 5 incoming unchanged, got %+v", s0.Incoming)
	}

	// Now let P1's 5 dmg land, then have P1 send 5 dmg again (or 6 via incoming), and P0 solves at combo 3!
	// Even better: advance to a fresh match and test exact numbers: at combo 3 with 6 incoming, a 10-dmg crit cancels 6 and sends 4.
	m2 := duel.New(duel.ModeNormal, 5, allLessons(), t0)
	now = t0
	// P0 does 2 crits (combo 2), wait for hits to land.
	for i := 0; i < 2; i++ {
		now = now.Add(200 * time.Millisecond)
		r := currentRep(m2, duel.P0)
		_, _ = m2.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	}
	now = now.Add(2 * time.Second)
	m2.Tick(now)
	// P1 sends 5 dmg (tier 1 non-crit) + we can also test with 8 dmg (tier 1 crit).
	// Wait: with 8 incoming, a 10-dmg crit cancels 8 and sends 2!
	// And with 2 crits (8+8=16) or 1 crit (8): let's test 1 crit (8 incoming) -> 10 cancels 8 and sends 2.
	// Also test exact 6 incoming: how to get 6 incoming? Sudden Death or tier 2 non-crit (7) or combo 3 non-crit (7).
	// Let's test both: P1 sends 8 incoming; P0 at combo 3 deals 10 -> cancels 8 and sends 2.
	now = now.Add(200 * time.Millisecond)
	r1 := currentRep(m2, duel.P1)
	_, _ = m2.Apply(duel.P1, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r1.Idx, RepID: r1.ID, Keys: r1.EffectivePar}, now) // 8 dmg to P0

	now = now.Add(200 * time.Millisecond)
	r0 := currentRep(m2, duel.P0)
	outs, err := m2.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r0.Idx, RepID: r0.ID, Keys: r0.EffectivePar}, now) // combo 3 -> 10 dmg
	if err != nil {
		t.Fatalf("combo 3 solve err: %v", err)
	}
	// With CancelMaxPercent=35 and CancelCostMult=2:
	// On an 8-dmg incoming hit, MinBleedDamage(8) = 6, so at most 2 dmg is cancelled
	// (spending 2*2=4 of P0's 10 dmg), leaving 6 dmg to bleed through to P0 and 6 residual dmg sent to P1.
	inc0 := m2.Snapshot(duel.P0).Incoming
	if len(inc0) != 1 || inc0[0].Damage != 6 {
		t.Fatalf("expected 6 bleed-through dmg remaining on P0 incoming, got %+v", inc0)
	}
	s1 := m2.Snapshot(duel.P1)
	if len(s1.Incoming) != 1 || s1.Incoming[0].Damage != 6 {
		t.Fatalf("expected 6 residual dmg sent to P1, got %+v (outs=%+v)", s1.Incoming, outs)
	}
	// A second rapid solve by P0 while the same hit is still in flight must NOT cancel below MinDamage (6).
	now = now.Add(200 * time.Millisecond)
	r0b := currentRep(m2, duel.P0)
	if _, err := m2.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r0b.Idx, RepID: r0b.ID, Keys: r0b.EffectivePar}, now); err != nil {
		t.Fatalf("combo 4 solve err: %v", err)
	}
	inc0After := m2.Snapshot(duel.P0).Incoming
	if len(inc0After) != 1 || inc0After[0].Damage != 6 {
		t.Fatalf("second cancel must not reduce hit below MinDamage=6, got %+v", inc0After)
	}
	if m2.Stats().P0Cancelled != 2 {
		t.Fatalf("expected P0Cancelled=2, got %d", m2.Stats().P0Cancelled)
	}
}

func TestEnergyAndCast(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 11, allLessons(), t0)
	now := t0

	// 4 crits -> 80 energy -> cast must fail without changing state
	for i := 0; i < 4; i++ {
		now = now.Add(300 * time.Millisecond)
		r := currentRep(m, duel.P0)
		_, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
		if err != nil {
			t.Fatalf("crit %d err: %v", i+1, err)
		}
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 80 {
		t.Fatalf("after 4 crits energy = %d, want 80", e)
	}
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseFog}, now); err == nil {
		t.Fatalf("expected cast at 80 energy to be rejected")
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 80 {
		t.Fatalf("after rejected cast energy = %d, want 80", e)
	}

	// 5th crit -> 100 energy -> cast succeeds and empties energy
	now = now.Add(300 * time.Millisecond)
	r := currentRep(m, duel.P0)
	_, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	if err != nil {
		t.Fatalf("crit 5 err: %v", err)
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 100 {
		t.Fatalf("after 5 crits energy = %d, want 100", e)
	}
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseFog}, now); err != nil {
		t.Fatalf("cast at 100 energy err: %v", err)
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 0 {
		t.Fatalf("after cast energy = %d, want 0", e)
	}
}

func TestLockCurseAppliesOnlyToLockableRepAndUsesLockPar(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 7, allLessons(), t0)
	now := t0

	// Give P0 100 energy via 5 crits, then cast LOCK on P1.
	for i := 0; i < 5; i++ {
		now = now.Add(300 * time.Millisecond)
		r := currentRep(m, duel.P0)
		_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	}
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseLock}, now); err != nil {
		t.Fatalf("cast LOCK err: %v", err)
	}

	// Advance P1 through reps until LOCK lands on a lockable rep.
	var lockedRep *duel.DealtRep
	for step := 0; step < 30; step++ {
		now = now.Add(500 * time.Millisecond)
		r := currentRep(m, duel.P1)
		if r.Curse == deck.CurseLock {
			cp := r
			lockedRep = &cp
			break
		}
		_, err := m.Apply(duel.P1, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
		if err != nil {
			t.Fatalf("P1 solve err: %v", err)
		}
		if m.Finished() {
			break
		}
	}
	if lockedRep == nil {
		t.Fatalf("LOCK never applied within 30 reps")
	}
	full, ok := deck.ByID(lockedRep.ID)
	if !ok || len(full.Locks) == 0 {
		t.Fatalf("LOCK applied to rep %s without locks", lockedRep.ID)
	}
	wantPar := full.Locks[lockedRep.LockKey]
	if lockedRep.EffectivePar != wantPar {
		t.Fatalf("LOCK effective par = %d, want %d", lockedRep.EffectivePar, wantPar)
	}
	// Solving with exactly EffectivePar (> base par) must be a crit (+20 energy)!
	eBefore := m.Snapshot(duel.P1).You.Energy
	now = now.Add(500 * time.Millisecond)
	_, err := m.Apply(duel.P1, duel.Event{
		Kind: duel.EvSolve, Round: 1, Idx: lockedRep.Idx, RepID: lockedRep.ID, Keys: lockedRep.EffectivePar,
	}, now)
	if err != nil {
		t.Fatalf("solve locked rep err: %v", err)
	}
	eAfter := m.Snapshot(duel.P1).You.Energy
	if eBefore < 100 && eAfter != eBefore+20 {
		t.Fatalf("solving locked rep at EffectivePar=%d did not count as crit: energy %d -> %d", lockedRep.EffectivePar, eBefore, eAfter)
	}
}

func TestMissShieldsNormalAndHardcore(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)

	// Normal mode: 3 shields, 4th miss costs 5 HP
	mn := duel.New(duel.ModeNormal, 1, allLessons(), t0)
	r := currentRep(mn, duel.P0)
	for i := 1; i <= 3; i++ {
		_, err := mn.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: 20}, t0.Add(time.Duration(i)*time.Second))
		if err != nil {
			t.Fatalf("miss %d err: %v", i, err)
		}
		s := mn.Snapshot(duel.P0).You
		if s.HP != duel.MaxHP || s.Shields != 3-i {
			t.Fatalf("after miss %d: HP=%d Shields=%d, want %d & %d", i, s.HP, s.Shields, duel.MaxHP, 3-i)
		}
	}
	_, _ = mn.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: 20}, t0.Add(4*time.Second))
	if hp := mn.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-5 {
		t.Fatalf("after 4th miss in Normal: HP=%d, want MaxHP-5", hp)
	}

	// Hardcore mode: 0 shields, 1st miss costs 8 HP
	mh := duel.New(duel.ModeHardcore, 1, allLessons(), t0)
	rh := currentRep(mh, duel.P0)
	_, _ = mh.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: rh.Idx, RepID: rh.ID, Keys: 20}, t0.Add(time.Second))
	if hp := mh.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-8 {
		t.Fatalf("after 1st miss in Hardcore: HP=%d, want %d", hp, duel.MaxHP-8)
	}
}

func TestSuddenDeathMultipliersAndIdleEnd(t *testing.T) {
	// Check rounding half-up: base 5 (tier 1 non-crit)
	// 1.5x at 90s -> 7.5 -> 8
	// 2.0x at 105s -> 10
	// 2.5x at 120s -> 12.5 -> 13
	if got := duel.CalcDamage(1, false, 1, 100, false, 90*time.Second); got != 8 {
		t.Errorf("90s SD 5*1.5: got %d, want 8", got)
	}
	if got := duel.CalcDamage(1, false, 1, 100, false, 105*time.Second); got != 10 {
		t.Errorf("105s SD 5*2.0: got %d, want 10", got)
	}
	if got := duel.CalcDamage(1, false, 1, 100, false, 120*time.Second); got != 13 {
		t.Errorf("120s SD 5*2.5: got %d, want 13", got)
	}

	// Idle match drain: 95s (-2), 100s (-2), 105s (-4) -> HP 98, 96, 92, and eventually ends.
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 1, allLessons(), t0)
	m.Tick(t0.Add(95 * time.Second))
	if hp := m.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-2 {
		t.Fatalf("at 95s: HP=%d, want MaxHP-2", hp)
	}
	m.Tick(t0.Add(100 * time.Second))
	if hp := m.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-4 {
		t.Fatalf("at 100s: HP=%d, want MaxHP-4", hp)
	}
	m.Tick(t0.Add(105 * time.Second))
	if hp := m.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-8 {
		t.Fatalf("at 105s: HP=%d, want %d", hp, duel.MaxHP-8)
	}

	// Advance until finished
	now := t0.Add(105 * time.Second)
	for i := 0; i < 60 && !m.Finished(); i++ {
		now = now.Add(5 * time.Second)
		m.Tick(now)
	}
	if !m.Finished() {
		t.Fatalf("idle match did not end during Sudden Death")
	}
	if m.Winner() != duel.WinnerDraw {
		t.Fatalf("identical idle match should draw, got %v", m.Winner())
	}
}

func TestSimultaneousZeroTieBreakAndHardcoreRounds(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	// P0 deals 1 crit (8 dmg), P1 deals 1 non-crit (5 dmg), then both sit idle until SD kills both at once.
	// Actually P1 has 92 HP and P0 has 95 HP, so P1 dies first.
	// To get simultaneous zero with different stats: both take equal damage, e.g. P0 does 1 crit (8 dmg) and misses enough?
	// Even simpler: P0 does 1 crit (8 dmg) and P1 does 1 crit (8 dmg), wait: P0 uses fewer keys (< par) so tie-break on keys!
	m := duel.New(duel.ModeNormal, 1, allLessons(), t0)
	r0 := currentRep(m, duel.P0)
	r1 := currentRep(m, duel.P1)
	// Find a rep with par >= 2 by advancing if needed, or just use Keys: 1 vs Keys: r1.EffectivePar.
	k0 := 1
	k1 := r1.EffectivePar
	if k1 == 1 {
		// Advance both 1 rep until par >= 2
		for step := 0; step < 10 && r1.EffectivePar < 2; step++ {
			t0 = t0.Add(300 * time.Millisecond)
			_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r0.Idx, RepID: r0.ID, Keys: r0.EffectivePar}, t0)
			_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r1.Idx, RepID: r1.ID, Keys: r1.EffectivePar}, t0)
			r0 = currentRep(m, duel.P0)
			r1 = currentRep(m, duel.P1)
		}
		k1 = r1.EffectivePar
	}
	t1 := t0.Add(300 * time.Millisecond)
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r0.Idx, RepID: r0.ID, Keys: k0}, t1)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r1.Idx, RepID: r1.ID, Keys: k1}, t1)
	// Now both have equal HP, equal damage dealt, equal crits, but P0 used fewer keys!
	// Drain via Sudden Death until both hit 0 simultaneously.
	now := t1
	for i := 0; i < 60 && !m.Finished(); i++ {
		now = now.Add(5 * time.Second)
		m.Tick(now)
	}
	if !m.Finished() || m.Winner() != duel.WinnerP0 {
		t.Fatalf("expected P0 win on fewer-keys tiebreak, got finished=%v winner=%v", m.Finished(), m.Winner())
	}

	// Hardcore: stops after 5 drawn rounds
	mh := duel.New(duel.ModeHardcore, 2, allLessons(), t0)
	now = t0
	roundsEnded := 0
	for i := 0; i < 400 && !mh.Finished(); i++ {
		now = now.Add(5 * time.Second)
		outs := mh.Tick(now)
		for _, o := range outs {
			if o.Kind == duel.OutRoundEnd {
				roundsEnded++
			}
		}
	}
	if !mh.Finished() || roundsEnded != 5 || mh.Winner() != duel.WinnerDraw {
		t.Fatalf("hardcore 5 drawn rounds: finished=%v rounds=%d winner=%v", mh.Finished(), roundsEnded, mh.Winner())
	}
}

func TestStaleAndDuplicateIgnoredWithoutPenalty(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 3, allLessons(), t0)
	r := currentRep(m, duel.P0)

	// Stale round, wrong idx, wrong rep id
	for _, ev := range []duel.Event{
		{Kind: duel.EvSolve, Round: 99, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar},
		{Kind: duel.EvSolve, Round: 1, Idx: r.Idx + 5, RepID: r.ID, Keys: r.EffectivePar},
		{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: "bogus", Keys: r.EffectivePar},
	} {
		if _, err := m.Apply(duel.P0, ev, t0.Add(500*time.Millisecond)); err != nil {
			t.Fatalf("expected stale/wrong event ignored without error, got %v", err)
		}
	}
	if m.Snapshot(duel.P0).You.Shields != 3 || m.Snapshot(duel.P0).You.HP != duel.MaxHP {
		t.Fatalf("stale events should not penalize")
	}

	// Solve once, then duplicate solve
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, t0.Add(500*time.Millisecond))
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, t0.Add(600*time.Millisecond))
	if m.Snapshot(duel.P0).You.Combo != 1 {
		t.Fatalf("duplicate solve should be ignored, combo=%d", m.Snapshot(duel.P0).You.Combo)
	}
}

func TestBurstSolvesAcceptedAndSub10msRejectedAsMiss(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 4, allLessons(), t0)

	// 5 solves received in one instant after a 3s stall -> all accepted
	stallTime := t0.Add(3 * time.Second)
	for i := 0; i < 5; i++ {
		r := currentRep(m, duel.P0)
		_, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, stallTime)
		if err != nil {
			t.Fatalf("burst solve %d err: %v", i+1, err)
		}
	}
	if c := m.Snapshot(duel.P0).You.Combo; c != 5 {
		t.Fatalf("after 5 burst solves at 3s: combo=%d, want 5", c)
	}

	// Below 10 ms per key since round started -> rejected and counts as a miss
	m2 := duel.New(duel.ModeNormal, 4, allLessons(), t0)
	r := currentRep(m2, duel.P0)
	// Keys = 2 -> min elapsed is 20ms; send at 19ms!
	_, _ = m2.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: 2}, t0.Add(19*time.Millisecond))
	s := m2.Snapshot(duel.P0).You
	if s.Combo != 0 || s.Shields != 2 {
		t.Fatalf("sub-10ms/key solve should count as miss: combo=%d shields=%d, want 0 & 2", s.Combo, s.Shields)
	}
}

func TestDisconnectGraceResumeThirdDisconnectAndBothVoid(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeNormal, 8, allLessons(), t0)

	// P0 attacks P1 at t0+200ms (hit lands at 1700ms).
	t1 := t0.Add(200 * time.Millisecond)
	r := currentRep(m, duel.P0)
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, t1)

	// Disconnect P1 at t1+500ms (1000ms remaining on hit).
	tDisc := t1.Add(500 * time.Millisecond)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, tDisc)

	// Wait 14.9s -> must NOT end, and hit must be frozen!
	tRec := tDisc.Add(14900 * time.Millisecond)
	m.Tick(tRec)
	if m.Finished() {
		t.Fatalf("match ended at 14.9s disconnect")
	}
	if hp := m.Snapshot(duel.P1).You.HP; hp != duel.MaxHP {
		t.Fatalf("hit landed while paused: HP=%d", hp)
	}
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvReconnect}, tRec)

	// Hit should land 1000ms after reconnect (not 999ms).
	m.Tick(tRec.Add(999 * time.Millisecond))
	if hp := m.Snapshot(duel.P1).You.HP; hp != duel.MaxHP {
		t.Fatalf("hit landed 1ms early after resume: HP=%d", hp)
	}
	m.Tick(tRec.Add(1000 * time.Millisecond))
	if hp := m.Snapshot(duel.P1).You.HP; hp != duel.MaxHP-8 {
		t.Fatalf("hit did not land at 1000ms after resume: HP=%d", hp)
	}

	// Second disconnect & reconnect OK, third loses at once!
	t2 := tRec.Add(2 * time.Second)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, t2)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvReconnect}, t2.Add(time.Second))
	if m.Finished() {
		t.Fatalf("2nd disconnect should not end match")
	}
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, t2.Add(2*time.Second))
	if !m.Finished() || m.Winner() != duel.WinnerP0 {
		t.Fatalf("3rd disconnect should lose at once: finished=%v winner=%v", m.Finished(), m.Winner())
	}

	// 15s timeout loses
	mTo := duel.New(duel.ModeNormal, 8, allLessons(), t0)
	_, _ = mTo.Apply(duel.P0, duel.Event{Kind: duel.EvDisconnect}, t0.Add(time.Second))
	mTo.Tick(t0.Add(16 * time.Second))
	if !mTo.Finished() || mTo.Winner() != duel.WinnerP1 {
		t.Fatalf("15s timeout should lose: finished=%v winner=%v", mTo.Finished(), mTo.Winner())
	}

	// Both disconnected past 15s -> void with no XP
	mBoth := duel.New(duel.ModeNormal, 8, allLessons(), t0)
	_, _ = mBoth.Apply(duel.P0, duel.Event{Kind: duel.EvDisconnect}, t0.Add(time.Second))
	_, _ = mBoth.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, t0.Add(2*time.Second))
	mBoth.Tick(t0.Add(18 * time.Second))
	if !mBoth.Finished() || mBoth.Winner() != duel.WinnerVoid || mBoth.EndReason() != "void" {
		t.Fatalf("both past limit should be void: finished=%v winner=%v reason=%q", mBoth.Finished(), mBoth.Winner(), mBoth.EndReason())
	}

	// Hit landing on the exact same tick as a disconnect resolves deterministically before pause.
	mSame := duel.New(duel.ModeNormal, 8, allLessons(), t0)
	tHitStart := t0.Add(200 * time.Millisecond)
	rSame := currentRep(mSame, duel.P0)
	_, _ = mSame.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: rSame.Idx, RepID: rSame.ID, Keys: rSame.EffectivePar}, tHitStart)
	tExact := tHitStart.Add(1500 * time.Millisecond)
	_, _ = mSame.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, tExact)
	if mSame.Snapshot(duel.P1).You.HP != duel.MaxHP-8 || mSame.Snapshot(duel.P0).Foe.HP != duel.MaxHP-8 {
		t.Fatalf("hit on same tick as disconnect should land identically for both views: P1=%d P0.Foe=%d",
			mSame.Snapshot(duel.P1).You.HP, mSame.Snapshot(duel.P0).Foe.HP)
	}
}

func TestBothDisconnectedPerPlayerDeadline(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)

	// P0 disconnects at t=0, P1 disconnects at t=5s.
	// At t=16s, P0 is past their 15s limit (16s), while P1 is at 11s.
	// P0 trying to reconnect at t=16s MUST NOT be allowed to continue.
	// Then when P1 reconnects at t=18s (13s < 15s), P1 wins!
	m := duel.New(duel.ModeNormal, 8, allLessons(), t0)
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvDisconnect}, t0)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, t0.Add(5*time.Second))

	// P0 tries to return after their own 15s limit
	_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvReconnect}, t0.Add(16*time.Second))
	// P1 returns within their own 15s limit (13s elapsed)
	_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvReconnect}, t0.Add(18*time.Second))

	if !m.Finished() || m.Winner() != duel.WinnerP1 || m.EndReason() != "disconnect" {
		t.Fatalf("expected P1 win after P0 exceeded 15s and P1 returned in time, got finished=%v winner=%v reason=%q",
			m.Finished(), m.Winner(), m.EndReason())
	}

	// Same setup, but P1 never returns -> at t=21s both are past 15s -> void!
	m2 := duel.New(duel.ModeNormal, 8, allLessons(), t0)
	_, _ = m2.Apply(duel.P0, duel.Event{Kind: duel.EvDisconnect}, t0)
	_, _ = m2.Apply(duel.P1, duel.Event{Kind: duel.EvDisconnect}, t0.Add(5*time.Second))
	_, _ = m2.Apply(duel.P0, duel.Event{Kind: duel.EvReconnect}, t0.Add(16*time.Second))
	m2.Tick(t0.Add(21 * time.Second))
	if !m2.Finished() || m2.Winner() != duel.WinnerVoid || m2.EndReason() != "void" {
		t.Fatalf("expected void when both exceed 15s even after late P0 reconnect attempt, got finished=%v winner=%v reason=%q",
			m2.Finished(), m2.Winner(), m2.EndReason())
	}
}

func TestTieBreakCountsMissKeysLandedDamageOnlyAndSuddenDeathMissMult(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)

	// 1. Sudden Death multiplies miss HP damage rounded half up (Normal 5 -> 8 at 90s, 10 at 105s, 13 at 120s; Hardcore 8 -> 12 at 90s).
	mn := duel.New(duel.ModeNormal, 1, allLessons(), t0)
	rn := currentRep(mn, duel.P0)
	// Burn 3 shields before Sudden Death
	for i := 1; i <= 3; i++ {
		_, _ = mn.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: rn.Idx, RepID: rn.ID, Keys: 10}, t0.Add(time.Duration(i)*time.Second))
	}
	// Miss at 90s (1.5x): 5*1.5 = 7.5 -> 8 HP lost
	_, _ = mn.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: rn.Idx, RepID: rn.ID, Keys: 10}, t0.Add(90*time.Second))
	if hp := mn.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-8 {
		t.Fatalf("Normal miss at 90s SD: HP=%d, want %d (-8)", hp, duel.MaxHP-8)
	}
	// Hardcore miss at 90s (1.5x): 8*1.5 = 12 HP lost
	mh := duel.New(duel.ModeHardcore, 1, allLessons(), t0)
	rh := currentRep(mh, duel.P0)
	_, _ = mh.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: rh.Idx, RepID: rh.ID, Keys: 10}, t0.Add(90*time.Second))
	if hp := mh.Snapshot(duel.P0).You.HP; hp != duel.MaxHP-12 {
		t.Fatalf("Hardcore miss at 90s SD: HP=%d, want %d (-12)", hp, duel.MaxHP-12)
	}

	// 2. Miss keys are counted in tie-break: P0 misses once (shield absorbs, 12 keys spent), P1 never misses; both drain to 0 in SD -> P1 wins on fewer keys!
	mk := duel.New(duel.ModeNormal, 1, allLessons(), t0)
	rk := currentRep(mk, duel.P0)
	_, _ = mk.Apply(duel.P0, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: rk.Idx, RepID: rk.ID, Keys: 12}, t0.Add(time.Second))
	now := t0.Add(time.Second)
	for i := 0; i < 60 && !mk.Finished(); i++ {
		now = now.Add(5 * time.Second)
		mk.Tick(now)
	}
	if !mk.Finished() || mk.Winner() != duel.WinnerP1 {
		t.Fatalf("expected P1 win on fewer keys after P0 spent 12 miss keys, got finished=%v winner=%v", mk.Finished(), mk.Winner())
	}

	// 3. Only landed damage counts (cancelled damage is NOT counted in stats/tie-break).
	mc := duel.New(duel.ModeNormal, 5, allLessons(), t0)
	now = t0
	// P0 does 2 crits (16 landed on P1)
	for i := 0; i < 2; i++ {
		now = now.Add(300 * time.Millisecond)
		r := currentRep(mc, duel.P0)
		_, _ = mc.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	}
	now = now.Add(2 * time.Second)
	mc.Tick(now)
	// P1 sends 8 dmg (in-flight), P0 at combo 3 deals 10 -> cancels 2 of P1's hit (spending 4 dmg)
	// so 6 bleeds through to P0 and 6 residual dmg is sent to P1.
	now = now.Add(300 * time.Millisecond)
	r1 := currentRep(mc, duel.P1)
	_, _ = mc.Apply(duel.P1, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r1.Idx, RepID: r1.ID, Keys: r1.EffectivePar}, now)
	now = now.Add(300 * time.Millisecond)
	r0 := currentRep(mc, duel.P0)
	_, _ = mc.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r0.Idx, RepID: r0.ID, Keys: r0.EffectivePar}, now)
	now = now.Add(2 * time.Second)
	mc.Tick(now)
	st := mc.Stats()
	if st.P1Damage != 6 {
		t.Fatalf("P1 partially-cancelled attack should count 6 landed damage (8 minus 2 cancelled), got %d", st.P1Damage)
	}
	if st.P0Cancelled != 2 {
		t.Fatalf("P0 cancelled should be 2, got %d", st.P0Cancelled)
	}
	if st.P0Damage != 22 {
		t.Fatalf("P0 landed damage should be 16+6=22 (excluding 4 spent on cancelling), got %d", st.P0Damage)
	}
}

func TestCastSeqMonotonicAcrossHardcoreRounds(t *testing.T) {
	t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
	m := duel.New(duel.ModeHardcore, 12, allLessons(), t0)
	now := t0

	// Round 1: P0 charges 100 energy and casts with CastSeq=1.
	for i := 0; i < 5; i++ {
		now = now.Add(300 * time.Millisecond)
		r := currentRep(m, duel.P0)
		_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	}
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseFog, CastSeq: 1}, now); err != nil {
		t.Fatalf("round 1 cast seq=1 err: %v", err)
	}

	// End round 1 by P1 self-KOing via Hardcore misses (13 misses * 8 = 104 HP).
	for m.Round() == 1 {
		now = now.Add(200 * time.Millisecond)
		r := currentRep(m, duel.P1)
		_, _ = m.Apply(duel.P1, duel.Event{Kind: duel.EvMiss, Round: 1, Idx: r.Idx, RepID: r.ID, Keys: 10}, now)
	}
	if m.Round() != 2 {
		t.Fatalf("expected round 2, got %d", m.Round())
	}

	// Round 2: P0 charges 100 energy again. Replaying CastSeq=1 MUST be ignored (energy stays 100).
	for i := 0; i < 5; i++ {
		now = now.Add(300 * time.Millisecond)
		r := currentRep(m, duel.P0)
		_, _ = m.Apply(duel.P0, duel.Event{Kind: duel.EvSolve, Round: 2, Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
	}
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseFog, CastSeq: 1}, now); err != nil {
		t.Fatalf("replayed cast seq=1 err: %v", err)
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 100 {
		t.Fatalf("replayed cast seq=1 across rounds spent energy: got %d, want 100", e)
	}
	// CastSeq=2 succeeds!
	if _, err := m.Apply(duel.P0, duel.Event{Kind: duel.EvCast, CastKind: deck.CurseSurge, CastSeq: 2}, now); err != nil {
		t.Fatalf("round 2 cast seq=2 err: %v", err)
	}
	if e := m.Snapshot(duel.P0).You.Energy; e != 0 {
		t.Fatalf("cast seq=2 should spend energy: got %d, want 0", e)
	}
}

func FuzzMatchInvariants(f *testing.F) {
	f.Add([]byte{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12})
	f.Fuzz(func(t *testing.T, data []byte) {
		t0 := time.Date(2026, 12, 25, 0, 0, 0, 0, time.UTC)
		run := func() (duel.Winner, string, int, int) {
			mode := duel.ModeNormal
			if len(data) > 0 && data[0]%2 == 1 {
				mode = duel.ModeHardcore
			}
			m := duel.New(mode, 42, allLessons(), t0)
			now := t0
			for i := 0; i < len(data) && !m.Finished(); i++ {
				b := data[i]
				p := duel.Player(b & 1)
				dt := time.Duration((b>>1)&0x0f)*100*time.Millisecond + 10*time.Millisecond
				now = now.Add(dt)
				r := currentRep(m, p)
				switch (b >> 5) & 7 {
				case 0, 1:
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvSolve, Round: m.Round(), Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar}, now)
				case 2:
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvSolve, Round: m.Round(), Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar + 2}, now)
				case 3:
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvMiss, Round: m.Round(), Idx: r.Idx, RepID: r.ID, Keys: r.EffectivePar*2 + 7}, now)
				case 4:
					curses := []deck.Curse{deck.CurseFog, deck.CurseLock, deck.CurseSurge}
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvCast, CastKind: curses[int(b)%3]}, now)
				case 5:
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvDisconnect}, now)
				case 6:
					_, _ = m.Apply(p, duel.Event{Kind: duel.EvReconnect}, now)
				case 7:
					m.Tick(now)
				}
				for _, pl := range []duel.Player{duel.P0, duel.P1} {
					st := m.Snapshot(pl).You
					if st.HP < 0 || st.HP > duel.MaxHP {
						t.Fatalf("HP out of bounds: %d", st.HP)
					}
					if st.Energy < 0 || st.Energy > 100 {
						t.Fatalf("Energy out of bounds: %d", st.Energy)
					}
				}
			}
			return m.Winner(), m.EndReason(), m.Snapshot(duel.P0).You.HP, m.Snapshot(duel.P1).You.HP
		}
		w1, r1, h01, h11 := run()
		w2, r2, h02, h12 := run()
		if w1 != w2 || r1 != r2 || h01 != h02 || h11 != h12 {
			t.Fatalf("non-deterministic match result: (%v,%s,%d,%d) vs (%v,%s,%d,%d)",
				w1, r1, h01, h11, w2, r2, h02, h12)
		}
	})
}
