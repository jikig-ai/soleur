// Package state owns keyward-host's files on the root disk (never the LUKS
// volume, B8): host.key, state.json (counter, pending, sticky) and the
// non-secret enrolled.json. It is the only writer of state.json (Guard 3).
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
	"syscall"
)

// DefaultDir is the production state directory (0700 root).
const DefaultDir = "/var/lib/keyward"

// ErrDamaged means a state file exists but cannot be read or parsed: a
// re-enroll is needed, never a fresh counter (exit 18).
var ErrDamaged = errors.New("state damaged")

// Pending is the one in-flight signed request: resent unchanged until answered.
type Pending struct {
	Counter uint64 `json:"counter"`
	Body    string `json:"body"`
	Sig     string `json:"sig"`
}

// State is state.json.
type State struct {
	Counter uint64   `json:"counter"`
	Pending *Pending `json:"pending"`
	Sticky  *string  `json:"sticky"`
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

// traceHook records the atomic-write sequence; only state_test.go sets it.
var traceHook = func(string) {}

func (s Store) path(n string) string { return filepath.Join(s.Dir, n) }

func (s Store) ensureDir() error {
	if err := os.MkdirAll(s.Dir, 0o700); err != nil {
		return err
	}
	return os.Chmod(s.Dir, 0o700)
}

// Lock takes an exclusive flock on state.lock; every release and enroll holds it.
func (s Store) Lock() (unlock func(), err error) {
	if err := s.ensureDir(); err != nil {
		return nil, err
	}
	f, err := os.OpenFile(s.path("state.lock"), os.O_RDWR|os.O_CREATE, 0o600)
	if err != nil {
		return nil, err
	}
	for {
		err = syscall.Flock(int(f.Fd()), syscall.LOCK_EX)
		if !errors.Is(err, syscall.EINTR) {
			break
		}
	}
	if err != nil {
		f.Close()
		return nil, err
	}
	return func() {
		syscall.Flock(int(f.Fd()), syscall.LOCK_UN)
		f.Close()
	}, nil
}

// Load reads state.json. Absent → fs.ErrNotExist; unreadable or unparseable → ErrDamaged.
func (s Store) Load() (State, error) {
	var st State
	raw, err := os.ReadFile(s.path("state.json"))
	if errors.Is(err, fs.ErrNotExist) {
		return st, fs.ErrNotExist
	}
	if err != nil {
		return st, ErrDamaged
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
	return s.atomicWrite("state.json", raw)
}

func (s Store) atomicWrite(name string, raw []byte) error {
	if err := s.ensureDir(); err != nil {
		return err
	}
	suffix := make([]byte, 8)
	if _, err := rand.Read(suffix); err != nil {
		return err
	}
	tmp := s.path("." + name + "." + hex.EncodeToString(suffix))
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	ok := false
	defer func() {
		if !ok {
			f.Close()
			os.Remove(tmp)
		}
	}()
	if _, err := f.Write(raw); err != nil {
		return err
	}
	traceHook("write")
	if err := f.Sync(); err != nil {
		return err
	}
	traceHook("fsync:file")
	if err := f.Close(); err != nil {
		return err
	}
	if err := os.Rename(tmp, s.path(name)); err != nil {
		return err
	}
	ok = true
	traceHook("rename")
	return s.syncDir()
}

func (s Store) syncDir() error {
	d, err := os.Open(s.Dir)
	if err != nil {
		return err
	}
	defer d.Close()
	if err := d.Sync(); err != nil {
		return err
	}
	traceHook("fsync:dir")
	return nil
}

// HostKey reads host.key. Absent → fs.ErrNotExist; anything unusable → ErrDamaged.
func (s Store) HostKey() (ed25519.PrivateKey, error) {
	raw, err := os.ReadFile(s.path("host.key"))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, fs.ErrNotExist
	}
	if err != nil {
		return nil, ErrDamaged
	}
	b, _ := pem.Decode(raw)
	if b == nil || b.Type != "PRIVATE KEY" {
		return nil, ErrDamaged
	}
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

// HostKeyOrCreate returns host.key, creating it (O_EXCL, 0600, fsync file and
// directory) when absent.
func (s Store) HostKeyOrCreate() (ed25519.PrivateKey, error) {
	k, err := s.HostKey()
	if !errors.Is(err, fs.ErrNotExist) {
		return k, err
	}
	if err := s.ensureDir(); err != nil {
		return nil, err
	}
	_, priv, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		return nil, err
	}
	der, err := x509.MarshalPKCS8PrivateKey(priv)
	if err != nil {
		return nil, err
	}
	f, err := os.OpenFile(s.path("host.key"), os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return nil, err
	}
	if err := pem.Encode(f, &pem.Block{Type: "PRIVATE KEY", Bytes: der}); err != nil {
		f.Close()
		return nil, err
	}
	if err := f.Sync(); err != nil {
		f.Close()
		return nil, err
	}
	if err := f.Close(); err != nil {
		return nil, err
	}
	if err := s.syncDir(); err != nil {
		return nil, err
	}
	return priv, nil
}

// LoadEnrolled reads enrolled.json. Absent → fs.ErrNotExist.
func (s Store) LoadEnrolled() (*Enrolled, error) {
	raw, err := os.ReadFile(s.path("enrolled.json"))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, fs.ErrNotExist
	}
	if err != nil {
		return nil, ErrDamaged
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
	return s.atomicWrite("enrolled.json", raw)
}

// Emission is the one stdout line printed on a successful (or repeated) enroll.
func (e Enrolled) Emission() string {
	raw, err := json.Marshal(struct {
		Event string `json:"event"`
		Enrolled
	}{"keyward_enroll", e})
	if err != nil {
		panic("state: emission encoding failed")
	}
	return string(raw)
}
