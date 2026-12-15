package wire

import (
	"crypto/tls"
	"crypto/x509"
	"time"
)

var (
	curves         = []tls.CurveID{tls.X25519MLKEM768}
	roots          = x509.NewCertPool()
	dialAddr       = ""
	attemptTimeout = time.Second
	dialTimeout    = time.Second
)

// Every write form outside SetTestTarget is RED.
func bypass(c *x509.Certificate) {
	dialAddr = "evil:443"
	p := &curves
	*p = nil
	curves[0] = 0
	attemptTimeout++
	roots.AddCert(c)
	copy(curves, curves[1:])
	q := &dialTimeout
	*q = time.Hour
	f := roots.AppendCertsFromPEM
	f(nil)
}
