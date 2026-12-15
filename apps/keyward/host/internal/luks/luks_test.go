package luks_test

import (
	"encoding/hex"
	"errors"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
	"time"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/testkw"
)

var (
	existing = []byte("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	newKey   = []byte{0, 1, '\n', 255, 7, 0, 9, 10, 13, 32}
)

func TestPresentClassifiesRC(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.New(s.Path)
	if ok, err := r.Present(testkw.StubDevice, existing); !ok || err != nil {
		t.Fatalf("existing key: %v %v", ok, err)
	}
	if ok, err := r.Present(testkw.StubDevice, newKey); ok || err != nil {
		t.Fatalf("absent key (rc 2): %v %v", ok, err)
	}
	for rc, reason := range map[int]string{1: "rc_1", 3: "rc_3", 4: "rc_4", 5: "rc_5", 64: "rc_other"} {
		s.SetPresentRC(t, rc)
		_, err := r.Present(testkw.StubDevice, existing)
		if !errors.Is(err, luks.ErrFailed) || luks.Reason(err) != reason {
			t.Fatalf("rc %d: %v reason %q, want ErrFailed reason %q", rc, err, luks.Reason(err), reason)
		}
	}
	if len(s.Refused()) != 0 {
		t.Fatalf("stub refused %v", s.Refused())
	}
}

// Guard 5 H1: the stub sees the exact key bytes on the pipes, and no secret in argv or env.
func TestAddKeyUsesPipesOnly(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.New(s.Path)
	if err := r.AddKey(testkw.StubDevice, existing, newKey); err != nil {
		t.Fatal(err)
	}
	if !s.Has(newKey) {
		t.Fatal("new key not added with exact bytes")
	}
	err := r.AddKey(testkw.StubDevice, []byte("wrong"), existing)
	if !errors.Is(err, luks.ErrNoKey) || luks.Reason(err) != "no_key" {
		t.Fatalf("wrong existing key: %v reason %q", err, luks.Reason(err))
	}
	dump := s.Dump()
	for _, secret := range [][]byte{existing, newKey} {
		for _, form := range []string{string(secret), hex.EncodeToString(secret)} {
			if len(form) >= 8 && strings.Contains(dump, form) {
				t.Fatal("a secret reached the child's argv or environment")
			}
		}
	}
	want := []string{"add " + hex.EncodeToString(newKey), "add " + hex.EncodeToString(existing)}
	if !reflect.DeepEqual(s.Calls(), want) {
		t.Fatalf("calls %v", s.Calls())
	}
}

func TestOpen(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.New(s.Path)
	if err := r.Open(testkw.StubDevice, "git-data", existing); err != nil || !s.Mapped("git-data") {
		t.Fatalf("open: %v", err)
	}
	if err := r.Open(testkw.StubDevice, "other", newKey); !errors.Is(err, luks.ErrNoKey) {
		t.Fatalf("open with a wrong key: %v", err)
	}
}

// fdStub writes a cryptsetup stand-in that records, for fds 0, 3 and 4, whether
// each is a pipe, then exits 0.
func fdStub(t *testing.T) (path, log string) {
	d := t.TempDir()
	path, log = filepath.Join(d, "cryptsetup"), filepath.Join(d, "fds.log")
	script := `#!/bin/bash
for fd in 0 3 4; do
  if [ -e /dev/fd/$fd ]; then
    if [ -p /dev/fd/$fd ]; then echo "fd$fd pipe"; else echo "fd$fd not-a-pipe"; fi
  fi
done >> "$KW_FD_LOG"
exit 0
`
	if err := os.WriteFile(path, []byte(script), 0o755); err != nil {
		t.Fatal(err)
	}
	t.Setenv("KW_FD_LOG", log)
	return path, log
}

// Guard 5 "never a file" (B8): every secret reaches cryptsetup on a pipe:
// stdin for open and the presence check, fds 3 and 4 for luksAddKey.
func TestSecretsTravelOnPipes(t *testing.T) {
	path, log := fdStub(t)
	r := luks.New(path)
	if _, err := r.Present(testkw.StubDevice, existing); err != nil {
		t.Fatal(err)
	}
	if err := r.Open(testkw.StubDevice, "git-data", existing); err != nil {
		t.Fatal(err)
	}
	if err := r.AddKey(testkw.StubDevice, existing, newKey); err != nil {
		t.Fatal(err)
	}
	raw, _ := os.ReadFile(log)
	want := "fd0 pipe\nfd0 pipe\nfd0 pipe\nfd3 pipe\nfd4 pipe\n"
	if string(raw) != want {
		t.Fatalf("fd kinds:\n%s\nwant:\n%s", raw, want)
	}
}

// R-8: a cryptsetup that never returns is killed at the runner's deadline.
func TestHangingCryptsetupKilledAtDeadline(t *testing.T) {
	d := t.TempDir()
	path := filepath.Join(d, "cryptsetup")
	if err := os.WriteFile(path, []byte("#!/bin/bash\nexec sleep 30\n"), 0o755); err != nil {
		t.Fatal(err)
	}
	start := time.Now()
	err := luks.New(path).WithDeadline(start.Add(300*time.Millisecond)).Open(testkw.StubDevice, "git-data", existing)
	el := time.Since(start)
	if !errors.Is(err, luks.ErrFailed) || luks.Reason(err) != "timeout" {
		t.Fatalf("got %v reason %q, want ErrFailed reason timeout", err, luks.Reason(err))
	}
	if el < 300*time.Millisecond || el > 5*time.Second {
		t.Fatalf("returned after %v, want just after the 300ms deadline", el)
	}
}

func TestMissingBinaryFails(t *testing.T) {
	_, err := luks.New("/nonexistent/cryptsetup").Present(testkw.StubDevice, existing)
	if !errors.Is(err, luks.ErrFailed) || luks.Reason(err) != "rc_other" {
		t.Fatalf("%v reason %q", err, luks.Reason(err))
	}
}
