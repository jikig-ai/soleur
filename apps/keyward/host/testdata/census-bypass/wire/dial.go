// S3: the dial's name and address; RED rows only.
package wire

import (
	"crypto/tls"
	"net"
)

const host = "keyward.example"

func target() (network, addr string) { return "tcp4", net.JoinHostPort(host, "443") }

// Reviewed shape: target()'s results, unmodified; ServerName is host.
func dial() {
	network, addr := target()
	_, _ = tls.DialWithDialer(&net.Dialer{}, network, addr, &tls.Config{ServerName: host})
}

func dialOther() {
	network, addr := target()
	addr = "evil:443"
	_, _ = tls.DialWithDialer(nil, network, addr, &tls.Config{ServerName: "evil"})
	_, _ = tls.DialWithDialer(nil, "tcp4", "evil:443", nil)
	var cfg tls.Config
	cfg.ServerName = host
}

func nameOther(name string) *tls.Config { return &tls.Config{ServerName: name} }
