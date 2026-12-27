//go:build luks_integration

// Run by the keyward-host.yml luks job against real cryptsetup 2.7 on a LUKS2
// image it formats with a cheap KDF. KW_LUKS_DEV names the device or image;
// the image's initial passphrase is KW_LUKS_INITIAL (a test value, no secret).
// The open/close half needs root and runs only when KW_LUKS_OPEN=1.
package luks_test

import (
	"crypto/rand"
	"errors"
	"os"
	"os/exec"
	"strings"
	"testing"

	"soleur/keyward-host/internal/luks"
)

func TestRealCryptsetup(t *testing.T) {
	dev := os.Getenv("KW_LUKS_DEV")
	initial := []byte(os.Getenv("KW_LUKS_INITIAL"))
	if dev == "" || len(initial) == 0 {
		t.Fatal("KW_LUKS_DEV and KW_LUKS_INITIAL are required")
	}
	path := os.Getenv("KW_CRYPTSETUP")
	if path == "" {
		path = luks.DefaultPath
	}
	// The version is read here, in test code: production has no --version form.
	out, err := exec.Command(path, "--version").Output()
	v := strings.TrimSpace(string(out))
	if err != nil || !strings.HasPrefix(v, "cryptsetup 2.") {
		t.Fatalf("version %q %v", v, err)
	}
	t.Logf("%s on %s", v, dev)
	r := luks.New(path)

	if ok, err := r.Present(dev, initial); !ok || err != nil {
		t.Fatalf("initial key: %v %v (want rc 0)", ok, err)
	}
	// R is binary, P is 64 hex with no trailing newline: both must survive the pipes byte for byte.
	R := make([]byte, 32)
	rand.Read(R)
	P := []byte("d8d531adbb6ccc43b0d6a39487b9e64d97f22f5be333835f0b204cae9aeb17e0")
	for _, k := range [][]byte{P, R} {
		if ok, err := r.Present(dev, k); ok || err != nil {
			t.Fatalf("absent key: %v %v (want rc 2)", ok, err)
		}
		if err := r.AddKey(dev, initial, k); err != nil {
			t.Fatalf("luksAddKey: %v", err)
		}
		if ok, err := r.Present(dev, k); !ok || err != nil {
			t.Fatalf("added key does not open: %v %v", ok, err)
		}
	}
	if ok, _ := r.Present(dev, append(append([]byte{}, P...), '\n')); ok {
		t.Fatal("P with a trailing newline opened the volume: the key file is being trimmed")
	}
	if err := r.AddKey(dev, []byte("not-a-key"), []byte("x")); !errors.Is(err, luks.ErrNoKey) {
		t.Fatalf("wrong authorizing key: %v, want ErrNoKey (rc 2)", err)
	}
	if os.Getenv("KW_LUKS_OPEN") != "1" {
		t.Log("KW_LUKS_OPEN unset: open --key-file=- not exercised")
		return
	}
	if err := r.Open(dev, "kw-int-test", R); err != nil {
		t.Fatalf("open with R: %v", err)
	}
	if out, err := exec.Command(path, "close", "kw-int-test").CombinedOutput(); err != nil {
		t.Fatalf("close: %v %s", err, out)
	}
}
