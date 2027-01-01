package deck_test

import (
	"crypto/sha256"
	"fmt"
	"os"
	"slices"
	"testing"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
)

func TestLoadDeck(t *testing.T) {
	reps, err := deck.Load()
	if err != nil {
		t.Fatalf("Load() error: %v", err)
	}
	counts := map[string]int{}
	seenID := map[string]bool{}
	for _, r := range reps {
		if r.ID == "" {
			t.Fatalf("rep has empty ID")
		}
		if seenID[r.ID] {
			t.Fatalf("duplicate rep ID %q", r.ID)
		}
		seenID[r.ID] = true
		counts[r.Lesson]++
		wantTier := 1
		if r.Par >= 5 {
			wantTier = 3
		} else if r.Par >= 3 {
			wantTier = 2
		}
		if r.Tier != wantTier {
			t.Errorf("rep %s: par=%d tier=%d, want %d", r.ID, r.Par, r.Tier, wantTier)
		}
	}
	for _, lid := range []string{"1.1", "1.2", "1.3", "1.4", "1.5"} {
		if counts[lid] < 40 {
			t.Errorf("lesson %s has %d reps, want >= 40", lid, counts[lid])
		}
	}
	for _, lid := range deck.Lessons() {
		if counts[lid] < 20 {
			t.Errorf("lesson %s has %d reps, want >= 20", lid, counts[lid])
		}
	}
}

func TestLessonsComeFromTheDeck(t *testing.T) {
	all := deck.Lessons()
	if len(all) != 36 || all[0] != "1.1" || all[5] != "2.1" || all[35] != "8.6" {
		t.Fatalf("want all 36 lessons in teaching order, got %v", all)
	}
	all[0] = "changed"
	if deck.Lessons()[0] != "1.1" {
		t.Fatal("Lessons() must return a copy")
	}
	if !deck.HasLesson("8.6") || deck.HasLesson("9.1") || deck.HasLesson("") {
		t.Fatal("HasLesson is wrong")
	}
	for _, tc := range []struct{ a, b, want []string }{
		{nil, nil, []string{"1.1", "1.2"}},
		{[]string{"8.6", "2.1", "1.4"}, []string{"1.4", "1.3", "8.6", "9.9"}, []string{"1.1", "1.2", "1.4", "8.6"}},
		{[]string{"9.9", "2.1", "2.1"}, []string{"9.9"}, []string{"1.1", "1.2"}},
		{deck.Lessons(), deck.Lessons(), deck.Lessons()},
	} {
		if got := deck.CommonLessons(tc.a, tc.b); !slices.Equal(got, tc.want) {
			t.Errorf("CommonLessons(%v, %v) = %v, want %v", tc.a, tc.b, got, tc.want)
		}
	}
	raw, err := os.ReadFile("deck.json")
	if err != nil {
		t.Fatal(err)
	}
	if want := fmt.Sprintf("%x", sha256.Sum256(raw))[:16]; deck.Fingerprint() != want {
		t.Errorf("Fingerprint() = %q, want %q", deck.Fingerprint(), want)
	}
}

// Every lesson can be dealt by itself, and every exercise in the deck comes up at some point.
func TestEveryExerciseIsDealt(t *testing.T) {
	reps, _ := deck.Load()
	byLesson := map[string]int{}
	for _, r := range reps {
		byLesson[r.Lesson]++
	}
	for _, l := range deck.Lessons() {
		seen := map[string]bool{}
		for seed := uint64(0); seed < 40 && len(seen) < byLesson[l]; seed++ {
			d := deck.NewDealer(seed, []string{l})
			for idx := 1; idx <= 40; idx++ {
				r, ok := d.Next(idx, deck.CurseNone)
				if !ok || r.Lesson != l {
					t.Fatalf("lesson %s, index %d: dealt %q of lesson %q", l, idx, r.ID, r.Lesson)
				}
				seen[r.ID] = true
			}
		}
		if len(seen) != byLesson[l] {
			t.Errorf("lesson %s: only %d of %d exercises were dealt", l, len(seen), byLesson[l])
		}
	}
}

func TestDealerTiersAndFallback(t *testing.T) {
	allLessons := []string{"1.1", "1.2", "1.3", "1.4", "1.5"}
	d := deck.NewDealer(42, allLessons)
	for idx := 1; idx <= 30; idx++ {
		rep, ok := d.Next(idx, deck.CurseNone)
		if !ok {
			t.Fatalf("Next(%d, None) returned ok=false", idx)
		}
		switch {
		case idx <= 5:
			if rep.Tier != 1 {
				t.Errorf("idx %d: got tier %d, want 1", idx, rep.Tier)
			}
		case idx <= 12:
			if rep.Tier > 2 {
				t.Errorf("idx %d: got tier %d, want <= 2", idx, rep.Tier)
			}
		default:
			if rep.Tier > 3 {
				t.Errorf("idx %d: got tier %d, want <= 3", idx, rep.Tier)
			}
		}
	}

	// Lesson set lacking tier 3 (1.1 + 1.2 only has tiers 1 and 2)
	dBasic := deck.NewDealer(99, []string{"1.1", "1.2"})
	for idx := 1; idx <= 25; idx++ {
		rep, ok := dBasic.Next(idx, deck.CurseNone)
		if !ok {
			t.Fatalf("basic Next(%d) returned ok=false", idx)
		}
		if idx <= 5 && rep.Tier != 1 {
			t.Errorf("basic idx %d: got tier %d, want 1", idx, rep.Tier)
		}
		if rep.Tier > 2 {
			t.Errorf("basic idx %d: got tier %d, want <= 2", idx, rep.Tier)
		}
	}
}

func TestDealerDeterminismAcrossCurses(t *testing.T) {
	lessons := []string{"1.1", "1.2", "1.3", "1.4", "1.5"}
	d1 := deck.NewDealer(123456789, lessons)
	d2 := deck.NewDealer(123456789, lessons)

	curses := []deck.Curse{deck.CurseFog, deck.CurseLock, deck.CurseSurge}
	for idx := 1; idx <= 100; idx++ {
		r1, ok1 := d1.Next(idx, deck.CurseNone)
		if !ok1 {
			t.Fatalf("d1.Next(%d, None) ok=false", idx)
		}
		if idx%7 == 0 {
			// Apply a curse to d2 on this index, then check that subsequent uncursed indexes still match d1.
			c := curses[(idx/7)%len(curses)]
			_, _ = d2.Next(idx, c)
			continue
		}
		r2, ok2 := d2.Next(idx, deck.CurseNone)
		if !ok2 {
			t.Fatalf("d2.Next(%d, None) ok=false", idx)
		}
		if r1.ID != r2.ID {
			t.Fatalf("idx %d: d1 got %s, d2 got %s after curses", idx, r1.ID, r2.ID)
		}
	}
}

func TestDealerCurseLockAndSurge(t *testing.T) {
	// 1.1 and 1.2 have no lockable reps -> Lock always returns ok=false
	dBasic := deck.NewDealer(7, []string{"1.1", "1.2"})
	if dBasic.HasLockable() {
		t.Fatalf("expected 1.1+1.2 to have no lockable reps")
	}
	for idx := 1; idx <= 20; idx++ {
		if _, ok := dBasic.Next(idx, deck.CurseLock); ok {
			t.Fatalf("expected CurseLock to return ok=false on 1.1+1.2 at idx %d", idx)
		}
	}

	// 1.4 and 1.5 have lockable reps
	dFull := deck.NewDealer(7, []string{"1.1", "1.2", "1.3", "1.4", "1.5"})
	if !dFull.HasLockable() {
		t.Fatalf("expected full lessons to have lockable reps")
	}
	lockApplied := 0
	for idx := 1; idx <= 40; idx++ {
		rep, ok := dFull.Next(idx, deck.CurseLock)
		if ok {
			if len(rep.Locks) == 0 {
				t.Fatalf("idx %d: CurseLock returned ok=true for rep %s without locks", idx, rep.ID)
			}
			lockApplied++
		}
	}
	if lockApplied == 0 {
		t.Fatalf("expected at least one CurseLock to apply across 40 indexes")
	}

	// Surge picks highest available tier (tier 3 for full lessons, tier 2 for 1.1+1.2)
	repFull, ok := dFull.Next(1, deck.CurseSurge)
	if !ok || repFull.Tier != 3 {
		t.Fatalf("Surge on full lessons at idx 1: ok=%v tier=%d, want true & 3", ok, repFull.Tier)
	}
	repBasic, ok := dBasic.Next(1, deck.CurseSurge)
	if !ok || repBasic.Tier != 2 {
		t.Fatalf("Surge on 1.1+1.2 at idx 1: ok=%v tier=%d, want true & 2", ok, repBasic.Tier)
	}
}
