// Package values holds call-form bypasses (C2) and trust-pool writes (W11).
package values

import (
	"crypto/tls"
	"crypto/x509"
	"os/exec"
)

// A function value hides the dial or exec site from every call-based rule.
func shapes() {
	dial := tls.DialWithDialer
	run := exec.CommandContext
	_, _ = dial, run
}

// A pool changed outside internal/wire/roots.go.
func trust(p *x509.CertPool, c *x509.Certificate) {
	p.AppendCertsFromPEM(nil)
	p.AddCert(c)
}
