// Package testkw holds test-only helpers: a local CA and a TLS 1.3 server that
// stands in for keyward. No production package may import it (census_test.go).
package testkw

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"fmt"
	"io"
	"log"
	"math/big"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"
)

// Host is ORIGIN's hostname; the test leaf is issued for it.
const Host = "keyward.soleur-keyward.workers.dev"

// PKI is a throwaway CA and a leaf for Host.
type PKI struct {
	Pool *x509.CertPool
	CA   *x509.Certificate
	Leaf tls.Certificate
}

// NewPKI issues a CA and a leaf valid from notBefore to notAfter.
func NewPKI(t testing.TB, notBefore, notAfter time.Time) *PKI {
	t.Helper()
	caKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	caTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "keyward test CA"},
		NotBefore: notBefore.Add(-time.Hour), NotAfter: notAfter.Add(time.Hour),
		IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign,
	}
	caDER, err := x509.CreateCertificate(rand.Reader, caTmpl, caTmpl, &caKey.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	ca, _ := x509.ParseCertificate(caDER)
	leafKey, _ := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	leafTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: Host}, DNSNames: []string{Host},
		NotBefore: notBefore, NotAfter: notAfter, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		KeyUsage: x509.KeyUsageDigitalSignature,
	}
	leafDER, err := x509.CreateCertificate(rand.Reader, leafTmpl, ca, &leafKey.PublicKey, caKey)
	if err != nil {
		t.Fatal(err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(ca)
	return &PKI{Pool: pool, CA: ca, Leaf: tls.Certificate{Certificate: [][]byte{leafDER}, PrivateKey: leafKey}}
}

// DefaultPKI is valid around the real clock.
func DefaultPKI(t testing.TB) *PKI {
	return NewPKI(t, time.Now().Add(-time.Hour), time.Now().Add(24*time.Hour))
}

// Server is a TLS 1.3 test server. Curves are set from tls constants by each
// test, never from the client's list (Guard 1 anchor).
type Server struct {
	Addr string

	mu      sync.Mutex
	offered [][]tls.CurveID
	appRead []int
}

// Offered returns the SupportedCurves of every ClientHello seen.
func (s *Server) Offered() [][]tls.CurveID {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([][]tls.CurveID(nil), s.offered...)
}

// AppBytes returns the application bytes read per raw connection.
func (s *Server) AppBytes() []int {
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]int(nil), s.appRead...)
}

func (s *Server) config(p *PKI, curves []tls.CurveID) *tls.Config {
	return &tls.Config{
		Certificates:     []tls.Certificate{p.Leaf},
		MinVersion:       tls.VersionTLS13,
		CurvePreferences: curves,
		GetConfigForClient: func(h *tls.ClientHelloInfo) (*tls.Config, error) {
			s.mu.Lock()
			s.offered = append(s.offered, append([]tls.CurveID(nil), h.SupportedCurves...))
			s.mu.Unlock()
			return nil, nil
		},
	}
}

func listen(t testing.TB) net.Listener {
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	return ln
}

// StartHTTP serves h over TLS with the given server curves.
func StartHTTP(t testing.TB, p *PKI, curves []tls.CurveID, h http.HandlerFunc) *Server {
	t.Helper()
	s := &Server{}
	ln := listen(t)
	s.Addr = ln.Addr().String()
	srv := &http.Server{Handler: h, TLSConfig: s.config(p, curves), ErrorLog: log.New(io.Discard, "", 0)}
	go srv.Serve(tlsListener{ln, srv.TLSConfig})
	t.Cleanup(func() { srv.Close() })
	return s
}

type tlsListener struct {
	net.Listener
	cfg *tls.Config
}

func (l tlsListener) Accept() (net.Conn, error) {
	c, err := l.Listener.Accept()
	if err != nil {
		return nil, err
	}
	return tls.Server(c, l.cfg), nil
}

// StartRaw completes the handshake and then only counts application bytes
// until the client closes (Guard 1 M3: zero bytes before the client aborts).
func StartRaw(t testing.TB, p *PKI, curves []tls.CurveID) *Server {
	t.Helper()
	s := &Server{}
	ln := listen(t)
	s.Addr = ln.Addr().String()
	cfg := s.config(p, curves)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(c net.Conn) {
				defer c.Close()
				tc := tls.Server(c, cfg)
				tc.SetDeadline(time.Now().Add(5 * time.Second))
				if tc.Handshake() != nil {
					s.mu.Lock()
					s.appRead = append(s.appRead, -1)
					s.mu.Unlock()
					return
				}
				n, _ := io.Copy(io.Discard, tc)
				s.mu.Lock()
				s.appRead = append(s.appRead, int(n))
				s.mu.Unlock()
			}(c)
		}
	}()
	return s
}

// StartHang accepts TCP connections and never answers.
func StartHang(t testing.TB) (addr string, accepted func() int) {
	t.Helper()
	ln := listen(t)
	var mu sync.Mutex
	n := 0
	var held []net.Conn
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			mu.Lock()
			n++
			held = append(held, c)
			mu.Unlock()
		}
	}()
	t.Cleanup(func() {
		mu.Lock()
		defer mu.Unlock()
		for _, c := range held {
			c.Close()
		}
	})
	return ln.Addr().String(), func() int { mu.Lock(); defer mu.Unlock(); return n }
}

// ClosedAddr returns a 127.0.0.1 address with nothing listening.
func ClosedAddr(t testing.TB) string {
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	a := ln.Addr().String()
	ln.Close()
	return a
}

// FakeClock is an injected clock: Sleep advances Now.
type FakeClock struct {
	mu     sync.Mutex
	T      time.Time
	Sleeps []time.Duration
}

func (c *FakeClock) Now() time.Time { c.mu.Lock(); defer c.mu.Unlock(); return c.T }
func (c *FakeClock) Sleep(d time.Duration) {
	c.mu.Lock()
	defer c.mu.Unlock()
	c.Sleeps = append(c.Sleeps, d)
	c.T = c.T.Add(d)
}

// StubDevice is the device path the cryptsetup stub models.
const StubDevice = "/dev/disk/by-id/kw-test-volume"

const stubScript = `#!/bin/bash
# cryptsetup stub for keyward-host tests. Models exactly the three argv forms
# internal/luks may run; anything else exits 64 and is written to refused.log.
# A secret that does not arrive on a pipe (stdin, or fds 3 and 4 of luksAddKey)
# exits 65 before anything is read (Guard 5 "never a file").
D="$KW_STUB_DIR"
hexin() { od -An -v -tx1 | tr -d ' \n'; }
log() { printf '%s\n' "$*" >> "$D/calls.log"; if [ -n "$KW_SEQ_LOG" ]; then printf 'cryptsetup %s\n' "$*" >> "$KW_SEQ_LOG"; fi; }
{ printf 'ARGV:'; printf ' %s' "$@"; printf '\n'; env; } >> "$D/dump.log"
has() { grep -qxF "$1" "$D/keys" 2>/dev/null; }
onpipe() { for fd in "$@"; do if [ ! -p "/dev/fd/$fd" ]; then printf 'not-a-pipe fd%s: %s\n' "$fd" "$ARGV" >> "$D/refused.log"; exit 65; fi; done; }
ARGV="$*"
case "$*" in
"open --test-passphrase --key-file=- $KW_DEV")
  onpipe 0; k=$(hexin); log "present $k"
  if [ -f "$D/rc-present" ]; then exit "$(cat "$D/rc-present")"; fi
  if has "$k"; then exit 0; else exit 2; fi ;;
"luksAddKey --key-file=/dev/fd/3 $KW_DEV /dev/fd/4")
  onpipe 3 4; old=$(hexin </dev/fd/3); new=$(hexin </dev/fd/4); log "add $new"
  if ! has "$old"; then exit 2; fi
  if [ ! -f "$D/add-noop" ]; then echo "$new" >> "$D/keys"; fi
  exit 0 ;;
"open --key-file=- $KW_DEV "*)
  onpipe 0; k=$(hexin); log "open $k"
  if ! has "$k"; then exit 2; fi
  touch "$D/mapper-$4"; exit 0 ;;
esac
printf '%s\n' "$*" >> "$D/refused.log"
exit 64
`

// Stub is a cryptsetup stand-in rooted at Dir.
type Stub struct {
	Dir  string
	Path string
}

// NewStub writes the stub, seeds the volume with the given keys and points the
// stub at its directory through the test environment.
func NewStub(t *testing.T, keys ...[]byte) *Stub {
	t.Helper()
	d := t.TempDir()
	p := filepath.Join(d, "cryptsetup")
	if err := os.WriteFile(p, []byte(stubScript), 0o755); err != nil {
		t.Fatal(err)
	}
	s := &Stub{Dir: d, Path: p}
	for _, k := range keys {
		s.AddKey(t, k)
	}
	t.Setenv("KW_STUB_DIR", d)
	t.Setenv("KW_DEV", StubDevice)
	return s
}

// AddKey puts a key into the modelled volume.
func (s *Stub) AddKey(t *testing.T, k []byte) {
	f, err := os.OpenFile(filepath.Join(s.Dir, "keys"), os.O_APPEND|os.O_CREATE|os.O_WRONLY, 0o600)
	if err != nil {
		t.Fatal(err)
	}
	fmt.Fprintln(f, hex.EncodeToString(k))
	f.Close()
}

// Has reports whether the modelled volume holds k.
func (s *Stub) Has(k []byte) bool {
	raw, _ := os.ReadFile(filepath.Join(s.Dir, "keys"))
	for _, l := range strings.Split(string(raw), "\n") {
		if l == hex.EncodeToString(k) {
			return true
		}
	}
	return false
}

// Calls returns the stub's call log lines.
func (s *Stub) Calls() []string { return s.lines("calls.log") }

// Refused returns argv lines the stub did not model.
func (s *Stub) Refused() []string { return s.lines("refused.log") }

// Dump returns the raw argv/env dump.
func (s *Stub) Dump() string {
	raw, _ := os.ReadFile(filepath.Join(s.Dir, "dump.log"))
	return string(raw)
}

func (s *Stub) lines(n string) []string {
	raw, _ := os.ReadFile(filepath.Join(s.Dir, n))
	var out []string
	for _, l := range strings.Split(strings.TrimSpace(string(raw)), "\n") {
		if l != "" {
			out = append(out, l)
		}
	}
	return out
}

// SetPresentRC forces every presence check to exit rc.
func (s *Stub) SetPresentRC(t *testing.T, rc int) {
	os.WriteFile(filepath.Join(s.Dir, "rc-present"), []byte(fmt.Sprint(rc)), 0o600)
}

// SetAddNoop makes luksAddKey exit 0 without adding the key.
func (s *Stub) SetAddNoop(t *testing.T) {
	os.WriteFile(filepath.Join(s.Dir, "add-noop"), nil, 0o600)
}

// Mapped reports whether open created /dev/mapper/<name> in the model.
func (s *Stub) Mapped(name string) bool {
	_, err := os.Stat(filepath.Join(s.Dir, "mapper-"+name))
	return err == nil
}

// PoolFromDER returns a pool holding one DER certificate.
func PoolFromDER(t testing.TB, der []byte) *x509.CertPool {
	c, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	p := x509.NewCertPool()
	p.AddCert(c)
	return p
}
