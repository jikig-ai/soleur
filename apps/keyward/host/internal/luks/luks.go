// Package luks is the only place keyward-host runs cryptsetup (Guard 4, Guard 5).
// Every argv is one of four literal forms the census pins; secrets travel only on
// stdin or an inherited pipe (fd 3, fd 4), never in argv, the environment or a
// path on disk. No form removes, changes or re-encrypts a keyslot (R1: add-only).
package luks

import (
	"bytes"
	"context"
	"errors"
	"os"
	"os/exec"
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
const (
	rcOK    = 0
	rcNoKey = 2
)

// ErrNoKey means the key opens no keyslot (rc 2).
var ErrNoKey = errors.New("cryptsetup: no key available with this passphrase")

// ErrFailed is any other non-zero exit, or a failure to run cryptsetup at all.
var ErrFailed = errors.New("cryptsetup: failed")

const runTimeout = 5 * time.Minute

// Runner runs one cryptsetup binary.
type Runner struct{ Path string }

// Present reports whether key opens a keyslot of dev:
// cryptsetup open --test-passphrase --key-file=- <dev>, key on stdin.
func (r Runner) Present(dev string, key []byte) (bool, error) {
	rc, _, err := r.run([]string{"open", "--test-passphrase", "--key-file=-", dev}, key, nil, nil)
	switch {
	case err != nil:
		return false, ErrFailed
	case rc == rcOK:
		return true, nil
	case rc == rcNoKey:
		return false, nil
	default:
		return false, ErrFailed
	}
}

// AddKey adds newKey to a free keyslot, authorized by existing:
// cryptsetup luksAddKey --key-file=/dev/fd/3 <dev> /dev/fd/4 (options first, per
// the 2.7 synopsis luksAddKey <device> [<key file with new key>]), existing key
// on fd 3 and new key on fd 4, both pipes.
func (r Runner) AddKey(dev string, existing, newKey []byte) error {
	rc, _, err := r.run([]string{"luksAddKey", "--key-file=/dev/fd/3", dev, "/dev/fd/4"}, nil, existing, newKey)
	return verdict(rc, err)
}

// Open maps dev as /dev/mapper/<name>: cryptsetup open --key-file=- <dev> <name>, key on stdin.
func (r Runner) Open(dev, name string, key []byte) error {
	rc, _, err := r.run([]string{"open", "--key-file=-", dev, name}, key, nil, nil)
	return verdict(rc, err)
}

// Version returns cryptsetup's --version line.
func (r Runner) Version() (string, error) {
	rc, out, err := r.run([]string{"--version"}, nil, nil, nil)
	if err := verdict(rc, err); err != nil {
		return "", err
	}
	return string(bytes.TrimSpace(out)), nil
}

func verdict(rc int, err error) error {
	switch {
	case err != nil:
		return ErrFailed
	case rc == rcOK:
		return nil
	case rc == rcNoKey:
		return ErrNoKey
	default:
		return ErrFailed
	}
}

// run is the module's only exec site. stdin, fd3 and fd4 are written through
// pipes and never leave process memory otherwise.
func (r Runner) run(args []string, stdin, fd3, fd4 []byte) (int, []byte, error) {
	ctx, cancel := context.WithTimeout(context.Background(), runTimeout)
	defer cancel()
	cmd := exec.CommandContext(ctx, r.Path, args...)
	cmd.Stdin = bytes.NewReader(stdin)
	var out bytes.Buffer
	cmd.Stdout = &out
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
			return -1, nil, err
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
		return -1, nil, err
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
	if errors.As(err, &ee) && ctx.Err() == nil {
		return ee.ExitCode(), out.Bytes(), nil
	}
	if err != nil {
		return -1, nil, err
	}
	return 0, out.Bytes(), nil
}
