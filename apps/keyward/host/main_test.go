package main

import (
	"bytes"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"filippo.io/age"

	"soleur/keyward-host/internal/testkw"
	"soleur/keyward-host/internal/wire"
)

var existingKey = []byte("existing-doppler-key-for-tests-0123456789abcdef0123456789abcdef")

type harness struct {
	t        *testing.T
	worker   *testkw.Worker
	stub     *testkw.Stub
	order    []string
	deadline time.Duration
	root     string
}

func newHarness(t *testing.T, recipient []byte) *harness {
	h := &harness{t: t, worker: testkw.NewWorker(), stub: testkw.NewStub(t, existingKey), root: t.TempDir()}
	h.worker.Window = true
	p := testkw.DefaultPKI(t)
	s := testkw.StartHTTP(t, p, []tls.CurveID{tls.X25519MLKEM768}, h.worker.ServeHTTP)
	t.Cleanup(wire.SetTestTarget(s.Addr, p.Pool, time.Time{}, 2*time.Second))
	withSeams(t, seams{
		recipient: recipient,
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
	return h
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

func (h *harness) run(stdin []byte, args ...string) (int, string, string) {
	var out, errb bytes.Buffer
	rc := run(args, []string{"PATH=/usr/bin", "HOME=/root"}, &orderReader{h, bytes.NewReader(stdin)}, &out, &errb)
	return rc, out.String(), errb.String()
}

func hybridRecipient(t *testing.T) []byte {
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	return []byte(id.Recipient().String() + "\n")
}

func testRecipient(t *testing.T) []byte {
	raw, err := os.ReadFile("testdata/recipient-test.txt")
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

// AC3 + AC11c: each refused variable, in any case, exits 2 naming it and not its value.
func TestRefusedEnvironment(t *testing.T) {
	for _, kv := range []string{"GODEBUG=tlsmlkem=0", "GOTRACEBACK=crash", "HTTPS_PROXY=http://p:1", "https_proxy=http://p:2",
		"HTTP_PROXY=x", "ALL_PROXY=x", "SSL_CERT_FILE=/tmp/ca", "SSL_CERT_DIR=/tmp", "SSLKEYLOGFILE=/tmp/k"} {
		var out, errb bytes.Buffer
		rc := run([]string{"info"}, []string{"PATH=/usr/bin", kv}, strings.NewReader(""), &out, &errb)
		name, value, _ := strings.Cut(kv, "=")
		if rc != 2 || !strings.Contains(errb.String(), "var="+strings.ToUpper(name)) || strings.Contains(errb.String(), value) || out.Len() != 0 {
			t.Fatalf("%s: rc=%d stderr=%q", kv, rc, errb.String())
		}
	}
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
			h := newHarness(t, tc.slot)
			rc, out, _ := h.run(nil, "info")
			var got map[string]any
			if rc != 0 || json.Unmarshal([]byte(out), &got) != nil {
				t.Fatalf("rc=%d out=%q", rc, out)
			}
			if got["recipient_present"] != tc.present || got["check_build"] != tc.check || (got["recipient_sha256"] != "") != tc.sumNonEmpty {
				t.Fatalf("info %v", got)
			}
			if got["origin"] != wire.Origin || got["suite"] != "ed25519" {
				t.Fatalf("info %v", got)
			}
			if len(h.order) != 0 {
				t.Fatal("info hardened or read stdin")
			}
		})
	}
}

// The test recipient's sha in the deny list matches the testdata file.
func TestTestRecipientDenyList(t *testing.T) {
	ri := inspectRecipient(testRecipient(t))
	if ri.sha256 != testRecipientSHA256 || !ri.checkOnly {
		t.Fatalf("deny-list sha %s != testdata %s", testRecipientSHA256, ri.sha256)
	}
	for _, bad := range [][]byte{
		append(testRecipient(t), '\n'),
		append([]byte(" "), testRecipient(t)...),
		[]byte(strings.Replace(string(testRecipient(t)), "age1pq1", "age1", 1)),
	} {
		if inspectRecipient(bad).problem != "malformed" {
			t.Fatalf("slot %q accepted", bad[:12])
		}
	}
}

// AC7 + Test Scenario 12: empty, malformed and test slots refuse enroll with exit 17, before stdin.
func TestEnrollRefusesUnusableSlot(t *testing.T) {
	for name, slot := range map[string][]byte{"empty": nil, "malformed": []byte("age1pq1x"), "test": testRecipient(t)} {
		t.Run(name, func(t *testing.T) {
			h := newHarness(t, slot)
			rc, out, errb := h.run(existingKey, "enroll", "--label", "prd", "--device", testkw.StubDevice)
			if rc != 17 || out != "" || !strings.Contains(errb, "class=recipient") {
				t.Fatalf("rc=%d err=%q", rc, errb)
			}
			if len(h.worker.Requests()) != 0 || len(h.stub.Calls()) != 0 {
				t.Fatal("work done with an unusable recipient")
			}
		})
	}
}

// AC8 end to end through run(); AC11c: harden precedes the stdin read.
func TestEnrollEndToEnd(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	rc, out, errb := h.run(existingKey, "enroll", "--label", "prd", "--device", testkw.StubDevice)
	if rc != 0 {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
	if len(strings.Split(strings.TrimSpace(out), "\n")) != 1 || !strings.HasPrefix(out, `{"event":"keyward_enroll","label":"prd","host_key_fp":"`) {
		t.Fatalf("stdout %q", out)
	}
	if strings.Join(h.order, ",") != "harden,stdin" {
		t.Fatalf("order %v, want harden before stdin", h.order)
	}
	if h.deadline != 1500*time.Second {
		t.Fatalf("enroll deadline %v", h.deadline)
	}
	// unlock after enrollment: the default deadline is 180 s and the volume opens.
	rc, _, errb = h.run(nil, "unlock", "--label", "prd", "--device", testkw.StubDevice)
	if rc != 0 || !h.stub.Mapped("git-data") || h.deadline != 180*time.Second {
		t.Fatalf("unlock rc=%d stderr=%q deadline=%v", rc, errb, h.deadline)
	}
}

func TestUnlockExitCodes(t *testing.T) {
	h := newHarness(t, nil)
	rc, _, errb := h.run(nil, "unlock", "--label", "prd", "--device", testkw.StubDevice)
	if rc != 19 || errb != "keyward-host: class=unenrolled reason=enrolled_json status=0 op=release\n" {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
	os.MkdirAll(filepath.Join(h.root, "var-lib-keyward"), 0o700)
	os.WriteFile(filepath.Join(h.root, "var-lib-keyward", "enrolled.json"), []byte("{"), 0o600)
	if rc, _, _ := h.run(nil, "unlock", "--label", "prd", "--device", testkw.StubDevice); rc != 18 {
		t.Fatalf("damaged enrolled.json: rc=%d, want 18", rc)
	}
	if len(h.worker.Requests()) != 0 {
		t.Fatal("a request was sent")
	}
}

func TestUsageErrors(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	for _, args := range [][]string{
		{}, {"bogus"}, {"enroll"}, {"enroll", "--label", "PRD", "--device", "/dev/x"},
		{"enroll", "--label", "prd", "--device", "dev/x"}, {"enroll", "--label", "prd", "--device", "/dev/../x"},
		{"unlock", "--label", "prd", "--device", "/dev/x", "--name", "a/b"}, {"unlock", "--label", "prd", "--device", "/dev/x", "extra"},
	} {
		if rc, _, _ := h.run(existingKey, args...); rc != 2 {
			t.Fatalf("%v: rc=%d, want 2", args, rc)
		}
	}
	if rc, _, _ := h.run(nil, "enroll", "--label", "prd", "--device", testkw.StubDevice); rc != 2 {
		t.Fatal("empty stdin accepted")
	}
}

func TestHardenFailureRefuses(t *testing.T) {
	h := newHarness(t, hybridRecipient(t))
	harden = func() error { return errors.New("mlockall: ENOMEM") }
	rc, _, errb := h.run(existingKey, "enroll", "--label", "prd", "--device", testkw.StubDevice)
	if rc != 2 || !strings.Contains(errb, "reason=harden") || strings.Contains(errb, "ENOMEM") {
		t.Fatalf("rc=%d stderr=%q", rc, errb)
	}
}

func TestSwapWarning(t *testing.T) {
	h := newHarness(t, nil)
	os.WriteFile(filepath.Join(h.root, "swaps"), []byte("Filename Type Size Used Priority\n/swapfile file 1 0 -2\n"), 0o600)
	_, _, errb := h.run(nil, "unlock", "--label", "prd", "--device", testkw.StubDevice)
	if !strings.HasPrefix(errb, "keyward-host: class=warn reason=swap_present status=0 op=unlock\n") {
		t.Fatalf("stderr %q", errb)
	}
}
