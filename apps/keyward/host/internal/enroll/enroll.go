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
// a Go string), so it lives only under RunDir. The fields are written in this
// order, and everything `info` reads comes before r_b64: phase, label,
// recipient_sha256 (the sha256 of the recipient age_r was encrypted to, as
// info's recipient_sha256) and host_key_fp (the fingerprint of the host key
// the body is signed with). readPending says which files are damaged; Run's
// doc lists when the file is deleted.
type Pending struct {
	Phase           string `json:"phase"`
	Label           string `json:"label"`
	RecipientSHA256 string `json:"recipient_sha256"`
	HostKeyFP       string `json:"host_key_fp"`
	R               []byte `json:"r_b64"`
	AgeR            string `json:"age_r"`
	RSHA256         string `json:"r_sha256"`
	Body            string `json:"body"`
	Sig             string `json:"sig"`
	KekVersion      int    `json:"kek_version,omitempty"`
}

var errMarshalPending = errors.New("enroll: Pending is written only by encodePending")

// MarshalJSON always fails: json.Marshal would leave base64(R) in
// encoding/json's pooled buffer (X2). The file is written by encodePending.
func (Pending) MarshalJSON() ([]byte, error) { return nil, errMarshalPending }

// Enroll holds what one enrollment needs.
type Enroll struct {
	Store  state.Store
	Client *wire.Client
	Luks   luks.Runner
	// Recipient is the recipient age_r is encrypted to. The pending file
	// records the sha256 of its string (recipientSHA256), the same value
	// info prints as recipient_sha256.
	Recipient *age.HybridRecipient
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

// recipientSHA256 is the hex sha256 of r's string: main's info hashes the
// same string for recipient_sha256.
func recipientSHA256(r *age.HybridRecipient) string { return wire.SHA256Hex([]byte(r.String())) }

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
	b, ok := parseBody(body)
	if !ok {
		return ""
	}
	return b.HostPub
}

// pendingBody is the part of a pending body Run compares with the pending's fields.
type pendingBody struct {
	HostPub string `json:"host_pub"`
	AgeR    string `json:"age_r"`
}

// parseBody parses a pending body; ok is false when it does not parse.
func parseBody(body string) (b pendingBody, ok bool) {
	return b, json.Unmarshal([]byte(body), &b) == nil
}

// ageRDiffers reports whether p's body parses and carries another age_r than
// p's own: the string hashed into age_r_sha256 would then not be the one the
// body escrowed. A body that does not parse is not compared.
func ageRDiffers(p *Pending) bool {
	b, ok := parseBody(p.Body)
	return ok && b.AgeR != p.AgeR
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
// refuses because swap is listed or /proc/swaps is unreadable. It takes the
// state lock (a running enroll holds it), waiting at most wait; waiting, when
// not nil, is called once if the lock is busy at the first try (main passes
// nil: the refusal prints no lock_wait). It returns the class=warn reason to
// print: pending_discarded, pending_kept, or "" for none.
//
// hardened says main hardened the process. Only then is R read: the file is
// parsed with readPending, so a phase=enrolled file with an intact R is kept
// (Rule E) and a phase=posted or damaged one is deleted. When harden failed
// (u1), the phase comes from PendingHead, which never reads R: posted, or a
// file that does not start with a known phase, is deleted; enrolled is kept.
// A file it cannot reach (lock busy, run dir refused) is kept (pending_kept);
// a file it cannot read is kept with no line.
func RefuseSwapPending(store state.Store, runDir string, wait time.Duration, hardened bool, waiting func()) string {
	present := func() bool {
		_, err := os.Lstat(filepath.Join(runDir, pendingName))
		return err == nil
	}
	unlockFn, err := store.Lock(time.Now().Add(wait), waiting)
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
	var phase string
	var perr error
	if hardened {
		var p *Pending
		p, perr = readPending(runDir)
		if p != nil {
			phase = p.Phase
			clear(p.R)
		}
	} else {
		var h Head
		h, perr = PendingHead(runDir)
		phase = h.Phase
	}
	switch {
	case perr == nil && phase == PhaseEnrolled:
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

// Head is what `info` reports of the pending file: its phase, and the label
// and recipient_sha256 written before r_b64 ("" when absent or unparseable).
type Head struct {
	Phase           string `json:"-"`
	Label           string `json:"label"`
	RecipientSHA256 string `json:"recipient_sha256"`
}

// maxPendingHead bounds how many bytes PendingHead reads.
const maxPendingHead = 512

// rKey is the JSON that opens R in the pending file.
const rKey = `,"r_b64":"`

// PendingHead reads runDir's pending file up to the opening quote of r_b64,
// one byte at a time, and never past it: R is never read. Absent →
// fs.ErrNotExist; a file that does not start with {"phase":"posted", or
// {"phase":"enrolled", (an empty file included) → state.ErrDamaged. The label
// and recipient_sha256 are parsed from the bytes before r_b64; when r_b64 is
// not within maxPendingHead bytes, or the bytes do not parse, they are "".
func PendingHead(runDir string) (Head, error) {
	f, err := os.Open(filepath.Join(runDir, pendingName))
	if errors.Is(err, fs.ErrNotExist) {
		return Head{}, fs.ErrNotExist
	}
	if err != nil {
		return Head{}, err
	}
	defer f.Close()
	head := make([]byte, 0, maxPendingHead)
	one := make([]byte, 1)
	for len(head) < maxPendingHead && !bytes.HasSuffix(head, []byte(rKey)) {
		n, err := f.Read(one)
		if n == 1 {
			head = append(head, one[0])
			continue
		}
		if errors.Is(err, io.EOF) {
			break
		}
		if err != nil {
			return Head{}, err
		}
	}
	var h Head
	for _, ph := range []string{PhasePosted, PhaseEnrolled} {
		if bytes.HasPrefix(head, []byte(`{"phase":"`+ph+`",`)) {
			h.Phase = ph
		}
	}
	if h.Phase == "" {
		return Head{}, state.ErrDamaged
	}
	if fields, ok := bytes.CutSuffix(head, []byte(rKey)); ok {
		var parsed Head
		if json.Unmarshal(append(fields, '}'), &parsed) == nil {
			h.Label, h.RecipientSHA256 = parsed.Label, parsed.RecipientSHA256
		}
	}
	return h, nil
}

func (e Enroll) loadPending() (*Pending, error) { return readPending(e.RunDir) }

// isHex reports whether s is n lowercase hex digits.
func isHex(s string, n int) bool {
	if len(s) != n {
		return false
	}
	for i := 0; i < len(s); i++ {
		if c := s[i]; (c < '0' || c > '9') && (c < 'a' || c > 'f') {
			return false
		}
	}
	return true
}

// rIntact reports whether p has a known phase and a usable R: 32 bytes whose
// sha256 is r_sha256.
func rIntact(p *Pending) bool {
	return (p.Phase == PhasePosted || p.Phase == PhaseEnrolled) && len(p.R) == 32 && wire.SHA256Hex(p.R) == p.RSHA256
}

// wellFormed reports whether p's other fields have their shape: a label,
// recipient_sha256 as 64 lowercase hex, host_key_fp as wire.Fingerprint's 16,
// and an age_r and sig.
func wellFormed(p *Pending) bool {
	return p.Label != "" && isHex(p.RecipientSHA256, 64) && isHex(p.HostKeyFP, 16) && p.AgeR != "" && p.Sig != ""
}

// readPending is the one parse of runDir's pending file (Run and the swap
// refusal): absent → fs.ErrNotExist; other read errors as they are. It is
// state.ErrDamaged only when R is unusable (a JSON error, an unknown phase, an
// R that is not 32 bytes or does not match r_sha256) or, at phase=posted, when
// any other field is malformed (wellFormed). Rule E (R-9): a phase=enrolled
// file with an intact R is returned whatever its other fields hold; Run
// refuses a bad label, recipient_sha256 or host_key_fp and keeps the file. The
// body is not checked here: Run decides by phase what an unparseable body means.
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
	if json.Unmarshal(raw, &p) != nil || !rIntact(&p) || (p.Phase == PhasePosted && !wellFormed(&p)) {
		clear(p.R)
		return nil, state.ErrDamaged
	}
	return &p, nil
}

// maxPendingPart bounds each part of the pending file (R, and the JSON before
// and after it) before their sizes are added: the sum cannot overflow.
const maxPendingPart = 1 << 20

var (
	errPendingSize    = errors.New("enroll: pending file part too large")
	errPendingInvalid = errors.New("enroll: pending file would not read back")
)

// encodePending returns the bytes json.Marshal would give for Pending's
// fields (a test pins this against a mirror struct), in one buffer sized
// before anything is written: base64(R) is written straight into it and
// nowhere else, and the caller clears it. json.Marshal would leave a copy in
// encoding/json's pooled buffer. Only the non-secret strings go through
// json.Marshal. It refuses a pending readPending would reject in either phase
// (errPendingInvalid), so Run never writes a file its own reader calls damaged.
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
	head, err := []byte("{"), error(nil)
	for _, f := range [][2]string{{"phase", p.Phase}, {"label", p.Label}, {"recipient_sha256", p.RecipientSHA256}, {"host_key_fp", p.HostKeyFP}} {
		if err == nil {
			if f[0] != "phase" {
				head = append(head, ',')
			}
			head, err = str(head, f[0], f[1])
		}
	}
	head = append(head, rKey...)
	tail := []byte(`",`)
	for _, f := range [][2]string{{"age_r", p.AgeR}, {"r_sha256", p.RSHA256}, {"body", p.Body}, {"sig", p.Sig}} {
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
	if !rIntact(p) || !wellFormed(p) {
		return nil, errPendingInvalid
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
// alone (body, age_r_too_large, signature, counter), or whose body or
// host_key_fp names another host key (warn pending_discarded); and for a file
// this run created whose POST failed at the handshake (pq_refused, tls_cert)
// before any attempt wrote a request byte. Every delete goes through discard:
// a file still there afterwards prints pending_kept.
//
// Rule E (R-9): a phase=enrolled file with an intact R is never deleted. A
// pending whose label is not this run's (pending_label), a phase=enrolled one
// whose host_key_fp is not this host key's (pending_host_key, whatever the
// body holds), or one whose recipient_sha256 is not the sha256 of e.Recipient
// (pending_recipient) is refused and kept, as is a phase=enrolled one whose
// age_r is empty or differs from the age_r of a body that parses
// (pending_age_r, #13942); at phase=posted that age_r mismatch is discarded
// (warn pending_discarded). At phase=enrolled the body is never resent, so a
// body that does not parse there is not damage: the run goes on with the
// pending's R.
func (e Enroll) Run() (err *wire.Error) {
	defer func() {
		if err != nil {
			err.Op = wire.OpEnroll
		}
	}()
	if e.Recipient == nil {
		return fail(wire.ClassRecipient, "absent")
	}
	unlockFn, lerr := e.Store.Lock(e.Client.Deadline, func() {
		e.warn(&wire.Error{Class: wire.ClassWarn, Reason: "lock_wait"})
	})
	if lerr != nil {
		return state.WireError(lerr, wire.OpEnroll)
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
		return state.WireError(serr, wire.OpEnroll)
	}
	// An empty stdin (no existing key) is accepted only by the D3 reprint above;
	// past it, refuse before a host key, a pending R or a request exists.
	if len(e.Existing) == 0 {
		return fail(wire.ClassUsage, "stdin")
	}

	key, kerr := e.Store.HostKeyOrCreate()
	if kerr != nil {
		return state.WireError(kerr, wire.OpEnroll)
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
		return state.WireError(derr, wire.OpEnroll)
	}
	hostFP := wire.Fingerprint(pub)
	p, lerr2 := e.loadPending()
	switch {
	case lerr2 == nil && p.Label != e.Label:
		clear(p.R)
		return fail(wire.ClassUsage, "pending_label")
	case lerr2 == nil && p.Phase == PhasePosted && bodyHostPub(p.Body) == "":
		clear(p.R) // the body to resend does not parse: damaged
		e.discard(true)
	case lerr2 == nil && p.Phase == PhasePosted && (bodyHostPub(p.Body) != wire.HostPub(pub) || p.HostKeyFP != hostFP):
		clear(p.R) // phase=posted for a key this host no longer holds: no keyslot yet
		e.discard(true)
	case lerr2 == nil && p.Phase == PhasePosted && ageRDiffers(p):
		clear(p.R) // phase=posted, age_r is not the one its body escrows: no keyslot yet
		e.discard(true)
	case lerr2 == nil && p.HostKeyFP != hostFP:
		clear(p.R) // phase=enrolled for another host key, body parsed or not: R may be in a keyslot
		return fail(wire.ClassState, "pending_host_key")
	case lerr2 == nil && p.RecipientSHA256 != recipientSHA256(e.Recipient):
		clear(p.R) // age_r was encrypted to another recipient than this binary's
		return fail(wire.ClassUsage, "pending_recipient")
	case lerr2 == nil && (p.AgeR == "" || ageRDiffers(p)):
		// #13942: phase=enrolled (posted with an empty age_r is damaged in
		// readPending). enrolled.json would record age_r_sha256 for a string
		// keyward never escrowed, and R may be in a keyslot: refuse and keep.
		clear(p.R)
		return fail(wire.ClassState, "pending_age_r")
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
			return state.WireError(err, wire.OpEnroll)
		}
		pend.Phase = PhaseEnrolled
		if err := e.savePending(pend); err != nil {
			return state.WireError(err, wire.OpEnroll)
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
		return state.WireError(err, wire.OpEnroll)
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
	p := &Pending{Phase: PhasePosted, Label: e.Label, RecipientSHA256: recipientSHA256(e.Recipient), HostKeyFP: wire.Fingerprint(pub),
		R: R, AgeR: ageR, RSHA256: rSHA, Body: string(body), Sig: sig}
	if err := e.savePending(p); err != nil {
		return nil, state.WireError(err, wire.OpEnroll)
	}
	ok = true
	return p, nil
}
