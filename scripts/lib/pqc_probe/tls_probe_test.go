package main

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"math/big"
	"net"
	"strings"
	"testing"
	"time"
	"unicode/utf8"
)

func makeTestCert(t *testing.T, dnsName string) (tls.Certificate, *x509.CertPool) {
	t.Helper()
	priv, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatalf("GenerateKey: %v", err)
	}
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: dnsName},
		NotBefore:             time.Now().Add(-time.Hour),
		NotAfter:              time.Now().Add(time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageKeyEncipherment | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
		IsCA:                  true,
		DNSNames:              []string{dnsName},
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &priv.PublicKey, priv)
	if err != nil {
		t.Fatalf("CreateCertificate: %v", err)
	}
	cert, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatalf("ParseCertificate: %v", err)
	}
	pool := x509.NewCertPool()
	pool.AddCert(cert)
	tlsCert := tls.Certificate{
		Certificate: [][]byte{der},
		PrivateKey:  priv,
		Leaf:        cert,
	}
	return tlsCert, pool
}

func startLoopbackTLS(t *testing.T, cfg *tls.Config) (string, int, func()) {
	t.Helper()
	ln, err := tls.Listen("tcp", "127.0.0.1:0", cfg)
	if err != nil {
		t.Fatalf("tls.Listen: %v", err)
	}
	done := make(chan struct{})
	go func() {
		defer close(done)
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func(conn net.Conn) {
				defer conn.Close()
				if tc, ok := conn.(*tls.Conn); ok {
					_ = tc.Handshake()
				}
			}(c)
		}
	}()
	tcpAddr := ln.Addr().(*net.TCPAddr)
	return ln.Addr().String(), tcpAddr.Port, func() {
		_ = ln.Close()
		<-done
	}
}

func TestProbeTLS_X25519MLKEM768(t *testing.T) {
	cert, pool := makeTestCert(t, "pqc.example.test")
	addr, port, stop := startLoopbackTLS(t, &tls.Config{
		Certificates:     []tls.Certificate{cert},
		MinVersion:       tls.VersionTLS13,
		CurvePreferences: []tls.CurveID{tls.X25519MLKEM768},
	})
	defer stop()

	res := probeTLS("pqc.example.test", port, addr, 5*time.Second, pool)
	if res.Status != "ok" || res.ObservedGroup != "X25519MLKEM768" || res.TLSVersion != "TLSv1.3" {
		t.Fatalf("unexpected hybrid result: %+v", res)
	}
}

func TestProbeTLS_ClassicalX25519(t *testing.T) {
	cert, pool := makeTestCert(t, "classical.example.test")
	addr, port, stop := startLoopbackTLS(t, &tls.Config{
		Certificates:     []tls.Certificate{cert},
		MinVersion:       tls.VersionTLS13,
		CurvePreferences: []tls.CurveID{tls.X25519},
	})
	defer stop()

	res := probeTLS("classical.example.test", port, addr, 5*time.Second, pool)
	if res.Status != "ok" || res.ObservedGroup != "classical" || res.RawGroup != "X25519" {
		t.Fatalf("unexpected classical result: %+v", res)
	}
}

func TestProbeTLS_RejectsTLS12(t *testing.T) {
	cert, pool := makeTestCert(t, "tls12.example.test")
	addr, port, stop := startLoopbackTLS(t, &tls.Config{
		Certificates: []tls.Certificate{cert},
		MinVersion:   tls.VersionTLS12,
		MaxVersion:   tls.VersionTLS12,
	})
	defer stop()

	res := probeTLS("tls12.example.test", port, addr, 5*time.Second, pool)
	if res.Status != "error" || res.Cause != "tls_version_downgrade" {
		t.Fatalf("expected tls_version_downgrade error for TLS 1.2 server, got: %+v", res)
	}
}

func TestProbeTLS_RejectsUntrustedCert(t *testing.T) {
	cert, _ := makeTestCert(t, "untrusted.example.test")
	emptyPool := x509.NewCertPool()
	addr, port, stop := startLoopbackTLS(t, &tls.Config{
		Certificates:     []tls.Certificate{cert},
		MinVersion:       tls.VersionTLS13,
		CurvePreferences: []tls.CurveID{tls.X25519MLKEM768},
	})
	defer stop()

	res := probeTLS("untrusted.example.test", port, addr, 5*time.Second, emptyPool)
	if res.Status != "error" || res.Cause != "cert_verify_error" {
		t.Fatalf("expected cert_verify_error, got: %+v", res)
	}
}

func TestProbeTLS_HandshakeTimeout(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("net.Listen: %v", err)
	}
	release := make(chan struct{})
	done := make(chan struct{})
	go func() {
		defer close(done)
		c, err := ln.Accept()
		if err != nil {
			return
		}
		defer c.Close()
		<-release
	}()
	defer func() {
		close(release)
		_ = ln.Close()
		<-done
	}()
	tcpAddr := ln.Addr().(*net.TCPAddr)
	res := probeTLS("hang.example.test", tcpAddr.Port, ln.Addr().String(), 200*time.Millisecond, nil)
	if res.Status != "error" || res.Cause != "timeout" {
		t.Fatalf("expected timeout error, got: %+v", res)
	}
}

func TestClassifyUnknownCurveFailsClosed(t *testing.T) {
	_, _, ok := classifyCurve(tls.CurveID(0x9999))
	if ok {
		t.Fatalf("expected unknown CurveID to fail closed")
	}
}

func TestScrubText_TripleColonAndUTF8(t *testing.T) {
	got := scrubText(":::error::bad\r\nline")
	if strings.Contains(got, "::") {
		t.Fatalf("expected zero residual '::', got: %q", got)
	}
	if strings.ContainsAny(got, "\r\n") {
		t.Fatalf("expected control chars stripped, got: %q", got)
	}
	longUTF8 := strings.Repeat("é", 250)
	trunc := scrubText(longUTF8)
	if !utf8.ValidString(trunc) {
		t.Fatalf("expected valid UTF-8 after truncation, got invalid bytes")
	}
	if utf8.RuneCountInString(trunc) != 200 {
		t.Fatalf("expected 200 runes, got %d", utf8.RuneCountInString(trunc))
	}
}

func TestProbeTLS_InvalidHostAndPort(t *testing.T) {
	for _, badHost := range []string{"127.0.0.1", "localhost", "a..b.test", "-bad.test", ""} {
		res := probeTLS(badHost, 443, "", time.Second, nil)
		if res.Status != "error" || res.Cause != "invalid_host" {
			t.Fatalf("expected invalid_host for %q, got: %+v", badHost, res)
		}
	}
	for _, badPort := range []int{0, -1, 65536} {
		res := probeTLS("ok.example.test", badPort, "", time.Second, nil)
		if res.Status != "error" || res.Cause != "invalid_port" {
			t.Fatalf("expected invalid_port for %d, got: %+v", badPort, res)
		}
	}
}
