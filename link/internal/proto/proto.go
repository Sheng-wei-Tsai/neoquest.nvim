package proto

import (
	"bytes"
	"crypto/sha256"
	"crypto/x509"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math"
	"net"
	"slices"
	"strconv"
	"strings"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/duel"
)

const (
	Version         = 2
	Build           = "0.2.0" // version of this helper, and of its release link-v<Build>
	MaxMessageBytes = 4096
	MaxJSONDepth    = 8
	RoomCodeLen     = 6
	RoomCodeAlpha   = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	PinBase64URLLen = 43 // SHA-256 (32 bytes) in base64.RawURLEncoding
)

// Limits of the cleared list in a hello. Helper 0.1.0 refuses more than 16 entries before it looks at
// the version, so they must stay as they are.
const (
	maxClearedEntries  = 16
	maxClearedEntryLen = 64
	deckEntryPrefix    = "deck:"
)

// Why a server refuses a hello, as error codes for the player who sent it.
const (
	CodeVersion  = "version"  // the server is older. Helper 0.1.0 says this too.
	CodeOutdated = "outdated" // the player is older
	CodeDeck     = "deck"     // the exercises differ, and nobody can tell who is older
)

// ClientMessage is a validated inbound message from a client.
type ClientMessage struct {
	Type    string
	V       int
	Name    string
	Cleared []string
	Deck    string // fingerprint of the player's deck, "" if missing or malformed
	Build   string // version of the player's helper, "" if missing or malformed
	Resume  string
	Mode    duel.Mode
	Code    string
	Yes     bool
	Round   int
	Idx     int
	Rep     string
	Keys    int
	Kind    deck.Curse
	Seq     int
}

// ServerMessage is an outbound message from the server to a client.
type ServerMessage struct {
	Type     string               `json:"t"`
	V        int                  `json:"v,omitempty"`
	Code     string               `json:"code,omitempty"`
	Token    string               `json:"token,omitempty"`
	You      int                  `json:"you,omitempty"`
	Players  []string             `json:"players,omitempty"`
	Mode     string               `json:"mode,omitempty"`
	Lessons  []string             `json:"lessons,omitempty"`
	Round    int                  `json:"round,omitempty"`
	Ms       int                  `json:"ms,omitempty"`
	Idx      int                  `json:"idx,omitempty"`
	Rep      string               `json:"rep,omitempty"`
	Curse    string               `json:"curse,omitempty"`
	LockKey  string               `json:"lock_key,omitempty"`
	Par      int                  `json:"par,omitempty"`
	Seq      int                  `json:"seq,omitempty"`
	YouState *duel.PlayerSnapshot `json:"you_state,omitempty"`
	FoeState *duel.PlayerSnapshot `json:"foe,omitempty"`
	Incoming []duel.IncomingView  `json:"incoming,omitempty"`
	SuddenMs int                  `json:"sudden_ms,omitempty"`
	Kind     string               `json:"kind,omitempty"`
	By       int                  `json:"by,omitempty"`
	Value    int                  `json:"value,omitempty"`
	Status   string               `json:"status,omitempty"`
	GraceMs  int                  `json:"grace_ms,omitempty"`
	Name     string               `json:"name,omitempty"`
	Winner   string               `json:"winner,omitempty"`
	Result   string               `json:"result,omitempty"`
	Reason   string               `json:"reason,omitempty"`
	Stats    *StatsPayload        `json:"stats,omitempty"`
	MatchID  string               `json:"match_id,omitempty"`
	Msg      string               `json:"msg,omitempty"`
	// For local bridge link messages (client-side only)
	RTTMs int `json:"rtt_ms,omitempty"`
}

// StateMessage is the wire format for `state` messages matching the spec:
// state{seq, you, foe, incoming, sudden_ms}
type StateMessage struct {
	Type     string              `json:"t"`
	Seq      int                 `json:"seq"`
	Round    int                 `json:"round"`
	You      duel.PlayerSnapshot `json:"you"`
	Foe      duel.PlayerSnapshot `json:"foe"`
	Incoming []duel.IncomingView `json:"incoming"`
	SuddenMs int                 `json:"sudden_ms"`
}

type RoundScorePayload struct {
	Round      int    `json:"round"`
	YourDamage int    `json:"your_damage"`
	FoeDamage  int    `json:"foe_damage"`
	Result     string `json:"result"`
}

type StatsPayload struct {
	YourDamage    int                 `json:"your_damage"`
	FoeDamage     int                 `json:"foe_damage"`
	YourCancelled int                 `json:"your_cancelled,omitempty"`
	FoeCancelled  int                 `json:"foe_cancelled,omitempty"`
	YourCrits     int                 `json:"your_crits"`
	FoeCrits      int                 `json:"foe_crits"`
	YourKeys      int                 `json:"your_keys"`
	FoeKeys       int                 `json:"foe_keys"`
	BestCombo     int                 `json:"best_combo"`
	YourWins      int                 `json:"your_wins"`
	FoeWins       int                 `json:"foe_wins"`
	Rounds        int                 `json:"rounds"`
	RoundScores   []RoundScorePayload `json:"round_scores,omitempty"`
}

// ValidNickname checks spec rules: 1..16 ASCII alphanumeric, space, '-', '_', not all spaces.
func ValidNickname(s string) bool {
	if len(s) < 1 || len(s) > 16 {
		return false
	}
	hasNonSpace := false
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case c >= 'a' && c <= 'z':
			hasNonSpace = true
		case c >= 'A' && c <= 'Z':
			hasNonSpace = true
		case c >= '0' && c <= '9':
			hasNonSpace = true
		case c == '-' || c == '_':
			hasNonSpace = true
		case c == ' ':
			// allowed
		default:
			return false
		}
	}
	return hasNonSpace
}

// NormalizeRoomCode uppercases and validates a 6-char room code.
func NormalizeRoomCode(code string) (string, bool) {
	u := strings.ToUpper(strings.TrimSpace(code))
	if len(u) != RoomCodeLen {
		return "", false
	}
	for i := 0; i < len(u); i++ {
		if !strings.ContainsRune(RoomCodeAlpha, rune(u[i])) {
			return "", false
		}
	}
	return u, true
}

// ClearedEntries builds the cleared list of a hello: one entry per chapter, such as "2.1,2.2,2.6", and
// the deck entry, "deck:<helper version>:<deck fingerprint>". Helper 0.1.0 refuses unknown fields and
// long lists as broken, but it skips entries it does not know and then answers "version".
func ClearedEntries(lessons []string) []string {
	var out []string
	last := ""
	for _, l := range lessons {
		chapter, _, _ := strings.Cut(l, ".")
		if chapter == last {
			out[len(out)-1] += "," + l
		} else {
			out = append(out, l)
			last = chapter
		}
	}
	return append(out, deckEntryPrefix+Build+":"+deck.Fingerprint())
}

// parseCleared reads such a list. Lessons that are not in the deck are dropped.
func parseCleared(entries []string) (lessons []string, build, fingerprint string, err error) {
	if len(entries) > maxClearedEntries {
		return nil, "", "", errors.New("too many lessons")
	}
	seen := make(map[string]bool)
	for _, entry := range entries {
		if len(entry) > maxClearedEntryLen {
			return nil, "", "", errors.New("lesson entry too long")
		}
		if rest, ok := strings.CutPrefix(entry, deckEntryPrefix); ok {
			b, f, _ := strings.Cut(rest, ":")
			if _, ok := parseBuild(b); ok && validFingerprint(f) {
				build, fingerprint = b, f
			}
			continue
		}
		for _, l := range strings.Split(entry, ",") {
			if deck.HasLesson(l) && !seen[l] {
				seen[l] = true
				lessons = append(lessons, l)
			}
		}
	}
	return lessons, build, fingerprint, nil
}

func validFingerprint(s string) bool {
	if len(s) != deck.FingerprintLen {
		return false
	}
	return strings.Trim(s, "0123456789abcdef") == ""
}

// parseBuild reads a helper version such as "0.2.0".
func parseBuild(s string) ([3]int, bool) {
	var out [3]int
	parts := strings.Split(s, ".")
	if len(parts) != len(out) {
		return out, false
	}
	for i, p := range parts {
		if len(p) == 0 || len(p) > 4 || strings.Trim(p, "0123456789") != "" {
			return out, false
		}
		out[i], _ = strconv.Atoi(p)
	}
	return out, true
}

// Refusal returns the error code for a player this server cannot play with, or "".
func (m ClientMessage) Refusal() string {
	switch {
	case m.V <= 1 || m.V > Version:
		// A game from before version 2 knows only this code. It then asks the player to update.
		return CodeVersion
	case m.V < Version:
		return CodeOutdated
	case m.Deck == deck.Fingerprint():
		return ""
	}
	// A change of the deck always comes with a new helper version.
	theirs, ok := parseBuild(m.Build)
	ours, _ := parseBuild(Build)
	if !ok {
		return CodeDeck
	}
	switch slices.Compare(theirs[:], ours[:]) {
	case -1:
		return CodeOutdated
	case 1:
		return CodeVersion
	}
	return CodeDeck
}

func checkJSONDepth(data []byte, maxDepth int) error {
	depth := 0
	inStr := false
	esc := false
	for _, b := range data {
		if inStr {
			if esc {
				esc = false
				continue
			}
			if b == '\\' {
				esc = true
				continue
			}
			if b == '"' {
				inStr = false
			}
			continue
		}
		switch b {
		case '"':
			inStr = true
		case '{', '[':
			depth++
			if depth > maxDepth {
				return errors.New("json nesting too deep")
			}
		case '}', ']':
			depth--
			if depth < 0 {
				return errors.New("unbalanced json")
			}
		}
	}
	return nil
}

func decodeStrict(data []byte, dst any) error {
	dec := json.NewDecoder(bytes.NewReader(data))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return err
	}
	// Ensure no trailing tokens
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return errors.New("trailing data after json value")
	}
	return nil
}

func parseBoundedInt(n json.Number, minV, maxV int) (int, error) {
	s := n.String()
	if s == "" || strings.ContainsAny(s, ".eE") {
		return 0, errors.New("non-integer number")
	}
	v, err := n.Int64()
	if err != nil {
		return 0, err
	}
	if v < int64(minV) || v > int64(maxV) || v > math.MaxInt32 {
		return 0, errors.New("integer out of range")
	}
	return int(v), nil
}

// ParseClientMessage strictly validates and parses an untrusted JSON payload from a client.
func ParseClientMessage(data []byte) (ClientMessage, error) {
	if len(data) == 0 || len(data) > MaxMessageBytes {
		return ClientMessage{}, errors.New("message size out of bounds")
	}
	if err := checkJSONDepth(data, MaxJSONDepth); err != nil {
		return ClientMessage{}, err
	}

	var peek struct {
		Type string `json:"t"`
	}
	if err := json.Unmarshal(data, &peek); err != nil {
		return ClientMessage{}, errors.New("malformed json")
	}
	if peek.Type == "" {
		return ClientMessage{}, errors.New("missing message type")
	}

	switch peek.Type {
	case "hello":
		var raw struct {
			T       string      `json:"t"`
			V       json.Number `json:"v"`
			Name    string      `json:"name"`
			Cleared []string    `json:"cleared"`
			Resume  string      `json:"resume"`
		}
		dec := json.NewDecoder(bytes.NewReader(data))
		dec.UseNumber()
		dec.DisallowUnknownFields()
		if err := dec.Decode(&raw); err != nil {
			return ClientMessage{}, err
		}
		if err := ensureEOF(dec); err != nil {
			return ClientMessage{}, err
		}
		v, err := parseBoundedInt(raw.V, 0, 10000)
		if err != nil {
			return ClientMessage{}, errors.New("invalid protocol version")
		}
		if !ValidNickname(raw.Name) {
			return ClientMessage{}, errors.New("invalid nickname")
		}
		cleared, build, fingerprint, err := parseCleared(raw.Cleared)
		if err != nil {
			return ClientMessage{}, err
		}
		if len(raw.Resume) > 64 {
			return ClientMessage{}, errors.New("invalid resume token")
		}
		for i := 0; i < len(raw.Resume); i++ {
			c := raw.Resume[i]
			if !((c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c == '-' || c == '_') {
				return ClientMessage{}, errors.New("invalid resume token characters")
			}
		}
		return ClientMessage{
			Type:    "hello",
			V:       v,
			Name:    raw.Name,
			Cleared: cleared,
			Deck:    fingerprint,
			Build:   build,
			Resume:  raw.Resume,
		}, nil

	case "create":
		var raw struct {
			T    string `json:"t"`
			Mode string `json:"mode"`
		}
		if err := decodeStrict(data, &raw); err != nil {
			return ClientMessage{}, err
		}
		var mode duel.Mode
		switch raw.Mode {
		case "", "normal":
			mode = duel.ModeNormal
		case "hardcore":
			mode = duel.ModeHardcore
		default:
			return ClientMessage{}, errors.New("invalid mode")
		}
		return ClientMessage{Type: "create", Mode: mode}, nil

	case "join":
		var raw struct {
			T    string `json:"t"`
			Code string `json:"code"`
		}
		if err := decodeStrict(data, &raw); err != nil {
			return ClientMessage{}, err
		}
		code, ok := NormalizeRoomCode(raw.Code)
		if !ok {
			return ClientMessage{}, errors.New("invalid room code")
		}
		return ClientMessage{Type: "join", Code: code}, nil

	case "accept":
		var raw struct {
			T   string `json:"t"`
			Yes bool   `json:"yes"`
		}
		if err := decodeStrict(data, &raw); err != nil {
			return ClientMessage{}, err
		}
		return ClientMessage{Type: "accept", Yes: raw.Yes}, nil

	case "ready", "forfeit", "rematch", "leave", "ack":
		var raw struct {
			T string `json:"t"`
		}
		if err := decodeStrict(data, &raw); err != nil {
			return ClientMessage{}, err
		}
		return ClientMessage{Type: peek.Type}, nil

	case "solve", "miss":
		var raw struct {
			T     string      `json:"t"`
			Round json.Number `json:"round"`
			Idx   json.Number `json:"idx"`
			Rep   string      `json:"rep"`
			Keys  json.Number `json:"keys"`
		}
		dec := json.NewDecoder(bytes.NewReader(data))
		dec.UseNumber()
		dec.DisallowUnknownFields()
		if err := dec.Decode(&raw); err != nil {
			return ClientMessage{}, err
		}
		if err := ensureEOF(dec); err != nil {
			return ClientMessage{}, err
		}
		round, err := parseBoundedInt(raw.Round, 1, 20)
		if err != nil {
			return ClientMessage{}, errors.New("invalid round")
		}
		idx, err := parseBoundedInt(raw.Idx, 1, 100000)
		if err != nil {
			return ClientMessage{}, errors.New("invalid idx")
		}
		minKeys := 1
		if peek.Type == "miss" {
			minKeys = 0
		}
		keys, err := parseBoundedInt(raw.Keys, minKeys, 10000)
		if err != nil {
			return ClientMessage{}, errors.New("invalid keys")
		}
		if len(raw.Rep) == 0 || len(raw.Rep) > 32 {
			return ClientMessage{}, errors.New("invalid rep id")
		}
		return ClientMessage{
			Type:  peek.Type,
			Round: round,
			Idx:   idx,
			Rep:   raw.Rep,
			Keys:  keys,
		}, nil

	case "cast":
		var raw struct {
			T    string      `json:"t"`
			Kind string      `json:"kind"`
			Seq  json.Number `json:"seq"`
		}
		dec := json.NewDecoder(bytes.NewReader(data))
		dec.UseNumber()
		dec.DisallowUnknownFields()
		if err := dec.Decode(&raw); err != nil {
			return ClientMessage{}, err
		}
		if err := ensureEOF(dec); err != nil {
			return ClientMessage{}, err
		}
		var c deck.Curse
		switch raw.Kind {
		case "FOG":
			c = deck.CurseFog
		case "LOCK":
			c = deck.CurseLock
		case "SURGE":
			c = deck.CurseSurge
		default:
			return ClientMessage{}, errors.New("invalid cast kind")
		}
		seq, err := parseBoundedInt(raw.Seq, 1, 1000000)
		if err != nil {
			return ClientMessage{}, errors.New("invalid cast seq")
		}
		return ClientMessage{Type: "cast", Kind: c, Seq: seq}, nil

	default:
		return ClientMessage{}, errors.New("unknown message type")
	}
}

func ensureEOF(dec *json.Decoder) error {
	var extra any
	if err := dec.Decode(&extra); err != io.EOF {
		return errors.New("trailing data")
	}
	return nil
}

// CertPin returns the full SHA-256 hash of a certificate's SubjectPublicKeyInfo
// encoded with unpadded base64url (43 characters).
func CertPin(cert *x509.Certificate) string {
	if cert == nil {
		return ""
	}
	spki, err := x509.MarshalPKIXPublicKey(cert.PublicKey)
	if err != nil {
		return ""
	}
	sum := sha256.Sum256(spki)
	return base64.RawURLEncoding.EncodeToString(sum[:])
}

// Invite holds the parsed components of a LAN invite: nq1.<host:port>.<pin>.<code>
type Invite struct {
	HostPort string
	Pin      string
	Code     string
}

func FormatInvite(hostPort, pin, code string) string {
	return fmt.Sprintf("nq1.%s.%s.%s", hostPort, pin, strings.ToUpper(code))
}

// IsPrivateOrLoopbackIP reports whether host is a literal private (RFC 1918, fc00::/7),
// link-local unicast, or loopback IP address. Hostnames and public/unspecified IPs return false.
func IsPrivateOrLoopbackIP(host string) bool {
	h := strings.TrimSpace(host)
	h = strings.TrimPrefix(h, "[")
	h = strings.TrimSuffix(h, "]")
	ip := net.ParseIP(h)
	if ip == nil {
		return false
	}
	return ip.IsLoopback() || ip.IsPrivate() || ip.IsLinkLocalUnicast()
}

// ParseInvite parses and validates nq1.<host:port>.<pin>.<code>.
// Invites are restricted to literal private (RFC 1918, fc00::/7, link-local) or loopback IPs
// so public servers cannot bypass CA verification.
func ParseInvite(s string) (Invite, error) {
	s = strings.TrimSpace(s)
	if !strings.HasPrefix(s, "nq1.") {
		return Invite{}, errors.New("invite must start with nq1.")
	}
	rest := s[len("nq1."):]
	lastDot := strings.LastIndexByte(rest, '.')
	if lastDot <= 0 {
		return Invite{}, errors.New("malformed invite")
	}
	codeRaw := rest[lastDot+1:]
	code, ok := NormalizeRoomCode(codeRaw)
	if !ok {
		return Invite{}, errors.New("invalid room code in invite")
	}
	beforeCode := rest[:lastDot]
	pinDot := strings.LastIndexByte(beforeCode, '.')
	if pinDot <= 0 {
		return Invite{}, errors.New("malformed invite pin")
	}
	pin := beforeCode[pinDot+1:]
	if len(pin) != PinBase64URLLen {
		return Invite{}, errors.New("pin must be full 43-char base64url SHA-256")
	}
	if _, err := base64.RawURLEncoding.DecodeString(pin); err != nil {
		return Invite{}, errors.New("invalid base64url pin")
	}
	hostPort := beforeCode[:pinDot]
	host, port, err := net.SplitHostPort(hostPort)
	if err != nil || host == "" || port == "" {
		return Invite{}, errors.New("invalid host:port in invite")
	}
	pnum, err := strconv.Atoi(port)
	if err != nil || pnum < 1 || pnum > 65535 {
		return Invite{}, errors.New("invalid port in invite")
	}
	if !IsPrivateOrLoopbackIP(host) {
		return Invite{}, errors.New("invite host must be a literal private or loopback IP address")
	}
	return Invite{
		HostPort: hostPort,
		Pin:      pin,
		Code:     code,
	}, nil
}
