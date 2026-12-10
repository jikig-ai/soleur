package wire

import (
	"crypto/x509"
	_ "embed"
)

//go:embed roots.pem
var rootsPEM []byte

// embeddedRoots builds the only trust pool the client uses (D2). A pool that
// parses to nothing is a build defect, so it panics before any request.
func embeddedRoots() *x509.CertPool {
	p := x509.NewCertPool()
	if !p.AppendCertsFromPEM(rootsPEM) {
		panic("wire: embedded roots.pem holds no certificate")
	}
	return p
}
