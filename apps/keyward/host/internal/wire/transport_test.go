package wire_test

import (
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"io"
	"net/http"
	"os"
	"reflect"
	"strings"
	"sync"
	"testing"
	"time"

	"soleur/keyward-host/internal/testkw"
	"soleur/keyward-host/internal/wire"
)

const pass = "d8d531adbb6ccc43b0d6a39487b9e64d97f22f5be333835f0b204cae9aeb17e0"

type recorder struct {
	mu     sync.Mutex
	bodies []string
	sigs   []string
}

func (r *recorder) add(req *http.Request) string {
	b, _ := io.ReadAll(req.Body)
	r.mu.Lock()
	defer r.mu.Unlock()
	r.bodies = append(r.bodies, string(b))
	r.sigs = append(r.sigs, req.Header.Get("sig"))
	return string(b)
}

func (r *recorder) n() int { r.mu.Lock(); defer r.mu.Unlock(); return len(r.bodies) }

type answer struct {
	status int
	body   string
}

// scripted answers each request with the next answer; the last one repeats.
func scripted(rec *recorder, answers ...answer) http.HandlerFunc {
	return func(w http.ResponseWriter, req *http.Request) {
		i := rec.n()
		rec.add(req)
		if i >= len(answers) {
			i = len(answers) - 1
		}
		a := answers[i]
		if a.status == -1 { // drop the connection: a lost response
			hj, _ := w.(http.Hijacker)
			c, _, _ := hj.Hijack()
			c.Close()
			return
		}
		w.WriteHeader(a.status)
		io.WriteString(w, a.body)
	}
}

func client(start time.Time, d time.Duration) (*wire.Client, *testkw.FakeClock) {
	fc := &testkw.FakeClock{T: start}
	return &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: start.Add(d), Warn: io.Discard}, fc
}

func target(t *testing.T, addr string, pool *x509.CertPool) {
	t.Cleanup(wire.SetTestTarget(addr, pool, 2*time.Second))
}

var hybrid = []tls.CurveID{tls.X25519MLKEM768}
var classical = []tls.CurveID{tls.X25519}

const relBody = `{"label":"prd","counter":1,"boot_id":"b"}`

// Guard 1 M1 + H2: the client offers only the hybrid group, and a server that
// prefers X25519 still negotiates X25519MLKEM768.
func TestOffersOnlyHybridGroup(t *testing.T) {
	p := testkw.DefaultPKI(t)
	rec := &recorder{}
	s := testkw.StartHTTP(t, p, []tls.CurveID{tls.X25519, tls.X25519MLKEM768}, scripted(rec, answer{200, `{"passphrase":"` + pass + `","kek_version":1}`}))
	target(t, s.Addr, p.Pool)
	c, _ := client(time.Now(), time.Minute)
	rep, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if e != nil {
		t.Fatalf("hybrid server: %v", e)
	}
	if string(rep.Passphrase) != pass || rep.KekVersion != 1 {
		t.Fatal("reply not parsed")
	}
	want := [][]tls.CurveID{{tls.X25519MLKEM768}}
	if got := s.Offered(); !reflect.DeepEqual(got, want) {
		t.Fatalf("offered %v, want %v", got, want)
	}
	if rec.bodies[0] != relBody || rec.sigs[0] != "sig" {
		t.Fatal("server did not receive the exact body and sig")
	}
}

// Guard 1: a classical-only server is pq_refused, exit 10, no retry.
func TestClassicalOnlyServerIsPQRefused(t *testing.T) {
	p := testkw.DefaultPKI(t)
	s := testkw.StartRaw(t, p, classical)
	target(t, s.Addr, p.Pool)
	c, fc := client(time.Now(), time.Minute)
	_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if e == nil || e.Class != wire.ClassPQRefused || e.Exit() != 10 {
		t.Fatalf("got %v, want pq_refused/10", e)
	}
	if len(fc.Sleeps) != 0 {
		t.Fatal("pq_refused was retried")
	}
}

// Guard 1 M2 + M3: with the curves seam widened to X25519 against an X25519-only
// server, the post-handshake CurveID check refuses before any request byte.
func TestCurveCheckRunsBeforeTheFirstRequestByte(t *testing.T) {
	p := testkw.DefaultPKI(t)
	s := testkw.StartRaw(t, p, classical)
	target(t, s.Addr, p.Pool)
	t.Cleanup(wire.SetTestCurves(classical))
	c, _ := client(time.Now(), time.Minute)
	_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if e == nil || e.Class != wire.ClassPQRefused || e.Reason != "group" || e.Exit() != 10 {
		t.Fatalf("got %v, want pq_refused reason=group", e)
	}
	deadline := time.Now().Add(3 * time.Second)
	for len(s.AppBytes()) == 0 && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	if got := s.AppBytes(); !reflect.DeepEqual(got, []int{0}) {
		t.Fatalf("server read %v application bytes, want [0]", got)
	}
}

// Test Scenario 3: expired or unknown certificate → tls_cert, exit 11, no retry.
func TestCertificateFailuresAreTLSCert(t *testing.T) {
	expired := testkw.NewPKI(t, time.Now().Add(-48*time.Hour), time.Now().Add(-24*time.Hour))
	good := testkw.DefaultPKI(t)
	other := testkw.DefaultPKI(t)
	for name, tc := range map[string]struct {
		srv  *testkw.PKI
		pool *x509.CertPool
	}{"expired": {expired, expired.Pool}, "unknown-ca": {good, other.Pool}} {
		t.Run(name, func(t *testing.T) {
			rec := &recorder{}
			s := testkw.StartHTTP(t, tc.srv, hybrid, scripted(rec, answer{200, "{}"}))
			target(t, s.Addr, tc.pool)
			c, fc := client(time.Now(), time.Minute)
			_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
			if e == nil || e.Class != wire.ClassTLSCert || e.Exit() != 11 {
				t.Fatalf("got %v, want tls_cert/11", e)
			}
			if len(fc.Sleeps) != 0 || rec.n() != 0 {
				t.Fatal("tls_cert was retried or a request reached the server")
			}
		})
	}
}

// Test Scenario 4 + R-8: refused past the deadline → network, exit 12. Backoff
// is 1 s doubling, capped at 10 s for release (the unlock run must end within
// deadline + 60 s) and at 60 s for enroll; no extra attempt is made at the deadline.
func TestConnectionRefusedUntilDeadline(t *testing.T) {
	secs := func(xs ...time.Duration) []time.Duration {
		for i := range xs {
			xs[i] *= time.Second
		}
		return xs
	}
	release := secs(1, 2, 4, 8)
	for range 16 {
		release = append(release, 10*time.Second)
	}
	for _, tc := range []struct {
		op   string
		want []time.Duration
	}{
		{wire.OpRelease, release},
		{wire.OpEnroll, secs(1, 2, 4, 8, 16, 32, 60)},
	} {
		t.Run(tc.op, func(t *testing.T) {
			target(t, testkw.ClosedAddr(t), testkw.DefaultPKI(t).Pool)
			c, fc := client(time.Now(), 180*time.Second)
			_, e := c.Do(tc.op, "/v1/"+tc.op, []byte(relBody), "sig")
			if e == nil || e.Class != wire.ClassNetwork || e.Exit() != 12 {
				t.Fatalf("got %v, want network/12", e)
			}
			if !reflect.DeepEqual(fc.Sleeps, tc.want) {
				t.Fatalf("backoff %v, want %v", fc.Sleeps, tc.want)
			}
		})
	}
}

// Test Scenarios 4/5 + Guard 3 M2: a lost response and a 503 are retried with the same bytes.
func TestTransientFailuresResendTheSameBytes(t *testing.T) {
	p := testkw.DefaultPKI(t)
	rec := &recorder{}
	s := testkw.StartHTTP(t, p, hybrid, scripted(rec,
		answer{-1, ""},
		answer{503, `{"error":"refused","reason":"control_unreachable"}`},
		answer{502, `<html>bad gateway</html>`},
		answer{200, `{"passphrase":"` + pass + `","kek_version":2}`}))
	target(t, s.Addr, p.Pool)
	c, _ := client(time.Now(), time.Minute)
	rep, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig-1")
	if e != nil || rep.KekVersion != 2 {
		t.Fatalf("got %v", e)
	}
	if rec.n() != 4 {
		t.Fatalf("server saw %d requests, want 4", rec.n())
	}
	for i := range rec.bodies {
		if rec.bodies[i] != relBody || rec.sigs[i] != "sig-1" {
			t.Fatalf("attempt %d resent different bytes", i)
		}
	}
}

func TestClassificationTable(t *testing.T) {
	p := testkw.DefaultPKI(t)
	cases := []struct {
		name    string
		op      string
		a       answer
		class   string
		exit    int
		reason  string
		retried bool
	}{
		{"ip", wire.OpRelease, answer{403, `{"error":"refused","reason":"ip"}`}, wire.ClassTerminal, 14, "ip", false},
		{"counter-release", wire.OpRelease, answer{409, `{"error":"refused","reason":"counter"}`}, wire.ClassTerminal, 14, "counter", false},
		{"counter-enroll", wire.OpEnroll, answer{400, `{"error":"refused","reason":"counter"}`}, wire.ClassTerminal, 14, "counter", false},
		{"signature", wire.OpRelease, answer{401, `{"error":"refused","reason":"signature"}`}, wire.ClassTerminal, 14, "signature", false},
		{"not_enrolled", wire.OpRelease, answer{401, `{"error":"refused","reason":"not_enrolled"}`}, wire.ClassTerminal, 14, "not_enrolled", false},
		{"locked", wire.OpRelease, answer{423, `{"error":"refused","reason":"locked"}`}, wire.ClassTerminal, 14, "locked", false},
		{"kek_missing-500", wire.OpRelease, answer{500, `{"error":"refused","reason":"kek_missing"}`}, wire.ClassTerminal, 14, "kek_missing", false},
		{"expect_kek", wire.OpEnroll, answer{409, `{"error":"refused","reason":"expect_kek"}`}, wire.ClassTerminal, 14, "expect_kek", false},
		{"kek_exists", wire.OpEnroll, answer{409, `{"error":"refused","reason":"kek_exists"}`}, wire.ClassTerminal, 14, "kek_exists", false},
		{"recovery_unacked", wire.OpEnroll, answer{409, `{"error":"refused","reason":"recovery_unacked"}`}, wire.ClassTerminal, 14, "recovery_unacked", false},
		{"body", wire.OpEnroll, answer{400, `{"error":"refused","reason":"body"}`}, wire.ClassTerminal, 14, "body", false},
		{"age_r_too_large", wire.OpEnroll, answer{413, `{"error":"refused","reason":"age_r_too_large"}`}, wire.ClassTerminal, 14, "age_r_too_large", false},
		{"unknown-reason", wire.OpRelease, answer{409, `{"error":"refused","reason":"brand_new"}`}, wire.ClassTerminal, 14, "unknown", false},
		{"unknown-reason-500", wire.OpRelease, answer{500, `{"error":"refused","reason":"brand_new"}`}, wire.ClassTerminal, 14, "unknown", false},
		{"unknown-reason-503-enroll", wire.OpEnroll, answer{503, `{"error":"refused","reason":"brand_new"}`}, wire.ClassTerminal, 14, "unknown", false},
		{"label-reason", wire.OpEnroll, answer{400, `{"error":"refused","reason":"label"}`}, wire.ClassTerminal, 14, "label", false},
		{"internal", wire.OpRelease, answer{500, `{"error":"internal"}`}, wire.ClassUpstream, 13, "internal", true},
		{"too_large", wire.OpRelease, answer{413, `{"error":"too_large"}`}, wire.ClassTerminal, 14, "too_large", false},
		{"not_found", wire.OpRelease, answer{404, `{"error":"not_found"}`}, wire.ClassTerminal, 14, "not_found", false},
		{"label", wire.OpRelease, answer{400, `{"error":"label"}`}, wire.ClassTerminal, 14, "label", false},
		{"malformed-pass", wire.OpRelease, answer{200, `{"passphrase":"ABC","kek_version":1}`}, wire.ClassTerminal, 14, "malformed", false},
		{"uppercase-pass", wire.OpRelease, answer{200, `{"passphrase":"` + strings.ToUpper(pass) + `","kek_version":1}`}, wire.ClassTerminal, 14, "malformed", false},
		{"non-json-400", wire.OpRelease, answer{400, `nope`}, wire.ClassTerminal, 14, "unknown", false},
		{"release-no_window", wire.OpRelease, answer{409, `{"error":"refused","reason":"no_window"}`}, wire.ClassTerminal, 14, "no_window", false},
		{"enroll-no_window", wire.OpEnroll, answer{409, `{"error":"refused","reason":"no_window"}`}, wire.ClassNoWindow, 15, "no_window", true},
		{"conflict", wire.OpRelease, answer{503, `{"error":"refused","reason":"conflict"}`}, wire.ClassUpstream, 13, "conflict", true},
		{"audit_write", wire.OpRelease, answer{500, `{"error":"refused","reason":"audit_write"}`}, wire.ClassUpstream, 13, "audit_write", true},
		{"enroll_write", wire.OpEnroll, answer{500, `{"error":"refused","reason":"enroll_write"}`}, wire.ClassUpstream, 13, "enroll_write", true},
		{"unavailable", wire.OpRelease, answer{503, `{"error":"unavailable"}`}, wire.ClassUpstream, 13, "unavailable", true},
		{"non-json-502", wire.OpRelease, answer{502, `<html>edge</html>`}, wire.ClassUpstream, 13, "status_5xx", true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			rec := &recorder{}
			s := testkw.StartHTTP(t, p, hybrid, scripted(rec, tc.a))
			target(t, s.Addr, p.Pool)
			c, fc := client(time.Now(), 10*time.Second)
			_, e := c.Do(tc.op, "/v1/x", []byte(relBody), "sig")
			if e == nil || e.Class != tc.class || e.Exit() != tc.exit || e.Status != tc.a.status {
				t.Fatalf("got %+v, want class=%s exit=%d", e, tc.class, tc.exit)
			}
			if !strings.Contains(e.Line(), " reason="+tc.reason+" ") {
				t.Fatalf("line %q lacks reason=%s", e.Line(), tc.reason)
			}
			if (len(fc.Sleeps) > 0) != tc.retried || (rec.n() > 1) != tc.retried {
				t.Fatalf("retried=%v (sleeps %v, requests %d), want %v", len(fc.Sleeps) > 0, fc.Sleeps, rec.n(), tc.retried)
			}
		})
	}
}

// AC11c: a listener that accepts and never answers costs one bounded attempt.
func TestHangingListenerCostsOneAttempt(t *testing.T) {
	addr, accepted := testkw.StartHang(t)
	t.Cleanup(wire.SetTestTarget(addr, testkw.DefaultPKI(t).Pool, 300*time.Millisecond))
	c, fc := client(time.Now(), 2500*time.Millisecond)
	start := time.Now()
	_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if e == nil || e.Class != wire.ClassNetwork {
		t.Fatalf("got %v, want network", e)
	}
	if took := time.Since(start); took > 5*time.Second {
		t.Fatalf("took %v", took)
	}
	if accepted() != len(fc.Sleeps)+1 || accepted() < 2 {
		t.Fatalf("accepted %d connections for %d sleeps", accepted(), len(fc.Sleeps))
	}
}

// AC11b: the embedded pool verifies the recorded live chain; an empty pool does not.
func TestRootsVerifyRecordedChain(t *testing.T) {
	certs := readChain(t)
	inter := x509.NewCertPool()
	for _, c := range certs[1:] {
		inter.AddCert(c)
	}
	at := time.Date(2026, 12, 10, 12, 0, 0, 0, time.UTC)
	opts := x509.VerifyOptions{DNSName: testkw.Host, Intermediates: inter, CurrentTime: at, Roots: wire.EmbeddedRoots()}
	if _, err := certs[0].Verify(opts); err != nil {
		t.Fatalf("embedded roots reject the live chain: %v", err)
	}
	opts.Roots = x509.NewCertPool()
	if _, err := certs[0].Verify(opts); err == nil {
		t.Fatal("an empty pool verified the chain")
	}
}

// AC11c: a reason that is not one lowercase token never reaches stderr, and
// server text never becomes a reason (classify maps it to "unknown").
func TestStderrLineKeepsTokenShape(t *testing.T) {
	for _, r := range []string{"x\" leaked=1", "", "UP", "a b", strings.Repeat("a", 41)} {
		e := &wire.Error{Class: wire.ClassTerminal, Reason: r, Status: 409, Op: wire.OpRelease}
		if e.Line() != "keyward-host: class=terminal reason=unknown status=409 op=release" {
			t.Fatalf("reason %q: line %q", r, e.Line())
		}
	}
	e := &wire.Error{Class: wire.ClassUsage, Reason: "rc_3", Op: "unlock"}
	if e.Line() != "keyward-host: class=usage reason=rc_3 status=0 op=unlock" {
		t.Fatalf("line %q", e.Line())
	}
	p := testkw.DefaultPKI(t)
	s := testkw.StartHTTP(t, p, hybrid, scripted(&recorder{}, answer{409, `{"error":"refused","reason":"leak_me"}`}))
	target(t, s.Addr, p.Pool)
	c, _ := client(time.Now(), time.Minute)
	_, we := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if we == nil || we.Reason != "unknown" {
		t.Fatalf("server reason reached the error: %+v", we)
	}
}

// W16: retries are not silent. One warn line on the first retry and one on each
// change of the retried class, none for the final outcome.
func TestRetriesEmitWarnLines(t *testing.T) {
	p := testkw.DefaultPKI(t)
	rec := &recorder{}
	s := testkw.StartHTTP(t, p, hybrid, scripted(rec,
		answer{503, `{"error":"unavailable"}`},
		answer{503, `{"error":"refused","reason":"conflict"}`},
		answer{-1, ""},
		answer{-1, ""},
		answer{502, `<html>edge</html>`},
		answer{200, `{"passphrase":"` + pass + `","kek_version":1}`}))
	target(t, s.Addr, p.Pool)
	c, _ := client(time.Now(), time.Minute)
	var buf strings.Builder
	c.Warn = &buf
	if _, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig"); e != nil {
		t.Fatal(e)
	}
	want := "keyward-host: class=warn reason=retry_upstream status=503 op=release\n" +
		"keyward-host: class=warn reason=retry_network status=0 op=release\n" +
		"keyward-host: class=warn reason=retry_upstream status=502 op=release\n"
	if buf.String() != want {
		t.Fatalf("warn lines:\n%s\nwant:\n%s", buf.String(), want)
	}
	// The command's op replaces the HTTP op on warn lines when set (unlock, enroll).
	rec2 := &recorder{}
	s2 := testkw.StartHTTP(t, p, hybrid, scripted(rec2, answer{503, `{"error":"unavailable"}`}, answer{200, `{"passphrase":"` + pass + `","kek_version":1}`}))
	target(t, s2.Addr, p.Pool)
	c2, _ := client(time.Now(), time.Minute)
	var buf2 strings.Builder
	c2.Warn, c2.WarnOp = &buf2, "unlock"
	if _, e := c2.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig"); e != nil {
		t.Fatal(e)
	}
	if buf2.String() != "keyward-host: class=warn reason=retry_upstream status=503 op=unlock\n" {
		t.Fatalf("warn line with WarnOp: %q", buf2.String())
	}
	if wire.ClassWarn != "warn" {
		t.Fatalf("ClassWarn = %q", wire.ClassWarn)
	}
}

// W8: the status line and headers are read through a 64 KiB bound: an answer
// just under it is read, one over it fails as a network error instead of
// growing the client's memory.
func TestResponseHeadersAreBounded(t *testing.T) {
	p := testkw.DefaultPKI(t)
	for _, tc := range []struct {
		size int
		ok   bool
	}{{60 << 10, true}, {70 << 10, false}} {
		h := func(w http.ResponseWriter, req *http.Request) {
			io.ReadAll(req.Body)
			w.Header().Set("x-pad", strings.Repeat("a", tc.size))
			io.WriteString(w, `{"passphrase":"`+pass+`","kek_version":1}`)
		}
		s := testkw.StartHTTP(t, p, hybrid, h)
		restore := wire.SetTestTarget(s.Addr, p.Pool, 2*time.Second)
		c, _ := client(time.Now(), 500*time.Millisecond)
		_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
		restore()
		if tc.ok && e != nil {
			t.Fatalf("%d-byte header: %v", tc.size, e)
		}
		if !tc.ok && (e == nil || e.Class != wire.ClassNetwork) {
			t.Fatalf("%d-byte header: got %v, want network", tc.size, e)
		}
	}
}

// W10: with no test target the transport dials ORIGIN's host on 443 over IPv4.
func TestDefaultTargetIsOriginOverIPv4(t *testing.T) {
	network, addr := wire.Target()
	if network != "tcp4" || addr != "keyward.soleur-keyward.workers.dev:443" {
		t.Fatalf("default target %s %s", network, addr)
	}
	if wire.Origin != "https://keyward.soleur-keyward.workers.dev" {
		t.Fatalf("Origin %q", wire.Origin)
	}
	restore := wire.SetTestTarget("127.0.0.1:1", x509.NewCertPool(), 0)
	if n, a := wire.Target(); n != "tcp4" || a != "127.0.0.1:1" {
		t.Fatalf("test target %s %s", n, a)
	}
	restore()
	if _, a := wire.Target(); a != "keyward.soleur-keyward.workers.dev:443" {
		t.Fatalf("restore left %s", a)
	}
}

// W11: the pool dial uses is the embedded one, and roots.pem holds exactly the
// D2 set (R-2 adds ISRG Root YE and YR, self-signed).
func TestTrustPoolIsTheEmbeddedSet(t *testing.T) {
	if !wire.Roots().Equal(wire.EmbeddedRoots()) {
		t.Fatal("the transport's pool is not the embedded roots")
	}
	var got []string
	rest := wire.RootsPEM()
	for {
		var b *pem.Block
		b, rest = pem.Decode(rest)
		if b == nil {
			break
		}
		c, err := x509.ParseCertificate(b.Bytes)
		if err != nil {
			t.Fatal(err)
		}
		if !c.IsCA || c.Subject.String() != c.Issuer.String() {
			t.Fatalf("%s is not a self-signed CA", c.Subject)
		}
		got = append(got, c.Subject.CommonName)
	}
	want := []string{
		"GTS Root R1", "GTS Root R3", "GTS Root R4", "ISRG Root X1", "ISRG Root X2",
		"Root YE", "Root YR",
		"SSL.com Root Certification Authority ECC", "SSL.com Root Certification Authority RSA",
		"SSL.com TLS ECC Root CA 2022", "SSL.com TLS RSA Root CA 2022",
	}
	if !reflect.DeepEqual(got, want) {
		t.Fatalf("roots.pem subjects %q, want %q", got, want)
	}
}

func readChain(t *testing.T) []*x509.Certificate {
	t.Helper()
	raw, err := os.ReadFile("testdata/chain-2026-12-10.pem")
	if err != nil {
		t.Fatal(err)
	}
	var certs []*x509.Certificate
	for b, rest := pem.Decode(raw); b != nil; b, rest = pem.Decode(rest) {
		c, err := x509.ParseCertificate(b.Bytes)
		if err != nil {
			t.Fatal(err)
		}
		certs = append(certs, c)
	}
	if len(certs) < 3 {
		t.Fatalf("chain has %d certificates", len(certs))
	}
	return certs
}

// R-2: the recorded leaf + YE1 verifies against a pool holding ONLY the embedded
// self-signed ISRG Root YE, so the chain does not depend on the X2 -> X1 cross-signs.
func TestRecordedChainVerifiesAgainstRootYEAlone(t *testing.T) {
	certs := readChain(t)
	var ye *x509.Certificate
	for rest := wire.RootsPEM(); ; {
		var b *pem.Block
		b, rest = pem.Decode(rest)
		if b == nil {
			break
		}
		c, _ := x509.ParseCertificate(b.Bytes)
		if c.Subject.CommonName == "Root YE" {
			ye = c
		}
	}
	if ye == nil {
		t.Fatal("roots.pem has no Root YE")
	}
	only := x509.NewCertPool()
	only.AddCert(ye)
	inter := x509.NewCertPool()
	inter.AddCert(certs[1]) // YE1 only: no cross-signed root offered
	at := time.Date(2026, 12, 10, 12, 0, 0, 0, time.UTC)
	chains, err := certs[0].Verify(x509.VerifyOptions{DNSName: testkw.Host, Intermediates: inter, CurrentTime: at, Roots: only})
	if err != nil {
		t.Fatalf("Root YE alone rejects the recorded chain: %v", err)
	}
	if last := chains[0][len(chains[0])-1]; !last.Equal(ye) {
		t.Fatalf("chain ends at %s", last.Subject)
	}
}
