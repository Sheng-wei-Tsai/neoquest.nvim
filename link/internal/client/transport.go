package client

import (
	"context"
	"crypto/subtle"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/coder/websocket"

	"github.com/neoquest/neoquest.nvim/link/internal/proto"
	"github.com/neoquest/neoquest.nvim/link/internal/server"
)

// DialConfig specifies connection parameters.
// There is intentionally no flag or switch to disable TLS verification.
// Tests supply trust via RootCAs as an ordinary Go parameter.
type DialConfig struct {
	URL     string
	Pin     string
	RootCAs *x509.CertPool
}

// ParseTargetURL validates the WebSocket URL security policy:
// - Only ws:// and wss:// schemes are allowed.
// - Userinfo (user@host) is always refused.
// - ws:// is allowed ONLY for literal loopback addresses (localhost, 127.0.0.0/8, ::1).
// - Everything else requires wss://.
func ParseTargetURL(raw string) (*url.URL, error) {
	u, err := url.Parse(strings.TrimSpace(raw))
	if err != nil {
		return nil, fmt.Errorf("invalid url: %w", err)
	}
	if u.User != nil {
		return nil, errors.New("url userinfo is not allowed")
	}
	host := u.Hostname()
	if host == "" {
		return nil, errors.New("url missing host")
	}
	switch u.Scheme {
	case "wss":
		return u, nil
	case "ws":
		if !server.IsLoopbackIP(host) && !strings.EqualFold(host, "localhost") {
			return nil, fmt.Errorf("plaintext ws:// is only allowed for loopback addresses, not %q", host)
		}
		return u, nil
	default:
		return nil, fmt.Errorf("unsupported url scheme %q", u.Scheme)
	}
}

// PinnedTLSConfig returns a TLS 1.3-only config for LAN pinned-key connections.
// InsecureSkipVerify is used ONLY on this pinned path because LAN certificates
// are ephemeral self-signed certs; VerifyConnection enforces TLS 1.3, refuses
// resumed sessions, and checks the full SHA-256 SPKI pin in constant time.
func PinnedTLSConfig(expectedPin string) *tls.Config {
	pinBytes := []byte(expectedPin)
	return &tls.Config{
		MinVersion:             tls.VersionTLS13,
		MaxVersion:             tls.VersionTLS13,
		InsecureSkipVerify:     true, // pinned path only; full SPKI pin verified in VerifyConnection
		SessionTicketsDisabled: true,
		ClientSessionCache:     nil,
		VerifyConnection: func(cs tls.ConnectionState) error {
			if cs.Version != tls.VersionTLS13 {
				return errors.New("tls 1.3 required")
			}
			if cs.DidResume {
				return errors.New("resumed tls session refused on pinned connection")
			}
			if len(cs.PeerCertificates) == 0 {
				return errors.New("missing server certificate")
			}
			if len(pinBytes) != proto.PinBase64URLLen {
				return errors.New("invalid expected pin length")
			}
			got := proto.CertPin(cs.PeerCertificates[0])
			if len(got) != len(pinBytes) || subtle.ConstantTimeCompare([]byte(got), pinBytes) != 1 {
				return errors.New("server certificate pin mismatch")
			}
			return nil
		},
	}
}

// Dial opens a WebSocket connection enforcing TLS 1.3, certificate/pin checks,
// no HTTP redirects, and disabled compression.
func Dial(ctx context.Context, cfg DialConfig) (*websocket.Conn, error) {
	u, err := ParseTargetURL(cfg.URL)
	if err != nil {
		return nil, err
	}

	var tlsCfg *tls.Config
	if cfg.Pin != "" {
		if u.Scheme != "wss" {
			return nil, errors.New("pinned connections require wss://")
		}
		if !proto.IsPrivateOrLoopbackIP(u.Hostname()) {
			return nil, errors.New("pinned connections require a literal private or loopback IP address")
		}
		if len(cfg.Pin) != proto.PinBase64URLLen {
			return nil, errors.New("invalid pin length")
		}
		tlsCfg = PinnedTLSConfig(cfg.Pin)
	} else if u.Scheme == "wss" {
		tlsCfg = &tls.Config{
			MinVersion: tls.VersionTLS13,
			RootCAs:    cfg.RootCAs,
		}
	}

	tr := &http.Transport{
		DialContext: (&net.Dialer{
			Timeout: 5 * time.Second,
		}).DialContext,
		TLSHandshakeTimeout: 5 * time.Second,
		TLSClientConfig:     tlsCfg,
		DisableKeepAlives:   true,
	}
	httpClient := &http.Client{
		Transport: tr,
		CheckRedirect: func(*http.Request, []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}

	conn, _, err := websocket.Dial(ctx, u.String(), &websocket.DialOptions{
		HTTPClient:      httpClient,
		CompressionMode: websocket.CompressionDisabled,
	})
	if err != nil {
		return nil, err
	}
	conn.SetReadLimit(proto.MaxMessageBytes)
	return conn, nil
}
