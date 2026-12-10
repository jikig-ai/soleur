// Package luks is the only place keyward-host runs cryptsetup (Guard 4, Guard 5).
// Every argv is one of three literal forms the census pins; secrets travel only
// on a pipe (stdin, or inherited fds 3 and 4), never in argv, the environment or
// a path on disk. No form removes, changes or re-encrypts a keyslot (R1: add-only).
package luks

import (
	"bytes"
	"context"
	"errors"
	"os"
	"os/exec"
	"strconv"
	"time"
)

// DefaultPath is cryptsetup on Ubuntu 24.04. It is injected, never resolved from PATH.
const DefaultPath = "/usr/sbin/cryptsetup"

// cryptsetup 2.7 return codes (cryptsetup(8) "RETURN CODES", identical in 2.8):
// 0 success, 1 wrong parameters, 2 no permission (bad passphrase), 3 out of
// memory, 4 wrong device specified, 5 device already exists or is busy.
// Only rc 0 ("opens") and rc 2 ("this key does not open it") are verdicts of a
// presence check; anything else aborts the bind before any luksAddKey. The CI
// luks job re-checks these meanings against real cryptsetup on a loop device.
const rcNoKey = 2

// ErrNoKey means the key opens no keyslot (rc 2).
var ErrNoKey = errors.New("cryptsetup: no key available with this passphrase")

// ErrFailed is any other non-zero exit, a kill at the deadline, or a failure to
// run cryptsetup at all. Reason names which.
var ErrFailed = errors.New("cryptsetup: failed")

// rcError is a non-zero exit other than rc 2, or rc -1 when cryptsetup did not
// run or was killed.
type rcError struct {
	rc      int
	timeout bool
}

func (e *rcError) Error() string        { return "cryptsetup: failed (" + Reason(e) + ")" }
func (e *rcError) Is(target error) bool { return target == ErrFailed }

// Reason maps a Runner error to its stderr token: no_key (rc 2), rc_1..rc_5,
// rc_other (any other rc, or cryptsetup did not run), timeout (killed at the
// deadline). It never carries cryptsetup's own output.
func Reason(err error) string {
	var re *rcError
	switch {
	case errors.Is(err, ErrNoKey):
		return "no_key"
	case errors.As(err, &re) && re.timeout:
		return "timeout"
	case errors.As(err, &re) && re.rc >= 1 && re.rc <= 5:
		return "rc_" + strconv.Itoa(re.rc)
	default:
		return "rc_other"
	}
}

// runTimeout bounds one cryptsetup run when no deadline is set (enroll's
// presence checks and luksAddKey).
const runTimeout = 5 * time.Minute

// Runner runs one cryptsetup binary. The path is set only through New, which
// main calls with DefaultPath (tests with a stub).
type Runner struct {
	path     string
	deadline time.Time
}

// New returns a runner for the cryptsetup at path.
func New(path string) Runner { return Runner{path: path} }

// WithDeadline returns a runner whose every run is killed at t (instead of
// after runTimeout). unlock uses its deadline plus 60 s (R-8).
func (r Runner) WithDeadline(t time.Time) Runner {
	r.deadline = t
	return r
}

// Present reports whether key opens a keyslot of dev:
// cryptsetup open --test-passphrase --key-file=- <dev>, key on stdin.
func (r Runner) Present(dev string, key []byte) (bool, error) {
	err := r.run([]string{"open", "--test-passphrase", "--key-file=-", dev}, key, nil, nil)
	switch {
	case err == nil:
		return true, nil
	case errors.Is(err, ErrNoKey):
		return false, nil
	default:
		return false, err
	}
}

// AddKey adds newKey to a free keyslot, authorized by existing:
// cryptsetup luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4 (options first, per
// the 2.7 synopsis luksAddKey <device> [<key file with new key>]), existing key
// on fd 3 and new key on fd 4, both pipes.
func (r Runner) AddKey(dev string, existing, newKey []byte) error {
	return r.run([]string{"luksAddKey", "--key-file=/dev/fd/3", dev, "/dev/fd/4"}, nil, existing, newKey)
}

// Open maps dev as /dev/mapper/<name>: cryptsetup open --key-file=- <dev> <name>, key on stdin.
func (r Runner) Open(dev, name string, key []byte) error {
	return r.run([]string{"open", "--key-file=-", dev, name}, key, nil, nil)
}

// run is the module's only exec site. stdin, fd3 and fd4 are written through
// pipes and never leave process memory otherwise; cryptsetup's output is not
// read. It returns nil (rc 0), ErrNoKey (rc 2) or an error that Is ErrFailed.
func (r Runner) run(args []string, stdin, fd3, fd4 []byte) error {
	ctx, cancel := context.WithTimeout(context.Background(), runTimeout)
	if !r.deadline.IsZero() {
		cancel()
		ctx, cancel = context.WithDeadline(context.Background(), r.deadline)
	}
	defer cancel()
	cmd := exec.CommandContext(ctx, r.path, args...)
	cmd.Stdin = bytes.NewReader(stdin)
	var closers []*os.File
	defer func() {
		for _, f := range closers {
			f.Close()
		}
	}()
	writers := 0
	errc := make(chan error, 2)
	for _, secret := range [][]byte{fd3, fd4} {
		if secret == nil {
			break
		}
		pr, pw, err := os.Pipe()
		if err != nil {
			return &rcError{rc: -1}
		}
		closers = append(closers, pr, pw)
		cmd.ExtraFiles = append(cmd.ExtraFiles, pr)
		writers++
		go func(w *os.File, b []byte) {
			_, err := w.Write(b)
			w.Close()
			errc <- err
		}(pw, secret)
	}
	if err := cmd.Start(); err != nil {
		return &rcError{rc: -1}
	}
	// The child holds its own copies of the read ends.
	for _, f := range cmd.ExtraFiles {
		f.Close()
	}
	err := cmd.Wait()
	for i := 0; i < writers; i++ {
		<-errc
	}
	var ee *exec.ExitError
	switch {
	case err == nil:
		return nil
	case ctx.Err() != nil:
		return &rcError{rc: -1, timeout: true}
	case errors.As(err, &ee) && ee.ExitCode() == rcNoKey:
		return ErrNoKey
	case errors.As(err, &ee):
		return &rcError{rc: ee.ExitCode()}
	default:
		return &rcError{rc: -1}
	}
}
