// Package enroll is phase-1 enrollment and the add-only bind (Guard 4):
// R is escrowed with keyward (age_r) before it enters a keyslot, no luksAddKey
// runs after a presence probe other than rc 0 or 2, and no keyslot is ever removed.
package enroll

import (
	"bytes"
	"crypto/ed25519"
	"crypto/sha256"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"

	"filippo.io/age"
	"filippo.io/age/armor"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/unlock"
	"soleur/keyward-host/internal/wire"
)

// DefaultRunDir is the tmpfs directory that holds R between the enroll POST and
// the bind, for a resume within one boot. It never sits on a persistent disk.
const DefaultRunDir = "/run/keyward"

const pendingName = "enroll-pending.json"

// Phases of the tmpfs pending file.
const (
	PhasePosted   = "posted"
	PhaseEnrolled = "enrolled"
)

// Pending is the tmpfs enroll-pending.json. It holds R in plaintext, so it lives
// only under RunDir and is deleted on every exit unless R is already escrowed.
type Pending struct {
	Phase      string `json:"phase"`
	Label      string `json:"label"`
	RB64       string `json:"r_b64"`
	AgeR       string `json:"age_r"`
	RSHA256    string `json:"r_sha256"`
	Body       string `json:"body"`
	Sig        string `json:"sig"`
	KekVersion int    `json:"kek_version,omitempty"`
}

// Enroll holds what one enrollment needs.
type Enroll struct {
	Store     state.Store
	Client    *wire.Client
	Luks      luks.Runner
	Recipient age.Recipient
	Label     string
	Device    string
	Existing  []byte
	RunDir    string
	BootID    func() (string, error)
	Rand      io.Reader
	Out       io.Writer
	Sign      unlock.SignFunc
}

func fail(class, reason string) *wire.Error {
	return &wire.Error{Class: class, Reason: reason, Op: wire.OpEnroll}
}

// Body builds the exact enroll body bytes; the fixture case pins its shape.
func Body(label, hostPub, ageR, rSHA256, bootID string) ([]byte, error) {
	var buf bytes.Buffer
	enc := json.NewEncoder(&buf)
	enc.SetEscapeHTML(false)
	err := enc.Encode(struct {
		Label   string `json:"label"`
		HostPub string `json:"host_pub"`
		Counter int    `json:"counter"`
		AgeR    string `json:"age_r"`
		RSHA256 string `json:"r_sha256"`
		BootID  string `json:"boot_id"`
	}{label, hostPub, 0, ageR, rSHA256, bootID})
	return bytes.TrimSuffix(buf.Bytes(), []byte("\n")), err
}

func sha256Hex(b []byte) string {
	s := sha256.Sum256(b)
	return hex.EncodeToString(s[:])
}

func zero(b []byte) {
	for i := range b {
		b[i] = 0
	}
}

func (e Enroll) pendingPath() string { return filepath.Join(e.RunDir, pendingName) }

func (e Enroll) loadPending() (*Pending, error) {
	raw, err := os.ReadFile(e.pendingPath())
	if err != nil {
		return nil, err
	}
	defer zero(raw)
	var p Pending
	if json.Unmarshal(raw, &p) != nil || (p.Phase != PhasePosted && p.Phase != PhaseEnrolled) {
		return nil, state.ErrDamaged
	}
	return &p, nil
}

func (e Enroll) savePending(p *Pending) error {
	if err := os.MkdirAll(e.RunDir, 0o700); err != nil {
		return err
	}
	if err := os.Chmod(e.RunDir, 0o700); err != nil {
		return err
	}
	raw, err := json.Marshal(p)
	if err != nil {
		return err
	}
	defer zero(raw)
	tmp := e.pendingPath() + ".tmp"
	os.Remove(tmp)
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
	if err != nil {
		return err
	}
	if _, err := f.Write(raw); err != nil {
		f.Close()
		os.Remove(tmp)
		return err
	}
	if err := f.Close(); err != nil {
		os.Remove(tmp)
		return err
	}
	return os.Rename(tmp, e.pendingPath())
}

// Run enrolls and binds. On every failure the tmpfs pending file is deleted
// unless its phase is enrolled (R is escrowed, and a resume needs it).
func (e Enroll) Run() (err *wire.Error) {
	unlockFn, lerr := e.Store.Lock()
	if lerr != nil {
		return fail(wire.ClassState, "io")
	}
	defer unlockFn()
	var pend *Pending
	defer func() {
		if err != nil && (pend == nil || pend.Phase != PhaseEnrolled) {
			os.Remove(e.pendingPath())
		}
	}()

	// D3: a completed enrollment reprints its emission and sends nothing.
	enr, serr := e.Store.LoadEnrolled()
	switch {
	case serr == nil && enr.Label == e.Label:
		fmt.Fprintln(e.Out, enr.Emission())
		os.Remove(e.pendingPath())
		return nil
	case serr == nil:
		return fail(wire.ClassUsage, "label_mismatch")
	case !errors.Is(serr, fs.ErrNotExist):
		return fail(wire.ClassState, "damaged")
	}

	key, kerr := e.Store.HostKeyOrCreate()
	if kerr != nil {
		if errors.Is(kerr, state.ErrDamaged) {
			return fail(wire.ClassState, "damaged")
		}
		return fail(wire.ClassState, "io")
	}
	pub := key.Public().(ed25519.PublicKey)

	// Step 2: the existing key must open the volume before anything is spent.
	ok, perr := e.Luks.Present(e.Device, e.Existing)
	if perr != nil {
		return fail(wire.ClassCryptsetup, "rc")
	}
	if !ok {
		return fail(wire.ClassCryptsetup, "existing_key")
	}

	p, lerr2 := e.loadPending()
	switch {
	case lerr2 == nil && p.Label == e.Label:
		pend = p
	case lerr2 == nil || errors.Is(lerr2, state.ErrDamaged):
		os.Remove(e.pendingPath())
	case !errors.Is(lerr2, fs.ErrNotExist):
		return fail(wire.ClassState, "io")
	}
	if pend == nil {
		var werr *wire.Error
		pend, werr = e.newPending(key, pub)
		if werr != nil {
			return werr
		}
	}
	R, derr := base64.StdEncoding.DecodeString(pend.RB64)
	if derr != nil || len(R) != 32 || sha256Hex(R) != pend.RSHA256 {
		return fail(wire.ClassState, "damaged")
	}
	defer zero(R)

	// Step 4: escrow first. A resumed phase=enrolled skips the POST.
	if pend.Phase == PhasePosted {
		rep, werr := e.Client.Do(wire.OpEnroll, "/v1/enroll", []byte(pend.Body), pend.Sig)
		if werr != nil {
			return werr
		}
		if err := e.Store.Save(state.State{}); err != nil {
			return fail(wire.ClassState, "io")
		}
		pend.Phase, pend.KekVersion = PhaseEnrolled, rep.KekVersion
		if err := e.savePending(pend); err != nil {
			return fail(wire.ClassState, "io")
		}
	}

	// Step 5: release P with the new enrollment.
	rel := unlock.Release{Store: e.Store, Client: e.Client, Label: e.Label, Key: key, BootID: e.BootID, Sign: e.Sign}
	rep, werr := rel.DoLocked()
	if werr != nil {
		return werr
	}
	P := rep.Passphrase
	defer rep.Zero()

	// Steps 6-8: probe, add only what is missing, verify.
	pOpens, perr := e.Luks.Present(e.Device, P)
	if perr != nil {
		return fail(wire.ClassCryptsetup, "rc")
	}
	rOpens, perr := e.Luks.Present(e.Device, R)
	if perr != nil {
		return fail(wire.ClassCryptsetup, "rc")
	}
	if !pOpens {
		if e.Luks.AddKey(e.Device, e.Existing, P) != nil {
			return fail(wire.ClassCryptsetup, "rc")
		}
	}
	if !rOpens {
		if e.Luks.AddKey(e.Device, e.Existing, R) != nil {
			return fail(wire.ClassCryptsetup, "rc")
		}
	}
	for _, k := range [][]byte{P, R} {
		ok, perr := e.Luks.Present(e.Device, k)
		if perr != nil || !ok {
			return fail(wire.ClassCryptsetup, "verify")
		}
	}
	out := state.Enrolled{
		Label:      e.Label,
		HostKeyFP:  wire.Fingerprint(pub),
		RSHA256:    pend.RSHA256,
		AgeRSHA256: sha256Hex([]byte(pend.AgeR)),
		KekVersion: rep.KekVersion,
	}
	if err := e.Store.SaveEnrolled(out); err != nil {
		return fail(wire.ClassState, "io")
	}
	fmt.Fprintln(e.Out, out.Emission())
	os.Remove(e.pendingPath())
	return nil
}

func (e Enroll) newPending(key ed25519.PrivateKey, pub ed25519.PublicKey) (*Pending, *wire.Error) {
	R := make([]byte, 32)
	defer zero(R)
	if _, err := io.ReadFull(e.Rand, R); err != nil {
		return nil, fail(wire.ClassUsage, "rand")
	}
	var ct bytes.Buffer
	aw := armor.NewWriter(&ct)
	w, err := age.Encrypt(aw, e.Recipient)
	if err != nil {
		return nil, fail(wire.ClassRecipient, "encrypt")
	}
	if _, err := w.Write(R); err != nil || w.Close() != nil || aw.Close() != nil {
		return nil, fail(wire.ClassRecipient, "encrypt")
	}
	boot, err := e.BootID()
	if err != nil || boot == "" || len(boot) > 64 {
		return nil, fail(wire.ClassUsage, "boot_id")
	}
	ageR := ct.String()
	rSHA := sha256Hex(R)
	body, err := Body(e.Label, wire.HostPub(pub), ageR, rSHA, boot)
	if err != nil {
		return nil, fail(wire.ClassUsage, "args")
	}
	sig, err := e.Sign(key, "/v1/enroll", e.Label, 0, body)
	if err != nil {
		return nil, fail(wire.ClassUsage, "args")
	}
	p := &Pending{Phase: PhasePosted, Label: e.Label, RB64: base64.StdEncoding.EncodeToString(R), AgeR: ageR, RSHA256: rSHA, Body: string(body), Sig: sig}
	if err := e.savePending(p); err != nil {
		return nil, fail(wire.ClassState, "io")
	}
	return p, nil
}
