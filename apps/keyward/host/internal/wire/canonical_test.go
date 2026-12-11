package wire

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"testing"
)

type fixtureCase struct {
	Method         string `json:"method"`
	Path           string `json:"path"`
	Label          string `json:"label"`
	CounterOrNonce string `json:"counter_or_nonce"`
	Body           string `json:"body"`
	BodySHA256     string `json:"body_sha256"`
	Expected       string `json:"expected"`
}

func workerDir(t *testing.T) string {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "worker")
}

func loadFixture(t *testing.T, path string) []fixtureCase {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Canonical []fixtureCase `json:"canonical"`
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	return f.Canonical
}

func checkCases(cases []fixtureCase) []string {
	var bad []string
	for _, c := range cases {
		if SHA256Hex([]byte(c.Body)) != c.BodySHA256 {
			bad = append(bad, c.Path+": body sha")
			continue
		}
		got, err := Canonical(c.Method, c.Path, c.Label, c.CounterOrNonce, c.BodySHA256)
		if err != nil || got != c.Expected {
			bad = append(bad, c.Path+": canonical")
		}
	}
	return bad
}

// Guard 2: every fixture case, counted against the array length (M4 dispatch row).
func TestCanonicalFixtureParity(t *testing.T) {
	path := filepath.Join(workerDir(t), "test", "fixtures", "canonical.json")
	cases := loadFixture(t, path)
	if len(cases) < 3 {
		t.Fatalf("fixture has %d canonical cases, want >= 3 (enroll case included)", len(cases))
	}
	enroll := 0
	for _, c := range cases {
		if c.Path == "/v1/enroll" && c.CounterOrNonce == "0" {
			enroll++
		}
	}
	if enroll != 1 {
		t.Fatalf("fixture enroll cases = %d, want 1", enroll)
	}
	if bad := checkCases(cases); len(bad) != 0 {
		t.Fatalf("canonical mismatch: %v", bad)
	}
	t.Logf("checked %d of %d canonical cases", len(cases), len(cases))
}

// Harness H1: a corrupted copy of the fixture must fail (the suite reads the file, not a constant).
func TestCanonicalFixtureHarnessDetectsCorruption(t *testing.T) {
	cases := loadFixture(t, filepath.Join(workerDir(t), "test", "fixtures", "canonical.json"))
	cases[0].Expected = strings.Replace(cases[0].Expected, "keyward/v2", "keyward/v1", 1)
	if bad := checkCases(cases); len(bad) != 1 {
		t.Fatalf("corrupted fixture produced %d failures, want 1", len(bad))
	}
}

// Guard 2 M2: ORIGIN parity with the deployed Worker's config.js literal.
func TestOriginParity(t *testing.T) {
	src, err := os.ReadFile(filepath.Join(workerDir(t), "src", "config.js"))
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`(?m)^export const ORIGIN = "([^"]*)";$`).FindSubmatch(src)
	if m == nil {
		t.Fatal("ORIGIN literal not found in config.js")
	}
	if string(m[1]) != Origin {
		t.Fatalf("Origin = %q, config.js ORIGIN = %q", Origin, m[1])
	}
}

func TestCanonicalRefusesMultiLineFields(t *testing.T) {
	for _, f := range []string{"prd\n9", "a\rb"} {
		if _, err := Canonical("POST", "/v1/release", f, "1", "x"); err == nil {
			t.Fatalf("field %q accepted", f)
		}
	}
}

func TestSignVerifies(t *testing.T) {
	pub, priv, _ := ed25519.GenerateKey(rand.Reader)
	body := []byte(`{"label":"prd","counter":3,"boot_id":"b"}`)
	sig, err := Sign(priv, "/v1/release", "prd", 3, body)
	if err != nil {
		t.Fatal(err)
	}
	msg, _ := Canonical("POST", "/v1/release", "prd", "3", SHA256Hex(body))
	raw, _ := base64.StdEncoding.DecodeString(sig)
	if !ed25519.Verify(pub, []byte(msg), raw) {
		t.Fatal("signature does not verify over the canonical bytes")
	}
	if spki := HostPub(pub); len(spki) != 60 {
		t.Fatalf("host_pub length %d, want 60", len(spki))
	}
}

// requireBun returns the bun path, failing under CI when it is missing (Guard 2 H2).
func requireBun(t *testing.T) string {
	t.Helper()
	p, err := exec.LookPath("bun")
	if err != nil {
		if os.Getenv("CI") != "" {
			t.Fatal("bun is required under CI for the crypto.js cross-check")
		}
		t.Skip("bun not installed")
	}
	return p
}

// Guard 2 H2 + AC8: random labels and counters, and fingerprint(), checked against crypto.js under Bun.
func TestCrossCheckWithCryptoJS(t *testing.T) {
	bun := requireBun(t)
	type input struct {
		Label, Counter, Sha, Pub string
	}
	var in []input
	var wantCanon, wantFP []string
	for i := 0; i < 8; i++ {
		pub, _, _ := ed25519.GenerateKey(rand.Reader)
		b := make([]byte, 6)
		rand.Read(b)
		label := fmt.Sprintf("l%x", b)
		counter := fmt.Sprint(uint64(b[0])<<20 | uint64(i))
		sha := SHA256Hex(b)
		c, err := Canonical("POST", "/v1/release", label, counter, sha)
		if err != nil {
			t.Fatal(err)
		}
		in = append(in, input{label, counter, sha, HostPub(pub)})
		wantCanon = append(wantCanon, c)
		wantFP = append(wantFP, Fingerprint(pub))
	}
	js, _ := json.Marshal(in)
	script := `import { canonical, fingerprint } from "./src/crypto.js";
const xs = JSON.parse(process.env.KW_IN);
const out = [];
for (const x of xs) out.push({ c: canonical({ method: "POST", path: "/v1/release", label: x.Label, counterOrNonce: x.Counter, bodySha256: x.Sha }), f: await fingerprint(x.Pub) });
console.log(JSON.stringify(out));`
	cmd := exec.Command(bun, "-e", script)
	cmd.Dir = workerDir(t)
	cmd.Env = append(os.Environ(), "KW_IN="+string(js))
	outb, err := cmd.Output()
	if err != nil {
		t.Fatalf("bun: %v", err)
	}
	var got []struct{ C, F string }
	if err := json.Unmarshal(outb, &got); err != nil {
		t.Fatalf("bun output: %v", err)
	}
	if len(got) != len(in) {
		t.Fatalf("bun returned %d rows, want %d", len(got), len(in))
	}
	for i := range got {
		if got[i].C != wantCanon[i] || got[i].F != wantFP[i] {
			t.Fatalf("row %d differs: go=(%q,%s) js=(%q,%s)", i, wantCanon[i], wantFP[i], got[i].C, got[i].F)
		}
	}
}
