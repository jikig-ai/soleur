package unlock_test

import (
	"bytes"
	"crypto/ed25519"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"crypto/tls"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/state"
	"soleur/keyward-host/internal/testkw"
	"soleur/keyward-host/internal/unlock"
	"soleur/keyward-host/internal/wire"
)

type env struct {
	t       *testing.T
	store   state.Store
	key     ed25519.PrivateKey
	worker  *testkw.Worker
	pki     *testkw.PKI
	addr    string
	signs   atomic.Int32
	scanTmp string
}

func setup(t *testing.T) *env {
	e := &env{t: t, store: state.Store{Dir: filepath.Join(t.TempDir(), "keyward")}, worker: testkw.NewWorker(), pki: testkw.DefaultPKI(t)}
	// Anything the code under test writes through os.TempDir lands here and is
	// part of the secret scan.
	e.scanTmp = t.TempDir()
	t.Setenv("TMPDIR", e.scanTmp)
	k, err := e.store.HostKeyOrCreate()
	if err != nil {
		t.Fatal(err)
	}
	e.key = k
	if err := e.store.Save(state.State{}); err != nil {
		t.Fatal(err)
	}
	e.worker.HostPub = wire.HostPub(k.Public().(ed25519.PublicKey))
	s := testkw.StartHTTP(t, e.pki, []tls.CurveID{tls.X25519MLKEM768}, e.worker.ServeHTTP)
	e.addr = s.Addr
	t.Cleanup(wire.SetTestTarget(s.Addr, e.pki.Pool, 2*time.Second))
	return e
}

func (e *env) release(boot string) unlock.Release {
	fc := &testkw.FakeClock{T: time.Now()}
	return unlock.Release{
		Store:  e.store,
		Client: &wire.Client{Now: fc.Now, Sleep: fc.Sleep, Deadline: fc.T.Add(10 * time.Second)},
		Label:  "prd",
		Key:    e.key,
		BootID: func() (string, error) { return boot, nil },
		Sign: func(k ed25519.PrivateKey, p, l string, c uint64, b []byte) (string, error) {
			e.signs.Add(1)
			return wire.Sign(k, p, l, c, b)
		},
	}
}

func (e *env) enroll() {
	e.t.Helper()
	if err := e.store.SaveEnrolled(state.Enrolled{Label: "prd", HostKeyFP: strings.Repeat("a", 16), RSHA256: strings.Repeat("b", 64), AgeRSHA256: strings.Repeat("c", 64), KekVersion: 1}); err != nil {
		e.t.Fatal(err)
	}
}

func (e *env) unlocker(stub *testkw.Stub, warn *bytes.Buffer) unlock.Unlock {
	return unlock.Unlock{Release: e.release("b"), Luks: luks.New(stub.Path), Device: testkw.StubDevice, Name: "git-data", MapperDir: e.t.TempDir(), Warn: warn}
}

// secretScan (Guard 5 M2, U20): P never reaches the cryptsetup argv or env, the
// warn/stderr stream, a state file or a file under os.TempDir.
func (e *env) secretScan(stub *testkw.Stub, stderr string, secrets ...[]byte) {
	e.t.Helper()
	hay := []string{stub.Dump(), stderr}
	if !strings.Contains(stub.Dump(), "ARGV: open --key-file=- "+testkw.StubDevice) {
		e.t.Fatal("secret scan: the stub dump holds no open call, so it scanned nothing")
	}
	for _, dir := range []string{e.store.Dir, e.scanTmp} {
		filepath.WalkDir(dir, func(p string, d fs.DirEntry, err error) error {
			if err == nil && !d.IsDir() {
				raw, _ := os.ReadFile(p)
				hay = append(hay, string(raw))
			}
			return nil
		})
	}
	for _, s := range secrets {
		for _, f := range []string{string(s), hex.EncodeToString(s), base64.StdEncoding.EncodeToString(s)} {
			for _, h := range hay {
				if strings.Contains(h, f) {
					e.t.Fatal("a secret leaked into argv/env/stderr/state/tmp")
				}
			}
		}
	}
}

func workerDir() string {
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "worker")
}

// oracle replays the release requests the server received through the deployed
// policy.js decideRelease (Guard 3 anchor) and returns its decisions.
func oracle(t *testing.T, startCounter uint64, seen []testkw.Seen) []string {
	t.Helper()
	bun, err := exec.LookPath("bun")
	if err != nil {
		if os.Getenv("CI") != "" {
			t.Fatal("bun is required under CI for the policy.js oracle")
		}
		t.Skip("bun not installed")
	}
	type row struct {
		Counter uint64 `json:"counter"`
		Sha     string `json:"sha"`
	}
	var rows []row
	for _, s := range seen {
		if s.Path == "/v1/release" {
			rows = append(rows, row{s.Counter, s.Sha})
		}
	}
	in, _ := json.Marshal(rows)
	script := fmt.Sprintf(`import { decideRelease } from "./src/policy.js";
const meta = { host_pub: "k", has_kek: true, pinned_ipv4: null, last_counter: %d, last_body_sha: null };
const out = [];
for (const r of JSON.parse(process.env.KW_IN)) {
  const d = decideRelease({ meta, sigOk: true, sourceIp: "", counter: r.counter, bodySha: r.sha, control: { global_lock: null } });
  out.push(d.decision === "refuse" ? d.reason : d.decision);
  if (d.decision === "allow") { meta.last_counter = r.counter; meta.last_body_sha = r.sha; }
}
console.log(JSON.stringify(out));`, startCounter)
	cmd := exec.Command(bun, "-e", script)
	cmd.Dir = workerDir()
	cmd.Env = append(os.Environ(), "KW_IN="+string(in))
	out, err := cmd.Output()
	if err != nil {
		t.Fatalf("bun oracle: %v", err)
	}
	var d []string
	json.Unmarshal(out, &d)
	if len(d) != len(rows) {
		t.Fatalf("oracle returned %d decisions for %d requests", len(d), len(rows))
	}
	return d
}

func noCloneEvidence(t *testing.T, seen []testkw.Seen) {
	t.Helper()
	bodies := map[uint64]string{}
	for _, s := range seen {
		if s.Path != "/v1/release" {
			continue
		}
		if b, ok := bodies[s.Counter]; ok && b != s.Body {
			t.Fatalf("counter %d sent with two different bodies", s.Counter)
		}
		bodies[s.Counter] = s.Body
	}
}

func TestReleaseAdvancesAndClears(t *testing.T) {
	e := setup(t)
	for i := 1; i <= 2; i++ {
		rep, werr := e.release("boot-1").Do()
		if werr != nil {
			t.Fatal(werr)
		}
		if string(rep.Passphrase) != e.worker.Passphrase || rep.SaveErr != nil {
			t.Fatalf("passphrase bytes differ or save failed: %v", rep.SaveErr)
		}
		st, _ := e.store.Load()
		if st.Counter != uint64(i) || st.Pending != nil {
			t.Fatalf("state after release %d: %+v", i, st)
		}
	}
	if got := oracle(t, 0, e.worker.Requests()); strings.Join(got, ",") != "allow,allow" {
		t.Fatalf("oracle %v", got)
	}
}

// Guard 3 M2: a lost response is resent with the same bytes, signed once.
func TestLostResponseResendsSameBytes(t *testing.T) {
	e := setup(t)
	e.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if n == 0 {
			return -1, "", true
		}
		return 0, "", false
	})
	if _, werr := e.release("boot-1").Do(); werr != nil {
		t.Fatal(werr)
	}
	seen := e.worker.Requests()
	if len(seen) != 2 || seen[0].Body != seen[1].Body || e.signs.Load() != 1 {
		t.Fatalf("requests %d, signs %d", len(seen), e.signs.Load())
	}
	noCloneEvidence(t, seen)
}

// Guard 3 M5 + B11 (U3: Pending is the guard): after a terminal answer the
// pending request stays, the next attempt resends the same bytes and never
// signs a new counter; success then clears it.
func TestTerminalRefusalKeepsPending(t *testing.T) {
	e := setup(t)
	e.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if n < 2 {
			return 409, `{"error":"refused","reason":"counter"}`, true
		}
		return 0, "", false
	})
	var first *state.Pending
	for i := 0; i < 2; i++ {
		_, werr := e.release(fmt.Sprintf("boot-%d", i)).Do()
		if werr == nil || werr.Exit() != 14 || werr.Line() != "keyward-host: class=terminal reason=counter status=409 op=release" {
			t.Fatalf("attempt %d: %v", i, werr)
		}
		st, _ := e.store.Load()
		if st.Pending == nil || st.Counter != 1 || (first != nil && *st.Pending != *first) {
			t.Fatalf("state %+v", st)
		}
		first = st.Pending
	}
	if _, werr := e.release("boot-9").Do(); werr != nil {
		t.Fatal(werr)
	}
	seen := e.worker.Requests()
	for _, s := range seen {
		if s.Body != seen[0].Body {
			t.Fatal("a new body was sent after a terminal refusal")
		}
	}
	if e.signs.Load() != 1 {
		t.Fatalf("signed %d times", e.signs.Load())
	}
	st, _ := e.store.Load()
	if st.Pending != nil || st.Counter != 1 {
		t.Fatalf("success did not clear pending: %+v", st)
	}
}

// Guard 3 H2: a counter gap is fine (the Worker allows any higher counter).
func TestCounterGapAllowed(t *testing.T) {
	e := setup(t)
	e.store.Save(state.State{Counter: 8})
	e.worker.LastCounter = 5
	if _, werr := e.release("b").Do(); werr != nil {
		t.Fatal(werr)
	}
	if got := oracle(t, 5, e.worker.Requests()); strings.Join(got, ",") != "allow" {
		t.Fatalf("oracle %v", got)
	}
}

// Test Scenario 8: concurrent releases never share a counter.
func TestConcurrentReleases(t *testing.T) {
	e := setup(t)
	var wg sync.WaitGroup
	for i := 0; i < 4; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if _, werr := e.release(fmt.Sprint("b", i)).Do(); werr != nil {
				t.Error(werr)
			}
		}(i)
	}
	wg.Wait()
	seen := e.worker.Requests()
	noCloneEvidence(t, seen)
	for _, d := range oracle(t, 0, seen) {
		if d != "allow" {
			t.Fatalf("oracle decision %q", d)
		}
	}
}

func TestDamagedStateIsExit18(t *testing.T) {
	e := setup(t)
	os.WriteFile(filepath.Join(e.store.Dir, "state.json"), []byte("{"), 0o600)
	_, werr := e.release("b").Do()
	if werr == nil || werr.Line() != "keyward-host: class=state reason=damaged status=0 op=release" || len(e.worker.Requests()) != 0 {
		t.Fatalf("%v", werr)
	}
}

// Guard 3 M1: the persist happens before the first send. A child process is
// SIGKILLed when its request arrives; the resumed run (a different boot_id)
// must resend the first bytes, never a second body for the same counter.
func TestCrashBetweenPersistAndAnswer(t *testing.T) {
	if os.Getenv("KW_HELPER") == "1" {
		t.Skip("helper")
	}
	e := setup(t)
	caFile := filepath.Join(t.TempDir(), "ca.pem")
	os.WriteFile(caFile, caPEM(e), 0o600)
	var child atomic.Int64
	fired := atomic.Int32{}
	e.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		if pid := int(child.Load()); pid > 0 && fired.CompareAndSwap(0, 1) {
			syscall.Kill(pid, syscall.SIGKILL)
			time.Sleep(100 * time.Millisecond)
			return -1, "", true
		}
		return 0, "", false
	})
	run := func(boot string) error {
		cmd := exec.Command(os.Args[0], "-test.run=^TestHelperRelease$")
		cmd.Env = append(os.Environ(), "KW_HELPER=1", "KW_DIR="+e.store.Dir, "KW_ADDR="+e.addr, "KW_CA="+caFile, "KW_BOOT="+boot)
		if err := cmd.Start(); err != nil {
			t.Fatal(err)
		}
		child.Store(int64(cmd.Process.Pid))
		return cmd.Wait()
	}
	err := run("boot-1")
	var ee *exec.ExitError
	if !errors.As(err, &ee) || ee.Sys().(syscall.WaitStatus).Signal() != syscall.SIGKILL {
		t.Fatalf("first child was not killed: %v", err)
	}
	if fired.Load() != 1 {
		t.Fatal("fault hook never fired (H1)")
	}
	for i := 0; i < 100 && len(e.worker.Requests()) == 0; i++ {
		time.Sleep(20 * time.Millisecond)
	}
	if err := run("boot-2"); err != nil {
		t.Fatalf("resumed child: %v", err)
	}
	seen := e.worker.Requests()
	if len(seen) != 2 || seen[0].Body != seen[1].Body || !strings.Contains(seen[1].Body, `"boot_id":"boot-1"`) {
		t.Fatalf("resume sent %v", seen)
	}
	noCloneEvidence(t, seen)
	if got := oracle(t, 0, seen); strings.Join(got, ",") != "allow,replay" && strings.Join(got, ",") != "allow,allow" {
		t.Fatalf("oracle %v", got)
	}
}

func caPEM(e *env) []byte {
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: e.pki.CA.Raw})
}

// TestHelperRelease is the child half of TestCrashBetweenPersistAndAnswer.
func TestHelperRelease(t *testing.T) {
	if os.Getenv("KW_HELPER") != "1" {
		t.Skip("child helper only")
	}
	raw, _ := os.ReadFile(os.Getenv("KW_CA"))
	b, _ := pem.Decode(raw)
	pool := testkw.PoolFromDER(t, b.Bytes)
	wire.SetTestTarget(os.Getenv("KW_ADDR"), pool, 2*time.Second)
	st := state.Store{Dir: os.Getenv("KW_DIR")}
	k, err := st.HostKey()
	if err != nil {
		os.Exit(30)
	}
	boot := os.Getenv("KW_BOOT")
	r := unlock.Release{Store: st, Client: wire.NewClient(5 * time.Second), Label: "prd", Key: k,
		BootID: func() (string, error) { return boot, nil }, Sign: wire.Sign}
	if _, werr := r.Do(); werr != nil {
		os.Exit(werr.Exit())
	}
	os.Exit(0)
}

func TestUnlockPrechecksSendNothing(t *testing.T) {
	e := setup(t)
	stub := testkw.NewStub(t, []byte(e.worker.Passphrase))
	u := e.unlocker(stub, &bytes.Buffer{})
	// not enrolled locally → 19, no request
	if _, werr := u.Run(); werr == nil || werr.Line() != "keyward-host: class=unenrolled reason=enrolled_json status=0 op=unlock" {
		t.Fatalf("got %v, want exit 19", werr)
	}
	// mapper already open → 0, no request
	os.WriteFile(filepath.Join(u.MapperDir, "git-data"), nil, 0o600)
	res, werr := u.Run()
	if werr != nil || res.Line() != "keyward-host: class=ok reason=already_open status=0 op=unlock" {
		t.Fatalf("%v %q", werr, res.Line())
	}
	if len(e.worker.Requests()) != 0 || len(stub.Calls()) != 0 {
		t.Fatal("a precheck sent a request or ran cryptsetup")
	}
}

func TestUnlockOpensWithExactPassphrase(t *testing.T) {
	e := setup(t)
	stub := testkw.NewStub(t, []byte(e.worker.Passphrase))
	e.enroll()
	var warn bytes.Buffer
	u := e.unlocker(stub, &warn)
	res, werr := u.Run()
	if werr != nil {
		t.Fatal(werr)
	}
	if !stub.Mapped("git-data") {
		t.Fatal("volume not opened with the released passphrase (exact bytes, no newline)")
	}
	if res.Line() != "keyward-host: class=ok reason=opened status=200 op=unlock" || warn.Len() != 0 {
		t.Fatalf("outcome %q warn %q", res.Line(), warn.String())
	}
	e.secretScan(stub, warn.String(), []byte(e.worker.Passphrase))
	// A refused open is a cryptsetup failure, exit 16, reason no_key.
	stub2 := testkw.NewStub(t)
	u.Luks = luks.New(stub2.Path)
	if _, werr := u.Run(); werr == nil || werr.Line() != "keyward-host: class=cryptsetup reason=no_key status=0 op=unlock" {
		t.Fatalf("got %v, want class=cryptsetup reason=no_key", werr)
	}
}

// U4: release answered, state.json not writable: the volume still opens with P,
// then the save failure is a warn line, and the outcome is success.
func TestReleaseSaveFailureStillOpens(t *testing.T) {
	e := setup(t)
	stub := testkw.NewStub(t, []byte(e.worker.Passphrase))
	e.enroll()
	statePath := filepath.Join(e.store.Dir, "state.json")
	e.worker.SetHook(func(w *testkw.Worker, path string, n int) (int, string, bool) {
		// A directory in state.json's place: the rename of the next Save fails
		// with EISDIR, root or not.
		os.Remove(statePath)
		os.Mkdir(statePath, 0o700)
		return 0, "", false
	})
	var warn bytes.Buffer
	u := e.unlocker(stub, &warn)
	res, werr := u.Run()
	if werr != nil || !stub.Mapped("git-data") {
		t.Fatalf("save failure blocked the open: %v", werr)
	}
	if res.Line() != "keyward-host: class=ok reason=opened status=200 op=unlock" ||
		warn.String() != "keyward-host: class=warn reason=state_save status=0 op=unlock\n" {
		t.Fatalf("outcome %q warn %q", res.Line(), warn.String())
	}
	e.secretScan(stub, warn.String(), []byte(e.worker.Passphrase))
}

// R-8: a held state lock is class=usage reason=busy within the deadline, and
// nothing is sent.
func TestUnlockBusyLock(t *testing.T) {
	e := setup(t)
	stub := testkw.NewStub(t, []byte(e.worker.Passphrase))
	e.enroll()
	held, err := e.store.Lock(time.Now().Add(time.Second), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer held()
	var warn bytes.Buffer
	u := e.unlocker(stub, &warn)
	start := time.Now()
	u.Release.Client = &wire.Client{Now: time.Now, Sleep: time.Sleep, Deadline: start.Add(500 * time.Millisecond)}
	_, werr := u.Run()
	if werr == nil || werr.Line() != "keyward-host: class=usage reason=busy status=0 op=unlock" || werr.Exit() != 2 {
		t.Fatalf("got %v, want class=usage reason=busy", werr)
	}
	if warn.String() != lockWaitLine {
		t.Fatalf("warn %q, want one lock_wait line", warn.String())
	}
	if el := time.Since(start); el > 3*time.Second {
		t.Fatalf("busy after %v", el)
	}
	if len(e.worker.Requests()) != 0 {
		t.Fatal("a request was sent without the lock")
	}
}

const lockWaitLine = "keyward-host: class=warn reason=lock_wait status=0 op=unlock\n"

// A4: a state lock busy at the first try prints one lock_wait warn line, and
// the unlock goes on once the holder lets go.
func TestUnlockWaitsForLock(t *testing.T) {
	e := setup(t)
	stub := testkw.NewStub(t, []byte(e.worker.Passphrase))
	e.enroll()
	held, err := e.store.Lock(time.Now().Add(time.Second), nil)
	if err != nil {
		t.Fatal(err)
	}
	// The holder lets go when the lock_wait line is written: Run can only get
	// the lock by waiting for it.
	warn := &releaseOnLockWait{release: held}
	u := e.unlocker(stub, &bytes.Buffer{})
	u.Warn = warn
	res, werr := u.Run()
	if werr != nil || res.Reason != "opened" {
		t.Fatalf("got %v %+v", werr, res)
	}
	if warn.String() != lockWaitLine {
		t.Fatalf("warn %q, want one lock_wait line", warn.String())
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

// R-8: cryptsetup open is killed at OpenBy (main sets the unlock deadline + 60 s).
func TestUnlockOpenKilledAtDeadline(t *testing.T) {
	e := setup(t)
	e.enroll()
	d := t.TempDir()
	path := filepath.Join(d, "cryptsetup")
	os.WriteFile(path, []byte("#!/bin/bash\nexec sleep 30\n"), 0o755)
	u := unlock.Unlock{Release: e.release("b"), Luks: luks.New(path), Device: testkw.StubDevice, Name: "git-data",
		MapperDir: t.TempDir(), Warn: &bytes.Buffer{}}
	start := time.Now()
	u.OpenBy = start.Add(time.Second)
	_, werr := u.Run()
	if werr == nil || werr.Line() != "keyward-host: class=cryptsetup reason=timeout status=0 op=unlock" {
		t.Fatalf("got %v", werr)
	}
	if el := time.Since(start); el > 6*time.Second {
		t.Fatalf("returned after %v", el)
	}
}
