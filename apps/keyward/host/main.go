// keyward-host: the git-data host's keyward client (ADR-341, slice B, #13762).
//
// Commands: info, enroll, unlock. Exit codes: 0 done, 2 usage or environment
// refused, 10 pq_refused, 11 tls_cert, 12 network, 13 upstream, 14 terminal,
// 15 enroll no_window, 16 cryptsetup, 17 recipient slot empty or malformed,
// 18 host state damaged or unreadable, 19 not enrolled locally. Every stderr
// line is keyward-host: class=<class> reason=<reason> status=<http|0> op=<op>;
// class=warn lines may precede it, and the outcome is always the last line.
// op is the command (info, enroll, unlock, or none).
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

// Defaults pinned by tests: unlock must leave the Doppler fallback room inside
// the reopen unit's TimeoutStartSec=300 (deadline + unlock.OpenGrace = 240 s);
// enroll ends inside the 1,800 s window.
const (
	defaultUnlockDeadline = 180 * time.Second
	defaultEnrollDeadline = 1500 * time.Second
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
	case "info", "enroll", "unlock":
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
	case "info":
		return info(stdout)
	case "enroll":
		return cmdEnroll(args[1:], stdin, stdout, stderr)
	case "unlock":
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
		case hs.StateError == "":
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

func parse(op string, args []string, deadline time.Duration, extra func(*flag.FlagSet)) (*common, bool) {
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
		!filepath.IsAbs(c.device) || filepath.Clean(c.device) != c.device || c.deadline <= 0 {
		return nil, false
	}
	return c, true
}

// swapListed reports whether /proc/swaps lists any swap area. An unreadable
// file counts as swap: enroll cannot prove R stays out of it.
func swapListed() bool {
	raw, err := os.ReadFile(swapsPath)
	return err != nil || len(strings.Split(strings.TrimSpace(string(raw)), "\n")) > 1
}

func cmdEnroll(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	// The slot holds no secret, so it is checked first: a binary carrying an
	// empty or test recipient exits 17 even where hardening is not possible.
	ri := inspectRecipient(recipientSlot)
	if ri.problem != "" {
		line(stderr, wire.ClassRecipient, ri.problem, "enroll")
		return wire.ExitRecipient
	}
	// R-1: R and the existing key must never reach swap. With swap listed (or
	// the list unreadable) enroll refuses before any secret exists, and a
	// pending R from an earlier run is deleted.
	if swapListed() {
		enroll.DiscardPending(runDir)
		line(stderr, wire.ClassUsage, "swap", "enroll")
		return wire.ExitUsage
	}
	if err := harden(); err != nil {
		line(stderr, wire.ClassUsage, "harden", "enroll")
		return wire.ExitUsage
	}
	c, ok := parse("enroll", args, defaultEnrollDeadline, nil)
	if !ok {
		line(stderr, wire.ClassUsage, "args", "enroll")
		return wire.ExitUsage
	}
	existing, err := readKey(stdin)
	if err != nil {
		line(stderr, wire.ClassUsage, "stdin", "enroll")
		return wire.ExitUsage
	}
	defer clear(existing)
	client := newClient(c.deadline)
	client.Warn, client.WarnOp = stderr, "enroll"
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
	if raw, err := os.ReadFile(swapsPath); err == nil && len(strings.Split(strings.TrimSpace(string(raw)), "\n")) > 1 {
		line(stderr, wire.ClassWarn, "swap_present", op)
	}
}

// newUnlock builds the unlock command: one deadline for the lock wait and the
// release, and cryptsetup open killed OpenGrace after it (R-8).
func newUnlock(c *common, name string, stderr io.Writer) unlock.Unlock {
	client := newClient(c.deadline)
	client.Warn, client.WarnOp = stderr, "unlock"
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
		line(stderr, wire.ClassUsage, "harden", "unlock")
		return wire.ExitUsage
	}
	var name string
	c, ok := parse("unlock", args, defaultUnlockDeadline, func(fs *flag.FlagSet) {
		fs.StringVar(&name, "name", "git-data", "")
	})
	if !ok || !nameRE.MatchString(name) {
		line(stderr, wire.ClassUsage, "args", "unlock")
		return wire.ExitUsage
	}
	warnSwap(stderr, "unlock")
	res, werr := newUnlock(c, name, stderr).Run()
	if werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	fmt.Fprintln(stdout, res.Line())
	return 0
}
