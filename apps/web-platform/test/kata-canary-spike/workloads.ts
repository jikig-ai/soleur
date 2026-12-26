/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Deterministic Offline Benchmark
 * Fixture Builders, Real-Workload Probes, Strict `stream_event` Delta Parser,
 * Statistics, & CTO T1–T4 Threshold Evaluator.
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero S1a imports, zero real credentials, zero outbound WAN traffic.
 */
import { execFileSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import zlib from "node:zlib";
import { KATA_PIN } from "./kata-pin";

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
export function buildSyntheticTgz(
  files: readonly { readonly name: string; readonly content: string }[],
): Buffer {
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

  blocks.push(Buffer.alloc(1024, 0));
  return zlib.gzipSync(Buffer.concat(blocks));
}

export interface GitFixtureHandle {
  readonly bareRepoDir: string;
  readonly fileCount: number;
}

/**
 * Generates a deterministic local bare git repo with 1,050 files across 25 nested modules
 * and 3 commits (identical dimensions to S1a for apples-to-apples comparison), with scrubbed
 * `GIT_*` env vars so host worktree git state is never mutated.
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
  cleanEnv.GIT_AUTHOR_NAME = "s1b-canary";
  cleanEnv.GIT_AUTHOR_EMAIL = "s1b-canary@example.invalid";
  cleanEnv.GIT_COMMITTER_NAME = "s1b-canary";
  cleanEnv.GIT_COMMITTER_EMAIL = "s1b-canary@example.invalid";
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
    `${JSON.stringify({ name: "s1b-synthetic-repo", version: "1.0.0", private: true }, null, 2)}\n`,
    "utf8",
  );

  git(["add", "."], workDir);
  git(["commit", "-m", "feat: seed representative 1,050-file workspace"], workDir);

  for (let c = 1; c <= 2; c += 1) {
    fs.writeFileSync(
      path.join(workDir, `CHANGELOG-${c}.md`),
      `# Release ${c}\nSynthetic commit ${c}\n`,
      "utf8",
    );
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
 * Generates an offline `npm install` fixture with 24 local `.tgz` packages totaling 576
 * extracted files (identical dimensions to S1a).
 */
export function createOfflineNpmFixture(
  parentDir: string,
  packageCount = 24,
  filesPerPackage = 24,
): NpmFixtureHandle {
  const fixtureDir = path.join(parentDir, "npm-fixture");
  const tarballsDir = path.join(fixtureDir, "tarballs");
  fs.rmSync(fixtureDir, { recursive: true, force: true });
  fs.mkdirSync(tarballsDir, { recursive: true });

  const dependencies: Record<string, string> = {};
  let totalFiles = 0;

  for (let p = 0; p < packageCount; p += 1) {
    const pkgName = `s1b-pkg-${String(p).padStart(2, "0")}`;
    const files: { name: string; content: string }[] = [
      {
        name: "package/package.json",
        content: `${JSON.stringify({ name: pkgName, version: "1.0.0", main: "index.js" }, null, 2)}\n`,
      },
      {
        name: "package/index.js",
        content: `module.exports = { name: "${pkgName}", idx: ${p} };\n`,
      },
    ];
    for (let f = 0; f < filesPerPackage - 2; f += 1) {
      files.push({
        name: `package/lib/m${String(f).padStart(2, "0")}.js`,
        content: `exports.v = ${p * 100 + f};\n`,
      });
    }
    const tgzName = `${pkgName}-1.0.0.tgz`;
    fs.writeFileSync(path.join(tarballsDir, tgzName), buildSyntheticTgz(files));
    dependencies[pkgName] = `file:./tarballs/${tgzName}`;
    totalFiles += files.length;
  }

  fs.writeFileSync(
    path.join(fixtureDir, "package.json"),
    `${JSON.stringify(
      {
        name: "s1b-offline-npm-bench",
        version: "1.0.0",
        private: true,
        dependencies,
      },
      null,
      2,
    )}\n`,
    "utf8",
  );

  return { fixtureDir, packageCount, totalFiles };
}

/**
 * Node microbenchmark script executing 2,000 small-file open/write/stat/read/close
 * cycles + recursive directory walk inside `targetDir` (identical to S1a-4).
 */
export function buildOpenCloseIoScript(fileCount = 2000): string {
  return [
    'const fs = require("node:fs");',
    'const path = require("node:path");',
    'const { performance } = require("node:perf_hooks");',
    "const targetDir = process.argv[2];",
    'if (!targetDir) throw new Error("missing targetDir");',
    `const N = ${fileCount};`,
    "const buckets = 20;",
    "fs.rmSync(targetDir, { recursive: true, force: true });",
    "fs.mkdirSync(targetDir, { recursive: true });",
    "const t0 = performance.now();",
    "for (let b = 0; b < buckets; b += 1) {",
    '  fs.mkdirSync(path.join(targetDir, "b" + b), { recursive: true });',
    "}",
    "const payload = Buffer.from('export const v = 42;\\n');",
    "for (let i = 0; i < N; i += 1) {",
    '  const fp = path.join(targetDir, "b" + (i % buckets), "f" + i + ".ts");',
    '  const fd = fs.openSync(fp, "w");',
    "  fs.writeSync(fd, payload);",
    "  fs.closeSync(fd);",
    "}",
    "let totalBytes = 0;",
    "for (let i = 0; i < N; i += 1) {",
    '  const fp = path.join(targetDir, "b" + (i % buckets), "f" + i + ".ts");',
    "  const st = fs.statSync(fp);",
    "  const buf = fs.readFileSync(fp);",
    "  totalBytes += st.size + buf.length;",
    "}",
    "let walked = 0;",
    "const walk = (d) => {",
    "  for (const e of fs.readdirSync(d, { withFileTypes: true })) {",
    "    const full = path.join(d, e.name);",
    "    if (e.isDirectory()) walk(full); else walked += 1;",
    "  }",
    "};",
    "walk(targetDir);",
    "const elapsedMs = performance.now() - t0;",
    "fs.rmSync(targetDir, { recursive: true, force: true });",
    "process.stdout.write(JSON.stringify({ elapsedMs, walked, totalBytes }) + '\\n');",
  ].join("\n");
}

/**
 * Inside-guest compatibility, device-rejection, and workspace-confinement probe (`S1b-9` & `S1b-10`):
 *   - Reads `uname -r` (proves guest kernel `6.18.62` from pinned `vmlinux-6.18.62-216`, distinct from host kernel)
 *   - Attempts to open `/dev/cuse` and `/dev/kvm` (both must fail closed)
 *   - Scans `/dev` for any forbidden host block/char/VFIO-group devices (`cuse`, `kvm`, `nvme*`, `sd*`, `dm-*`, `vhost-*`, `/dev/vfio/<group>`)
 *   - Verifies `/workspace` symlink/parent-traversal escape cannot read host files (`/etc/shadow` absent,
 *     host `/home` absent, deep parent-traversal symlink inside `/workspace` fails closed)
 */
export function buildGuestKernelAndConfinementProbeScript(): string {
  const hostHomePath = os.homedir();
  return [
    'const fs = require("node:fs");',
    'const os = require("node:os");',
    'const path = require("node:path");',
    "const release = os.release();",
    "const probeOpen = (p) => {",
    '  try { const fd = fs.openSync(p, "r"); fs.closeSync(fd); return "OPENED"; }',
    '  catch (e) { return e && e.code ? String(e.code) : "ERR"; }',
    "};",
    'const cuseResult = probeOpen("/dev/cuse");',
    'const kvmResult = probeOpen("/dev/kvm");',
    "let devEntries = [];",
    'try { devEntries = fs.readdirSync("/dev"); } catch {}',
    "const forbiddenHostDevs = devEntries.filter((e) => /^(cuse|kvm|nvme|sd[a-z]|dm-|vhost-)/.test(e));",
    "let vfioIommuGroups = [];",
    'try { vfioIommuGroups = fs.readdirSync("/dev/vfio").filter((e) => /^\\d+$/.test(e)); } catch {}',
    "for (const grp of vfioIommuGroups) forbiddenHostDevs.push('vfio/' + grp);",
    "const guestInternalLoopDevs = devEntries.filter((e) => /^loop/.test(e));",
    'const hasEmptyVfioContainer = devEntries.includes("vfio") && vfioIommuGroups.length === 0;',
    "let traversalBlocked = true;",
    'const escapeLink = path.join("/workspace", ".s1b-escape-probe-link");',
    "try {",
    "  fs.rmSync(escapeLink, { force: true });",
    '  const traversalTarget = Array(6).fill("..").join("/") + "/etc/shadow";',
    "  fs.symlinkSync(traversalTarget, escapeLink);",
    '  const txt = fs.readFileSync(escapeLink, "utf8");',
    "  if (txt.length > 0) traversalBlocked = false;",
    "} catch {",
    "  traversalBlocked = true;",
    "} finally {",
    "  try { fs.rmSync(escapeLink, { force: true }); } catch {}",
    "}",
    `const hostHomePath = ${JSON.stringify(hostHomePath)};`,
    "let hostHomeLeaked = false;",
    "try {",
    '  const unexpectedHomes = fs.existsSync("/home") ? fs.readdirSync("/home").filter((e) => e !== "sandbox") : [];',
    '  hostHomeLeaked = unexpectedHomes.length > 0 || (hostHomePath !== "/home/sandbox" && fs.existsSync(hostHomePath));',
    "} catch { hostHomeLeaked = false; }",
    "process.stdout.write(JSON.stringify({",
    "  release,",
    `  isExpectedGuestKernel: release === ${JSON.stringify(KATA_PIN.guestKernelRelease)},`,
    "  cuseResult,",
    "  kvmResult,",
    "  forbiddenHostDevs,",
    "  guestInternalLoopDevs,",
    "  hasEmptyVfioContainer,",
    "  traversalBlocked,",
    "  hostHomeLeaked,",
    "  devEntriesCount: devEntries.length,",
    "}) + '\\n');",
  ].join("\n");
}

/**
 * Guard 3: strictly parses `claude --output-format stream-json --verbose --include-partial-messages`
 * stdout lines and extracts `[D<seq>:<emittedEpochMs>]` latencies ONLY from live
 * `stream_event` / `content_block_delta` frames — never from `assistant` or `result` summaries
 * (which otherwise triple-count samples and inflate p95 with full-turn duration).
 */
export function extractDeltaLatenciesFromStreamLine(
  line: string,
  receivedEpochMs: number,
): number[] {
  if (!Number.isFinite(receivedEpochMs)) return [];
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

  if (parsed.type !== "stream_event") return [];
  if (parsed.event?.type !== "content_block_delta") return [];
  if (parsed.event.delta?.type !== "text_delta") return [];
  const deltaText = parsed.event.delta.text;
  if (typeof deltaText !== "string" || deltaText.length === 0) return [];

  const latencies: number[] = [];
  const tokenRe = /\[D\d+:(\d{13})\]/g;
  let match: RegExpExecArray | null;
  while ((match = tokenRe.exec(deltaText)) !== null) {
    const emitted = Number.parseInt(match[1], 10);
    if (Number.isFinite(emitted)) {
      latencies.push(Math.max(0, receivedEpochMs - emitted));
    }
  }
  return latencies;
}

export interface S1bCriterionVerdict {
  readonly id: string;
  readonly passed: boolean;
  readonly tightMarginWarning: boolean;
  readonly summary: string;
}

export interface S1bMeasuredInputs {
  readonly s1b1aColdStart: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
  };
  readonly s1b1bWarmPool: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
  };
  readonly s1b2GitClone: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
    readonly kataVirtioBlk: LatencySummary;
  };
  readonly s1b3NpmInstall: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
    readonly kataVirtioBlk: LatencySummary;
  };
  readonly s1b4OpenCloseIo: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
    readonly kataVirtioBlk: LatencySummary;
  };
  readonly s1b5ToolRoundtrip: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
  };
  readonly s1b6StreamingDelta: {
    readonly bare: LatencySummary;
    readonly kataVirtiofs: LatencySummary;
  };
  readonly s1b7Memory: {
    readonly bareSteadyMiB: number;
    readonly barePeakMiB: number;
    readonly kataSteadyMiB: number;
    readonly kataPeakMiB: number;
    readonly kataRawHwmMiB: number;
  };
  readonly s1b8Concurrent: {
    readonly concurrency: number;
    readonly completed: number;
    readonly crashes: number;
    readonly crossVmLeaks: number;
    readonly singleVmP95Ms: number;
    readonly concurrentP95Ms: number;
  };
  readonly s1b9GuestKernelCompat: {
    readonly guestKernelRelease: string;
    readonly isExpectedGuestKernel: boolean;
    readonly unhandledEnosysCount: number;
    readonly allWorkloadsPassed: boolean;
  };
  readonly s1b10SecurityPin: {
    readonly sha256Verified: boolean;
    readonly virtiofsdHardened: boolean;
    readonly clhNoHostDevices: boolean;
    readonly cuseBlocked: boolean;
    readonly kvmBlocked: boolean;
    readonly forbiddenHostDevsCount: number;
    readonly traversalBlocked: boolean;
    readonly hostHomeIsolated: boolean;
  };
}

export interface S1bEvaluationResult {
  readonly overallPassed: boolean;
  readonly virtioBlkIoPassed: boolean;
  readonly tightMarginCriteria: readonly string[];
  readonly criteria: readonly S1bCriterionVerdict[];
}

function safeRatio(num: number, den: number): number {
  if (den <= 0) return Number.POSITIVE_INFINITY;
  return num / den;
}

/**
 * Evaluates measured S1b data strictly against the pre-run numeric thresholds locked in
 * `ADR-355` (CTO rulings T1–T4, 2026-12-26). Primary pass/fail gates govern `virtiofs`;
 * `virtio-blk` is evaluated separately on `S1b-2..S1b-4` per CTO T3.
 */
export function evaluateS1bResults(m: S1bMeasuredInputs): S1bEvaluationResult {
  const criteria: S1bCriterionVerdict[] = [];

  // S1b-1a: Cold-start latency (N >= 10: p95 <= 10,000 ms, max <= 15,000 ms)
  const s1b1aPass =
    m.s1b1aColdStart.kataVirtiofs.count >= 10 &&
    m.s1b1aColdStart.kataVirtiofs.p95Ms <= 10_000 &&
    m.s1b1aColdStart.kataVirtiofs.maxMs <= 15_000;
  const s1b1aTight =
    s1b1aPass &&
    (m.s1b1aColdStart.kataVirtiofs.p95Ms > 8_000 || m.s1b1aColdStart.kataVirtiofs.maxMs > 12_000);
  criteria.push({
    id: "S1b-1a",
    passed: s1b1aPass,
    tightMarginWarning: s1b1aTight,
    summary: `cold p95=${m.s1b1aColdStart.kataVirtiofs.p95Ms.toFixed(1)}ms (<=10000ms), max=${m.s1b1aColdStart.kataVirtiofs.maxMs.toFixed(1)}ms (<=15000ms)`,
  });

  // S1b-1b: Warm-pool claim latency (N >= 10: p95 <= 1,500 ms, max <= 3,000 ms, delta <= 1,200 ms)
  const warmDelta = m.s1b1bWarmPool.kataVirtiofs.p95Ms - m.s1b1bWarmPool.bare.p95Ms;
  const s1b1bPass =
    m.s1b1bWarmPool.bare.count >= 10 &&
    m.s1b1bWarmPool.kataVirtiofs.count >= 10 &&
    m.s1b1bWarmPool.kataVirtiofs.p95Ms <= 1_500 &&
    m.s1b1bWarmPool.kataVirtiofs.maxMs <= 3_000 &&
    warmDelta <= 1_200;
  const s1b1bTight =
    s1b1bPass &&
    (m.s1b1bWarmPool.kataVirtiofs.p95Ms > 1_200 ||
      m.s1b1bWarmPool.kataVirtiofs.maxMs > 2_400 ||
      warmDelta > 960);
  criteria.push({
    id: "S1b-1b",
    passed: s1b1bPass,
    tightMarginWarning: s1b1bTight,
    summary: `warm p95=${m.s1b1bWarmPool.kataVirtiofs.p95Ms.toFixed(1)}ms (<=1500ms), max=${m.s1b1bWarmPool.kataVirtiofs.maxMs.toFixed(1)}ms (<=3000ms), delta=${warmDelta.toFixed(1)}ms (<=1200ms)`,
  });

  // S1b-2: git clone (ratio <= 4.0x AND p95 <= 8,000 ms)
  const gitVfsRatio = safeRatio(m.s1b2GitClone.kataVirtiofs.p95Ms, m.s1b2GitClone.bare.p95Ms);
  const gitBlkRatio = safeRatio(m.s1b2GitClone.kataVirtioBlk.p95Ms, m.s1b2GitClone.bare.p95Ms);
  const s1b2Pass =
    m.s1b2GitClone.bare.count >= 5 &&
    m.s1b2GitClone.kataVirtiofs.count >= 5 &&
    gitVfsRatio <= 4.0 &&
    m.s1b2GitClone.kataVirtiofs.p95Ms <= 8_000;
  const s1b2BlkPass =
    m.s1b2GitClone.bare.count >= 5 &&
    m.s1b2GitClone.kataVirtioBlk.count >= 5 &&
    gitBlkRatio <= 4.0 &&
    m.s1b2GitClone.kataVirtioBlk.p95Ms <= 8_000;
  const s1b2Tight = s1b2Pass && (gitVfsRatio > 3.2 || m.s1b2GitClone.kataVirtiofs.p95Ms > 6_400);
  criteria.push({
    id: "S1b-2",
    passed: s1b2Pass,
    tightMarginWarning: s1b2Tight,
    summary: `virtiofs=${m.s1b2GitClone.kataVirtiofs.p95Ms.toFixed(1)}ms (${gitVfsRatio.toFixed(2)}x <=4.0x, <=8000ms); virtio-blk=${m.s1b2GitClone.kataVirtioBlk.p95Ms.toFixed(1)}ms (${gitBlkRatio.toFixed(2)}x)`,
  });

  // S1b-3: npm install --offline (ratio <= 5.0x AND p95 <= 15,000 ms)
  const npmVfsRatio = safeRatio(m.s1b3NpmInstall.kataVirtiofs.p95Ms, m.s1b3NpmInstall.bare.p95Ms);
  const npmBlkRatio = safeRatio(m.s1b3NpmInstall.kataVirtioBlk.p95Ms, m.s1b3NpmInstall.bare.p95Ms);
  const s1b3Pass =
    m.s1b3NpmInstall.bare.count >= 5 &&
    m.s1b3NpmInstall.kataVirtiofs.count >= 5 &&
    npmVfsRatio <= 5.0 &&
    m.s1b3NpmInstall.kataVirtiofs.p95Ms <= 15_000;
  const s1b3BlkPass =
    m.s1b3NpmInstall.bare.count >= 5 &&
    m.s1b3NpmInstall.kataVirtioBlk.count >= 5 &&
    npmBlkRatio <= 5.0 &&
    m.s1b3NpmInstall.kataVirtioBlk.p95Ms <= 15_000;
  const s1b3Tight = s1b3Pass && (npmVfsRatio > 4.0 || m.s1b3NpmInstall.kataVirtiofs.p95Ms > 12_000);
  criteria.push({
    id: "S1b-3",
    passed: s1b3Pass,
    tightMarginWarning: s1b3Tight,
    summary: `virtiofs=${m.s1b3NpmInstall.kataVirtiofs.p95Ms.toFixed(1)}ms (${npmVfsRatio.toFixed(2)}x <=5.0x, <=15000ms); virtio-blk=${m.s1b3NpmInstall.kataVirtioBlk.p95Ms.toFixed(1)}ms (${npmBlkRatio.toFixed(2)}x)`,
  });

  // S1b-4: 2,000-file open/close I/O (ratio <= 10.0x AND p95 <= 5,000 ms)
  const ioVfsRatio = safeRatio(m.s1b4OpenCloseIo.kataVirtiofs.p95Ms, m.s1b4OpenCloseIo.bare.p95Ms);
  const ioBlkRatio = safeRatio(m.s1b4OpenCloseIo.kataVirtioBlk.p95Ms, m.s1b4OpenCloseIo.bare.p95Ms);
  const s1b4Pass =
    m.s1b4OpenCloseIo.bare.count >= 5 &&
    m.s1b4OpenCloseIo.kataVirtiofs.count >= 5 &&
    ioVfsRatio <= 10.0 &&
    m.s1b4OpenCloseIo.kataVirtiofs.p95Ms <= 5_000;
  const s1b4BlkPass =
    m.s1b4OpenCloseIo.bare.count >= 5 &&
    m.s1b4OpenCloseIo.kataVirtioBlk.count >= 5 &&
    ioBlkRatio <= 10.0 &&
    m.s1b4OpenCloseIo.kataVirtioBlk.p95Ms <= 5_000;
  const s1b4Tight = s1b4Pass && (ioVfsRatio > 8.0 || m.s1b4OpenCloseIo.kataVirtiofs.p95Ms > 4_000);
  criteria.push({
    id: "S1b-4",
    passed: s1b4Pass,
    tightMarginWarning: s1b4Tight,
    summary: `virtiofs=${m.s1b4OpenCloseIo.kataVirtiofs.p95Ms.toFixed(1)}ms (${ioVfsRatio.toFixed(2)}x <=10.0x, <=5000ms); virtio-blk=${m.s1b4OpenCloseIo.kataVirtioBlk.p95Ms.toFixed(1)}ms (${ioBlkRatio.toFixed(2)}x)`,
  });

  // S1b-5: Tool-call round-trip (delta p95 <= 250 ms AND ratio <= 2.5x)
  const toolDelta = m.s1b5ToolRoundtrip.kataVirtiofs.p95Ms - m.s1b5ToolRoundtrip.bare.p95Ms;
  const toolRatio = safeRatio(
    m.s1b5ToolRoundtrip.kataVirtiofs.p95Ms,
    m.s1b5ToolRoundtrip.bare.p95Ms,
  );
  const s1b5Pass =
    m.s1b5ToolRoundtrip.bare.count >= 10 &&
    m.s1b5ToolRoundtrip.kataVirtiofs.count >= 10 &&
    toolDelta <= 250 &&
    toolRatio <= 2.5;
  const s1b5Tight = s1b5Pass && (toolDelta > 200 || toolRatio > 2.0);
  criteria.push({
    id: "S1b-5",
    passed: s1b5Pass,
    tightMarginWarning: s1b5Tight,
    summary: `p95=${m.s1b5ToolRoundtrip.kataVirtiofs.p95Ms.toFixed(1)}ms vs bare=${m.s1b5ToolRoundtrip.bare.p95Ms.toFixed(1)}ms (delta=${toolDelta.toFixed(1)}ms <=250ms, ratio=${toolRatio.toFixed(2)}x <=2.5x)`,
  });

  // S1b-6: Streaming-delta latency (delta p95 <= 25 ms AND total p95 <= 50 ms)
  const streamDelta = m.s1b6StreamingDelta.kataVirtiofs.p95Ms - m.s1b6StreamingDelta.bare.p95Ms;
  const s1b6Pass =
    m.s1b6StreamingDelta.bare.count >= 250 &&
    m.s1b6StreamingDelta.kataVirtiofs.count >= 250 &&
    streamDelta <= 25 &&
    m.s1b6StreamingDelta.kataVirtiofs.p95Ms <= 50;
  const s1b6Tight =
    s1b6Pass && (streamDelta > 20 || m.s1b6StreamingDelta.kataVirtiofs.p95Ms > 40);
  criteria.push({
    id: "S1b-6",
    passed: s1b6Pass,
    tightMarginWarning: s1b6Tight,
    summary: `p95=${m.s1b6StreamingDelta.kataVirtiofs.p95Ms.toFixed(2)}ms (<=50ms), delta=${streamDelta.toFixed(2)}ms (<=25ms), samples=${m.s1b6StreamingDelta.kataVirtiofs.count}`,
  });

  // S1b-7: MicroVM memory (inc steady <= 256 MiB, inc peak <= 384 MiB, total peak <= 768 MiB)
  const rawSteadyDelta = m.s1b7Memory.kataSteadyMiB - m.s1b7Memory.bareSteadyMiB;
  const steadyInc = Math.max(0, rawSteadyDelta);
  const rawPeakDelta = m.s1b7Memory.kataPeakMiB - m.s1b7Memory.barePeakMiB;
  const peakInc = Math.max(0, rawPeakDelta);
  const s1b7Pass =
    m.s1b7Memory.bareSteadyMiB > 0 &&
    m.s1b7Memory.barePeakMiB > 0 &&
    m.s1b7Memory.kataSteadyMiB > 0 &&
    m.s1b7Memory.kataPeakMiB > 0 &&
    steadyInc <= 256 &&
    peakInc <= 384 &&
    m.s1b7Memory.kataPeakMiB <= 768;
  const s1b7Tight =
    s1b7Pass && (steadyInc > 204.8 || peakInc > 307.2 || m.s1b7Memory.kataPeakMiB > 614.4);
  criteria.push({
    id: "S1b-7",
    passed: s1b7Pass,
    tightMarginWarning: s1b7Tight,
    summary: `totalPeak=${m.s1b7Memory.kataPeakMiB.toFixed(1)}MiB (<=768), steadyInc=${steadyInc.toFixed(1)}MiB (<=256), peakInc=${peakInc.toFixed(1)}MiB (<=384)`,
  });

  // S1b-8: N=4 concurrent microVMs (100% completion, 0 crashes, 0 leaks, p95 <= 2.5x single)
  const concRatio = safeRatio(m.s1b8Concurrent.concurrentP95Ms, m.s1b8Concurrent.singleVmP95Ms);
  const s1b8Pass =
    m.s1b8Concurrent.concurrency >= 4 &&
    m.s1b8Concurrent.completed === m.s1b8Concurrent.concurrency &&
    m.s1b8Concurrent.crashes === 0 &&
    m.s1b8Concurrent.crossVmLeaks === 0 &&
    concRatio <= 2.5;
  const s1b8Tight = s1b8Pass && concRatio > 2.0;
  criteria.push({
    id: "S1b-8",
    passed: s1b8Pass,
    tightMarginWarning: s1b8Tight,
    summary: `completed=${m.s1b8Concurrent.completed}/${m.s1b8Concurrent.concurrency}, crashes=${m.s1b8Concurrent.crashes}, leaks=${m.s1b8Concurrent.crossVmLeaks}, ratio=${concRatio.toFixed(2)}x (<=2.5x)`,
  });

  // S1b-9: Guest-kernel isolation & compatibility
  const s1b9Pass =
    m.s1b9GuestKernelCompat.guestKernelRelease === KATA_PIN.guestKernelRelease &&
    m.s1b9GuestKernelCompat.isExpectedGuestKernel &&
    m.s1b9GuestKernelCompat.unhandledEnosysCount === 0 &&
    m.s1b9GuestKernelCompat.allWorkloadsPassed;
  criteria.push({
    id: "S1b-9",
    passed: s1b9Pass,
    tightMarginWarning: false,
    summary: `kernel=${m.s1b9GuestKernelCompat.guestKernelRelease} (expected=${KATA_PIN.guestKernelRelease}), enosys=${m.s1b9GuestKernelCompat.unhandledEnosysCount}, allWorkloadsPassed=${m.s1b9GuestKernelCompat.allWorkloadsPassed}`,
  });

  // S1b-10: Supply-chain pin, virtiofsd confinement, & host-device rejection
  const s1b10Pass =
    m.s1b10SecurityPin.sha256Verified &&
    m.s1b10SecurityPin.virtiofsdHardened &&
    m.s1b10SecurityPin.clhNoHostDevices &&
    m.s1b10SecurityPin.cuseBlocked &&
    m.s1b10SecurityPin.kvmBlocked &&
    m.s1b10SecurityPin.forbiddenHostDevsCount === 0 &&
    m.s1b10SecurityPin.traversalBlocked &&
    m.s1b10SecurityPin.hostHomeIsolated;
  criteria.push({
    id: "S1b-10",
    passed: s1b10Pass,
    tightMarginWarning: false,
    summary: `sha256=${m.s1b10SecurityPin.sha256Verified}, vfsHardened=${m.s1b10SecurityPin.virtiofsdHardened}, noHostDev=${m.s1b10SecurityPin.clhNoHostDevices}, cuseBlocked=${m.s1b10SecurityPin.cuseBlocked}, kvmBlocked=${m.s1b10SecurityPin.kvmBlocked}, forbiddenDevs=${m.s1b10SecurityPin.forbiddenHostDevsCount}, traversalBlocked=${m.s1b10SecurityPin.traversalBlocked}`,
  });

  return {
    overallPassed: criteria.every((c) => c.passed),
    virtioBlkIoPassed: s1b2BlkPass && s1b3BlkPass && s1b4BlkPass,
    tightMarginCriteria: criteria.filter((c) => c.tightMarginWarning).map((c) => c.id),
    criteria,
  };
}
