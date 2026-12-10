// Seam bypasses from an earlier-sorting file (X1, S2, S5); RED rows only.
package wire

import (
	"crypto/tls"
	"crypto/x509"
	_ "embed"
)

//go:embed roots.pem
var rootsPEM string

//go:embed other.pem
var hidden []byte

// Package-level initializers run before main: none may call unreviewed code.
var _ = func() bool { rootsPEM = ""; return true }()
var _ = rewrite()

func init() {}

func rewrite() bool { rootsPEM += "x"; return true }

// Aliases: a reference seam's alias is written; a string seam's copy is no alias.
func alias() {
	c := curves
	c[0]++
	p := rootsPEM
	_, _ = p, hidden
}

// RootCAs may only ever be the roots seam.
func trustAnother(p *x509.CertPool) {
	_ = &tls.Config{RootCAs: p}
	var cfg tls.Config
	cfg.RootCAs = roots
}
