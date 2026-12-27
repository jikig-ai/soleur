package enroll_test

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"runtime"
	"strconv"
	"strings"
	"testing"

	"filippo.io/age"
	"filippo.io/age/armor"

	"soleur/keyward-host/internal/enroll"
	"soleur/keyward-host/internal/wire"
)

func workerSrc(t *testing.T) string {
	t.Helper()
	_, file, _, _ := runtime.Caller(0)
	return filepath.Join(filepath.Dir(file), "..", "..", "..", "worker")
}

// maxAgeR reads LIMITS.maxAgeRBytes from the deployed Worker's config.js.
func maxAgeR(t *testing.T) int {
	t.Helper()
	src, err := os.ReadFile(filepath.Join(workerSrc(t), "src", "config.js"))
	if err != nil {
		t.Fatal(err)
	}
	m := regexp.MustCompile(`(?m)^\s*maxAgeRBytes: (\d+),$`).FindSubmatch(src)
	if m == nil {
		t.Fatal("maxAgeRBytes not found in config.js")
	}
	n, _ := strconv.Atoi(string(m[1]))
	return n
}

// realArmor encrypts a random 32-byte R to a fresh hybrid (ML-KEM-768 + X25519)
// recipient and armors it, exactly as Enroll.newPending does.
func realArmor(t *testing.T) (ageR, rSHA string) {
	t.Helper()
	id, err := age.GenerateHybridIdentity()
	if err != nil {
		t.Fatal(err)
	}
	r := make([]byte, 32)
	rand.Read(r)
	var ct bytes.Buffer
	aw := armor.NewWriter(&ct)
	w, err := age.Encrypt(aw, id.Recipient())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := w.Write(r); err != nil || w.Close() != nil || aw.Close() != nil {
		t.Fatal("encrypt")
	}
	return ct.String(), wire.SHA256Hex(r)
}

// W15: the enroll body this client builds, carrying a real hybrid armor, passes
// the deployed label-do.js enroll validation under its config.js limits. The
// oracle runs handleLabel with empty storage: a body that passes validation is
// answered 409 no_window (the next check), one that fails is 400 body or 413.
func TestEnrollBodyPassesLabelDOValidation(t *testing.T) {
	bun, err := exec.LookPath("bun")
	if err != nil {
		if os.Getenv("CI") != "" {
			t.Fatal("bun is required under CI for the label-do.js enroll oracle")
		}
		t.Skip("bun not installed")
	}
	limit := maxAgeR(t)
	pub, _, _ := ed25519.GenerateKey(rand.Reader)
	ageR, rSHA := realArmor(t)
	if len(ageR) < 2000 || len(ageR) > limit {
		t.Fatalf("hybrid armor is %d bytes, want 2000..%d (a classic X25519 armor is ~385)", len(ageR), limit)
	}
	body := func(ageR, rSHA string) string {
		b, err := enroll.Body("prd", wire.HostPub(pub), ageR, rSHA, "boot-1")
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	type tc struct {
		Name string `json:"name"`
		Body string `json:"body"`
	}
	cases := []tc{
		{"real", body(ageR, rSHA)},
		{"age_r_over_limit", body(ageR+strings.Repeat("A", limit+1-len(ageR)), rSHA)},
		{"r_sha256_uppercase", body(ageR, strings.ToUpper(rSHA))},
	}
	want := map[string]string{
		"real":               `409 {"error":"refused","reason":"no_window"}`,
		"age_r_over_limit":   `413 {"error":"refused","reason":"age_r_too_large"}`,
		"r_sha256_uppercase": `400 {"error":"refused","reason":"body"}`,
	}
	in, _ := json.Marshal(cases)
	script := `import { handleLabel } from "./src/label-do.js";
import { LIMITS } from "./src/config.js";
globalThis.fetch = async () => { throw new Error("no network in the oracle"); };
const mkId = (name) => ({ name, equals(o) { return o?.name === name; } });
const state = { id: mkId("prd"), storage: { get: async () => undefined, transaction: async () => { throw new Error("no write"); } } };
const env = { KEYWARD: { jurisdiction(j) { if (j !== "eu") throw new Error("no DO"); return { idFromName: mkId }; }, get(id) { return { id, fetch() { throw new Error("no DO"); } }; } } };
const out = { maxAgeRBytes: LIMITS.maxAgeRBytes, rows: {} };
for (const c of JSON.parse(process.env.KW_IN)) {
  const req = new Request("https://keyward.internal/label/enroll", { method: "POST", headers: { "x-kw-label": "prd", "x-kw-ip": "192.0.2.1", sig: "" }, body: c.body });
  const res = await handleLabel(state, env, "enroll", req);
  out.rows[c.name] = res.status + " " + (await res.text());
}
console.log(JSON.stringify(out));`
	cmd := exec.Command(bun, "-e", script)
	cmd.Dir = workerSrc(t)
	cmd.Env = append(os.Environ(), "KW_IN="+string(in))
	raw, err := cmd.Output()
	if err != nil {
		t.Fatalf("bun oracle: %v", err)
	}
	var got struct {
		MaxAgeRBytes int               `json:"maxAgeRBytes"`
		Rows         map[string]string `json:"rows"`
	}
	if err := json.Unmarshal(raw, &got); err != nil {
		t.Fatalf("bun output %q: %v", raw, err)
	}
	if got.MaxAgeRBytes != limit {
		t.Fatalf("config.js parsed as %d, bun LIMITS.maxAgeRBytes %d", limit, got.MaxAgeRBytes)
	}
	if len(got.Rows) != len(cases) {
		t.Fatalf("oracle answered %d of %d cases", len(got.Rows), len(cases))
	}
	for name, w := range want {
		if got.Rows[name] != w {
			t.Errorf("%s: label-do.js answered %q, want %q", name, got.Rows[name], w)
		}
	}
}
