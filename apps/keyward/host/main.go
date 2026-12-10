// keyward-host: the git-data host's keyward client (ADR-341, slice B, #13762).
//
// Commands: info, enroll, unlock. Exit codes: 0 done, 2 usage or environment
// refused, 10 pq_refused, 11 tls_cert, 12 network, 13 upstream, 14 terminal,
// 15 enroll no_window, 16 cryptsetup, 17 recipient slot empty or malformed,
// 18 host state damaged, 19 not enrolled locally. One stderr line per failure:
// keyward-host: class=<class> reason=<reason> status=<http|0> op=<op>.
//
// tlsmlkem is on by default from Go 1.24; the directive, the GODEBUG refusal and
// the negotiated-CurveID check keep X25519MLKEM768 from being stripped silently.

//go:debug tlsmlkem=1

package main

import (
	"bufio"
	"crypto/rand"
	"encoding/json"
	"flag"
	"fmt"
	"io"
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
// the reopen unit's TimeoutStartSec=300; enroll ends inside the 1,800 s window.
const (
	defaultUnlockDeadline = 180 * time.Second
	defaultEnrollDeadline = 1500 * time.Second
)

// Seams. Production values only; tests change them from export_test.go, and the
// census refuses an assignment to any of them outside a _test.go file.
var (
	recipientSlot  = func() []byte { return embeddedRecipient }
	harden         = hardenProcess
	newClient      = wire.NewClient
	stateDir       = state.DefaultDir
	runDir         = enroll.DefaultRunDir
	mapperDir      = unlock.MapperDir
	cryptsetupPath = luks.DefaultPath
	bootID         = unlock.ReadBootID
	swapsPath      = "/proc/swaps"
)

// refusedEnv: GODEBUG (tlsmlkem=0 would strip the group) and GOTRACEBACK
// (crash would dump P, R and the existing key into a core) are load-bearing;
// the rest are the keyward-admin PQ_REFUSED_ENV discipline, belt and braces
// because this binary has no http.Transport and crypto/tls reads none of them.
var refusedEnv = []string{"GODEBUG", "GOTRACEBACK", "SSLKEYLOGFILE", "HTTPS_PROXY", "HTTP_PROXY", "ALL_PROXY", "SSL_CERT_FILE", "SSL_CERT_DIR"}

var labelRE = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,31}$`)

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
		return cmdUnlock(args[1:], stderr)
	}
	line(stderr, wire.ClassUsage, "args", op)
	fmt.Fprintln(stderr, "usage: keyward-host info | enroll --label L --device DEV | unlock --label L --device DEV [--name git-data]")
	return wire.ExitUsage
}

func info(stdout io.Writer) int {
	ri := inspectRecipient(recipientSlot())
	out, _ := json.Marshal(struct {
		Version          string `json:"version"`
		Go               string `json:"go"`
		Origin           string `json:"origin"`
		Suite            string `json:"suite"`
		RecipientSHA256  string `json:"recipient_sha256"`
		RecipientPresent bool   `json:"recipient_present"`
		CheckBuild       bool   `json:"check_build"`
	}{version, runtime.Version(), wire.Origin, wire.Suite, ri.sha256, ri.present, ri.checkOnly})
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
	if fs.Parse(args) != nil || fs.NArg() != 0 || !labelRE.MatchString(c.label) ||
		!filepath.IsAbs(c.device) || filepath.Clean(c.device) != c.device || c.deadline <= 0 {
		return nil, false
	}
	return c, true
}

func warnSwap(stderr io.Writer, op string) {
	raw, err := os.ReadFile(swapsPath)
	if err == nil && len(strings.Split(strings.TrimSpace(string(raw)), "\n")) > 1 {
		line(stderr, "warn", "swap_present", op)
	}
}

func cmdEnroll(args []string, stdin io.Reader, stdout, stderr io.Writer) int {
	// The slot holds no secret, so it is checked first: a binary carrying an
	// empty or test recipient exits 17 even where hardening is not possible.
	ri := inspectRecipient(recipientSlot())
	if ri.problem != "" {
		line(stderr, wire.ClassRecipient, ri.problem, "enroll")
		return wire.ExitRecipient
	}
	rcp, err := parseHybrid(ri.text)
	if err != nil {
		line(stderr, wire.ClassRecipient, "malformed", "enroll")
		return wire.ExitRecipient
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
	defer zero(existing)
	warnSwap(stderr, "enroll")
	e := enroll.Enroll{
		Store:     state.Store{Dir: stateDir},
		Client:    newClient(c.deadline),
		Luks:      luks.Runner{Path: cryptsetupPath},
		Recipient: rcp,
		Label:     c.label,
		Device:    c.device,
		Existing:  existing,
		RunDir:    runDir,
		BootID:    bootID,
		Rand:      rand.Reader,
		Out:       stdout,
		Sign:      wire.Sign,
	}
	if werr := e.Run(); werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	return 0
}

// readKey reads the existing LUKS key from stdin, byte for byte (no trimming:
// a newline-suffixed key fails the presence check before anything is spent).
func readKey(stdin io.Reader) ([]byte, error) {
	b, err := io.ReadAll(io.LimitReader(bufio.NewReader(stdin), 8193))
	if err != nil || len(b) == 0 || len(b) > 8192 {
		zero(b)
		return nil, fmt.Errorf("stdin")
	}
	return b, nil
}

func zero(b []byte) {
	for i := range b {
		b[i] = 0
	}
}

func cmdUnlock(args []string, stderr io.Writer) int {
	if err := harden(); err != nil {
		line(stderr, wire.ClassUsage, "harden", "unlock")
		return wire.ExitUsage
	}
	var name string
	c, ok := parse("unlock", args, defaultUnlockDeadline, func(fs *flag.FlagSet) {
		fs.StringVar(&name, "name", "git-data", "")
	})
	if !ok || !labelRE.MatchString(name) {
		line(stderr, wire.ClassUsage, "args", "unlock")
		return wire.ExitUsage
	}
	warnSwap(stderr, "unlock")
	u := unlock.Unlock{
		Release: unlock.Release{
			Store:  state.Store{Dir: stateDir},
			Client: newClient(c.deadline),
			Label:  c.label,
			BootID: bootID,
			Sign:   wire.Sign,
		},
		Luks:      luks.Runner{Path: cryptsetupPath},
		Device:    c.device,
		Name:      name,
		MapperDir: mapperDir,
	}
	if werr := u.Run(); werr != nil {
		fmt.Fprintln(stderr, werr.Line())
		return werr.Exit()
	}
	return 0
}
