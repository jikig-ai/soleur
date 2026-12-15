// preflight Check 12 portable PQC posture validator — hermetic unit & mutation suite (#13773).
//
// Drives plugins/soleur/skills/preflight/scripts/pqc-posture-check.py against synthesized
// external user repositories (no scripts/lint-encryption-posture.py or Soleur ledger) and
// verifies anchored bash-fence branching + cross-skill trigger regex parity.
import { afterAll, describe, expect, setDefaultTimeout, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  existsSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { basename, dirname, join, resolve } from "node:path";

setDefaultTimeout(30_000);

interface PqcFinding {
  readonly path: string;
  readonly line: number;
  readonly severity: "HIGH" | "MEDIUM";
  readonly rule_id: string;
  readonly remedy: string;
}

interface PqcPostureReport {
  readonly verdict: "PASS" | "ADVISORY" | "FAIL";
  readonly files_scanned: number;
  readonly skipped_oversized: number;
  readonly truncated: boolean;
  readonly high: number;
  readonly medium: number;
  readonly findings: readonly PqcFinding[];
}

const REPO_ROOT = resolve(import.meta.dir, "..", "..", "..");
const SCRIPT = join(
  REPO_ROOT,
  "plugins",
  "soleur",
  "skills",
  "preflight",
  "scripts",
  "pqc-posture-check.py",
);
const PREFLIGHT_SKILL = join(REPO_ROOT, "plugins", "soleur", "skills", "preflight", "SKILL.md");
const PLAN_SKILL = join(REPO_ROOT, "plugins", "soleur", "skills", "plan", "SKILL.md");
const DEEPEN_SKILL = join(REPO_ROOT, "plugins", "soleur", "skills", "deepen-plan", "SKILL.md");

const TMP_BASE = process.env.TMPDIR || "/var/tmp";
const createdDirs: string[] = [];

function makeTempDir(prefix: string): string {
  const dir = mkdtempSync(join(TMP_BASE, prefix));
  createdDirs.push(dir);
  return dir;
}

function makeUserRepo(files: Record<string, string | Buffer>): string {
  const root = makeTempDir("pqc-user-repo-");
  for (const [rel, content] of Object.entries(files)) {
    const abs = join(root, rel);
    mkdirSync(dirname(abs), { recursive: true });
    writeFileSync(abs, content);
  }
  return root;
}

function runCheck(args: string[], scriptPath: string = SCRIPT) {
  return spawnSync("python3", ["-I", scriptPath, ...args], {
    encoding: "utf8",
    timeout: 15_000,
  });
}

function parseReport(stdout: string): PqcPostureReport {
  const raw: unknown = JSON.parse(stdout);
  if (
    typeof raw !== "object" ||
    raw === null ||
    !Array.isArray((raw as Record<string, unknown>).findings)
  ) {
    throw new Error(`Unexpected pqc-posture-check JSON payload: ${stdout}`);
  }
  return raw as PqcPostureReport; // Validated object shape with findings array from pqc-posture-check.py
}

afterAll(() => {
  for (const dir of createdDirs) {
    rmSync(dir, { recursive: true, force: true });
  }
});

describe("preflight Check 12 portable pqc-posture-check.py", () => {
  test("clean synthetic external user repo returns PASS (exit 0) and spares compatible fallbacks", () => {
    const repo = makeUserRepo({
      "src/tls.ts": [
        'import tls from "node:tls";',
        'export const tlsOpts = { minVersion: "TLSv1.2", maxVersion: "TLSv1.3", ecdhCurve: "auto" };',
        'export const hybridOpts = { minVersion: "TLSv1.2", ecdhCurve: "X25519MLKEM768:X25519" };',
      ].join("\n"),
      "src/byok.ts": [
        'import { createCipheriv, createHash, publicEncrypt } from "node:crypto";',
        'export const ENVELOPE_VERSION = "v1";',
        'export function seal(key: Buffer, iv: Buffer, data: Buffer) {',
        '  const cipher = createCipheriv("aes-256-gcm", key, iv);',
        "  return Buffer.concat([cipher.update(data), cipher.final()]);",
        "}",
        'export function gitBlobId(payload: Buffer) { return createHash("sha1").update(payload).digest("hex"); }',
        'export function wrapWithEnvelope(pub: string, dek: Buffer) { return { envelopeVersion: ENVELOPE_VERSION, ct: publicEncrypt(pub, dek) }; }',
      ].join("\n"),
      "src/ssh.sh": [
        "#!/usr/bin/env bash",
        'ssh -o KexAlgorithms=curve25519-sha256,mlkem768x25519-sha256 user@example.invalid',
        'ssh -o KexAlgorithms=curve25519-sha256,${EXTRA_KEX} user@example.invalid',
        "curl https://api.example.com/check-k",
        "openssl enc -aes-256-cbc -in my-des-file.bin -out out.bin",
      ].join("\n"),
      "config/sshd_config": "KexAlgorithms mlkem768x25519-sha256,curve25519-sha256\n",
      "src/tls.py": [
        "import hashlib, ssl",
        "ctx = ssl.create_default_context()",
        "ctx.minimum_version = ssl.TLSVersion.TLSv1_2",
        "ctx.maximum_version = ssl.TLSVersion.TLSv1_3",
        'd = hashlib.md5(b"x", usedforsecurity=False).hexdigest()',
        'd2 = hashlib.md5(val.encode("utf-8"), usedforsecurity=False).hexdigest()',
      ].join("\n"),
    });

    expect(existsSync(join(repo, "scripts", "lint-encryption-posture.py"))).toBe(false);
    expect(existsSync(join(repo, "scripts", "encryption-posture-ledger.json"))).toBe(false);

    const res = runCheck(["--repo-root", repo, "--json"]);
    expect(res.status).toBe(0);
    const parsed = parseReport(res.stdout);
    expect(parsed.verdict).toBe("PASS");
    expect(parsed.high).toBe(0);
    expect(parsed.medium).toBe(0);
    expect(parsed.files_scanned).toBe(5);
    expect(parsed.skipped_oversized).toBe(0);
    expect(parsed.truncated).toBe(false);
  });

  test("detects every HIGH and MEDIUM rule class with exact findings and honors default vs --strict", () => {
    const repo = makeUserRepo({
      "src/cert.ts": [
        "export const agent = { rejectUnauthorized: false };",
        "opts.rejectUnauthorized = false;",
      ].join("\n"),
      "src/curl.sh": [
        "#!/usr/bin/env bash",
        "curl -ks https://example.invalid/",
        'out="$(curl https://example.invalid/ -k)"',
        "wget \\",
        "  --no-check-certificate \\",
        "  https://example.invalid/",
      ].join("\n"),
      ".env": "DATABASE_URL=postgres://db.invalid/app?sslmode=require\n",
      "src/tls-legacy.py": [
        "import hashlib, hmac, ssl",
        "from ssl import TLSVersion",
        "c1 = ssl.SSLContext(ssl.PROTOCOL_TLSv1)",
        "c2 = ssl.create_default_context()",
        "c2.maximum_version = TLSVersion.TLSv1_2",
        'k = hashlib.pbkdf2_hmac("sha1", b"pw", b"salt", 100000)',
        'm = hmac.new(key.encode(), msg.encode(), hashlib.sha1).hexdigest()',
        'a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"secret")',
      ].join("\n"),
      "src/tls-go.go": [
        "package main",
        'import "crypto/tls"',
        "func f(c *tls.Config) { c.MaxVersion = tls.VersionTLS12 }",
      ].join("\n"),
      "src/cipher.ts": [
        'import { createCipheriv } from "node:crypto";',
        'export const c1 = createCipheriv("DES-EDE3", k, iv);',
        'export const c2 = createCipheriv("AES-128-GCM", k, iv);',
      ].join("\n"),
      "src/hash.ts": [
        'import { createHash, createHmac, pbkdf2Sync } from "node:crypto";',
        'export const h1 = createHash("MD5").update("x").digest("hex");',
        'export const h2 = createHmac("SHA1", "k").update("x").digest("hex");',
        'export const h3 = pbkdf2Sync(Buffer.from("pw"), "salt", 100000, 32, "sha1");',
      ].join("\n"),
      "src/kex.ts": 'export const tlsCurve = { ecdhCurve: "prime256v1:secp384r1" };\n',
      "config/sshd_config": [
        "KexAlgorithms curve25519-sha256",
        "KexAlgorithms -mlkem768x25519-sha256",
        "KexAlgorithms -mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com",
      ].join("\n"),
      "src/ssh-param.sh": 'ssh -o KexAlgorithms=curve25519-sha256 "${TARGET_HOST}"\n',
      "src/wrap.ts": [
        'import { publicEncrypt } from "node:crypto";',
        "export const wrapped = publicEncrypt(pubKey, rawSecret);",
        'export const derived = subtle.deriveBits({ name: "X25519", public: peer }, priv, 256);',
      ].join("\n"),
    });

    // Default advisory-first mode: exit 0 with verdict=ADVISORY
    const advisory = runCheck(["--repo-root", repo]);
    expect(advisory.status).toBe(0);
    expect(advisory.stdout).toMatch(
      /^PQC_POSTURE_CHECK verdict=ADVISORY files=11 high=10 medium=14 /m,
    );

    // JSON mode verifies exact (path, rule_id, severity) tuples
    const jsonRes = runCheck(["--repo-root", repo, "--json"]);
    expect(jsonRes.status).toBe(0);
    const data = parseReport(jsonRes.stdout);
    expect(data.verdict).toBe("ADVISORY");
    expect(data.high).toBe(10);
    expect(data.medium).toBe(14);

    const tuples = data.findings.map((f) => `${f.path}:${f.rule_id}:${f.severity}`);
    expect(tuples).toContain("src/cert.ts:cert-verification-defeated:HIGH");
    expect(tuples).toContain("src/curl.sh:cert-verification-defeated:HIGH");
    expect(tuples).toContain(".env:cert-verification-defeated:HIGH");
    expect(tuples).toContain("src/tls-legacy.py:legacy-tls:HIGH");
    expect(tuples).toContain("src/tls-legacy.py:tls13-cap:MEDIUM");
    expect(tuples).toContain("src/tls-legacy.py:crypto-sha1-auth:MEDIUM");
    expect(tuples).toContain("src/tls-go.go:tls13-cap:MEDIUM");
    expect(tuples).toContain("src/cipher.ts:broken-symmetric-cipher:HIGH");
    expect(tuples).toContain("src/cipher.ts:weak-symmetric-128:MEDIUM");
    expect(tuples).toContain("src/hash.ts:crypto-md5:HIGH");
    expect(tuples).toContain("src/hash.ts:crypto-sha1-auth:MEDIUM");
    expect(tuples).toContain("src/kex.ts:classical-only-kex:MEDIUM");
    expect(tuples).toContain("config/sshd_config:classical-only-kex:MEDIUM");
    expect(tuples).toContain("src/ssh-param.sh:classical-only-kex:MEDIUM");
    expect(tuples).toContain("src/wrap.ts:unversioned-key-wrap:MEDIUM");

    // --strict exits 1 and emits verdict=FAIL
    const strictRes = runCheck(["--repo-root", repo, "--strict", "--json"]);
    expect(strictRes.status).toBe(1);
    expect(parseReport(strictRes.stdout).verdict).toBe("FAIL");
  });

  test("MEDIUM-only repo exits 0 under default/--strict and exits 1 with verdict=FAIL under --strict-all", () => {
    const repo = makeUserRepo({
      "src/a-clean.ts": 'export const ok = { minVersion: "TLSv1.2" };\n',
      "src/b-capped.ts": 'export const capped = { maxVersion: "TLSv1.2" };\n',
    });

    expect(runCheck(["--repo-root", repo]).status).toBe(0);
    expect(runCheck(["--repo-root", repo, "--strict"]).status).toBe(0);
    const strictAll = runCheck(["--repo-root", repo, "--strict-all", "--json"]);
    expect(strictAll.status).toBe(1);
    const data = parseReport(strictAll.stdout);
    expect(data.verdict).toBe("FAIL");
    expect(data.high).toBe(0);
    expect(data.medium).toBe(1);
    expect(data.findings[0]?.path).toBe("src/b-capped.ts");
    expect(data.findings[0]?.rule_id).toBe("tls13-cap");
  });

  test("--files-from scans dotfiles (.github/workflows, .env), skips binary/commented, and rejects traversal & symlinks", () => {
    const outsideDir = makeTempDir("pqc-outside-");
    const outsideFile = join(outsideDir, "secret.ts");
    writeFileSync(outsideFile, "export const bad = { rejectUnauthorized: false };\n");

    const repo = makeUserRepo({
      "src/a-clean.ts": 'export const ok = { minVersion: "TLSv1.2" };\n',
      ".github/workflows/tls.yml": "run: curl -k https://example.invalid/\n",
      ".env": "DATABASE_URL=postgres://x/db?sslmode=require\n",
      "src/commented.ts": "// rejectUnauthorized: false\n# createHash('md5')\n",
      "src/binary.ts": Buffer.concat([
        Buffer.from([0x00, 0x01, 0x02]),
        Buffer.from("export const bad = { rejectUnauthorized: false };\n"),
      ]),
      // Decoy file at repo root with same basename as ../escape-traversal.ts
      "escape-traversal.ts": "export const bad = { rejectUnauthorized: false };\n",
      "src/other-ignored.ts": "export const nope = { rejectUnauthorized: false };\n",
    });
    symlinkSync(outsideFile, join(repo, "src", "escape.ts"));

    const filesList = join(repo, ".files-from.txt");
    writeFileSync(
      filesList,
      [
        ".",
        "./.",
        "./src/a-clean.ts",
        ".github/workflows/tls.yml",
        ".env",
        "src/commented.ts",
        "src/binary.ts",
        "src/escape.ts",
        `../${basename(outsideDir)}/secret.ts`,
        "../escape-traversal.ts",
        "/etc/hosts",
      ].join("\n") + "\n",
    );

    const res = runCheck(["--repo-root", repo, "--files-from", filesList, "--json"]);
    expect(res.status).toBe(0);
    const data = parseReport(res.stdout);
    const paths = data.findings.map((f) => f.path).sort();
    expect(paths).toEqual([".env", ".github/workflows/tls.yml"]);
  });

  test("os.walk mode skips symlink escapes, SKIP_DIRS, test files, lockfiles, minified bundles, and oversized files", () => {
    const outsideDir = makeTempDir("pqc-walk-outside-");
    const outsideFile = join(outsideDir, "leaked.ts");
    writeFileSync(outsideFile, "export const bad = { rejectUnauthorized: false };\n");

    const repo = makeUserRepo({
      "src/clean.ts": 'export const ok = { minVersion: "TLSv1.2" };\n',
      "node_modules/pkg/bad.ts": "export const bad = { rejectUnauthorized: false };\n",
      "fixtures/bad.ts": "export const bad = { rejectUnauthorized: false };\n",
      "testdata/bad.go": "var C = &tls.Config{InsecureSkipVerify: true}\n",
      "src/app.test.ts": "export const bad = { rejectUnauthorized: false };\n",
      "src/tls_test.go": "var C = &tls.Config{InsecureSkipVerify: true}\n",
      "package-lock.json": '{"note": "rejectUnauthorized: false"}\n',
      "src/bundle.min.js": "var x={rejectUnauthorized:false};\n",
      "src/big.ts": "const x = 1;\n".repeat(20) + "export const bad = { rejectUnauthorized: false };\n",
    });
    symlinkSync(outsideFile, join(repo, "src", "escape-walk.ts"));

    const res = runCheck(["--repo-root", repo, "--max-file-bytes", "120", "--json"]);
    expect(res.status).toBe(0);
    const data = parseReport(res.stdout);
    expect(data.verdict).toBe("PASS");
    expect(data.findings.length).toBe(0);
    expect(data.skipped_oversized).toBe(1);
    expect(data.files_scanned).toBe(1);
  });

  test("exits 2 on missing --repo-root, unreadable --files-from, or non-UTF-8 --files-from", () => {
    const badRoot = runCheck(["--repo-root", "/nonexistent/pqc/repo/path"]);
    expect(badRoot.status).toBe(2);
    expect(badRoot.stderr).toContain("pqc-posture-check:");

    const repo = makeUserRepo({ "src/ok.ts": "export const x = 1;\n" });
    const badFiles = runCheck(["--repo-root", repo, "--files-from", join(repo, "missing.txt")]);
    expect(badFiles.status).toBe(2);
    expect(badFiles.stderr).toContain("pqc-posture-check:");

    const nonUtf8 = join(repo, "bad-encoding.txt");
    writeFileSync(nonUtf8, Buffer.from([0xff, 0xfe, 0x00, 0x80]));
    const badEnc = runCheck(["--repo-root", repo, "--files-from", nonUtf8]);
    expect(badEnc.status).toBe(2);
    expect(badEnc.stderr).toContain("pqc-posture-check:");
  });

  test("linear runtime under adversarial repeated-prefix lines (no quadratic ReDoS)", () => {
    const repo = makeUserRepo({
      "src/adversarial.py":
        "hmac.new(a,b ".repeat(3000) +
        "\n" +
        "pbkdf2(a,b ".repeat(3000) +
        "\n" +
        "curl https://example.invalid ".repeat(2000) +
        "\n" +
        `curl${" ".repeat(205)}-${"k".repeat(2000)}!` +
        "\n" +
        `curl${" ".repeat(50_000)}X` +
        "\n",
    });
    const start = performance.now();
    const res = runCheck(["--repo-root", repo, "--json"]);
    const elapsedMs = performance.now() - start;
    expect(res.status).toBe(0);
    expect(parseReport(res.stdout).verdict).toBe("PASS");
    expect(elapsedMs).toBeLessThan(2000);
  });

  test("preflight/SKILL.md Check 12 bash fence branches cleanly and trigger regexes stay in parity across skills", () => {
    const preflightText = readFileSync(PREFLIGHT_SKILL, "utf8");
    const planText = readFileSync(PLAN_SKILL, "utf8");
    const deepenText = readFileSync(DEEPEN_SKILL, "utf8");

    // Extract Check 12 section and its bash fence, strip comment lines (cq-assert-anchor-not-bare-token)
    const check12Match = preflightText.match(
      /### Check 12: Encryption Posture[\s\S]*?```bash\n([\s\S]*?)```/,
    );
    expect(check12Match).not.toBeNull();
    const fenceCode = (check12Match?.[1] ?? "")
      .split("\n")
      .filter((ln) => !/^\s*#/.test(ln))
      .join("\n");

    expect(fenceCode).toMatch(/^\s*PREFLIGHT_TMP="\$\(git rev-parse --git-dir\)"/m);
    expect(fenceCode).toMatch(/^\s*if \[\[ -f plugins\/soleur\/\.claude-plugin\/plugin\.json \]\]/m);
    expect(fenceCode).toMatch(/^\s*python3 scripts\/lint-encryption-posture\.py --repo-sweep\b/m);
    expect(fenceCode).toMatch(
      /^\s*python3 "\$\{CLAUDE_PLUGIN_ROOT\}\/skills\/preflight\/scripts\/pqc-posture-check\.py" --repo-root \./m,
    );

    // Preserve exact 1 occurrence for plugin-root-skills-ratchet.tsv
    const matches = preflightText.match(/python3 scripts\/lint-encryption-posture\.py/g) ?? [];
    expect(matches.length).toBe(1);

    // Cross-skill parity: all 4 trigger sites carry the widened crypto/TLS/SSH/ledger arms
    for (const [label, text] of [
      ["plan/SKILL.md", planText],
      ["deepen-plan/SKILL.md", deepenText],
      ["preflight/SKILL.md Check 12", fenceCode],
    ] as const) {
      expect(text, `${label} missing crypto/TLS/SSH trigger`).toContain(
        "(^|/)[^/]*(tls|ssl|crypto|cipher|byok|ssh|kex|keyward|stunnel)[^/]*",
      );
      expect(text, `${label} missing sshd_config trigger`).toContain("(^|/)sshd?_config$");
      expect(text, `${label} missing ledger trigger`).toContain(
        "scripts/encryption-posture-ledger\\.json$",
      );
    }
    // Phase 0 Fast-path SKIP table row 12 also carries widened triggers
    const phase0Row12 = preflightText.match(/^\| 12 \(Encryption posture\) \|.*$/m)?.[0] ?? "";
    expect(phase0Row12).toContain("sshd?_config");
    expect(phase0Row12).toContain("encryption-posture-ledger");
  });

  test("mutation check: disabling scan_file breaks --strict detection", () => {
    const src = readFileSync(SCRIPT, "utf8");
    const mutated = src
      .replace("def scan_file(", "def _orig_scan_file(")
      .replace(
        'if __name__ == "__main__":',
        'def scan_file(rel_path: str, abs_path: Path, max_file_bytes: int = DEFAULT_MAX_FILE_BYTES):\n    return [], None, 0\n\n\nif __name__ == "__main__":',
      );
    expect(mutated).not.toBe(src);

    const mutDir = makeTempDir("pqc-mutant-");
    const mutScript = join(mutDir, "pqc-posture-check-mutant.py");
    writeFileSync(mutScript, mutated);
    chmodSync(mutScript, 0o755);

    const repo = makeUserRepo({
      "src/bad.ts": "export const agent = { rejectUnauthorized: false };\n",
    });
    expect(runCheck(["--repo-root", repo, "--strict"], SCRIPT).status).toBe(1);
    expect(runCheck(["--repo-root", repo, "--strict"], mutScript).status).toBe(0);
  });
});
