package wire

import (
	"crypto/tls"
	"crypto/x509"
	"time"
)

// SetTestTarget points the transport at a local test server and pool, with an
// optional fixed certificate clock and per-attempt timeout, and returns a restore
// function. The census (census_test.go) refuses any call to it, or to
// SetTestCurves, outside a _test.go file, so production code cannot redirect,
// re-root or downgrade the transport.
func SetTestTarget(addr string, pool *x509.CertPool, at time.Time, perAttempt time.Duration) (restore func()) {
	seamMu.Lock()
	defer seamMu.Unlock()
	oa, op, oc, ot, od := dialAddr, roots, clock, attemptTimeout, dialTimeout
	dialAddr, roots = addr, pool
	if !at.IsZero() {
		clock = func() time.Time { return at }
	}
	if perAttempt > 0 {
		attemptTimeout, dialTimeout = perAttempt, perAttempt
	}
	return func() {
		seamMu.Lock()
		defer seamMu.Unlock()
		dialAddr, roots, clock, attemptTimeout, dialTimeout = oa, op, oc, ot, od
	}
}

// SetTestCurves widens the offered groups so tests can reach the post-handshake
// CurveID check (Guard 1 M2/M3). Test-only, enforced by the census.
func SetTestCurves(c []tls.CurveID) (restore func()) {
	seamMu.Lock()
	defer seamMu.Unlock()
	old := curves
	curves = c
	return func() {
		seamMu.Lock()
		defer seamMu.Unlock()
		curves = old
	}
}

// EmbeddedRoots exposes the production pool to the roots test.
func EmbeddedRoots() *x509.CertPool { return embeddedRoots() }
