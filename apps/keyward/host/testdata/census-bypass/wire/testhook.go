package wire

import "crypto/x509"

// SetTestTarget may write the seams: allowed here, closure included.
func SetTestTarget(addr string, pool *x509.CertPool) func() {
	oa, op := dialAddr, roots
	dialAddr, roots = addr, pool
	return func() { dialAddr, roots = oa, op }
}

func other(pool *x509.CertPool) { roots = pool }
