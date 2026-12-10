package wire

import (
	"crypto/x509"
	"time"
)

// SetTestTarget points the transport at a local test server and pool, with an
// optional per-attempt timeout, and returns a restore function. The census
// (census_test.go) refuses any call to it outside a _test.go file, and any write
// to the transport seams outside this function's body, so production code
// cannot redirect, re-root or downgrade the transport.
func SetTestTarget(addr string, pool *x509.CertPool, perAttempt time.Duration) (restore func()) {
	oa, op, ot, od := dialAddr, roots, attemptTimeout, dialTimeout
	dialAddr, roots = addr, pool
	if perAttempt > 0 {
		attemptTimeout, dialTimeout = perAttempt, perAttempt
	}
	return func() {
		dialAddr, roots, attemptTimeout, dialTimeout = oa, op, ot, od
	}
}
