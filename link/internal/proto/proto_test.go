package proto_test

import (
	"strings"
	"testing"

	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

func TestParseClientMessageValidAndInvalid(t *testing.T) {
	valid := []string{
		`{"t":"hello","v":1,"name":"Ann","cleared":["1.1","1.2"]}`,
		`{"t":"hello","v":1,"name":"Player_1-ok","cleared":["1.1","1.2","1.5"],"resume":"abcdefghijklmnopqrstuv"}`,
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
	})
}

func TestSanitizeServerMessageResultStatsAndVersion(t *testing.T) {
	// Unknown protocol version in welcome must fail with ErrVersionMismatch.
	if _, _, err := proto.SanitizeServerMessage([]byte(`{"t":"welcome","v":99}`)); err == nil {
		t.Fatal("expected unknown welcome version 99 to be rejected")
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
