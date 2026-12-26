package server

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"math/big"
	"net"
	"strings"
	"time"

	"github.com/neoquest/neoquest.nvim/link/internal/proto"
)

// IsLoopbackIP reports whether host is a literal loopback IP address (127.0.0.0/8 or ::1).
// Hostnames such as "localhost" are refused for bind addresses.
func IsLoopbackIP(host string) bool {
	h := strings.TrimSpace(host)
	h = strings.TrimPrefix(h, "[")
	h = strings.TrimSuffix(h, "]")
	ip := net.ParseIP(h)
	return ip != nil && ip.IsLoopback()
}

// GenerateLANIdentity creates a fresh in-memory ECDSA P-256 key and self-signed certificate
// along with the full base64url SHA-256 SPKI pin.
func GenerateLANIdentity(host string) (tls.Certificate, string, error) {
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	serialLimit := new(big.Int).Lsh(big.NewInt(1), 128)
	serial, err := rand.Int(rand.Reader, serialLimit)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	now := time.Now()
	tmpl := &x509.Certificate{
		SerialNumber: serial,
		Subject: pkix.Name{
			CommonName: "neoquest-lan",
		},
		NotBefore:             now.Add(-5 * time.Minute),
		NotAfter:              now.Add(24 * time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
	}
	h := strings.Trim(host, "[]")
	if ip := net.ParseIP(h); ip != nil && !ip.IsUnspecified() {
		tmpl.IPAddresses = append(tmpl.IPAddresses, ip)
	} else if h != "" && h != "0.0.0.0" && h != "::" {
		tmpl.DNSNames = append(tmpl.DNSNames, h)
	}
	// Always include loopback SANs when bound locally.
	if IsLoopbackIP(h) {
		tmpl.IPAddresses = append(tmpl.IPAddresses, net.ParseIP("127.0.0.1"), net.ParseIP("::1"))
	}

	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	leaf, err := x509.ParseCertificate(der)
	if err != nil {
		return tls.Certificate{}, "", err
	}
	pin := proto.CertPin(leaf)
	if pin == "" {
		return tls.Certificate{}, "", errors.New("failed to compute certificate pin")
	}
	tlsCert := tls.Certificate{
		Certificate: [][]byte{der},
		PrivateKey:  priv,
		Leaf:        leaf,
	}
	return tlsCert, pin, nil
}

// LANTLSConfig returns a strict TLS 1.3-only server configuration.
func LANTLSConfig(cert tls.Certificate) *tls.Config {
	return &tls.Config{
		MinVersion:   tls.VersionTLS13,
		MaxVersion:   tls.VersionTLS13,
		Certificates: []tls.Certificate{cert},
	}
}

// DetectPrivateIP finds the private IPv4 address a friend on the same network can reach.
// It prefers the address of the default route, and skips VPN tunnels and container bridges.
func DetectPrivateIP() (string, error) {
	preferred := ""
	// Connecting UDP sends no packet; it only asks the system which address it would use.
	if c, err := net.Dial("udp4", "192.0.2.1:9"); err == nil {
		if ua, ok := c.LocalAddr().(*net.UDPAddr); ok {
			preferred = ua.IP.String()
		}
		_ = c.Close()
	}
	var candidates []string
	ifaces, err := net.Interfaces()
	if err != nil {
		return "", err
	}
	for _, iface := range ifaces {
		if iface.Flags&net.FlagUp == 0 || iface.Flags&net.FlagLoopback != 0 || !sharedInterface(iface) {
			continue
		}
		addrs, err := iface.Addrs()
		if err != nil {
			continue
		}
		for _, a := range addrs {
			ipNet, ok := a.(*net.IPNet)
			if !ok {
				continue
			}
			ip4 := ipNet.IP.To4()
			if ip4 != nil && ip4.IsPrivate() {
				if ip4.String() == preferred {
					return preferred, nil
				}
				candidates = append(candidates, ip4.String())
			}
		}
	}
	if len(candidates) > 0 {
		return candidates[0], nil
	}
	return "", errors.New("no private IPv4 address found")
}

// sharedInterface reports whether other machines on the local network can reach this interface.
func sharedInterface(iface net.Interface) bool {
	if iface.Flags&net.FlagPointToPoint != 0 {
		return false
	}
	for _, p := range []string{"docker", "br-", "veth", "virbr", "vmnet", "vboxnet", "bridge", "utun", "tun", "tap", "wg", "tailscale"} {
		if strings.HasPrefix(iface.Name, p) {
			return false
		}
	}
	return true
}
