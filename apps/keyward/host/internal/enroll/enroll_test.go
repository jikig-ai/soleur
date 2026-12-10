package enroll

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync/atomic"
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
	seq    string
	signs  atomic.Int32
}

func setup(t *testing.T) *env {
	t.Helper()
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	v := &env{t: t, id: id, worker: testkw.NewWorker(), stub: testkw.NewStub(t, existing), out: &bytes.Buffer{}}
	v.worker.Window = true
	v.seq = filepath.Join(t.TempDir(), "seq.log")
	v.worker.SeqLog = v.seq
	t.Setenv("KW_SEQ_LOG", v.seq)
	p := testkw.DefaultPKI(t)
	s := testkw.StartHTTP(t, p, []tls.CurveID{tls.X25519MLKEM768}, v.worker.ServeHTTP)
	t.Cleanup(wire.SetTestTarget(s.Addr, p.Pool, time.Time{}, 2*time.Second))
	root := t.TempDir()
	fc := &testkw.FakeClock{T: time.Now()}
	v.e = Enroll{
		Store:     state.Store{Dir: filepath.Join(root, "var-lib-keyward")},
		Client:    &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: fc.T.Add(1500 * time.Second)},
		Luks:      luks.Runner{Path: v.stub.Path},
		Recipient: id.Recipient(),
		Label:     "prd",
		Device:    testkw.StubDevice,
		Existing:  existing,
		RunDir:    filepath.Join(root, "run-keyward"),
		BootID:    func() (string, error) { return "boot-1", nil },
		Rand:      rand.Reader,
		Out:       v.out,
		Sign: func(k ed25519.PrivateKey, p, l string, c uint64, b []byte) (string, error) {
			v.signs.Add(1)
			return wire.Sign(k, p, l, c, b)
		},
	}
	return v
}

type emission struct {
	Event      string `json:"event"`
	Label      string `json:"label"`
	HostKeyFP  string `json:"host_key_fp"`
	RSHA256    string `json:"r_sha256"`
	AgeRSHA256 string `json:"age_r_sha256"`
	KekVersion int    `json:"kek_version"`
}

func (v *env) emission() emission {
	v.t.Helper()
	lines := strings.Split(strings.TrimSpace(v.out.String()), "\n")
	if len(lines) != 1 {
		v.t.Fatalf("stdout has %d lines, want 1: %q", len(lines), v.out.String())
	}
	var em emission
	dec := json.NewDecoder(strings.NewReader(lines[0]))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&em); err != nil {
		v.t.Fatalf("emission: %v", err)
	}
	return em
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
	if em.Event != "keyward_enroll" || em.Label != "prd" || em.KekVersion != 1 ||
		em.RSHA256 != sha256Hex(R) || em.AgeRSHA256 != sha256Hex([]byte(v.worker.AgeR)) ||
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
	if _, err := os.Stat(filepath.Join(v.e.RunDir, pendingName)); !os.IsNotExist(err) {
		t.Fatal("tmpfs pending file left after success")
	}
	if _, err := v.e.Store.LoadEnrolled(); err != nil {
		t.Fatal("enrolled.json not written")
	}
	v.secretScan(P, R)
}

// Guard 5 M2: P, R and the existing key never reach argv, env, the state root or stdout.
func (v *env) secretScan(P, R []byte) {
	v.t.Helper()
	forms := func(b []byte) []string {
		return []string{string(b), hex.EncodeToString(b), base64.StdEncoding.EncodeToString(b)}
	}
	var hay []string
	hay = append(hay, v.stub.Dump(), v.out.String())
	filepath.WalkDir(v.e.Store.Dir, func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			raw, _ := os.ReadFile(p)
			hay = append(hay, string(raw))
		}
		return nil
	})
	if len(hay) < 4 {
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

// Guard 4 M2: a presence rc other than 0/2 after the escrow aborts before any add.
func TestUnclassifiedPresenceAbortsBind(t *testing.T) {
	v := setup(t)
	v.worker.Hook = func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path == "/v1/release" {
			v.stub.SetPresentRC(t, 1)
		}
		return 0, "", false
	}
	err := v.e.Run()
	if err == nil || err.Exit() != 16 {
		t.Fatalf("got %v, want exit 16", err)
	}
	if len(addLines(v.stub.Calls())) != 0 || v.out.Len() != 0 {
		t.Fatal("luksAddKey ran or an emission printed after an unclassified rc")
	}
}

// Step 2: a wrong existing key spends nothing.
func TestWrongExistingKeySpendsNothing(t *testing.T) {
	v := setup(t)
	v.e.Existing = append(append([]byte{}, existing...), '\n')
	err := v.e.Run()
	if err == nil || err.Exit() != 16 || len(v.worker.Requests()) != 0 {
		t.Fatalf("got %v with %d requests", err, len(v.worker.Requests()))
	}
}

// Guard 4 M4: an add that "succeeds" without adding fails verification.
func TestAddWithoutEffectFailsVerify(t *testing.T) {
	v := setup(t)
	v.stub.SetAddNoop(t)
	err := v.e.Run()
	if err == nil || err.Exit() != 16 || err.Reason != "verify" {
		t.Fatalf("got %v", err)
	}
	if v.out.Len() != 0 {
		t.Fatal("emission printed")
	}
	if _, serr := v.e.Store.LoadEnrolled(); !os.IsNotExist(serr) {
		t.Fatal("enrolled.json written after a failed verify")
	}
	// R is escrowed, so the tmpfs pending file stays for the resume.
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("pending %v %v", p, perr)
	}
}

// AC8 / D3: a second run sends nothing, runs no cryptsetup verb, prints the same line.
func TestRerunReprintsWithoutRequest(t *testing.T) {
	v := setup(t)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	first := v.out.String()
	reqs, calls := len(v.worker.Requests()), len(v.stub.Calls())
	v.out.Reset()
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
	}
	if v.out.String() != first || len(v.worker.Requests()) != reqs || len(v.stub.Calls()) != calls {
		t.Fatal("re-run was not idempotent")
	}
}

// AC9: phase=enrolled skips the POST and continues at the release.
func TestResumeEnrolledSkipsPost(t *testing.T) {
	v := setup(t)
	fail := true
	v.worker.Hook = func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if path == "/v1/release" && fail {
			return 503, `{"error":"unavailable"}`, true
		}
		return 0, "", false
	}
	err := v.e.Run()
	if err == nil || err.Exit() != 13 {
		t.Fatalf("got %v, want 13", err)
	}
	if p, perr := v.e.loadPending(); perr != nil || p.Phase != PhaseEnrolled {
		t.Fatalf("pending %v %v", p, perr)
	}
	fail = false
	fc := &testkw.FakeClock{T: time.Now()}
	v.e.Client = &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: fc.T.Add(time.Minute)}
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

// Test Scenario 7: no_window until the deadline → exit 15, R discarded.
func TestNoWindowUntilDeadline(t *testing.T) {
	v := setup(t)
	v.worker.Window = false
	err := v.e.Run()
	if err == nil || err.Exit() != 15 {
		t.Fatalf("got %v, want 15", err)
	}
	if _, perr := os.Stat(filepath.Join(v.e.RunDir, pendingName)); !os.IsNotExist(perr) {
		t.Fatal("pending R kept after a failure before escrow")
	}
	if n := v.worker.Count("/v1/enroll"); n < 5 {
		t.Fatalf("only %d attempts", n)
	}
	if len(addLines(v.stub.Calls())) != 0 {
		t.Fatal("a key was added without an escrow")
	}
}

func TestDamagedPendingIsReplaced(t *testing.T) {
	v := setup(t)
	os.MkdirAll(v.e.RunDir, 0o700)
	os.WriteFile(filepath.Join(v.e.RunDir, pendingName), []byte("{"), 0o600)
	if err := v.e.Run(); err != nil {
		t.Fatal(err)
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
