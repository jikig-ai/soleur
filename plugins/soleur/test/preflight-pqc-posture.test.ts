// preflight Check 12 portable PQC posture validator — unit & mutation suite (#13773).
//
// Drives plugins/soleur/skills/preflight/scripts/pqc-posture-check.py against synthesized
// external user repositories (no scripts/lint-encryption-posture.py or Soleur ledger) as well
// as verifying the Soleur-monorepo branch (scripts/lint-encryption-posture.py --repo-sweep).
import { afterAll, describe, expect, test } from "bun:test";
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
import { dirname, join, resolve } from "node:path";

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
const SOLEUR_LINTER = join(REPO_ROOT, "scripts", "lint-encryption-posture.py");
const PREFLIGHT_SKILL = join(
  REPO_ROOT,
  "plugins",
  "soleur",
  "skills",
  "preflight",
  "SKILL.md",
);

const TMP_BASE = process.env.TMPDIR ?? "/var/tmp";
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
  return spawnSync("python3", [scriptPath, ...args], {
    encoding: "utf8",
    timeout: 15_000,
  });
}

afterAll(() => {
  for (const dir of createdDirs) {
    rmSync(dir, { recursive: true, force: true });
  }
});

describe("preflight Check 12 portable pqc-posture-check.py", () => {
  test("clean synthetic external user repo without Soleur ledger returns PASS (exit 0)", () => {
    const repo = makeUserRepo({
      "src/tls.ts": [
        'import tls from "node:tls";',
        "// Hybrid PQC default with classical TLS 1.2+ fallback for compatibility",
        'export const tlsOpts = { minVersion: "TLSv1.2", maxVersion: "TLSv1.3", ecdhCurve: "X25519MLKEM768:X25519" };',
      ].join("\n"),
      "src/byok.ts": [
        'import { createCipheriv, createHash, publicEncrypt } from "node:crypto";',
        'export const ENVELOPE_VERSION = "SBYK-v1";',
        'export function seal(key: Buffer, iv: Buffer, data: Buffer) {',
        '  const cipher = createCipheriv("aes-256-gcm", key, iv);',
        "  return Buffer.concat([cipher.update(data), cipher.final()]);",
        "}",
        "// Protocol-mandated Git blob SHA-1 and RFC 4122 UUIDv5 SHA-1 must NOT false-positive",
        'export function gitBlobId(payload: Buffer) { return createHash("sha1").update(payload).digest("hex"); }',
        "// Versioned envelope wraps asymmetric key encapsulation",
        'export function wrapWithEnvelope(pub: string, dek: Buffer) { return { envelopeVersion: ENVELOPE_VERSION, ct: publicEncrypt(pub, dek) }; }',
      ].join("\n"),
      "src/ssh.ts": [
        'const resolveKex = () => "mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256";',
        "export const sshArg = `-o KexAlgorithms=${resolveKex()}`;",
      ].join("\n"),
      "config/sshd_config": "KexAlgorithms mlkem768x25519-sha256,curve25519-sha256\n",
      "src/tls.py": [
        "import hashlib, ssl",
        "ctx = ssl.create_default_context()",
        "ctx.minimum_version = ssl.TLSVersion.TLSv1_2",
        "ctx.maximum_version = ssl.TLSVersion.TLSv1_3",
        'd = hashlib.md5(b"x", usedforsecurity=False).hexdigest()',
      ].join("\n"),
    });

    expect(existsSync(join(repo, "scripts", "lint-encryption-posture.py"))).toBe(false);
    expect(existsSync(join(repo, "scripts", "encryption-posture-ledger.json"))).toBe(false);

    const res = runCheck(["--repo-root", repo, "--json"]);
    expect(res.status).toBe(0);
    const parsed = JSON.parse(res.stdout);
    expect(parsed.verdict).toBe("PASS");
    expect(parsed.high).toBe(0);
    expect(parsed.medium).toBe(0);
    expect(parsed.files_scanned).toBeGreaterThanOrEqual(4);
  });

  test("detects every HIGH and MEDIUM rule class and honors advisory-first vs --strict vs --strict-all", () => {
    const repo = makeUserRepo({
      "src/cert.ts": 'export const agent = { rejectUnauthorized: false };\n',
      "src/tls-legacy.ts": 'export const oldTls = { minVersion: "TLSv1.1" };\n',
      "src/tls-cap.ts": 'export const cappedTls = { maxVersion: "TLSv1.2" };\n',
      "src/cipher.ts": [
        'import { createCipheriv } from "node:crypto";',
        'export const c1 = createCipheriv("des-ede3", k, iv);',
        'export const c2 = createCipheriv("aes-128-gcm", k, iv);',
      ].join("\n"),
      "src/hash.ts": [
        'import { createHash, createHmac, pbkdf2Sync } from "node:crypto";',
        'export const h1 = createHash("md5").update("x").digest("hex");',
        'export const h2 = createHmac("sha1", "k").update("x").digest("hex");',
        'export const h3 = pbkdf2Sync("pw", "salt", 100000, 32, "sha1");',
      ].join("\n"),
      "src/kex.ts": 'export const tlsCurve = { ecdhCurve: "prime256v1:secp384r1" };\n',
      "config/ssh.conf": "KexAlgorithms curve25519-sha256,diffie-hellman-group14-sha256\n",
      "src/wrap.ts": [
        'import { publicEncrypt } from "node:crypto";',
        "export const wrapped = publicEncrypt(pubKey, rawSecret);",
      ].join("\n"),
    });

    // Default advisory-first mode: exit 0 even with HIGH + MEDIUM findings
    const advisory = runCheck(["--repo-root", repo]);
    expect(advisory.status).toBe(0);
    expect(advisory.stdout).toMatch(/^PQC_POSTURE_CHECK verdict=ADVISORY files=\d+ high=[1-9]\d* medium=[1-9]\d*/m);

    // JSON mode checks all rule IDs
    const jsonRes = runCheck(["--repo-root", repo, "--json"]);
    expect(jsonRes.status).toBe(0);
    const data = JSON.parse(jsonRes.stdout);
    const ruleIds = new Set((data.findings as Array<{ rule_id: string }>).map((f) => f.rule_id));
    expect(ruleIds.has("cert-verification-defeated")).toBe(true);
    expect(ruleIds.has("legacy-tls")).toBe(true);
    expect(ruleIds.has("broken-symmetric-cipher")).toBe(true);
    expect(ruleIds.has("crypto-md5")).toBe(true);
    expect(ruleIds.has("tls13-cap")).toBe(true);
    expect(ruleIds.has("weak-symmetric-128")).toBe(true);
    expect(ruleIds.has("classical-only-kex")).toBe(true);
    expect(ruleIds.has("crypto-sha1-auth")).toBe(true);
    expect(ruleIds.has("unversioned-key-wrap")).toBe(true);

    // --strict exits 1 when HIGH findings exist
    const strictRes = runCheck(["--repo-root", repo, "--strict"]);
    expect(strictRes.status).toBe(1);
  });

  test("MEDIUM-only repo exits 0 under default and --strict, exits 1 under --strict-all", () => {
    const repo = makeUserRepo({
      "src/a-clean.ts": 'export const ok = { minVersion: "TLSv1.2" };\n',
      "src/b-capped.ts": 'export const capped = { maxVersion: "TLSv1.2" };\n',
    });

    expect(runCheck(["--repo-root", repo]).status).toBe(0);
    expect(runCheck(["--repo-root", repo, "--strict"]).status).toBe(0);
    const strictAll = runCheck(["--repo-root", repo, "--strict-all", "--json"]);
    expect(strictAll.status).toBe(1);
    const data = JSON.parse(strictAll.stdout);
    expect(data.high).toBe(0);
    expect(data.medium).toBe(1);
    expect(data.findings[0].path).toBe("src/b-capped.ts");
    expect(data.findings[0].rule_id).toBe("tls13-cap");
  });

  test("--files-from scans only listed files, skips missing/commented/binary, and refuses symlink escapes", () => {
    const outsideDir = makeTempDir("pqc-outside-");
    const outsideFile = join(outsideDir, "secret.ts");
    writeFileSync(outsideFile, 'export const bad = { rejectUnauthorized: false };\n');

    const repo = makeUserRepo({
      "src/a-clean.ts": 'export const ok = { minVersion: "TLSv1.2" };\n',
      "src/b-bad.ts": 'export const bad = { rejectUnauthorized: false };\n',
      "src/commented.ts": "// rejectUnauthorized: false\n# createHash('md5')\n",
      "src/binary.bin": Buffer.from([0x00, 0x01, 0x02, 0x03]),
      "src/other-ignored.ts": 'export const nope = { rejectUnauthorized: false };\n',
    });
    symlinkSync(outsideFile, join(repo, "src", "escape.ts"));

    const filesList = join(repo, ".files-from.txt");
    writeFileSync(
      filesList,
      [
        "src/a-clean.ts",
        "src/b-bad.ts",
        "src/commented.ts",
        "src/binary.bin",
        "src/escape.ts",
        "src/does-not-exist.ts",
        "../escape-traversal.ts",
      ].join("\n") + "\n",
    );

    const res = runCheck(["--repo-root", repo, "--files-from", filesList, "--json"]);
    expect(res.status).toBe(0);
    const data = JSON.parse(res.stdout);
    expect(data.findings.length).toBe(1);
    expect(data.findings[0].path).toBe("src/b-bad.ts");
    expect(data.findings[0].rule_id).toBe("cert-verification-defeated");
  });

  test("exits 2 on missing --repo-root or unreadable --files-from", () => {
    const badRoot = runCheck(["--repo-root", "/nonexistent/pqc/repo/path"]);
    expect(badRoot.status).toBe(2);
    expect(badRoot.stderr).toContain("pqc-posture-check:");

    const repo = makeUserRepo({ "src/ok.ts": "export const x = 1;\n" });
    const badFiles = runCheck(["--repo-root", repo, "--files-from", join(repo, "missing.txt")]);
    expect(badFiles.status).toBe(2);
    expect(badFiles.stderr).toContain("pqc-posture-check:");
  });

  test("Soleur monorepo branch (scripts/lint-encryption-posture.py --repo-sweep) succeeds and SKILL.md branches cleanly", () => {
    expect(existsSync(SOLEUR_LINTER)).toBe(true);
    const sweep = spawnSync("python3", [SOLEUR_LINTER, "--repo-sweep"], {
      cwd: REPO_ROOT,
      encoding: "utf8",
      timeout: 30_000,
    });
    expect(sweep.status).toBe(0);

    const skillText = readFileSync(PREFLIGHT_SKILL, "utf8");
    expect(skillText).toContain("if [[ -f scripts/lint-encryption-posture.py ]]; then");
    expect(skillText).toContain('python3 "${CLAUDE_PLUGIN_ROOT}/skills/preflight/scripts/pqc-posture-check.py"');
    const matches = skillText.match(/python3 scripts\/lint-encryption-posture\.py/g) ?? [];
    expect(matches.length).toBe(1);
  });

  test("mutation check: disabling scan_file breaks --strict detection", () => {
    const src = readFileSync(SCRIPT, "utf8");
    const mutated = src.replace(
      "def scan_file(rel_path: str, abs_path: Path) -> list[dict[str, object]]:",
      "def scan_file(rel_path: str, abs_path: Path) -> list[dict[str, object]]:\n    return []",
    );
    expect(mutated).not.toBe(src);

    const mutDir = makeTempDir("pqc-mutant-");
    const mutScript = join(mutDir, "pqc-posture-check-mutant.py");
    writeFileSync(mutScript, mutated);
    chmodSync(mutScript, 0o755);

    const repo = makeUserRepo({
      "src/bad.ts": 'export const agent = { rejectUnauthorized: false };\n',
    });
    expect(runCheck(["--repo-root", repo, "--strict"], SCRIPT).status).toBe(1);
    expect(runCheck(["--repo-root", repo, "--strict"], mutScript).status).toBe(0);
  });
});
