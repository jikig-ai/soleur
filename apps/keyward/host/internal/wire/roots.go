package wire

import (
	"crypto/x509"
	_ "embed"
)

// rootsPEM is a string, so no copy of it can be written through.
//
//go:embed roots.pem
var rootsPEM string

// embeddedRoots builds the only trust pool the client uses (D2). A pool that
// parses to nothing is a build defect, so it panics before any request.
func embeddedRoots() *x509.CertPool {
	p := x509.NewCertPool()
	if !p.AppendCertsFromPEM([]byte(rootsPEM)) {
		panic("wire: embedded roots.pem holds no certificate")
	}
	return p
}
