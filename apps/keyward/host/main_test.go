package main

import (
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"io"
	"io/fs"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"testing"
	"time"

	"filippo.io/age"
	"filippo.io/age/armor"

	"soleur/keyward-host/internal/enroll"
	"soleur/keyward-host/internal/testkw"
	"soleur/keyward-host/internal/unlock"
	"soleur/keyward-host/internal/wire"
)

var existingKey = []byte("existing-doppler-key-for-tests-0123456789abcdef0123456789abcdef")

const usageLine = "usage: keyward-host info | enroll --label L --device DEV | unlock --label L --device DEV [--name git-data]\n"

type harness struct {
	t        *testing.T
	worker   *testkw.Worker
	stub     *testkw.Stub
	pki      *testkw.PKI
	addr     string
	order    []string
	deadline time.Duration
	root     string
	scanTmp  string
}

func newHarness(t *testing.T, recipient []byte) *harness {
	h := &harness{t: t, worker: testkw.NewWorker(), stub: testkw.NewStub(t, existingKey), root: t.TempDir()}
	h.scanTmp = t.TempDir()
	t.Setenv("TMPDIR", h.scanTmp)
	h.worker.Window = true
	h.pki = testkw.DefaultPKI(t)
	s := testkw.StartHTTP(t, h.pki, []tls.CurveID{tls.X25519MLKEM768}, h.worker.ServeHTTP)
	h.addr = s.Addr
	t.Cleanup(wire.SetTestTarget(s.Addr, h.pki.Pool, 2*time.Second))
	withSeams(t, seams{
		recipient: string(recipient),
		harden:    func() error { h.order = append(h.order, "harden"); return nil },
		client: func(d time.Duration) *wire.Client {
			h.deadline = d
			fc := &testkw.FakeClock{T: time.Now()}
			return &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: fc.T.Add(d)}
		},
		stateDir:  filepath.Join(h.root, "var-lib-keyward"),
		runDir:    filepath.Join(h.root, "run-keyward"),
		mapperDir: filepath.Join(h.root, "mapper"),
		cs:        h.stub.Path,
		bootID:    func() (string, error) { return "boot-1", nil },
		swaps:     filepath.Join(h.root, "swaps"),
	})
	os.MkdirAll(filepath.Join(h.root, "mapper"), 0o700)
	h.setSwaps("Filename\t\t\t\tType\t\tSize\t\tUsed\t\tPriority\n")
	return h
}

func (h *harness) setSwaps(s string) {
	if err := os.WriteFile(filepath.Join(h.root, "swaps"), []byte(s), 0o600); err != nil {
		h.t.Fatal(err)
	}
}

// orderReader records when stdin is first read.
type orderReader struct {
	h *harness
	r io.Reader
}

func (o *orderReader) Read(p []byte) (int, error) {
	if n := len(o.h.order); n == 0 || o.h.order[n-1] != "stdin" {
		o.h.order = append(o.h.order, "stdin")
	}
	return o.r.Read(p)
}

func (h *harness) runEnv(environ []string, stdin []byte, args ...string) (int, string, string) {
	var out, errb bytes.Buffer
	rc := run(args, environ, &orderReader{h, bytes.NewReader(stdin)}, &out, &errb)
	return rc, out.String(), errb.String()
}

func (h *harness) run(stdin []byte, args ...string) (int, string, string) {
	return h.runEnv([]string{"PATH=/usr/bin", "HOME=/root"}, stdin, args...)
}

func hybridIdentity(t *testing.T) (*age.HybridIdentity, []byte) {
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	return id, []byte(id.Recipient().String() + "\n")
}

func hybridRecipient(t *testing.T) []byte {
	_, r := hybridIdentity(t)
	return r
}

func testRecipient(t *testing.T) []byte {
	raw, err := os.ReadFile("testdata/recipient-test.txt")
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

var enrollArgs = []string{"enroll", "--label", "prd", "--device", testkw.StubDevice}
var unlockArgs = []string{"unlock", "--label", "prd", "--device", testkw.StubDevice}

// AC3 + R-5: GODEBUG, GOTRACEBACK and SSLKEYLOGFILE, in any case, exit 2 naming
// the variable and not its value.
func TestRefusedEnvironment(t *testing.T) {
	for _, kv := range []string{"GODEBUG=tlsmlkem=0", "GOTRACEBACK=crash", "godebug=tlsmlkem=0", "SSLKEYLOGFILE=/tmp/k", "SslKeyLogFile=/tmp/k"} {
		var out, errb bytes.Buffer
		rc := run([]string{"info"}, []string{"PATH=/usr/bin", kv}, strings.NewReader(""), &out, &errb)
		name, _, _ := strings.Cut(kv, "=")
		want := "keyward-host: class=usage reason=env status=0 op=info var=" + strings.ToUpper(name) + "\n"
		if rc != 2 || errb.String() != want || out.Len() != 0 {
			t.Fatalf("%s: rc=%d stderr=%q", kv, rc, errb.String())
		}
	}
	for _, kv := range []string{"HTTPS_PROXY=http://p:1", "SSL_CERT_FILE=/tmp/ca", "SSL_CERT_DIR=/tmp", "ALL_PROXY=x"} {
		var out, errb bytes.Buffer
		if rc := run([]string{"info"}, []string{kv}, strings.NewReader(""), &out, &errb); rc != 0 {
			t.Fatalf("%s refused (rc=%d %q): R-5 narrowed the set", kv, rc, errb.String())
		}
	}
}

// R-5: proxy and CA variables are inert. With them set in the real process
// environment the client still dials the server directly, and a CA named by
// SSL_CERT_FILE/SSL_CERT_DIR is not trusted.
func TestProxyAndCertEnvAreInert(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	caDir := t.TempDir()
	caFile := filepath.Join(caDir, "ca.pem")
	os.WriteFile(caFile, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: h.pki.CA.Raw}), 0o600)
	env := []string{"HTTPS_PROXY=http://127.0.0.1:1", "HTTP_PROXY=http://127.0.0.1:1", "ALL_PROXY=socks5://127.0.0.1:1",
		"https_proxy=http://127.0.0.1:1", "SSL_CERT_FILE=" + caFile, "SSL_CERT_DIR=" + caDir}
	for _, kv := range env {
		k, v, _ := strings.Cut(kv, "=")
		t.Setenv(k, v)
	}
	if rc, _, errb := h.runEnv(env, existingKey, enrollArgs...); rc != 0 {
		t.Fatalf("enroll with proxy env: rc=%d %q", rc, errb)
	}
	if len(h.worker.Requests()) == 0 {
		t.Fatal("no request reached the server")
	}
	// The embedded (here: test-configured) pool is the only trust: with it
	// emptied, the CA in SSL_CERT_FILE does not rescue the handshake.
	restore := wire.SetTestTarget(h.addr, x509.NewCertPool(), 2*time.Second)
	rc, _, errb := h.runEnv(env, nil, unlockArgs...)
	restore()
	if rc != 11 || !strings.HasSuffix(errb, "keyward-host: class=tls_cert reason=x509 status=0 op=unlock\n") {
		t.Fatalf("SSL_CERT_FILE trusted? rc=%d stderr=%q", rc, errb)
	}
}

type infoOut struct {
	Version          string    `json:"version"`
	Go               string    `json:"go"`
	Origin           string    `json:"origin"`
	Suite            string    `json:"suite"`
	RecipientSHA256  string    `json:"recipient_sha256"`
	RecipientPresent bool      `json:"recipient_present"`
	CheckBuild       bool      `json:"check_build"`
	Enrolled         *enrolled `json:"enrolled"`
	Counter          uint64    `json:"counter"`
	Pending          bool      `json:"pending"`
	EnrollPhase      string    `json:"enroll_pending_phase"`
	EnrollLabel      string    `json:"enroll_pending_label"`
	EnrollRecipient  string    `json:"enroll_pending_recipient_sha256"`
	StateError       string    `json:"state_error"`
}

// pendingFile has enroll.Pending's fields and json tags in the file's order.
// enroll.Pending refuses json.Marshal (X2), so tests write pending files from it.
type pendingFile struct {
	Phase           string `json:"phase"`
	Label           string `json:"label"`
	RecipientSHA256 string `json:"recipient_sha256"`
	HostKeyFP       string `json:"host_key_fp"`
	R               []byte `json:"r_b64"`
	AgeR            string `json:"age_r"`
	RSHA256         string `json:"r_sha256"`
	Body            string `json:"body"`
	Sig             string `json:"sig"`
}

func (p pendingFile) raw() []byte {
	raw, err := json.Marshal(p)
	if err != nil {
		panic(err)
	}
	return raw
}

// swapPendingFile is a well-formed pending file with a synthetic R.
func swapPendingFile(phase string) pendingFile {
	R := bytes.Repeat([]byte{0x5A}, 32)
	return pendingFile{Phase: phase, Label: "prd", RecipientSHA256: strings.Repeat("c", 64), HostKeyFP: "0123456789abcdef",
		R: R, AgeR: "a", RSHA256: wire.SHA256Hex(R), Body: "{}", Sig: "s"}
}

type enrolled struct {
	Label      string `json:"label"`
	HostKeyFP  string `json:"host_key_fp"`
	RSHA256    string `json:"r_sha256"`
	AgeRSHA256 string `json:"age_r_sha256"`
	KekVersion int    `json:"kek_version"`
}

func (h *harness) info() infoOut {
	h.t.Helper()
	rc, out, errb := h.run(nil, "info")
	var got infoOut
	dec := json.NewDecoder(strings.NewReader(out))
	dec.DisallowUnknownFields()
	if rc != 0 || errb != "" || dec.Decode(&got) != nil || strings.Count(out, "\n") != 1 {
		h.t.Fatalf("info rc=%d out=%q err=%q", rc, out, errb)
	}
	if len(h.order) != 0 {
		h.t.Fatal("info hardened or read stdin")
	}
	return got
}

func TestInfo(t *testing.T) {
	for name, tc := range map[string]struct {
		slot           []byte
		present, check bool
		sumNonEmpty    bool
	}{
		"empty":     {nil, false, false, false},
		"test":      {testRecipient(t), true, true, true},
		"real":      {hybridRecipient(t), true, false, true},
		"malformed": {[]byte("age1pq1zzz\n"), false, false, true},
	} {
		t.Run(name, func(t *testing.T) {
			got := newHarness(t, tc.slot).info()
			if got.RecipientPresent != tc.present || got.CheckBuild != tc.check || (got.RecipientSHA256 != "") != tc.sumNonEmpty {
				t.Fatalf("info %+v", got)
			}
			if got.Origin != wire.Origin || got.Suite != "ed25519" {
				t.Fatalf("info %+v", got)
			}
			if got.Enrolled != nil || got.Counter != 0 || got.Pending || got.EnrollPhase != "absent" || got.StateError != "" {
				t.Fatalf("fresh host state %+v", got)
			}
		})
	}
}

// U7: info reports the host's state, read-only and without any secret.
func TestInfoHostState(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	if rc, _, errb := h.run(existingKey, enrollArgs...); rc != 0 {
		t.Fatalf("enroll rc=%d %q", rc, errb)
	}
	h.order = nil
	got := h.info()
	if got.Enrolled == nil || got.Enrolled.Label != "prd" || len(got.Enrolled.RSHA256) != 64 || got.Enrolled.KekVersion != 1 ||
		got.Counter != 1 || got.Pending || got.EnrollPhase != "absent" || got.StateError != "" {
		t.Fatalf("enrolled host state %+v", got)
	}
	// A pending tmpfs file (it holds R) is reported by phase, label and
	// recipient_sha256, read from the bytes before R (n3).
	R := bytes.Repeat([]byte{0xA5}, 32)
	runDir := filepath.Join(h.root, "run-keyward")
	pend := pendingFile{Phase: enroll.PhasePosted, Label: "rehearsal", RecipientSHA256: strings.Repeat("c", 64), R: R}.raw()
	os.WriteFile(filepath.Join(runDir, "enroll-pending.json"), pend, 0o600)
	rc, out, _ := h.run(nil, "info")
	if rc != 0 || !strings.Contains(out, `"enroll_pending_phase":"posted","enroll_pending_label":"rehearsal","enroll_pending_recipient_sha256":"`+strings.Repeat("c", 64)+`"`) ||
		strings.Contains(out, base64.StdEncoding.EncodeToString(R)) || strings.Contains(out, hex.EncodeToString(R)) {
		t.Fatalf("info with a pending file: %q", out)
	}
	// A1: a pending file that does not start with a known phase is "damaged",
	// one that cannot be read is "unreadable"; neither sets state_error, which
	// is for the files under /var/lib/keyward only.
	pendPath := filepath.Join(runDir, "enroll-pending.json")
	os.WriteFile(pendPath, []byte("{"), 0o600)
	if got := h.info(); got.EnrollPhase != "damaged" || got.StateError != "" {
		t.Fatalf("damaged pending: %+v", got)
	}
	os.Remove(pendPath)
	os.Mkdir(pendPath, 0o700) // a read error that is not "absent"
	if got := h.info(); got.EnrollPhase != "unreadable" || got.StateError != "" {
		t.Fatalf("unreadable pending: %+v", got)
	}
	os.Remove(pendPath)
	// n2: a run dir this user may not read is "permission", as state_error.
	if os.Geteuid() != 0 { // root reads through any mode
		os.WriteFile(pendPath, pend, 0o600)
		os.Chmod(runDir, 0)
		got := h.info()
		os.Chmod(runDir, 0o700)
		os.Remove(pendPath)
		if got.EnrollPhase != "permission" || got.EnrollLabel != "" || got.StateError != "" {
			t.Fatalf("run dir not readable: %+v", got)
		}
	}
	stateJSON := filepath.Join(h.root, "var-lib-keyward", "state.json")
	os.WriteFile(stateJSON, []byte("{"), 0o600)
	if got := h.info(); got.StateError != "damaged" {
		t.Fatalf("damaged state.json: %+v", got)
	}
	os.Remove(stateJSON)
	os.Mkdir(stateJSON, 0o700) // read error that is not "absent" or "unparseable"
	if got := h.info(); got.StateError != "io" {
		t.Fatalf("unreadable state.json: %+v", got)
	}
	os.Remove(stateJSON)
	if os.Geteuid() != 0 { // root reads through any mode
		dir := filepath.Join(h.root, "var-lib-keyward")
		os.Chmod(dir, 0)
		got := h.info()
		os.Chmod(dir, 0o700)
		if got.StateError != "permission" || got.Enrolled != nil {
			t.Fatalf("state dir not readable: %+v", got)
		}
	}
}

// The test recipient's sha in the deny list matches the testdata file.
func TestTestRecipientDenyList(t *testing.T) {
	ri := inspectRecipient(string(testRecipient(t)))
	if ri.sha256 != testRecipientSHA256 || !ri.checkOnly {
		t.Fatalf("deny-list sha %s != testdata %s", testRecipientSHA256, ri.sha256)
	}
	for _, bad := range [][]byte{
		append(testRecipient(t), '\n'),
		append([]byte(" "), testRecipient(t)...),
		[]byte(strings.Replace(string(testRecipient(t)), "age1pq1", "age1", 1)),
	} {
		if inspectRecipient(string(bad)).problem != "malformed" {
			t.Fatalf("slot %q accepted", bad[:12])
		}
	}
	if ri := inspectRecipient(string(hybridRecipient(t))); ri.problem != "" || ri.recipient == nil {
		t.Fatalf("real recipient: problem %q, parsed %v", ri.problem, ri.recipient != nil)
	}
}

// AC7 + Test Scenario 12: empty, malformed and test slots refuse enroll with exit 17, before stdin.
func TestEnrollRefusesUnusableSlot(t *testing.T) {
	for name, tc := range map[string]struct {
		slot   []byte
		reason string
	}{"empty": {nil, "absent"}, "malformed": {[]byte("age1pq1x"), "malformed"}, "test": {testRecipient(t), "test_recipient"}} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t, tc.slot)
			rc, out, errb := h.run(existingKey, enrollArgs...)
			if rc != 17 || out != "" || errb != "keyward-host: class=recipient reason="+tc.reason+" status=0 op=enroll\n" {
				t.Fatalf("rc=%d err=%q", rc, errb)
			}
			if len(h.worker.Requests()) != 0 || len(h.stub.Calls()) != 0 || len(h.order) != 0 {
				t.Fatal("work done with an unusable recipient")
			}
		})
	}
}

// R-1 as amended by R-9: enroll refuses with any swap listed, or /proc/swaps
// unreadable: exit 2 reason=swap, after harden (the pending parse reads R) and
// before stdin. A phase=posted or damaged pending R is deleted
// (pending_discarded); a phase=enrolled one may be in a keyslot and is kept
// (pending_kept). enroll's TestRefuseSwapPending covers the lock wait.
func TestEnrollRefusesWithSwap(t *testing.T) {
	posted, enrolled := swapPendingFile(enroll.PhasePosted).raw(), swapPendingFile(enroll.PhaseEnrolled).raw()
	noRecipient := swapPendingFile(enroll.PhaseEnrolled)
	noRecipient.RecipientSHA256 = ""
	swapLine := "keyward-host: class=usage reason=swap status=0 op=enroll\n"
	listed := ptr("Filename Type Size Used Priority\n/swapfile file 1048572 0 -2\n")
	for name, tc := range map[string]struct {
		swaps   *string
		pending []byte
		warn    string
		kept    bool
		before  func(t *testing.T, h *harness, runDir string)
	}{
		"run dir refused, posted": {listed, posted, "pending_kept", true, func(t *testing.T, h *harness, runDir string) {
			os.Chmod(runDir, 0o770) // group-writable: PrivateDir refuses it
		}},
		"stale temp only": {listed, nil, "", false, func(t *testing.T, h *harness, runDir string) {
			os.WriteFile(filepath.Join(runDir, "enroll-pending.json.tmp"), posted, 0o600)
		}},
		"swap listed, no pending": {ptr("Filename Type Size Used Priority\n/swapfile file 1048572 0 -2\n"), nil, "", false, nil},
		"unreadable, posted":      {nil, posted, "pending_discarded", false, nil},
		"swap listed, damaged":    {ptr("Filename Type Size Used Priority\n/dev/zram0 partition 8 0 100\n"), []byte("{"), "pending_discarded", false, nil},
		"swap listed, enrolled":   {ptr("Filename Type Size Used Priority\n/swapfile file 1048572 0 -2\n"), enrolled, "pending_kept", true, nil},
		// R-9 (Rule E): an intact R at phase=enrolled is kept whatever its other fields.
		"swap listed, enrolled without recipient_sha256": {listed, noRecipient.raw(), "pending_kept", true, nil},
	} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t, hybridRecipient(t))
			if tc.swaps == nil {
				os.Remove(filepath.Join(h.root, "swaps"))
			} else {
				h.setSwaps(*tc.swaps)
			}
			runDir := filepath.Join(h.root, "run-keyward")
			os.MkdirAll(runDir, 0o700)
			if tc.pending != nil {
				os.WriteFile(filepath.Join(runDir, "enroll-pending.json"), tc.pending, 0o600)
			}
			if tc.before != nil {
				tc.before(t, h, runDir)
			}
			want := swapLine
			if tc.warn != "" {
				want = "keyward-host: class=warn reason=" + tc.warn + " status=0 op=enroll\n" + swapLine
			}
			rc, out, errb := h.run(existingKey, enrollArgs...)
			if rc != 2 || out != "" || errb != want {
				t.Fatalf("rc=%d out=%q err=%q", rc, out, errb)
			}
			if strings.Join(h.order, ",") != "harden" || len(h.worker.Requests()) != 0 || len(h.stub.Calls()) != 0 {
				t.Fatalf("work done before the swap refusal, or no harden first: order %v", h.order)
			}
			_, err := os.Stat(filepath.Join(runDir, "enroll-pending.json"))
			if (err == nil) != tc.kept {
				t.Fatalf("pending present=%v, want %v", err == nil, tc.kept)
			}
			if _, err := os.Stat(filepath.Join(runDir, "enroll-pending.json.tmp")); err == nil && !tc.kept {
				t.Fatal("the pending temp file (R) was left")
			}
		})
	}
}

func ptr(s string) *string { return &s }

// u1: when harden fails, R is never read. With swap listed or /proc/swaps
// unreadable, the swap refusal still runs on the bytes before R: a posted
// pending, or one that does not start with a known phase, is deleted and
// pending_discarded is printed before the harden line; a phase=enrolled one is
// kept byte for byte (pending_kept). With no swap the file is not touched.
func TestHardenFailureBeforeSwapRefusal(t *testing.T) {
	listed := ptr("Filename Type Size Used Priority\n/swapfile file 1 0 -2\n")
	badR := swapPendingFile(enroll.PhaseEnrolled)
	badR.RSHA256 = strings.Repeat("0", 64) // R not intact: only a parse of R would see it
	hardenLine := "keyward-host: class=usage reason=harden status=0 op=enroll\n"
	for name, tc := range map[string]struct {
		swaps   *string
		pending []byte
		warn    string
		kept    bool
	}{
		"swap listed, posted":                 {listed, swapPendingFile(enroll.PhasePosted).raw(), "pending_discarded", false},
		"swaps unreadable, posted":            {nil, swapPendingFile(enroll.PhasePosted).raw(), "pending_discarded", false},
		"swap listed, damaged":                {listed, []byte("{"), "pending_discarded", false},
		"swap listed, enrolled":               {listed, swapPendingFile(enroll.PhaseEnrolled).raw(), "pending_kept", true},
		"swap listed, enrolled, R not intact": {listed, badR.raw(), "pending_kept", true},
		"no swap, posted":                     {ptr("Filename Type Size Used Priority\n"), swapPendingFile(enroll.PhasePosted).raw(), "", true},
		"no swap, damaged":                    {ptr("Filename Type Size Used Priority\n"), []byte("{"), "", true},
	} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t, hybridRecipient(t))
			if tc.swaps == nil {
				os.Remove(filepath.Join(h.root, "swaps"))
			} else {
				h.setSwaps(*tc.swaps)
			}
			harden = func() error { return errors.New("mlockall: ENOMEM") }
			runDir := filepath.Join(h.root, "run-keyward")
			os.MkdirAll(runDir, 0o700)
			path := filepath.Join(runDir, "enroll-pending.json")
			os.WriteFile(path, tc.pending, 0o600)
			want := hardenLine
			if tc.warn != "" {
				want = "keyward-host: class=warn reason=" + tc.warn + " status=0 op=enroll\n" + hardenLine
			}
			rc, out, errb := h.run(existingKey, enrollArgs...)
			if rc != 2 || out != "" || errb != want {
				t.Fatalf("rc=%d out=%q stderr=%q, want %q", rc, out, errb, want)
			}
			got, err := os.ReadFile(path)
			if tc.kept && !bytes.Equal(got, tc.pending) {
				t.Fatalf("pending changed or deleted: %v", err)
			}
			if !tc.kept && err == nil {
				t.Fatal("pending kept")
			}
			if len(h.order) != 0 || len(h.worker.Requests()) != 0 {
				t.Fatalf("stdin read or a request sent: %v", h.order)
			}
		})
	}
}

// D1 through run(): main passes the parsed slot recipient and enroll hashes it
// as info hashes the slot, so a pending escrowed under another recipient is
// refused (exit 2, pending_recipient) and kept.
func TestEnrollRefusesPendingForOtherRecipient(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	h.worker.Window = false
	if rc, _, errb := h.run(existingKey, enrollArgs...); rc != 15 {
		t.Fatalf("first run rc=%d %q", rc, errb)
	}
	// D1/x1: the pending records the recipient it was encrypted to, hashed as
	// info hashes the slot, and info shows both without reading R.
	h.order = nil
	got := h.info()
	if got.EnrollPhase != "posted" || got.EnrollLabel != "prd" || got.EnrollRecipient != got.RecipientSHA256 || len(got.RecipientSHA256) != 64 {
		t.Fatalf("pending recipient_sha256 %q, info recipient_sha256 %q", got.EnrollRecipient, got.RecipientSHA256)
	}
	var file pendingFile
	raw, _ := os.ReadFile(filepath.Join(h.root, "run-keyward", "enroll-pending.json"))
	if err := json.Unmarshal(raw, &file); err != nil || file.RecipientSHA256 != got.RecipientSHA256 {
		t.Fatalf("pending file recipient_sha256 %q, info %q (%v)", file.RecipientSHA256, got.RecipientSHA256, err)
	}
	clear(file.R)
	clear(raw)
	recipientSlot = string(hybridRecipient(t)) // the binary now carries another recipient
	h.worker.Window = true
	rc, out, errb := h.run(existingKey, enrollArgs...)
	if rc != 2 || out != "" || errb != "keyward-host: class=usage reason=pending_recipient status=0 op=enroll\n" {
		t.Fatalf("rc=%d out=%q err=%q", rc, out, errb)
	}
	if _, err := os.Stat(filepath.Join(h.root, "run-keyward", "enroll-pending.json")); err != nil {
		t.Fatal("the pending file was not kept")
	}
}

// R-10: the cap is inclusive; --deadline 1800s enrolls.
func TestEnrollDeadlineCapAccepts(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	rc, _, errb := h.run(existingKey, append(append([]string(nil), enrollArgs...), "--deadline", "1800s")...)
	if rc != 0 || h.deadline != 1800*time.Second {
		t.Fatalf("rc=%d deadline=%v stderr=%q", rc, h.deadline, errb)
	}
}

// Swap on unlock is a warning only, printed before the outcome line.
func TestSwapWarning(t *testing.T) {
	h := newHarness(t, nil)
	h.setSwaps("Filename Type Size Used Priority\n/swapfile file 1 0 -2\n")
	_, _, errb := h.run(nil, unlockArgs...)
	want := "keyward-host: class=warn reason=swap_present status=0 op=unlock\n" +
		"keyward-host: class=unenrolled reason=enrolled_json status=0 op=unlock\n"
	if errb != want {
		t.Fatalf("stderr %q", errb)
	}
}

// AC8 end to end through run(); AC11c: harden precedes the stdin read; U6, U10,
// U20: the stdout lines, and no secret anywhere it could land.
func TestEnrollEndToEnd(t *testing.T) {
	id, rcp := hybridIdentity(t)
	h := newHarness(t, rcp)
	rc, out, errb := h.run(existingKey, enrollArgs...)
	if rc != 0 || errb != "" {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
	lines := strings.Split(strings.TrimSuffix(out, "\n"), "\n")
	if len(lines) != 2 || !strings.HasPrefix(lines[0], `{"event":"keyward_escrow","label":"prd","host_key_fp":"`) ||
		!strings.HasPrefix(lines[1], `{"event":"keyward_enroll","label":"prd","host_key_fp":"`) {
		t.Fatalf("stdout %q", out)
	}
	if strings.Join(h.order, ",") != "harden,stdin" {
		t.Fatalf("order %v, want harden before stdin", h.order)
	}
	if h.deadline != 1500*time.Second {
		t.Fatalf("enroll deadline %v", h.deadline)
	}
	// unlock after enrollment: the default deadline is 180 s and the volume opens.
	rc, uout, uerr := h.run(nil, unlockArgs...)
	if rc != 0 || !h.stub.Mapped("git-data") || h.deadline != 180*time.Second ||
		uout != "keyward-host: class=ok reason=opened status=200 op=unlock\n" || uerr != "" {
		t.Fatalf("unlock rc=%d stdout=%q stderr=%q deadline=%v", rc, uout, uerr, h.deadline)
	}
	h.worker.Requests() // happens-before for the fields below
	r, err := age.Decrypt(armor.NewReader(strings.NewReader(h.worker.AgeR)), id)
	if err != nil {
		t.Fatal(err)
	}
	R, _ := io.ReadAll(r)
	h.secretScan(out+uout, errb+uerr, existingKey, []byte(h.worker.Passphrase), R)
	// D3 reprint (#13890 B-2): a later boot runs enroll with an empty stdin
	// (`</dev/null`); an enrolled host reprints its keyward_enroll line and
	// sends nothing, where an unenrolled one still refuses reason=stdin
	// (TestUsageErrors).
	sent := len(h.worker.Requests())
	if rc, rout, rerr := h.run(nil, enrollArgs...); rc != 0 || rerr != "" || rout != lines[1]+"\n" || len(h.worker.Requests()) != sent {
		t.Fatalf("reprint: rc=%d stdout=%q stderr=%q sent=%d", rc, rout, rerr, len(h.worker.Requests())-sent)
	}
	// An enrolled host asked to enroll another label with no key refuses
	// label_mismatch (e.Run's D3 check precedes its stdin check) and sends nothing.
	if rc, rout, rerr := h.run(nil, "enroll", "--label", "rehearsal", "--device", testkw.StubDevice); rc != 2 || rout != "" || rerr != "keyward-host: class=usage reason=label_mismatch status=0 op=enroll\n" || len(h.worker.Requests()) != sent {
		t.Fatalf("other-label empty stdin: rc=%d stdout=%q stderr=%q sent=%d", rc, rout, rerr, len(h.worker.Requests())-sent)
	}
	// An open mapper is reported, and nothing is sent.
	os.WriteFile(filepath.Join(h.root, "mapper", "git-data"), nil, 0o600)
	n := len(h.worker.Requests())
	if rc, uout, _ := h.run(nil, unlockArgs...); rc != 0 || uout != "keyward-host: class=ok reason=already_open status=0 op=unlock\n" || len(h.worker.Requests()) != n {
		t.Fatalf("already open: rc=%d %q", rc, uout)
	}
}

// secretScan (Guard 5 M2, U20): no secret in the cryptsetup argv/env dump,
// stdout, stderr, the state root, the run dir or os.TempDir.
func (h *harness) secretScan(stdout, stderr string, secrets ...[]byte) {
	h.t.Helper()
	hay := []string{h.stub.Dump(), stdout, stderr}
	for _, dir := range []string{filepath.Join(h.root, "var-lib-keyward"), filepath.Join(h.root, "run-keyward"), h.scanTmp} {
		filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
			if err == nil && !d.IsDir() {
				raw, _ := os.ReadFile(p)
				hay = append(hay, string(raw))
			}
			return nil
		})
	}
	if len(hay) < 6 {
		h.t.Fatalf("secret scan found too little to scan (%d)", len(hay))
	}
	for _, s := range secrets {
		for _, f := range []string{string(s), hex.EncodeToString(s), base64.StdEncoding.EncodeToString(s)} {
			for _, x := range hay {
				if strings.Contains(x, f) {
					h.t.Fatal("a secret leaked into argv/env/stdout/stderr/state/tmp")
				}
			}
		}
	}
}

// R-8: unlock's cryptsetup open is killed at the unlock deadline + 60 s, so the
// whole run at the default deadline fits 240 s (the reopen unit pins
// --deadline 60s: 120 s, inside `timeout -k 5 130`).
func TestUnlockOpenBound(t *testing.T) {
	newHarness(t, nil)
	c := &common{label: "prd", device: testkw.StubDevice, deadline: defaultUnlockDeadline}
	start := time.Now()
	u := newUnlock(c, "git-data", io.Discard)
	if u.OpenBy.Sub(u.Release.Client.Deadline) != unlock.OpenGrace || unlock.OpenGrace != 60*time.Second {
		t.Fatalf("open bound %v after the release deadline", u.OpenBy.Sub(u.Release.Client.Deadline))
	}
	if total := u.OpenBy.Sub(start); total > 241*time.Second || total < 239*time.Second {
		t.Fatalf("whole run bound %v, want 240 s", total)
	}
}

func TestUnlockExitCodes(t *testing.T) {
	h := newHarness(t, nil)
	rc, out, errb := h.run(nil, unlockArgs...)
	if rc != 19 || out != "" || errb != "keyward-host: class=unenrolled reason=enrolled_json status=0 op=unlock\n" {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
	os.MkdirAll(filepath.Join(h.root, "var-lib-keyward"), 0o700)
	os.WriteFile(filepath.Join(h.root, "var-lib-keyward", "enrolled.json"), []byte("{"), 0o600)
	if rc, _, errb := h.run(nil, unlockArgs...); rc != 18 || errb != "keyward-host: class=state reason=damaged status=0 op=unlock\n" {
		t.Fatalf("damaged enrolled.json: rc=%d %q, want 18", rc, errb)
	}
	if len(h.worker.Requests()) != 0 {
		t.Fatal("a request was sent")
	}
}

func TestUsageErrors(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	for _, args := range [][]string{
		{"enroll"}, {"enroll", "--label", "PRD", "--device", "/dev/x"}, {"enroll", "--label", "staging", "--device", "/dev/x"},
		{"enroll", "--label", "prd", "--device", "dev/x"}, {"enroll", "--label", "prd", "--device", "/dev/../x"},
		{"unlock", "--label", "prd", "--device", "/dev/x", "--name", "a/b"}, {"unlock", "--label", "prd", "--device", "/dev/x", "extra"},
		{"unlock", "--label", "dev", "--device", "/dev/x"},
		{"enroll", "--label", "prd", "--device", "/dev/x", "--deadline", "1801s"}, // R-10: at most windowMaxS (1800s itself: TestEnrollDeadlineCapAccepts)
	} {
		rc, out, errb := h.run(existingKey, args...)
		if rc != 2 || out != "" || errb != "keyward-host: class=usage reason=args status=0 op="+args[0]+"\n" {
			t.Fatalf("%v: rc=%d out=%q err=%q", args, rc, out, errb)
		}
	}
	// An empty stdin on a host not enrolled: e.Run refuses reason=stdin
	// before a host key exists or a request is sent.
	if rc, out, errb := h.run(nil, enrollArgs...); rc != 2 || out != "" || errb != "keyward-host: class=usage reason=stdin status=0 op=enroll\n" || len(h.worker.Requests()) != 0 {
		t.Fatalf("empty stdin accepted: rc=%d out=%q err=%q sent=%d", rc, out, errb, len(h.worker.Requests()))
	}
	if _, err := os.Stat(filepath.Join(h.root, "var-lib-keyward", "host.key")); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("empty stdin created a host key: %v", err)
	}
	if rc, _, _ := h.run(bytes.Repeat([]byte{'k'}, 8193), enrollArgs...); rc != 2 {
		t.Fatal("an 8193-byte key accepted")
	}
	// U9: an unknown or missing command prints the usage on stdout and one class line on stderr.
	for _, args := range [][]string{{}, {"bogus"}} {
		rc, out, errb := h.run(nil, args...)
		if rc != 2 || out != usageLine || errb != "keyward-host: class=usage reason=args status=0 op=none\n" {
			t.Fatalf("%v: rc=%d out=%q err=%q", args, rc, out, errb)
		}
	}
}

// readKey keeps the bytes exactly, up to 8192.
func TestReadKey(t *testing.T) {
	k := append(bytes.Repeat([]byte{'k'}, 8191), '\n')
	got, err := readKey(bytes.NewReader(k))
	if err != nil || !bytes.Equal(got, k) {
		t.Fatalf("8192-byte key: %v", err)
	}
	if _, err := readKey(iotestErr{}); err == nil {
		t.Fatal("a read error accepted")
	}
	// Empty stdin is nil, nil: e.Run decides (D3 reprint or reason=stdin).
	if got, err := readKey(bytes.NewReader(nil)); err != nil || got != nil {
		t.Fatalf("empty stdin: %q %v", got, err)
	}
	if _, err := readKey(bytes.NewReader(bytes.Repeat([]byte{'k'}, 8193))); err == nil {
		t.Fatal("an 8193-byte key accepted")
	}
}

type iotestErr struct{}

func (iotestErr) Read([]byte) (int, error) { return 0, errors.New("EIO") }

func TestHardenFailureRefuses(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	harden = func() error { return errors.New("mlockall: ENOMEM") }
	rc, _, errb := h.run(existingKey, enrollArgs...)
	if rc != 2 || errb != "keyward-host: class=usage reason=harden status=0 op=enroll\n" {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
}

// U12: --label accepts exactly the Worker's LABELS (apps/keyward/worker/src/config.js).
func TestLabelsMatchWorker(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "worker", "src", "config.js"))
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`(?m)^export const LABELS = (\[[^\]\n]*\]);$`).FindSubmatch(raw)
	if m == nil {
		t.Fatal("config.js: no `export const LABELS = [...];` line")
	}
	var worker []string
	if err := json.Unmarshal(m[1], &worker); err != nil {
		t.Fatalf("LABELS %s: %v", m[1], err)
	}
	var host []string
	for l := range hostLabels {
		host = append(host, l)
	}
	sort.Strings(worker)
	sort.Strings(host)
	if strings.Join(worker, ",") != strings.Join(host, ",") {
		t.Fatalf("host labels %v, Worker LABELS %v", host, worker)
	}
}
