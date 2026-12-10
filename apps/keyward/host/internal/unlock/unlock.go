// Package unlock implements the signed release (Guard 3: counter durability and
// same-bytes retry) and the boot-time `unlock` command.
package unlock

import (
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/wire"
)

// MapperDir is where an opened volume appears.
const MapperDir = "/dev/mapper"

// BootIDPath is the kernel's per-boot id.
const BootIDPath = "/proc/sys/kernel/random/boot_id"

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

func stateErr(err error) *wire.Error {
	if errors.Is(err, state.ErrDamaged) || errors.Is(err, fs.ErrNotExist) {
		return fail(wire.ClassState, "damaged")
	}
	return fail(wire.ClassState, "io")
}

// ReleaseBody builds the exact release body bytes.
func ReleaseBody(label string, counter uint64, bootID string) ([]byte, error) {
	return json.Marshal(struct {
		Label   string `json:"label"`
		Counter uint64 `json:"counter"`
		BootID  string `json:"boot_id"`
	}{label, counter, bootID})
}

// Do takes the state lock and releases.
func (r Release) Do() (*wire.Reply, *wire.Error) {
	unlockFn, err := r.Store.Lock()
	if err != nil {
		return nil, fail(wire.ClassState, "io")
	}
	defer unlockFn()
	return r.DoLocked()
}

// DoLocked releases with the state lock already held. Order (Guard 3): a set
// pending is resent unchanged; otherwise counter+1 and pending are written in
// one atomic step before the first send. Success clears pending and sticky; a
// terminal answer keeps pending and sets sticky, so no new counter is ever signed
// past a refusal. Only a completed enroll resets the state.
func (r Release) DoLocked() (*wire.Reply, *wire.Error) {
	st, err := r.Store.Load()
	if err != nil {
		return nil, stateErr(err)
	}
	if st.Pending == nil {
		if st.Sticky != nil {
			// Sticky without pending is not a state this package writes.
			return nil, fail(wire.ClassState, "damaged")
		}
		boot, err := r.BootID()
		if err != nil || boot == "" || len(boot) > 64 {
			return nil, fail(wire.ClassUsage, "boot_id")
		}
		n := st.Counter + 1
		body, err := ReleaseBody(r.Label, n, boot)
		if err != nil {
			return nil, fail(wire.ClassUsage, "args")
		}
		sig, err := r.Sign(r.Key, "/v1/release", r.Label, n, body)
		if err != nil {
			return nil, fail(wire.ClassUsage, "args")
		}
		st.Counter = n
		st.Pending = &state.Pending{Counter: n, Body: string(body), Sig: sig}
		if err := r.Store.Save(st); err != nil {
			return nil, fail(wire.ClassState, "io")
		}
	}
	rep, werr := r.Client.Do(wire.OpRelease, "/v1/release", []byte(st.Pending.Body), st.Pending.Sig)
	if werr != nil {
		if werr.Class == wire.ClassTerminal {
			reason := werr.Reason
			if !wire.KnownReason(reason) {
				reason = "unknown"
			}
			st.Sticky = &reason
			if err := r.Store.Save(st); err != nil {
				return nil, fail(wire.ClassState, "io")
			}
		}
		return nil, werr
	}
	st.Pending, st.Sticky = nil, nil
	if err := r.Store.Save(st); err != nil {
		rep.Zero()
		return nil, fail(wire.ClassState, "io")
	}
	return rep, nil
}

// Unlock is the boot-time command.
type Unlock struct {
	Release   Release
	Luks      luks.Runner
	Device    string
	Name      string
	MapperDir string
}

// Run opens the volume. It sends no request when the mapper is already open
// (the reopen timer must not spend a release) or when this host never enrolled
// (exit 19, not a refusal).
func (u Unlock) Run() *wire.Error {
	if _, err := os.Stat(filepath.Join(u.MapperDir, u.Name)); err == nil {
		return nil
	}
	enr, err := u.Release.Store.LoadEnrolled()
	if errors.Is(err, fs.ErrNotExist) {
		return fail(wire.ClassUnenrolled, "enrolled_json")
	}
	if err != nil {
		return fail(wire.ClassState, "damaged")
	}
	if enr.Label != u.Release.Label {
		return fail(wire.ClassUsage, "label_mismatch")
	}
	key, err := u.Release.Store.HostKey()
	if err != nil {
		return stateErr(err)
	}
	u.Release.Key = key
	rep, werr := u.Release.Do()
	if werr != nil {
		return werr
	}
	defer rep.Zero()
	if err := u.Luks.Open(u.Device, u.Name, rep.Passphrase); err != nil {
		return &wire.Error{Class: wire.ClassCryptsetup, Reason: "rc", Op: wire.OpRelease}
	}
	return nil
}
