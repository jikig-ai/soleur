package luks_test

import (
	"encoding/hex"
	"errors"
	"reflect"
	"strings"
	"testing"

	"soleur/keyward-host/internal/luks"
	"soleur/keyward-host/internal/testkw"
)

var (
	existing = []byte("0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef")
	newKey   = []byte{0, 1, '\n', 255, 7, 0, 9, 10, 13, 32}
)

func TestPresentClassifiesRC(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.Runner{Path: s.Path}
	if ok, err := r.Present(testkw.StubDevice, existing); !ok || err != nil {
		t.Fatalf("existing key: %v %v", ok, err)
	}
	if ok, err := r.Present(testkw.StubDevice, newKey); ok || err != nil {
		t.Fatalf("absent key (rc 2): %v %v", ok, err)
	}
	for _, rc := range []int{1, 3, 4, 5, 64} {
		s.SetPresentRC(t, rc)
		if _, err := r.Present(testkw.StubDevice, existing); !errors.Is(err, luks.ErrFailed) {
			t.Fatalf("rc %d: %v, want ErrFailed", rc, err)
		}
	}
	if len(s.Refused()) != 0 {
		t.Fatalf("stub refused %v", s.Refused())
	}
}

// Guard 5 H1: the stub sees the exact key bytes on the pipes, and no secret in argv or env.
func TestAddKeyUsesPipesOnly(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.Runner{Path: s.Path}
	if err := r.AddKey(testkw.StubDevice, existing, newKey); err != nil {
		t.Fatal(err)
	}
	if !s.Has(newKey) {
		t.Fatal("new key not added with exact bytes")
	}
	if err := r.AddKey(testkw.StubDevice, []byte("wrong"), existing); !errors.Is(err, luks.ErrNoKey) {
		t.Fatalf("wrong existing key: %v", err)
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

func TestOpenAndVersion(t *testing.T) {
	s := testkw.NewStub(t, existing)
	r := luks.Runner{Path: s.Path}
	if err := r.Open(testkw.StubDevice, "git-data", existing); err != nil || !s.Mapped("git-data") {
		t.Fatalf("open: %v", err)
	}
	if err := r.Open(testkw.StubDevice, "other", newKey); !errors.Is(err, luks.ErrNoKey) {
		t.Fatalf("open with a wrong key: %v", err)
	}
	if v, err := r.Version(); err != nil || !strings.HasPrefix(v, "cryptsetup 2.7") {
		t.Fatalf("version %q %v", v, err)
	}
}

func TestMissingBinaryFails(t *testing.T) {
	r := luks.Runner{Path: "/nonexistent/cryptsetup"}
	if _, err := r.Present(testkw.StubDevice, existing); !errors.Is(err, luks.ErrFailed) {
		t.Fatalf("%v", err)
	}
}
