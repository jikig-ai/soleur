package wire

import (
	"crypto/tls"
	"crypto/x509"
)

// SetTestCurves widens the offered groups so tests can reach the post-handshake
// CurveID check (Guard 1 M2/M3). It exists only in this package's test build.
func SetTestCurves(c []tls.CurveID) (restore func()) {
	old := curves
	curves = c
	return func() { curves = old }
}

// EmbeddedRoots builds a fresh copy of the production pool.
func EmbeddedRoots() *x509.CertPool { return embeddedRoots() }

// Roots is the pool dial uses right now.
func Roots() *x509.CertPool { return roots }

// Target is where dial connects right now.
func Target() (network, addr string) { return target() }

// RootsPEM is the embedded roots.pem.
func RootsPEM() []byte { return []byte(rootsPEM) }
