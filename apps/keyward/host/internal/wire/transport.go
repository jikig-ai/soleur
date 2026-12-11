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
	"os"
	"regexp"
	"strconv"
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

	// ClassWarn marks a line that is not the outcome: a retry, a swap warning,
	// a save failure after the outcome was decided. On a non-zero exit the
	// outcome is the last stderr line. On exit 0 the outcome is on stdout, and
	// warn lines may still follow it on stderr.
	ClassWarn = "warn"

	// ClassOK marks unlock's success line on stdout.
	ClassOK = "ok"
)

// Ops: the op= token of every line. OpInfo, OpEnroll and OpUnlock are the
// commands. OpRelease is a transport op only: Client.Do uses it to pick the
// 10 s backoff ceiling and the passphrase answer, and it stamps it on the
// errors of a release. It never prints: unlock.Unlock.Run and enroll.Run stamp
// their own op on every error and warn line they return or print, and main sets
// Client.WarnOp for the retry warn lines.
const (
	OpInfo    = "info"
	OpEnroll  = "enroll"
	OpUnlock  = "unlock"
	OpRelease = "release"
)

// Seams. Only tests change them: SetTestTarget (testhook.go) and the package's
// own export_test.go. The census refuses a call to SetTestTarget outside a
// _test.go file and any write to these variables outside SetTestTarget's body.
var (
	curves   = []tls.CurveID{tls.X25519MLKEM768}
	roots    = embeddedRoots()
	dialAddr = ""

	dialTimeout    = 10 * time.Second
	attemptTimeout = 30 * time.Second
)

// host is ORIGIN's hostname; Origin is built from it.
const host = "keyward.soleur-keyward.workers.dev"

// Backoff ceilings (R-8): a release must finish within the unlock deadline plus
// the cryptsetup minute, so it waits at most 10 s between attempts; an enroll
// waits for an operator to open a window and keeps 60 s.
const (
	releaseBackoffCap = 10 * time.Second
	enrollBackoffCap  = 60 * time.Second
)

// The Worker's refusal reasons ({"error":"refused","reason":X}) on the release
// and enroll paths. TestWorkerReasonsAreClassified extracts every one from
// apps/keyward/worker/src and requires it here. classify is the only filter of
// server-sent text: a reason outside these sets becomes "unknown", because B-2
// forwards the stderr line to Sentry and nothing a server sent may reach it.
var terminalReasons = map[string]bool{
	"locked": true, "not_enrolled": true, "signature": true, "ip": true, "counter": true,
	"expect_kek": true, "kek_exists": true, "recovery_unacked": true, "body": true,
	"age_r_too_large": true, "kek_missing": true, "label": true,
}
var upstreamReasons = map[string]bool{
	"control_unreachable": true, "conflict": true, "enroll_write": true, "audit_write": true,
}

// terminalErrors are Worker {"error":X} answers that no retry can change.
// "internal" is not one: an exception inside the Durable Object may be
// transient, so it is retried as upstream (R-7).
var terminalErrors = map[string]bool{"label": true, "too_large": true, "not_found": true, "method": true}

// reasonShape is the shape of every reason this module prints: one fixed
// lowercase token, so the line always parses as key=value fields.
var reasonShape = regexp.MustCompile(`^[a-z0-9_]{1,40}$`)

// Error is a classified failure. It carries fixed tokens only.
type Error struct {
	Class  string
	Reason string
	Status int
	Op     string
	// Sent: this attempt or an earlier one in the same Do call got past the
	// handshake, so keyward may have received the bytes. enroll deletes a
	// pending it created this run on a handshake class only when Sent is unset
	// (R-10). Never printed.
	Sent bool
}

func (e *Error) Error() string { return e.Line() }

// FormatLine is the one class line format:
// keyward-host: class=<class> reason=<reason> status=<status> op=<op>.
// A reason that is not a single lowercase token prints as "unknown".
func FormatLine(class, reason string, status int, op string) string {
	if !reasonShape.MatchString(reason) {
		reason = "unknown"
	}
	return "keyward-host: class=" + class + " reason=" + reason + " status=" + strconv.Itoa(status) + " op=" + op
}

// Line is the one stderr line B-2 forwards: no wrapped error, body or value.
// Server text was already reduced to known tokens by classify.
func (e *Error) Line() string { return FormatLine(e.Class, e.Reason, e.Status, e.Op) }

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
	if r != nil {
		clear(r.Passphrase)
	}
}

// Client sends one signed request with retries. Now and Sleep are injected so
// deadline and backoff tests run in milliseconds.
type Client struct {
	Now      func() time.Time
	Sleep    func(time.Duration)
	Deadline time.Time
	// Warn receives a class=warn line on the first retry and on each change of
	// the retried class; nil means os.Stderr.
	Warn io.Writer
	// WarnOp is the command's op stamped on warn lines (unlock, enroll); empty
	// means the op passed to Do.
	WarnOp string
}

// NewClient returns a client with the real clock and the given overall deadline.
func NewClient(d time.Duration) *Client {
	return &Client{Now: time.Now, Sleep: time.Sleep, Deadline: time.Now().Add(d)}
}

// Do sends body (already signed by sig) to path, resending the same bytes on
// network and upstream failures (and enroll no_window) with capped exponential
// backoff (1 s doubling to 10 s for release, 60 s for enroll) while the next
// attempt still starts before the deadline. pq_refused, tls_cert and terminal
// answers are never retried.
func (c *Client) Do(op, path string, body []byte, sig string) (*Reply, *Error) {
	backoff, ceiling := time.Second, enrollBackoffCap
	if op == OpRelease {
		ceiling = releaseBackoffCap
	}
	warned, sent := "", false
	for {
		rep, e := c.attempt(op, path, body, sig)
		if e == nil {
			return rep, nil
		}
		sent = sent || e.Sent
		e.Sent = sent
		retry := e.Class == ClassNetwork || e.Class == ClassUpstream || (e.Class == ClassNoWindow && op == OpEnroll)
		if !retry {
			return nil, e
		}
		if !c.Now().Add(backoff).Before(c.Deadline) {
			return nil, e
		}
		if e.Class != warned {
			c.warn(op, e)
			warned = e.Class
		}
		c.Sleep(backoff)
		backoff = min(backoff*2, ceiling)
	}
}

// warn prints `keyward-host: class=warn reason=retry_<class> status=<n> op=<op>`.
func (c *Client) warn(op string, e *Error) {
	w := c.Warn
	if w == nil {
		w = os.Stderr
	}
	if c.WarnOp != "" {
		op = c.WarnOp
	}
	io.WriteString(w, (&Error{Class: ClassWarn, Reason: "retry_" + e.Class, Status: e.Status, Op: op}).Line()+"\n")
}

// maxResponse bounds the status line, headers and body read from one answer.
const maxResponse = 64 << 10

func (c *Client) attempt(op, path string, body []byte, sig string) (rep *Reply, e *Error) {
	remaining := c.Deadline.Sub(c.Now())
	if remaining <= 0 {
		return nil, &Error{Class: ClassNetwork, Reason: "deadline", Op: op}
	}
	per := attemptTimeout
	if remaining < per {
		per = remaining
	}
	conn, e := dial(op, time.Now().Add(per))
	if e != nil {
		return nil, e
	}
	defer conn.Close()
	defer func() {
		if e != nil {
			e.Sent = true
		}
	}()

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
	resp, err := http.ReadResponse(bufio.NewReader(io.LimitReader(conn, maxResponse)), req)
	if err != nil {
		return nil, &Error{Class: ClassNetwork, Reason: netReason(err), Op: op}
	}
	defer resp.Body.Close()
	raw, err := io.ReadAll(io.LimitReader(resp.Body, 4096))
	if err != nil {
		return nil, &Error{Class: ClassNetwork, Reason: netReason(err), Status: resp.StatusCode, Op: op}
	}
	defer clear(raw)
	return classify(op, resp.StatusCode, raw)
}

// target is where dial connects: ORIGIN's host on 443 over IPv4, unless a test
// pointed the transport at a local server.
func target() (network, addr string) {
	if dialAddr != "" {
		return "tcp4", dialAddr
	}
	return "tcp4", net.JoinHostPort(host, "443")
}

// dial is the single chokepoint: tcp4 to ORIGIN's host on 443, embedded roots,
// TLS 1.3 (MinVersion; Go offers nothing above it), X25519MLKEM768 only, and
// the negotiated group asserted before the caller can write a byte.
func dial(op string, deadline time.Time) (*tls.Conn, *Error) {
	cfg := &tls.Config{
		ServerName:       host,
		RootCAs:          roots,
		MinVersion:       tls.VersionTLS13,
		CurvePreferences: append([]tls.CurveID(nil), curves...),
	}
	network, addr := target()
	d := &net.Dialer{Timeout: dialTimeout, Deadline: deadline}
	conn, err := tls.DialWithDialer(d, network, addr, cfg)
	if err != nil {
		return nil, handshakeError(op, err)
	}
	if conn.ConnectionState().CurveID != tls.X25519MLKEM768 {
		conn.Close()
		return nil, &Error{Class: ClassPQRefused, Reason: "group", Op: op}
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
	// as a *net.OpError with Op "remote error".
	var oe *net.OpError
	if errors.As(err, &oe) && oe.Op == "remote error" {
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

// secretHex keeps the 64 lowercase ASCII hex bytes of a JSON string as they are
// (not decoded) in a byte slice, never a Go string, so they can be cleared.
type secretHex []byte

func (s *secretHex) UnmarshalJSON(b []byte) error {
	if !hex64.Match(b) {
		return errors.New("malformed")
	}
	*s = append((*s)[:0], b[1:len(b)-1]...)
	return nil
}

// classify implements the plan's table. A refused answer is decided by its
// reason alone, whatever the status: known terminal reasons (row 4), no_window
// (row 5), known upstream reasons (row 6), and any other reason is terminal
// "unknown" (R-7: an unrecognized refusal is never retried). Then
// {"error":"unavailable"} and {"error":"internal"} are upstream, the other
// known errors terminal; any other 5xx is upstream status_5xx; a well-formed
// 200 is success; anything else is terminal (row 7).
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
		case env.Error == "refused":
			return nil, &Error{Class: ClassTerminal, Reason: "unknown", Status: status, Op: op}
		case env.Error == "unavailable" || env.Error == "internal":
			return nil, &Error{Class: ClassUpstream, Reason: env.Error, Status: status, Op: op}
		case terminalErrors[env.Error]:
			return nil, &Error{Class: ClassTerminal, Reason: env.Error, Status: status, Op: op}
		}
	}
	if status >= 500 {
		return nil, &Error{Class: ClassUpstream, Reason: "status_5xx", Status: status, Op: op}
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
			clear(r.Passphrase)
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
