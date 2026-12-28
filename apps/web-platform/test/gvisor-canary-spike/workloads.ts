/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Deterministic Offline Benchmark
 * Fixture Builders, Real-Workload Probes, Statistics, & CTO T1 Threshold Evaluator.
 *
 * Strictly quarantined under `apps/web-platform/test/gvisor-canary-spike/`.
 * Zero production imports, zero real credentials, zero outbound WAN traffic.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import path from "node:path";
import zlib from "node:zlib";

export interface LatencySummary {
  readonly count: number;
  readonly minMs: number;
  readonly p50Ms: number;
  readonly p95Ms: number;
  readonly maxMs: number;
  readonly meanMs: number;
}

export function computeLatencySummary(rawSamples: readonly number[]): LatencySummary {
  if (rawSamples.length === 0) {
    return { count: 0, minMs: 0, p50Ms: 0, p95Ms: 0, maxMs: 0, meanMs: 0 };
  }
  const sorted = [...rawSamples].sort((a, b) => a - b);
  const sum = sorted.reduce((acc, v) => acc + v, 0);
  const pick = (q: number): number => {
    const idx = Math.min(sorted.length - 1, Math.max(0, Math.ceil(q * sorted.length) - 1));
    return sorted[idx];
  };
  return {
    count: sorted.length,
    minMs: sorted[0],
    p50Ms: pick(0.5),
    p95Ms: pick(0.95),
    maxMs: sorted[sorted.length - 1],
    meanMs: sum / sorted.length,
  };
}

/**
 * Creates a POSIX ustar `.tar.gz` archive containing `files` completely offline.
 */
export function buildSyntheticTgz(files: readonly { readonly name: string; readonly content: string }[]): Buffer {
  const blocks: Buffer[] = [];

  for (const file of files) {
    if (Buffer.byteLength(file.name, "utf8") > 100) {
      throw new RangeError(`Tar entry name exceeds 100-byte ustar limit: ${file.name}`);
    }
    const data = Buffer.from(file.content, "utf8");
    const header = Buffer.alloc(512, 0);
    header.write(file.name, 0, Buffer.byteLength(file.name, "utf8"), "utf8");
    header.write("0000644\0", 100, 8, "ascii");
    header.write("0000000\0", 108, 8, "ascii");
    header.write("0000000\0", 116, 8, "ascii");
    header.write(`${data.length.toString(8).padStart(11, "0")}\0`, 124, 12, "ascii");
    header.write(`${Math.floor(1735200000).toString(8).padStart(11, "0")}\0`, 136, 12, "ascii");
    header.fill(0x20, 148, 156);
    header.write("0", 156, 1, "ascii");
    header.write("ustar", 257, 5, "ascii");
    header.write("00", 263, 2, "ascii");

    let checksum = 0;
    for (let i = 0; i < 512; i += 1) {
      checksum += header[i];
    }
    header.write(`${checksum.toString(8).padStart(6, "0")}\0 `, 148, 8, "ascii");
    blocks.push(header);

    if (data.length > 0) {
      blocks.push(data);
      const pad = (512 - (data.length % 512)) % 512;
      if (pad > 0) blocks.push(Buffer.alloc(pad, 0));
    }
  }

  // Two 512-byte zero blocks terminate a tar stream.
  blocks.push(Buffer.alloc(1024, 0));
  return zlib.gzipSync(Buffer.concat(blocks));
}

export interface GitFixtureHandle {
  readonly bareRepoDir: string;
  readonly fileCount: number;
}

/**
 * Generates a deterministic local bare git repo with `>= 1,000` files across nested directories
 * and 3 commits, with zero network access and scrubbed `GIT_*` env vars so host worktree git state
 * is never touched (learning 2026-09-04).
 */
export function createRepresentativeBareGitFixture(
  parentDir: string,
  fileCount = 1050,
): GitFixtureHandle {
  const workDir = path.join(parentDir, "git-fixture-src");
  const bareRepoDir = path.join(parentDir, "representative-repo.git");
  fs.rmSync(workDir, { recursive: true, force: true });
  fs.rmSync(bareRepoDir, { recursive: true, force: true });
  fs.mkdirSync(workDir, { recursive: true });

  const cleanEnv: NodeJS.ProcessEnv = { NODE_ENV: process.env.NODE_ENV };
  for (const [k, v] of Object.entries(process.env)) {
    if (!k.startsWith("GIT_")) cleanEnv[k] = v;
  }
  cleanEnv.GIT_AUTHOR_NAME = "s1a-canary";
  cleanEnv.GIT_AUTHOR_EMAIL = "s1a-canary@example.invalid";
  cleanEnv.GIT_COMMITTER_NAME = "s1a-canary";
  cleanEnv.GIT_COMMITTER_EMAIL = "s1a-canary@example.invalid";
  cleanEnv.GIT_CONFIG_GLOBAL = "/dev/null";
  cleanEnv.GIT_CONFIG_NOSYSTEM = "1";

  const git = (args: string[], cwd: string): void => {
    execFileSync("git", args, { cwd, env: cleanEnv, stdio: "pipe", timeout: 30_000 });
  };

  git(["init", "-b", "main"], workDir);

  const modules = 25;
  for (let i = 0; i < fileCount; i += 1) {
    const modDir = path.join(workDir, "src", `mod-${String(i % modules).padStart(2, "0")}`);
    fs.mkdirSync(modDir, { recursive: true });
    const filePath = path.join(modDir, `file-${String(i).padStart(4, "0")}.ts`);
    fs.writeFileSync(
      filePath,
      `export const item_${i} = { id: ${i}, group: "mod-${i % modules}", payload: "${"x".repeat(120)}" };\n`,
      "utf8",
    );
  }
  fs.writeFileSync(
    path.join(workDir, "package.json"),
    `${JSON.stringify({ name: "s1a-synthetic-repo", version: "1.0.0", private: true }, null, 2)}\n`,
    "utf8",
  );

  git(["add", "."], workDir);
  git(["commit", "-m", "feat: seed representative 1,050-file workspace"], workDir);

  // Add a second & third commit for realistic packfile history.
  for (let c = 1; c <= 2; c += 1) {
    fs.writeFileSync(path.join(workDir, `CHANGELOG-${c}.md`), `# Release ${c}\nSynthetic commit ${c}\n`, "utf8");
    git(["add", "."], workDir);
    git(["commit", "-m", `chore: synthetic update ${c}`], workDir);
  }

  git(["clone", "--bare", workDir, bareRepoDir], parentDir);
  fs.rmSync(workDir, { recursive: true, force: true });

  return { bareRepoDir, fileCount };
}

export interface NpmFixtureHandle {
  readonly fixtureDir: string;
  readonly packageCount: number;
  readonly totalFiles: number;
}

/**
 * Generates an offline npm fixture directory containing `packageCount` (>= 20) local `.tgz`
 * packages totaling `>= 500` extracted files plus a root `package.json` referencing them via `file:`.
 */
export function createOfflineNpmFixture(
  parentDir: string,
  packageCount = 24,
  filesPerPackage = 24,
): NpmFixtureHandle {
  const fixtureDir = path.join(parentDir, "npm-fixture-src");
  const tarballsDir = path.join(fixtureDir, "tarballs");
  fs.rmSync(fixtureDir, { recursive: true, force: true });
  fs.mkdirSync(tarballsDir, { recursive: true });

  const dependencies: Record<string, string> = {};
  let totalFiles = 0;

  for (let p = 0; p < packageCount; p += 1) {
    const pkgName = `s1a-pkg-${String(p).padStart(2, "0")}`;
    const pkgFiles: { name: string; content: string }[] = [
      {
        name: "package/package.json",
        content: `${JSON.stringify({ name: pkgName, version: "1.0.0", main: "index.js" }, null, 2)}\n`,
      },
      {
        name: "package/index.js",
        content: `module.exports = { name: "${pkgName}", count: ${filesPerPackage} };\n`,
      },
    ];
    for (let f = 0; f < filesPerPackage - 2; f += 1) {
      pkgFiles.push({
        name: `package/lib/mod-${String(f).padStart(2, "0")}.js`,
        content: `exports.v_${f} = "${pkgName}:${f}:${"y".repeat(64)}";\n`,
      });
    }
    totalFiles += pkgFiles.length;
    const tgzName = `${pkgName}-1.0.0.tgz`;
    fs.writeFileSync(path.join(tarballsDir, tgzName), buildSyntheticTgz(pkgFiles));
    dependencies[pkgName] = `file:./tarballs/${tgzName}`;
  }

  fs.writeFileSync(
    path.join(fixtureDir, "package.json"),
    `${JSON.stringify({ name: "s1a-npm-bench", version: "1.0.0", private: true, dependencies }, null, 2)}\n`,
    "utf8",
  );

  return { fixtureDir, packageCount, totalFiles };
}

/**
 * Inline Node script executed inside `/workspace` for S1a-4 (2,000 small-file open/write/stat/read/close
 * + recursive walk) so bare and runsc execute identical JS with zero external dependencies.
 */
export function buildOpenCloseIoScript(fileCount = 2000): string {
  return [
    'const fs = require("node:fs");',
    'const path = require("node:path");',
    'const { performance } = require("node:perf_hooks");',
    'const baseDir = path.join(process.cwd(), "io-corpus");',
    "fs.rmSync(baseDir, { recursive: true, force: true });",
    "fs.mkdirSync(baseDir, { recursive: true });",
    `const N = ${fileCount};`,
    "const buckets = 20;",
    "for (let b = 0; b < buckets; b++) fs.mkdirSync(path.join(baseDir, `b-${b}`), { recursive: true });",
    "const t0 = performance.now();",
    "for (let i = 0; i < N; i++) {",
    "  const p = path.join(baseDir, `b-${i % buckets}`, `f-${i}.txt`);",
    "  const fd = fs.openSync(p, 'w');",
    "  fs.writeSync(fd, `payload-${i}-` + 'z'.repeat(96));",
    "  fs.closeSync(fd);",
    "}",
    "let totalBytes = 0;",
    "for (let i = 0; i < N; i++) {",
    "  const p = path.join(baseDir, `b-${i % buckets}`, `f-${i}.txt`);",
    "  const st = fs.statSync(p);",
    "  const fd = fs.openSync(p, 'r');",
    "  const buf = Buffer.allocUnsafe(st.size);",
    "  totalBytes += fs.readSync(fd, buf, 0, st.size, 0);",
    "  fs.closeSync(fd);",
    "}",
    "let walked = 0;",
    "const walk = (d) => {",
    "  for (const ent of fs.readdirSync(d, { withFileTypes: true })) {",
    "    const full = path.join(d, ent.name);",
    "    if (ent.isDirectory()) walk(full);",
    "    else { fs.statSync(full); walked++; }",
    "  }",
    "};",
    "walk(baseDir);",
    "const elapsedMs = performance.now() - t0;",
    "fs.rmSync(baseDir, { recursive: true, force: true });",
    "console.log(JSON.stringify({ files: N, walked, totalBytes, elapsedMs }));",
  ].join("\n");
}

/**
 * Inline Node script executed inside `runsc` for S1a-10 (CVE-2026-96812 device-node rejection probe)
 * and S1a-9 (syscall/kernel verification).
 */
export function buildSyscallAndDeviceProbeScript(): string {
  return [
    'const fs = require("node:fs");',
    'const os = require("node:os");',
    'const crypto = require("node:crypto");',
    'const { execFileSync } = require("node:child_process");',
    "let cuseOpenBlocked = false;",
    "let cuseOpenCode = 'UNEXPECTED_SUCCESS';",
    "try {",
    "  const fd = fs.openSync('/dev/cuse', 'r');",
    "  fs.closeSync(fd);",
    "} catch (err) {",
    "  cuseOpenBlocked = true;",
    "  cuseOpenCode = err && err.code ? String(err.code) : String(err);",
    "}",
    "let mknodBlocked = false;",
    "let mknodStatus = 'UNEXPECTED_SUCCESS';",
    "try {",
    "  execFileSync('mknod', ['/workspace/s1a-cuse-test', 'c', '10', '203'], { stdio: 'pipe', timeout: 5000 });",
    "  fs.rmSync('/workspace/s1a-cuse-test', { force: true });",
    "} catch (err) {",
    "  mknodBlocked = true;",
    "  mknodStatus = err && err.status !== undefined ? `exit_${err.status}` : String(err.code || 'ERR');",
    "}",
    "const devEntries = fs.existsSync('/dev') ? fs.readdirSync('/dev') : [];",
    "const sentryVirtualFusePresent = devEntries.includes('fuse');",
    "const forbiddenDevEntries = devEntries.filter((e) => /^(cuse|sda|sdb|nvme|dm-|loop|kvm|mem|kmem|port|vhost)/.test(e));",
    "const sha = crypto.createHash('sha256').update('s1a-syscall-ok').digest('hex');",
    "const unameRelease = os.release();",
    "console.log(JSON.stringify({ unameRelease, isGvisor: unameRelease.toLowerCase().includes('gvisor'), cuseOpenBlocked, cuseOpenCode, mknodBlocked, mknodStatus, sentryVirtualFusePresent, forbiddenDevEntries, shaPrefix: sha.slice(0, 12) }));",
  ].join("\n");
}

/**
 * Parses live streaming delta latency samples (`receivedEpochMs - emittedEpochMs`) strictly
 * from `stream_event` -> `content_block_delta` JSON lines emitted by `claude --output-format stream-json --verbose --include-partial-messages`.
 * Ignores end-of-turn `assistant` and `result` aggregate frames so earlier deltas are never double-counted.
 */
export function extractDeltaLatenciesFromStreamLine(
  line: string,
  receivedEpochMs: number,
): readonly number[] {
  const trimmed = line.trim();
  if (!trimmed.startsWith("{")) return [];
  let parsed: {
    readonly type?: unknown;
    readonly event?: {
      readonly type?: unknown;
      readonly delta?: { readonly type?: unknown; readonly text?: unknown };
    };
  };
  try {
    parsed = JSON.parse(trimmed) as typeof parsed;
  } catch {
    return [];
  }
  if (parsed.type !== "stream_event" || parsed.event?.type !== "content_block_delta") {
    return [];
  }
  const text = parsed.event.delta?.text;
  if (typeof text !== "string") return [];

  const results: number[] = [];
  const re = /\[D(\d+):(\d{13})\]/g;
  let match = re.exec(text);
  while (match !== null) {
    const emitted = Number.parseInt(match[2], 10);
    if (Number.isFinite(emitted) && emitted > 0) {
      results.push(Math.max(0, receivedEpochMs - emitted));
    }
    match = re.exec(text);
  }
  return results;
}

export interface S1aMeasuredInputs {
  readonly s1a1ColdStart: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
  };
  readonly s1a2GitClone: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
    readonly runscGofer: LatencySummary;
  };
  readonly s1a3NpmInstall: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
    readonly runscGofer: LatencySummary;
  };
  readonly s1a4OpenCloseIo: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
    readonly runscGofer: LatencySummary;
  };
  readonly s1a5ToolRoundtrip: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
  };
  readonly s1a6StreamingDelta: {
    readonly bare: LatencySummary;
    readonly runscDirectfs: LatencySummary;
  };
  readonly s1a7Memory: {
    readonly bareSteadyMiB: number;
    readonly barePeakMiB: number;
    readonly runscSteadyMiB: number;
    readonly runscPeakMiB: number;
  };
  readonly s1a8Concurrent: {
    readonly concurrency: number;
    readonly completed: number;
    readonly crashes: number;
    readonly crossSandboxLeaks: number;
    readonly singleSandboxP95Ms: number;
    readonly concurrentP95Ms: number;
  };
  readonly s1a9SyscallCompat: {
    readonly isGvisorKernel: boolean;
    readonly unhandledEnosysCount: number;
    readonly allWorkloadsPassed: boolean;
  };
  readonly s1a10SecurityPin: {
    readonly sha256Verified: boolean;
    readonly ociDevicesStripped: boolean;
    readonly cuseOpenBlocked: boolean;
    readonly mknodBlocked: boolean;
    readonly forbiddenDevEntriesCount: number;
  };
}

export interface CriterionEvaluation {
  readonly id: string;
  readonly passed: boolean;
  readonly isF2Gate: boolean;
  readonly tightMarginWarning: boolean;
  readonly summary: string;
}

export interface S1aOverallVerdict {
  readonly overallPassed: boolean;
  readonly flipFactF2Fired: boolean;
  readonly goferDefaultEligible: boolean;
  readonly tightMarginCriteria: readonly string[];
  readonly criteria: readonly CriterionEvaluation[];
}

function safeRatio(num: number, den: number): number {
  if (!Number.isFinite(num) || !Number.isFinite(den) || num <= 0 || den <= 0) {
    return Number.POSITIVE_INFINITY;
  }
  return num / den;
}

/**
 * Evaluates raw S1a measurements strictly against the pre-run thresholds locked in ADR-355
 * by CTO rulings T1, T2, and T3 (2026-12-26).
 */
export function evaluateS1aResults(m: S1aMeasuredInputs): S1aOverallVerdict {
  const criteria: CriterionEvaluation[] = [];

  // S1a-1: Cold start (p95 <= 1,500 ms, max <= 3,000 ms, delta vs bare <= 1,200 ms)
  const coldDelta = m.s1a1ColdStart.runscDirectfs.p95Ms - m.s1a1ColdStart.bare.p95Ms;
  const s1a1Pass =
    m.s1a1ColdStart.bare.count >= 10 &&
    m.s1a1ColdStart.runscDirectfs.count >= 10 &&
    m.s1a1ColdStart.runscDirectfs.p95Ms <= 1500 &&
    m.s1a1ColdStart.runscDirectfs.maxMs <= 3000 &&
    coldDelta <= 1200;
  const s1a1Tight =
    s1a1Pass &&
    (m.s1a1ColdStart.runscDirectfs.p95Ms > 1200 ||
      m.s1a1ColdStart.runscDirectfs.maxMs > 2400 ||
      coldDelta > 960);
  criteria.push({
    id: "S1a-1",
    passed: s1a1Pass,
    isF2Gate: false,
    tightMarginWarning: s1a1Tight,
    summary: `p95=${m.s1a1ColdStart.runscDirectfs.p95Ms.toFixed(1)}ms (<=1500), max=${m.s1a1ColdStart.runscDirectfs.maxMs.toFixed(1)}ms (<=3000), delta=${coldDelta.toFixed(1)}ms (<=1200)`,
  });

  // S1a-2: git clone (ratio <= 4.0x AND p95 <= 8,000 ms) [F2 gate]
  const gitRatio = safeRatio(m.s1a2GitClone.runscDirectfs.p95Ms, m.s1a2GitClone.bare.p95Ms);
  const gitGoferRatio = safeRatio(m.s1a2GitClone.runscGofer.p95Ms, m.s1a2GitClone.bare.p95Ms);
  const s1a2Pass =
    m.s1a2GitClone.bare.count >= 5 &&
    m.s1a2GitClone.runscDirectfs.count >= 5 &&
    gitRatio <= 4.0 &&
    m.s1a2GitClone.runscDirectfs.p95Ms <= 8000;
  const s1a2GoferPass =
    m.s1a2GitClone.bare.count >= 5 &&
    m.s1a2GitClone.runscGofer.count >= 5 &&
    gitGoferRatio <= 4.0 &&
    m.s1a2GitClone.runscGofer.p95Ms <= 8000;
  const s1a2Tight =
    s1a2Pass && (gitRatio > 3.2 || m.s1a2GitClone.runscDirectfs.p95Ms > 6400);
  criteria.push({
    id: "S1a-2",
    passed: s1a2Pass,
    isF2Gate: true,
    tightMarginWarning: s1a2Tight,
    summary: `directfs=${m.s1a2GitClone.runscDirectfs.p95Ms.toFixed(1)}ms (${gitRatio.toFixed(2)}x <=4.0x, <=8000ms); gofer=${m.s1a2GitClone.runscGofer.p95Ms.toFixed(1)}ms (${gitGoferRatio.toFixed(2)}x)`,
  });

  // S1a-3: npm install --offline (ratio <= 5.0x AND p95 <= 15,000 ms) [F2 gate]
  const npmRatio = safeRatio(m.s1a3NpmInstall.runscDirectfs.p95Ms, m.s1a3NpmInstall.bare.p95Ms);
  const npmGoferRatio = safeRatio(m.s1a3NpmInstall.runscGofer.p95Ms, m.s1a3NpmInstall.bare.p95Ms);
  const s1a3Pass =
    m.s1a3NpmInstall.bare.count >= 5 &&
    m.s1a3NpmInstall.runscDirectfs.count >= 5 &&
    npmRatio <= 5.0 &&
    m.s1a3NpmInstall.runscDirectfs.p95Ms <= 15000;
  const s1a3GoferPass =
    m.s1a3NpmInstall.bare.count >= 5 &&
    m.s1a3NpmInstall.runscGofer.count >= 5 &&
    npmGoferRatio <= 5.0 &&
    m.s1a3NpmInstall.runscGofer.p95Ms <= 15000;
  const s1a3Tight =
    s1a3Pass && (npmRatio > 4.0 || m.s1a3NpmInstall.runscDirectfs.p95Ms > 12000);
  criteria.push({
    id: "S1a-3",
    passed: s1a3Pass,
    isF2Gate: true,
    tightMarginWarning: s1a3Tight,
    summary: `directfs=${m.s1a3NpmInstall.runscDirectfs.p95Ms.toFixed(1)}ms (${npmRatio.toFixed(2)}x <=5.0x, <=15000ms); gofer=${m.s1a3NpmInstall.runscGofer.p95Ms.toFixed(1)}ms (${npmGoferRatio.toFixed(2)}x)`,
  });

  // S1a-4: 2,000-file open/close I/O (ratio <= 10.0x AND p95 <= 5,000 ms) [F2 gate]
  const ioRatio = safeRatio(m.s1a4OpenCloseIo.runscDirectfs.p95Ms, m.s1a4OpenCloseIo.bare.p95Ms);
  const ioGoferRatio = safeRatio(m.s1a4OpenCloseIo.runscGofer.p95Ms, m.s1a4OpenCloseIo.bare.p95Ms);
  const s1a4Pass =
    m.s1a4OpenCloseIo.bare.count >= 5 &&
    m.s1a4OpenCloseIo.runscDirectfs.count >= 5 &&
    ioRatio <= 10.0 &&
    m.s1a4OpenCloseIo.runscDirectfs.p95Ms <= 5000;
  const s1a4GoferPass =
    m.s1a4OpenCloseIo.bare.count >= 5 &&
    m.s1a4OpenCloseIo.runscGofer.count >= 5 &&
    ioGoferRatio <= 10.0 &&
    m.s1a4OpenCloseIo.runscGofer.p95Ms <= 5000;
  const s1a4Tight =
    s1a4Pass && (ioRatio > 8.0 || m.s1a4OpenCloseIo.runscDirectfs.p95Ms > 4000);
  criteria.push({
    id: "S1a-4",
    passed: s1a4Pass,
    isF2Gate: true,
    tightMarginWarning: s1a4Tight,
    summary: `directfs=${m.s1a4OpenCloseIo.runscDirectfs.p95Ms.toFixed(1)}ms (${ioRatio.toFixed(2)}x <=10.0x, <=5000ms); gofer=${m.s1a4OpenCloseIo.runscGofer.p95Ms.toFixed(1)}ms (${ioGoferRatio.toFixed(2)}x)`,
  });

  // S1a-5: Tool-call round-trip (delta p95 <= 250 ms AND ratio <= 2.5x)
  const toolDelta = m.s1a5ToolRoundtrip.runscDirectfs.p95Ms - m.s1a5ToolRoundtrip.bare.p95Ms;
  const toolRatio = safeRatio(
    m.s1a5ToolRoundtrip.runscDirectfs.p95Ms,
    m.s1a5ToolRoundtrip.bare.p95Ms,
  );
  const s1a5Pass =
    m.s1a5ToolRoundtrip.bare.count >= 10 &&
    m.s1a5ToolRoundtrip.runscDirectfs.count >= 10 &&
    toolDelta <= 250 &&
    toolRatio <= 2.5;
  const s1a5Tight = s1a5Pass && (toolDelta > 200 || toolRatio > 2.0);
  criteria.push({
    id: "S1a-5",
    passed: s1a5Pass,
    isF2Gate: false,
    tightMarginWarning: s1a5Tight,
    summary: `p95=${m.s1a5ToolRoundtrip.runscDirectfs.p95Ms.toFixed(1)}ms vs bare=${m.s1a5ToolRoundtrip.bare.p95Ms.toFixed(1)}ms (delta=${toolDelta.toFixed(1)}ms <=250ms, ratio=${toolRatio.toFixed(2)}x <=2.5x)`,
  });

  // S1a-6: Streaming-delta latency (incremental p95 <= 25 ms, total local mock p95 <= 50 ms)
  const streamDelta = m.s1a6StreamingDelta.runscDirectfs.p95Ms - m.s1a6StreamingDelta.bare.p95Ms;
  const s1a6Pass =
    m.s1a6StreamingDelta.bare.count >= 250 &&
    m.s1a6StreamingDelta.runscDirectfs.count >= 250 &&
    streamDelta <= 25 &&
    m.s1a6StreamingDelta.runscDirectfs.p95Ms <= 50;
  const s1a6Tight =
    s1a6Pass && (streamDelta > 20 || m.s1a6StreamingDelta.runscDirectfs.p95Ms > 40);
  criteria.push({
    id: "S1a-6",
    passed: s1a6Pass,
    isF2Gate: false,
    tightMarginWarning: s1a6Tight,
    summary: `p95=${m.s1a6StreamingDelta.runscDirectfs.p95Ms.toFixed(2)}ms (<=50ms), delta=${streamDelta.toFixed(2)}ms (<=25ms), samples=${m.s1a6StreamingDelta.runscDirectfs.count}`,
  });

  // S1a-7: Memory (incremental steady <= 128 MiB, incremental peak <= 256 MiB, total peak <= 512 MiB)
  const rawSteadyDelta = m.s1a7Memory.runscSteadyMiB - m.s1a7Memory.bareSteadyMiB;
  const steadyInc = Math.max(0, rawSteadyDelta);
  const rawPeakDelta = m.s1a7Memory.runscPeakMiB - m.s1a7Memory.barePeakMiB;
  const peakInc = Math.max(0, rawPeakDelta);
  const s1a7Pass =
    m.s1a7Memory.bareSteadyMiB > 0 &&
    m.s1a7Memory.barePeakMiB > 0 &&
    m.s1a7Memory.runscSteadyMiB > 0 &&
    m.s1a7Memory.runscPeakMiB > 0 &&
    steadyInc <= 128 &&
    peakInc <= 256 &&
    m.s1a7Memory.runscPeakMiB <= 512;
  const s1a7Tight =
    s1a7Pass && (steadyInc > 102.4 || peakInc > 204.8 || m.s1a7Memory.runscPeakMiB > 409.6);
  const signedSteady = `${rawSteadyDelta >= 0 ? "+" : ""}${rawSteadyDelta.toFixed(1)}`;
  criteria.push({
    id: "S1a-7",
    passed: s1a7Pass,
    isF2Gate: false,
    tightMarginWarning: s1a7Tight,
    summary: `totalPeak=${m.s1a7Memory.runscPeakMiB.toFixed(1)}MiB (<=512), steadyInc=${steadyInc.toFixed(1)}MiB (raw ${signedSteady}MiB, <=128), peakInc=${peakInc.toFixed(1)}MiB (<=256)`,
  });

  // S1a-8: N=4 concurrent sandboxes (100% completion, 0 crashes, 0 leaks, wall-clock <= 2.5x single)
  const concRatio = safeRatio(m.s1a8Concurrent.concurrentP95Ms, m.s1a8Concurrent.singleSandboxP95Ms);
  const s1a8Pass =
    m.s1a8Concurrent.concurrency >= 4 &&
    m.s1a8Concurrent.completed === m.s1a8Concurrent.concurrency &&
    m.s1a8Concurrent.crashes === 0 &&
    m.s1a8Concurrent.crossSandboxLeaks === 0 &&
    concRatio <= 2.5;
  const s1a8Tight = s1a8Pass && concRatio > 2.0;
  criteria.push({
    id: "S1a-8",
    passed: s1a8Pass,
    isF2Gate: false,
    tightMarginWarning: s1a8Tight,
    summary: `completed=${m.s1a8Concurrent.completed}/${m.s1a8Concurrent.concurrency}, crashes=${m.s1a8Concurrent.crashes}, leaks=${m.s1a8Concurrent.crossSandboxLeaks}, ratio=${concRatio.toFixed(2)}x (<=2.5x)`,
  });

  // S1a-9: Syscall & real-workload compatibility [F2 gate]
  const s1a9Pass =
    m.s1a9SyscallCompat.isGvisorKernel &&
    m.s1a9SyscallCompat.unhandledEnosysCount === 0 &&
    m.s1a9SyscallCompat.allWorkloadsPassed;
  criteria.push({
    id: "S1a-9",
    passed: s1a9Pass,
    isF2Gate: true,
    tightMarginWarning: false,
    summary: `isGvisor=${m.s1a9SyscallCompat.isGvisorKernel}, enosys=${m.s1a9SyscallCompat.unhandledEnosysCount}, allWorkloadsPassed=${m.s1a9SyscallCompat.allWorkloadsPassed}`,
  });

  // S1a-10: Supply-chain pin & CVE-2026-96812 device-node rejection [hard security gate]
  const s1a10Pass =
    m.s1a10SecurityPin.sha256Verified &&
    m.s1a10SecurityPin.ociDevicesStripped &&
    m.s1a10SecurityPin.cuseOpenBlocked &&
    m.s1a10SecurityPin.mknodBlocked &&
    m.s1a10SecurityPin.forbiddenDevEntriesCount === 0;
  criteria.push({
    id: "S1a-10",
    passed: s1a10Pass,
    isF2Gate: false,
    tightMarginWarning: false,
    summary: `sha256=${m.s1a10SecurityPin.sha256Verified}, ociClean=${m.s1a10SecurityPin.ociDevicesStripped}, cuseBlocked=${m.s1a10SecurityPin.cuseOpenBlocked}, mknodBlocked=${m.s1a10SecurityPin.mknodBlocked}, forbiddenDevs=${m.s1a10SecurityPin.forbiddenDevEntriesCount}`,
  });

  const overallPassed = criteria.every((c) => c.passed);
  const flipFactF2Fired = criteria.some((c) => c.isF2Gate && !c.passed);
  const goferDefaultEligible = s1a2GoferPass && s1a3GoferPass && s1a4GoferPass;
  const tightMarginCriteria = criteria.filter((c) => c.tightMarginWarning).map((c) => c.id);

  return {
    overallPassed,
    flipFactF2Fired,
    goferDefaultEligible,
    tightMarginCriteria,
    criteria,
  };
}

export interface S1aAmendedVerdict {
  readonly overallPassed: boolean;
  readonly flipFactF2Fired: boolean;
  readonly directfsFalseEligible: false;
  readonly tightMarginCriteria: readonly string[];
  readonly criteria: readonly CriterionEvaluation[];
}

/**
 * Evaluates S1a measurements against the post-S1b CTO R1 Stage-0 threshold amendment
 * (2026-12-27, ADR-355) while preserving `evaluateS1aResults` (2026-12-26 pre-run thresholds)
 * untouched for historical integrity:
 *   - S1a-2 (`git clone`, 1,050 files): ratio <= 6.0x AND p95 <= 2,000 ms (was <= 4.0x / <= 8,000 ms)
 *   - S1a-6 (streaming delta, 250 samples): p50 <= 5 ms AND total p95 <= 50 ms AND delta p95 <= 40 ms
 *     (was delta p95 <= 25 ms AND total p95 <= 50 ms)
 *   - `--directfs=false` (gofer-only): permanently ineligible (`directfsFalseEligible: false`)
 */
export function evaluateS1aAmendedResults(m: S1aMeasuredInputs): S1aAmendedVerdict {
  const base = evaluateS1aResults(m);

  const gitRatio = safeRatio(m.s1a2GitClone.runscDirectfs.p95Ms, m.s1a2GitClone.bare.p95Ms);
  const s1a2Pass =
    m.s1a2GitClone.bare.count >= 5 &&
    m.s1a2GitClone.runscDirectfs.count >= 5 &&
    gitRatio <= 6.0 &&
    m.s1a2GitClone.runscDirectfs.p95Ms <= 2000;
  const s1a2Tight =
    s1a2Pass && (gitRatio > 4.8 || m.s1a2GitClone.runscDirectfs.p95Ms > 1600);

  const bareStreamP95 = m.s1a6StreamingDelta.bare.p95Ms;
  const runscStreamP50 = m.s1a6StreamingDelta.runscDirectfs.p50Ms;
  const runscStreamP95 = m.s1a6StreamingDelta.runscDirectfs.p95Ms;
  const streamFinite =
    Number.isFinite(bareStreamP95) &&
    Number.isFinite(runscStreamP50) &&
    Number.isFinite(runscStreamP95) &&
    bareStreamP95 >= 0 &&
    runscStreamP50 >= 0 &&
    runscStreamP95 >= 0;
  const streamDelta = streamFinite ? runscStreamP95 - bareStreamP95 : Number.POSITIVE_INFINITY;
  const s1a6Pass =
    streamFinite &&
    m.s1a6StreamingDelta.bare.count >= 250 &&
    m.s1a6StreamingDelta.runscDirectfs.count >= 250 &&
    runscStreamP50 <= 5 &&
    runscStreamP95 <= 50 &&
    streamDelta <= 40;
  const s1a6Tight =
    s1a6Pass && (runscStreamP50 > 4 || runscStreamP95 > 40 || streamDelta > 32);

  const criteria: CriterionEvaluation[] = base.criteria.map((c) => {
    if (c.id === "S1a-2") {
      return {
        id: "S1a-2",
        passed: s1a2Pass,
        isF2Gate: true,
        tightMarginWarning: s1a2Tight,
        summary: `CTO R1 amended: directfs=${m.s1a2GitClone.runscDirectfs.p95Ms.toFixed(1)}ms (${gitRatio.toFixed(2)}x <=6.0x, <=2000ms); gofer=permanently-ineligible`,
      };
    }
    if (c.id === "S1a-6") {
      return {
        id: "S1a-6",
        passed: s1a6Pass,
        isF2Gate: false,
        tightMarginWarning: s1a6Tight,
        summary: `CTO R1 amended: p50=${m.s1a6StreamingDelta.runscDirectfs.p50Ms.toFixed(2)}ms (<=5ms), p95=${m.s1a6StreamingDelta.runscDirectfs.p95Ms.toFixed(2)}ms (<=50ms), delta=${streamDelta.toFixed(2)}ms (<=40ms)`,
      };
    }
    return c;
  });

  const overallPassed = criteria.every((c) => c.passed);
  const flipFactF2Fired = criteria.some((c) => c.isF2Gate && !c.passed);
  const tightMarginCriteria = criteria.filter((c) => c.tightMarginWarning).map((c) => c.id);

  return {
    overallPassed,
    flipFactF2Fired,
    directfsFalseEligible: false,
    tightMarginCriteria,
    criteria,
  };
}
