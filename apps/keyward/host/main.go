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

// opInfo is the read-only command; enroll and unlock use wire.OpEnroll and unlock.OpUnlock.
const opInfo = "info"

// Defaults pinned by tests: unlock must leave the Doppler fallback room inside
// the reopen unit's TimeoutStartSec=300 (deadline + unlock.OpenGrace = 240 s);
// enroll ends inside the 1,800 s window, and --deadline may not exceed it (R-10:
// every resend in one run then reaches keyward inside isEnrollRetry's bound).
const (
	defaultUnlockDeadline = 180 * time.Second
	defaultEnrollDeadline = 1500 * time.Second
	maxEnrollDeadline     = 1800 * time.Second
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
	fmt.Fprintln(w, (&wire.Error{Class: class, Reason: reason, Op: op}).Line())
}

func run(args, environ []string, stdin io.Reader, stdout, stderr io.Writer) int {
	op := "none"
	if len(args) > 0 {
		op = args[0]
	}
	switch op {
	case opInfo, wire.OpEnroll, unlock.OpUnlock:
	default:
		op = "none"
	}
	for _, kv := range environ {
		name, _, _ := strings.Cut(kv, "=")
		for _, r := range refusedEnv {
			if strings.EqualFold(name, r) {
				fmt.Fprintf(stderr, "keyward-host: class=usage reason=env status=0 op=%s var=%s\n", op, r)
				return wire.ExitUsage
			}
		}
	}
	switch op {
	case opInfo:
		return info(stdout)
	case wire.OpEnroll:
		return cmdEnroll(args[1:], stdin, stdout, stderr)
	case unlock.OpUnlock:
		return cmdUnlock(args[1:], stdout, stderr)
	}
	fmt.Fprintln(stdout, usage)
	line(stderr, wire.ClassUsage, "args", op)
	return wire.ExitUsage
}

// hostState is info's read-only view of the host: no lock, no secret.
type hostState struct {
	Enrolled    *state.Enrolled `json:"enrolled"`
	Counter     uint64          `json:"counter"`
	Pending     bool            `json:"pending"`
	EnrollPhase string          `json:"enroll_pending_phase"`
	StateError  string          `json:"state_error"`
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
			hs.StateError = "permission" // info runs as root; the state is root-only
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
	phase, err := enroll.PendingPhase(runDir)
	note(err)
	if phase != "" {
		hs.EnrollPhase = phase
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

// refuseSwap is R-1 as amended by R-9: enroll refuses with swap listed or the
// list unreadable (it cannot prove R stays out of swap). Under the state lock
// (a running enroll holds it) the pending phase is read: a pending R that has
// never reached a keyslot (phase=posted, or a file that does not parse) is
// deleted (pending_discarded); a phase=enrolled one may already be in a keyslot
// and is kept so the next run converges on it (pending_kept). A file that cannot
// be read is kept with no extra line; one that cannot be reached because the
// lock is busy or the run directory is refused is kept (pending_kept).
func refuseSwap(stderr io.Writer) int {
	if reason := pendingUnderSwap(); reason != "" {
		line(stderr, wire.ClassWarn, reason, wire.OpEnroll)
	}
	line(stderr, wire.ClassUsage, "swap", wire.OpEnroll)
	return wire.ExitUsage
}

// pendingUnderSwap applies R-9 to the pending file and names the warn line ("" for none).
func pendingUnderSwap() string {
	present := func() bool {
		_, err := enroll.PendingPhase(runDir)
		return err == nil || errors.Is(err, state.ErrDamaged)
	}
	unlockFn, err := (state.Store{Dir: stateDir}).Lock(time.Now().Add(2 * time.Second))
	if err != nil {
		if present() {
			return "pending_kept"
		}
		return ""
	}
	defer unlockFn()
	if state.PrivateDir(runDir) != nil {
		if present() {
			return "pending_kept"
		}
		return ""
	}
	phase, perr := enroll.PendingPhase(runDir)
	switch {
	case phase == enroll.PhaseEnrolled:
		return "pending_kept"
	case phase == enroll.PhasePosted || errors.Is(perr, state.ErrDamaged):
		if enroll.DiscardPending(runDir) != nil {
			return "pending_kept"
		}
		return "pending_discarded"
	case errors.Is(perr, fs.ErrNotExist):
		enroll.DiscardPending(runDir) // a temp left by a crash before the first rename: R never sent
	}
	return ""
}

func cmdEnroll(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	// The slot holds no secret, so it is checked first: a binary carrying an
	// empty or test recipient exits 17 even where hardening is not possible.
	ri := inspectRecipient(recipientSlot)
	if ri.problem != "" {
		line(stderr, wire.ClassRecipient, ri.problem, wire.OpEnroll)
		return wire.ExitRecipient
	}
	// R and the existing key must never reach swap: refuse before any secret exists.
	if listed, err := swapAreas(); listed || err != nil {
		return refuseSwap(stderr)
	}
	if err := harden(); err != nil {
		line(stderr, wire.ClassUsage, "harden", wire.OpEnroll)
		return wire.ExitUsage
	}
	c, ok := parse(wire.OpEnroll, args, defaultEnrollDeadline, maxEnrollDeadline, nil)
	if !ok {
		line(stderr, wire.ClassUsage, "args", wire.OpEnroll)
		return wire.ExitUsage
	}
	existing, err := readKey(stdin)
	if err != nil {
		line(stderr, wire.ClassUsage, "stdin", wire.OpEnroll)
		return wire.ExitUsage
	}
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

var errStdin = errors.New("stdin")

// readKey reads the existing LUKS key from stdin, byte for byte (no trimming:
// a newline-suffixed key fails the presence check before anything is spent),
// into one fixed buffer that never grows or copies.
func readKey(stdin io.Reader) ([]byte, error) {
	buf := make([]byte, maxKey+1)
	n, err := io.ReadFull(stdin, buf)
	if errors.Is(err, io.ErrUnexpectedEOF) && n > 0 {
		return buf[:n:n], nil
	}
	clear(buf) // empty, over maxKey, or a read error
	return nil, errStdin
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
	client.Warn, client.WarnOp = stderr, unlock.OpUnlock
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
		line(stderr, wire.ClassUsage, "harden", unlock.OpUnlock)
		return wire.ExitUsage
	}
	var name string
	c, ok := parse(unlock.OpUnlock, args, defaultUnlockDeadline, 0, func(fs *flag.FlagSet) {
		fs.StringVar(&name, "name", "git-data", "")
	})
	if !ok || !nameRE.MatchString(name) {
		line(stderr, wire.ClassUsage, "args", unlock.OpUnlock)
		return wire.ExitUsage
	}
	warnSwap(stderr, unlock.OpUnlock)
	res, werr := newUnlock(c, name, stderr).Run()
	if werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	fmt.Fprintln(stdout, res.Line())
	return 0
}
