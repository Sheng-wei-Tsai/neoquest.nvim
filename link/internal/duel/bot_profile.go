package duel

import (
	"math/rand"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
)

// BotProfile defines the timing, accuracy, and curse-sensitivity parameters
// for a practice bot skill level (1..5). Both the real bot client and the
// balance simulation use this exact profile.
type BotProfile struct {
	ThinkBase    time.Duration
	PerKey       time.Duration
	Jitter       time.Duration
	CritProb     float64
	MissProb     float64
	CastProb     float64
	FogPenalty   time.Duration
	LockPenalty  time.Duration
	SurgePenalty time.Duration
}

// BotDecision is the outcome of a bot attempting one dealt rep.
type BotDecision struct {
	Delay time.Duration
	Miss  bool
	Keys  int
}

// ProfileForSkill returns the calibrated BotProfile for skill 1..5.
func ProfileForSkill(skill int) BotProfile {
	switch skill {
	case 1:
		return BotProfile{
			ThinkBase:    1500 * time.Millisecond,
			PerKey:       1000 * time.Millisecond,
			Jitter:       900 * time.Millisecond,
			CritProb:     0.60,
			MissProb:     0.14,
			CastProb:     0.40,
			FogPenalty:   1200 * time.Millisecond,
			LockPenalty:  1000 * time.Millisecond,
			SurgePenalty: 700 * time.Millisecond,
		}
	case 2:
		return BotProfile{
			ThinkBase:    1250 * time.Millisecond,
			PerKey:       950 * time.Millisecond,
			Jitter:       750 * time.Millisecond,
			CritProb:     0.70,
			MissProb:     0.10,
			CastProb:     0.60,
			FogPenalty:   1100 * time.Millisecond,
			LockPenalty:  950 * time.Millisecond,
			SurgePenalty: 650 * time.Millisecond,
		}
	case 3:
		return BotProfile{
			ThinkBase:    960 * time.Millisecond,
			PerKey:       350 * time.Millisecond,
			Jitter:       450 * time.Millisecond,
			CritProb:     0.83,
			MissProb:     0.05,
			CastProb:     0.85,
			FogPenalty:   1000 * time.Millisecond,
			LockPenalty:  900 * time.Millisecond,
			SurgePenalty: 600 * time.Millisecond,
		}
	case 4:
		return BotProfile{
			ThinkBase:    800 * time.Millisecond,
			PerKey:       260 * time.Millisecond,
			Jitter:       420 * time.Millisecond,
			CritProb:     0.87,
			MissProb:     0.04,
			CastProb:     0.92,
			FogPenalty:   900 * time.Millisecond,
			LockPenalty:  850 * time.Millisecond,
			SurgePenalty: 550 * time.Millisecond,
		}
	default:
		return BotProfile{
			ThinkBase:    620 * time.Millisecond,
			PerKey:       175 * time.Millisecond,
			Jitter:       360 * time.Millisecond,
			CritProb:     0.92,
			MissProb:     0.02,
			CastProb:     1.00,
			FogPenalty:   800 * time.Millisecond,
			LockPenalty:  800 * time.Millisecond,
			SurgePenalty: 500 * time.Millisecond,
		}
	}
}

// DecideBotRep computes a bot's delay, miss/solve outcome, and key count for a rep,
// applying distinct penalties for FOG, LOCK, and SURGE curses.
func DecideBotRep(prof BotProfile, par int, curse deck.Curse, rng *rand.Rand) BotDecision {
	if par < 1 {
		par = 1
	}
	delay := prof.ThinkBase + time.Duration(par)*prof.PerKey
	if prof.Jitter > 0 {
		delay += time.Duration(rng.Int63n(int64(prof.Jitter) + 1))
	}
	critProb := prof.CritProb
	missProb := prof.MissProb

	switch curse {
	case deck.CurseFog:
		delay += prof.FogPenalty
		critProb *= 0.65
		missProb += 0.12
	case deck.CurseLock:
		delay += prof.LockPenalty
		critProb *= 0.70
		missProb += 0.10
	case deck.CurseSurge:
		delay += prof.SurgePenalty
		critProb *= 0.80
		missProb += 0.06
	}
	if missProb > 0.75 {
		missProb = 0.75
	}

	minDelay := time.Duration(par+4) * 15 * time.Millisecond
	if delay < minDelay {
		delay = minDelay
	}

	if rng.Float64() < missProb {
		return BotDecision{
			Delay: delay,
			Miss:  true,
			Keys:  OverrunLimit(par) + 1,
		}
	}
	keys := par
	if rng.Float64() >= critProb {
		keys = par + 1 + rng.Intn(2)
	}
	return BotDecision{
		Delay: delay,
		Miss:  false,
		Keys:  keys,
	}
}
