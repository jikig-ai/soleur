package enroll

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"filippo.io/age"
	"filippo.io/age/armor"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/testkw"
	"soleur/keyward-host/internal/wire"
)

var existing = []byte("6578697374696e672d646f70706c65722d6b65792d3634686578636861727321")

type env struct {
	t      *testing.T
	e      Enroll
	id     *age.HybridIdentity
	worker *testkw.Worker
	stub   *testkw.Stub
	out    *bytes.Buffer
	warn   *bytes.Buffer
	seq    string
	signs  atomic.Int32
}

func setup(t *testing.T) *env {
	t.Helper()
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	v := &env{t: t, id: id, worker: testkw.NewWorker(), stub: testkw.NewStub(t, existing), out: &bytes.Buffer{}, warn: &bytes.Buffer{}}
	v.worker.Window = true
	v.seq = filepath.Join(t.TempDir(), "seq.log")
	v.worker.SeqLog = v.seq
	t.Setenv("KW_SEQ_LOG", v.seq)
	p := testkw.DefaultPKI(t)
	s := testkw.StartHTTP(t, p, []tls.CurveID{tls.X25519MLKEM768}, v.worker.ServeHTTP)
	t.Cleanup(wire.SetTestTarget(s.Addr, p.Pool, 2*time.Second))
	root := t.TempDir()
	v.e = Enroll{
		Store:     state.Store{Dir: filepath.Join(root, "var-lib-keyward")},
		Client:    v.client(1500 * time.Second),
		Luks:      luks.New(v.stub.Path),
		Recipient: id.Recipient(),
		Label:     "prd",
		Device:    testkw.StubDevice,
		Existing:  existing,
		RunDir:    filepath.Join(root, "run-keyward"),
		BootID:    func() (string, error) { return "boot-1", nil },
		Rand:      rand.Reader,
		Out:       v.out,
		Warn:      v.warn,
		Sign: func(k ed25519.PrivateKey, p, l string, c uint64, b []byte) (string, error) {
			v.signs.Add(1)
			return wire.Sign(k, p, l, c, b)
		},
	}
	return v
}

func (v *env) client(d time.Duration) *wire.Client {
	fc := &testkw.FakeClock{T: time.Now()}
	return &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: fc.T.Add(d), Warn: io.Discard}
}

type emission struct {
	Event      string `json:"event"`
	Label      string `json:"label"`
	HostKeyFP  string `json:"host_key_fp"`
	RSHA256    string `json:"r_sha256"`
	AgeRSHA256 string `json:"age_r_sha256"`
	KekVersion int    `json:"kek_version"`
}

func parseEmission(t *testing.T, line string) emission {
	t.Helper()
	var em emission
	dec := json.NewDecoder(strings.NewReader(line))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&em); err != nil {
		t.Fatalf("emission %q: %v", line, err)
	}
	return em
}

// emission checks stdout is exactly the escrow line then the enroll line (U10),
// with the same fields, and returns the enroll line.
func (v *env) emission() emission {
	v.t.Helper()
	lines := strings.Split(strings.TrimSpace(v.out.String()), "\n")
	if len(lines) != 2 {
		v.t.Fatalf("stdout has %d lines, want escrow then enroll: %q", len(lines), v.out.String())
	}
	esc, enr := parseEmission(v.t, lines[0]), parseEmission(v.t, lines[1])
	if esc.Event != "keyward_escrow" || enr.Event != "keyward_enroll" {
		v.t.Fatalf("events %q, %q", esc.Event, enr.Event)
	}
	esc.Event = enr.Event
	if esc != enr {
		v.t.Fatalf("escrow %+v differs from enroll %+v", esc, enr)
	}
	return enr
}

func (v *env) decryptR() []byte {
	v.t.Helper()
	r, err := age.Decrypt(armor.NewReader(strings.NewReader(v.worker.AgeR)), v.id)
	if err != nil {
		v.t.Fatalf("age_r does not decrypt with the test identity: %v", err)
	}
	R, _ := io.ReadAll(r)
	return R
}

func (v *env) seqLines() []string {
	raw, _ := os.ReadFile(v.seq)
	return strings.Split(strings.TrimSpace(string(raw)), "\n")
}

func (v *env) pendingExists() bool {
	_, err := os.Stat(filepath.Join(v.e.RunDir, pendingName))
	return err == nil
}

func indexOf(lines []string, want string) int {
	for i, l := range lines {
		if l == want {
			return i
		}
	}
	return -1
}

func addLines(calls []string) []string {
	var out []string
	for _, c := range calls {
		if strings.HasPrefix(c, "add ") {
			out = append(out, c)
		}
	}
	return out
}

func enrollBodies(w *testkw.Worker) []string {
	var out []string
	for _, s := range w.Requests() {
		if s.Path == "/v1/enroll" {
			out = append(out, s.Body)
		}
	}
	return out
}

// pendingMirror has Pending's fields, types and json tags, and no MarshalJSON:
// json.Marshal of it is the encoding encodePending must reproduce. The
// conversion pendingMirror(p) compiles only while the field lists match.
type pendingMirror struct {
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

func marshalPending(p Pending) []byte {
	raw, err := json.Marshal(pendingMirror(p))
	if err != nil {
		panic(err)
	}
	return raw
}

// writeRaw writes p as the pending file without encodePending's checks.
func writeRaw(t *testing.T, runDir string, p Pending) []byte {
	t.Helper()
	raw := marshalPending(p)
	os.MkdirAll(runDir, 0o700)
	if err := os.WriteFile(filepath.Join(runDir, pendingName), raw, 0o600); err != nil {
		t.Fatal(err)
	}
	return raw
}

// validPending is a well-formed pending with a synthetic R.
func validPending(phase, body string) Pending {
	R := bytes.Repeat([]byte{0x5A}, 32)
	return Pending{Phase: phase, Label: "prd", RecipientSHA256: strings.Repeat("c", 64), HostKeyFP: "0123456789abcdef",
		R: R, AgeR: "a", RSHA256: wire.SHA256Hex(R), Body: body, Sig: "s"}
}

// recipientHash is info's recipient_sha256 for r: sha256 of its string.
func recipientHash(r *age.HybridRecipient) string { return wire.SHA256Hex([]byte(r.String())) }

// Guard 2 M3: the production body builder reproduces the fixture's enroll body.
func TestBodyMatchesFixture(t *testing.T) {
	_, file, _, _ := runtime.Caller(0)
	raw, err := os.ReadFile(filepath.Join(filepath.Dir(file), "..", "..", "..", "worker", "test", "fixtures", "canonical.json"))
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Canonical []struct {
			Path, Body string
			Counter    string `json:"counter_or_nonce"`
		} `json:"canonical"`
	}
	json.Unmarshal(raw, &f)
	n := 0
	for _, c := range f.Canonical {
		if c.Path != "/v1/enroll" {
			continue
		}
		n++
		var b struct {
			Label   string `json:"label"`
			HostPub string `json:"host_pub"`
			AgeR    string `json:"age_r"`
			RSHA256 string `json:"r_sha256"`
			BootID  string `json:"boot_id"`
		}
		json.Unmarshal([]byte(c.Body), &b)
		got, err := Body(b.Label, b.HostPub, b.AgeR, b.RSHA256, b.BootID)
		if err != nil || string(got) != c.Body {
			t.Fatalf("builder body\n%s\nfixture body\n%s", got, c.Body)
		}
	}
	if n != 1 {
		t.Fatalf("%d enroll fixture cases", n)
	}
}

// Test Scenario 9 + AC5 + AC8 + Guard 4 M1/H1.
func TestFreshEnrollEscrowsThenAddsPAndR(t *testing.T) {
	v := setup(t)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	em := v.emission()
	R := v.decryptR()
	P := []byte(v.worker.Passphrase)
	k, _ := v.e.Store.HostKey()
	if em.Label != "prd" || em.KekVersion != 1 ||
		em.RSHA256 != wire.SHA256Hex(R) || em.AgeRSHA256 != wire.SHA256Hex([]byte(v.worker.AgeR)) ||
		em.HostKeyFP != wire.Fingerprint(k.Public().(ed25519.PublicKey)) {
		t.Fatalf("emission %+v", em)
	}
	if !v.stub.Has(P) || !v.stub.Has(R) || !v.stub.Has(existing) {
		t.Fatal("volume does not hold existing, P and R")
	}
	adds := addLines(v.stub.Calls())
	if len(adds) != 2 || adds[0] != "add "+hex.EncodeToString(P) || adds[1] != "add "+hex.EncodeToString(R) {
		t.Fatalf("adds %v", adds)
	}
	seq := v.seqLines()
	if e, a := indexOf(seq, "POST /v1/enroll 200"), indexOf(seq, "cryptsetup add "+hex.EncodeToString(R)); e < 0 || a < 0 || e > a {
		t.Fatalf("R added before the escrow was answered: %v", seq)
	}
	if len(v.stub.Refused()) != 0 {
		t.Fatalf("unmodelled cryptsetup argv %v", v.stub.Refused())
	}
	if v.pendingExists() {
		t.Fatal("tmpfs pending file left after success")
	}
	if _, err := v.e.Store.LoadEnrolled(); err != nil {
		t.Fatal("enrolled.json not written")
	}
	if v.warn.Len() != 0 {
		t.Fatalf("warn %q", v.warn.String())
	}
	v.secretScan(P, R)
}

// Guard 5 M2: P, R and the existing key never reach argv, env, the state root,
// stdout or the warn stream.
func (v *env) secretScan(P, R []byte) {
	v.t.Helper()
	forms := func(b []byte) []string {
		return []string{string(b), hex.EncodeToString(b), base64.StdEncoding.EncodeToString(b)}
	}
	var hay []string
	hay = append(hay, v.stub.Dump(), v.out.String(), v.warn.String())
	filepath.WalkDir(v.e.Store.Dir, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			raw, _ := os.ReadFile(p)
			hay = append(hay, string(raw))
		}
		return nil
	})
	if len(hay) < 5 {
		v.t.Fatal("secret scan found nothing to scan")
	}
	for _, secret := range [][]byte{P, R, existing} {
		for _, f := range forms(secret) {
			for _, h := range hay {
				if strings.Contains(h, f) {
					v.t.Fatalf("a secret leaked into argv/env/state/stdout")
				}
			}
		}
	}
}

// Test Scenario 9: P already present → only R is added.
func TestPAlreadyPresentAddsOnlyR(t *testing.T) {
	v := setup(t)
	v.stub.AddKey(t, []byte(v.worker.Passphrase))
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	adds := addLines(v.stub.Calls())
	if len(adds) != 1 || adds[0] != "add "+hex.EncodeToString(v.decryptR()) {
		t.Fatalf("adds %v", adds)
	}
}

// Guard 4 M2 + U8: a presence rc other than 0/2 after the escrow aborts before
// any add, with the rc as the reason.
func TestUnclassifiedPresenceAbortsBind(t *testing.T) {
	v := setup(t)
	v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path == "/v1/release" {
			v.stub.SetPresentRC(t, 1)
		}
		return 0, "", false
	})
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=cryptsetup reason=rc_1 status=0 op=enroll" {
		t.Fatalf("got %v, want class=cryptsetup reason=rc_1", err)
	}
	if len(addLines(v.stub.Calls())) != 0 || strings.Contains(v.out.String(), `"event":"keyward_enroll"`) {
		t.Fatal("luksAddKey ran or an enroll emission printed after an unclassified rc")
	}
}

// Step 2: a wrong existing key spends nothing.
func TestWrongExistingKeySpendsNothing(t *testing.T) {
	v := setup(t)
	v.e.Existing = append(append([]byte{}, existing...), '\n')
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=cryptsetup reason=existing_key status=0 op=enroll" || len(v.worker.Requests()) != 0 {
		t.Fatalf("got %v with %d requests", err, len(v.worker.Requests()))
	}
}

// K6.1: an empty existing key (empty stdin) is refused reason=stdin under the
// lock, past the D3 check, before a host key, a pending R, a cryptsetup verb or
// a request exists. Once enrolled, the same empty key reprints (D3).
func TestEmptyExistingRefusesUnlessEnrolled(t *testing.T) {
	v := setup(t)
	v.e.Existing = nil
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=usage reason=stdin status=0 op=enroll" || err.Exit() != 2 {
		t.Fatalf("got %v, want class=usage reason=stdin", err)
	}
	if len(v.worker.Requests()) != 0 || len(v.stub.Calls()) != 0 || v.out.Len() != 0 || v.pendingExists() {
		t.Fatalf("empty key spent something: %d requests, %d calls, stdout %q", len(v.worker.Requests()), len(v.stub.Calls()), v.out.String())
	}
	if _, kerr := v.e.Store.HostKey(); !errors.Is(kerr, fs.ErrNotExist) {
		t.Fatalf("host key created: %v", kerr)
	}
	v.e.Existing = existing
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(v.out.String()), "\n")
	reqs, calls := len(v.worker.Requests()), len(v.stub.Calls())
	v.out.Reset()
	v.e.Existing = nil
	if err := v.e.Run(); err != nil {
		t.Fatalf("D3 reprint with an empty key: %v", err)
	}
	if v.out.String() != lines[len(lines)-1]+"\n" || len(v.worker.Requests()) != reqs || len(v.stub.Calls()) != calls {
		t.Fatalf("D3 reprint with an empty key: %q", v.out.String())
	}
	v.e.Label = "rehearsal"
	if err := v.e.Run(); err == nil || err.Line() != "keyward-host: class=usage reason=label_mismatch status=0 op=enroll" || len(v.worker.Requests()) != reqs {
		t.Fatalf("other label with an empty key: %v", err)
	}
}

// Guard 4 M4: an add that "succeeds" without adding fails verification.
func TestAddWithoutEffectFailsVerify(t *testing.T) {
	v := setup(t)
	v.stub.SetAddNoop(t)
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=cryptsetup reason=verify status=0 op=enroll" {
		t.Fatalf("got %v", err)
	}
	if strings.Contains(v.out.String(), `"event":"keyward_enroll"`) {
		t.Fatal("enroll emission printed")
	}
	if !strings.HasPrefix(v.out.String(), `{"event":"keyward_escrow","label":"prd",`) {
		t.Fatalf("escrow line missing: %q", v.out.String())
	}
	if _, serr := v.e.Store.LoadEnrolled(); !os.IsNotExist(serr) {
		t.Fatal("enrolled.json written after a failed verify")
	}
	// R is escrowed, so the tmpfs pending file stays for the resume.
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("pending %v %v", p, perr)
	}
}

// AC8 / D3: a second run sends nothing, runs no cryptsetup verb, prints the same enroll line.
func TestRerunReprintsWithoutRequest(t *testing.T) {
	v := setup(t)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	lines := strings.Split(strings.TrimSpace(v.out.String()), "\n")
	reqs, calls := len(v.worker.Requests()), len(v.stub.Calls())
	v.out.Reset()
	// R-10(2): a pending left by a crash after enrolled.json is deleted.
	key, _ := v.e.Store.HostKeyOrCreate()
	if _, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey)); werr != nil {
		t.Fatal(werr)
	}
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if v.pendingExists() {
		t.Fatal("D3 rerun left the pending R in tmpfs")
	}
	if v.out.String() != lines[len(lines)-1]+"\n" || len(v.worker.Requests()) != reqs || len(v.stub.Calls()) != calls {
		t.Fatalf("re-run was not idempotent: %q", v.out.String())
	}
}

// AC9: phase=enrolled skips the POST and continues at the release.
func TestResumeEnrolledSkipsPost(t *testing.T) {
	v := setup(t)
	fail := atomic.Bool{}
	fail.Store(true)
	v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path == "/v1/release" && fail.Load() {
			return 503, `{"error":"unavailable"}`, true
		}
		return 0, "", false
	})
	err := v.e.Run()
	if err == nil || err.Exit() != 13 || err.Op != "enroll" {
		t.Fatalf("got %v, want 13 op=enroll", err)
	}
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("pending %v %v", p, perr)
	}
	fail.Store(false)
	v.out.Reset()
	v.e.Client = v.client(time.Minute)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if n := v.worker.Count("/v1/enroll"); n != 1 {
		t.Fatalf("enroll POSTs = %d, want 1", n)
	}
	v.emission()
}

// AC9: phase=posted re-POSTs and accepts already_enrolled (isEnrollRetry).
func TestResumePostedRePosts(t *testing.T) {
	v := setup(t)
	key, _ := v.e.Store.HostKeyOrCreate()
	p, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey))
	if werr != nil {
		t.Fatal(werr)
	}
	// The first POST reached the Worker, but its answer was lost with the process.
	c := wire.NewClient(10 * time.Second)
	if _, werr := c.Do(wire.OpEnroll, "/v1/enroll", []byte(p.Body), p.Sig); werr != nil {
		t.Fatal(werr)
	}
	if v.worker.Window {
		t.Fatal("window not consumed")
	}
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if n := v.worker.Count("/v1/enroll"); n != 2 {
		t.Fatalf("enroll POSTs = %d, want 2", n)
	}
	if v.signs.Load() != 2 { // one enroll signature, one release
		t.Fatalf("signs = %d", v.signs.Load())
	}
}

// U1: the Worker committed the enroll but every answer was lost until the
// deadline (ambiguous, class=network): the pending file survives, and the next
// run resends the same bytes and is answered as a retry.
func TestLostAnswerUntilDeadlineKeepsPending(t *testing.T) {
	v := setup(t)
	runDir := v.e.RunDir
	v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path != "/v1/enroll" {
			return 0, "", false
		}
		// Commit what the Worker would commit, then drop the answer.
		raw, _ := os.ReadFile(filepath.Join(runDir, pendingName))
		var p struct{ Body string }
		json.Unmarshal(raw, &p)
		var b struct {
			HostPub string `json:"host_pub"`
			AgeR    string `json:"age_r"`
			RSha    string `json:"r_sha256"`
		}
		json.Unmarshal([]byte(p.Body), &b)
		w.HostPub, w.AgeR, w.RSha, w.Window = b.HostPub, b.AgeR, b.RSha, false
		return -1, "", true
	})
	v.e.Client = v.client(20 * time.Second)
	err := v.e.Run()
	if err == nil || err.Class != wire.ClassNetwork || err.Op != "enroll" {
		t.Fatalf("got %v, want class=network op=enroll", err)
	}
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhasePosted {
		t.Fatalf("pending after an ambiguous failure: %v %v", p, perr)
	}
	v.worker.SetHook(nil)
	v.e.Client = v.client(time.Minute)
	if err := v.e.Run(); err != nil {
		t.Fatalf("second run: %v", err)
	}
	bodies := enrollBodies(v.worker)
	if len(bodies) < 2 {
		t.Fatalf("enroll POSTs %d", len(bodies))
	}
	for _, b := range bodies {
		if b != bodies[0] {
			t.Fatal("the second run sent a different enroll body")
		}
	}
	if v.signs.Load() != 2 {
		t.Fatalf("signs = %d, want one enroll and one release", v.signs.Load())
	}
	v.emission()
}

// U1: the escrow was confirmed but state.json could not be written: the pending
// file survives (phase posted) and the next run completes as a retry.
func TestSaveFailureAfterEscrowKeepsPending(t *testing.T) {
	v := setup(t)
	statePath := filepath.Join(v.e.Store.Dir, "state.json")
	v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path == "/v1/enroll" {
			os.Mkdir(statePath, 0o700) // rename onto a directory fails, root or not
		}
		return 0, "", false
	})
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=state reason=io status=0 op=enroll" {
		t.Fatalf("got %v", err)
	}
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhasePosted {
		t.Fatalf("pending after a save failure post-escrow: %v %v", p, perr)
	}
	os.Remove(statePath)
	v.worker.SetHook(nil)
	if err := v.e.Run(); err != nil {
		t.Fatalf("second run: %v", err)
	}
	if bodies := enrollBodies(v.worker); len(bodies) != 2 || bodies[0] != bodies[1] {
		t.Fatalf("enroll bodies %d", len(bodies))
	}
	if !v.stub.Has(v.decryptR()) {
		t.Fatal("R not bound after the retry")
	}
}

// Test Scenario 7 + R-10: no_window until the deadline → exit 15, nothing
// added, and the pending R kept (a commit whose answer was lost looks the same;
// the rerun resends these bytes). A stale temp file is replaced.
func TestNoWindowUntilDeadline(t *testing.T) {
	v := setup(t)
	v.worker.Window = false
	os.MkdirAll(v.e.RunDir, 0o700)
	os.WriteFile(filepath.Join(v.e.RunDir, pendingName+".tmp"), []byte("stale"), 0o600)
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=no_window reason=no_window status=409 op=enroll" {
		t.Fatalf("got %v, want exit 15", err)
	}
	if ents, _ := os.ReadDir(v.e.RunDir); len(ents) != 1 || ents[0].Name() != pendingName {
		t.Fatalf("run dir after no_window: %v, want only %s", ents, pendingName)
	}
	if n := v.worker.Count("/v1/enroll"); n < 5 {
		t.Fatalf("only %d attempts", n)
	}
	if len(addLines(v.stub.Calls())) != 0 || v.out.Len() != 0 {
		t.Fatal("a key was added or a line printed without an escrow")
	}
}

// R-10: a refusal decided by the bytes alone is permanent and proves no
// commit: R is discarded, with a warn line. Statuses are the Worker's
// (label-do.js, policy.js decideEnroll).
func TestTerminalEnrollDiscardsPending(t *testing.T) {
	for _, a := range []struct {
		status int
		reason string
	}{{400, "body"}, {413, "age_r_too_large"}, {401, "signature"}, {400, "counter"}} {
		for _, resumed := range []bool{false, true} {
			t.Run(fmt.Sprintf("%s/resumed=%v", a.reason, resumed), func(t *testing.T) {
				v := setup(t)
				if resumed { // T1: a phase=posted pending an earlier run created
					key, _ := v.e.Store.HostKeyOrCreate()
					if _, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey)); werr != nil {
						t.Fatal(werr)
					}
				}
				v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
					return a.status, `{"error":"refused","reason":"` + a.reason + `"}`, true
				})
				err := v.e.Run()
				if err == nil || err.Reason != a.reason || err.Class != wire.ClassTerminal {
					t.Fatalf("got %v", err)
				}
				if v.pendingExists() {
					t.Fatal("pending kept after a terminal answer")
				}
				if v.warn.String() != "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n" {
					t.Fatalf("warn %q", v.warn.String())
				}
			})
		}
	}
}

// R-10: every other Worker answer keeps R, including a 200 whose body does not
// parse (keyward committed) and a refusal that depends on keyward's state.
func TestOtherAnswersKeepPending(t *testing.T) {
	for name, a := range map[string]struct {
		status int
		body   string
		line   string
	}{
		"kek_exists":  {409, `{"error":"refused","reason":"kek_exists"}`, "class=terminal reason=kek_exists status=409"},
		"200 refusal": {200, `{"error":"refused","reason":"signature"}`, "class=terminal reason=signature status=200"}, // not bytes-decided: a 200 may follow a commit
		"malformed":   {200, `{"enrolled":true,"kek_version":0}`, "class=terminal reason=malformed status=200"},
		"unknown":     {429, `<html>error code: 1027</html>`, "class=terminal reason=unknown status=429"},
	} {
		t.Run(name, func(t *testing.T) {
			v := setup(t)
			v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
				return a.status, a.body, true
			})
			err := v.e.Run()
			if err == nil || err.Line() != "keyward-host: "+a.line+" op=enroll" {
				t.Fatalf("got %v", err)
			}
			if !v.pendingExists() || v.warn.Len() != 0 {
				t.Fatalf("pending %v, warn %q", v.pendingExists(), v.warn.String())
			}
		})
	}
}

// R-10: a failure before the pending file is read (here a mistyped existing key)
// never deletes an earlier run's escrowed R.
func TestEarlyFailureKeepsEscrowedPending(t *testing.T) {
	v := setup(t)
	v.stub.SetAddNoop(t)
	if err := v.e.Run(); err == nil || err.Reason != "verify" {
		t.Fatalf("first run: %v", err)
	}
	if p, err := v.e.loadPending(); err != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("pending after verify failure: %v %v", p, err)
	}
	v.e.Existing = append(append([]byte{}, existing...), '\n')
	if err := v.e.Run(); err == nil || err.Reason != "existing_key" {
		t.Fatalf("second run: %v", err)
	}
	if p, err := v.e.loadPending(); err != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("escrowed pending lost on an early failure: %v %v", p, err)
	}
}

// R-10: a handshake refusal on a pending this run created (no attempt reached
// the request write) proves keyward never saw the bytes: R is discarded.
func TestHandshakeFailureDiscardsFreshPending(t *testing.T) {
	p := testkw.DefaultPKI(t)
	classicalOnly := testkw.StartRaw(t, p, []tls.CurveID{tls.X25519})
	hybridOther := testkw.StartRaw(t, testkw.DefaultPKI(t), []tls.CurveID{tls.X25519MLKEM768})
	for name, srv := range map[string]struct {
		addr  string
		class string
	}{"pq_refused": {classicalOnly.Addr, wire.ClassPQRefused}, "tls_cert": {hybridOther.Addr, wire.ClassTLSCert}} {
		t.Run(name, func(t *testing.T) {
			v := setup(t)
			t.Cleanup(wire.SetTestTarget(srv.addr, p.Pool, 2*time.Second))
			if err := v.e.Run(); err == nil || err.Class != srv.class {
				t.Fatalf("got %v", err)
			}
			if v.pendingExists() || v.warn.Len() != 0 {
				t.Fatalf("fresh pending kept (%v) or warned %q after a handshake refusal that sent nothing", v.pendingExists(), v.warn.String())
			}
		})
	}
	// p1: the delete on the handshake path goes through discard: a pending
	// file that cannot be deleted prints exactly one pending_kept line.
	t.Run("fresh, delete fails", func(t *testing.T) {
		v := setup(t)
		t.Cleanup(wire.SetTestTarget(classicalOnly.Addr, p.Pool, 2*time.Second))
		path := filepath.Join(v.e.RunDir, pendingName)
		now := v.e.Client.Now
		v.e.Client.Now = func() time.Time { // first called by Do, after newPending saved the file
			if fi, err := os.Lstat(path); err == nil && !fi.IsDir() {
				os.Remove(path)
				os.MkdirAll(filepath.Join(path, "x"), 0o700)
			}
			return now()
		}
		if err := v.e.Run(); err == nil || err.Class != wire.ClassPQRefused {
			t.Fatalf("got %v", err)
		}
		if v.warn.String() != "keyward-host: class=warn reason=pending_kept status=0 op=enroll\n" {
			t.Fatalf("warn %q, want one pending_kept line", v.warn.String())
		}
	})
	// A resumed pending's bytes may have reached keyward in an earlier run: kept.
	t.Run("resumed", func(t *testing.T) {
		v := setup(t)
		key, _ := v.e.Store.HostKeyOrCreate()
		if _, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey)); werr != nil {
			t.Fatal(werr)
		}
		t.Cleanup(wire.SetTestTarget(classicalOnly.Addr, p.Pool, 2*time.Second))
		if err := v.e.Run(); err == nil || err.Class != wire.ClassPQRefused {
			t.Fatalf("got %v", err)
		}
		if !v.pendingExists() {
			t.Fatal("a resumed pending was deleted on a handshake refusal")
		}
	})
	// This run's first attempt reached the write (503) before the handshake
	// refusal: keyward may hold the bytes, so the fresh pending is kept.
	t.Run("after a written attempt", func(t *testing.T) {
		v := setup(t)
		v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
			return 503, `{"error":"unavailable"}`, true
		})
		sleep := v.e.Client.Sleep
		v.e.Client.Sleep = func(d time.Duration) {
			sleep(d)
			t.Cleanup(wire.SetTestTarget(classicalOnly.Addr, p.Pool, 2*time.Second))
		}
		if err := v.e.Run(); err == nil || err.Class != wire.ClassPQRefused || !err.Sent {
			t.Fatalf("got %+v", err)
		}
		if !v.pendingExists() {
			t.Fatal("a fresh pending whose bytes may have reached keyward was deleted")
		}
	})
}

// R-10: a pending for another label is refused and kept (it may hold that
// label's escrowed R); nothing is sent.
func TestPendingForOtherLabelRefused(t *testing.T) {
	v := setup(t)
	key, _ := v.e.Store.HostKeyOrCreate()
	v.e.Label = "rehearsal"
	if _, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey)); werr != nil {
		t.Fatal(werr)
	}
	v.e.Label = "prd"
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=usage reason=pending_label status=0 op=enroll" {
		t.Fatalf("got %v", err)
	}
	if !v.pendingExists() || len(v.worker.Requests()) != 0 {
		t.Fatal("pending deleted or a request sent")
	}
}

// R-10: a pending signed for a host key this host no longer holds: at
// phase=posted it is discarded and a fresh R is enrolled; at phase=enrolled it
// may be in a keyslot, so enroll refuses and keeps it.
func TestPendingForOtherHostKey(t *testing.T) {
	_, other, _ := ed25519.GenerateKey(rand.Reader)
	t.Run("posted", func(t *testing.T) {
		v := setup(t)
		old, werr := v.e.newPending(other, other.Public().(ed25519.PublicKey))
		if werr != nil {
			t.Fatal(werr)
		}
		if err := v.e.Run(); err != nil {
			t.Fatal(err)
		}
		bodies := enrollBodies(v.worker)
		if len(bodies) != 1 || bodies[0] == old.Body {
			t.Fatal("the stale body was sent")
		}
		if v.warn.String() != "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n" {
			t.Fatalf("warn %q", v.warn.String())
		}
	})
	t.Run("enrolled", func(t *testing.T) {
		v := setup(t)
		old, werr := v.e.newPending(other, other.Public().(ed25519.PublicKey))
		if werr != nil {
			t.Fatal(werr)
		}
		old.Phase = PhaseEnrolled
		if err := v.e.savePending(old); err != nil {
			t.Fatal(err)
		}
		err := v.e.Run()
		if err == nil || err.Line() != "keyward-host: class=state reason=pending_host_key status=0 op=enroll" {
			t.Fatalf("got %v", err)
		}
		if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhaseEnrolled || len(v.worker.Requests()) != 0 {
			t.Fatal("pending lost or a request sent")
		}
	})
}

// n3: PendingHead reads the bytes up to r_b64 and no further: the phase (a
// file whose phase is not first, or absent, is damaged), the label and
// recipient_sha256 ("" when absent or unparseable). R is never read.
func TestPendingHead(t *testing.T) {
	v := setup(t)
	key, _ := v.e.Store.HostKeyOrCreate()
	if _, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey)); werr != nil {
		t.Fatal(werr)
	}
	want := Head{Phase: PhasePosted, Label: "prd", RecipientSHA256: recipientHash(v.e.Recipient)}
	if h, err := PendingHead(v.e.RunDir); err != nil || h != want {
		t.Fatalf("head %+v %v, want %+v", h, err, want)
	}
	path := filepath.Join(v.e.RunDir, pendingName)
	// The order before n3 (no recipient_sha256 before r_b64): phase and label only.
	os.WriteFile(path, []byte(`{"phase":"enrolled","label":"rehearsal","r_b64":"AAAA","recipient_sha256":"`+strings.Repeat("c", 64)+`"}`), 0o600)
	if h, err := PendingHead(v.e.RunDir); err != nil || h != (Head{Phase: PhaseEnrolled, Label: "rehearsal"}) {
		t.Fatalf("old order: %+v %v", h, err)
	}
	// No r_b64 within the bound: the phase only.
	os.WriteFile(path, []byte(`{"phase":"posted","label":"`+strings.Repeat("x", 600)+`"}`), 0o600)
	if h, err := PendingHead(v.e.RunDir); err != nil || h != (Head{Phase: PhasePosted}) {
		t.Fatalf("no r_b64: %+v %v", h, err)
	}
	os.WriteFile(path, []byte(`{"label":"prd","phase":"posted"}`), 0o600)
	if _, err := PendingHead(v.e.RunDir); err != state.ErrDamaged {
		t.Fatalf("reordered file: %v, want ErrDamaged", err)
	}
	os.WriteFile(path, nil, 0o600)
	if _, err := PendingHead(v.e.RunDir); err != state.ErrDamaged {
		t.Fatalf("empty file: %v, want ErrDamaged", err)
	}
	if _, err := PendingHead(t.TempDir()); err != fs.ErrNotExist {
		t.Fatalf("absent: %v", err)
	}
	// R is never read: the file is a FIFO holding the prefix and nothing after
	// r_b64's opening quote, with its writer still open. Any read past that
	// quote blocks.
	fifoDir := t.TempDir()
	fifo := filepath.Join(fifoDir, pendingName)
	if err := syscall.Mkfifo(fifo, 0o600); err != nil {
		t.Fatal(err)
	}
	w, err := os.OpenFile(fifo, os.O_RDWR, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer w.Close()
	p := validPending(PhaseEnrolled, "{}")
	raw, _ := encodePending(&p)
	w.Write(raw[:bytes.Index(raw, []byte(`"r_b64":"`))+len(`"r_b64":"`)])
	done := make(chan Head, 1)
	go func() { h, _ := PendingHead(fifoDir); done <- h }()
	select {
	case h := <-done:
		if h != (Head{Phase: PhaseEnrolled, Label: "prd", RecipientSHA256: p.RecipientSHA256}) {
			t.Fatalf("fifo head %+v", h)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("PendingHead read past the r_b64 key")
	}
}

func TestDamagedPendingIsReplaced(t *testing.T) {
	v := setup(t)
	os.MkdirAll(v.e.RunDir, 0o700)
	os.WriteFile(filepath.Join(v.e.RunDir, pendingName), []byte("{"), 0o600)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(v.warn.String(), "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n") {
		t.Fatalf("warn %q", v.warn.String())
	}
	// A phase=posted pending whose body does not parse is damaged: discarded.
	v2 := setup(t)
	key, _ := v2.e.Store.HostKeyOrCreate()
	pend, werr := v2.e.newPending(key, key.Public().(ed25519.PublicKey))
	if werr != nil {
		t.Fatal(werr)
	}
	pend.Body = "x"
	if err := v2.e.savePending(pend); err != nil {
		t.Fatal(err)
	}
	if err := v2.e.Run(); err != nil {
		t.Fatalf("corrupt body: %v", err)
	}
	if !strings.HasPrefix(v2.warn.String(), "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n") {
		t.Fatalf("corrupt body warn %q", v2.warn.String())
	}
	if bodies := enrollBodies(v2.worker); len(bodies) != 1 || bodies[0] == "x" {
		t.Fatal("the corrupt body was sent")
	}
}

// Q4: at phase=enrolled the body is never resent, so a body that does not
// parse is not damage: the run goes on with the pending's R (its keyslot may
// already exist) and nothing is discarded.
func TestEnrolledPendingWithCorruptBodyContinues(t *testing.T) {
	v := setup(t)
	if err := v.e.Run(); err != nil { // escrow R for real, then lose the bind
		t.Fatal(err)
	}
	R := v.decryptR()
	k, _ := v.e.Store.HostKey()
	pend := &Pending{Phase: PhaseEnrolled, Label: "prd", R: R, AgeR: v.worker.AgeR, RecipientSHA256: recipientHash(v.e.Recipient),
		HostKeyFP: wire.Fingerprint(k.Public().(ed25519.PublicKey)), RSHA256: wire.SHA256Hex(R), Body: "x", Sig: "s", KekVersion: 1}
	os.Remove(filepath.Join(v.e.Store.Dir, "enrolled.json"))
	if err := v.e.savePending(pend); err != nil {
		t.Fatal(err)
	}
	v.out.Reset()
	n := v.worker.Count("/v1/enroll")
	if err := v.e.Run(); err != nil {
		t.Fatalf("corrupt body at phase=enrolled: %v", err)
	}
	if v.warn.Len() != 0 || v.worker.Count("/v1/enroll") != n {
		t.Fatalf("warn %q, or the body was resent", v.warn.String())
	}
	lines := strings.Split(strings.TrimSpace(v.out.String()), "\n")
	if em := parseEmission(t, lines[len(lines)-1]); em.Event != "keyward_enroll" || em.RSHA256 != wire.SHA256Hex(R) {
		t.Fatalf("enrolled a different R: %+v", em)
	}
}

// D1: a resumed pending whose age_r was encrypted to another recipient than
// this binary's is refused (exit 2, reason=pending_recipient) and kept, in
// either phase; nothing is sent.
func TestPendingForOtherRecipientRefused(t *testing.T) {
	for _, phase := range []string{PhasePosted, PhaseEnrolled} {
		t.Run(phase, func(t *testing.T) {
			v := setup(t)
			key, _ := v.e.Store.HostKeyOrCreate()
			other, err := age.GenerateHybridIdentity()
			if err != nil {
				t.Fatal(err)
			}
			mine := v.e.Recipient
			v.e.Recipient = other.Recipient()
			pend, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey))
			if werr != nil {
				t.Fatal(werr)
			}
			pend.Phase = phase
			if err := v.e.savePending(pend); err != nil {
				t.Fatal(err)
			}
			v.e.Recipient = mine
			err2 := v.e.Run()
			if err2 == nil || err2.Line() != "keyward-host: class=usage reason=pending_recipient status=0 op=enroll" || err2.Exit() != 2 {
				t.Fatalf("got %v", err2)
			}
			if p, perr := v.e.loadPending(); perr != nil || p.Phase != phase || len(v.worker.Requests()) != 0 || v.warn.Len() != 0 {
				t.Fatalf("pending lost (%v), a request sent or a warn printed %q", perr, v.warn.String())
			}
		})
	}
}

// D1: newPending records the sha256 of the recipient age_r is encrypted to
// (the string info hashes for recipient_sha256) and the fingerprint of the
// host key the body is signed with. No caller supplies either value.
func TestNewPendingRecordsRecipientAndHostKey(t *testing.T) {
	v := setup(t)
	key, _ := v.e.Store.HostKeyOrCreate()
	pub := key.Public().(ed25519.PublicKey)
	p, werr := v.e.newPending(key, pub)
	if werr != nil {
		t.Fatal(werr)
	}
	if p.RecipientSHA256 != recipientHash(v.e.Recipient) || p.HostKeyFP != wire.Fingerprint(pub) {
		t.Fatalf("recipient_sha256 %q host_key_fp %q", p.RecipientSHA256, p.HostKeyFP)
	}
	r, err := age.Decrypt(armor.NewReader(strings.NewReader(p.AgeR)), v.id)
	if err != nil {
		t.Fatalf("age_r not encrypted to e.Recipient: %v", err)
	}
	if R, _ := io.ReadAll(r); !bytes.Equal(R, p.R) {
		t.Fatal("age_r holds another R")
	}
}

// R-9 (Rule E): a phase=enrolled pending whose R is intact (32 bytes, sha256
// equal to r_sha256) is never deleted, by Run or by the swap refusal. A
// missing or wrong label, recipient_sha256 or host_key_fp refuses with that
// field's reason and keeps the file byte for byte; nothing is sent. An empty
// age_r, or one that differs from the age_r of a body that parses, refuses
// with pending_age_r (#13942). The host
// key check reads host_key_fp, so a body that does not parse cannot skip it
// (c2). At phase=posted the same defects are damage: the file is deleted.
func TestEnrolledIntactRIsKept(t *testing.T) {
	_, other, _ := ed25519.GenerateKey(rand.Reader)
	for name, tc := range map[string]struct {
		edit func(p *Pending)
		line string
	}{
		"label missing":              {func(p *Pending) { p.Label = "" }, "class=usage reason=pending_label"},
		"recipient_sha256 missing":   {func(p *Pending) { p.RecipientSHA256 = "" }, "class=usage reason=pending_recipient"},
		"recipient_sha256 malformed": {func(p *Pending) { p.RecipientSHA256 = "zz" }, "class=usage reason=pending_recipient"},
		"host_key_fp missing":        {func(p *Pending) { p.HostKeyFP = "" }, "class=state reason=pending_host_key"},
		"host_key_fp other, body unparseable": {func(p *Pending) {
			p.HostKeyFP, p.Body = wire.Fingerprint(other.Public().(ed25519.PublicKey)), "x"
		}, "class=state reason=pending_host_key"},
		// #13942 item 1: enrolled.json would record age_r_sha256 for a string
		// keyward never escrowed.
		"age_r missing":               {func(p *Pending) { p.AgeR = "" }, "class=state reason=pending_age_r"},
		"age_r differs from the body": {func(p *Pending) { p.AgeR += "x" }, "class=state reason=pending_age_r"},
	} {
		t.Run(name, func(t *testing.T) {
			v := setup(t)
			key, _ := v.e.Store.HostKeyOrCreate()
			p, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey))
			if werr != nil {
				t.Fatal(werr)
			}
			p.Phase = PhaseEnrolled
			tc.edit(p)
			raw := writeRaw(t, v.e.RunDir, *p)
			path := filepath.Join(v.e.RunDir, pendingName)
			err := v.e.Run()
			if err == nil || err.Line() != "keyward-host: "+tc.line+" status=0 op=enroll" {
				t.Fatalf("got %v", err)
			}
			if got, _ := os.ReadFile(path); !bytes.Equal(got, raw) || len(v.worker.Requests()) != 0 || v.warn.Len() != 0 {
				t.Fatalf("pending changed, a request sent, or warn %q", v.warn.String())
			}
			if r := RefuseSwapPending(v.e.Store, v.e.RunDir, 100*time.Millisecond, true, nil); r != "pending_kept" {
				t.Fatalf("swap refusal: %q, want pending_kept", r)
			}
			if got, _ := os.ReadFile(path); !bytes.Equal(got, raw) {
				t.Fatal("the swap refusal changed or deleted the pending file")
			}
		})
		t.Run(name+"/posted", func(t *testing.T) {
			v := setup(t)
			key, _ := v.e.Store.HostKeyOrCreate()
			p, werr := v.e.newPending(key, key.Public().(ed25519.PublicKey))
			if werr != nil {
				t.Fatal(werr)
			}
			tc.edit(p)
			writeRaw(t, v.e.RunDir, *p)
			if r := RefuseSwapPending(v.e.Store, v.e.RunDir, 100*time.Millisecond, true, nil); r != "pending_discarded" || v.pendingExists() {
				t.Fatalf("swap refusal: %q, present %v", r, v.pendingExists())
			}
			writeRaw(t, v.e.RunDir, *p)
			if err := v.e.Run(); err != nil {
				t.Fatal(err)
			}
			if !strings.HasPrefix(v.warn.String(), "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n") {
				t.Fatalf("warn %q", v.warn.String())
			}
		})
	}
}

// encodePending bounds every part of the pending file before their sizes are
// summed, so the sum cannot overflow.
func TestEncodePendingRefusesOversize(t *testing.T) {
	big := strings.Repeat("x", maxPendingPart+1)
	body := validPending(PhasePosted, big)
	for name, p := range map[string]Pending{
		"r":    {Phase: PhasePosted, R: make([]byte, maxPendingPart+1)},
		"body": body,
	} {
		if _, err := encodePending(&p); !errors.Is(err, errPendingSize) {
			t.Errorf("%s: err %v, want errPendingSize", name, err)
		}
	}
}

// D1: encodePending refuses every pending readPending would reject, so Run
// never writes a file its own reader calls damaged. Each defect is refused in
// both phases, and readPending calls each one damaged at phase=posted.
func TestEncodePendingRefusesInvalid(t *testing.T) {
	for name, edit := range map[string]func(*Pending){
		"phase":               func(p *Pending) { p.Phase = "done" },
		"R short":             func(p *Pending) { p.R = p.R[:31] },
		"R hash":              func(p *Pending) { p.RSHA256 = strings.Repeat("0", 64) },
		"label":               func(p *Pending) { p.Label = "" },
		"recipient missing":   func(p *Pending) { p.RecipientSHA256 = "" },
		"recipient uppercase": func(p *Pending) { p.RecipientSHA256 = strings.Repeat("C", 64) },
		"recipient short":     func(p *Pending) { p.RecipientSHA256 = "c" },
		"host_key_fp missing": func(p *Pending) { p.HostKeyFP = "" },
		"host_key_fp long":    func(p *Pending) { p.HostKeyFP = "0123456789abcdef0" },
		"age_r":               func(p *Pending) { p.AgeR = "" },
		"sig":                 func(p *Pending) { p.Sig = "" },
	} {
		for _, phase := range []string{PhasePosted, PhaseEnrolled} {
			p := validPending(phase, "{}")
			edit(&p)
			if _, err := encodePending(&p); !errors.Is(err, errPendingInvalid) {
				t.Errorf("%s/%s: encodePending err %v, want errPendingInvalid", name, phase, err)
			}
		}
		p := validPending(PhasePosted, "{}")
		edit(&p)
		dir := t.TempDir()
		writeRaw(t, dir, p)
		if _, err := readPending(dir); !errors.Is(err, state.ErrDamaged) {
			t.Errorf("%s: readPending err %v, want ErrDamaged", name, err)
		}
	}
	// A pending encodePending accepts reads back the same.
	p := validPending(PhasePosted, "{}")
	raw, err := encodePending(&p)
	if err != nil {
		t.Fatal(err)
	}
	dir := t.TempDir()
	os.WriteFile(filepath.Join(dir, pendingName), raw, 0o600)
	got, err := readPending(dir)
	if err != nil || !bytes.Equal(marshalPending(*got), marshalPending(p)) {
		t.Fatalf("round trip: %v", err)
	}
}

// X2: the pending file is hand-encoded so base64(R) never sits in
// encoding/json's pooled buffer; the bytes are exactly json.Marshal's of a
// mirror struct. Pending.MarshalJSON refuses, so a json.Marshal(p) put back
// in savePending fails every save.
func TestEncodePendingMatchesMarshal(t *testing.T) {
	R := bytes.Repeat([]byte{0xFB, 0xEF}, 16)
	for _, p := range []Pending{
		{Phase: PhasePosted, Label: "prd", R: R, AgeR: "-----BEGIN AGE ENCRYPTED FILE-----\nx<>&\u2028\n", RecipientSHA256: strings.Repeat("c", 64),
			HostKeyFP: "0123456789abcdef", RSHA256: wire.SHA256Hex(R), Body: `{"label":"prd","x":"<&>"}` + "\u2029\x01", Sig: "sig+/="},
		{Phase: PhaseEnrolled, Label: "rehearsal", R: R, AgeR: "a", RecipientSHA256: strings.Repeat("d", 64), HostKeyFP: "fedcba9876543210",
			RSHA256: wire.SHA256Hex(R), Body: "f", Sig: "g", KekVersion: 3},
	} {
		want := marshalPending(p)
		got, err := encodePending(&p)
		if err != nil || !bytes.Equal(got, want) {
			t.Fatalf("encodePending\n%s\njson.Marshal\n%s\n%v", got, want, err)
		}
		if cap(got) != len(got) {
			t.Fatalf("buffer grew past its size: len %d cap %d", len(got), cap(got))
		}
		if raw, err := json.Marshal(p); err == nil {
			clear(raw)
			t.Fatal("json.Marshal(Pending) succeeded: base64(R) went through encoding/json")
		}
		if raw, err := json.Marshal(&p); err == nil {
			clear(raw)
			t.Fatal("json.Marshal(*Pending) succeeded")
		}
	}
}

// n3: the pending file's keys come in this order. Everything an unprivileged
// reader (info) needs sits before r_b64.
func TestPendingFieldOrder(t *testing.T) {
	p := validPending(PhaseEnrolled, "{}")
	p.KekVersion = 1
	raw, err := encodePending(&p)
	if err != nil {
		t.Fatal(err)
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.Token() // {
	var keys []string
	for dec.More() {
		k, _ := dec.Token()
		keys = append(keys, k.(string))
		dec.Token() // the value: strings and a number only
	}
	want := "phase,label,recipient_sha256,host_key_fp,r_b64,age_r,r_sha256,body,sig,kek_version"
	if strings.Join(keys, ",") != want {
		t.Fatalf("keys %v, want %s", keys, want)
	}
}

// R-1: discardPending removes the pending file and its temp, and reports
// whether the pending file is still there.
func TestDiscardPending(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "run")
	os.Mkdir(dir, 0o700)
	for _, n := range []string{pendingName, pendingName + ".tmp"} {
		os.WriteFile(filepath.Join(dir, n), []byte("x"), 0o600)
	}
	if discardPending(dir) {
		t.Fatal("reported kept")
	}
	if ents, _ := os.ReadDir(dir); len(ents) != 0 {
		t.Fatalf("left %v", ents)
	}
	if discardPending(filepath.Join(dir, "absent")) {
		t.Fatal("absent run dir reported kept")
	}
	// T4: a temp that will not go does not make the pending file "kept".
	os.MkdirAll(filepath.Join(dir, pendingName+".tmp", "x"), 0o700)
	os.WriteFile(filepath.Join(dir, pendingName), []byte("x"), 0o600)
	if discardPending(dir) {
		t.Fatal("a stuck temp reported the pending file kept")
	}
	// A pending file that will not go is reported kept.
	os.MkdirAll(filepath.Join(dir, pendingName, "x"), 0o700)
	if !discardPending(dir) {
		t.Fatal("a pending file that survived was reported discarded")
	}
}

// Q2: the D3 delete (enrolled.json already written) never deletes through a
// symlinked run dir: the file is kept, pending_kept is printed, and the
// repeated emission still exits 0.
func TestD3SymlinkedRunDirKeepsPending(t *testing.T) {
	v := setup(t)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	real := filepath.Join(t.TempDir(), "elsewhere")
	os.Mkdir(real, 0o700)
	os.WriteFile(filepath.Join(real, pendingName), []byte("x"), 0o600)
	os.RemoveAll(v.e.RunDir)
	os.Symlink(real, v.e.RunDir)
	v.out.Reset()
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(real, pendingName)); err != nil {
		t.Fatal("deleted through the symlinked run dir")
	}
	if v.warn.String() != "keyward-host: class=warn reason=pending_kept status=0 op=enroll\n" || !strings.Contains(v.out.String(), `"event":"keyward_enroll"`) {
		t.Fatalf("warn %q out %q", v.warn.String(), v.out.String())
	}
}

// D2/T4: the success-path delete says pending_kept when the pending file
// survives; a temp that survives alone prints nothing.
func TestSuccessDeleteFailureWarns(t *testing.T) {
	for name, tc := range map[string]struct {
		stuck string
		warn  string
	}{
		"pending survives": {pendingName, "keyward-host: class=warn reason=pending_kept status=0 op=enroll\n"},
		"temp survives":    {pendingName + ".tmp", ""},
	} {
		t.Run(name, func(t *testing.T) {
			v := setup(t)
			stuck := filepath.Join(v.e.RunDir, tc.stuck)
			v.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
				if path == "/v1/release" { // after phase=enrolled was saved
					os.Remove(stuck)
					os.MkdirAll(filepath.Join(stuck, "x"), 0o700)
				}
				return 0, "", false
			})
			if err := v.e.Run(); err != nil {
				t.Fatal(err)
			}
			v.emission()
			if v.warn.String() != tc.warn {
				t.Fatalf("warn %q, want %q", v.warn.String(), tc.warn)
			}
		})
	}
}

// T4 on a reporting path: a damaged pending is deleted while its stuck temp
// stays; the line is pending_discarded, not pending_kept.
func TestDamagedPendingStuckTempIsDiscarded(t *testing.T) {
	v := setup(t)
	os.MkdirAll(filepath.Join(v.e.RunDir, pendingName+".tmp", "x"), 0o700)
	os.WriteFile(filepath.Join(v.e.RunDir, pendingName), []byte("{"), 0o600)
	v.e.Client = v.client(time.Second)
	v.e.Run() // the fresh pending cannot be written past the stuck temp
	if !strings.HasPrefix(v.warn.String(), "keyward-host: class=warn reason=pending_discarded status=0 op=enroll\n") {
		t.Fatalf("warn %q", v.warn.String())
	}
}

// A4: a state lock busy at the first try prints one lock_wait line, then the
// enroll goes on once the holder lets go.
func TestEnrollWaitsForLock(t *testing.T) {
	v := setup(t)
	held, err := v.e.Store.Lock(time.Now().Add(time.Second), nil)
	if err != nil {
		t.Fatal(err)
	}
	// The holder lets go when the lock_wait line is written: Run can only get
	// the lock by waiting for it.
	w := &releaseOnLockWait{release: held}
	v.e.Warn = w
	v.e.Client = v.client(10 * time.Second) // a Run that never waits fails busy, not hangs
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if w.String() != "keyward-host: class=warn reason=lock_wait status=0 op=enroll\n" {
		t.Fatalf("warn %q", w.String())
	}
}

// releaseOnLockWait records warn lines and calls release on the first
// lock_wait line. It has no WriteString, so io.WriteString goes through Write.
type releaseOnLockWait struct {
	buf     bytes.Buffer
	release func()
}

func (w *releaseOnLockWait) Write(p []byte) (int, error) {
	if w.release != nil && strings.Contains(string(p), " reason=lock_wait ") {
		w.release()
		w.release = nil
	}
	return w.buf.Write(p)
}

func (w *releaseOnLockWait) String() string { return w.buf.String() }

// R-1 as amended by R-9 (T2, T8): the swap refusal reads the pending file
// under the state lock. Hardened, it uses Run's own parse: posted and damaged
// are deleted; enrolled is kept, its body parsed or not (Run goes on with it).
// Not hardened (u1), it reads only the prefix before r_b64: posted and damaged
// by prefix are deleted, enrolled is kept whatever its R. A file it cannot
// reach is kept.
func TestRefuseSwapPending(t *testing.T) {
	R := bytes.Repeat([]byte{0x5A}, 32)
	valid := func(phase, body string) []byte { return marshalPending(validPending(phase, body)) }
	badHash := bytes.Replace(valid(PhaseEnrolled, "{}"), []byte(wire.SHA256Hex(R)), []byte(strings.Repeat("0", 64)), 1)
	for name, tc := range map[string]struct {
		pending    []byte
		want       string
		kept       bool
		unhardened bool
		before     func(t *testing.T, store state.Store, runDir string)
	}{
		"posted":                            {valid(PhasePosted, "{}"), "pending_discarded", false, false, nil},
		"posted, corrupt body":              {valid(PhasePosted, "x"), "pending_discarded", false, false, nil},
		"enrolled":                          {valid(PhaseEnrolled, "{}"), "pending_kept", true, false, nil},
		"enrolled corrupt body":             {valid(PhaseEnrolled, "x"), "pending_kept", true, false, nil},
		"damaged":                           {[]byte("{"), "pending_discarded", false, false, nil},
		"R hash mismatch":                   {badHash, "pending_discarded", false, false, nil},
		"none":                              {nil, "", false, false, nil},
		"unhardened posted":                 {valid(PhasePosted, "{}"), "pending_discarded", false, true, nil},
		"unhardened damaged":                {[]byte("{"), "pending_discarded", false, true, nil},
		"unhardened enrolled":               {valid(PhaseEnrolled, "{}"), "pending_kept", true, true, nil},
		"unhardened enrolled, R not parsed": {badHash, "pending_kept", true, true, nil},
		"stale temp only": {nil, "", false, false, func(t *testing.T, _ state.Store, runDir string) {
			os.WriteFile(filepath.Join(runDir, pendingName+".tmp"), []byte("x"), 0o600)
		}},
		"run dir refused": {valid(PhasePosted, "{}"), "pending_kept", true, false, func(t *testing.T, _ state.Store, runDir string) {
			os.Chmod(runDir, 0o770)
		}},
		"lock busy": {valid(PhasePosted, "{}"), "pending_kept", true, false, func(t *testing.T, store state.Store, _ string) {
			un, err := store.Lock(time.Now().Add(time.Second), nil)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(un)
		}},
	} {
		t.Run(name, func(t *testing.T) {
			root := t.TempDir()
			store, runDir := state.Store{Dir: filepath.Join(root, "state")}, filepath.Join(root, "run")
			os.Mkdir(runDir, 0o700)
			if tc.pending != nil {
				os.WriteFile(filepath.Join(runDir, pendingName), tc.pending, 0o600)
			}
			if tc.before != nil {
				tc.before(t, store, runDir)
			}
			const wait = 100 * time.Millisecond
			start := time.Now()
			if got := RefuseSwapPending(store, runDir, wait, !tc.unhardened, nil); got != tc.want {
				t.Fatalf("got %q, want %q", got, tc.want)
			}
			if el := time.Since(start); el > 10*wait {
				t.Fatalf("took %v with wait %v", el, wait)
			}
			if _, err := os.Stat(filepath.Join(runDir, pendingName)); (err == nil) != tc.kept {
				t.Fatalf("pending present=%v, want %v", err == nil, tc.kept)
			}
			if _, err := os.Stat(filepath.Join(runDir, pendingName+".tmp")); err == nil && !tc.kept {
				t.Fatal("the pending temp file (R) was left")
			}
		})
	}
	// f1: the refusal waits for the lock up to wait. The holder lets go after
	// about 300 ms; only a refusal that waited sees the posted file and deletes it.
	t.Run("waits for the lock", func(t *testing.T) {
		root := t.TempDir()
		store, runDir := state.Store{Dir: filepath.Join(root, "state")}, filepath.Join(root, "run")
		os.Mkdir(runDir, 0o700)
		os.WriteFile(filepath.Join(runDir, pendingName), valid(PhasePosted, "{}"), 0o600)
		held, err := store.Lock(time.Now().Add(time.Second), nil)
		if err != nil {
			t.Fatal(err)
		}
		go func() { time.Sleep(300 * time.Millisecond); held() }()
		start := time.Now()
		if got := RefuseSwapPending(store, runDir, 5*time.Second, true, nil); got != "pending_discarded" {
			t.Fatalf("got %q, want pending_discarded", got)
		}
		if el := time.Since(start); el < 250*time.Millisecond {
			t.Fatalf("returned after %v without waiting for the lock", el)
		}
	})
	// T2: the phase is read under the lock. A running enroll moves the file
	// from posted to enrolled while the refusal waits: the refusal keeps it.
	// The holder writes and lets go from the refusal's waiting callback.
	t.Run("phase moves while waiting", func(t *testing.T) {
		root := t.TempDir()
		store, runDir := state.Store{Dir: filepath.Join(root, "state")}, filepath.Join(root, "run")
		os.Mkdir(runDir, 0o700)
		path := filepath.Join(runDir, pendingName)
		os.WriteFile(path, valid(PhasePosted, "{}"), 0o600)
		held, err := store.Lock(time.Now().Add(time.Second), nil)
		if err != nil {
			t.Fatal(err)
		}
		waited := 0
		got := RefuseSwapPending(store, runDir, 5*time.Second, true, func() {
			waited++
			os.WriteFile(path, valid(PhaseEnrolled, "{}"), 0o600)
			held()
		})
		if got != "pending_kept" || waited != 1 {
			t.Fatalf("got %q after %d waits, want pending_kept after 1", got, waited)
		}
		if _, err := os.Stat(path); err != nil {
			t.Fatal("the phase=enrolled pending was deleted")
		}
	})
}

// U14: a symlinked run dir is refused before R is generated.
func TestSymlinkedRunDirRefused(t *testing.T) {
	v := setup(t)
	real := filepath.Join(t.TempDir(), "elsewhere")
	os.Mkdir(real, 0o700)
	os.Symlink(real, v.e.RunDir)
	err := v.e.Run()
	if err == nil || err.Line() != "keyward-host: class=state reason=unsafe_dir status=0 op=enroll" {
		t.Fatalf("got %v", err)
	}
	if ents, _ := os.ReadDir(real); len(ents) != 0 || len(v.worker.Requests()) != 0 {
		t.Fatal("R written through the symlink or a request sent")
	}
}

// Guard 5 M5: the R-holding file is only ever under the run dir.
func TestPendingPathIsTmpfs(t *testing.T) {
	if DefaultRunDir != "/run/keyward" || state.DefaultDir != "/var/lib/keyward" {
		t.Fatal("default paths changed")
	}
	if !strings.HasPrefix((Enroll{RunDir: DefaultRunDir}).pendingPath(), "/run/") {
		t.Fatal("pending file is not under /run")
	}
}
