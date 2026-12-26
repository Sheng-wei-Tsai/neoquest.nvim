package duel

import "time"

// Binding game constants from docs/superpowers/specs/2026-12-25-duel-design.md.
const (
	MaxHP     = 150 // keep in step with MAX_HP in lua/neoquest/arcade/duel.lua
	MaxEnergy = 100

	BaseSolveDamage = 5
	BaseCritDamage  = 8

	Tier2Bonus = 2
	Tier3Bonus = 4

	ComboTier1At    = 3
	ComboTier1Bonus = 2
	ComboTier2At    = 6
	ComboTier2Bonus = 4

	ComebackHPThreshold = 25
	ComebackCritMult    = 2

	HitDelay         = 1500 * time.Millisecond
	CancelMinCombo   = 3
	CancelMaxPercent = 35 // at most 35% of any incoming hit can be cancelled; at least 65% always gets through
	CancelCostMult   = 2  // each 1 dmg cancelled spends 2 dmg of the countering solve

	CritEnergy = 20
	CastCost   = 100

	NormalShields   = 3
	NormalMissDmg   = 5
	HardcoreShields = 0
	HardcoreMissDmg = 8

	OverrunParMult   = 2
	OverrunParOffset = 6

	SuddenDeathStart         = 90 * time.Second
	SuddenDeathStep          = 15 * time.Second
	SuddenDeathDrainInterval = 5 * time.Second
	SuddenDeathBaseDrain     = 2
	SuddenDeathStepDrain     = 2

	HardcoreWinsToWin = 2
	HardcoreMaxRounds = 5

	MinMsPerKey     = 10 * time.Millisecond
	DisconnectGrace = 15 * time.Second
	MaxDisconnects  = 2 // 3rd disconnect loses at once
)

// MinBleedDamage returns the minimum damage from an incoming hit that always
// gets through even when countered at combo >= CancelMinCombo.
func MinBleedDamage(origDamage int) int {
	if origDamage <= 0 {
		return 0
	}
	maxCancel := (origDamage * CancelMaxPercent) / 100
	bleed := origDamage - maxCancel
	if bleed < 1 {
		bleed = 1
	}
	return bleed
}

// OverrunLimit returns the maximum allowed keys before a rep counts as a miss.
func OverrunLimit(effectivePar int) int {
	return OverrunParMult*effectivePar + OverrunParOffset
}

// SuddenDeathDrain returns the HP drained per 5 s tick at elapsed round time.
// Returns 0 before SuddenDeathStart.
func SuddenDeathDrain(roundElapsed time.Duration) int {
	if roundElapsed < SuddenDeathStart {
		return 0
	}
	step := int((roundElapsed - SuddenDeathStart) / SuddenDeathStep)
	return SuddenDeathBaseDrain + step*SuddenDeathStepDrain
}

// SuddenDeathScale multiplies damage during Sudden Death (1.5x at 90s, +0.5x per 15s),
// rounded half up.
func SuddenDeathScale(dmg int, roundElapsed time.Duration) int {
	if roundElapsed < SuddenDeathStart {
		return dmg
	}
	step := int((roundElapsed - SuddenDeathStart) / SuddenDeathStep)
	num := 3 + step
	return (dmg*num + 1) / 2
}

// CalcDamage computes the damage of a single solve according to the spec rules.
// surge disables the tier bonus ("解開沒有等級加成").
func CalcDamage(tier int, isCrit bool, combo int, attackerHP int, surge bool, roundElapsed time.Duration) int {
	dmg := BaseSolveDamage
	if isCrit {
		dmg = BaseCritDamage
	}
	if !surge {
		switch tier {
		case 2:
			dmg += Tier2Bonus
		case 3:
			dmg += Tier3Bonus
		}
	}
	switch {
	case combo >= ComboTier2At:
		dmg += ComboTier2Bonus
	case combo >= ComboTier1At:
		dmg += ComboTier1Bonus
	}
	if isCrit && attackerHP <= ComebackHPThreshold {
		dmg *= ComebackCritMult
	}
	return SuddenDeathScale(dmg, roundElapsed)
}
