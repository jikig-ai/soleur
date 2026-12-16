import { afterEach, describe, expect, setDefaultTimeout, test } from "bun:test";
import { spawnSync } from "node:child_process";
import {
  chmodSync,
  mkdtempSync,
  mkdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  unlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { gitCleanEnv } from "./lib/git-clean-env";
import { gitFixtureEnv } from "./lib/git-fixture-env";

setDefaultTimeout(30_000);

const REPO_ROOT = resolve(import.meta.dir, "../../..");
const SKILL_DIR = join(REPO_ROOT, "plugins/soleur/skills/verification-scaffold");
const TEMPLATE_PATH = join(SKILL_DIR, "references/guards/pqc-crypto-lint.py.template");
const SPAWN_TIMEOUT_MS = 15_000;

const tempDirs: string[] = [];

function makeTempDir(prefix = "pqc-crypto-lint-"): string {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  tempDirs.push(dir);
  return dir;
}

function renderScript(
  mode: "advisory" | "enforce" = "advisory",
  mutate?: (src: string) => string,
  destPath?: string,
): string {
  const raw = readFileSync(TEMPLATE_PATH, "utf8");
  const stamped = raw.replaceAll("@MODE@", mode);
  const finalSrc = mutate ? mutate(stamped) : stamped;
  if (mutate && finalSrc === stamped) {
    throw new Error("Mutation had no effect on template source");
  }
  const scriptPath = destPath ?? join(makeTempDir("pqc-script-"), "pqc-crypto-lint.py");
  mkdirSync(dirname(scriptPath), { recursive: true });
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
  readonly path: string;
  readonly line: number;
  readonly severity: "HIGH" | "MEDIUM";
  readonly rule_id: string;
  readonly remedy: string;
}

interface LintReport {
  readonly mode: "advisory" | "enforce";
  readonly verdict: "PASS" | "ADVISORY" | "FAIL";
  readonly files_scanned: number;
  readonly skipped_oversized: number;
  readonly truncated: boolean;
  readonly high: number;
  readonly medium: number;
  readonly warnings: readonly string[];
  readonly findings: readonly LintFinding[];
}

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function parseLintReport(raw: string): LintReport {
  const parsed: unknown = JSON.parse(raw);
  if (!isRecord(parsed)) throw new Error("LintReport must be an object");
  const mode = parsed["mode"];
  const verdict = parsed["verdict"];
  if (mode !== "advisory" && mode !== "enforce") throw new Error(`Invalid mode: ${String(mode)}`);
  if (verdict !== "PASS" && verdict !== "ADVISORY" && verdict !== "FAIL") {
    throw new Error(`Invalid verdict: ${String(verdict)}`);
  }
  const files_scanned = parsed["files_scanned"];
  const skipped_oversized = parsed["skipped_oversized"];
  const truncated = parsed["truncated"];
  const high = parsed["high"];
  const medium = parsed["medium"];
  const warningsRaw = parsed["warnings"];
  const findingsRaw = parsed["findings"];
  if (
    typeof files_scanned !== "number" ||
    typeof skipped_oversized !== "number" ||
    typeof truncated !== "boolean" ||
    typeof high !== "number" ||
    typeof medium !== "number" ||
    !Array.isArray(warningsRaw) ||
    !Array.isArray(findingsRaw)
  ) {
    throw new Error(`Malformed LintReport fields: ${raw}`);
  }
  const warnings: string[] = [];
  for (const w of warningsRaw) {
    if (typeof w !== "string") throw new Error(`Malformed warning entry: ${String(w)}`);
    warnings.push(w);
  }
  const findings: LintFinding[] = [];
  for (const item of findingsRaw) {
    if (!isRecord(item)) throw new Error("Finding must be an object");
    const sev = item["severity"];
    if (
      typeof item["path"] !== "string" ||
      typeof item["line"] !== "number" ||
      (sev !== "HIGH" && sev !== "MEDIUM") ||
      typeof item["rule_id"] !== "string" ||
      typeof item["remedy"] !== "string"
    ) {
      throw new Error(`Malformed finding entry: ${JSON.stringify(item)}`);
    }
    findings.push({
      path: item["path"],
      line: item["line"],
      severity: sev,
      rule_id: item["rule_id"],
      remedy: item["remedy"],
    });
  }
  return {
    mode,
    verdict,
    files_scanned,
    skipped_oversized,
    truncated,
    high,
    medium,
    warnings,
    findings,
  };
}

interface RunResult {
  readonly status: number | null;
  readonly stdout: string;
  readonly stderr: string;
  readonly report: LintReport | undefined;
}

function runLint(
  scriptPath: string,
  args: readonly string[],
  opts?: { readonly cwd?: string; readonly fixtureRoot?: string },
): RunResult {
  const env = opts?.fixtureRoot ? gitFixtureEnv(opts.fixtureRoot) : gitCleanEnv();
  const res = spawnSync("python3", ["-I", scriptPath, ...args], {
    ...(opts?.cwd !== undefined ? { cwd: opts.cwd } : {}),
    env,
    encoding: "utf8",
    timeout: SPAWN_TIMEOUT_MS,
  });
  if (res.error) {
    throw new Error(`python3 spawn failed: ${res.error.message} (signal=${String(res.signal)})`);
  }
  const stdout = res.stdout ?? "";
  const stderr = res.stderr ?? "";
  let report: LintReport | undefined;
  if (args.includes("--json") && (res.status === 0 || res.status === 1)) {
    report = parseLintReport(stdout);
  } else if (args.includes("--json") && stdout.trim().startsWith("{")) {
    report = parseLintReport(stdout);
  }
  return { status: res.status, stdout, stderr, report };
}

function git(cwd: string, args: readonly string[]): void {
  const res = spawnSync("git", [...args], {
    cwd,
    env: gitFixtureEnv(cwd),
    encoding: "utf8",
    timeout: SPAWN_TIMEOUT_MS,
  });
  if (res.error || res.status !== 0) {
    throw new Error(
      `git ${args.join(" ")} failed (status=${String(res.status)}, err=${res.error?.message ?? "none"}): ${res.stderr ?? ""}`,
    );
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

describe("pqc-crypto-lint template hygiene, portability & self-scan safety", () => {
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
    expect(nonCommentLines).not.toMatch(/slots\s*=\s*True/);
    expect(nonCommentLines).not.toMatch(/\bimport\s+tomllib\b/);
  });

  test("excludes itself in full-tree scan and --staged blob scan inside a scaffolded repo", () => {
    const repo = makeTempDir("pqc-self-");
    git(repo, ["init", "-q"]);
    const emitted = renderScript("advisory", undefined, join(repo, "scripts/verification/pqc-crypto-lint.py"));
    writeFixture(repo, "src/app.ts", 'export const ok = { minVersion: "TLSv1.2", ecdhCurve: "auto" };\n');

    const full = runLint(emitted, ["--repo-root", repo, "--strict", "--json"], { fixtureRoot: repo });
    expect(full.status).toBe(0);
    expect(full.report?.verdict).toBe("PASS");
    expect(full.report?.files_scanned).toBe(1);
    expect(full.report?.findings).toEqual([]);

    git(repo, ["add", "scripts/verification/pqc-crypto-lint.py", "src/app.ts"]);
    const staged = runLint(emitted, ["--repo-root", repo, "--staged", "--strict", "--json"], { fixtureRoot: repo });
    expect(staged.status).toBe(0);
    expect(staged.report?.verdict).toBe("PASS");
    expect(staged.report?.files_scanned).toBe(1);
    expect(staged.report?.findings).toEqual([]);
  });
});

describe("pqc-crypto-lint must-PASS clean hybrid & compatible repo", () => {
  test("produces 0 findings on clean hybrid/compatible patterns across languages and ignores non-code surfaces", () => {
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
        'export const hybridHyphen = { ecdhCurve: "X25519-ML-KEM-768:X25519" };',
        'export const sym = crypto.createCipheriv("aes-256-gcm", key, iv);',
        'export const chacha = crypto.createCipheriv("chacha20-poly1305", key, iv);',
        'export const sha256 = crypto.createHash("sha256").update(data).digest("hex");',
        'export const nonSecSha1 = crypto.createHash("sha1").update(etag).digest("hex");',
        "export const kms = kmsClient.wrapKey(dek);",
        'export const aesKw = crypto.subtle.wrapKey("raw", key, kek, { name: "AES-KW" });',
        'export const jweHeader = { alg: "RSA-OAEP-256", enc: "A256GCM" };',
        "const envelopeVersion = 2;",
        "export const wrapped = crypto.publicEncrypt(pub, dek);",
        'export const aes256Web = { name: "AES-GCM", length: 256 };',
      ].join("\n"),
    );

    // Non-vacuous: quoted "//" precedes format_version on line 1, while crypto.publicEncrypt
    // sits on line 2 (if quoted "//" wrongly stripped format_version, line 2 would fire!).
    writeFixture(
      repo,
      "src/quoted_slash.ts",
      ['const s = "a // b"; const format_version = 1;', "crypto.publicEncrypt(pub, dek);"].join("\n") + "\n",
    );

    writeFixture(
      repo,
      "nginx/site.conf",
      [
        "ssl_protocols TLSv1.2 TLSv1.3;",
        "ssl_ecdh_curve auto;",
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
        "c = hashlib.md5(data[: n // 2], usedforsecurity=False)",
        'd = hashlib.new("md5", b"etag", usedforsecurity=False)',
        "e = hashlib.sha1(b'git-blob-id')",
        "ctx.minimum_version = ssl.TLSVersion.TLSv1_2",
      ].join("\n"),
    );

    writeFixture(
      repo,
      "db/schema.sql",
      [
        '-- maxVersion: "TLSv1.2"',
        "SELECT 1;",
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

    // Ignored surfaces — each carries a real rule trigger so a missing skip filter goes RED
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
    writeFixture(repo, "src/bundle.min.js", 'const x = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "package-lock.json", 'const x = { maxVersion: "TLSv1.2" };\n');
    writeFixture(
      repo,
      "src/blob.bin.ts",
      Buffer.concat([Buffer.from([0x00, 0x01, 0x02]), Buffer.from('const x = { maxVersion: "TLSv1.2" };\n')]),
    );

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
    expect(res.report?.verdict).toBe("PASS");
    // Exactly 10 scannable non-binary files (src/tls.ts, src/quoted_slash.ts, nginx/site.conf,
    // ssh/sshd_config, cmd/tls.go, envoy/cluster.yaml, py/hash.py, db/schema.sql, .sops.yaml, src/comments.ts)
    expect(res.report?.files_scanned).toBe(10);
    expect(res.report?.findings).toEqual([]);
  });
});

describe("pqc-crypto-lint positive detection across all 10 rule IDs (13 Rule arms)", () => {
  test("fires every rule ID on exact lines across languages and verifies Node 20/22 LTS-safe remedies", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-positive-");
    const ageClassic = syntheticAge1("z");
    const ageUpper = "AGE1" + "Q".repeat(58);

    writeFixture(
      repo,
      "src/tls.c",
      [
        "#define LEGACY_VER TLS1_1_VERSION",
        'SSL_CTX_set1_groups_list(ctx, "X25519:P-256");',
        "SSL_CTX_set_max_proto_version(get_ctx(), TLS1_2_VERSION);",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "conf/openssl.cnf",
      [
        "[system_default_sect]",
        "MinProtocol = TLSv1.1",
        "MaxProtocol = TLSv1.2",
        "Groups = P256:P384",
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
        'const i = crypto.subtle.sign({ hash: { name: "SHA-1" }, name: "HMAC" }, key, data);',
        "const j = crypto.publicEncrypt(pubKey, dek);",
        'const k = crypto.subtle.wrapKey("raw", dek, pub, { name: "RSA-OAEP" });',
        'const l = crypto.subtle.encrypt({ name: "RSA-OAEP" }, pub, dek);',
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
        "bind *:443 ssl crt /etc/haproxy/default/cert.pem no-tlsv13 curves P256:P384",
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
        "clusters:",
        "  - ecdh_curves:",
        "      - X25519",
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
        "KexAlgorithms -?mlkem*",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "scripts/enc.sh",
      [
        "#!/usr/bin/env bash",
        "openssl enc  -DES-CBC -in a -out b",
        'openssl enc "-aes-128-cbc" -in a -out b',
        "openssl enc -AES128 -in a -out b",
        `age -r ${ageClassic} secret.txt`,
      ].join("\n"),
    );
    writeFixture(
      repo,
      ".sops.yaml",
      [
        "creation_rules:",
        `  - age: ${ageClassic}`,
        `  # ${syntheticAge1Pq("a")}`,
        "",
        "",
        "",
        `  - age: ${ageUpper}`,
      ].join("\n"),
    );

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const findings = res.report?.findings ?? [];
    const keySet = new Set(findings.map((f) => `${f.path}:${f.line}:${f.rule_id}`));

    const expectedHits = [
      "src/tls.c:1:legacy-tls",
      "src/tls.c:2:classical-tls-kex",
      "src/tls.c:3:tls13-cap",
      "conf/openssl.cnf:2:legacy-tls",
      "conf/openssl.cnf:3:tls13-cap",
      "conf/openssl.cnf:4:classical-tls-kex",
      "src/node.ts:1:tls13-cap",
      "src/node.ts:2:classical-tls-kex",
      "src/node.ts:3:broken-symmetric-cipher",
      "src/node.ts:4:weak-symmetric-128",
      "src/node.ts:5:weak-symmetric-128",
      "src/node.ts:6:crypto-md5",
      "src/node.ts:7:crypto-sha1-auth",
      "src/node.ts:8:weak-symmetric-128",
      "src/node.ts:9:crypto-sha1-auth",
      "src/node.ts:10:unversioned-key-wrap",
      "src/node.ts:11:unversioned-key-wrap",
      "src/node.ts:12:unversioned-key-wrap",
      "src/app.py:2:tls13-cap",
      "src/app.py:3:classical-tls-kex",
      "src/app.py:4:crypto-md5",
      "src/app.py:5:crypto-md5",
      "src/app.py:6:weak-symmetric-128",
      "src/app.py:7:unversioned-key-wrap",
      "src/app.rb:1:tls13-cap",
      "src/app.rb:2:weak-symmetric-128",
      "src/app.rb:3:crypto-sha1-auth",
      "nginx/legacy.conf:1:tls13-cap",
      "nginx/legacy.conf:2:classical-tls-kex",
      "haproxy/haproxy.cfg:1:classical-tls-kex",
      "haproxy/haproxy.cfg:2:tls13-cap",
      "haproxy/haproxy.cfg:2:classical-tls-kex",
      "envoy/bad.yaml:2:classical-tls-kex",
      "envoy/bad.yaml:7:classical-tls-kex",
      "cmd/bad.go:2:classical-tls-kex",
      "cmd/bad.go:4:classical-tls-kex",
      "cmd/bad.go:8:unversioned-key-wrap",
      "ssh/sshd_config:1:classical-ssh-kex",
      "ssh/sshd_config:2:classical-ssh-kex",
      "ssh/sshd_config:3:classical-ssh-kex",
      "scripts/enc.sh:2:broken-symmetric-cipher",
      "scripts/enc.sh:3:weak-symmetric-128",
      "scripts/enc.sh:4:weak-symmetric-128",
      "scripts/enc.sh:5:classical-age-recipient",
      ".sops.yaml:2:classical-age-recipient",
      ".sops.yaml:7:classical-age-recipient",
    ];
    for (const hit of expectedHits) {
      expect(keySet.has(hit)).toBe(true);
    }

    for (const f of findings.filter((item) => item.rule_id === "classical-tls-kex")) {
      expect(f.remedy).toContain("auto");
      expect(f.remedy).toContain("Node 20/22");
    }
  });
});

describe("pqc-crypto-lint modes, exit codes, and CLI validation", () => {
  test("advisory exits 0 with ADVISORY; --strict and enforce exit 1; invalid args exit 2 with stderr", () => {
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

    // Stamped enforce can be overridden back to advisory with --mode advisory
    const overrideAdv = runLint(enfScript, ["--repo-root", repo, "--mode", "advisory", "--json"]);
    expect(overrideAdv.status).toBe(0);
    expect(overrideAdv.report?.mode).toBe("advisory");
    expect(overrideAdv.report?.verdict).toBe("ADVISORY");

    // Exit 2 on invalid combinations & operational errors with non-empty stderr
    for (const badArgs of [
      ["--repo-root", repo, "--mode", "advisory", "--strict"],
      ["--repo-root", repo, "--staged", "--files-from", "x"],
      ["--repo-root", join(repo, "nope")],
      ["--repo-root", repo, "--max-file-bytes", "0"],
      ["--repo-root", repo, "--files-from", join(repo, "missing-list.txt")],
      ["--repo-root", repo, "--staged"],
    ]) {
      const r = runLint(advScript, badArgs, { fixtureRoot: repo });
      expect(r.status).toBe(2);
      expect(r.stderr.trim().length).toBeGreaterThan(0);
    }
  });
});

describe("pqc-crypto-lint anti-bypass: language-scoped comments, multiline backticks, PQ negations, and waivers", () => {
  test("blocks multi-call masking, language-scoped comment bypasses, multiline backticks, and TLS/SSH PQ negations", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-bypass-");

    writeFixture(
      repo,
      "src/bypasses.py",
      [
        'a = hashlib.md5(b"ok", usedforsecurity=False); b = hashlib.md5(b"bad")',
        "bad = hashlib.md5(",
        '    b"(",',
        "    secret",
        ")",
        "ok = hashlib.md5(x, usedforsecurity=False)",
        "n = 256 // 8; hashlib.md5(b'after-floor-div')",
        'lit = hashlib.md5(b"usedforsecurity=False")',
        "nested_one = hashlib.md5(hashlib.md5(x, usedforsecurity=False).digest())",
        "nested = hashlib.md5(",
        "    hashlib.md5(x, usedforsecurity=False).digest()",
        ")",
        'outer_ok_inner_bad = hashlib.md5(hashlib.md5(b"inner").digest(), usedforsecurity=False)',
        'triple_lit = hashlib.md5("""x " usedforsecurity=False""")',
      ].join("\n"),
    );
    writeFixture(
      repo,
      "src/bypasses.ts",
      [
        '/* header */ const tlsOpts = { maxVersion: "TLSv1.2" };',
        'const c1 = { ecdhCurve: "prime256v1" }; // TODO: mlkem',
        'const c2 = { ecdhCurve: "X25519:-X25519MLKEM768" };',
        'const c3 = { ecdhCurve: "DEFAULT:-X25519MLKEM768" };',
        'const c4 = { ecdhCurve: "auto:-X25519MLKEM768" };',
        'const c5 = { ecdhCurve: "X25519:-*MLKEM*" };',
        'const c6 = { ecdhCurve: "X25519:-?X25519MLKEM768" };',
        'const c7 = { ecdhCurve: "X25519:-??MLKEM768" };',
        'const c8 = { ecdhCurve: "X25519:-*25519*MLKEM*" };',
        'const c9 = { ecdhCurve: "X25519:!X25519MLKEM768" };',
        "crypto.publicEncrypt(pub, dek)//envelopeVersion",
        "crypto.publicEncrypt(pub, dek)/*envelopeVersion*/",
        "class Svc {",
        '  #tls = { maxVersion: "TLSv1.2" };',
        '  #note = "pqc-crypto-lint:allow spoofed";',
        '  bad = { maxVersion: "TLSv1.2" };',
        "}",
        "const route = `",
        "  /api/*",
        "`;",
        'const afterBacktick = { maxVersion: "TLSv1.2" };',
      ].join("\n"),
    );
    writeFixture(
      repo,
      "nginx/slash_star.conf",
      [
        "location /* { return 200; }",
        "ssl_protocols TLSv1.2;",
        "ssl_ecdh_curve !X25519MLKEM768:SecP256r1MLKEM768;",
      ].join("\n") + "\n",
    );
    writeFixture(
      repo,
      "haproxy/neg.cfg",
      "bind *:443 ssl crt /etc/cert.pem curves -X25519MLKEM768:auto\n",
    );
    writeFixture(
      repo,
      "Dockerfile",
      [
        "FROM alpine:3.21",
        "RUN echo ${#key} && openssl enc -des3 -in a -out b",
      ].join("\n") + "\n",
    );
    writeFixture(
      repo,
      "scripts/shell_bypass.sh",
      [
        "#!/usr/bin/env bash",
        'echo "${#key}" "${in#*/}" && /usr//bin/openssl enc -des3 -in a -out b',
        "echo $(printf x)#suffix && openssl enc -des3 -in a -out b",
      ].join("\n"),
    );
    writeFixture(
      repo,
      "ssh/sshd_config",
      "KexAlgorithms curve25519-sha256,-mlkem768x25519-sha256\n",
    );

    const res = runLint(script, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(1);
    const hits = new Set((res.report?.findings ?? []).map((f) => `${f.path}:${f.line}:${f.rule_id}`));
    for (const expected of [
      "src/bypasses.py:1:crypto-md5",
      "src/bypasses.py:2:crypto-md5",
      "src/bypasses.py:7:crypto-md5",
      "src/bypasses.py:8:crypto-md5",
      "src/bypasses.py:9:crypto-md5",
      "src/bypasses.py:10:crypto-md5",
      "src/bypasses.py:13:crypto-md5",
      "src/bypasses.py:14:crypto-md5",
      "src/bypasses.ts:1:tls13-cap",
      "src/bypasses.ts:2:classical-tls-kex",
      "src/bypasses.ts:3:classical-tls-kex",
      "src/bypasses.ts:4:classical-tls-kex",
      "src/bypasses.ts:5:classical-tls-kex",
      "src/bypasses.ts:6:classical-tls-kex",
      "src/bypasses.ts:7:classical-tls-kex",
      "src/bypasses.ts:8:classical-tls-kex",
      "src/bypasses.ts:9:classical-tls-kex",
      "src/bypasses.ts:10:classical-tls-kex",
      "src/bypasses.ts:11:unversioned-key-wrap",
      "src/bypasses.ts:12:unversioned-key-wrap",
      "src/bypasses.ts:14:tls13-cap",
      "src/bypasses.ts:16:tls13-cap",
      "src/bypasses.ts:21:tls13-cap",
      "nginx/slash_star.conf:2:tls13-cap",
      "nginx/slash_star.conf:3:classical-tls-kex",
      "haproxy/neg.cfg:1:classical-tls-kex",
      "Dockerfile:2:broken-symmetric-cipher",
      "scripts/shell_bypass.sh:2:broken-symmetric-cipher",
      "scripts/shell_bypass.sh:3:broken-symmetric-cipher",
      "ssh/sshd_config:1:classical-ssh-kex",
    ]) {
      expect(hits.has(expected)).toBe(true);
    }
  });

  test("enforces fail-closed inline waivers and mirrors rejected warnings in --json", () => {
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
    expect(res.report?.warnings.some((w) => w.includes("ignoring reasonless"))).toBe(true);
    expect(res.report?.warnings.some((w) => w.includes("unknown rule_id"))).toBe(true);
  });
});

describe("pqc-crypto-lint --staged blob scanning, symlink confinement, and ReDoS bounds", () => {
  test("--staged scans regular blobs + typechange T (unborn & committed HEAD), skips unstaged/symlinks/oversized", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-staged-");
    git(repo, ["init", "-q"]);

    const ageClassic = syntheticAge1("m");
    writeFixture(repo, "staged.ts", 'export const t = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "unstaged.ts", 'export const u = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "big.ts", 'export const big = "' + "a".repeat(2048) + '";\n');
    // Use .ts extension so ONLY new_mode in ("100644", "100755") skips the symlink (non-vacuous!)
    symlinkSync(ageClassic, join(repo, "link.ts"));

    git(repo, ["add", "staged.ts", "big.ts", "link.ts"]);
    writeFixture(repo, "staged.ts", 'export const t = { minVersion: "TLSv1.2" };\n');

    // Unborn HEAD
    const unborn = runLint(
      script,
      ["--repo-root", repo, "--staged", "--max-file-bytes", "1024", "--strict", "--json"],
      { fixtureRoot: repo },
    );
    expect(unborn.status).toBe(1);
    expect(unborn.report?.findings.length).toBe(1);
    expect(unborn.report?.findings[0]?.path).toBe("staged.ts");
    expect(unborn.report?.skipped_oversized).toBe(1);

    // Commit baseline including symlink link.ts, then test committed HEAD + typechange T
    git(repo, ["reset", "-q"]);
    writeFixture(repo, "clean.ts", 'export const ok = { minVersion: "TLSv1.2" };\n');
    git(repo, ["add", "clean.ts", "link.ts"]);
    git(repo, ["commit", "-q", "-m", "init"]);

    // Replace tracked symlink link.ts with a regular file (git diff status T)
    unlinkSync(join(repo, "link.ts"));
    writeFixture(repo, "link.ts", 'export const tc = { maxVersion: "TLSv1.2" };\n');
    writeFixture(repo, "staged2.ts", 'export const t2 = { ecdhCurve: "prime256v1" };\n');
    git(repo, ["add", "staged2.ts", "big.ts", "link.ts"]);
    writeFixture(repo, "staged2.ts", 'export const t2 = { ecdhCurve: "auto" };\n');

    const committed = runLint(
      script,
      ["--repo-root", repo, "--staged", "--max-file-bytes", "1024", "--strict", "--json"],
      { fixtureRoot: repo },
    );
    expect(committed.status).toBe(1);
    const paths = (committed.report?.findings ?? []).map((f) => `${f.path}:${f.rule_id}`).sort();
    expect(paths).toEqual(["link.ts:tls13-cap", "staged2.ts:classical-tls-kex"]);
    expect(committed.report?.skipped_oversized).toBe(1);
  });

  test("--staged scans 2,000 staged files without git cat-file --batch pipe deadlock", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-staged-2k-");
    git(repo, ["init", "-q"]);
    // 2,000 staged files > 64 KB stdin pipe buffer (2000 * 41 bytes = 82 KB)
    for (let i = 0; i < 2000; i++) {
      const content =
        i === 1999 ? 'export const bad = { maxVersion: "TLSv1.2" };\n' : `export const n${i} = ${i};\n`;
      writeFixture(repo, `src/d${String(i % 20).padStart(2, "0")}/f${String(i).padStart(4, "0")}.ts`, content);
    }
    git(repo, ["add", "src"]);
    const res = runLint(script, ["--repo-root", repo, "--staged", "--strict", "--json"], { fixtureRoot: repo });
    expect(res.status).toBe(1);
    expect(res.report?.files_scanned).toBe(2000);
    expect(res.report?.findings.length).toBe(1);
    expect(res.report?.findings[0]?.rule_id).toBe("tls13-cap");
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

  test("stays strictly linear (< 250 ms per file) on 40-125 KB adversarial ReDoS inputs", () => {
    const script = renderScript("advisory");
    const repo = makeTempDir("pqc-redos-");

    writeFixture(repo, "adv1.sh", "openssl enc " + " -a ".repeat(10_000) + " -aes-256-gcm\n");
    writeFixture(
      repo,
      "adv2.py",
      "hashlib.md5(".repeat(2_000) + "\nusedforsecurity=False\n" + ")".repeat(2_000) + "\n",
    );
    writeFixture(
      repo,
      "adv3.conf",
      "ssl_protocols " + " ".repeat(45_000) + "\nGroups = " + "X25519:".repeat(5_000) + "\n",
    );
    writeFixture(
      repo,
      "adv4.yaml",
      `age: ${syntheticAge1("q")}\nother: ${"age1pq1qqqqqqqqqqqqqq!".repeat(2_000)}\n`,
    );
    writeFixture(
      repo,
      "adv5.go",
      "CurvePreferences: []tls.CurveID{".repeat(2_000) + "tls.X25519MLKEM768}\n",
    );
    writeFixture(
      repo,
      "adv6.ts",
      'const bad = { maxVersion: "TLSv1.2" }; // ' + "pqc-crypto-lint:allow[".repeat(2_000) + "\n",
    );
    writeFixture(
      repo,
      "adv7.c",
      "SSL_CTX_set1_groups_list(" + " ".repeat(60_000) + ',"X25519");\n',
    );
    writeFixture(
      repo,
      "adv8.ts",
      'const bad = { ecdhCurve: "X25519:-X25519MLKEM768" };\n' +
        'const stress = { ecdhCurve: "' +
        "-X25519ML".repeat(4_000) +
        '" };\n',
    );
    writeFixture(
      repo,
      "adv9.yaml",
      " ".repeat(20_000) + "ecdh_curves: x\n",
    );
    writeFixture(
      repo,
      "adv10.ts",
      "-".repeat(200_000) + "\nmlkem\n" + "-".repeat(200_000) + "mlkem\n",
    );

    const pyCheck = spawnSync(
      "python3",
      [
        "-I",
        "-c",
        `import importlib.util, time, pathlib, sys
spec = importlib.util.spec_from_file_location("lint", sys.argv[1])
mod = importlib.util.module_from_spec(spec); sys.modules["lint"] = mod; spec.loader.exec_module(mod)
root = pathlib.Path(sys.argv[2])
expected_nonempty = {"adv2.py", "adv4.yaml", "adv6.ts", "adv8.ts"}
scanned = 0
for p in sorted(root.iterdir()):
    raw = p.read_bytes()
    t0 = time.process_time()
    findings, skip, _ = mod.scan_bytes(p.name, raw, 1024 * 1024)
    dt = (time.process_time() - t0) * 1000
    assert skip is None, f"{p.name} unexpectedly skipped: {skip}"
    assert dt < 250, f"{p.name} took {dt:.1f}ms CPU"
    if p.name in expected_nonempty:
        assert len(findings) >= 1, f"{p.name} expected >=1 finding, got 0"
    scanned += 1
assert scanned == 10, f"expected 10 files, got {scanned}"
print("OK")`,
        script,
        repo,
      ],
      { encoding: "utf8", env: gitCleanEnv(), timeout: SPAWN_TIMEOUT_MS },
    );
    if (pyCheck.error || pyCheck.status !== 0) {
      throw new Error(
        `ReDoS benchmark failed (status=${String(pyCheck.status)}, err=${pyCheck.error?.message ?? "none"}): ${pyCheck.stderr ?? ""}`,
      );
    }
    expect(pyCheck.stdout.trim()).toBe("OK");
  });
});

describe("Guard 1 mutation matrix & PREFILTER_LITERALS completeness", () => {
  test("PREFILTER_LITERALS passes isolated single-line vectors for every rule ID (incl. hyphenless P256/P384/P521)", () => {
    const script = renderScript("advisory");
    const ageClassic = syntheticAge1("r");
    const cases: ReadonlyArray<{ readonly file: string; readonly line: string; readonly rule: string }> = [
      { file: "a.c", line: "#define V TLS1_1_VERSION\n", rule: "legacy-tls" },
      { file: "b.ts", line: 'const x = { maxVersion: "TLSv1.2" };\n', rule: "tls13-cap" },
      { file: "c.conf", line: "ssl_protocols TLSv1.2;\n", rule: "tls13-cap" },
      { file: "d.cnf", line: "Groups = P256:P384\n", rule: "classical-tls-kex" },
      { file: "d2.cnf", line: "Groups = P521\n", rule: "classical-tls-kex" },
      { file: "e.cfg", line: "bind *:443 curves P256:P384\n", rule: "classical-tls-kex" },
      { file: "e2.ts", line: 'const x = { ecdhCurve: "DEFAULT:-X25519MLKEM768" };\n', rule: "classical-tls-kex" },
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

  test("Mutation 1: removing 'age1' from classical-age-recipient prefilter causes finding to go missed", () => {
    const mutated = renderScript("advisory", (src) => src.replace('prefilter=("age1",),', 'prefilter=("__none__",),'));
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

  test("Mutation 3: vacuous collect_files yields files_scanned == 0 (anti-vacuity proven)", () => {
    const mutated = renderScript("advisory", (src) =>
      src.replaceAll("return results, truncated", "return [], False"),
    );
    const repo = makeTempDir("pqc-mut3-");
    writeFixture(repo, "a.ts", 'const x = { maxVersion: "TLSv1.2" };\n');
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.report?.files_scanned).toBe(0);
    expect(res.status).toBe(0);
  });

  test("Mutation 4a/4b: relaxing reason check or KNOWN_RULE_IDS suppresses finding (fail-closed proven)", () => {
    const mutReason = renderScript("advisory", (src) =>
      src.replace("if len(reason_raw) < 3 or not _ALNUM_RE.search(reason_raw):", "if False:"),
    );
    const repo = makeTempDir("pqc-mut4-");
    writeFixture(repo, "a.ts", 'const x = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow\n');
    expect(runLint(mutReason, ["--repo-root", repo, "--strict", "--json"]).status).toBe(0);

    const mutRuleId = renderScript("advisory", (src) =>
      src.replace("if not rule_token or rule_token not in KNOWN_RULE_IDS:", "if False:"),
    );
    const repo2 = makeTempDir("pqc-mut4b-");
    writeFixture(repo2, "b.ts", 'const x = { maxVersion: "TLSv1.2" }; // pqc-crypto-lint:allow[nonexistent] reason\n');
    // Un-mutated rejects unknown rule; mutated records unknown rule without emitting warning
    const resMut = runLint(mutRuleId, ["--repo-root", repo2, "--strict", "--json"]);
    expect(resMut.report?.warnings.length).toBe(0);
  });

  test("Mutation 5: dropping TLS PQ-negation helper + HYBRID_KEX_RE lookbehind lets -X25519MLKEM768 suppress finding", () => {
    const mutated = renderScript("advisory", (src) =>
      src
        .replaceAll("(?<![A-Za-z0-9_!*?-])", "")
        .replace('_TLS_PQ_NEG_TOKENS: tuple[str, ...] = ("mlkem", "ml-kem", "kyber", "sntrup")', '_TLS_PQ_NEG_TOKENS: tuple[str, ...] = ("__disabled__",)'),
    );
    const repo = makeTempDir("pqc-mut5-");
    writeFixture(repo, "a.ts", 'const x = { ecdhCurve: "X25519:-X25519MLKEM768" };\n');
    const res = runLint(mutated, ["--repo-root", repo, "--strict", "--json"]);
    expect(res.status).toBe(0);
  });
});
