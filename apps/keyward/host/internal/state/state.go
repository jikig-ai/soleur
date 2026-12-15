// Package state owns keyward-host's files on the root disk (never the LUKS
// volume, B8): host.key, state.json (counter and the one pending request) and
// the non-secret enrolled.json. It is the only writer of state.json (Guard 3).
package state

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/x509"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"time"

	"soleur/keyward-host/internal/wire"
)

// DefaultDir is the production state directory (0700 root).
const DefaultDir = "/var/lib/keyward"

// ErrDamaged means a state file exists but cannot be parsed: a re-enroll is
// needed, never a fresh counter (exit 18, reason=damaged). Any other read
// failure is returned as is and reported as reason=io.
var ErrDamaged = errors.New("state damaged")

// ErrBusy means another keyward-host held state.lock past the deadline.
var ErrBusy = errors.New("state busy")

// ErrUnsafeDir means a state or run directory is a symlink, not a directory,
// or (when running as root) not owned by root.
var ErrUnsafeDir = errors.New("state directory unsafe")

// WireError maps an error from this package to its class line: ErrBusy is
// class=usage reason=busy (exit 2); an absent or unparseable file is
// reason=damaged, an unsafe directory reason=unsafe_dir, anything else
// reason=io (all exit 18). Release, unlock and enroll all use it.
func WireError(err error, op string) *wire.Error {
	e := &wire.Error{Class: wire.ClassState, Reason: "io", Op: op}
	switch {
	case errors.Is(err, ErrBusy):
		e.Class, e.Reason = wire.ClassUsage, "busy"
	case errors.Is(err, ErrDamaged) || errors.Is(err, fs.ErrNotExist):
		e.Reason = "damaged"
	case errors.Is(err, ErrUnsafeDir):
		e.Reason = "unsafe_dir"
	}
	return e
}

// Pending is the one in-flight signed request: resent unchanged until answered.
// A set Pending is also the guard after a terminal refusal: no new counter is
// signed while it exists. It clears when the same bytes succeed, or when
// keyward accepts an enroll's escrow (enroll then writes a fresh state.json).
type Pending struct {
	Counter uint64 `json:"counter"`
	Body    string `json:"body"`
	Sig     string `json:"sig"`
}

// State is state.json.
type State struct {
	Counter uint64   `json:"counter"`
	Pending *Pending `json:"pending"`
}

// Enrolled is enrolled.json: written only after a verified bind; no secret.
type Enrolled struct {
	Label      string `json:"label"`
	HostKeyFP  string `json:"host_key_fp"`
	RSHA256    string `json:"r_sha256"`
	AgeRSHA256 string `json:"age_r_sha256"`
	KekVersion int    `json:"kek_version"`
}

// Store is a state directory.
type Store struct{ Dir string }

// Seams: only state_test.go replaces them (census), to observe each fsync on
// the real files.
var (
	syncFile = func(f *os.File) error { return f.Sync() }
	syncDir  = func(d *os.File) error { return d.Sync() }
)

const lockPoll = 100 * time.Millisecond

func (s Store) path(n string) string { return filepath.Join(s.Dir, n) }

// PrivateDir creates dir (0700) if needed and requires it to be a real
// directory, not a symlink, owned by root when running as root, and writable by
// its owner only: a group- or world-writable directory may already hold a
// planted host.key or a state.lock symlink, so it is refused, not repaired.
func PrivateDir(dir string) error {
	if err := os.MkdirAll(dir, 0o700); err != nil {
		return err
	}
	fi, err := os.Lstat(dir)
	if err != nil {
		return err
	}
	if !fi.IsDir() {
		return ErrUnsafeDir
	}
	if os.Geteuid() == 0 {
		st, ok := fi.Sys().(*syscall.Stat_t)
		if !ok || st.Uid != 0 {
			return ErrUnsafeDir
		}
	}
	if fi.Mode().Perm()&0o022 != 0 {
		return ErrUnsafeDir
	}
	return os.Chmod(dir, 0o700)
}

// Lock takes an exclusive flock on state.lock; every release and enroll holds
// it. It polls without blocking and returns ErrBusy once deadline would pass.
// waiting, when not nil, is called once if the first try finds the lock busy
// (the caller prints class=warn reason=lock_wait).
func (s Store) Lock(deadline time.Time, waiting func()) (unlock func(), err error) {
	if err := PrivateDir(s.Dir); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(s.path("state.lock"), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	for {
		err = syscall.Flock(int(f.Fd()), syscall.LOCK_EX|syscall.LOCK_NB)
		if err == nil {
			break
		}
		if errors.Is(err, syscall.EINTR) {
			continue
		}
		if !errors.Is(err, syscall.EWOULDBLOCK) {
			f.Close()
			return nil, err
		}
		if waiting != nil {
			waiting()
			waiting = nil
		}
		if !time.Now().Add(lockPoll).Before(deadline) {
			f.Close()
			return nil, ErrBusy
		}
		time.Sleep(lockPoll)
	}
	release := func() {
		syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
		f.Close()
	}
	if err := s.removeStaleTemps(); err != nil {
		release()
		return nil, err
	}
	return release, nil
}

// The files atomicWrite writes; removeStaleTemps cleans up after each.
const (
	stateFile    = "state.json"
	hostKeyFile  = "host.key"
	enrolledFile = "enrolled.json"
)

var atomicFiles = []string{stateFile, hostKeyFile, enrolledFile}

// tempRandBytes is the random part of an atomicWrite temp name:
// .<name>.<hex of tempRandBytes bytes>.
const tempRandBytes = 8

// tempName is atomicWrite's temp file name for name.
func tempName(name string, rnd []byte) string { return "." + name + "." + hex.EncodeToString(rnd) }

// isTemp reports whether entry has exactly atomicWrite's temp shape for name:
// "." + name + "." + 16 lowercase hex digits. Nothing else matches, so an
// operator's .host.key.bak is never removed.
func isTemp(entry, name string) bool {
	suffix, ok := strings.CutPrefix(entry, "."+name+".")
	if !ok || len(suffix) != 2*tempRandBytes {
		return false
	}
	rnd, err := hex.DecodeString(suffix)
	return err == nil && tempName(name, rnd) == entry
}

// removeStaleTemps deletes atomicWrite temp files a crash left behind (a
// .host.key.<rand> holds a private key). Every atomicWrite runs under the lock,
// so a temp present when the lock is taken belongs to no live writer. A temp
// that cannot be removed fails the lock: the caller reports io.
func (s Store) removeStaleTemps() error {
	ents, err := os.ReadDir(s.Dir)
	if err != nil {
		return err
	}
	for _, ent := range ents {
		for _, n := range atomicFiles {
			if !isTemp(ent.Name(), n) {
				continue
			}
			if err := os.Remove(s.path(ent.Name())); err != nil && !errors.Is(err, fs.ErrNotExist) {
				return err
			}
		}
	}
	return nil
}

// readFile reads one state file: absent → fs.ErrNotExist, other failures as is.
func (s Store) readFile(n string) ([]byte, error) {
	raw, err := os.ReadFile(s.path(n))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, fs.ErrNotExist
	}
	return raw, err
}

// Load reads state.json. Absent → fs.ErrNotExist; unparseable → ErrDamaged.
func (s Store) Load() (State, error) {
	var st State
	raw, err := s.readFile(stateFile)
	if err != nil {
		return st, err
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if dec.Decode(&st) != nil || (st.Pending != nil && (st.Pending.Counter != st.Counter || st.Pending.Body == "" || st.Pending.Sig == "")) {
		return State{}, ErrDamaged
	}
	return st, nil
}

// Save replaces state.json in one atomic step: temp file (O_EXCL, 0600), write,
// fsync, close, rename, fsync of the directory. A crash leaves the old or the new
// state, never a torn one.
func (s Store) Save(st State) error {
	raw, err := json.Marshal(st)
	if err != nil {
		return err
	}
	return s.atomicWrite(stateFile, raw, false)
}

// atomicWrite writes raw to a fresh temp file, fsyncs it, then either renames it
// over name or (noReplace) links it to name, which fails if name exists. The
// temp file never survives, and the directory is fsynced last.
func (s Store) atomicWrite(name string, raw []byte, noReplace bool) error {
	if err := PrivateDir(s.Dir); err != nil {
		return err
	}
	suffix := make([]byte, tempRandBytes)
	if _, err := rand.Read(suffix); err != nil {
		return err
	}
	tmp := s.path(tempName(name, suffix))
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	defer os.Remove(tmp) // after a rename or link, the temp name is gone or a second link
	if _, err := f.Write(raw); err != nil {
		f.Close()
		return err
	}
	if err := syncFile(f); err != nil {
		f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	if noReplace {
		err = os.Link(tmp, s.path(name))
	} else {
		err = os.Rename(tmp, s.path(name))
	}
	if err != nil {
		return err
	}
	if err := os.Remove(tmp); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return s.syncDir()
}

func (s Store) syncDir() error {
	d, err := os.Open(s.Dir)
	if err != nil {
		return err
	}
	defer d.Close()
	return syncDir(d)
}

// HostKey reads host.key. Absent → fs.ErrNotExist; unparseable → ErrDamaged.
func (s Store) HostKey() (ed25519.PrivateKey, error) {
	raw, err := s.readFile(hostKeyFile)
	if err != nil {
		return nil, err
	}
	defer clear(raw)
	b, _ := pem.Decode(raw)
	if b == nil || b.Type != "PRIVATE KEY" {
		return nil, ErrDamaged
	}
	defer clear(b.Bytes)
	k, err := x509.ParsePKCS8PrivateKey(b.Bytes)
	if err != nil {
		return nil, ErrDamaged
	}
	ek, ok := k.(ed25519.PrivateKey)
	if !ok {
		return nil, ErrDamaged
	}
	return ek, nil
}

// HostKeyOrCreate returns host.key, creating it when absent: temp file (O_EXCL,
// 0600), fsync, link to host.key (an existing key is never overwritten), unlink
// the temp, fsync the directory.
func (s Store) HostKeyOrCreate() (ed25519.PrivateKey, error) {
	k, err := s.HostKey()
	if !errors.Is(err, fs.ErrNotExist) {
		return k, err
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	der, err := x509.MarshalPKCS8PrivateKey(priv)
	if err != nil {
		clear(priv)
		return nil, err
	}
	raw := pem.EncodeToMemory(&pem.Block{Type: "PRIVATE KEY", Bytes: der})
	clear(der)
	err = s.atomicWrite(hostKeyFile, raw, true)
	clear(raw)
	if errors.Is(err, fs.ErrExist) {
		// Another writer won the race: its key stands, ours is discarded.
		clear(priv)
		return s.HostKey()
	}
	if err != nil {
		clear(priv)
		return nil, err
	}
	return priv, nil
}

// LoadEnrolled reads enrolled.json. Absent → fs.ErrNotExist; unparseable → ErrDamaged.
func (s Store) LoadEnrolled() (*Enrolled, error) {
	raw, err := s.readFile(enrolledFile)
	if err != nil {
		return nil, err
	}
	var e Enrolled
	if json.Unmarshal(raw, &e) != nil || e.Label == "" || len(e.RSHA256) != 64 || len(e.AgeRSHA256) != 64 || len(e.HostKeyFP) != 16 || e.KekVersion < 1 {
		return nil, ErrDamaged
	}
	return &e, nil
}

// SaveEnrolled writes enrolled.json atomically.
func (s Store) SaveEnrolled(e Enrolled) error {
	raw, err := json.Marshal(e)
	if err != nil {
		return err
	}
	return s.atomicWrite(enrolledFile, raw, false)
}

// Emission is the one stdout line printed on a successful (or repeated) enroll.
func (e Enrolled) Emission() string { return e.Event("keyward_enroll") }

// Event is one stdout JSON line: {"event":<name>, ...the enrolled fields}.
// keyward_escrow is printed once R is escrowed, before the bind.
func (e Enrolled) Event(name string) string {
	raw, err := json.Marshal(struct {
		Event string `json:"event"`
		Enrolled
	}{name, e})
	if err != nil {
		panic("state: emission encoding failed")
	}
	return string(raw)
}
