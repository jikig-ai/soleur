// keyward-host: the git-data host's keyward client (ADR-341, slice B, #13762).
//
// Commands: info, enroll, unlock. Exit codes: 0 done, 2 usage or environment
// refused, 10 pq_refused, 11 tls_cert, 12 network, 13 upstream, 14 terminal,
// 15 enroll no_window, 16 cryptsetup, 17 recipient slot empty or malformed,
// 18 host state damaged or unreadable, 19 not enrolled locally. Every class line
// is keyward-host: class=<class> reason=<reason> status=<http|0> op=<op>, op the
// command (info, enroll, unlock, or none). The exit code decides: on a non-zero
// exit the outcome is the last stderr line; on exit 0 it is on stdout (unlock's
// class=ok line, enroll's keyward_enroll line), and stderr may still carry
// class=warn lines. Exit 2 with no class line is a Go runtime crash.
//
// tlsmlkem is on by default from Go 1.24; the directive, the GODEBUG refusal and
// the negotiated-CurveID check keep X25519MLKEM768 from being stripped silently.

//go:debug tlsmlkem=1

package main

import (
	"crypto/rand"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"time"

	"soleur/keyward-host/internal/enroll"
	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/unlock"
	"soleur/keyward-host/internal/wire"
)

const version = "0.1.0"

// Defaults pinned by tests: unlock runs at most deadline + unlock.OpenGrace =
// 240 s. That fits the reopen unit's TimeoutStartSec=300 with the Doppler
// fallback only if B-2's pinned --deadline leaves room for DEVICE_WAIT, the
// Doppler fetch, open and mount (see B-2's budget); this binary does not
// check it. Enroll ends inside the 1,800 s window, and --deadline may not exceed it (R-10:
// every resend in one run then reaches keyward inside isEnrollRetry's bound).
const (
	defaultUnlockDeadline = 180 * time.Second
	defaultEnrollDeadline = 1500 * time.Second
	maxEnrollDeadline     = 1800 * time.Second

	// swapLockWait bounds the swap refusal's wait for the state lock.
	swapLockWait = 2 * time.Second
)

// Seams. Production values only; tests change them from export_test.go, and the
// census refuses an assignment to any of them outside a _test.go file.
var (
	recipientSlot  = embeddedRecipient
	harden         = hardenProcess
	newClient      = wire.NewClient
	stateDir       = state.DefaultDir
	runDir         = enroll.DefaultRunDir
	mapperDir      = unlock.MapperDir
	cryptsetupPath = luks.DefaultPath
	bootID         = unlock.ReadBootID
	swapsPath      = "/proc/swaps"
)

// refusedEnv (R-5): GODEBUG (tlsmlkem=0 would strip the group), GOTRACEBACK
// (crash would dump P, R and the existing key into a core) and SSLKEYLOGFILE.
// Proxy and CA variables are inert: there is no http.Transport and no system
// pool, and a test pins that they change nothing.
var refusedEnv = []string{"GODEBUG", "GOTRACEBACK", "SSLKEYLOGFILE"}

// hostLabels is the Worker's LABELS (apps/keyward/worker/src/config.js); a
// parity test reads that file. Any other label would be refused remotely.
var hostLabels = map[string]bool{"prd": true, "rehearsal": true}

// nameRE is the mapper name's shape.
var nameRE = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)

const usage = "usage: keyward-host info | enroll --label L --device DEV | unlock --label L --device DEV [--name git-data]"

// maxKey is the largest existing LUKS key accepted on stdin.
const maxKey = 8192

func main() {
	os.Exit(run(os.Args[1:], os.Environ(), os.Stdin, os.Stdout, os.Stderr))
}

func line(w io.Writer, class, reason, op string) {
	fmt.Fprintln(w, wire.FormatLine(class, reason, 0, op))
}

func run(args, environ []string, stdin io.Reader, stdout, stderr io.Writer) int {
	op := "none"
	if len(args) > 0 {
		op = args[0]
	}
	switch op {
	case wire.OpInfo, wire.OpEnroll, wire.OpUnlock:
	default:
		op = "none"
	}
	for _, kv := range environ {
		name, _, _ := strings.Cut(kv, "=")
		for _, r := range refusedEnv {
			if strings.EqualFold(name, r) {
				fmt.Fprintln(stderr, wire.FormatLine(wire.ClassUsage, "env", 0, op)+" var="+r)
				return wire.ExitUsage
			}
		}
	}
	switch op {
	case wire.OpInfo:
		return info(stdout)
	case wire.OpEnroll:
		return cmdEnroll(args[1:], stdin, stdout, stderr)
	case wire.OpUnlock:
		return cmdUnlock(args[1:], stdout, stderr)
	}
	fmt.Fprintln(stdout, usage)
	line(stderr, wire.ClassUsage, "args", op)
	return wire.ExitUsage
}

// hostState is info's read-only view of the host: no lock, no secret.
// EnrollPhase is posted, enrolled, absent, damaged (the file does not start
// with a known phase), permission (the run dir or the file denies this user)
// or unreadable (any other read error). EnrollLabel and EnrollRecipientSHA256
// are the pending file's label and recipient_sha256, read by
// enroll.PendingHead from the bytes before R ("" when absent or unknown).
// StateError is set only by the files under the state directory, never by the
// pending file.
type hostState struct {
	Enrolled              *state.Enrolled `json:"enrolled"`
	Counter               uint64          `json:"counter"`
	Pending               bool            `json:"pending"`
	EnrollPhase           string          `json:"enroll_pending_phase"`
	EnrollLabel           string          `json:"enroll_pending_label"`
	EnrollRecipientSHA256 string          `json:"enroll_pending_recipient_sha256"`
	StateError            string          `json:"state_error"`
}

func readHostState() hostState {
	hs := hostState{EnrollPhase: "absent"}
	note := func(err error) {
		switch {
		case err == nil || errors.Is(err, fs.ErrNotExist):
		case errors.Is(err, state.ErrDamaged):
			hs.StateError = "damaged"
		case hs.StateError != "":
		case errors.Is(err, fs.ErrPermission):
			hs.StateError = "permission" // the state is root-only; info run as another user cannot read it
		default:
			hs.StateError = "io"
		}
	}
	store := state.Store{Dir: stateDir}
	enr, err := store.LoadEnrolled()
	note(err)
	hs.Enrolled = enr
	st, err := store.Load()
	note(err)
	hs.Counter, hs.Pending = st.Counter, st.Pending != nil
	head, err := enroll.PendingHead(runDir)
	switch {
	case err == nil:
		hs.EnrollPhase, hs.EnrollLabel, hs.EnrollRecipientSHA256 = head.Phase, head.Label, head.RecipientSHA256
	case errors.Is(err, fs.ErrNotExist):
	case errors.Is(err, state.ErrDamaged):
		hs.EnrollPhase = "damaged"
	case errors.Is(err, fs.ErrPermission):
		hs.EnrollPhase = "permission" // /run/keyward is root-only, as state_error permission
	default:
		hs.EnrollPhase = "unreadable"
	}
	return hs
}

func info(stdout io.Writer) int {
	ri := inspectRecipient(recipientSlot)
	out, _ := json.Marshal(struct {
		Version          string `json:"version"`
		Go               string `json:"go"`
		Origin           string `json:"origin"`
		Suite            string `json:"suite"`
		RecipientSHA256  string `json:"recipient_sha256"`
		RecipientPresent bool   `json:"recipient_present"`
		CheckBuild       bool   `json:"check_build"`
		hostState
	}{version, runtime.Version(), wire.Origin, wire.Suite, ri.sha256, ri.present, ri.checkOnly, readHostState()})
	fmt.Fprintln(stdout, string(out))
	return 0
}

type common struct {
	label, device string
	deadline      time.Duration
}

func parse(op string, args []string, deadline, maxDeadline time.Duration, extra func(*flag.FlagSet)) (*common, bool) {
	fs := flag.NewFlagSet(op, flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	c := &common{}
	fs.StringVar(&c.label, "label", "", "")
	fs.StringVar(&c.device, "device", "", "")
	fs.DurationVar(&c.deadline, "deadline", deadline, "")
	if extra != nil {
		extra(fs)
	}
	if fs.Parse(args) != nil || fs.NArg() != 0 || !hostLabels[c.label] ||
		!filepath.IsAbs(c.device) || filepath.Clean(c.device) != c.device || c.deadline <= 0 || (maxDeadline > 0 && c.deadline > maxDeadline) {
		return nil, false
	}
	return c, true
}

// swapAreas reports whether /proc/swaps lists any swap area (a header line, then
// one line per area).
func swapAreas() (listed bool, err error) {
	raw, err := os.ReadFile(swapsPath)
	return err == nil && len(strings.Split(strings.TrimSpace(string(raw)), "\n")) > 1, err
}

// swapPending is R-1 as amended by R-9: enroll refuses with swap listed or the
// list unreadable (it cannot prove R stays out of swap), and
// enroll.RefuseSwapPending decides whether the pending R is deleted or kept.
// hardened says harden succeeded: only then is R read. It prints the
// class=warn line, if any; the caller prints the outcome line after it. It
// waits at most swapLockWait for the state lock and prints no lock_wait.
func swapPending(stderr io.Writer, hardened bool) {
	if reason := enroll.RefuseSwapPending(state.Store{Dir: stateDir}, runDir, swapLockWait, hardened, nil); reason != "" {
		line(stderr, wire.ClassWarn, reason, wire.OpEnroll)
	}
}

func cmdEnroll(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	// The slot holds no secret, so it is checked first: a binary carrying an
	// empty or test recipient exits 17 even where hardening is not possible.
	ri := inspectRecipient(recipientSlot)
	if ri.problem != "" {
		line(stderr, wire.ClassRecipient, ri.problem, wire.OpEnroll)
		return wire.ExitRecipient
	}
	// Harden before any secret is read: the swap refusal may parse a pending R.
	// When harden fails with swap listed or unreadable (u1), the refusal still
	// deletes a posted or damaged pending, judged from the bytes before R.
	if err := harden(); err != nil {
		if listed, serr := swapAreas(); listed || serr != nil {
			swapPending(stderr, false)
		}
		line(stderr, wire.ClassUsage, "harden", wire.OpEnroll)
		return wire.ExitUsage
	}
	// R and the existing key must never reach swap: refuse before stdin is read
	// and before a new R exists.
	if listed, err := swapAreas(); listed || err != nil {
		swapPending(stderr, true)
		line(stderr, wire.ClassUsage, "swap", wire.OpEnroll)
		return wire.ExitUsage
	}
	c, ok := parse(wire.OpEnroll, args, defaultEnrollDeadline, maxEnrollDeadline, nil)
	if !ok {
		line(stderr, wire.ClassUsage, "args", wire.OpEnroll)
		return wire.ExitUsage
	}
	existing, err := readKey(stdin)
	if err != nil && !(errors.Is(err, errEmptyStdin) && enrolledAs(c.label)) {
		line(stderr, wire.ClassUsage, "stdin", wire.OpEnroll)
		return wire.ExitUsage
	}
	// D3 reprint (#13890 B-2): a later boot runs enroll with an empty stdin
	// (`</dev/null`, no secret). Only an empty stdin on a host already enrolled
	// under this label gets here with existing == nil; e.Run re-reads
	// enrolled.json under the state lock and reprints before it would use
	// Existing.
	defer clear(existing)
	client := newClient(c.deadline)
	client.Warn, client.WarnOp = stderr, wire.OpEnroll
	e := enroll.Enroll{
		Store:     state.Store{Dir: stateDir},
		Client:    client,
		Luks:      luks.New(cryptsetupPath),
		Recipient: ri.recipient,
		Label:     c.label,
		Device:    c.device,
		Existing:  existing,
		RunDir:    runDir,
		BootID:    bootID,
		Rand:      rand.Reader,
		Out:       stdout,
		Warn:      stderr,
		Sign:      wire.Sign,
	}
	if werr := e.Run(); werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	return 0
}

var (
	errStdin      = errors.New("stdin")
	errEmptyStdin = errors.New("stdin: empty")
)

// readKey reads the existing LUKS key from stdin, byte for byte (no trimming:
// a newline-suffixed key fails the presence check before anything is spent),
// into one fixed buffer that never grows or copies. An empty stdin is
// errEmptyStdin: only the D3 reprint accepts it; both refuse reason=stdin.
func readKey(stdin io.Reader) ([]byte, error) {
	buf := make([]byte, maxKey+1)
	n, err := io.ReadFull(stdin, buf)
	if errors.Is(err, io.ErrUnexpectedEOF) && n > 0 {
		return buf[:n:n], nil
	}
	clear(buf) // empty, over maxKey, or a read error
	if n == 0 && errors.Is(err, io.EOF) {
		return nil, errEmptyStdin
	}
	return nil, errStdin
}

// enrolledAs reports whether enrolled.json loads and names label. Read-only
// and lock-free: it only decides whether an empty stdin may reach e.Run, which
// re-checks under the lock.
func enrolledAs(label string) bool {
	enr, err := state.Store{Dir: stateDir}.LoadEnrolled()
	return err == nil && enr.Label == label
}

func warnSwap(stderr io.Writer, op string) {
	if listed, _ := swapAreas(); listed {
		line(stderr, wire.ClassWarn, "swap_present", op)
	}
}

// newUnlock builds the unlock command: one deadline for the lock wait and the
// release, and cryptsetup open killed OpenGrace after it (R-8).
func newUnlock(c *common, name string, stderr io.Writer) unlock.Unlock {
	client := newClient(c.deadline)
	client.Warn, client.WarnOp = stderr, wire.OpUnlock
	return unlock.Unlock{
		Release: unlock.Release{
			Store:  state.Store{Dir: stateDir},
			Client: client,
			Label:  c.label,
			BootID: bootID,
			Sign:   wire.Sign,
		},
		Luks:      luks.New(cryptsetupPath),
		Device:    c.device,
		Name:      name,
		MapperDir: mapperDir,
		OpenBy:    client.Deadline.Add(unlock.OpenGrace),
		Warn:      stderr,
	}
}

func cmdUnlock(args []string, stdout, stderr io.Writer) int {
	if err := harden(); err != nil {
		line(stderr, wire.ClassUsage, "harden", wire.OpUnlock)
		return wire.ExitUsage
	}
	var name string
	c, ok := parse(wire.OpUnlock, args, defaultUnlockDeadline, 0, func(fs *flag.FlagSet) {
		fs.StringVar(&name, "name", "git-data", "")
	})
	if !ok || !nameRE.MatchString(name) {
		line(stderr, wire.ClassUsage, "args", wire.OpUnlock)
		return wire.ExitUsage
	}
	warnSwap(stderr, wire.OpUnlock)
	res, werr := newUnlock(c, name, stderr).Run()
	if werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	fmt.Fprintln(stdout, res.Line())
	return 0
}
