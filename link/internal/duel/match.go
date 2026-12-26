package duel

import (
	"errors"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
)

type Mode string

const (
	ModeNormal   Mode = "normal"
	ModeHardcore Mode = "hardcore"
)

type Player int

const (
	P0 Player = 0
	P1 Player = 1
)

func (p Player) Other() Player {
	if p == P0 {
		return P1
	}
	return P0
}

type Winner int

const (
	WinnerNone Winner = -1
	WinnerP0   Winner = 0
	WinnerP1   Winner = 1
	WinnerDraw Winner = 2
	WinnerVoid Winner = 3
)

type EventKind int

const (
	EvSolve EventKind = iota
	EvMiss
	EvCast
	EvForfeit
	EvDisconnect
	EvReconnect
)

type Event struct {
	Kind     EventKind
	Round    int
	Idx      int
	RepID    string
	Keys     int
	CastKind deck.Curse
	CastSeq  int
}

type OutKind int

const (
	OutDeal OutKind = iota
	OutEvent
	OutPeer
	OutRoundEnd
	OutMatchEnd
)

type DealtRep struct {
	Round        int
	Idx          int
	ID           string
	Tier         int
	Par          int
	EffectivePar int
	Curse        deck.Curse
	LockKey      string
}

type IncomingHit struct {
	Damage    int
	MinDamage int
	LandAt    time.Duration // in active roundElapsed time
}

type IncomingView struct {
	Damage int `json:"damage"`
	InMs   int `json:"in_ms"`
}

type PlayerSnapshot struct {
	HP        int `json:"hp"`
	Energy    int `json:"energy"`
	Combo     int `json:"combo"`
	Shields   int `json:"shields"`
	RoundWins int `json:"round_wins"`
}

type State struct {
	Round      int
	You        PlayerSnapshot
	Foe        PlayerSnapshot
	Incoming   []IncomingView
	SuddenMs   int
	Paused     bool
	Finished   bool
	CurrentRep DealtRep
	NextRep    DealtRep
}

type RoundScore struct {
	Round    int
	P0Damage int
	P1Damage int
	Winner   Winner
}

type MatchStats struct {
	P0Damage    int
	P1Damage    int
	P0Cancelled int
	P1Cancelled int
	P0Crits     int
	P1Crits     int
	P0Keys      int
	P1Keys      int
	P0BestCombo int
	P1BestCombo int
	P0Wins      int
	P1Wins      int
	Rounds      int
	RoundScores []RoundScore
	ForfeitedBy Player // -1 if none
}

type Out struct {
	Kind      OutKind
	To        Player // for OutDeal
	Deal      DealtRep
	EventKind string // "attack", "cancel", "miss", "cast", "drain", "hit"
	By        Player
	Value     int
	CastKind  deck.Curse
	Peer      Player
	PeerState string // "disconnected", "reconnected"
	GraceMs   int
	Round     int
	Winner    Winner
	Reason    string
	Stats     MatchStats
}

type playerState struct {
	hp          int
	energy      int
	combo       int
	bestCombo   int
	shields     int
	roundWins   int
	current     DealtRep
	next        DealtRep
	nextDealIdx int

	pendingCurses []deck.Curse
	incoming      []IncomingHit

	// Per-round stats (for simultaneous-zero tiebreak and anti-cheat)
	roundDamage    int
	roundCrits     int
	roundKeys      int // all keys spent this round (solves + misses)
	roundSolveKeys int // accepted solve keys (for 10ms/key anti-cheat)
	lastCastSeq    int

	// Match-wide stats
	totalDamage    int
	totalCancelled int
	totalCrits     int
	totalKeys      int

	// Disconnect tracking
	disconnected      bool
	disconnects       int
	disconnectElapsed time.Duration
}

type Match struct {
	mode    Mode
	seed    uint64
	lessons []string
	dealer  *deck.Dealer

	round        int
	roundElapsed time.Duration
	nextDrainAt  time.Duration
	lastNow      time.Time
	paused       bool

	finished    bool
	winner      Winner
	endReason   string
	forfeitedBy Player
	roundScores []RoundScore

	players [2]playerState
}

var (
	ErrMatchFinished = errors.New("match already finished")
	ErrNotEnoughNRG  = errors.New("not enough energy to cast")
	ErrInvalidCurse  = errors.New("invalid or unavailable curse")
	ErrInvalidPlayer = errors.New("invalid player")
)

func New(mode Mode, seed uint64, lessons []string, now time.Time) *Match {
	if mode != ModeHardcore {
		mode = ModeNormal
	}
	ls := make([]string, len(lessons))
	copy(ls, lessons)
	m := &Match{
		mode:        mode,
		seed:        seed,
		lessons:     ls,
		lastNow:     now,
		winner:      WinnerNone,
		forfeitedBy: Player(-1),
	}
	m.startRound(1)
	return m
}

func (m *Match) startRound(round int) []Out {
	m.round = round
	m.roundElapsed = 0
	m.nextDrainAt = SuddenDeathStart + SuddenDeathDrainInterval
	// Derive per-round seed deterministically so every round has fresh reps.
	roundSeed := m.seed ^ (uint64(round-1) * 0x9e3779b97f4a7c15)
	m.dealer = deck.NewDealer(roundSeed, m.lessons)

	shields := NormalShields
	if m.mode == ModeHardcore {
		shields = HardcoreShields
	}

	var outs []Out
	for i := 0; i < 2; i++ {
		p := &m.players[i]
		p.hp = MaxHP
		p.energy = 0
		p.combo = 0
		p.shields = shields
		p.pendingCurses = nil
		p.incoming = nil
		p.roundDamage = 0
		p.roundCrits = 0
		p.roundKeys = 0
		p.roundSolveKeys = 0
		p.nextDealIdx = 1

		p.current = m.dealOne(p)
		p.next = m.dealOne(p)
		outs = append(outs,
			Out{Kind: OutDeal, To: Player(i), Deal: p.current},
			Out{Kind: OutDeal, To: Player(i), Deal: p.next},
		)
	}
	return outs
}

// InitialDeals returns the initial two dealt reps (current + look-ahead) for both players.
func (m *Match) InitialDeals() []Out {
	var outs []Out
	for i := 0; i < 2; i++ {
		p := &m.players[i]
		outs = append(outs,
			Out{Kind: OutDeal, To: Player(i), Deal: p.current},
			Out{Kind: OutDeal, To: Player(i), Deal: p.next},
		)
	}
	return outs
}

func (m *Match) dealOne(p *playerState) DealtRep {
	idx := p.nextDealIdx
	p.nextDealIdx++

	var chosen deck.Rep
	var applied deck.Curse
	var lockKey string
	var effPar int

	if len(p.pendingCurses) > 0 {
		c := p.pendingCurses[0]
		if rep, ok := m.dealer.Next(idx, c); ok {
			p.pendingCurses = p.pendingCurses[1:]
			chosen = rep
			applied = c
			effPar = rep.Par
			if c == deck.CurseLock {
				if lk, lp, lok := m.dealer.LockKey(rep, idx); lok {
					lockKey = lk
					effPar = lp
				}
			}
		}
	}
	if chosen.ID == "" {
		chosen, _ = m.dealer.Next(idx, deck.CurseNone)
		effPar = chosen.Par
	}

	return DealtRep{
		Round:        m.round,
		Idx:          idx,
		ID:           chosen.ID,
		Tier:         chosen.Tier,
		Par:          chosen.Par,
		EffectivePar: effPar,
		Curse:        applied,
		LockKey:      lockKey,
	}
}

func (m *Match) Round() int        { return m.round }
func (m *Match) Finished() bool    { return m.finished }
func (m *Match) Winner() Winner    { return m.winner }
func (m *Match) EndReason() string { return m.endReason }
func (m *Match) Paused() bool      { return m.paused }
func (m *Match) Mode() Mode        { return m.mode }
func (m *Match) HasLockable() bool { return m.dealer.HasLockable() }

func (m *Match) Stats() MatchStats {
	rs := make([]RoundScore, len(m.roundScores))
	copy(rs, m.roundScores)
	return MatchStats{
		P0Damage:    m.players[0].totalDamage,
		P1Damage:    m.players[1].totalDamage,
		P0Cancelled: m.players[0].totalCancelled,
		P1Cancelled: m.players[1].totalCancelled,
		P0Crits:     m.players[0].totalCrits,
		P1Crits:     m.players[1].totalCrits,
		P0Keys:      m.players[0].totalKeys,
		P1Keys:      m.players[1].totalKeys,
		P0BestCombo: m.players[0].bestCombo,
		P1BestCombo: m.players[1].bestCombo,
		P0Wins:      m.players[0].roundWins,
		P1Wins:      m.players[1].roundWins,
		Rounds:      m.round,
		RoundScores: rs,
		ForfeitedBy: m.forfeitedBy,
	}
}

func (m *Match) Snapshot(p Player) State {
	you := &m.players[p]
	foe := &m.players[p.Other()]
	inc := make([]IncomingView, 0, len(you.incoming))
	for _, h := range you.incoming {
		rem := h.LandAt - m.roundElapsed
		if rem < 0 {
			rem = 0
		}
		inc = append(inc, IncomingView{
			Damage: h.Damage,
			InMs:   int(rem / time.Millisecond),
		})
	}
	suddenMs := 0
	if m.roundElapsed < SuddenDeathStart {
		suddenMs = int((SuddenDeathStart - m.roundElapsed) / time.Millisecond)
	}
	return State{
		Round: m.round,
		You: PlayerSnapshot{
			HP:        you.hp,
			Energy:    you.energy,
			Combo:     you.combo,
			Shields:   you.shields,
			RoundWins: you.roundWins,
		},
		Foe: PlayerSnapshot{
			HP:        foe.hp,
			Energy:    foe.energy,
			Combo:     foe.combo,
			Shields:   foe.shields,
			RoundWins: foe.roundWins,
		},
		Incoming:   inc,
		SuddenMs:   suddenMs,
		Paused:     m.paused,
		Finished:   m.finished,
		CurrentRep: you.current,
		NextRep:    you.next,
	}
}

// Tick advances the match clock to now, resolving landing hits, Sudden Death drain,
// and disconnect timeouts in exact chronological order.
func (m *Match) Tick(now time.Time) []Out {
	if m.finished {
		return nil
	}
	if !now.After(m.lastNow) {
		return nil
	}
	dt := now.Sub(m.lastNow)
	m.lastNow = now

	if m.paused {
		return m.advancePaused(dt)
	}
	return m.advanceActive(dt)
}

func (m *Match) advancePaused(dt time.Duration) []Out {
	for i := 0; i < 2; i++ {
		if m.players[i].disconnected {
			m.players[i].disconnectElapsed += dt
		}
	}
	p0Out := m.players[0].disconnected && m.players[0].disconnectElapsed >= DisconnectGrace
	p1Out := m.players[1].disconnected && m.players[1].disconnectElapsed >= DisconnectGrace

	if m.players[0].disconnected && m.players[1].disconnected {
		if p0Out && p1Out {
			return m.finishMatch(WinnerVoid, "void")
		}
		return nil
	}
	if p0Out {
		return m.finishMatch(WinnerP1, "disconnect")
	}
	if p1Out {
		return m.finishMatch(WinnerP0, "disconnect")
	}
	return nil
}

func (m *Match) advanceActive(dt time.Duration) []Out {
	target := m.roundElapsed + dt
	var outs []Out

	for !m.finished {
		// Find earliest scheduled timestamp <= target.
		nextT := target + 1
		if m.nextDrainAt <= target && m.nextDrainAt < nextT {
			nextT = m.nextDrainAt
		}
		for i := 0; i < 2; i++ {
			for _, h := range m.players[i].incoming {
				if h.LandAt <= target && h.LandAt < nextT {
					nextT = h.LandAt
				}
			}
		}
		if nextT > target {
			m.roundElapsed = target
			break
		}

		m.roundElapsed = nextT

		// Land all hits scheduled at nextT on both players.
		for i := 0; i < 2; i++ {
			p := &m.players[i]
			attacker := &m.players[Player(i).Other()]
			kept := p.incoming[:0]
			for _, h := range p.incoming {
				if h.LandAt <= nextT {
					p.hp -= h.Damage
					if p.hp < 0 {
						p.hp = 0
					}
					attacker.roundDamage += h.Damage
					attacker.totalDamage += h.Damage
					outs = append(outs, Out{
						Kind:      OutEvent,
						EventKind: "hit",
						By:        Player(i).Other(),
						Value:     h.Damage,
					})
				} else {
					kept = append(kept, h)
				}
			}
			p.incoming = kept
		}

		// Apply Sudden Death drain if scheduled at nextT.
		if m.nextDrainAt == nextT {
			drain := SuddenDeathDrain(nextT)
			if drain > 0 {
				for i := 0; i < 2; i++ {
					m.players[i].hp -= drain
					if m.players[i].hp < 0 {
						m.players[i].hp = 0
					}
				}
				outs = append(outs, Out{
					Kind:      OutEvent,
					EventKind: "drain",
					By:        P0,
					Value:     drain,
				})
			}
			m.nextDrainAt += SuddenDeathDrainInterval
		}

		// Check if round ended at nextT.
		if m.players[0].hp <= 0 || m.players[1].hp <= 0 {
			outs = append(outs, m.resolveRoundEnd()...)
			// Remaining dt belongs to the next round only on future ticks;
			// stop advancing the ended round.
			break
		}
	}

	return outs
}

func (m *Match) resolveRoundEnd() []Out {
	p0 := &m.players[0]
	p1 := &m.players[1]

	var rw Winner
	switch {
	case p0.hp <= 0 && p1.hp <= 0:
		rw = m.tieBreak()
	case p0.hp <= 0:
		rw = WinnerP1
	default:
		rw = WinnerP0
	}

	switch rw {
	case WinnerP0:
		p0.roundWins++
	case WinnerP1:
		p1.roundWins++
	}

	m.roundScores = append(m.roundScores, RoundScore{
		Round:    m.round,
		P0Damage: p0.roundDamage,
		P1Damage: p1.roundDamage,
		Winner:   rw,
	})

	outs := []Out{{
		Kind:   OutRoundEnd,
		Round:  m.round,
		Winner: rw,
		Reason: "ko",
		Stats:  m.Stats(),
	}}

	if m.mode == ModeNormal {
		outs = append(outs, m.finishMatch(rw, "ko")...)
		return outs
	}

	// Hardcore: best of 3 (first to 2 wins), max 5 rounds.
	if p0.roundWins >= HardcoreWinsToWin {
		outs = append(outs, m.finishMatch(WinnerP0, "ko")...)
		return outs
	}
	if p1.roundWins >= HardcoreWinsToWin {
		outs = append(outs, m.finishMatch(WinnerP1, "ko")...)
		return outs
	}
	if m.round >= HardcoreMaxRounds {
		mw := WinnerDraw
		if p0.roundWins > p1.roundWins {
			mw = WinnerP0
		} else if p1.roundWins > p0.roundWins {
			mw = WinnerP1
		}
		outs = append(outs, m.finishMatch(mw, "rounds")...)
		return outs
	}

	outs = append(outs, m.startRound(m.round+1)...)
	return outs
}

func (m *Match) tieBreak() Winner {
	p0 := &m.players[0]
	p1 := &m.players[1]
	if p0.roundDamage != p1.roundDamage {
		if p0.roundDamage > p1.roundDamage {
			return WinnerP0
		}
		return WinnerP1
	}
	if p0.roundCrits != p1.roundCrits {
		if p0.roundCrits > p1.roundCrits {
			return WinnerP0
		}
		return WinnerP1
	}
	if p0.roundKeys != p1.roundKeys {
		if p0.roundKeys < p1.roundKeys {
			return WinnerP0
		}
		return WinnerP1
	}
	return WinnerDraw
}

func (m *Match) finishMatch(w Winner, reason string) []Out {
	m.finished = true
	m.winner = w
	m.endReason = reason
	return []Out{{
		Kind:   OutMatchEnd,
		Round:  m.round,
		Winner: w,
		Reason: reason,
		Stats:  m.Stats(),
	}}
}

// Apply processes one player event at timestamp now.
func (m *Match) Apply(p Player, ev Event, now time.Time) ([]Out, error) {
	if p != P0 && p != P1 {
		return nil, ErrInvalidPlayer
	}
	if m.finished {
		return nil, ErrMatchFinished
	}

	outs := m.Tick(now)
	if m.finished {
		return outs, nil
	}

	switch ev.Kind {
	case EvDisconnect:
		return append(outs, m.applyDisconnect(p)...), nil
	case EvReconnect:
		return append(outs, m.applyReconnect(p)...), nil
	case EvForfeit:
		m.forfeitedBy = p
		return append(outs, m.finishMatch(Winner(p.Other()), "forfeit")...), nil
	}

	// Gameplay events are ignored while paused.
	if m.paused {
		return outs, nil
	}

	switch ev.Kind {
	case EvSolve:
		return append(outs, m.applySolve(p, ev)...), nil
	case EvMiss:
		return append(outs, m.applyMiss(p, ev)...), nil
	case EvCast:
		castOuts, err := m.applyCast(p, ev.CastKind, ev.CastSeq)
		if err != nil {
			return outs, err
		}
		return append(outs, castOuts...), nil
	default:
		return outs, nil
	}
}

func (m *Match) applyDisconnect(p Player) []Out {
	ps := &m.players[p]
	if ps.disconnected {
		return nil
	}
	ps.disconnects++
	if ps.disconnects > MaxDisconnects {
		return m.finishMatch(Winner(p.Other()), "disconnect")
	}
	ps.disconnected = true
	ps.disconnectElapsed = 0
	m.paused = true
	return []Out{{
		Kind:      OutPeer,
		Peer:      p,
		PeerState: "disconnected",
		GraceMs:   int(DisconnectGrace / time.Millisecond),
	}}
}

func (m *Match) applyReconnect(p Player) []Out {
	ps := &m.players[p]
	if !ps.disconnected {
		return nil
	}
	other := &m.players[p.Other()]

	// Judge this player's own 15s deadline BEFORE accepting reconnect.
	if ps.disconnectElapsed >= DisconnectGrace {
		if other.disconnected && other.disconnectElapsed >= DisconnectGrace {
			return m.finishMatch(WinnerVoid, "void")
		}
		if !other.disconnected {
			return m.finishMatch(Winner(p.Other()), "disconnect")
		}
		// Other player is still within their grace window; keep this player timed out.
		return nil
	}

	ps.disconnected = false
	ps.disconnectElapsed = 0

	// If the opponent already exceeded their 15s limit, this returning player wins.
	if other.disconnected && other.disconnectElapsed >= DisconnectGrace {
		return m.finishMatch(Winner(p), "disconnect")
	}

	if !m.players[0].disconnected && !m.players[1].disconnected {
		m.paused = false
	}
	return []Out{{
		Kind:      OutPeer,
		Peer:      p,
		PeerState: "reconnected",
		GraceMs:   0,
	}}
}

func (m *Match) applySolve(p Player, ev Event) []Out {
	ps := &m.players[p]
	cur := ps.current

	// Stale round, wrong index, wrong rep id or duplicate solve: ignore without penalty.
	if ev.Round != cur.Round || ev.Idx != cur.Idx || ev.RepID != cur.ID {
		return nil
	}

	// Anti-cheat & overrun checks: count as miss (still count keys spent).
	if ev.Keys <= 0 || ev.Keys > OverrunLimit(cur.EffectivePar) {
		if ev.Keys > 0 {
			ps.roundKeys += ev.Keys
			ps.totalKeys += ev.Keys
		}
		return m.penalizeMiss(p)
	}
	newSolveKeys := ps.roundSolveKeys + ev.Keys
	if m.roundElapsed < time.Duration(newSolveKeys)*MinMsPerKey {
		ps.roundKeys += ev.Keys
		ps.totalKeys += ev.Keys
		return m.penalizeMiss(p)
	}

	// Accepted solve!
	ps.roundSolveKeys = newSolveKeys
	ps.roundKeys += ev.Keys
	ps.totalKeys += ev.Keys

	isCrit := ev.Keys <= cur.EffectivePar
	ps.combo++
	if ps.combo > ps.bestCombo {
		ps.bestCombo = ps.combo
	}
	if isCrit {
		ps.roundCrits++
		ps.totalCrits++
		ps.energy += CritEnergy
		if ps.energy > MaxEnergy {
			ps.energy = MaxEnergy
		}
	}

	dmg := CalcDamage(cur.Tier, isCrit, ps.combo, ps.hp, cur.Curse == deck.CurseSurge, m.roundElapsed)

	var outs []Out
	remaining := dmg

	// At combo >= 3, cancel incoming hits first (oldest first),
	// up to each hit's cancelable portion so at least MinDamage always bleeds through.
	// Each 1 dmg cancelled spends CancelCostMult dmg from the countering solve.
	if ps.combo >= CancelMinCombo && len(ps.incoming) > 0 {
		cancelled := 0
		kept := ps.incoming[:0]
		for _, h := range ps.incoming {
			maxAffordable := remaining / CancelCostMult
			if maxAffordable > 0 && h.Damage > h.MinDamage {
				canCancel := h.Damage - h.MinDamage
				if canCancel > maxAffordable {
					canCancel = maxAffordable
				}
				cancelled += canCancel
				h.Damage -= canCancel
				remaining -= canCancel * CancelCostMult
			}
			if h.Damage > 0 {
				kept = append(kept, h)
			}
		}
		ps.incoming = kept
		if cancelled > 0 {
			ps.totalCancelled += cancelled
			outs = append(outs, Out{
				Kind:      OutEvent,
				EventKind: "cancel",
				By:        p,
				Value:     cancelled,
			})
		}
	}

	if remaining > 0 {
		foe := &m.players[p.Other()]
		foe.incoming = append(foe.incoming, IncomingHit{
			Damage:    remaining,
			MinDamage: MinBleedDamage(remaining),
			LandAt:    m.roundElapsed + HitDelay,
		})
		outs = append(outs, Out{
			Kind:      OutEvent,
			EventKind: "attack",
			By:        p,
			Value:     remaining,
		})
	}

	// Advance to look-ahead rep and deal a fresh look-ahead rep.
	ps.current = ps.next
	ps.next = m.dealOne(ps)
	outs = append(outs, Out{
		Kind: OutDeal,
		To:   p,
		Deal: ps.next,
	})
	return outs
}

func (m *Match) applyMiss(p Player, ev Event) []Out {
	cur := m.players[p].current
	if ev.Round != cur.Round || ev.Idx != cur.Idx || ev.RepID != cur.ID {
		return nil
	}
	if ev.Keys > 0 {
		m.players[p].roundKeys += ev.Keys
		m.players[p].totalKeys += ev.Keys
	}
	return m.penalizeMiss(p)
}

func (m *Match) penalizeMiss(p Player) []Out {
	ps := &m.players[p]
	ps.combo = 0
	var outs []Out
	if ps.shields > 0 {
		ps.shields--
		outs = append(outs, Out{
			Kind:      OutEvent,
			EventKind: "miss",
			By:        p,
			Value:     0,
		})
		return outs
	}
	missDmg := NormalMissDmg
	if m.mode == ModeHardcore {
		missDmg = HardcoreMissDmg
	}
	missDmg = SuddenDeathScale(missDmg, m.roundElapsed)
	ps.hp -= missDmg
	if ps.hp < 0 {
		ps.hp = 0
	}
	outs = append(outs, Out{
		Kind:      OutEvent,
		EventKind: "miss",
		By:        p,
		Value:     missDmg,
	})
	if ps.hp <= 0 {
		outs = append(outs, m.resolveRoundEnd()...)
	}
	return outs
}

func (m *Match) applyCast(p Player, kind deck.Curse, seq int) ([]Out, error) {
	switch kind {
	case deck.CurseFog, deck.CurseSurge:
	case deck.CurseLock:
		if !m.dealer.HasLockable() {
			return nil, ErrInvalidCurse
		}
	default:
		return nil, ErrInvalidCurse
	}
	ps := &m.players[p]
	// Reject replayed or non-increasing cast sequence numbers without spending energy.
	if seq > 0 && seq <= ps.lastCastSeq {
		return nil, nil
	}
	if ps.energy < CastCost {
		return nil, ErrNotEnoughNRG
	}
	if seq > 0 {
		ps.lastCastSeq = seq
	}
	ps.energy = 0
	foe := &m.players[p.Other()]
	foe.pendingCurses = append(foe.pendingCurses, kind)
	return []Out{{
		Kind:      OutEvent,
		EventKind: "cast",
		By:        p,
		CastKind:  kind,
	}}, nil
}
