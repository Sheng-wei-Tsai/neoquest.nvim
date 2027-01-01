package proto_test

import (
	"encoding/json"
	"errors"
	"slices"
	"strings"
	"testing"

	"github.com/neoquest/neoquest.nvim/link/internal/deck"
	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

func TestParseClientMessageValidAndInvalid(t *testing.T) {
	valid := []string{
		`{"t":"hello","v":1,"name":"Ann","cleared":["1.1","1.2"]}`,
		`{"t":"hello","v":1,"name":"Player_1-ok","cleared":["1.1","1.2","1.5"],"resume":"abcdefghijklmnopqrstuv"}`,
		`{"t":"hello","v":2,"name":"Ann","cleared":["1.1,1.2","8.6","deck:0.2.0:0123456789abcdef"]}`,
		`{"t":"create","mode":"normal"}`,
		`{"t":"create","mode":"hardcore"}`,
		`{"t":"join","code":"xk7f2a"}`,
		`{"t":"accept","yes":true}`,
		`{"t":"ready"}`,
		`{"t":"solve","round":1,"idx":1,"rep":"1.1-01","keys":2}`,
		`{"t":"miss","round":1,"idx":1,"rep":"1.1-01","keys":12}`,
		`{"t":"cast","kind":"FOG","seq":1}`,
		`{"t":"forfeit"}`,
		`{"t":"rematch"}`,
		`{"t":"leave"}`,
	}
	for _, s := range valid {
		if _, err := proto.ParseClientMessage([]byte(s)); err != nil {
			t.Errorf("valid message %s failed: %v", s, err)
		}
	}

	invalid := []struct {
		name string
		msg  string
	}{
		{"malformed", `{not json`},
		{"trailing", `{"t":"ready"}{"t":"ready"}`},
		{"unknown_type", `{"t":"eval","code":"os.execute('id')"}`},
		{"huge_number", `{"t":"solve","round":1,"idx":1,"rep":"1.1-01","keys":999999999999999999999999999}`},
		{"neg_keys", `{"t":"solve","round":1,"idx":1,"rep":"1.1-01","keys":-1}`},
		{"deep_nesting", strings.Repeat(`{"a":`, 20) + `1` + strings.Repeat(`}`, 20)},
		{"oversized", `{"t":"hello","v":1,"name":"` + strings.Repeat("a", 5000) + `"}`},
		{"bad_nick_ansi", `{"t":"hello","v":1,"name":"\u001b[2J"}`},
		{"bad_nick_newline", `{"t":"hello","v":1,"name":"ann\nben"}`},
		{"bad_nick_empty", `{"t":"hello","v":1,"name":""}`},
		{"bad_nick_17", `{"t":"hello","v":1,"name":"12345678901234567"}`},
		{"bad_nick_spaces", `{"t":"hello","v":1,"name":"   "}`},
		{"bad_mode", `{"t":"create","mode":"turbo"}`},
		{"bad_curse", `{"t":"cast","kind":"NUKE","seq":1}`},
		{"missing_cast_seq", `{"t":"cast","kind":"FOG"}`},
		{"unknown_field", `{"t":"ready","seat":1}`},
	}
	for _, tc := range invalid {
		if _, err := proto.ParseClientMessage([]byte(tc.msg)); err == nil {
			t.Errorf("invalid case %s (%s) unexpectedly parsed", tc.name, tc.msg)
		}
	}
}

func TestClearedEntries(t *testing.T) {
	all := deck.Lessons()
	entries := proto.ClearedEntries(all)
	// Helper 0.1.0 refuses more entries than this, whatever the version.
	if len(entries) > 16 {
		t.Fatalf("%d entries, want at most 16: %v", len(entries), entries)
	}
	parse := func(entries []string) (proto.ClientMessage, error) {
		b, _ := json.Marshal(map[string]any{"t": "hello", "v": proto.Version, "name": "Ann", "cleared": entries})
		return proto.ParseClientMessage(b)
	}
	m, err := parse(entries)
	if err != nil || !slices.Equal(m.Cleared, all) || m.Deck != deck.Fingerprint() || m.Build != proto.Build || m.Refusal() != "" {
		t.Fatalf("every lesson: err=%v, got %+v", err, m)
	}

	// Unknown lessons and a second mention are dropped, and so is a deck entry that is not one.
	fp := deck.Fingerprint()
	m, err = parse([]string{"1.1,9.9,1.1", "", ",", "rm -rf", "1.1", "4.2", "4.1,4.2 ", "deck:", "deck:0.2.0", "deck:0.2:" + fp,
		"deck:0.2.0:" + fp[1:], "deck:0.2.0:" + fp + "0", "deck:0.2.0:" + strings.ToUpper(fp[:15]) + "G", "deck:-1.2.0:" + fp, "deck:0.20000.0:" + fp})
	if err != nil || !slices.Equal(m.Cleared, []string{"1.1", "4.2", "4.1"}) || m.Deck != "" || m.Build != "" {
		t.Fatalf("broken entries: err=%v, got %+v", err, m)
	}

	if _, err := parse(make([]string, 17)); err == nil {
		t.Error("17 entries must be refused")
	}
	if _, err := parse([]string{strings.Repeat("1", 65)}); err == nil {
		t.Error("an entry of 65 bytes must be refused")
	}
}

func TestSanitizeRoomLessons(t *testing.T) {
	room := func(lessons []string) error {
		b, _ := json.Marshal(map[string]any{"t": "room", "code": "XK7F2A", "token": "abcdefghijklmnopqrstuv", "you": 0,
			"players": []string{"Ann", "Ben"}, "mode": "normal", "lessons": lessons})
		_, _, err := proto.SanitizeServerMessage(b)
		return err
	}
	for _, good := range [][]string{deck.Lessons(), {"1.1", "1.2"}, {"1.1", "1.2", "5.3", "8.6"}} {
		if err := room(good); err != nil {
			t.Errorf("%v: %v", good, err)
		}
	}
	for _, bad := range [][]string{nil, {"1.1"}, {"1.1", "1.2", "9.9"}, {"1.1", "1.2", "1.2"}, {"1.2", "1.1"}, {"1.1", "1.2", "2.1,2.2"},
		append(deck.Lessons(), deck.Lessons()...)} {
		if room(bad) == nil {
			t.Errorf("%v must be refused", bad)
		}
	}
}

func TestInviteFormatAndParse(t *testing.T) {
	pin := strings.Repeat("A", 43)
	inv := proto.FormatInvite("192.168.1.10:8787", pin, "XK7F2A")
	got, err := proto.ParseInvite(inv)
	if err != nil {
		t.Fatalf("ParseInvite err: %v", err)
	}
	if got.HostPort != "192.168.1.10:8787" || got.Pin != pin || got.Code != "XK7F2A" {
		t.Fatalf("unexpected invite: %+v", got)
	}
	// Shortened pin must be rejected
	if _, err := proto.ParseInvite("nq1.192.168.1.10:8787.shortpin.XK7F2A"); err == nil {
		t.Fatalf("expected shortened pin to be rejected")
	}

	// Item 2: invites must ONLY allow literal private (RFC 1918, fc00::/7, link-local) or loopback IPs
	allowedHosts := []string{
		"127.0.0.1:8787",
		"[::1]:8787",
		"10.0.0.5:8787",
		"172.16.0.1:8787",
		"192.168.1.10:8787",
		"169.254.1.2:8787",
		"[fc00::1]:8787",
		"[fd12:3456::1]:8787",
		"[fe80::1]:8787",
	}
	for _, hp := range allowedHosts {
		if _, err := proto.ParseInvite(proto.FormatInvite(hp, pin, "XK7F2A")); err != nil {
			t.Errorf("expected private/loopback invite host %q to be allowed, got: %v", hp, err)
		}
	}
	rejectedHosts := []string{
		"8.8.8.8:8787",
		"93.184.216.34:8787",
		"[2001:4860:4860::8888]:8787",
		"0.0.0.0:8787",
		"[::]:8787",
		"duel.example.com:8787",
		"localhost:8787",
	}
	for _, hp := range rejectedHosts {
		if _, err := proto.ParseInvite(proto.FormatInvite(hp, pin, "XK7F2A")); err == nil {
			t.Errorf("expected non-private/hostname invite %q to be rejected", hp)
		}
	}
}

func FuzzParseClientMessage(f *testing.F) {
	f.Add([]byte(`{"t":"hello","v":1,"name":"Ann","cleared":["1.1","1.2"]}`))
	f.Add([]byte(`{"t":"hello","v":2,"name":"Ann","cleared":["1.1,1.2","2.1,2.6","deck:0.2.0:0123456789abcdef"]}`))
	f.Add([]byte(`{"t":"solve","round":1,"idx":1,"rep":"1.1-01","keys":2}`))
	f.Add([]byte(`{"t":"cast","kind":"LOCK","seq":1}`))
	f.Add([]byte(`{{{{{{{{{{`))
	f.Add([]byte(`{"t":"hello","v":1e308}`))
	f.Fuzz(func(t *testing.T, data []byte) {
		msg, err := proto.ParseClientMessage(data)
		if err != nil {
			return
		}
		if msg.Type == "" {
			t.Fatalf("parsed empty type")
		}
		if msg.Type == "hello" && !proto.ValidNickname(msg.Name) {
			t.Fatalf("accepted invalid nickname %q", msg.Name)
		}
		if len(msg.Cleared) > len(deck.Lessons()) {
			t.Fatalf("accepted %d lessons", len(msg.Cleared))
		}
		for _, l := range msg.Cleared {
			if !deck.HasLesson(l) {
				t.Fatalf("accepted unknown lesson %q", l)
			}
		}
		if msg.Deck != "" && len(msg.Deck) != deck.FingerprintLen {
			t.Fatalf("accepted deck fingerprint %q", msg.Deck)
		}
	})
}

func TestSanitizeServerMessageResultStatsAndVersion(t *testing.T) {
	// Unknown protocol version in welcome must fail with ErrVersionMismatch.
	if _, _, err := proto.SanitizeServerMessage([]byte(`{"t":"welcome","v":99}`)); err == nil {
		t.Fatal("expected unknown welcome version 99 to be rejected")
	}

	if _, _, err := proto.SanitizeServerMessage([]byte(`{"t":"welcome","v":99}`)); !errors.Is(err, proto.ErrOutdated) || !errors.Is(err, proto.ErrVersionMismatch) {
		t.Errorf("a newer server: got %v", err)
	}
	if _, _, err := proto.SanitizeServerMessage([]byte(`{"t":"welcome","v":1}`)); errors.Is(err, proto.ErrOutdated) || !errors.Is(err, proto.ErrVersionMismatch) {
		t.Errorf("an older server: got %v", err)
	}

	// Valid match_end with cancelled damage and Hardcore round_scores.
	good := `{"t":"match_end","result":"win","reason":"ko","match_id":"m123","stats":{"your_damage":210,"foe_damage":120,"your_crits":15,"foe_crits":9,"your_keys":60,"foe_keys":50,"best_combo":6,"your_wins":2,"foe_wins":1,"rounds":3,"your_cancelled":24,"foe_cancelled":10,"round_scores":[{"round":1,"your_damage":102,"foe_damage":40,"result":"win"},{"round":2,"your_damage":20,"foe_damage":80,"result":"loss"},{"round":3,"your_damage":88,"foe_damage":0,"result":"win"}]}}`
	out, _, err := proto.SanitizeServerMessage([]byte(good))
	if err != nil {
		t.Fatalf("expected valid match_end with cancelled & round_scores to pass, got: %v", err)
	}
	if len(out) == 0 {
		t.Fatal("empty sanitized output")
	}

	// Out-of-bounds cancelled damage or invalid round_scores result must be rejected.
	badCases := []string{
		`{"t":"match_end","result":"win","reason":"ko","match_id":"m123","stats":{"your_cancelled":-1}}`,
		`{"t":"match_end","result":"win","reason":"ko","match_id":"m123","stats":{"foe_cancelled":9999999}}`,
		`{"t":"match_end","result":"win","reason":"ko","match_id":"m123","stats":{"round_scores":[{"round":1,"your_damage":10,"foe_damage":5,"result":"bogus"}]}}`,
		`{"t":"match_end","result":"win","reason":"ko","match_id":"m123","stats":{"round_scores":[{"round":0,"your_damage":10,"foe_damage":5,"result":"win"}]}}`,
	}
	for _, bc := range badCases {
		if _, _, err := proto.SanitizeServerMessage([]byte(bc)); err == nil {
			t.Errorf("expected bad match_end payload to be rejected: %s", bc)
		}
	}
}
