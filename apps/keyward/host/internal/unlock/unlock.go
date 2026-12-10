// Package unlock implements the signed release (Guard 3: counter durability and
// same-bytes retry) and the boot-time `unlock` command.
package unlock

import (
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"time"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/wire"
)

// MapperDir is where an opened volume appears.
const MapperDir = "/dev/mapper"

// BootIDPath is the kernel's per-boot id.
const BootIDPath = "/proc/sys/kernel/random/boot_id"

// OpenGrace is how long cryptsetup open may run past the unlock deadline
// (R-8): the whole run stays within deadline + 60 s, 240 s by default, inside
// the reopen unit's TimeoutStartSec=300.
const OpenGrace = 60 * time.Second

// SignFunc signs a POST body (wire.Sign in production; tests count calls).
type SignFunc func(key ed25519.PrivateKey, path, label string, counter uint64, body []byte) (string, error)

// Release holds what one release needs.
type Release struct {
	Store  state.Store
	Client *wire.Client
	Label  string
	Key    ed25519.PrivateKey
	BootID func() (string, error)
	Sign   SignFunc
	// LockWait, when set, is called once by Do if state.lock is busy at the
	// first try (Unlock.Run prints class=warn reason=lock_wait).
	LockWait func()
}

// Released is an answered release. SaveErr is set when P arrived but state.json
// could not be cleared: P is still good, and the pending request stays and is
// resent (answered as a replay) next time. The caller uses P first, then prints
// SaveErr as a class=warn line.
type Released struct {
	*wire.Reply
	SaveErr *wire.Error
}

// ReadBootID reads the boot id from the kernel.
func ReadBootID() (string, error) {
	raw, err := os.ReadFile(BootIDPath)
	if err != nil {
		return "", err
	}
	return strings.TrimSpace(string(raw)), nil
}

func fail(class, reason string) *wire.Error {
	return &wire.Error{Class: class, Reason: reason, Op: wire.OpRelease}
}

// StateError maps a state package error to its line: ErrBusy is class=usage
// reason=busy (exit 2); an absent or unparseable file is reason=damaged, an
// unsafe directory reason=unsafe_dir, anything else reason=io (all exit 18).
func StateError(err error, op string) *wire.Error {
	e := &wire.Error{Class: wire.ClassState, Reason: "io", Op: op}
	switch {
	case errors.Is(err, state.ErrBusy):
		e.Class, e.Reason = wire.ClassUsage, "busy"
	case errors.Is(err, state.ErrDamaged) || errors.Is(err, fs.ErrNotExist):
		e.Reason = "damaged"
	case errors.Is(err, state.ErrUnsafeDir):
		e.Reason = "unsafe_dir"
	}
	return e
}

// ReleaseBody builds the exact release body bytes.
func ReleaseBody(label string, counter uint64, bootID string) ([]byte, error) {
	return json.Marshal(struct {
		Label   string `json:"label"`
		Counter uint64 `json:"counter"`
		BootID  string `json:"boot_id"`
	}{label, counter, bootID})
}

// Do takes the state lock (polling until the client's deadline) and releases.
func (r Release) Do() (*Released, *wire.Error) {
	unlockFn, err := r.Store.Lock(r.Client.Deadline, r.LockWait)
	if err != nil {
		return nil, StateError(err, wire.OpRelease)
	}
	defer unlockFn()
	return r.DoLocked()
}

// DoLocked releases with the state lock already held. Order (Guard 3): a set
// pending is resent unchanged; otherwise counter+1 and pending are written in
// one atomic step before the first send. Success clears pending. Any failure,
// a terminal answer included, keeps it: no new counter is ever signed while a
// request is pending, so nothing is signed past a refusal. The state clears
// only when the same bytes succeed, or when keyward accepts an enroll's escrow.
func (r Release) DoLocked() (*Released, *wire.Error) {
	st, err := r.Store.Load()
	if err != nil {
		return nil, StateError(err, wire.OpRelease)
	}
	if st.Pending == nil {
		boot, err := r.BootID()
		if err != nil || boot == "" || len(boot) > 64 {
			return nil, fail(wire.ClassUsage, "boot_id")
		}
		n := st.Counter + 1
		body, err := ReleaseBody(r.Label, n, boot)
		if err != nil {
			return nil, fail(wire.ClassUsage, "body")
		}
		sig, err := r.Sign(r.Key, "/v1/release", r.Label, n, body)
		if err != nil {
			return nil, fail(wire.ClassUsage, "sign")
		}
		st.Counter = n
		st.Pending = &state.Pending{Counter: n, Body: string(body), Sig: sig}
		if err := r.Store.Save(st); err != nil {
			return nil, StateError(err, wire.OpRelease)
		}
	}
	rep, werr := r.Client.Do(wire.OpRelease, "/v1/release", []byte(st.Pending.Body), st.Pending.Sig)
	if werr != nil {
		return nil, werr
	}
	out := &Released{Reply: rep}
	st.Pending = nil
	if err := r.Store.Save(st); err != nil {
		out.SaveErr = fail(wire.ClassWarn, "state_save")
	}
	return out, nil
}

// Unlock is the boot-time command.
type Unlock struct {
	Release   Release
	Luks      luks.Runner
	Device    string
	Name      string
	MapperDir string
	// OpenBy kills cryptsetup open at this instant (main: deadline + OpenGrace).
	OpenBy time.Time
	// Warn receives class=warn lines (stderr in production).
	Warn io.Writer
}

// Result is a successful unlock.
type Result struct {
	Reason string // opened | already_open
	Status int    // the release's HTTP status, 0 when nothing was sent
}

// Line is the one stdout line of a successful unlock.
func (r Result) Line() string {
	return wire.FormatLine(wire.ClassOK, r.Reason, r.Status, wire.OpUnlock)
}

// warn prints w as an op=unlock line on Warn (nothing when either is nil).
func (u Unlock) warn(w *wire.Error) {
	if u.Warn != nil && w != nil {
		w.Op = wire.OpUnlock
		io.WriteString(u.Warn, w.Line()+"\n")
	}
}

// Run opens the volume. It sends no request when the mapper is already open
// (the reopen timer must not spend a release) or when this host never enrolled
// (exit 19, not a refusal). Every line it causes carries op=unlock.
func (u Unlock) Run() (res Result, werr *wire.Error) {
	defer func() {
		if werr != nil {
			werr.Op = wire.OpUnlock
		}
	}()
	if _, err := os.Stat(filepath.Join(u.MapperDir, u.Name)); err == nil {
		return Result{Reason: "already_open"}, nil
	}
	enr, err := u.Release.Store.LoadEnrolled()
	if errors.Is(err, fs.ErrNotExist) {
		return res, fail(wire.ClassUnenrolled, "enrolled_json")
	}
	if err != nil {
		return res, StateError(err, wire.OpUnlock)
	}
	if enr.Label != u.Release.Label {
		return res, fail(wire.ClassUsage, "label_mismatch")
	}
	key, err := u.Release.Store.HostKey()
	if err != nil {
		return res, StateError(err, wire.OpUnlock)
	}
	defer clear(key)
	u.Release.Key = key
	u.Release.LockWait = func() { u.warn(&wire.Error{Class: wire.ClassWarn, Reason: "lock_wait"}) }
	rel, werr := u.Release.Do()
	if werr != nil {
		return res, werr
	}
	defer rel.Zero()
	lk := u.Luks
	if !u.OpenBy.IsZero() {
		lk = lk.WithDeadline(u.OpenBy)
	}
	oerr := lk.Open(u.Device, u.Name, rel.Passphrase)
	u.warn(rel.SaveErr)
	if oerr != nil {
		return res, fail(wire.ClassCryptsetup, luks.Reason(oerr))
	}
	return Result{Reason: "opened", Status: 200}, nil
}
