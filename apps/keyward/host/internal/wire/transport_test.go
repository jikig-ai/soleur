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
	return &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: start.Add(d)}, fc
}

func target(t *testing.T, addr string, pool *x509.CertPool) {
	t.Cleanup(wire.SetTestTarget(addr, pool, time.Time{}, 2*time.Second))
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

// Test Scenario 4: refused past the deadline → network, exit 12, backoff 1 s doubling, capped at 60 s.
func TestConnectionRefusedUntilDeadline(t *testing.T) {
	target(t, testkw.ClosedAddr(t), testkw.DefaultPKI(t).Pool)
	c, fc := client(time.Now(), 180*time.Second)
	_, e := c.Do(wire.OpRelease, "/v1/release", []byte(relBody), "sig")
	if e == nil || e.Class != wire.ClassNetwork || e.Exit() != 12 {
		t.Fatalf("got %v, want network/12", e)
	}
	want := []time.Duration{1, 2, 4, 8, 16, 32, 60}
	for i := range want {
		want[i] *= time.Second
	}
	if !reflect.DeepEqual(fc.Sleeps, want) {
		t.Fatalf("backoff %v, want %v", fc.Sleeps, want)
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
		{"internal", wire.OpRelease, answer{500, `{"error":"internal"}`}, wire.ClassTerminal, 14, "internal", false},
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
	t.Cleanup(wire.SetTestTarget(addr, testkw.DefaultPKI(t).Pool, time.Time{}, 300*time.Millisecond))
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
	if len(certs) < 2 {
		t.Fatalf("chain has %d certificates", len(certs))
	}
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

// AC11c: stderr never carries a reason outside the allowlist.
func TestStderrLineUsesAllowlistOnly(t *testing.T) {
	e := &wire.Error{Class: wire.ClassTerminal, Reason: "x\" leaked=1", Status: 409, Op: wire.OpRelease}
	if e.Line() != "keyward-host: class=terminal reason=unknown status=409 op=release" {
		t.Fatalf("line %q", e.Line())
	}
}
