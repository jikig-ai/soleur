import { afterEach, describe, expect, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SKILL_DIR = join(REPO_ROOT, "plugins/soleur/skills/verification-scaffold");
const TEMPLATE_PATH = join(SKILL_DIR, "references/guards/pqc-crypto-lint.py.template");

const tempDirs: string[] = [];

function makeTempDir(prefix = "pqc-crypto-lint-"): string {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function cleanGitEnv(extra?: Record<string, string>): NodeJS.ProcessEnv {
  const env: NodeJS.ProcessEnv = {};
  for (const [k, v] of Object.entries(process.env)) {
    if (k.startsWith("GIT_")) continue;
    env[k] = v;
  }
  return { ...env, ...extra };
}

function renderScript(mode: "advisory" | "enforce" = "advisory", mutate?: (src: string) => string): string {
  const raw = readFileSync(TEMPLATE_PATH, "utf8");
  const stamped = raw.replaceAll("@MODE@", mode);
  const finalSrc = mutate ? mutate(stamped) : stamped;
  if (mutate && finalSrc === stamped) {
    throw new Error("Mutation had no effect on template source");
  }
  const dir = makeTempDir("pqc-script-");
  const scriptPath = join(dir, "pqc-crypto-lint.py");
  writeFileSync(scriptPath, finalSrc, "utf8");
  chmodSync(scriptPath, 0o755);
  return scriptPath;
}

function writeFixture(root: string, relPath: string, content: string | Buffer): string {
  const full = join(root, relPath);
  mkdirSync(dirname(full), { recursive: true });
  writeFileSync(full, content);
  return full;
}

interface LintFinding {
  path: string;
  line: number;
  severity: "HIGH" | "MEDIUM";
  rule_id: string;
  remedy: string;
}

interface LintReport {
  mode: "advisory" | "enforce";
  verdict: "PASS" | "ADVISORY" | "FAIL";
  files_scanned: number;
  skipped_oversized: number;
  truncated: boolean;
  high: number;
  medium: number;
  findings: LintFinding[];
}

function runLint(
  scriptPath: string,
  args: string[],
  opts?: { cwd?: string; env?: Record<string, string> },
): { status: number | null; stdout: string; stderr: string; report?: LintReport } {
  const res = spawnSync("python3", ["-I", scriptPath, ...args], {
    cwd: opts?.cwd,
    env: cleanGitEnv(opts?.env),
    encoding: "utf8",
  });
  let report: LintReport | undefined;
  if (args.includes("--json") && res.stdout.trim().startsWith("{")) {
    report = JSON.parse(res.stdout) as LintReport;
  }
  return { status: res.status, stdout: res.stdout, stderr: res.stderr, report };
}

function git(cwd: string, args: string[]): void {
  const res = spawnSync("git", args, { cwd, env: cleanGitEnv(), encoding: "utf8" });
  if (res.status !== 0) {
    throw new Error(`git ${args.join(" ")} failed (${res.status}): ${res.stderr}`);
  }
}

function syntheticAge1(ch = "q"): string {
  return "age1" + ch.repeat(58);
}

function syntheticAge1Pq(ch = "p"): string {
  return "age1pq1" + ch.repeat(64);
}

afterEach(() => {
  while (tempDirs.length > 0) {
    const dir = tempDirs.pop();
    if (dir) rmSync(dir, { recursive: true, force: true });
  }
});

describe("pqc-crypto-lint template hygiene & portability", () => {
  test("template exists, contains single @MODE@ stamp, zero Soleur/egress/GNU tokens", () => {
    const src = readFileSync(TEMPLATE_PATH, "utf8");
    expect(src.match(/@MODE@/g)?.length).toBe(1);
    expect(src).toMatch(/^DEFAULT_MODE\s*=\s*"@MODE@"/m);
    expect(src).not.toMatch(/SOLEUR_|knowledge-base\/|plugins\/soleur/);

    const nonCommentLines = src
      .split("\n")
      .filter((line) => !/^[ \t]*#/.test(line))
      .join("\n");
    expect(nonCommentLines).not.toMatch(/curl|wget|https?:\/\//);
    expect(nonCommentLines).not.toMatch(
      /sed -i|readlink -f|realpath|stat -c|date -d|\/usr\/bin\/time|(^|[;&| ])bc |mapfile/,
    );
    expect(nonCommentLines).not.toMatch(/(^|[^_a-zA-Z])timeout [0-9]/);
    // Python 3.9+ compatibility guards
    expect(nonCommentLines).not.toMatch(/slots\s*=\s*True/);
    expect(nonCommentLines).not.toMatch(/\bimport\s+tomllib\b/);
  });
});

describe("pqc-crypto-lint must-PASS clean hybrid & compatible repo", () => {
  test("produces 0 findings on clean hybrid/compatible patterns across languages", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-clean-");
    const ageClassic = syntheticAge1("x");
    const agePq = syntheticAge1Pq("y");

    writeFixture(
      repo,
      "src/tls.ts",
      [
        'export const autoTls = { minVersion: "TLSv1.2", ecdhCurve: "auto" };',
        'export const defaultTls = { ecdhCurve: "default" };',
        'export const envTls = { ecdhCurve: "${TLS_GROUPS}" };',
        'export const hybridTls = { ecdhCurve: "X25519MLKEM768:X25519:P-256" };',
        'export const sym = crypto.createCipheriv("aes-256-gcm", key, iv);',
        'export const chacha = crypto.createCipheriv("chacha20-poly1305", key, iv);',
        'export const sha256 = crypto.createHash("sha256").update(data).digest("hex");',
        'export const nonSecSha1 = crypto.createHash("sha1").update(etag).digest("hex");',
        "export const kms = kmsClient.wrapKey(dek);",
        'export const aesKw = crypto.subtle.wrapKey("raw", key, kek, { name: "AES-KW" });',
        "const envelopeVersion = 2;",
        "export const wrapped = crypto.publicEncrypt(pub, dek);",
        'const s = "a // b"; const format_version = 1; crypto.publicEncrypt(pub, dek);',
        'export const aes256Web = { name: "AES-GCM", length: 256 };',
      ].join("\n"),
    );

    writeFixture(
      repo,
      "nginx/site.conf",
      [
        "ssl_protocols TLSv1.2 TLSv1.3;",
        "ssl_ecdh_curve auto;",
        "location /* { return 200; }",
      ].join("\n"),
    );

    writeFixture(
      repo,
      "ssh/sshd_config",
      [
        "KexAlgorithms mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com,curve25519-sha256",
        "KexAlgorithms +diffie-hellman-group14-sha256",
        "KexAlgorithms ^mlkem768x25519-sha256",
      ].join("\n"),
    );

    writeFixture(
      repo,
      "cmd/tls.go",
      [
        "package main",
        "var cfg1 = &tls.Config{CurvePreferences: []tls.CurveID{}}",
        "var cfg2 = &tls.Config{",
        "  CurvePreferences: []tls.CurveID{",
        "    tls.X25519MLKEM768,",
        "    tls.X25519,",
        "  },",
        "}",
      ].join("\n"),
    );

    writeFixture(
      repo,
      "envoy/cluster.yaml",
      [
        "ecdh_curves: []",
        "tls_params:",
        "  ecdh_curves:",
        "    - X25519MLKEM768",
        "    - X25519",
      ].join("\n"),
    );

    writeFixture(
      repo,
      "py/hash.py",
      [
        "import hashlib",
        "a = hashlib.md5(foo(bar(x)), usedforsecurity=False)",
        "b = hashlib.md5(",
        '    val.encode("utf-8"),',
        "    usedforsecurity=False,",
        ")",
        'c = hashlib.new("md5", b"etag", usedforsecurity=False)',
        "d = hashlib.sha1(b'git-blob-id')",
        "ctx.minimum_version = ssl.TLSVersion.TLSv1_2",
      ].join("\n"),
    );

    writeFixture(
      repo,
      ".sops.yaml",
      [
        "creation_rules:",
        "  - age: >-",
        `      ${agePq},`,
        `      ${ageClassic}`,
      ].join("\n"),
    );

    // Ignored surfaces: comments, test files, minified JS, lockfiles, binary
    writeFixture(
      repo,
      "src/comments.ts",
      [
        '// maxVersion: "TLSv1.2"',
        "/* KexAlgorithms curve25519-sha256",
        '   createCipheriv("des-ede3", k, iv)',
        "*/",
      ].join("\n"),
    );
    writeFixture(repo, "src/example.test.ts", 'const x = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "tests/legacy.py", "hashlib.md5(b'x')\n");
    writeFixture(repo, "dist/bundle.min.js", 'const x = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "package-lock.json", '{"maxVersion": "TLSv1.2"}\n');
    writeFixture(repo, "src/blob.bin.ts", Buffer.from([0x00, 0x01, 0x02, 0x6d, 0x64, 0x35]));

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
    expect(res.report?.verdict).toBe("PASS");
    expect(res.report?.files_scanned).toBeGreaterThanOrEqual(7);
    expect(res.report?.findings).toEqual([]);
  });
});

describe("pqc-crypto-lint positive detection across all 10 rule IDs (11 arms)", () => {
  test("fires every rule ID on exact lines and verifies Node 20/22 LTS-safe remedies", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-positive-");
    const ageClassic = syntheticAge1("z");

    writeFixture(
      repo,
      "src/tls.c",
      [
        "#define LEGACY_VER TLS1_1_VERSION",
        'SSL_CTX_set1_groups_list(ctx, "X25519:P-256");',
      ].join("\n"),
    );
    writeFixture(
      repo,
      "conf/openssl.cnf",
      [
        "[system_default_sect]",
        "MinProtocol = TLSv1.1",
        "MaxProtocol = TLSv1.2",
        "Groups = X25519:P-256",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "src/node.ts",
      [
        'const a = { maxVersion: "TLSv1.2" };',
        'const b = { ecdhCurve: "prime256v1" };',
        'const c = crypto.createCipheriv("des-ede3", k, iv);',
        'const d = crypto.createCipheriv("aes-128-gcm", k, iv);',
        'const e = crypto.createCipheriv("aes128", k, iv);',
        'const f = crypto.hkdfSync("md5", key, salt, info, 32);',
        'const g = crypto.createHmac("sha-1", key);',
        'const h = crypto.subtle.generateKey({ name: "AES-GCM", length: 128 }, true, ["encrypt"]);',
        'const i = crypto.subtle.sign({ name: "HMAC", hash: "SHA-1" }, key, data);',
        "const j = crypto.publicEncrypt(pubKey, dek);",
        'const k = crypto.subtle.wrapKey("raw", dek, pub, { name: "RSA-OAEP" });',
      ].join("\n"),
    );
    writeFixture(
      repo,
      "src/app.py",
      [
        "import ssl, hashlib",
        "ctx = ssl.SSLContext(ssl.PROTOCOL_TLSv1_2)",
        "ctx.set_ecdh_curve('prime256v1')",
        "x = hashlib.md5(b'secret')",
        'y = hashlib.new("md5", b"secret")',
        "z = algorithms.AES128(key)",
        "w = padding.OAEP(mgf=m, algorithm=h, label=None)",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "src/app.rb",
      [
        "ctx.ssl_version = :TLSv1_2",
        'c = OpenSSL::Cipher.new("aes-128-cbc")',
        'h = OpenSSL::HMAC.hexdigest("sha1", key, data)',
      ].join("\n"),
    );
    writeFixture(
      repo,
      "nginx/legacy.conf",
      [
        "ssl_protocols TLSv1.2;",
        "ssl_ecdh_curve prime256v1:secp384r1;",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "haproxy/haproxy.cfg",
      [
        "ssl-default-bind-curves X25519:P-256",
        "bind *:443 ssl crt /etc/ssl/cert.pem no-tlsv13 curves P-256:P-384",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "envoy/bad.yaml",
      [
        "tls_params:",
        "  ecdh_curves:",
        "  - P-256",
        "  - X25519",
        "  sibling_key: mlkem",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "cmd/bad.go",
      [
        "package main",
        "var c1 = &tls.Config{CurvePreferences: []tls.CurveID{tls.X25519}}",
        "var c2 = &tls.Config{",
        "  CurvePreferences: []tls.CurveID{",
        "    tls.CurveP256,",
        "  },",
        "}",
        "var _ = rsa.EncryptOAEP(h, r, pub, msg, nil)",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "ssh/sshd_config",
      [
        "kexalgorithms curve25519-sha256,ecdh-sha2-nistp256",
        "KexAlgorithms -mlkem768x25519-sha256,sntrup761x25519-sha512@openssh.com",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "scripts/enc.sh",
      [
        "#!/usr/bin/env bash",
        'openssl enc  -DES-CBC -in a -out b',
        'openssl enc "-aes-128-cbc" -in a -out b',
        "openssl enc -AES128 -in a -out b",
        `age -r ${ageClassic} secret.txt`,
      ].join("\n"),
    );
    writeFixture(repo, ".sops.yaml", `creation_rules:\n  - age: ${ageClassic}\n`);

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const findings = res.report?.findings ?? [];
    const byRule = new Map<string, LintFinding[]>();
    for (const f of findings) {
      const list = byRule.get(f.rule_id) ?? [];
      list.push(f);
      byRule.set(f.rule_id, list);
    }

    const expectedRules = [
      "legacy-tls",
      "tls13-cap",
      "classical-tls-kex",
      "classical-ssh-kex",
      "broken-symmetric-cipher",
      "weak-symmetric-128",
      "crypto-md5",
      "crypto-sha1-auth",
      "classical-age-recipient",
      "unversioned-key-wrap",
    ];
    for (const ruleId of expectedRules) {
      expect(byRule.get(ruleId)?.length ?? 0).toBeGreaterThan(0);
    }

    // Specific line assertions across languages
    expect(findings.some((f) => f.path === "src/tls.c" && f.line === 1 && f.rule_id === "legacy-tls")).toBe(true);
    expect(findings.some((f) => f.path === "src/tls.c" && f.line === 2 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "conf/openssl.cnf" && f.line === 4 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "envoy/bad.yaml" && f.line === 2 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "cmd/bad.go" && f.line === 2 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "cmd/bad.go" && f.line === 4 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "ssh/sshd_config" && f.line === 1 && f.rule_id === "classical-ssh-kex")).toBe(true);
    expect(findings.some((f) => f.path === "ssh/sshd_config" && f.line === 2 && f.rule_id === "classical-ssh-kex")).toBe(true);
    expect(findings.some((f) => f.path === ".sops.yaml" && f.line === 2 && f.rule_id === "classical-age-recipient")).toBe(true);

    // Node 20/22 LTS safety check on classical-tls-kex remedy
    for (const f of byRule.get("classical-tls-kex") ?? []) {
      expect(f.remedy).toContain("auto");
      expect(f.remedy).toContain("Node 20/22");
    }
  });
});

describe("pqc-crypto-lint modes, exit codes, and CLI validation", () => {
  test("advisory exits 0 with ADVISORY; --strict and enforce exit 1; invalid args exit 2", () => {
    const advScript = renderScript("advisory");
    const enfScript = renderScript("enforce");
    const repo = makeTempDir("pqc-modes-");
    writeFixture(repo, "app.ts", 'export const t = { maxVersion: "TLSv1.2" };\n');

    const adv = runLint(advScript, ["--repo-root", repo, "--json"]);
    expect(adv.status).toBe(0);
    expect(adv.report?.mode).toBe("advisory");
    expect(adv.report?.verdict).toBe("ADVISORY");
    expect(adv.report?.findings.length).toBe(1);

    const strict = runLint(advScript, ["--repo-root", repo, "--strict", "--json"]);
    expect(strict.status).toBe(1);
    expect(strict.report?.mode).toBe("enforce");
    expect(strict.report?.verdict).toBe("FAIL");

    const modeEnf = runLint(advScript, ["--repo-root", repo, "--mode", "enforce"]);
    expect(modeEnf.status).toBe(1);
    expect(modeEnf.stdout).toContain("PQC_CRYPTO_LINT mode=enforce verdict=FAIL files=1");

    const stampedEnf = runLint(enfScript, ["--repo-root", repo]);
    expect(stampedEnf.status).toBe(1);
    expect(stampedEnf.stdout).toContain("PQC_CRYPTO_LINT mode=enforce verdict=FAIL");

    // Exit 2 on invalid combinations & operational errors
    expect(runLint(advScript, ["--repo-root", repo, "--mode", "advisory", "--strict"]).status).toBe(2);
    expect(runLint(advScript, ["--repo-root", repo, "--staged", "--files-from", "x"]).status).toBe(2);
    expect(runLint(advScript, ["--repo-root", join(repo, "nope")]).status).toBe(2);
    expect(runLint(advScript, ["--repo-root", repo, "--max-file-bytes", "0"]).status).toBe(2);
  });
});

describe("pqc-crypto-lint anti-bypass: multi-call, negation, comment splitting, and waivers", () => {
  test("blocks multi-call masking, comment bypasses, negation bypasses, and multi-line spillover", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-bypass-");

    writeFixture(
      repo,
      "src/bypasses.py",
      [
        'a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"bad")',
        "bad = hashlib.md5(",
        "    secret",
        ")",
        "ok = hashlib.md5(x, usedforsecurity=False)",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "src/bypasses.ts",
      [
        '/* header */ const tlsOpts = { maxVersion: "TLSv1.2" };',
        'const c1 = { ecdhCurve: "prime256v1" }; // TODO: mlkem',
        'const c2 = { ecdhCurve: "X25519:-X25519MLKEM768" };',
        "crypto.publicEncrypt(pub, dek)//envelopeVersion",
        "crypto.publicEncrypt(pub, dek)/*envelopeVersion*/",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "ssh/sshd_config",
      "KexAlgorithms curve25519-sha256,-mlkem768x25519-sha256\n",
    );

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const findings = res.report?.findings ?? [];
    expect(findings.some((f) => f.path === "src/bypasses.py" && f.line === 1 && f.rule_id === "crypto-md5")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.py" && f.line === 2 && f.rule_id === "crypto-md5")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.ts" && f.line === 1 && f.rule_id === "tls13-cap")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.ts" && f.line === 2 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.ts" && f.line === 3 && f.rule_id === "classical-tls-kex")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.ts" && f.line === 4 && f.rule_id === "unversioned-key-wrap")).toBe(true);
    expect(findings.some((f) => f.path === "src/bypasses.ts" && f.line === 5 && f.rule_id === "unversioned-key-wrap")).toBe(true);
    expect(findings.some((f) => f.path === "ssh/sshd_config" && f.line === 1 && f.rule_id === "classical-ssh-kex")).toBe(true);
  });

  test("enforces fail-closed inline waivers (same-line, preceding standalone comment, rule-scoped)", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-waiver-");

    writeFixture(
      repo,
      "src/waivers.ts",
      [
        'const ok1 = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow legacy-partner-webhook',
        "// pqc-crypto-lint:allow[tls13-cap] vendor-tls12-gateway",
        'const ok2 = { maxVersion: "TLSv1.2" };',
        'const ok3 = { maxVersion: "TLSv1.2" }; /* pqc-crypto-lint:allow legacy-c-api */',
        // Fail-closed cases below:
        'const bad1 = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow',
        'const bad2 = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow[tls13-cap]',
        'const bad3 = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow[unknown-rule] reason',
        'const bad4 = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow[crypto-md5] wrong-rule',
        "// pqc-crypto-lint:allow valid-reason-but-blank-line",
        "",
        'const bad5 = { maxVersion: "TLSv1.2" };',
        'const msg = "pqc-crypto-lint:allow fake-in-string"; const bad6 = { maxVersion: "TLSv1.2" };',
      ].join("\n"),
    );

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const lines = (res.report?.findings ?? []).map((f) => f.line).sort((a, b) => a - b);
    expect(lines).toEqual([5, 6, 7, 8, 11, 12]);
    expect(res.stderr).toContain("WARN: ignoring reasonless pqc-crypto-lint:allow");
    expect(res.stderr).toContain("WARN: unknown rule_id in pqc-crypto-lint:allow");
  });
});

describe("pqc-crypto-lint --staged blob scanning, symlink confinement, and ReDoS bounds", () => {
  test("--staged scans regular index blobs only (unborn & committed HEAD), skips unstaged/symlinks/oversized", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-staged-");
    git(repo, ["init", "-q"]);
    git(repo, ["config", "user.email", "t@example.com"]);
    git(repo, ["config", "user.name", "Test"]);

    const ageClassic = syntheticAge1("m");
    writeFixture(repo, "staged.ts", 'export const t = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "unstaged.ts", 'export const u = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "big.ts", 'export const big = "' + "a".repeat(2048) + '";\n');
    symlinkSync(ageClassic, join(repo, "link.txt"));

    git(repo, ["add", "staged.ts", "big.ts", "link.txt"]);
    // Revert staged.ts ONLY in the working tree to prove index blob is scanned
    writeFixture(repo, "staged.ts", 'export const t = { minVersion: "TLSv1.2" };\n');

    // Unborn HEAD
    const unborn = runLint(script, ["--repo-root", repo, "--staged", "--max-file-bytes", "1024", "--strict", "--json"]);
    expect(unborn.status).toBe(1);
    expect(unborn.report?.findings.length).toBe(1);
    expect(unborn.report?.findings[0]?.path).toBe("staged.ts");
    expect(unborn.report?.skipped_oversized).toBe(1);

    // Commit clean baseline, then re-test on committed HEAD
    git(repo, ["reset", "-q"]);
    writeFixture(repo, "clean.ts", 'export const ok = { minVersion: "TLSv1.2" };\n');
    git(repo, ["add", "clean.ts"]);
    git(repo, ["commit", "-q", "-m", "init"]);

    writeFixture(repo, "staged2.ts", 'export const t2 = { ecdhCurve: "prime256v1" };\n');
    git(repo, ["add", "staged2.ts", "big.ts", "link.txt"]);
    writeFixture(repo, "staged2.ts", 'export const t2 = { ecdhCurve: "auto" };\n');

    const committed = runLint(script, ["--repo-root", repo, "--staged", "--max-file-bytes", "1024", "--strict", "--json"]);
    expect(committed.status).toBe(1);
    expect(committed.report?.findings.length).toBe(1);
    expect(committed.report?.findings[0]?.path).toBe("staged2.ts");
    expect(committed.report?.findings[0]?.rule_id).toBe("classical-tls-kex");
    expect(committed.report?.skipped_oversized).toBe(1);
  });

  test("enforces symlink escape confinement and dotfile ./ stripping without .lstrip('./') bug", () => {
    const script = renderScript("advisory");
    const outer = makeTempDir("pqc-outer-");
    const repo = makeTempDir("pqc-inner-");
    const secretOutside = writeFixture(outer, "outside.ts", 'const x = { maxVersion: "TLSv1.2" };\n');
    symlinkSync(secretOutside, join(repo, "escape.ts"));

    const ageClassic = syntheticAge1("k");
    writeFixture(repo, ".env", `AGE_RECIPIENT=${ageClassic}\n`);
    writeFixture(repo, ".sops.yaml", `creation_rules:\n  - age: ${ageClassic}\n`);
    const listFile = writeFixture(
      outer,
      "files.txt",
      ["./.env", ".sops.yaml", ".", "./.", "../outside.ts", "escape.ts"].join("\n") + "\n",
    );

    const res = runLint(script, ["--repo-root", repo, "--files-from", listFile, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const paths = (res.report?.findings ?? []).map((f) => f.path).sort();
    expect(paths).toEqual([".env", ".sops.yaml"]);
  });

  test("stays strictly linear (< 250 ms) on 36-50 KB adversarial ReDoS inputs", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-redos-");

    writeFixture(
      repo,
      "adv1.sh",
      "openssl enc " + " -a ".repeat(10_000) + " -aes-256-gcm\n",
    );
    writeFixture(
      repo,
      "adv2.py",
      "hashlib.md5(" + "(".repeat(20_000) + "x" + ")".repeat(20_000) + "\n",
    );
    writeFixture(
      repo,
      "adv3.conf",
      "ssl_protocols " + " ".repeat(45_000) + "\nGroups = " + "X25519:".repeat(5_000) + "\n",
    );
    writeFixture(
      repo,
      "adv4.yaml",
      `# ${syntheticAge1Pq("a")}${"a".repeat(1890)}\nage: ${syntheticAge1Pq("b")}${"b".repeat(1890)}\n`,
    );

    const t0 = performance.now();
    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    const elapsedMs = performance.now() - t0;
    expect(res.status === 0 || res.status === 1).toBe(true);
    expect(elapsedMs).toBeLessThan(1500);
    // Measure pure Python scan time (excluding process spawn overhead) via single-file check
    const pyCheck = spawnSync(
      "python3",
      [
        "-I",
        "-c",
        `import importlib.util, time, pathlib, sys
spec = importlib.util.spec_from_file_location("lint", sys.argv[1])
mod = importlib.util.module_from_spec(spec); sys.modules["lint"] = mod; spec.loader.exec_module(mod)
root = pathlib.Path(sys.argv[2])
for p in sorted(root.iterdir()):
    raw = p.read_bytes()
    t0 = time.perf_counter()
    mod.scan_bytes(p.name, raw, 1024 * 1024)
    dt = (time.perf_counter() - t0) * 1000
    assert dt < 250, f"{p.name} took {dt:.1f}ms"
print("OK")`,
        script,
        repo,
      ],
      { encoding: "utf8" },
    );
    expect(pyCheck.status).toBe(0);
    expect(pyCheck.stdout.trim()).toBe("OK");
  });
});

describe("Guard 1 mutation matrix (anti-vacuity)", () => {
  test("Mutation 1: removing 'age1' from PREFILTER_LITERALS causes classical-age-recipient to go missed", () => {
    const mutated = renderScript("advisory", (src) => src.replace('"age1",', ""));
    const repo = makeTempDir("pqc-mut1-");
    writeFixture(repo, ".sops.yaml", `age: ${syntheticAge1("n")}\n`);
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
    expect(res.report?.findings.length).toBe(0);
  });

  test("Mutation 2: replacing finditer with search lets excluded first call mask vulnerable second call", () => {
    const mutated = renderScript("advisory", (src) =>
      src.replace(
        "for match in rule.pattern.finditer(code_line):",
        "m = rule.pattern.search(code_line)\n            for match in ([m] if m else []):",
      ),
    );
    const repo = makeTempDir("pqc-mut2-");
    writeFixture(repo, "a.py", 'a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"bad")\n');
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
  });

  test("PREFILTER_LITERALS passes every isolated single-line rule arm across all 10 rule IDs", () => {
    const script = renderScript("advisory");
    const ageClassic = syntheticAge1("r");
    const cases: Array<{ file: string; line: string; rule: string }> = [
      { file: "a.c", line: "#define V TLS1_1_VERSION\n", rule: "legacy-tls" },
      { file: "b.ts", line: 'const x = { maxVersion: "TLSv1.2" };\n', rule: "tls13-cap" },
      { file: "c.conf", line: "ssl_protocols TLSv1.2;\n", rule: "tls13-cap" },
      { file: "d.cnf", line: "Groups = X25519:P-256\n", rule: "classical-tls-kex" },
      { file: "e.cfg", line: "bind *:443 curves P-256:P-384\n", rule: "classical-tls-kex" },
      { file: "sshd_config", line: "KexAlgorithms curve25519-sha256\n", rule: "classical-ssh-kex" },
      { file: "ssh_config", line: "KexAlgorithms -mlkem768x25519-sha256\n", rule: "classical-ssh-kex" },
      { file: "f.sh", line: "openssl enc -des3 -in a -out b\n", rule: "broken-symmetric-cipher" },
      { file: "g.ts", line: 'const k = { name: "AES-GCM", length: 128 };\n', rule: "weak-symmetric-128" },
      { file: "h.py", line: "import hashlib\nhashlib.md5(b'x')\n", rule: "crypto-md5" },
      { file: "i.ts", line: 'crypto.subtle.sign({ name: "HMAC", hash: "SHA-1" }, k, d);\n', rule: "crypto-sha1-auth" },
      { file: ".sops.yaml", line: `age: ${ageClassic}\n`, rule: "classical-age-recipient" },
      { file: "j.go", line: "rsa.EncryptOAEP(h, r, pub, msg, nil)\n", rule: "unversioned-key-wrap" },
    ];
    for (const c of cases) {
      const repo = makeTempDir("pqc-prefilter-");
      writeFixture(repo, c.file, c.line);
      const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
      expect(res.status).toBe(1);
      expect(res.report?.findings.some((f) => f.rule_id === c.rule)).toBe(true);
    }
  });

  test("Mutation 4: accepting reasonless waivers suppresses finding (fail-closed guard proven)", () => {
    const mutated = renderScript("advisory", (src) =>
      src.replaceAll("if len(reason_raw) < 3 or not _ALNUM_RE.search(reason_raw):", "if False:"),
    );
    const repo = makeTempDir("pqc-mut4-");
    writeFixture(repo, "a.ts", 'const x = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow\n');
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
  });

  test("Mutation 5: dropping negative lookbehind on HYBRID_KEX_RE lets -X25519MLKEM768 suppress finding", () => {
    const mutated = renderScript("advisory", (src) =>
      src.replaceAll("(?<![A-Za-z0-9_!-])", ""),
    );
    const repo = makeTempDir("pqc-mut5-");
    writeFixture(repo, "a.ts", 'const x = { ecdhCurve: "X25519:-X25519MLKEM768" };\n');
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
  });
});
