// Package enroll is phase-1 enrollment and the add-only bind (Guard 4):
// R is escrowed with keyward (age_r) before it enters a keyslot, no luksAddKey
// runs after a presence probe other than rc 0 or 2, and no keyslot is ever removed.
package enroll

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"time"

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
// standard base64, decoded through encoding/json's []byte form, so R is never
// a Go string), so it lives only under RunDir. Phase is its first field, so
// `info` reads a fixed-size prefix and never R. RecipientSHA256 is the sha256
// of the recipient age_r was encrypted to (info's recipient_sha256); a file
// without it is damaged. Run's doc lists when the file is deleted.
type Pending struct {
	Phase           string `json:"phase"`
	Label           string `json:"label"`
	R               []byte `json:"r_b64"`
	AgeR            string `json:"age_r"`
	RecipientSHA256 string `json:"recipient_sha256"`
	RSHA256         string `json:"r_sha256"`
	Body            string `json:"body"`
	Sig             string `json:"sig"`
	KekVersion      int    `json:"kek_version,omitempty"`
}

// Enroll holds what one enrollment needs.
type Enroll struct {
	Store     state.Store
	Client    *wire.Client
	Luks      luks.Runner
	Recipient age.Recipient
	// RecipientSHA256 is the hex sha256 of Recipient's string (main passes
	// info's recipient_sha256). A resumed pending must carry the same value.
	RecipientSHA256 string
	Label           string
	Device          string
	Existing        []byte
	RunDir          string
	BootID          func() (string, error)
	Rand            io.Reader
	Out             io.Writer // stdout: the keyward_escrow and keyward_enroll lines
	Warn            io.Writer // stderr: class=warn lines
	Sign            unlock.SignFunc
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

// bytesRefusal are keyward refusals decided by the request bytes alone: the
// same bytes are refused forever. Only a phase=posted pending is ever resent,
// and its R never reached a keyslot (the bind runs after phase=enrolled is
// saved), so the pending carrying them is safe to delete (R-10).
var bytesRefusal = map[string]bool{"body": true, "age_r_too_large": true, "signature": true, "counter": true}

// bodyHostPub returns the host_pub a pending body was signed for ("" if unparseable).
func bodyHostPub(body string) string {
	var b struct {
		HostPub string `json:"host_pub"`
	}
	if json.Unmarshal([]byte(body), &b) != nil {
		return ""
	}
	return b.HostPub
}

// discard is every delete of the pending file in Run. It prints pending_kept
// whenever the file is still there afterwards; otherwise pending_discarded when
// report is set, and nothing when it is not.
func (e Enroll) discard(report bool) {
	switch {
	case discardPending(e.RunDir):
		e.warn(&wire.Error{Class: wire.ClassWarn, Reason: "pending_kept"})
	case report:
		e.warn(&wire.Error{Class: wire.ClassWarn, Reason: "pending_discarded"})
	}
}

// discardPending removes runDir's pending file and its temp, and reports
// whether the pending file is still there (kept). It deletes nothing unless
// state.PrivateDir accepts runDir, so it never deletes through a symlinked or
// writable run dir. kept is decided by an Lstat of the pending file itself: a
// temp that could not be removed does not count.
func discardPending(runDir string) (kept bool) {
	path := filepath.Join(runDir, pendingName)
	if state.PrivateDir(runDir) == nil {
		os.Remove(path)
		os.Remove(path + ".tmp")
	}
	_, err := os.Lstat(path)
	return !errors.Is(err, fs.ErrNotExist)
}

// RefuseSwapPending is R-1 as amended by R-9. main calls it when enroll
// refuses because swap is listed or /proc/swaps is unreadable, after the
// process is hardened (the parse below reads R). It takes the state lock (a
// running enroll holds it), waiting at most wait, and reads the pending file
// with Run's own parse. A phase=posted file (its R never reached a keyslot) or
// a damaged one is deleted; a phase=enrolled one may already be in a keyslot
// and is kept, so the next run converges on it. It returns the class=warn
// reason to print: pending_discarded, pending_kept, or "" for none. A file it
// cannot reach (lock busy, run dir refused) is kept (pending_kept); a file it
// cannot read is kept with no line.
func RefuseSwapPending(store state.Store, runDir string, wait time.Duration) string {
	present := func() bool {
		_, err := os.Lstat(filepath.Join(runDir, pendingName))
		return err == nil
	}
	unlockFn, err := store.Lock(time.Now().Add(wait), nil)
	if err != nil {
		if present() {
			return "pending_kept"
		}
		return ""
	}
	defer unlockFn()
	if state.PrivateDir(runDir) != nil {
		if present() {
			return "pending_kept"
		}
		return ""
	}
	p, perr := readPending(runDir)
	if p != nil {
		clear(p.R)
	}
	switch {
	case perr == nil && p.Phase == PhaseEnrolled:
		return "pending_kept"
	case perr == nil || errors.Is(perr, state.ErrDamaged):
		if discardPending(runDir) {
			return "pending_kept"
		}
		return "pending_discarded"
	case errors.Is(perr, fs.ErrNotExist):
		discardPending(runDir) // a temp left by a crash before the first rename: R never sent
	}
	return ""
}

// PendingPhase reports the phase of runDir's pending file for `info`: "" and
// fs.ErrNotExist when absent, state.ErrDamaged when it does not start with a
// known phase (an empty file included). It reads only the first bytes, which
// hold `{"phase":"..."` (encodePending writes Pending's fields in order), never R.
func PendingPhase(runDir string) (string, error) {
	f, err := os.Open(filepath.Join(runDir, pendingName))
	if errors.Is(err, fs.ErrNotExist) {
		return "", fs.ErrNotExist
	}
	if err != nil {
		return "", err
	}
	defer f.Close()
	head := make([]byte, len(`{"phase":"enrolled",`))
	n, err := io.ReadFull(f, head)
	if err != nil && !errors.Is(err, io.ErrUnexpectedEOF) && !errors.Is(err, io.EOF) {
		return "", err
	}
	for _, ph := range []string{PhasePosted, PhaseEnrolled} {
		if strings.HasPrefix(string(head[:n]), `{"phase":"`+ph+`",`) {
			return ph, nil
		}
	}
	return "", state.ErrDamaged
}

func (e Enroll) loadPending() (*Pending, error) { return readPending(e.RunDir) }

// readPending is the one parse of runDir's pending file (Run and the swap
// refusal): absent → fs.ErrNotExist; a JSON error, an unknown phase, an R that
// is not 32 bytes or does not match r_sha256, or a missing recipient_sha256 →
// state.ErrDamaged; other read errors as they are. The body is not checked
// here: Run decides by phase what an unparseable body means.
func readPending(runDir string) (*Pending, error) {
	raw, err := os.ReadFile(filepath.Join(runDir, pendingName))
	if errors.Is(err, fs.ErrNotExist) {
		return nil, fs.ErrNotExist
	}
	if err != nil {
		return nil, err
	}
	defer clear(raw)
	var p Pending
	if json.Unmarshal(raw, &p) != nil || (p.Phase != PhasePosted && p.Phase != PhaseEnrolled) ||
		len(p.R) != 32 || wire.SHA256Hex(p.R) != p.RSHA256 || len(p.RecipientSHA256) != 64 {
		clear(p.R)
		return nil, state.ErrDamaged
	}
	return &p, nil
}

// encodePending returns the bytes json.Marshal(p) would (a test pins this), in
// one buffer sized before anything is written: base64(R) is written straight
// into it and nowhere else, and the caller clears it. json.Marshal would leave
// a copy in encoding/json's pooled buffer. Only the non-secret strings go
// through json.Marshal.
// maxPendingPart bounds each part of the pending file (R, and the JSON before
// and after it) before their sizes are added: the sum cannot overflow.
const maxPendingPart = 1 << 20

var errPendingSize = errors.New("enroll: pending file part too large")

func encodePending(p *Pending) ([]byte, error) {
	if p.R == nil {
		return nil, errors.New("pending without R")
	}
	str := func(dst []byte, key, val string) ([]byte, error) {
		v, err := json.Marshal(val)
		if err != nil {
			return nil, err
		}
		return append(append(dst, `"`+key+`":`...), v...), nil
	}
	head, err := str([]byte("{"), "phase", p.Phase)
	if err == nil {
		head, err = str(append(head, ','), "label", p.Label)
	}
	head = append(head, `,"r_b64":"`...)
	tail := []byte(`",`)
	for _, f := range [][2]string{{"age_r", p.AgeR}, {"recipient_sha256", p.RecipientSHA256}, {"r_sha256", p.RSHA256}, {"body", p.Body}, {"sig", p.Sig}} {
		if err == nil {
			if f[0] != "age_r" {
				tail = append(tail, ',')
			}
			tail, err = str(tail, f[0], f[1])
		}
	}
	if err != nil {
		return nil, err
	}
	if p.KekVersion != 0 {
		tail = append(tail, `,"kek_version":`+strconv.Itoa(p.KekVersion)...)
	}
	tail = append(tail, '}')
	if len(p.R) > maxPendingPart || len(head) > maxPendingPart || len(tail) > maxPendingPart {
		return nil, errPendingSize
	}
	n := base64.StdEncoding.EncodedLen(len(p.R))
	buf := make([]byte, len(head)+n+len(tail))
	copy(buf, head)
	base64.StdEncoding.Encode(buf[len(head):], p.R)
	copy(buf[len(head)+n:], tail)
	return buf, nil
}

func (e Enroll) savePending(p *Pending) error {
	if err := state.PrivateDir(e.RunDir); err != nil {
		return err
	}
	raw, err := encodePending(p)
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

// Run enrolls and binds. Every line it causes carries op=enroll. A state lock
// busy at the first try prints class=warn reason=lock_wait once.
//
// The tmpfs pending file (R) is kept by default: a rerun resends the same bytes
// and converges (keyward answers a retry 200, or a new window accepts the same
// R). Besides success, it is deleted only (R-10) when enrolled.json already
// exists for this label (D3); when it is damaged (readPending), or is
// phase=posted with a body that does not parse (warn pending_discarded); for a
// phase=posted file whose POST keyward refused for a reason fixed by the bytes
// alone (body, age_r_too_large, signature, counter), or whose body names
// another host key (warn pending_discarded); and for a file this run created
// whose POST failed at the handshake (pq_refused, tls_cert) with no attempt
// that completed the handshake. Every delete goes through discard: a file
// still there afterwards prints pending_kept. A pending for another label, a
// phase=enrolled one for another host key, or one whose recipient_sha256 is not
// this binary's recipient (pending_recipient) is refused and kept. At
// phase=enrolled the body is never resent, so a body that does not parse there
// is not damage: the run goes on with the pending's R.
func (e Enroll) Run() (err *wire.Error) {
	defer func() {
		if err != nil {
			err.Op = wire.OpEnroll
		}
	}()
	unlockFn, lerr := e.Store.Lock(e.Client.Deadline, func() {
		e.warn(&wire.Error{Class: wire.ClassWarn, Reason: "lock_wait"})
	})
	if lerr != nil {
		return unlock.StateError(lerr, wire.OpEnroll)
	}
	defer unlockFn()
	var pend *Pending
	defer func() {
		if pend != nil {
			clear(pend.R)
		}
	}()

	// D3: a completed enrollment reprints its emission and sends nothing.
	enr, serr := e.Store.LoadEnrolled()
	switch {
	case serr == nil && enr.Label == e.Label:
		fmt.Fprintln(e.Out, enr.Emission())
		e.discard(false)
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
		return unlock.StateError(derr, wire.OpEnroll)
	}
	p, lerr2 := e.loadPending()
	var bodyPub string
	if lerr2 == nil {
		bodyPub = bodyHostPub(p.Body)
	}
	switch {
	case lerr2 == nil && p.Label != e.Label:
		clear(p.R)
		return fail(wire.ClassUsage, "pending_label")
	case lerr2 == nil && p.Phase == PhasePosted && bodyPub == "":
		clear(p.R) // the body to resend does not parse: damaged
		e.discard(true)
	case lerr2 == nil && p.Phase == PhasePosted && bodyPub != wire.HostPub(pub):
		clear(p.R) // phase=posted for a key this host no longer holds: no keyslot yet
		e.discard(true)
	case lerr2 == nil && bodyPub != "" && bodyPub != wire.HostPub(pub):
		clear(p.R) // phase=enrolled for another host key: R may be in a keyslot
		return fail(wire.ClassState, "pending_host_key")
	case lerr2 == nil && p.RecipientSHA256 != e.RecipientSHA256:
		clear(p.R) // age_r was encrypted to another recipient than this binary's
		return fail(wire.ClassUsage, "pending_recipient")
	case lerr2 == nil:
		pend = p
	case errors.Is(lerr2, state.ErrDamaged):
		e.discard(true)
	case !errors.Is(lerr2, fs.ErrNotExist):
		return fail(wire.ClassState, "io")
	}
	fresh := pend == nil
	if fresh {
		var werr *wire.Error
		pend, werr = e.newPending(key, pub)
		if werr != nil {
			return werr
		}
	}

	hostFP := wire.Fingerprint(pub)
	ageRSHA := wire.SHA256Hex([]byte(pend.AgeR))
	// Step 4: escrow first. A resumed phase=enrolled skips the POST.
	posted := pend.Phase == PhasePosted
	if posted {
		rep, werr := e.Client.Do(wire.OpEnroll, "/v1/enroll", []byte(pend.Body), pend.Sig)
		if werr != nil {
			switch {
			case werr.Class == wire.ClassTerminal && werr.Status != 200 && bytesRefusal[werr.Reason]:
				e.discard(true)
			case fresh && !werr.Sent && (werr.Class == wire.ClassPQRefused || werr.Class == wire.ClassTLSCert):
				e.discard(false) // created this run, never sent: nothing to report unless it stays
			}
			return werr
		}
		pend.KekVersion = rep.KekVersion
	}
	// R is escrowed from here on: the hashes leave the host before anything local
	// can fail. A failed write below leaves phase=posted; the next run resends the
	// same bytes, which keyward answers 200 as a retry within its 1,800 s bound
	// from the same pinned address (past it: README, "Reboot or deadline").
	fmt.Fprintln(e.Out, state.Enrolled{Label: e.Label, HostKeyFP: hostFP, RSHA256: pend.RSHA256, AgeRSHA256: ageRSHA, KekVersion: pend.KekVersion}.Event("keyward_escrow"))
	if posted {
		if err := e.Store.Save(state.State{}); err != nil {
			return unlock.StateError(err, wire.OpEnroll)
		}
		pend.Phase = PhaseEnrolled
		if err := e.savePending(pend); err != nil {
			return unlock.StateError(err, wire.OpEnroll)
		}
	}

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
		if perr != nil {
			return fail(wire.ClassCryptsetup, luks.Reason(perr))
		}
		if !ok {
			return fail(wire.ClassCryptsetup, "verify")
		}
	}
	out := state.Enrolled{Label: e.Label, HostKeyFP: hostFP, RSHA256: pend.RSHA256, AgeRSHA256: ageRSHA, KekVersion: rep.KekVersion}
	if err := e.Store.SaveEnrolled(out); err != nil {
		return unlock.StateError(err, wire.OpEnroll)
	}
	fmt.Fprintln(e.Out, out.Emission())
	e.discard(false)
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
	p := &Pending{Phase: PhasePosted, Label: e.Label, R: R, AgeR: ageR, RecipientSHA256: e.RecipientSHA256, RSHA256: rSHA, Body: string(body), Sig: sig}
	if err := e.savePending(p); err != nil {
		return nil, unlock.StateError(err, wire.OpEnroll)
	}
	ok = true
	return p, nil
}
