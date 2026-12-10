package state

import (
	"errors"
	"io/fs"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"
)

// Guard 3 M3: the write sequence is write, fsync(file), rename, fsync(dir).
func TestSaveSequence(t *testing.T) {
	var seq []string
	old := traceHook
	traceHook = func(s string) { seq = append(seq, s) }
	t.Cleanup(func() { traceHook = old })
	s := Store{Dir: t.TempDir()}
	if err := s.Save(State{Counter: 3, Pending: &Pending{Counter: 3, Body: "b", Sig: "s"}}); err != nil {
		t.Fatal(err)
	}
	want := []string{"write", "fsync:file", "rename", "fsync:dir"}
	if !reflect.DeepEqual(seq, want) {
		t.Fatalf("sequence %v, want %v", seq, want)
	}
	got, err := s.Load()
	if err != nil || got.Counter != 3 || got.Pending.Body != "b" {
		t.Fatalf("round trip: %+v %v", got, err)
	}
	ents, _ := os.ReadDir(s.Dir)
	for _, e := range ents {
		if strings.HasPrefix(e.Name(), ".") {
			t.Fatalf("temp file left behind: %s", e.Name())
		}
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

// Edge case: a damaged state.json or host.key is ErrDamaged, never a fresh state.
func TestDamagedFiles(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	if _, err := s.Load(); !errors.Is(err, fs.ErrNotExist) {
		t.Fatalf("absent state: %v", err)
	}
	for _, body := range []string{"{", `{"counter":2,"pending":{"counter":3,"body":"b","sig":"s"},"sticky":null}`, `{"counter":1,"extra":1}`} {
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

func TestHostKeyCreatedOnceAndStable(t *testing.T) {
	s := Store{Dir: t.TempDir()}
	a, err := s.HostKeyOrCreate()
	if err != nil {
		t.Fatal(err)
	}
	b, err := s.HostKeyOrCreate()
	if err != nil || !a.Equal(b) {
		t.Fatal("second call did not return the same key")
	}
	fi, _ := os.Stat(filepath.Join(s.Dir, "host.key"))
	if fi.Mode().Perm() != 0o600 {
		t.Fatalf("host.key mode %v", fi.Mode().Perm())
	}
}

// Guard 3 M4: a second holder blocks until the first releases the flock.
func TestLockSerializes(t *testing.T) {
	dir := t.TempDir()
	a, b := Store{Dir: dir}, Store{Dir: dir}
	unlockA, err := a.Lock()
	if err != nil {
		t.Fatal(err)
	}
	got := make(chan struct{})
	hits := 0
	go func() {
		u, err := b.Lock()
		if err == nil {
			hits++
			close(got)
			u()
		}
	}()
	select {
	case <-got:
		t.Fatal("second holder entered the critical section while the first held the lock")
	case <-time.After(200 * time.Millisecond):
	}
	unlockA()
	select {
	case <-got:
	case <-time.After(5 * time.Second):
		t.Fatal("second holder never acquired the lock")
	}
	if hits != 1 {
		t.Fatal("hook did not fire")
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
}
