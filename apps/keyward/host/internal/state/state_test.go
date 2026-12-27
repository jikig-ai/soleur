package state

import (
	"bytes"
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

// syncRecorder replaces the fsync seams for one test. At each fsync it records
// the synced path and, through check, what the directory looked like then, so
// the order write -> fsync(file) -> rename/link -> fsync(dir) is proved on the
// real files rather than on a trace the production code writes about itself.
type syncRecorder struct {
	t     *testing.T
	calls []string
	check func(kind, name string)
}

func recordSyncs(t *testing.T, check func(kind, name string)) *syncRecorder {
	r := &syncRecorder{t: t, check: check}
	of, od := syncFile, syncDir
	syncFile = func(f *os.File) error {
		r.calls = append(r.calls, "file:"+filepath.Base(f.Name()))
		r.check("file", f.Name())
		return f.Sync()
	}
	syncDir = func(d *os.File) error {
		r.calls = append(r.calls, "dir:"+d.Name())
		r.check("dir", d.Name())
		return d.Sync()
	}
	t.Cleanup(func() { syncFile, syncDir = of, od })
	return r
}

func dotFiles(t *testing.T, dir string) []string {
	ents, _ := os.ReadDir(dir)
	var out []string
	for _, e := range ents {
		if strings.HasPrefix(e.Name(), ".") {
			out = append(out, e.Name())
		}
	}
	return out
}

// Guard 3 M3: write, fsync(file), rename, fsync(dir), proved on the files.
func TestSaveSequence(t *testing.T) {
	s := Store{Dir: filepath.Join(t.TempDir(), "keyward")}
	if err := s.Save(State{Counter: 2}); err != nil {
		t.Fatal(err)
	}
	old, _ := os.ReadFile(filepath.Join(s.Dir, "state.json"))
	r := recordSyncs(t, func(kind, name string) {
		cur, _ := os.ReadFile(filepath.Join(s.Dir, "state.json"))
		switch kind {
		case "file":
			tmp, _ := os.ReadFile(name)
			if !bytes.Equal(cur, old) || !bytes.Contains(tmp, []byte(`"counter":3`)) {
				t.Errorf("at fsync(file): state.json %q, temp %q; want the old state and the full new bytes", cur, tmp)
			}
		case "dir":
			if !bytes.Contains(cur, []byte(`"counter":3`)) || len(dotFiles(t, s.Dir)) != 0 {
				t.Errorf("at fsync(dir): state.json %q, temp files %v; want renamed new state", cur, dotFiles(t, s.Dir))
			}
		}
	})
	if err := s.Save(State{Counter: 3, Pending: &Pending{Counter: 3, Body: "b", Sig: "s"}}); err != nil {
		t.Fatal(err)
	}
	if len(r.calls) != 2 || !strings.HasPrefix(r.calls[0], "file:.state.json.") || r.calls[1] != "dir:"+s.Dir {
		t.Fatalf("fsync calls %v, want [file:.state.json.<rand> dir:%s]", r.calls, s.Dir)
	}
	got, err := s.Load()
	if err != nil || got.Counter != 3 || got.Pending.Body != "b" {
		t.Fatalf("round trip: %+v %v", got, err)
	}
	fi, _ := os.Stat(filepath.Join(s.Dir, "state.json"))
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("state.json mode %v", fi.Mode().Perm())
	}
	di, _ := os.Stat(s.Dir)
	if di.Mode().Perm() != 0o700 {
		t.Fatalf("dir mode %v", di.Mode().Perm())
	}
}

// U2: host.key is written to a temp file, fsynced, linked (never overwriting),
// the temp unlinked and the directory fsynced.
func TestHostKeyCreateSequence(t *testing.T) {
	s := Store{Dir: filepath.Join(t.TempDir(), "keyward")}
	key := filepath.Join(s.Dir, "host.key")
	r := recordSyncs(t, func(kind, name string) {
		_, err := os.Stat(key)
		switch kind {
		case "file":
			raw, _ := os.ReadFile(name)
			if err == nil || !strings.HasPrefix(string(raw), "-----BEGIN PRIVATE KEY-----\n") {
				t.Errorf("at fsync(file): host.key exists=%v, temp starts %q", err == nil, raw[:min(len(raw), 12)])
			}
		case "dir":
			if err != nil || len(dotFiles(t, s.Dir)) != 0 {
				t.Errorf("at fsync(dir): host.key %v, temp files %v", err, dotFiles(t, s.Dir))
			}
		}
	})
	a, err := s.HostKeyOrCreate()
	if err != nil {
		t.Fatal(err)
	}
	if len(r.calls) != 2 || !strings.HasPrefix(r.calls[0], "file:.host.key.") || r.calls[1] != "dir:"+s.Dir {
		t.Fatalf("fsync calls %v", r.calls)
	}
	b, err := s.HostKeyOrCreate()
	if err != nil || !a.Equal(b) {
		t.Fatal("second call did not return the same key")
	}
	fi, _ := os.Stat(key)
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("host.key mode %v", fi.Mode().Perm())
	}
}

// U2: a failure after the temp file exists leaves neither a temp nor a host.key.
func TestHostKeyCreateFailureLeavesNothing(t *testing.T) {
	s := Store{Dir: filepath.Join(t.TempDir(), "keyward")}
	of := syncFile
	syncFile = func(*os.File) error { return errors.New("injected EIO") }
	t.Cleanup(func() { syncFile = of })
	if _, err := s.HostKeyOrCreate(); err == nil {
		t.Fatal("fsync failure ignored")
	}
	ents, _ := os.ReadDir(s.Dir)
	for _, e := range ents {
		if e.Name() != "state.lock" {
			t.Fatalf("left behind %s", e.Name())
		}
	}
	syncFile = of
	if _, err := s.HostKeyOrCreate(); err != nil {
		t.Fatalf("retry after the failure: %v", err)
	}
}

// Save failure removes its temp file.
func TestSaveFailureLeavesNoTemp(t *testing.T) {
	s := Store{Dir: filepath.Join(t.TempDir(), "keyward")}
	of := syncFile
	syncFile = func(*os.File) error { return errors.New("injected EIO") }
	t.Cleanup(func() { syncFile = of })
	if err := s.Save(State{Counter: 1}); err == nil {
		t.Fatal("fsync failure ignored")
	}
	if d := dotFiles(t, s.Dir); len(d) != 0 {
		t.Fatalf("temp files left: %v", d)
	}
}

// Edge case: a damaged state.json or host.key is ErrDamaged, never a fresh state.
func TestDamagedFiles(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	if _, err := s.Load(); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("absent state: %v", err)
	}
	for _, body := range []string{"{", `{"counter":2,"pending":{"counter":3,"body":"b","sig":"s"}}`, `{"counter":1,"extra":1}`,
		`{"counter":1,"pending":null,"sticky":"counter"}`} {
		os.WriteFile(filepath.Join(s.Dir, "state.json"), []byte(body), 0o600)
		if _, err := s.Load(); !errors.Is(err, ErrDamaged) {
			t.Fatalf("state %q: %v, want ErrDamaged", body, err)
		}
	}
	os.WriteFile(filepath.Join(s.Dir, "host.key"), []byte("junk"), 0o600)
	if _, err := s.HostKey(); !errors.Is(err, ErrDamaged) {
		t.Fatalf("host.key: %v", err)
	}
	if _, err := s.HostKeyOrCreate(); !errors.Is(err, ErrDamaged) {
		t.Fatalf("HostKeyOrCreate overwrote a damaged key: %v", err)
	}
}

// U11: a read error other than absent or unparseable is an I/O error, not damage.
func TestReadErrorIsNotDamage(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	for _, n := range []string{"state.json", "host.key", "enrolled.json"} {
		os.Mkdir(filepath.Join(s.Dir, n), 0o700) // read(2) on a directory: EISDIR
	}
	_, e1 := s.Load()
	_, e2 := s.HostKey()
	_, e3 := s.LoadEnrolled()
	for i, err := range []error{e1, e2, e3} {
		if err == nil || errors.Is(err, ErrDamaged) || errors.Is(err, fs.ErrNotExist) {
			t.Fatalf("read %d: %v, want a plain I/O error", i, err)
		}
	}
}

// U14: the state directory must be a real directory, never a symlink.
func TestSymlinkedDirRefused(t *testing.T) {
	root := t.TempDir()
	real := filepath.Join(root, "real")
	os.Mkdir(real, 0o700)
	link := filepath.Join(root, "keyward")
	if err := os.Symlink(real, link); err != nil {
		t.Fatal(err)
	}
	s := Store{Dir: link}
	if err := s.Save(State{}); !errors.Is(err, ErrUnsafeDir) {
		t.Fatalf("Save through a symlinked dir: %v, want ErrUnsafeDir", err)
	}
	if _, err := s.Lock(time.Now().Add(time.Second), nil); !errors.Is(err, ErrUnsafeDir) {
		t.Fatalf("Lock through a symlinked dir: %v, want ErrUnsafeDir", err)
	}
	if err := PrivateDir(filepath.Join(root, "fresh")); err != nil {
		t.Fatalf("fresh dir: %v", err)
	}
	if ents, _ := os.ReadDir(real); len(ents) != 0 {
		t.Fatal("a file was written through the symlink")
	}
}

// A group- or world-writable state directory is refused, not chmodded: a planted
// host.key or state.lock symlink may already be inside. The must-pass twin: an
// existing 0755 directory (readable, not writable by others) is accepted.
func TestWritableDirRefused(t *testing.T) {
	for _, mode := range []os.FileMode{0o777, 0o770, 0o1777, 0o722} {
		d := filepath.Join(t.TempDir(), "keyward")
		os.Mkdir(d, 0o700)
		if err := os.Chmod(d, mode); err != nil {
			t.Fatal(err)
		}
		if err := PrivateDir(d); !errors.Is(err, ErrUnsafeDir) {
			t.Errorf("mode %o: %v, want ErrUnsafeDir", mode, err)
		}
	}
	d := filepath.Join(t.TempDir(), "keyward")
	os.Mkdir(d, 0o700)
	os.Chmod(d, 0o755)
	if err := PrivateDir(d); err != nil {
		t.Fatalf("mode 755: %v", err)
	}
	if fi, _ := os.Stat(d); fi.Mode().Perm() != 0o700 {
		t.Fatalf("mode after PrivateDir: %o, want 700", fi.Mode().Perm())
	}
}

// A crash between atomicWrite's temp file and its link or rename leaves a
// .<name>.<rand> file (for host.key, a private key); taking the lock removes it.
func TestLockRemovesStaleTemps(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	stale := []string{".host.key.0011223344556677", ".state.json.8899aabbccddeeff", ".enrolled.json.0102030405060708"}
	for _, n := range stale {
		os.WriteFile(filepath.Join(s.Dir, n), []byte("x"), 0o600)
	}
	// Only atomicWrite's exact temp shape (.<name>.<16 lowercase hex>) is
	// removed: an operator's copy such as .host.key.bak is not a temp.
	keep := []string{"host.key", ".host.key.bak", ".state.json.0011223344556677.old", ".enrolled.json.0011223344556677X", ".host.key.0011223344556677ab",
		".host.key.00112233445566AA"} // uppercase hex: not tempName's output
	for _, n := range keep {
		os.WriteFile(filepath.Join(s.Dir, n), []byte("k"), 0o600)
	}
	waited := 0
	unlock, err := s.Lock(time.Now().Add(time.Second), func() { waited++ })
	if err != nil {
		t.Fatal(err)
	}
	unlock()
	for _, n := range stale {
		if _, err := os.Stat(filepath.Join(s.Dir, n)); !errors.Is(err, fs.ErrNotExist) {
			t.Errorf("%s survived the lock: %v", n, err)
		}
	}
	for _, n := range keep {
		if _, err := os.Stat(filepath.Join(s.Dir, n)); err != nil {
			t.Errorf("%s removed: %v", n, err)
		}
	}
	if waited != 0 {
		t.Fatalf("waiting called %d times on a free lock", waited)
	}
}

// A stale temp that cannot be removed (here a non-empty directory) fails the
// lock, and the lock is released: the next Lock succeeds at once.
func TestLockStaleTempRemoveFails(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	stuck := filepath.Join(s.Dir, ".host.key.0011223344556677")
	os.MkdirAll(filepath.Join(stuck, "x"), 0o700)
	if _, err := s.Lock(time.Now().Add(time.Second), nil); err == nil || errors.Is(err, ErrBusy) {
		t.Fatalf("got %v, want the remove error", err)
	}
	os.RemoveAll(stuck)
	unlock, err := s.Lock(time.Now().Add(10*time.Millisecond), nil)
	if err != nil {
		t.Fatalf("second Lock: %v (the failed Lock kept the flock)", err)
	}
	unlock()
}

// Guard 3 M4: a second holder waits until the first releases the flock.
func TestLockSerializes(t *testing.T) {
	dir := t.TempDir()
	a, b := Store{Dir: dir}, Store{Dir: dir}
	unlockA, err := a.Lock(time.Now().Add(time.Second), nil)
	if err != nil {
		t.Fatal(err)
	}
	got := make(chan struct{})
	go func() {
		u, err := b.Lock(time.Now().Add(10*time.Second), nil)
		if err == nil {
			close(got)
			u()
		}
	}()
	select {
	case <-got:
		t.Fatal("second holder entered the critical section while the first held the lock")
	case <-time.After(300 * time.Millisecond):
	}
	unlockA()
	select {
	case <-got:
	case <-time.After(5 * time.Second):
		t.Fatal("second holder never acquired the lock")
	}
}

// R-8: a held lock is ErrBusy once the deadline passes, never an unbounded wait.
func TestLockBusyWithinDeadline(t *testing.T) {
	dir := t.TempDir()
	unlockA, err := Store{Dir: dir}.Lock(time.Now().Add(time.Second), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer unlockA()
	start := time.Now()
	waited := 0
	_, err = Store{Dir: dir}.Lock(start.Add(400*time.Millisecond), func() { waited++ })
	if !errors.Is(err, ErrBusy) {
		t.Fatalf("got %v, want ErrBusy", err)
	}
	// A4: the caller hears once that the lock was busy at the first try.
	if waited != 1 {
		t.Fatalf("waiting called %d times, want once", waited)
	}
	if el := time.Since(start); el > 2*time.Second {
		t.Fatalf("busy after %v, want within the deadline", el)
	}
}

func TestEnrolledEmission(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	e := Enrolled{Label: "prd", HostKeyFP: strings.Repeat("a", 16), RSHA256: strings.Repeat("b", 64), AgeRSHA256: strings.Repeat("c", 64), KekVersion: 1}
	if err := s.SaveEnrolled(e); err != nil {
		t.Fatal(err)
	}
	got, err := s.LoadEnrolled()
	if err != nil || *got != e {
		t.Fatalf("round trip %v %v", got, err)
	}
	want := `{"event":"keyward_enroll","label":"prd","host_key_fp":"aaaaaaaaaaaaaaaa","r_sha256":"` + strings.Repeat("b", 64) + `","age_r_sha256":"` + strings.Repeat("c", 64) + `","kek_version":1}`
	if got.Emission() != want {
		t.Fatalf("emission %s", got.Emission())
	}
	wantEscrow := strings.Replace(want, "keyward_enroll", "keyward_escrow", 1)
	if got.Event("keyward_escrow") != wantEscrow {
		t.Fatalf("escrow event %s", got.Event("keyward_escrow"))
	}
}
