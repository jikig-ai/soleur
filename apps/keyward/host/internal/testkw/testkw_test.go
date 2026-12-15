package testkw

import (
	"bytes"
	"errors"
	"os"
	"os/exec"
	"path/filepath"
	"testing"
)

// run executes the stub with argv, stdin and optional fds 3 and 4.
func runStub(t *testing.T, s *Stub, stdin any, extra []*os.File, args ...string) int {
	t.Helper()
	cmd := exec.Command(s.Path, args...)
	switch v := stdin.(type) {
	case *os.File:
		cmd.Stdin = v
	case []byte:
		cmd.Stdin = bytes.NewReader(v)
	}
	cmd.ExtraFiles = extra
	err := cmd.Run()
	var ee *exec.ExitError
	if errors.As(err, &ee) {
		return ee.ExitCode()
	}
	if err != nil {
		t.Fatal(err)
	}
	return 0
}

func regularFile(t *testing.T, b []byte) *os.File {
	t.Helper()
	p := filepath.Join(t.TempDir(), "k")
	if err := os.WriteFile(p, b, 0o600); err != nil {
		t.Fatal(err)
	}
	f, err := os.Open(p)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { f.Close() })
	return f
}

func pipeOf(t *testing.T, b []byte) *os.File {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	go func() { w.Write(b); w.Close() }()
	t.Cleanup(func() { r.Close() })
	return r
}

// Guard 5 "never a file" (B8, U19): the shared stub refuses a secret that does
// not arrive on a pipe, with exit 65 and a refused.log row naming the fd.
func TestStubRefusesSecretsNotOnAPipe(t *testing.T) {
	key, newKey := []byte("existing-key"), []byte("new-key")
	s := NewStub(t, key)
	if rc := runStub(t, s, regularFile(t, key), nil, "open", "--test-passphrase", "--key-file=-", StubDevice); rc != 65 {
		t.Fatalf("present with a file on stdin: rc %d, want 65", rc)
	}
	if rc := runStub(t, s, regularFile(t, key), nil, "open", "--key-file=-", StubDevice, "kw"); rc != 65 {
		t.Fatalf("open with a file on stdin: rc %d, want 65", rc)
	}
	if rc := runStub(t, s, nil, []*os.File{regularFile(t, key), pipeOf(t, newKey)}, "luksAddKey", "--key-file=/dev/fd/3", StubDevice, "/dev/fd/4"); rc != 65 {
		t.Fatalf("luksAddKey with a file on fd 3: rc %d, want 65", rc)
	}
	if rc := runStub(t, s, nil, []*os.File{pipeOf(t, key), regularFile(t, newKey)}, "luksAddKey", "--key-file=/dev/fd/3", StubDevice, "/dev/fd/4"); rc != 65 {
		t.Fatalf("luksAddKey with a file on fd 4: rc %d, want 65", rc)
	}
	want := []string{
		"not-a-pipe fd0: open --test-passphrase --key-file=- " + StubDevice,
		"not-a-pipe fd0: open --key-file=- " + StubDevice + " kw",
		"not-a-pipe fd3: luksAddKey --key-file=/dev/fd/3 " + StubDevice + " /dev/fd/4",
		"not-a-pipe fd4: luksAddKey --key-file=/dev/fd/3 " + StubDevice + " /dev/fd/4",
	}
	got := s.Refused()
	if len(got) != len(want) {
		t.Fatalf("refused.log %q, want %q", got, want)
	}
	for i := range want {
		if got[i] != want[i] {
			t.Fatalf("refused.log row %d %q, want %q", i, got[i], want[i])
		}
	}
	if s.Has(newKey) || len(s.Calls()) != 0 {
		t.Fatalf("a refused call acted: calls %q", s.Calls())
	}
	// The same calls on pipes are modelled.
	if rc := runStub(t, s, key, nil, "open", "--test-passphrase", "--key-file=-", StubDevice); rc != 0 {
		t.Fatalf("present on a pipe: rc %d", rc)
	}
	if rc := runStub(t, s, nil, []*os.File{pipeOf(t, key), pipeOf(t, newKey)}, "luksAddKey", "--key-file=/dev/fd/3", StubDevice, "/dev/fd/4"); rc != 0 || !s.Has(newKey) {
		t.Fatalf("luksAddKey on pipes: rc %d, has new key %v", rc, s.Has(newKey))
	}
	if rc := runStub(t, s, newKey, nil, "open", "--key-file=-", StubDevice, "kw"); rc != 0 || !s.Mapped("kw") {
		t.Fatalf("open on a pipe: rc %d", rc)
	}
}
