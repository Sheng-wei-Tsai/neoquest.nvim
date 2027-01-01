package deck

import (
	"crypto/sha256"
	_ "embed"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"sort"
	"sync"
)

//go:embed deck.json
var deckJSON []byte

// Curse identifies a spell applied to a rep.
type Curse string

const (
	CurseNone  Curse = ""
	CurseFog   Curse = "FOG"
	CurseLock  Curse = "LOCK"
	CurseSurge Curse = "SURGE"
)

// Rep is one duel exercise from the embedded deck. The deck also holds the text of some
// exercises. Only the game needs that, so it is not read here.
type Rep struct {
	ID      string         `json:"id"`
	Lesson  string         `json:"lesson"`
	Tier    int            `json:"tier"`
	Skill   string         `json:"skill"`
	Starter bool           `json:"starter"`
	Par     int            `json:"par"`
	Locks   map[string]int `json:"locks"`
}

var (
	loadOnce    sync.Once
	cached      []Rep
	cachedMap   map[string]Rep
	lessons     []string // in teaching order
	starters    []string
	lessonIndex map[string]int
	fingerprint string
	loadErr     error
)

func initDeck() {
	loadOnce.Do(func() {
		var reps []Rep
		if err := json.Unmarshal(deckJSON, &reps); err != nil {
			loadErr = fmt.Errorf("deck: unmarshal embedded deck.json: %w", err)
			return
		}
		m := make(map[string]Rep, len(reps))
		lessonIndex = make(map[string]int)
		for _, r := range reps {
			m[r.ID] = r
			if _, seen := lessonIndex[r.Lesson]; !seen {
				lessonIndex[r.Lesson] = len(lessons)
				lessons = append(lessons, r.Lesson)
				if r.Starter {
					starters = append(starters, r.Lesson)
				}
			}
		}
		cached = reps
		cachedMap = m
		sum := sha256.Sum256(deckJSON)
		fingerprint = hex.EncodeToString(sum[:FingerprintLen/2])
	})
}

// FingerprintLen is the number of hex digits in a deck fingerprint.
const FingerprintLen = 16

// Fingerprint identifies the deck: the start of the SHA-256 of deck.json. The game computes the same
// from its own copy. Two players can only play if it is equal, or they would see different exercises.
func Fingerprint() string {
	initDeck()
	return fingerprint
}

// Lessons returns the ids of all lessons in the deck, in teaching order.
func Lessons() []string {
	initDeck()
	return append([]string(nil), lessons...)
}

// HasLesson reports whether the deck has exercises for this lesson.
func HasLesson(id string) bool {
	initDeck()
	_, ok := lessonIndex[id]
	return ok
}

// CommonLessons returns the lessons that are in both lists, in teaching order. Every player has
// the starter lessons.
func CommonLessons(a, b []string) []string {
	initDeck()
	count := make([]int, len(lessons))
	for _, list := range [][]string{a, b} {
		has := make(map[string]bool, len(list)+len(starters))
		for _, l := range starters {
			has[l] = true
		}
		for _, l := range list {
			has[l] = true
		}
		for l := range has {
			if i, ok := lessonIndex[l]; ok {
				count[i]++
			}
		}
	}
	var out []string
	for i, l := range lessons {
		if count[i] == 2 {
			out = append(out, l)
		}
	}
	return out
}

// Load returns a copy of all embedded reps.
func Load() ([]Rep, error) {
	initDeck()
	if loadErr != nil {
		return nil, loadErr
	}
	out := make([]Rep, len(cached))
	copy(out, cached)
	return out, nil
}

// ByID looks up a rep by its ID.
func ByID(id string) (Rep, bool) {
	initDeck()
	if loadErr != nil {
		return Rep{}, false
	}
	r, ok := cachedMap[id]
	return r, ok
}

// Dealer deterministically deals reps for a match from a shared seed and lesson list.
// Rep selection is stateless with respect to curses so both players stay aligned
// on every uncursed index regardless of curses received.
type Dealer struct {
	seed        uint64
	byMaxTier   [4][]Rep // index 1..3: reps with tier <= t (or nearest lower/available tier)
	highestTier []Rep    // reps at the highest tier present in the lesson set
	hasLockable bool
}

// NewDealer constructs a Dealer restricted to these lessons.
// If ids is empty, it deals the starter lessons.
func NewDealer(seed uint64, ids []string) *Dealer {
	initDeck()
	if len(ids) == 0 {
		ids = starters
	}
	allowed := make(map[string]bool, len(ids))
	for _, l := range ids {
		allowed[l] = true
	}

	var filtered []Rep
	var byTier [4][]Rep
	hasLock := false
	maxTierFound := 0

	for _, r := range cached {
		if !allowed[r.Lesson] {
			continue
		}
		filtered = append(filtered, r)
		if r.Tier >= 1 && r.Tier <= 3 {
			byTier[r.Tier] = append(byTier[r.Tier], r)
			if r.Tier > maxTierFound {
				maxTierFound = r.Tier
			}
		}
		if len(r.Locks) > 0 {
			hasLock = true
		}
	}

	d := &Dealer{
		seed:        seed,
		hasLockable: hasLock,
	}

	if maxTierFound > 0 {
		d.highestTier = byTier[maxTierFound]
	} else {
		d.highestTier = filtered
	}

	// Build cumulative pools for max tier 1, 2, 3.
	// If a pool for tier <= t is empty (e.g. lesson set has no tier 1),
	// fall back to the lowest available tier.
	for t := 1; t <= 3; t++ {
		var pool []Rep
		for k := 1; k <= t; k++ {
			pool = append(pool, byTier[k]...)
		}
		if len(pool) == 0 {
			for k := t + 1; k <= 3; k++ {
				if len(byTier[k]) > 0 {
					pool = append(pool, byTier[k]...)
					break
				}
			}
		}
		if len(pool) == 0 {
			pool = filtered
		}
		d.byMaxTier[t] = pool
	}

	return d
}

// HasLockable reports whether any rep in this dealer's lesson pool has a LOCK entry.
func (d *Dealer) HasLockable() bool {
	return d.hasLockable
}

func maxTierForIndex(idx int) int {
	switch {
	case idx <= 5:
		return 1
	case idx <= 12:
		return 2
	default:
		return 3
	}
}

// splitmix64 produces a well-distributed deterministic hash for (seed, idx, tag).
func hashPick(seed uint64, idx int, tag uint64) uint64 {
	x := seed ^ (uint64(idx) * 0x9e3779b97f4a7c15) ^ (tag * 0xbf58476d1ce4e5b9)
	x += 0x9e3779b97f4a7c15
	x = (x ^ (x >> 30)) * 0xbf58476d1ce4e5b9
	x = (x ^ (x >> 27)) * 0x94d049bb133111eb
	return x ^ (x >> 31)
}

// Next returns the rep for 1-based index idx with the optional curse applied.
// Returns (rep, false) when the curse cannot apply to that rep (e.g., LOCK on a rep with no locks).
func (d *Dealer) Next(idx int, curse Curse) (Rep, bool) {
	if idx < 1 {
		idx = 1
	}
	mt := maxTierForIndex(idx)
	pool := d.byMaxTier[mt]
	if len(pool) == 0 {
		return Rep{}, false
	}

	base := pool[hashPick(d.seed, idx, 0)%uint64(len(pool))]

	switch curse {
	case CurseNone, CurseFog:
		return base, true
	case CurseLock:
		if len(base.Locks) == 0 {
			return base, false
		}
		return base, true
	case CurseSurge:
		if len(d.highestTier) == 0 {
			return base, false
		}
		surge := d.highestTier[hashPick(d.seed, idx, 2)%uint64(len(d.highestTier))]
		return surge, true
	default:
		return base, false
	}
}

// LockKey returns a deterministic locked key and its par for a lockable rep at idx.
func (d *Dealer) LockKey(rep Rep, idx int) (string, int, bool) {
	if len(rep.Locks) == 0 {
		return "", 0, false
	}
	keys := make([]string, 0, len(rep.Locks))
	for k := range rep.Locks {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	k := keys[hashPick(d.seed, idx, 1)%uint64(len(keys))]
	return k, rep.Locks[k], true
}
