// Package enroll is phase-1 enrollment and the add-only bind (Guard 4):
// R is escrowed with keyward (age_r) before it enters a keyslot, no luksAddKey
// runs after a presence probe other than rc 0 or 2, and no keyslot is ever removed.
package enroll

import (
	"bytes"
	"crypto/ed25519"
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

// Pending is the tmpfs enroll-pending.json. It holds R in plaintext (r_b64,
// standard base64 through encoding/json's []byte form, so R is never a Go
// string), so it lives only under RunDir. It is deleted on every failure that
// proves the Worker committed nothing; it survives once R may be escrowed.
type Pending struct {
	Phase      string `json:"phase"`
	Label      string `json:"label"`
	R          []byte `json:"r_b64"`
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
	Out       io.Writer // stdout: the keyward_escrow and keyward_enroll lines
	Warn      io.Writer // stderr: class=warn lines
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

func (e Enroll) pendingPath() string { return filepath.Join(e.RunDir, pendingName) }

// DiscardPending removes the pending file and its temp from runDir. main calls
// it when enroll refuses to run with swap (R-1).
func DiscardPending(runDir string) error {
	var first error
	for _, p := range []string{filepath.Join(runDir, pendingName), filepath.Join(runDir, pendingName+".tmp")} {
		if err := os.Remove(p); err != nil && !errors.Is(err, fs.ErrNotExist) && first == nil {
			first = err
		}
	}
	return first
}

// PendingPhase reports the phase of runDir's pending file for `info`: "" and
// fs.ErrNotExist when absent, state.ErrDamaged when unparseable. Only the
// phase is decoded; the bytes read (R included) are cleared before return.
func PendingPhase(runDir string) (string, error) {
	raw, err := os.ReadFile(filepath.Join(runDir, pendingName))
	if errors.Is(err, fs.ErrNotExist) {
		return "", fs.ErrNotExist
	}
	if err != nil {
		return "", err
	}
	defer clear(raw)
	var p struct {
		Phase string `json:"phase"`
	}
	if json.Unmarshal(raw, &p) != nil || (p.Phase != PhasePosted && p.Phase != PhaseEnrolled) {
		return "", state.ErrDamaged
	}
	return p.Phase, nil
}

func (e Enroll) loadPending() (*Pending, error) {
	raw, err := os.ReadFile(e.pendingPath())
	if err != nil {
		return nil, err
	}
	defer clear(raw)
	var p Pending
	if json.Unmarshal(raw, &p) != nil || (p.Phase != PhasePosted && p.Phase != PhaseEnrolled) ||
		len(p.R) != 32 || wire.SHA256Hex(p.R) != p.RSHA256 {
		clear(p.R)
		return nil, state.ErrDamaged
	}
	return &p, nil
}

func (e Enroll) savePending(p *Pending) error {
	if err := state.PrivateDir(e.RunDir); err != nil {
		return err
	}
	raw, err := json.Marshal(p)
	if err != nil {
		return err
	}
	defer clear(raw)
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
	if err := os.Rename(tmp, e.pendingPath()); err != nil {
		os.Remove(tmp)
		return err
	}
	return nil
}

func (e Enroll) warn(w *wire.Error) {
	if e.Warn != nil && w != nil {
		w.Op = wire.OpEnroll
		io.WriteString(e.Warn, w.Line()+"\n")
	}
}

// Run enrolls and binds. Every line it causes carries op=enroll.
//
// The tmpfs pending file (R) is kept once R may be escrowed: after the enroll
// POST was answered 200, after an ambiguous POST failure (network, upstream),
// and whenever it was resumed from an earlier run. It is deleted when the
// Worker's answer to these exact bytes proves nothing was committed (no_window,
// terminal: a committed enroll is answered 200 by isEnrollRetry), and, for a
// pending created in this run, on pq_refused, tls_cert or a local failure
// before the send.
func (e Enroll) Run() (err *wire.Error) {
	defer func() {
		if err != nil {
			err.Op = wire.OpEnroll
		}
	}()
	unlockFn, lerr := e.Store.Lock(e.Client.Deadline)
	if lerr != nil {
		return unlock.StateError(lerr, wire.OpEnroll)
	}
	defer unlockFn()
	var pend *Pending
	keep := false
	defer func() {
		if err != nil && !keep {
			DiscardPending(e.RunDir)
		}
		if pend != nil {
			clear(pend.R)
		}
	}()

	// D3: a completed enrollment reprints its emission and sends nothing.
	enr, serr := e.Store.LoadEnrolled()
	switch {
	case serr == nil && enr.Label == e.Label:
		fmt.Fprintln(e.Out, enr.Emission())
		DiscardPending(e.RunDir)
		return nil
	case serr == nil:
		return fail(wire.ClassUsage, "label_mismatch")
	case !errors.Is(serr, fs.ErrNotExist):
		return unlock.StateError(serr, wire.OpEnroll)
	}

	key, kerr := e.Store.HostKeyOrCreate()
	if kerr != nil {
		return unlock.StateError(kerr, wire.OpEnroll)
	}
	defer clear(key)
	pub := key.Public().(ed25519.PublicKey)

	// Step 2: the existing key must open the volume before anything is spent.
	ok, perr := e.Luks.Present(e.Device, e.Existing)
	if perr != nil {
		return fail(wire.ClassCryptsetup, luks.Reason(perr))
	}
	if !ok {
		return fail(wire.ClassCryptsetup, "existing_key")
	}

	if derr := state.PrivateDir(e.RunDir); derr != nil {
		keep = true // nothing of ours to delete behind an unsafe directory
		return unlock.StateError(derr, wire.OpEnroll)
	}
	p, lerr2 := e.loadPending()
	switch {
	case lerr2 == nil && p.Label == e.Label:
		pend, keep = p, true
	case lerr2 == nil || errors.Is(lerr2, state.ErrDamaged):
		if p != nil {
			clear(p.R)
		}
		DiscardPending(e.RunDir)
	case !errors.Is(lerr2, fs.ErrNotExist):
		keep = true
		return fail(wire.ClassState, "io")
	}
	if pend == nil {
		var werr *wire.Error
		pend, werr = e.newPending(key, pub)
		if werr != nil {
			return werr
		}
	}

	// Step 4: escrow first. A resumed phase=enrolled skips the POST.
	if pend.Phase == PhasePosted {
		rep, werr := e.Client.Do(wire.OpEnroll, "/v1/enroll", []byte(pend.Body), pend.Sig)
		if werr != nil {
			switch werr.Class {
			case wire.ClassNoWindow, wire.ClassTerminal:
				keep = false
			case wire.ClassNetwork, wire.ClassUpstream:
				keep = true
			}
			return werr
		}
		// R is escrowed from here on: no failure below may delete it. A failed
		// write leaves phase=posted, and the next run's POST of the same bytes
		// is answered 200 as a retry.
		keep = true
		if err := e.Store.Save(state.State{}); err != nil {
			return unlock.StateError(err, wire.OpEnroll)
		}
		pend.Phase, pend.KekVersion = PhaseEnrolled, rep.KekVersion
		if err := e.savePending(pend); err != nil {
			return unlock.StateError(err, wire.OpEnroll)
		}
	}
	hostFP := wire.Fingerprint(pub)
	ageRSHA := wire.SHA256Hex([]byte(pend.AgeR))
	fmt.Fprintln(e.Out, state.Enrolled{Label: e.Label, HostKeyFP: hostFP, RSHA256: pend.RSHA256, AgeRSHA256: ageRSHA, KekVersion: pend.KekVersion}.Event("keyward_escrow"))

	// Step 5: release P with the new enrollment.
	rel := unlock.Release{Store: e.Store, Client: e.Client, Label: e.Label, Key: key, BootID: e.BootID, Sign: e.Sign}
	rep, werr := rel.DoLocked()
	if werr != nil {
		return werr
	}
	defer rep.Zero()
	e.warn(rep.SaveErr)
	P, R := rep.Passphrase, pend.R

	// Steps 6-8: probe, add only what is missing, verify.
	pOpens, perr := e.Luks.Present(e.Device, P)
	if perr != nil {
		return fail(wire.ClassCryptsetup, luks.Reason(perr))
	}
	rOpens, perr := e.Luks.Present(e.Device, R)
	if perr != nil {
		return fail(wire.ClassCryptsetup, luks.Reason(perr))
	}
	if !pOpens {
		if aerr := e.Luks.AddKey(e.Device, e.Existing, P); aerr != nil {
			return fail(wire.ClassCryptsetup, luks.Reason(aerr))
		}
	}
	if !rOpens {
		if aerr := e.Luks.AddKey(e.Device, e.Existing, R); aerr != nil {
			return fail(wire.ClassCryptsetup, luks.Reason(aerr))
		}
	}
	for _, k := range [][]byte{P, R} {
		ok, perr := e.Luks.Present(e.Device, k)
		if perr != nil || !ok {
			return fail(wire.ClassCryptsetup, "verify")
		}
	}
	out := state.Enrolled{Label: e.Label, HostKeyFP: hostFP, RSHA256: pend.RSHA256, AgeRSHA256: ageRSHA, KekVersion: rep.KekVersion}
	if err := e.Store.SaveEnrolled(out); err != nil {
		return unlock.StateError(err, wire.OpEnroll)
	}
	fmt.Fprintln(e.Out, out.Emission())
	DiscardPending(e.RunDir)
	return nil
}

func (e Enroll) newPending(key ed25519.PrivateKey, pub ed25519.PublicKey) (*Pending, *wire.Error) {
	R := make([]byte, 32)
	if _, err := io.ReadFull(e.Rand, R); err != nil {
		clear(R)
		return nil, fail(wire.ClassUsage, "rand")
	}
	ok := false
	defer func() {
		if !ok {
			clear(R)
		}
	}()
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
	rSHA := wire.SHA256Hex(R)
	body, err := Body(e.Label, wire.HostPub(pub), ageR, rSHA, boot)
	if err != nil {
		return nil, fail(wire.ClassUsage, "body")
	}
	sig, err := e.Sign(key, "/v1/enroll", e.Label, 0, body)
	if err != nil {
		return nil, fail(wire.ClassUsage, "sign")
	}
	p := &Pending{Phase: PhasePosted, Label: e.Label, R: R, AgeR: ageR, RSHA256: rSHA, Body: string(body), Sig: sig}
	if err := e.savePending(p); err != nil {
		return nil, unlock.StateError(err, wire.OpEnroll)
	}
	ok = true
	return p, nil
}
