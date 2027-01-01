package proto

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"slices"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
)

var (
	ErrVersionMismatch = errors.New("protocol version mismatch")
	// ErrOutdated is an ErrVersionMismatch where the server is the newer side.
	ErrOutdated = fmt.Errorf("%w: server is newer", ErrVersionMismatch)
)

func validTokenStr(s string, minLen, maxLen int) bool {
	if len(s) < minLen || len(s) > maxLen {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_') {
			return false
		}
	}
	return true
}

func validErrCode(s string) bool {
	if len(s) < 1 || len(s) > 32 {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if !((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '_') {
			return false
		}
	}
	return true
}

func validPlainASCII(s string, maxLen int) bool {
	if len(s) > maxLen {
		return false
	}
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c < 0x20 || c > 0x7e {
			return false
		}
	}
	return true
}

func decodeStrictNum(data []byte, dst any) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.UseNumber()
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	return ensureEOF(dec)
}

func parseOptInt(n json.Number, minV, maxV int) (int, error) {
	if n == "" {
		if minV > 0 {
			return 0, errors.New("missing required integer")
		}
		return 0, nil
	}
	return parseBoundedInt(n, minV, maxV)
}

type rawPlayerSnap struct {
	HP        json.Number `json:"hp"`
	Energy    json.Number `json:"energy"`
	Combo     json.Number `json:"combo"`
	Shields   json.Number `json:"shields"`
	RoundWins json.Number `json:"round_wins"`
}

func validatePlayerSnap(r rawPlayerSnap) (duel.PlayerSnapshot, error) {
	hp, err := parseOptInt(r.HP, 0, duel.MaxHP)
	if err != nil {
		return duel.PlayerSnapshot{}, errors.New("invalid hp")
	}
	nrg, err := parseOptInt(r.Energy, 0, duel.MaxEnergy)
	if err != nil {
		return duel.PlayerSnapshot{}, errors.New("invalid energy")
	}
	combo, err := parseOptInt(r.Combo, 0, 10000)
	if err != nil {
		return duel.PlayerSnapshot{}, errors.New("invalid combo")
	}
	sh, err := parseOptInt(r.Shields, 0, 10)
	if err != nil {
		return duel.PlayerSnapshot{}, errors.New("invalid shields")
	}
	rw, err := parseOptInt(r.RoundWins, 0, 10)
	if err != nil {
		return duel.PlayerSnapshot{}, errors.New("invalid round_wins")
	}
	return duel.PlayerSnapshot{
		HP:        hp,
		Energy:    nrg,
		Combo:     combo,
		Shields:   sh,
		RoundWins: rw,
	}, nil
}

type rawRoundScore struct {
	Round      json.Number `json:"round"`
	YourDamage json.Number `json:"your_damage"`
	FoeDamage  json.Number `json:"foe_damage"`
	Result     string      `json:"result"`
}

type rawStats struct {
	YourDamage    json.Number     `json:"your_damage"`
	FoeDamage     json.Number     `json:"foe_damage"`
	YourCancelled json.Number     `json:"your_cancelled"`
	FoeCancelled  json.Number     `json:"foe_cancelled"`
	YourCrits     json.Number     `json:"your_crits"`
	FoeCrits      json.Number     `json:"foe_crits"`
	YourKeys      json.Number     `json:"your_keys"`
	FoeKeys       json.Number     `json:"foe_keys"`
	BestCombo     json.Number     `json:"best_combo"`
	YourWins      json.Number     `json:"your_wins"`
	FoeWins       json.Number     `json:"foe_wins"`
	Rounds        json.Number     `json:"rounds"`
	RoundScores   []rawRoundScore `json:"round_scores"`
}

func validateStats(r *rawStats) (*StatsPayload, error) {
	if r == nil {
		return nil, nil
	}
	yd, err := parseOptInt(r.YourDamage, 0, 100000)
	if err != nil {
		return nil, err
	}
	fd, err := parseOptInt(r.FoeDamage, 0, 100000)
	if err != nil {
		return nil, err
	}
	ycancel, err := parseOptInt(r.YourCancelled, 0, 100000)
	if err != nil {
		return nil, err
	}
	fcancel, err := parseOptInt(r.FoeCancelled, 0, 100000)
	if err != nil {
		return nil, err
	}
	yc, err := parseOptInt(r.YourCrits, 0, 10000)
	if err != nil {
		return nil, err
	}
	fc, err := parseOptInt(r.FoeCrits, 0, 10000)
	if err != nil {
		return nil, err
	}
	yk, err := parseOptInt(r.YourKeys, 0, 1000000)
	if err != nil {
		return nil, err
	}
	fk, err := parseOptInt(r.FoeKeys, 0, 1000000)
	if err != nil {
		return nil, err
	}
	bc, err := parseOptInt(r.BestCombo, 0, 10000)
	if err != nil {
		return nil, err
	}
	yw, err := parseOptInt(r.YourWins, 0, 10)
	if err != nil {
		return nil, err
	}
	fw, err := parseOptInt(r.FoeWins, 0, 10)
	if err != nil {
		return nil, err
	}
	rn, err := parseOptInt(r.Rounds, 0, 20)
	if err != nil {
		return nil, err
	}
	if len(r.RoundScores) > 20 {
		return nil, errors.New("too many round_scores")
	}
	var roundScores []RoundScorePayload
	if len(r.RoundScores) > 0 {
		roundScores = make([]RoundScorePayload, 0, len(r.RoundScores))
		for _, rs := range r.RoundScores {
			rnum, err := parseBoundedInt(rs.Round, 1, 20)
			if err != nil {
				return nil, errors.New("invalid round_scores round")
			}
			ryd, err := parseOptInt(rs.YourDamage, 0, 100000)
			if err != nil {
				return nil, errors.New("invalid round_scores your_damage")
			}
			rfd, err := parseOptInt(rs.FoeDamage, 0, 100000)
			if err != nil {
				return nil, errors.New("invalid round_scores foe_damage")
			}
			switch rs.Result {
			case "win", "loss", "draw":
			default:
				return nil, errors.New("invalid round_scores result")
			}
			roundScores = append(roundScores, RoundScorePayload{
				Round:      rnum,
				YourDamage: ryd,
				FoeDamage:  rfd,
				Result:     rs.Result,
			})
		}
	}
	return &StatsPayload{
		YourDamage:    yd,
		FoeDamage:     fd,
		YourCancelled: ycancel,
		FoeCancelled:  fcancel,
		YourCrits:     yc,
		FoeCrits:      fc,
		YourKeys:      yk,
		FoeKeys:       fk,
		BestCombo:     bc,
		YourWins:      yw,
		FoeWins:       fw,
		Rounds:        rn,
		RoundScores:   roundScores,
	}, nil
}

// SanitizeServerMessage strictly decodes an untrusted server message by type,
// validates all fields (including local deck rep IDs, nicknames, bounds, and sizes),
// rejects any network-originated "link" message, and returns a freshly encoded JSON
// payload built exclusively from validated known fields.
// If the message is a valid "room" message, resumeToken is also returned.
func SanitizeServerMessage(data []byte) (sanitized []byte, resumeToken string, err error) {
	if len(data) == 0 || len(data) > MaxMessageBytes {
		return nil, "", errors.New("server message size out of bounds")
	}
	for _, b := range data {
		if b < 0x20 || b == 0x7f {
			return nil, "", errors.New("raw control byte in server payload")
		}
	}
	if err := checkJSONDepth(data, MaxJSONDepth); err != nil {
		return nil, "", err
	}

	var peek struct {
		Type string `json:"t"`
	}
	if err := json.Unmarshal(data, &peek); err != nil || peek.Type == "" {
		return nil, "", errors.New("malformed server json")
	}

	switch peek.Type {
	case "link":
		return nil, "", errors.New("forged link message from network")

	case "welcome":
		var raw struct {
			T string      `json:"t"`
			V json.Number `json:"v"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		v, err := parseBoundedInt(raw.V, 1, 1000)
		if err != nil {
			return nil, "", errors.New("invalid welcome version")
		}
		if v > Version {
			return nil, "", ErrOutdated
		}
		if v != Version {
			return nil, "", ErrVersionMismatch
		}
		b, err := json.Marshal(struct {
			T string `json:"t"`
			V int    `json:"v"`
		}{T: "welcome", V: v})
		return b, "", err

	case "room":
		var raw struct {
			T       string      `json:"t"`
			Code    string      `json:"code"`
			Token   string      `json:"token"`
			You     json.Number `json:"you"`
			Players []string    `json:"players"`
			Mode    string      `json:"mode"`
			Lessons []string    `json:"lessons"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		code, ok := NormalizeRoomCode(raw.Code)
		if !ok {
			return nil, "", errors.New("invalid room code")
		}
		if !validTokenStr(raw.Token, 16, 64) {
			return nil, "", errors.New("invalid resume token")
		}
		you, err := parseOptInt(raw.You, 0, 1)
		if err != nil {
			return nil, "", errors.New("invalid seat")
		}
		if len(raw.Players) != 2 {
			return nil, "", errors.New("invalid players array")
		}
		players := make([]string, 2)
		for i, name := range raw.Players {
			if name != "" && !ValidNickname(name) {
				return nil, "", errors.New("invalid player nickname")
			}
			players[i] = name
		}
		if raw.Mode != "normal" && raw.Mode != "hardcore" {
			return nil, "", errors.New("invalid room mode")
		}
		// Only what a server with the same deck can send: known lessons in order, each once
		lessons := deck.CommonLessons(raw.Lessons, raw.Lessons)
		if !slices.Equal(raw.Lessons, lessons) {
			return nil, "", errors.New("invalid lessons list")
		}
		b, err := json.Marshal(struct {
			T       string   `json:"t"`
			Code    string   `json:"code"`
			Token   string   `json:"token"`
			You     int      `json:"you"`
			Players []string `json:"players"`
			Mode    string   `json:"mode"`
			Lessons []string `json:"lessons"`
		}{
			T:       "room",
			Code:    code,
			Token:   raw.Token,
			You:     you,
			Players: players,
			Mode:    raw.Mode,
			Lessons: lessons,
		})
		return b, raw.Token, err

	case "countdown":
		var raw struct {
			T     string      `json:"t"`
			Round json.Number `json:"round"`
			Ms    json.Number `json:"ms"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		round, err := parseBoundedInt(raw.Round, 1, 20)
		if err != nil {
			return nil, "", errors.New("invalid countdown round")
		}
		ms, err := parseOptInt(raw.Ms, 0, 60000)
		if err != nil {
			return nil, "", errors.New("invalid countdown ms")
		}
		b, err := json.Marshal(struct {
			T     string `json:"t"`
			Round int    `json:"round"`
			Ms    int    `json:"ms"`
		}{T: "countdown", Round: round, Ms: ms})
		return b, "", err

	case "deal":
		var raw struct {
			T       string      `json:"t"`
			Round   json.Number `json:"round"`
			Idx     json.Number `json:"idx"`
			Rep     string      `json:"rep"`
			Curse   string      `json:"curse"`
			LockKey string      `json:"lock_key"`
			Par     json.Number `json:"par"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		round, err := parseBoundedInt(raw.Round, 1, 20)
		if err != nil {
			return nil, "", errors.New("invalid deal round")
		}
		idx, err := parseBoundedInt(raw.Idx, 1, 100000)
		if err != nil {
			return nil, "", errors.New("invalid deal idx")
		}
		localRep, ok := deck.ByID(raw.Rep)
		if !ok {
			return nil, "", errors.New("unknown rep id")
		}
		switch raw.Curse {
		case "", "FOG", "LOCK", "SURGE":
		default:
			return nil, "", errors.New("invalid deal curse")
		}
		if raw.LockKey != "" {
			if _, exists := localRep.Locks[raw.LockKey]; !exists {
				return nil, "", errors.New("invalid lock_key for rep")
			}
		}
		par, err := parseOptInt(raw.Par, 0, 1000)
		if err != nil {
			return nil, "", errors.New("invalid deal par")
		}
		b, err := json.Marshal(struct {
			T       string `json:"t"`
			Round   int    `json:"round"`
			Idx     int    `json:"idx"`
			Rep     string `json:"rep"`
			Curse   string `json:"curse,omitempty"`
			LockKey string `json:"lock_key,omitempty"`
			Par     int    `json:"par,omitempty"`
		}{
			T:       "deal",
			Round:   round,
			Idx:     idx,
			Rep:     localRep.ID,
			Curse:   raw.Curse,
			LockKey: raw.LockKey,
			Par:     par,
		})
		return b, "", err

	case "state":
		var raw struct {
			T        string        `json:"t"`
			Seq      json.Number   `json:"seq"`
			Round    json.Number   `json:"round"`
			You      rawPlayerSnap `json:"you"`
			Foe      rawPlayerSnap `json:"foe"`
			Incoming []struct {
				Damage json.Number `json:"damage"`
				InMs   json.Number `json:"in_ms"`
			} `json:"incoming"`
			SuddenMs json.Number `json:"sudden_ms"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		seq, err := parseOptInt(raw.Seq, 0, 10000000)
		if err != nil {
			return nil, "", errors.New("invalid seq")
		}
		round, err := parseOptInt(raw.Round, 0, 20)
		if err != nil {
			return nil, "", errors.New("invalid state round")
		}
		you, err := validatePlayerSnap(raw.You)
		if err != nil {
			return nil, "", err
		}
		foe, err := validatePlayerSnap(raw.Foe)
		if err != nil {
			return nil, "", err
		}
		if len(raw.Incoming) > 64 {
			return nil, "", errors.New("too many incoming hits")
		}
		inc := make([]duel.IncomingView, 0, len(raw.Incoming))
		for _, h := range raw.Incoming {
			d, err := parseBoundedInt(h.Damage, 1, 1000)
			if err != nil {
				return nil, "", errors.New("invalid incoming damage")
			}
			ms, err := parseOptInt(h.InMs, 0, 60000)
			if err != nil {
				return nil, "", errors.New("invalid incoming in_ms")
			}
			inc = append(inc, duel.IncomingView{Damage: d, InMs: ms})
		}
		suddenMs, err := parseOptInt(raw.SuddenMs, 0, 600000)
		if err != nil {
			return nil, "", errors.New("invalid sudden_ms")
		}
		b, err := json.Marshal(StateMessage{
			Type:     "state",
			Seq:      seq,
			Round:    round,
			You:      you,
			Foe:      foe,
			Incoming: inc,
			SuddenMs: suddenMs,
		})
		return b, "", err

	case "event":
		var raw struct {
			T     string      `json:"t"`
			Kind  string      `json:"kind"`
			By    json.Number `json:"by"`
			Value json.Number `json:"value"`
			Curse string      `json:"curse"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		switch raw.Kind {
		case "attack", "cancel", "miss", "cast", "drain", "hit":
		default:
			return nil, "", errors.New("invalid event kind")
		}
		by, err := parseOptInt(raw.By, 0, 1)
		if err != nil {
			return nil, "", errors.New("invalid event by")
		}
		val, err := parseOptInt(raw.Value, 0, 1000)
		if err != nil {
			return nil, "", errors.New("invalid event value")
		}
		switch raw.Curse {
		case "", "FOG", "LOCK", "SURGE":
		default:
			return nil, "", errors.New("invalid event curse")
		}
		b, err := json.Marshal(struct {
			T     string `json:"t"`
			Kind  string `json:"kind"`
			By    int    `json:"by"`
			Value int    `json:"value,omitempty"`
			Curse string `json:"curse,omitempty"`
		}{T: "event", Kind: raw.Kind, By: by, Value: val, Curse: raw.Curse})
		return b, "", err

	case "peer":
		var raw struct {
			T       string      `json:"t"`
			Status  string      `json:"status"`
			GraceMs json.Number `json:"grace_ms"`
			Name    string      `json:"name"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		switch raw.Status {
		case "join_request", "disconnected", "reconnected", "left":
		default:
			return nil, "", errors.New("invalid peer status")
		}
		grace, err := parseOptInt(raw.GraceMs, 0, 60000)
		if err != nil {
			return nil, "", errors.New("invalid grace_ms")
		}
		if raw.Name != "" && !ValidNickname(raw.Name) {
			return nil, "", errors.New("invalid peer nickname")
		}
		b, err := json.Marshal(struct {
			T       string `json:"t"`
			Status  string `json:"status"`
			GraceMs int    `json:"grace_ms,omitempty"`
			Name    string `json:"name,omitempty"`
		}{T: "peer", Status: raw.Status, GraceMs: grace, Name: raw.Name})
		return b, "", err

	case "round_end":
		var raw struct {
			T      string      `json:"t"`
			Round  json.Number `json:"round"`
			Winner string      `json:"winner"`
			Reason string      `json:"reason"`
			Stats  *rawStats   `json:"stats"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		round, err := parseBoundedInt(raw.Round, 1, 20)
		if err != nil {
			return nil, "", errors.New("invalid round_end round")
		}
		switch raw.Winner {
		case "win", "loss", "draw", "void":
		default:
			return nil, "", errors.New("invalid round_end winner")
		}
		switch raw.Reason {
		case "ko", "rounds", "forfeit", "disconnect", "void":
		default:
			return nil, "", errors.New("invalid round_end reason")
		}
		stats, err := validateStats(raw.Stats)
		if err != nil {
			return nil, "", err
		}
		b, err := json.Marshal(struct {
			T      string        `json:"t"`
			Round  int           `json:"round"`
			Winner string        `json:"winner"`
			Reason string        `json:"reason"`
			Stats  *StatsPayload `json:"stats,omitempty"`
		}{T: "round_end", Round: round, Winner: raw.Winner, Reason: raw.Reason, Stats: stats})
		return b, "", err

	case "match_end":
		var raw struct {
			T       string    `json:"t"`
			Result  string    `json:"result"`
			Reason  string    `json:"reason"`
			Stats   *rawStats `json:"stats"`
			MatchID string    `json:"match_id"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		switch raw.Result {
		case "win", "loss", "draw", "void":
		default:
			return nil, "", errors.New("invalid match_end result")
		}
		switch raw.Reason {
		case "ko", "rounds", "forfeit", "disconnect", "void":
		default:
			return nil, "", errors.New("invalid match_end reason")
		}
		if !validTokenStr(raw.MatchID, 1, 64) {
			return nil, "", errors.New("invalid match_id")
		}
		stats, err := validateStats(raw.Stats)
		if err != nil {
			return nil, "", err
		}
		b, err := json.Marshal(struct {
			T       string        `json:"t"`
			Result  string        `json:"result"`
			Reason  string        `json:"reason"`
			Stats   *StatsPayload `json:"stats,omitempty"`
			MatchID string        `json:"match_id"`
		}{T: "match_end", Result: raw.Result, Reason: raw.Reason, Stats: stats, MatchID: raw.MatchID})
		return b, "", err

	case "error":
		var raw struct {
			T    string `json:"t"`
			Code string `json:"code"`
			Msg  string `json:"msg"`
		}
		if err := decodeStrictNum(data, &raw); err != nil {
			return nil, "", err
		}
		if !validErrCode(raw.Code) {
			return nil, "", errors.New("invalid error code")
		}
		if !validPlainASCII(raw.Msg, 160) {
			return nil, "", errors.New("invalid error msg")
		}
		b, err := json.Marshal(struct {
			T    string `json:"t"`
			Code string `json:"code"`
			Msg  string `json:"msg,omitempty"`
		}{T: "error", Code: raw.Code, Msg: raw.Msg})
		return b, "", err

	default:
		return nil, "", errors.New("unknown server message type")
	}
}
