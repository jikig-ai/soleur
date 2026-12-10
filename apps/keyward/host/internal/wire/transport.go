package wire

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"regexp"
	"strconv"
	"sync"
	"time"
)

// Exit codes of the classes this package produces (main maps the rest).
const (
	ExitPQRefused = 10
	ExitTLSCert   = 11
	ExitNetwork   = 12
	ExitUpstream  = 13
	ExitTerminal  = 14
	ExitNoWindow  = 15

	ExitUsage      = 2
	ExitCryptsetup = 16
	ExitRecipient  = 17
	ExitState      = 18
	ExitUnenrolled = 19
)

// Classes, in the order of the plan's classification table.
const (
	ClassPQRefused = "pq_refused"
	ClassTLSCert   = "tls_cert"
	ClassNetwork   = "network"
	ClassUpstream  = "upstream"
	ClassTerminal  = "terminal"
	ClassNoWindow  = "no_window"

	// Local classes: no request was answered (or none was sent).
	ClassUsage      = "usage"
	ClassCryptsetup = "cryptsetup"
	ClassRecipient  = "recipient"
	ClassState      = "state"
	ClassUnenrolled = "unenrolled"
)

// Ops.
const (
	OpEnroll  = "enroll"
	OpRelease = "release"
)

// Seams. Only tests change them, through SetTestTarget and SetTestCurves (the
// census refuses any call outside a _test.go file).
var (
	seamMu   sync.Mutex
	curves   = []tls.CurveID{tls.X25519MLKEM768}
	roots    = embeddedRoots()
	dialAddr = ""
	clock    func() time.Time // tls.Config.Time; nil = real time

	dialTimeout    = 10 * time.Second
	attemptTimeout = 30 * time.Second
)

func originHost() string {
	u, err := url.Parse(Origin)
	if err != nil {
		panic(err)
	}
	return u.Hostname()
}

// knownReasons is the stderr allowlist: a reason outside it prints as "unknown",
// because B-2 forwards the line to Sentry and nothing a server sent may reach it.
var terminalReasons = map[string]bool{
	"locked": true, "not_enrolled": true, "signature": true, "ip": true, "counter": true,
	"expect_kek": true, "kek_exists": true, "recovery_unacked": true, "body": true,
	"age_r_too_large": true, "kek_missing": true,
}
var upstreamReasons = map[string]bool{
	"control_unreachable": true, "conflict": true, "enroll_write": true, "audit_write": true,
}

// terminalErrors are Worker {"error":X} answers that no retry can change.
var terminalErrors = map[string]bool{"internal": true, "label": true, "too_large": true, "not_found": true, "method": true}

// Local reasons this package emits itself.
var localReasons = map[string]bool{
	"no_window": true, "unavailable": true, "unknown": true, "handshake": true, "group": true,
	"version": true, "x509": true, "connect": true, "timeout": true, "status_5xx": true,
	"malformed": true, "deadline": true,
	// local classes
	"args": true, "env": true, "harden": true, "boot_id": true, "rc": true, "existing_key": true,
	"verify": true, "absent": true, "test_recipient": true, "damaged": true, "io": true,
	"label_mismatch": true, "swap_present": true, "enrolled_json": true, "stdin": true, "rand": true, "encrypt": true,
}

// KnownReason reports whether r may be printed on stderr.
func KnownReason(r string) bool {
	return terminalReasons[r] || upstreamReasons[r] || terminalErrors[r] || localReasons[r]
}

// Error is a classified failure. It carries fixed tokens only.
type Error struct {
	Class  string
	Reason string
	Status int
	Op     string
}

func (e *Error) Error() string { return e.Line() }

// Line is the one stderr line B-2 forwards: no wrapped error, body or value.
func (e *Error) Line() string {
	r := e.Reason
	if !KnownReason(r) {
		r = "unknown"
	}
	return "keyward-host: class=" + e.Class + " reason=" + r + " status=" + strconv.Itoa(e.Status) + " op=" + e.Op
}

// Exit maps the class to the exit-code contract.
func (e *Error) Exit() int {
	switch e.Class {
	case ClassPQRefused:
		return ExitPQRefused
	case ClassTLSCert:
		return ExitTLSCert
	case ClassNetwork:
		return ExitNetwork
	case ClassUpstream:
		return ExitUpstream
	case ClassNoWindow:
		return ExitNoWindow
	case ClassUsage:
		return ExitUsage
	case ClassCryptsetup:
		return ExitCryptsetup
	case ClassRecipient:
		return ExitRecipient
	case ClassState:
		return ExitState
	case ClassUnenrolled:
		return ExitUnenrolled
	default:
		return ExitTerminal
	}
}

// Reply is a successful answer. Passphrase is set for release, nil for enroll.
type Reply struct {
	Passphrase []byte
	KekVersion int
}

// Zero overwrites the passphrase (best effort under the GC).
func (r *Reply) Zero() {
	if r == nil {
		return
	}
	for i := range r.Passphrase {
		r.Passphrase[i] = 0
	}
}

// Client sends one signed request with retries. Now and Sleep are injected so
// deadline and backoff tests run in milliseconds.
type Client struct {
	Now      func() time.Time
	Sleep    func(time.Duration)
	Deadline time.Time
}

// NewClient returns a client with the real clock and the given overall deadline.
func NewClient(d time.Duration) *Client {
	return &Client{Now: time.Now, Sleep: time.Sleep, Deadline: time.Now().Add(d)}
}

// Do sends body (already signed by sig) to path, resending the same bytes on
// network and upstream failures (and enroll no_window) with capped exponential
// backoff (1 s doubling to 60 s) until the deadline. pq_refused, tls_cert and
// terminal answers are never retried.
func (c *Client) Do(op, path string, body []byte, sig string) (*Reply, *Error) {
	backoff := time.Second
	for {
		rep, e := c.attempt(op, path, body, sig)
		if e == nil {
			return rep, nil
		}
		retry := e.Class == ClassNetwork || e.Class == ClassUpstream || (e.Class == ClassNoWindow && op == OpEnroll)
		if !retry {
			return nil, e
		}
		if !c.Now().Add(backoff).Before(c.Deadline) {
			return nil, e
		}
		c.Sleep(backoff)
		backoff *= 2
		if backoff > 60*time.Second {
			backoff = 60 * time.Second
		}
	}
}

func (c *Client) attempt(op, path string, body []byte, sig string) (*Reply, *Error) {
	remaining := c.Deadline.Sub(c.Now())
	if remaining <= 0 {
		return nil, &Error{Class: ClassNetwork, Reason: "deadline", Op: op}
	}
	seamMu.Lock()
	per := attemptTimeout
	seamMu.Unlock()
	if remaining < per {
		per = remaining
	}
	conn, e := dial(op, time.Now().Add(per))
	if e != nil {
		return nil, e
	}
	defer conn.Close()

	req, err := http.NewRequest(http.MethodPost, Origin+path, bytes.NewReader(body))
	if err != nil {
		return nil, &Error{Class: ClassTerminal, Reason: "malformed", Op: op}
	}
	req.Header.Set("content-type", "application/json")
	req.Header.Set("sig", sig)
	req.Header.Set("user-agent", "keyward-host")
	req.Close = true
	if err := req.Write(conn); err != nil {
		return nil, &Error{Class: ClassNetwork, Reason: "connect", Op: op}
	}
	resp, err := http.ReadResponse(bufio.NewReader(conn), req)
	if err != nil {
		return nil, &Error{Class: ClassNetwork, Reason: netReason(err), Op: op}
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if err != nil {
		return nil, &Error{Class: ClassNetwork, Reason: netReason(err), Status: resp.StatusCode, Op: op}
	}
	defer zero(raw)
	return classify(op, resp.StatusCode, raw)
}

func zero(b []byte) {
	for i := range b {
		b[i] = 0
	}
}

// dial is the single chokepoint: tcp4 to ORIGIN's host on 443, embedded roots,
// TLS 1.3, X25519MLKEM768 only, and the negotiated group and version asserted
// before the caller can write a byte.
func dial(op string, deadline time.Time) (*tls.Conn, *Error) {
	seamMu.Lock()
	cfg := &tls.Config{
		ServerName:       originHost(),
		RootCAs:          roots,
		MinVersion:       tls.VersionTLS13,
		MaxVersion:       tls.VersionTLS13,
		CurvePreferences: append([]tls.CurveID(nil), curves...),
		Time:             clock,
	}
	addr := dialAddr
	dt := dialTimeout
	seamMu.Unlock()
	if addr == "" {
		addr = net.JoinHostPort(originHost(), "443")
	}
	d := &net.Dialer{Timeout: dt, Deadline: deadline}
	conn, err := tls.DialWithDialer(d, "tcp4", addr, cfg)
	if err != nil {
		return nil, handshakeError(op, err)
	}
	st := conn.ConnectionState()
	if st.CurveID != tls.X25519MLKEM768 {
		conn.Close()
		return nil, &Error{Class: ClassPQRefused, Reason: "group", Op: op}
	}
	if st.Version != tls.VersionTLS13 {
		conn.Close()
		return nil, &Error{Class: ClassPQRefused, Reason: "version", Op: op}
	}
	if err := conn.SetDeadline(deadline); err != nil {
		conn.Close()
		return nil, &Error{Class: ClassNetwork, Reason: "connect", Op: op}
	}
	return conn, nil
}

func handshakeError(op string, err error) *Error {
	var cv *tls.CertificateVerificationError
	var ua x509.UnknownAuthorityError
	var ci x509.CertificateInvalidError
	var he x509.HostnameError
	if errors.As(err, &cv) || errors.As(err, &ua) || errors.As(err, &ci) || errors.As(err, &he) {
		return &Error{Class: ClassTLSCert, Reason: "x509", Op: op}
	}
	// A TLS alert from the server (no shared group, protocol version) arrives
	// as a *net.OpError with Op "remote error"; over QUIC it would be AlertError.
	var alert tls.AlertError
	var oe *net.OpError
	if errors.As(err, &alert) || (errors.As(err, &oe) && oe.Op == "remote error") {
		return &Error{Class: ClassPQRefused, Reason: "handshake", Op: op}
	}
	var ne net.Error
	if errors.As(err, &ne) || errors.As(err, &oe) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) || errors.Is(err, os.ErrDeadlineExceeded) {
		return &Error{Class: ClassNetwork, Reason: netReason(err), Op: op}
	}
	// Any other local handshake failure (a group the client did not offer, a
	// protocol violation) is a refusal to speak the hybrid group.
	return &Error{Class: ClassPQRefused, Reason: "handshake", Op: op}
}

func netReason(err error) string {
	var ne net.Error
	if errors.As(err, &ne) && ne.Timeout() {
		return "timeout"
	}
	return "connect"
}

var hex64 = regexp.MustCompile(`^"[0-9a-f]{64}"$`)

// secretHex decodes a JSON string of 64 lowercase hex into bytes, never a Go string.
type secretHex []byte

func (s *secretHex) UnmarshalJSON(b []byte) error {
	if !hex64.Match(b) {
		return errors.New("malformed")
	}
	*s = append((*s)[:0], b[1:len(b)-1]...)
	return nil
}

// classify implements the plan's table: known terminal reasons first (row 4),
// then no_window (row 5), then transient and 5xx (row 6), then success, and
// anything else is terminal (row 7). The status is a cross-check only.
func classify(op string, status int, raw []byte) (*Reply, *Error) {
	var env struct {
		Error  string `json:"error"`
		Reason string `json:"reason"`
	}
	parsed := json.Unmarshal(raw, &env) == nil
	if parsed && env.Error != "" {
		switch {
		case env.Error == "refused" && terminalReasons[env.Reason]:
			return nil, &Error{Class: ClassTerminal, Reason: env.Reason, Status: status, Op: op}
		case env.Error == "refused" && env.Reason == "no_window":
			if op == OpEnroll {
				return nil, &Error{Class: ClassNoWindow, Reason: "no_window", Status: status, Op: op}
			}
			return nil, &Error{Class: ClassTerminal, Reason: "no_window", Status: status, Op: op}
		case env.Error == "refused" && upstreamReasons[env.Reason]:
			return nil, &Error{Class: ClassUpstream, Reason: env.Reason, Status: status, Op: op}
		case env.Error == "unavailable":
			return nil, &Error{Class: ClassUpstream, Reason: "unavailable", Status: status, Op: op}
		case terminalErrors[env.Error]:
			return nil, &Error{Class: ClassTerminal, Reason: env.Error, Status: status, Op: op}
		}
	}
	if status >= 500 {
		r := "status_5xx"
		if parsed && env.Error == "refused" {
			r = "unknown"
		}
		return nil, &Error{Class: ClassUpstream, Reason: r, Status: status, Op: op}
	}
	if status == http.StatusOK && parsed && env.Error == "" {
		if rep := success(op, raw); rep != nil {
			return rep, nil
		}
		return nil, &Error{Class: ClassTerminal, Reason: "malformed", Status: status, Op: op}
	}
	return nil, &Error{Class: ClassTerminal, Reason: "unknown", Status: status, Op: op}
}

func success(op string, raw []byte) *Reply {
	switch op {
	case OpRelease:
		var r struct {
			Passphrase secretHex `json:"passphrase"`
			KekVersion int       `json:"kek_version"`
		}
		if json.Unmarshal(raw, &r) != nil || len(r.Passphrase) != 64 || r.KekVersion < 1 {
			zero(r.Passphrase)
			return nil
		}
		return &Reply{Passphrase: r.Passphrase, KekVersion: r.KekVersion}
	case OpEnroll:
		var r struct {
			Enrolled   bool `json:"enrolled"`
			KekVersion int  `json:"kek_version"`
		}
		if json.Unmarshal(raw, &r) != nil || !r.Enrolled || r.KekVersion < 1 {
			return nil
		}
		return &Reply{KekVersion: r.KekVersion}
	}
	return nil
}
