package server

import (
	"net"
	"testing"
)

func TestSharedInterfaceSkipsTunnelsAndBridges(t *testing.T) {
	up := net.FlagUp | net.FlagBroadcast
	for name, want := range map[string]bool{
		"en0": true, "eth0": true, "wlan0": true, "wlp3s0": true,
		"docker0": false, "br-1a2b3c": false, "vmnet8": false, "utun6": false, "wg0": false,
	} {
		if got := sharedInterface(net.Interface{Name: name, Flags: up}); got != want {
			t.Errorf("sharedInterface(%s) = %v, want %v", name, got, want)
		}
	}
	if sharedInterface(net.Interface{Name: "en9", Flags: up | net.FlagPointToPoint}) {
		t.Error("point-to-point interface must be skipped")
	}
}
