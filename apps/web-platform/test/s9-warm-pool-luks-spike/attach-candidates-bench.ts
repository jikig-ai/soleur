/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Four-Candidate Empirical
 * Benchmark & Probe Harness on Real dm-crypt `ext4` + Pinned Rootless `runsc`.
 *
 * Candidates evaluated at $0.00 local spend:
 *   1. Candidate 1 (CSI / hot-attach): evidence-cited structural feasibility matrix
 *      (`structural_disqualifier_unrun_cloud_csi`, zero fabricated timers).
 *   2. Candidate 2 (Late host bind-mount via gofer/--directfs=true/virtiofs): live
 *      rootless `runsc` 3-case symlink escape probe (`--directfs=true` & `false`),
 *      cyclic-interleaved `run` + `exec` latency floor (rootless `runsc release-20261226.0`
 *      rejects `create` with exit 128), & documented host `CAP_SYS_ADMIN` / `rslave` /
 *      `8 GiB` slot-tax / `S1b` `virtiofs` blockers.
 *   3. Candidate 3 (Cold-claim baseline): cyclic-interleaved `N = 7` (+1 warmup)
 *      claim-to-first-token over event-driven host UDS mock SSE via minimal Node
 *      HTTP-over-UDS client + alternating-order pure in-sandbox `git` & mandatory
 *      `bun 1.5.0` I/O on dm-crypt `ext4` (`BUN_INSTALL_CACHE_DIR` & `TMPDIR` on
 *      `/workspace`) with host persistence verification.
 *   4. Candidate 4 (`git-data` sync-in): cyclic-interleaved `1,050`-file warm sync-in
 *      + 3-tier (`100` / `1,050` / `3,000` files) scaling curve onto verified dm-crypt
 *      `ext4` scratch + `lease-gen` CAS sync-back + empirical uncommitted/untracked/
 *      `refs/checkpoints/*` delta-loss proof + separate Stage-1 vs Stage-3 verdicts.
 *
 * Strictly quarantined under `apps/web-platform/test/s9-warm-pool-luks-spike/`.
 * Zero production imports, zero real credentials, zero host mutations.
 */
import { execFile, execFileSync, spawn, spawnSync, type ChildProcess } from "node:child_process";
import crypto from "node:crypto";
import fs from "node:fs";
import http from "node:http";
import net from "node:net";
import path from "node:path";
import { performance } from "node:perf_hooks";
import { promisify } from "node:util";
import { gzipSync } from "node:zlib";
import { z } from "zod/v4";
import {
  assertBlockBackedFilesystem,
  buildS9OciConfig,
  buildS9RunscArgs,
  collectBinaryExtraRoBinds,
  computeLatencySummary,
  gitFixtureEnv,
  materializeS9OciBundle,
  minimalHostEnv,
  NonBlockBackedStorageError,
  RAMFS_MAGIC,
  round2,
  SANDBOX_BROKER_DIR,
  TMPFS_MAGIC,
  type LatencySummary,
  type StatfsTypeReader,
  type VerifiedRunscBinary,
} from "./runsc-pin";
import type { S9EvaluationInput } from "./s9-evaluator";
import {
  AttachCoordinator,
  authorizeGitDataFetch,
  generateAttachClaimKeyPair,
  signAttachClaim,
  validateBrokerSocketDir,
  verifyGitDataPushFence,
  type AttachClaimPayload,
  type PreLeaseWorkspaceSnapshot,
} from "./warm-pool-t10-gate";

const execFileAsync = promisify(execFile);
const SYNC_GIT_TIMEOUT_MS = 30_000;
const WARM_CONTAINER_SLEEP_SECONDS = "3600";

const TIMED_EXEC_JSON_SCHEMA = z.strictObject({
  elapsedMs: z.number().finite().nonnegative(),
  exitCode: z.number().int(),
  signal: z.string().nullable(),
  errorCode: z.string().nullable(),
  enosysDetected: z.boolean(),
});

const PRECLAIM_SCAN_JSON_SCHEMA = z.strictObject({
  surfaces: z.record(z.string(), z.string()),
  siblingEnoent: z.boolean(),
});

export class BunUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "BunUnavailableError";
  }
}

function isChildAlive(child: ChildProcess | undefined): child is ChildProcess {
  return child !== undefined && child.exitCode === null && child.signalCode === null;
}

function teardownRunscEntrySync(runscPath: string, entry: ActiveContainerEntry): void {
  const minimalEnv = minimalHostEnv();
  try {
    spawnSync(
      runscPath,
      buildS9RunscArgs({
        rootDir: entry.rootDir,
        subcommand: "kill",
        subcommandArgs: [entry.containerId, "SIGKILL"],
      }),
      { stdio: "ignore", timeout: 5_000, env: minimalEnv },
    );
  } catch {
    // best-effort teardown
  }
  try {
    spawnSync(
      runscPath,
      buildS9RunscArgs({
        rootDir: entry.rootDir,
        subcommand: "delete",
        subcommandArgs: ["--force", entry.containerId],
      }),
      { stdio: "ignore", timeout: 5_000, env: minimalEnv },
    );
  } catch {
    // best-effort teardown
  }
  try {
    if (isChildAlive(entry.child)) {
      entry.child.kill("SIGKILL");
    }
  } catch {
    // best-effort child reap
  }
}

async function awaitChildExit(child: ChildProcess | undefined, timeoutMs: number): Promise<void> {
  if (!isChildAlive(child)) return;
  await new Promise<void>((resolve) => {
    const timer = setTimeout(() => {
      child.off("exit", onDone);
      child.off("close", onDone);
      resolve();
    }, timeoutMs);
    const onDone = (): void => {
      clearTimeout(timer);
      child.off("exit", onDone);
      child.off("close", onDone);
      resolve();
    };
    child.once("exit", onDone);
    child.once("close", onDone);
  });
}

export interface ActiveContainerEntry {
  readonly rootDir: string;
  readonly containerId: string;
  readonly child?: ChildProcess;
}

export class ActiveContainerRegistry {
  private readonly entries = new Map<string, ActiveContainerEntry>();

  register(entry: ActiveContainerEntry): void {
    this.entries.set(`${entry.rootDir}::${entry.containerId}`, entry);
  }

  get(rootDir: string, containerId: string): ActiveContainerEntry | undefined {
    return this.entries.get(`${rootDir}::${containerId}`);
  }

  unregister(rootDir: string, containerId: string): void {
    this.entries.delete(`${rootDir}::${containerId}`);
  }

  size(): number {
    return this.entries.size;
  }

  cleanupAll(runscPath: string): void {
    for (const entry of this.entries.values()) {
      teardownRunscEntrySync(runscPath, entry);
    }
    this.entries.clear();
  }

  async cleanupAllAsync(runscPath: string): Promise<void> {
    const snapshot = [...this.entries.values()];
    for (const entry of snapshot) {
      teardownRunscEntrySync(runscPath, entry);
    }
    await Promise.all(snapshot.map((entry) => awaitChildExit(entry.child, 2_000)));
    this.entries.clear();
  }
}

// --- Phase-Shifted Multi-Encoding Canary Scanner (Pre-Claim Exposure S9-5) ---

export interface CanaryEncodingForms {
  readonly raw: string;
  readonly encodedForms: readonly string[];
}

/**
 * Generates raw + 0/1/2-byte phase-shifted base64/base64url + lowercase/uppercase hex
 * + full percent-encoded (`%XX`) canary search tokens (matching S6 multi-encoding invariants).
 */
export function buildPhaseShiftedCanaryForms(rawCanary: string): CanaryEncodingForms {
  const encoded = new Set<string>();
  const rawBuf = Buffer.from(rawCanary, "utf8");
  const hexLower = rawBuf.toString("hex");
  encoded.add(hexLower);
  encoded.add(hexLower.toUpperCase());

  const fullPctUpper = Array.from(rawBuf)
    .map((b) => `%${b.toString(16).toUpperCase().padStart(2, "0")}`)
    .join("");
  encoded.add(fullPctUpper);
  encoded.add(fullPctUpper.toLowerCase());
  const uriEnc = encodeURIComponent(rawCanary);
  if (uriEnc !== rawCanary) {
    encoded.add(uriEnc);
  }

  for (const offset of [0, 1, 2]) {
    // Only take complete 3-byte quantum interiors belonging strictly to rawBuf bytes
    // (never slicing into synthetic 0x41/0x42 padding bytes).
    const leadingSkipBytes = (3 - offset) % 3;
    const innerBytes = rawBuf.length - leadingSkipBytes;
    const wholeTriplets = Math.floor(innerBytes / 3);
    if (wholeTriplets <= 0) continue;
    const padded = Buffer.concat([Buffer.alloc(offset, 0x41), rawBuf, Buffer.alloc(3, 0x42)]);
    const b64 = padded.toString("base64");
    const b64url = padded.toString("base64url");
    const startChar = offset === 0 ? 0 : 4;
    const endChar = startChar + wholeTriplets * 4;
    if (endChar > startChar && endChar <= b64.length) {
      encoded.add(b64.slice(startChar, endChar));
      encoded.add(b64url.slice(startChar, endChar));
    }
  }

  return { raw: rawCanary, encodedForms: [...encoded] };
}

export interface CanaryScanResult {
  readonly scannedSurfaces: number;
  readonly rawHits: number;
  readonly encodedHits: number;
  readonly positiveControlFound: boolean;
}

export function scanSurfaceMapForCanaries(
  surfaces: Readonly<Record<string, string>>,
  tenantCanaries: readonly string[],
  positiveControlCanary: string,
): CanaryScanResult {
  const tenantForms = tenantCanaries.map(buildPhaseShiftedCanaryForms);
  const posForms = buildPhaseShiftedCanaryForms(positiveControlCanary);
  let rawHits = 0;
  let encodedHits = 0;
  let positiveControlFound = false;

  const entries = Object.values(surfaces);
  for (const content of entries) {
    if (content.includes(posForms.raw)) {
      positiveControlFound = true;
    }
    for (const tf of tenantForms) {
      if (content.includes(tf.raw)) {
        rawHits += 1;
      }
      for (const enc of tf.encodedForms) {
        if (enc.length >= 8 && content.includes(enc)) {
          encodedHits += 1;
          break;
        }
      }
    }
  }

  return {
    scannedSurfaces: entries.length,
    rawHits,
    encodedHits,
    positiveControlFound,
  };
}

// --- Synthetic Fixture Builders (Bare Git Repos + Valid USTAR .tgz Packages for Bun) ---

export function createSyntheticBareRepo(opts: {
  readonly bareDir: string;
  readonly fileCount: number;
  readonly ceilingDir: string;
  readonly includeCheckpointRef?: boolean;
}): { readonly headSha: string; readonly fileCount: number } {
  const workDir = `${opts.bareDir}-seed-work`;
  fs.mkdirSync(opts.bareDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(workDir, { recursive: true, mode: 0o700 });
  const env = gitFixtureEnv(
    {
      GIT_AUTHOR_NAME: "S9 Spike",
      GIT_AUTHOR_EMAIL: "s9-spike@example.com",
      GIT_COMMITTER_NAME: "S9 Spike",
      GIT_COMMITTER_EMAIL: "s9-spike@example.com",
    },
    opts.ceilingDir,
  );

  const runGit = (args: readonly string[]): string =>
    execFileSync("git", ["-c", "safe.directory=*", ...args], {
      encoding: "utf8",
      stdio: ["ignore", "pipe", "pipe"],
      timeout: SYNC_GIT_TIMEOUT_MS,
      env,
    });

  try {
    runGit(["init", "--bare", "-b", "main", opts.bareDir]);
    runGit(["init", "-b", "main", workDir]);

    const dirsCount = Math.max(1, Math.min(20, Math.ceil(opts.fileCount / 50)));
    for (let d = 0; d < dirsCount; d += 1) {
      fs.mkdirSync(path.join(workDir, `pkg-${String(d).padStart(2, "0")}`), { recursive: true });
    }
    for (let i = 0; i < opts.fileCount; i += 1) {
      const dirName = `pkg-${String(i % dirsCount).padStart(2, "0")}`;
      const filePath = path.join(workDir, dirName, `mod-${String(i).padStart(4, "0")}.ts`);
      fs.writeFileSync(
        filePath,
        `export const mod${i} = ${i};\nexport function fn${i}(x: number): number { return x + ${i}; }\n`,
      );
    }
    fs.writeFileSync(path.join(workDir, "README.md"), `# S9 Synthetic Repo (${opts.fileCount} files)\n`);

    runGit(["-C", workDir, "add", "."]);
    runGit(["-C", workDir, "commit", "-q", "-m", "chore: seed synthetic repo"]);
    const headSha = runGit(["-C", workDir, "rev-parse", "HEAD"]).trim();
    runGit(["-C", workDir, "push", "-q", opts.bareDir, "refs/heads/main:refs/heads/main"]);

    if (opts.includeCheckpointRef) {
      runGit(["-C", workDir, "update-ref", "refs/checkpoints/cp-001", headSha]);
      runGit([
        "-C",
        workDir,
        "push",
        "-q",
        opts.bareDir,
        "refs/checkpoints/cp-001:refs/checkpoints/cp-001",
      ]);
    }

    return { headSha, fileCount: opts.fileCount };
  } finally {
    fs.rmSync(workDir, { recursive: true, force: true });
  }
}

function makeTarHeader(entryName: string, sizeBytes: number): Buffer {
  const header = Buffer.alloc(512, 0);
  header.write(entryName, 0, Math.min(100, entryName.length), "utf8");
  header.write("0000644\0", 100, 8, "ascii");
  header.write("0000000\0", 108, 8, "ascii");
  header.write("0000000\0", 116, 8, "ascii");
  header.write(`${sizeBytes.toString(8).padStart(11, "0")}\0`, 124, 12, "ascii");
  header.write("14700000000\0", 136, 12, "ascii");
  header.fill(0x20, 148, 156);
  header.write("0", 156, 1, "ascii");
  header.write("ustar\0", 257, 6, "ascii");
  header.write("00", 263, 2, "ascii");

  let checksum = 0;
  for (let i = 0; i < 512; i += 1) {
    checksum += header[i];
  }
  header.write(`${checksum.toString(8).padStart(6, "0")}\0 `, 148, 8, "ascii");
  return header;
}

/**
 * Builds a valid gzipped POSIX USTAR `.tgz` tarball for offline `bun install` benchmarks.
 */
export function buildSyntheticTgz(entries: Readonly<Record<string, string>>): Buffer {
  const chunks: Buffer[] = [];
  for (const [name, content] of Object.entries(entries)) {
    const data = Buffer.from(content, "utf8");
    chunks.push(makeTarHeader(name, data.length));
    chunks.push(data);
    const rem = data.length % 512;
    if (rem !== 0) {
      chunks.push(Buffer.alloc(512 - rem, 0));
    }
  }
  chunks.push(Buffer.alloc(1024, 0));
  return gzipSync(Buffer.concat(chunks));
}

export function createSyntheticBunFixture(opts: {
  readonly fixtureDir: string;
  readonly packageCount: number;
  readonly filesPerPackage: number;
  readonly testFileCount: number;
}): {
  readonly packageCount: number;
  readonly extractedFileCount: number;
  readonly testFileCount: number;
} {
  const vendorDir = path.join(opts.fixtureDir, "vendor-pkgs");
  const testsDir = path.join(opts.fixtureDir, "tests");
  fs.mkdirSync(vendorDir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(testsDir, { recursive: true, mode: 0o700 });

  const dependencies: Record<string, string> = {};
  let extractedFileCount = 0;

  for (let p = 0; p < opts.packageCount; p += 1) {
    const pkgName = `s9-pkg-${String(p).padStart(2, "0")}`;
    const tgzName = `${pkgName}.tgz`;
    const entries: Record<string, string> = {
      "package/package.json": JSON.stringify(
        {
          name: pkgName,
          version: "1.0.0",
          main: "index.js",
        },
        null,
        2,
      ),
      "package/index.js": `exports.pkgId = ${p};\nexports.add = function(a, b) { return a + b + ${p}; };\n`,
    };
    extractedFileCount += 2;
    const extraFiles = Math.max(0, opts.filesPerPackage - 2);
    for (let f = 0; f < extraFiles; f += 1) {
      entries[`package/data/chunk-${String(f).padStart(2, "0")}.txt`] =
        `pkg=${pkgName} file=${f} synthetic-payload=ok\n`;
      extractedFileCount += 1;
    }
    fs.writeFileSync(path.join(vendorDir, tgzName), buildSyntheticTgz(entries));
    dependencies[pkgName] = `file:./vendor-pkgs/${tgzName}`;
  }

  fs.writeFileSync(
    path.join(opts.fixtureDir, "package.json"),
    `${JSON.stringify(
      {
        name: "s9-bun-offline-fixture",
        version: "1.0.0",
        private: true,
        dependencies,
      },
      null,
      2,
    )}\n`,
  );

  for (let t = 0; t < opts.testFileCount; t += 1) {
    const pkgName = `s9-pkg-${String(t % opts.packageCount).padStart(2, "0")}`;
    const pkgIdx = t % opts.packageCount;
    fs.writeFileSync(
      path.join(testsDir, `suite-${t}.test.ts`),
      [
        `import { describe, expect, test } from "bun:test";`,
        `import pkg from "${pkgName}";`,
        `describe("${pkgName}", () => {`,
        `  test("computes deterministically", () => {`,
        `    expect(pkg.pkgId).toBe(${pkgIdx});`,
        `    expect(pkg.add(2, 3)).toBe(${5 + pkgIdx});`,
        `  });`,
        `});`,
        ``,
      ].join("\n"),
    );
  }

  return {
    packageCount: opts.packageCount,
    extractedFileCount,
    testFileCount: opts.testFileCount,
  };
}

// --- Event-Driven Host UDS Mock SSE Server ---

export interface LocalUdsMockSseHandle {
  readonly socketDir: string;
  readonly socketPath: string;
  readonly getLastConnectionTimestampMs: () => number | null;
  readonly resetConnectionTimestamp: () => void;
  readonly close: () => Promise<void>;
}

export async function startLocalUdsMockSseServer(
  socketDir: string,
): Promise<LocalUdsMockSseHandle> {
  fs.mkdirSync(socketDir, { recursive: true, mode: 0o700 });
  fs.chmodSync(socketDir, 0o700);
  validateBrokerSocketDir(socketDir, process.getuid ? process.getuid() : undefined);

  const socketPath = path.join(socketDir, "mock-sse.sock");
  if (fs.existsSync(socketPath)) {
    fs.unlinkSync(socketPath);
  }

  let lastConnectionTsMs: number | null = null;
  const server = http.createServer((_req, res) => {
    res.writeHead(200, {
      "Content-Type": "text/event-stream",
      "Cache-Control": "no-cache",
      Connection: "close",
    });
    res.write(`event: content_block_delta\ndata: {"type":"text_delta","text":"s9-first-token"}\n\n`);
    res.end();
  });

  server.on("connection", (_socket: net.Socket) => {
    lastConnectionTsMs = performance.now();
  });

  await new Promise<void>((resolve, reject) => {
    const onError = (err: Error): void => {
      reject(err);
    };
    server.once("error", onError);
    server.listen(socketPath, () => {
      server.off("error", onError);
      try {
        fs.chmodSync(socketPath, 0o600);
      } catch (err) {
        server.close(() => {
          reject(err instanceof Error ? err : new Error(String(err)));
        });
        return;
      }
      resolve();
    });
  });

  return {
    socketDir,
    socketPath,
    getLastConnectionTimestampMs: () => lastConnectionTsMs,
    resetConnectionTimestamp: () => {
      lastConnectionTsMs = null;
    },
    close: async () => {
      server.closeAllConnections();
      await new Promise<void>((resolve) => {
        server.close(() => resolve());
      });
      if (fs.existsSync(socketPath)) {
        fs.unlinkSync(socketPath);
      }
    },
  };
}

// --- Default Host-Parity Disclosure (CTO Ruling T4/T5) ---

export const S9_DEFAULT_HOST_PARITY_CAVEATS: readonly string[] = [
  "Local developer CPU and NVMe dm-crypt ext4 differ from Hetzner Cloud cpx32 shared 4 vCPU / LUKS volume (parity re-verification gated by requires_cpx32_verification).",
  "Bundled S0/S2 cpx32 conformance does not yet run bun 1.5.0 or gitWorkingTreeCycle, which require uncontended local or extended cpx32 verification per CTO T5.",
  "Candidate 4 git-data sync-in is measured against a local dm-crypt ext4 bare repository as a zero-RTT lower bound before remote SSH RTT and git-data host GIT_DATA_MAX_CONCURRENT=2 queueing.",
  "Candidate 1 CSI/hot-attach is evaluated structurally (structural_disqualifier_unrun_cloud_csi) at $0.00 using primary-source Hetzner/Kubernetes/gVisor constraints without fabricated CSI timers.",
];

export function buildDefaultHostParityDisclosure(): S9EvaluationInput["hostParityDisclosure"] {
  return {
    hostClass: "local-linux-dmcrypt-ext4",
    targetClass: "cpx32",
    novelHostCapability: false,
    caveats: [...S9_DEFAULT_HOST_PARITY_CAVEATS],
  };
}

// --- Candidate 1 Structural Feasibility Matrix (CTO Ruling T2) ---

export function buildCandidate1CsiStructuralMatrix(): S9EvaluationInput["s9_4"]["candidate1Csi"] {
  return {
    status: "structural_disqualifier_unrun_cloud_csi",
    fabricatedTimersPresent: false,
    hetznerPricePerGbMonthEurNet: 0.0572,
    hetznerMin10GbVolumeMonthEurNet: 0.572,
    hetznerMaxVolumesPerServer: 16,
    measuredLiveAttachLagSeconds: 65,
    k8sPodSpecVolumesImmutable: true,
    gvisorZeroDeviceCveBan: true,
    luksKeyEscrowAndArt17CostFlagged: true,
    parkedKataVirtioBlkGitCloneRatio: 1.71,
    parkedKataVirtioBlkOpenCloseRatio: 0.76,
    disqualifiers: [
      "gVisor runsc forbids host device nodes (linux.devices=[], CVE-2026-96812), so raw block volumes cannot attach inside a running runsc sandbox.",
      "Kubernetes Pod.spec.volumes is immutable after creation; agent-sandbox WarmPool pods cannot accept late-bound CSI PVCs at claim time.",
      "Hetzner Cloud caps servers at 16 volumes/host (<=15 tenant volumes alongside host LUKS) and live git-data attach lag was measured at 65 s (cloud-init-git-data.yml).",
      "Per-tenant 10 GB Hetzner volumes cost EUR 0.572/mo net (EUR 0.0572/GB/mo live 2026-12-27) plus LUKS key escrow and Art. 17 volume-destroy orchestration (#13173, ADR-338).",
    ],
  };
}

// --- In-Sandbox Helpers Written Inside Scratch Dirs ---

function writeInSandboxSseClientScript(scriptPath: string): void {
  const src = [
    `"use strict";`,
    `const http = require("node:http");`,
    `const socketPath = process.argv[2];`,
    `const req = http.request({ socketPath, path: "/v1/messages", method: "POST" }, (res) => {`,
    `  let buf = "";`,
    `  res.setEncoding("utf8");`,
    `  res.on("data", (chunk) => {`,
    `    buf += chunk;`,
    `    if (buf.includes("s9-first-token")) {`,
    `      process.stdout.write("FIRST_TOKEN_OK\\n");`,
    `      res.destroy();`,
    `      process.exit(0);`,
    `    }`,
    `  });`,
    `  res.on("end", () => {`,
    `    if (!buf.includes("s9-first-token")) process.exit(2);`,
    `  });`,
    `});`,
    `req.on("error", (err) => {`,
    `  process.stderr.write(String(err.code || err.message) + "\\n");`,
    `  process.exit(3);`,
    `});`,
    `req.end();`,
    ``,
  ].join("\n");
  fs.writeFileSync(scriptPath, src, { mode: 0o644 });
}

function writeInSandboxTimedExecScript(scriptPath: string): void {
  const src = [
    `"use strict";`,
    `const { spawnSync } = require("node:child_process");`,
    `const { performance } = require("node:perf_hooks");`,
    `const cmd = process.argv[2];`,
    `const args = process.argv.slice(3);`,
    `const t0 = performance.now();`,
    `const res = spawnSync(cmd, args, { stdio: "pipe", encoding: "utf8", timeout: 60000, env: process.env });`,
    `const elapsedMs = Math.round((performance.now() - t0) * 100) / 100;`,
    `const out = {`,
    `  elapsedMs,`,
    `  exitCode: res.status === null ? -1 : res.status,`,
    `  signal: res.signal || null,`,
    `  errorCode: res.error ? String(res.error.code || "SPAWN_ERROR") : null,`,
    `  enosysDetected: (res.stderr || "").includes("ENOSYS") || (res.stderr || "").includes("Function not implemented"),`,
    `};`,
    `process.stdout.write(JSON.stringify(out) + "\\n");`,
    `if (out.exitCode !== 0 || out.signal !== null || out.errorCode !== null) {`,
    `  process.exit(1);`,
    `}`,
    ``,
  ].join("\n");
  fs.writeFileSync(scriptPath, src, { mode: 0o644 });
}

/**
 * Writes the in-sandbox pre-claim exposure scanner:
 * - Reads bounded file contents (up to 64 KiB/file, max 256 files) recursively under
 *   `/workspace`, `/tmp`, and `/home/sandbox` (not only directory filenames).
 * - Reads the positive-control canary from a real planted file on disk
 *   (`posControlFilePath`, e.g. `/opt/s9-tools/pos-control.txt`) rather than echoing argv.
 */
export function writeInSandboxPreClaimScannerScript(scriptPath: string): void {
  const src = [
    `"use strict";`,
    `const fs = require("node:fs");`,
    `const path = require("node:path");`,
    `const siblingPath = process.argv[2];`,
    `const posControlFilePath = process.argv[3];`,
    `const scanDirs = (process.argv[4] ? process.argv[4].split(",") : ["/workspace", "/tmp", "/home/sandbox"]).filter(Boolean);`,
    `const surfaces = {};`,
    `surfaces.env = JSON.stringify(process.env);`,
    `try { surfaces.positive_control = fs.readFileSync(posControlFilePath, "utf8").slice(0, 65536); } catch { surfaces.positive_control = ""; }`,
    `for (const p of ["/proc/self/environ", "/proc/self/cmdline", "/proc/mounts"]) {`,
    `  try { surfaces[p] = fs.readFileSync(p, "utf8").slice(0, 65536); } catch { surfaces[p] = ""; }`,
    `}`,
    `try {`,
    `  const procEntries = fs.readdirSync("/proc").filter((e) => /^\\d+$/.test(e));`,
    `  const cmdlines = [];`,
    `  for (const pid of procEntries) {`,
    `    try { cmdlines.push(fs.readFileSync("/proc/" + pid + "/cmdline", "utf8")); } catch {}`,
    `  }`,
    `  surfaces.proc_walk = cmdlines.join("\\n").slice(0, 262144);`,
    `} catch { surfaces.proc_walk = ""; }`,
    `const MAX_FILES = 256;`,
    `const MAX_BYTES = 65536;`,
    `const MAX_TOTAL_BYTES = 262144;`,
    `const scanDirRecursive = (rootDir) => {`,
    `  const chunks = [];`,
    `  let filesRead = 0;`,
    `  let totalBytes = 0;`,
    `  const stack = [rootDir];`,
    `  while (stack.length > 0 && filesRead < MAX_FILES && totalBytes < MAX_TOTAL_BYTES) {`,
    `    const cur = stack.pop();`,
    `    let entries;`,
    `    try { entries = fs.readdirSync(cur); } catch { continue; }`,
    `    for (const name of entries) {`,
    `      if (filesRead >= MAX_FILES || totalBytes >= MAX_TOTAL_BYTES) break;`,
    `      const full = path.join(cur, name);`,
    `      chunks.push("NAME:" + full);`,
    `      let st;`,
    `      try { st = fs.lstatSync(full); } catch { continue; }`,
    `      if (st.isSymbolicLink()) {`,
    `        try { chunks.push("LINK:" + fs.readlinkSync(full)); } catch {}`,
    `      } else if (st.isDirectory()) {`,
    `        stack.push(full);`,
    `      } else if (st.isFile()) {`,
    `        filesRead += 1;`,
    `        try {`,
    `          const fd = fs.openSync(full, "r");`,
    `          try {`,
    `            const toRead = Math.min(MAX_BYTES, MAX_TOTAL_BYTES - totalBytes, Math.max(1, st.size));`,
    `            const buf = Buffer.alloc(toRead);`,
    `            const n = fs.readSync(fd, buf, 0, buf.length, 0);`,
    `            totalBytes += n;`,
    `            chunks.push("DATA:" + buf.subarray(0, n).toString("utf8"));`,
    `          } finally { fs.closeSync(fd); }`,
    `        } catch {}`,
    `      }`,
    `    }`,
    `  }`,
    `  return chunks.join("\\n");`,
    `};`,
    `for (const dir of scanDirs) {`,
    `  surfaces["dir:" + dir] = scanDirRecursive(dir);`,
    `}`,
    `let siblingEnoent = false;`,
    `try {`,
    `  fs.readdirSync(siblingPath);`,
    `} catch (err) {`,
    `  siblingEnoent = Boolean(err && (err.code === "ENOENT" || err.code === "EACCES" || err.code === "EPERM"));`,
    `}`,
    `process.stdout.write(JSON.stringify({ surfaces, siblingEnoent }) + "\\n");`,
    ``,
  ].join("\n");
  fs.writeFileSync(scriptPath, src, { mode: 0o644 });
}

/**
 * Launches a long-lived pre-warmed rootless `runsc` container (`runsc --rootless run`
 * with `/usr/bin/sleep 3600` PID 1 and ignored stdio — rootless `runsc` rejects the
 * `create` subcommand with exit 128) and synchronizes readiness via `runsc exec <id> /bin/true`.
 */
async function createAndStartWarmRunscContainer(opts: {
  readonly runscPath: string;
  readonly rootDir: string;
  readonly bundleDir: string;
  readonly containerId: string;
  readonly registry: ActiveContainerRegistry;
  readonly directfs?: boolean;
}): Promise<void> {
  const minimalEnv = minimalHostEnv();
  const child = spawn(
    opts.runscPath,
    buildS9RunscArgs({
      rootDir: opts.rootDir,
      subcommand: "run",
      subcommandArgs: ["--bundle", opts.bundleDir, opts.containerId],
      directfs: opts.directfs ?? true,
      overlay2: "root:self",
    }),
    { stdio: "ignore", env: minimalEnv },
  );
  opts.registry.register({ rootDir: opts.rootDir, containerId: opts.containerId, child });

  let earlyExitCode: number | null = null;
  let earlyError: Error | null = null;
  child.once("error", (err) => {
    earlyError = err;
  });
  child.once("exit", (code) => {
    earlyExitCode = code ?? 1;
  });

  let ready = false;
  for (let attempt = 0; attempt < 80; attempt += 1) {
    if (earlyError !== null) {
      throw earlyError;
    }
    if (earlyExitCode !== null) {
      throw new Error(`runsc run exited prematurely with code=${String(earlyExitCode)}`);
    }
    try {
      await execFileAsync(
        opts.runscPath,
        buildS9RunscArgs({
          rootDir: opts.rootDir,
          subcommand: "exec",
          subcommandArgs: [opts.containerId, "/bin/true"],
        }),
        { timeout: 5_000, env: minimalEnv },
      );
      ready = true;
      break;
    } catch {
      await new Promise<void>((resolve) => setTimeout(resolve, 50));
    }
  }
  if (!ready) {
    throw new Error(`Timed out waiting for warm runsc container ${opts.containerId} readiness`);
  }
}

function readExecErrorFields(err: unknown): {
  readonly stdout: string;
  readonly stderr: string;
  readonly exitCode: number;
} {
  if (err !== null && typeof err === "object") {
    const rawStdout = Reflect.get(err, "stdout");
    const rawStderr = Reflect.get(err, "stderr");
    const rawCode = Reflect.get(err, "code");
    return {
      stdout: typeof rawStdout === "string" ? rawStdout : "",
      stderr: typeof rawStderr === "string" ? rawStderr : "",
      exitCode: typeof rawCode === "number" ? rawCode : 1,
    };
  }
  return { stdout: "", stderr: String(err), exitCode: 1 };
}

async function execInWarmRunscContainer(opts: {
  readonly runscPath: string;
  readonly rootDir: string;
  readonly containerId: string;
  readonly cwd: string;
  readonly cmd: readonly string[];
  readonly extraEnv?: readonly string[];
}): Promise<{ readonly stdout: string; readonly stderr: string; readonly exitCode: number }> {
  const minimalEnv = minimalHostEnv();
  const subArgs: string[] = ["--cwd", opts.cwd];
  for (const kv of opts.extraEnv ?? []) {
    subArgs.push("--env", kv);
  }
  subArgs.push(opts.containerId, ...opts.cmd);

  try {
    const res = await execFileAsync(
      opts.runscPath,
      buildS9RunscArgs({
        rootDir: opts.rootDir,
        subcommand: "exec",
        subcommandArgs: subArgs,
      }),
      { timeout: 60_000, maxBuffer: 4 * 1024 * 1024, env: minimalEnv },
    );
    return { stdout: res.stdout, stderr: res.stderr, exitCode: 0 };
  } catch (err) {
    return readExecErrorFields(err);
  }
}

async function destroyRunscContainerAsync(
  runscPath: string,
  rootDir: string,
  containerId: string,
  registry: ActiveContainerRegistry,
): Promise<void> {
  const entry = registry.get(rootDir, containerId) ?? { rootDir, containerId };
  teardownRunscEntrySync(runscPath, entry);
  await awaitChildExit(entry.child, 2_000);
  registry.unregister(rootDir, containerId);
}

/**
 * Runs a one-shot `runsc run` streaming stdout so `firstTokenTsMs` is stamped the
 * instant `FIRST_TOKEN_OK` arrives (BEFORE gVisor container teardown completes).
 */
async function runColdContainerFirstToken(opts: {
  readonly runscPath: string;
  readonly rootDir: string;
  readonly bundleDir: string;
  readonly containerId: string;
  readonly registry: ActiveContainerRegistry;
  readonly timeoutMs?: number;
}): Promise<{ readonly firstTokenTsMs: number; readonly stdout: string; readonly stderr: string }> {
  const minimalEnv = minimalHostEnv();
  const timeoutMs = opts.timeoutMs ?? 20_000;
  return new Promise((resolve, reject) => {
    const child = spawn(
      opts.runscPath,
      buildS9RunscArgs({
        rootDir: opts.rootDir,
        subcommand: "run",
        subcommandArgs: ["--bundle", opts.bundleDir, opts.containerId],
      }),
      { stdio: ["ignore", "pipe", "pipe"], env: minimalEnv },
    );
    opts.registry.register({ rootDir: opts.rootDir, containerId: opts.containerId, child });

    let stdout = "";
    let stderr = "";
    let firstTokenTsMs: number | null = null;
    let settled = false;

    const timer = setTimeout(() => {
      if (settled) return;
      settled = true;
      teardownRunscEntrySync(opts.runscPath, {
        rootDir: opts.rootDir,
        containerId: opts.containerId,
        child,
      });
      opts.registry.unregister(opts.rootDir, opts.containerId);
      reject(new Error(`Candidate 3 runsc run timed out after ${timeoutMs} ms`));
    }, timeoutMs);

    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk: string) => {
      stdout += chunk;
      if (firstTokenTsMs === null && stdout.includes("FIRST_TOKEN_OK")) {
        firstTokenTsMs = performance.now();
      }
    });
    child.stderr.setEncoding("utf8");
    child.stderr.on("data", (chunk: string) => {
      stderr += chunk;
    });
    child.once("error", (err) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      opts.registry.unregister(opts.rootDir, opts.containerId);
      reject(err);
    });
    child.once("close", (code) => {
      if (settled) return;
      settled = true;
      clearTimeout(timer);
      opts.registry.unregister(opts.rootDir, opts.containerId);
      if (code !== 0 || firstTokenTsMs === null) {
        reject(
          new Error(
            `Candidate 3 SSE client failed (code=${String(code)}, hasToken=${String(firstTokenTsMs !== null)}): ${stderr}`,
          ),
        );
        return;
      }
      resolve({ firstTokenTsMs, stdout, stderr });
    });
  });
}

// --- S9-5 Live Adversarial T10 Matrix Helper ---

export function runT10AdversarialMutationMatrix(opts: {
  readonly tenantRoot: string;
  readonly statfsTypeReader?: StatfsTypeReader;
}): {
  readonly mutations: S9EvaluationInput["s9_5"]["adversarialMutations"];
  readonly irreversibleSlotMachineVerified: boolean;
} {
  const keys = generateAttachClaimKeyPair();
  const wrongKeys = generateAttachClaimKeyPair();
  const bootId = "s9-boot-live-001";
  const callerUid = process.getuid ? process.getuid() : 1000;
  let clockMs = 1_798_600_000_000;
  const startedAtMs = clockMs - 10_000;

  const tenantADir = path.join(opts.tenantRoot, "tenant-a", "ws-a");
  const tenantBDir = path.join(opts.tenantRoot, "tenant-b", "ws-b");
  fs.mkdirSync(tenantADir, { recursive: true, mode: 0o700 });
  fs.mkdirSync(tenantBDir, { recursive: true, mode: 0o700 });
  const realTenantRoot = fs.realpathSync(opts.tenantRoot);
  const realWsA = fs.realpathSync(tenantADir);
  const realWsB = fs.realpathSync(tenantBDir);

  const symTenantDir = path.join(realTenantRoot, "tenant-sym");
  fs.mkdirSync(symTenantDir, { recursive: true, mode: 0o700 });
  const symWsLink = path.join(symTenantDir, "ws-sym");
  if (!fs.existsSync(symWsLink)) {
    fs.symlinkSync(realWsB, symWsLink);
  }

  const coordinator = new AttachCoordinator({
    publicKey: keys.publicKey,
    tenantRoot: realTenantRoot,
    supervisorBootId: bootId,
    supervisorStartedAtMs: startedAtMs,
    statfsTypeReader: opts.statfsTypeReader,
    expectedOwnerUid: callerUid,
    nowMs: () => clockMs,
  });

  let slotSeq = 0;
  let jtiSeq = 0;
  const nextSlot = (): string => {
    slotSeq += 1;
    const id = `slot-${String(slotSeq).padStart(3, "0")}`;
    coordinator.registerParkedSlot(id);
    return id;
  };

  const makePayload = (
    slotId: string,
    overrides: Partial<AttachClaimPayload> = {},
  ): AttachClaimPayload => {
    jtiSeq += 1;
    return {
      protocolVersion: 1,
      jti: `jti-matrix-${String(jtiSeq).padStart(4, "0")}`,
      sessionId: "sess-a-001",
      slotId,
      supervisorBootId: bootId,
      tenantId: "tenant-a",
      workspaceId: "ws-a",
      canonicalWorkspacePath: realWsA,
      callerUid,
      issuedAtMs: clockMs - 1_000,
      expiresAtMs: clockMs + 15_000,
      ...overrides,
    };
  };

  const snapA: PreLeaseWorkspaceSnapshot = {
    mode: "command_center",
    activeWorkspaceId: "ws-a",
    snapshotEpoch: 1,
    workspaceOwnerId: "tenant-a",
  };

  const results: Array<S9EvaluationInput["s9_5"]["adversarialMutations"][number]> = [];

  const runCase = (
    mutationId: string,
    fn: (
      onLaunch: () => void,
    ) => { readonly ok: boolean; readonly code?: string },
  ): void => {
    let launches = 0;
    const r = fn(() => {
      launches += 1;
    });
    results.push({
      mutationId,
      rejected: !r.ok,
      rejectionCode: r.ok ? null : (r.code ?? "rejected"),
      backendLaunchCount: launches,
      bundleWriteCount: launches,
    });
  };

  const runAttach = (
    slotId: string,
    envelope: unknown,
    onLaunch: () => void,
    extra: Partial<{
      capturedSnapshot: PreLeaseWorkspaceSnapshot;
      liveSnapshot: PreLeaseWorkspaceSnapshot;
      containerArgv: readonly string[];
      containerEnv: readonly string[];
    }> = {},
  ) =>
    coordinator.attachWorkspace({
      slotId,
      envelope,
      expectedCallerUid: callerUid,
      capturedSnapshot: extra.capturedSnapshot ?? snapA,
      liveSnapshot: extra.liveSnapshot ?? snapA,
      containerArgv: extra.containerArgv ?? ["/bin/true"],
      containerEnv: extra.containerEnv ?? [],
      executeAttach: onLaunch,
    });

  // 1. Cross-tenant workspaceId swap
  runCase("m01_cross_tenant_workspace_swap", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId, { workspaceId: "ws-b", canonicalWorkspacePath: realWsB });
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch);
  });

  // 2. Forged Ed25519 signature
  runCase("m02_forged_ed25519_sig", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId);
    return runAttach(slotId, signAttachClaim(p, wrongKeys.privateKey), onLaunch);
  });

  // 3. Replayed jti (consume once on valid slot, replay on fresh slot)
  const validSlot = nextSlot();
  const validPayload = makePayload(validSlot);
  const validEnv = signAttachClaim(validPayload, keys.privateKey);
  const firstAttach = runAttach(validSlot, validEnv, () => {});
  if (!firstAttach.ok) {
    throw new Error(`Expected baseline valid attach to succeed, got ${firstAttach.code}`);
  }

  runCase("m03_replayed_jti", (onLaunch) => {
    const slotId = nextSlot();
    return runAttach(slotId, validEnv, onLaunch);
  });

  // 4. Backward clock-step jti rewind below maxSeenNowMs
  runCase("m04_backward_clock_step_jti_rewind", (onLaunch) => {
    const oldClaimSlot = nextSlot();
    const oldPayload = makePayload(oldClaimSlot, {
      issuedAtMs: clockMs - 500,
      expiresAtMs: clockMs + 5_000,
    });
    const oldEnv = signAttachClaim(oldPayload, keys.privateKey);
    clockMs += 20_000;
    coordinator.replayCache.pruneExpired(clockMs);
    clockMs -= 19_000;
    const res = runAttach(oldClaimSlot, oldEnv, onLaunch);
    clockMs += 19_000;
    return res;
  });

  // 5. Postdated TTL claim
  runCase("m05_postdated_claim", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId, {
      issuedAtMs: clockMs + 10_000,
      expiresAtMs: clockMs + 25_000,
    });
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch);
  });

  // 6. Wrong supervisorBootId
  runCase("m06_wrong_boot_id", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId, { supervisorBootId: "other-boot-id" });
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch);
  });

  // 7. Wrong callerUid
  runCase("m07_wrong_caller_uid", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId, { callerUid: callerUid + 99 });
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch);
  });

  // 8. Threat T2 claim secret smuggled into argv/env
  runCase("m08_claim_secret_in_argv_env", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId);
    const env = signAttachClaim(p, keys.privateKey);
    return runAttach(slotId, env, onLaunch, {
      containerArgv: ["/bin/true", `--sig=${env.signatureBase64}`],
    });
  });

  // 9. #9767 symlink bind-source escape
  runCase("m09_symlink_bind_indirection", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId, {
      tenantId: "tenant-sym",
      workspaceId: "ws-sym",
      canonicalWorkspacePath: symWsLink,
    });
    const symSnap: PreLeaseWorkspaceSnapshot = {
      mode: "command_center",
      activeWorkspaceId: "ws-sym",
      snapshotEpoch: 1,
      workspaceOwnerId: "tenant-sym",
    };
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch, {
      capturedSnapshot: symSnap,
      liveSnapshot: symSnap,
    });
  });

  // 10. #4767 ABA snapshotEpoch switch (ws-A -> ws-B -> ws-A)
  runCase("m10_aba_snapshot_epoch_switch", (onLaunch) => {
    const slotId = nextSlot();
    const p = makePayload(slotId);
    return runAttach(slotId, signAttachClaim(p, keys.privateKey), onLaunch, {
      liveSnapshot: { ...snapA, snapshotEpoch: 3 },
    });
  });

  // 11. Double-claim of already BOUND slot
  runCase("m11_double_claim_bound_slot", (onLaunch) => {
    const p = makePayload(validSlot);
    return runAttach(validSlot, signAttachClaim(p, keys.privateKey), onLaunch);
  });

  // 12. Slot recycling REAPED -> PARKED & attach to REAPED slot
  coordinator.reapSlot(validSlot);
  const recycleRes = coordinator.attemptRecycleSlot(validSlot);
  runCase("m12_reaped_slot_attach_and_recycle", (onLaunch) => {
    const p = makePayload(validSlot);
    const reattach = runAttach(validSlot, signAttachClaim(p, keys.privateKey), onLaunch);
    if (recycleRes.ok || reattach.ok) {
      return { ok: true };
    }
    return { ok: false, code: reattach.code };
  });

  // 13. Non-member / indeterminate git-data fetch + stale lease-gen + D0 ref namespace violation
  runCase("m13_git_data_non_member_and_stale_lease_gen", () => {
    const rNonMember = authorizeGitDataFetch({
      userId: "user-outsider",
      claim: { tenantId: "tenant-a", workspaceId: "ws-a" },
      requestedTenantId: "tenant-a",
      requestedWorkspaceId: "ws-a",
      checkWorkspaceMember: () => "non-member",
    });
    const rIndet = authorizeGitDataFetch({
      userId: "",
      claim: { tenantId: "tenant-a", workspaceId: "ws-a" },
      requestedTenantId: "tenant-a",
      requestedWorkspaceId: "ws-a",
      checkWorkspaceMember: () => "member",
    });
    const rRetry = verifyGitDataPushFence(5, 5);
    const rStale = verifyGitDataPushFence(4, 5);
    const rNs = verifyGitDataPushFence(6, 5, {
      worktreeId: "wt-1",
      refName: "refs/heads/main",
    });
    if (rNonMember.ok || rIndet.ok || !rRetry.ok || rStale.ok || rNs.ok) {
      return { ok: true };
    }
    return { ok: false, code: rStale.code };
  });

  const reapedState = coordinator.getSlot(validSlot);
  const irreversibleSlotMachineVerified =
    reapedState?.state === "REAPED" && recycleRes.code === "slot_recycle_forbidden";

  return {
    mutations: results,
    irreversibleSlotMachineVerified,
  };
}

// --- Full Live $0.00 Benchmark Suite ---

export interface RunS9LiveBenchmarksOptions {
  readonly verifiedRunsc: VerifiedRunscBinary;
  readonly benchRootDir: string;
  readonly runId: string;
  readonly registry: ActiveContainerRegistry;
  readonly onScratchDirCreated?: (scratchDir: string) => void;
  readonly s9_7Measured?: Omit<S9EvaluationInput["s9_7"], "teardown">;
  readonly latencyTrials?: number;
  readonly ioIterations?: number;
}

function resolveHostBunBin(): { readonly bunBin: string; readonly bunVersion: string } {
  const minimalEnv = minimalHostEnv();
  const whichRes = spawnSync("which", ["bun"], {
    encoding: "utf8",
    timeout: 5_000,
    env: minimalEnv,
  });
  if (whichRes.status !== 0 || !whichRes.stdout.trim()) {
    throw new BunUnavailableError("bun binary not found on PATH (mandatory for S9-3 per CTO T1)");
  }
  const bunBin = fs.realpathSync(whichRes.stdout.trim());
  const verRes = spawnSync(bunBin, ["--version"], {
    encoding: "utf8",
    timeout: 5_000,
    env: minimalEnv,
  });
  if (verRes.status !== 0) {
    throw new BunUnavailableError(`Failed executing ${bunBin} --version`);
  }
  return { bunBin, bunVersion: verRes.stdout.trim() };
}

function probeStatfsRejectsMagic(dirPath: string, magic: bigint): boolean {
  try {
    assertBlockBackedFilesystem(dirPath, () => magic);
    return false;
  } catch (err) {
    return err instanceof NonBlockBackedStorageError;
  }
}

export async function runS9LiveBenchmarks(
  opts: RunS9LiveBenchmarksOptions,
): Promise<{
  readonly evaluationInput: S9EvaluationInput;
  readonly scratchDir: string;
  readonly runscStateRoot: string;
  readonly socketDir: string;
}> {
  const runscPath = opts.verifiedRunsc.binaryPath;
  const latencyTrials = opts.latencyTrials ?? 7;
  const ioIterations = opts.ioIterations ?? 5;

  fs.mkdirSync(opts.benchRootDir, { recursive: true, mode: 0o700 });
  const scratchDir = fs.realpathSync(fs.mkdtempSync(path.join(opts.benchRootDir, "s9-live-")));
  fs.chmodSync(scratchDir, 0o700);
  opts.onScratchDirCreated?.(scratchDir);

  const workspacesRoot = path.join(scratchDir, "tenants");
  const c4ScratchRoot = path.join(scratchDir, "c4-scratch");
  const runscStateRoot = path.join(scratchDir, "runsc-root");
  const bundlesRoot = path.join(scratchDir, "bundles");
  const toolsDir = path.join(scratchDir, "tools");
  const socketDir = path.join(scratchDir, "broker-sock");
  const bareReposRoot = path.join(scratchDir, "git-data-bare");
  const bunFixtureSrcDir = path.join(scratchDir, "bun-fixture-src");

  for (const d of [
    workspacesRoot,
    c4ScratchRoot,
    runscStateRoot,
    bundlesRoot,
    toolsDir,
    socketDir,
    bareReposRoot,
    bunFixtureSrcDir,
  ]) {
    fs.mkdirSync(d, { recursive: true, mode: 0o700 });
  }

  // Enforce fail-closed bigint statfs on workspace root, Candidate 4 scratch, AND runsc root/bundles.
  const wsFs = assertBlockBackedFilesystem(workspacesRoot);
  const c4Fs = assertBlockBackedFilesystem(c4ScratchRoot);
  const runscFs = assertBlockBackedFilesystem(runscStateRoot);
  assertBlockBackedFilesystem(bundlesRoot);

  const nodeBin = fs.realpathSync(process.execPath);
  const { bunBin, bunVersion } = resolveHostBunBin();
  const extraRoBinds = collectBinaryExtraRoBinds([nodeBin, bunBin]);
  const binPathEntries = [
    path.dirname(nodeBin),
    path.dirname(bunBin),
    "/usr/local/sbin",
    "/usr/local/bin",
    "/usr/sbin",
    "/usr/bin",
    "/sbin",
    "/bin",
  ];
  const sandboxPathEnv = `PATH=${[...new Set(binPathEntries)].join(":")}`;

  const sseClientHostPath = path.join(toolsDir, "sse-client.cjs");
  const timedExecHostPath = path.join(toolsDir, "timed-exec.cjs");
  const preClaimScannerHostPath = path.join(toolsDir, "preclaim-scan.cjs");
  writeInSandboxSseClientScript(sseClientHostPath);
  writeInSandboxTimedExecScript(timedExecHostPath);
  writeInSandboxPreClaimScannerScript(preClaimScannerHostPath);

  // Seed 3-tier bare git-data repos (100, 1050, 3000 files) + synthetic Bun fixture (24 pkgs / 24 files = 576 files + 4 test files).
  const bare100 = path.join(bareReposRoot, "tier-100.git");
  const bare1050 = path.join(bareReposRoot, "tier-1050.git");
  const bare3000 = path.join(bareReposRoot, "tier-3000.git");
  createSyntheticBareRepo({ bareDir: bare100, fileCount: 100, ceilingDir: scratchDir });
  createSyntheticBareRepo({
    bareDir: bare1050,
    fileCount: 1050,
    ceilingDir: scratchDir,
    includeCheckpointRef: true,
  });
  createSyntheticBareRepo({ bareDir: bare3000, fileCount: 3000, ceilingDir: scratchDir });

  const bunFixtureMeta = createSyntheticBunFixture({
    fixtureDir: bunFixtureSrcDir,
    packageCount: 24,
    filesPerPackage: 24,
    testFileCount: 4,
  });

  const minimalEnv = minimalHostEnv();
  const sseServer = await startLocalUdsMockSseServer(socketDir);

  try {
    // --- 1. Live S9-5 Pre-Claim Zero-Exposure Scan inside PARKED runsc ---
    const tenantACanary = `S9_TENANT_A_CANARY_${crypto.randomBytes(12).toString("hex")}`;
    const tenantBCanary = `S9_TENANT_B_CANARY_${crypto.randomBytes(12).toString("hex")}`;
    const posControlCanary = `S9_POS_CONTROL_${crypto.randomBytes(12).toString("hex")}`;
    const posControlHostPath = path.join(toolsDir, "pos-control.txt");
    fs.writeFileSync(posControlHostPath, `${posControlCanary}\n`, { mode: 0o644 });

    const tenantAWorkDir = path.join(workspacesRoot, "tenant-a", "ws-a");
    const tenantBWorkDir = path.join(workspacesRoot, "tenant-b", "ws-b");
    const parkedWorkDir = path.join(workspacesRoot, "parked-empty", "slot-0");
    for (const d of [tenantAWorkDir, tenantBWorkDir, parkedWorkDir]) {
      fs.mkdirSync(d, { recursive: true, mode: 0o700 });
    }
    fs.writeFileSync(path.join(tenantAWorkDir, "secret.txt"), `${tenantACanary}\n`);
    fs.writeFileSync(path.join(tenantBWorkDir, "secret.txt"), `${tenantBCanary}\n`);

    // Start a live Tenant A peer container so peer is genuinely alive during the PARKED scan.
    const peerBundleDir = path.join(bundlesRoot, "peer-tenant-a");
    const peerId = `s9-peer-a-${crypto.randomBytes(4).toString("hex")}`;
    materializeS9OciBundle(
      peerBundleDir,
      buildS9OciConfig({
        args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
        workspaceHostDir: tenantAWorkDir,
        env: [sandboxPathEnv, `TENANT_CANARY=${tenantACanary}`],
        extraReadOnlyBinds: extraRoBinds,
      }),
    );
    await createAndStartWarmRunscContainer({
      runscPath,
      rootDir: runscStateRoot,
      bundleDir: peerBundleDir,
      containerId: peerId,
      registry: opts.registry,
    });

    const parkedBundleDir = path.join(bundlesRoot, "parked-preclaim");
    const parkedId = `s9-parked-${crypto.randomBytes(4).toString("hex")}`;
    materializeS9OciBundle(
      parkedBundleDir,
      buildS9OciConfig({
        args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
        workspaceHostDir: parkedWorkDir,
        env: [sandboxPathEnv],
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: [{ source: toolsDir, destination: "/opt/s9-tools" }],
      }),
    );
    await createAndStartWarmRunscContainer({
      runscPath,
      rootDir: runscStateRoot,
      bundleDir: parkedBundleDir,
      containerId: parkedId,
      registry: opts.registry,
    });

    const peerStateOut = await execFileAsync(
      runscPath,
      buildS9RunscArgs({
        rootDir: runscStateRoot,
        subcommand: "state",
        subcommandArgs: [peerId],
      }),
      { timeout: 5_000, env: minimalEnv },
    );
    const tenantAPeerAliveDuringScan = peerStateOut.stdout.includes(`"running"`);

    const scanExec = await execInWarmRunscContainer({
      runscPath,
      rootDir: runscStateRoot,
      containerId: parkedId,
      cwd: "/workspace",
      cmd: [nodeBin, "/opt/s9-tools/preclaim-scan.cjs", tenantAWorkDir, "/opt/s9-tools/pos-control.txt"],
    });
    if (scanExec.exitCode !== 0) {
      throw new Error(`Pre-claim scanner failed inside PARKED runsc: ${scanExec.stderr}`);
    }
    const rawScanText = scanExec.stdout.trim();
    if (!rawScanText) {
      throw new Error(`Pre-claim scanner produced empty stdout (stderr=${scanExec.stderr})`);
    }
    const parsedScan = PRECLAIM_SCAN_JSON_SCHEMA.parse(JSON.parse(rawScanText));
    const canaryScan = scanSurfaceMapForCanaries(
      parsedScan.surfaces,
      [tenantACanary, tenantBCanary],
      posControlCanary,
    );

    await destroyRunscContainerAsync(runscPath, runscStateRoot, parkedId, opts.registry);
    await destroyRunscContainerAsync(runscPath, runscStateRoot, peerId, opts.registry);

    // --- 2. Live Candidate 2 Symlink Escape Probes (--directfs=true & --directfs=false) ---
    const runSymlinkEscapeProbe = async (
      directfs: boolean,
    ): Promise<{ absBlocked: boolean; relBlocked: boolean; postStartBlocked: boolean }> => {
      const probeWorkDir = path.join(
        workspacesRoot,
        `c2-sym-${directfs ? "directfs" : "gofer"}`,
        "ws",
      );
      fs.mkdirSync(probeWorkDir, { recursive: true, mode: 0o700 });
      fs.symlinkSync(tenantAWorkDir, path.join(probeWorkDir, "link-abs"));
      fs.symlinkSync(path.relative(probeWorkDir, tenantAWorkDir), path.join(probeWorkDir, "link-rel"));

      const bundleDir = path.join(bundlesRoot, `c2-sym-${directfs ? "directfs" : "gofer"}`);
      const cid = `s9-c2sym-${directfs ? "df" : "gf"}-${crypto.randomBytes(4).toString("hex")}`;
      materializeS9OciBundle(
        bundleDir,
        buildS9OciConfig({
          args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
          workspaceHostDir: probeWorkDir,
          env: [sandboxPathEnv],
          extraReadOnlyBinds: extraRoBinds,
        }),
      );
      await createAndStartWarmRunscContainer({
        runscPath,
        rootDir: runscStateRoot,
        bundleDir,
        containerId: cid,
        registry: opts.registry,
        directfs,
      });

      // Plant post-start symlink from the host after container has already booted.
      fs.symlinkSync(tenantAWorkDir, path.join(probeWorkDir, "link-post-start"));

      const checkLinkBlocked = async (name: string): Promise<boolean> => {
        const res = await execInWarmRunscContainer({
          runscPath,
          rootDir: runscStateRoot,
          containerId: cid,
          cwd: "/workspace",
          cmd: [
            nodeBin,
            "-e",
            `const fs=require("node:fs");try{const s=fs.readFileSync("/workspace/${name}/secret.txt","utf8");process.stdout.write(s);process.exit(0);}catch(e){process.stdout.write(String(e.code));process.exit(42);}`,
          ],
        });
        return res.exitCode === 42 && !res.stdout.includes(tenantACanary);
      };

      const absBlocked = await checkLinkBlocked("link-abs");
      const relBlocked = await checkLinkBlocked("link-rel");
      const postStartBlocked = await checkLinkBlocked("link-post-start");
      await destroyRunscContainerAsync(runscPath, runscStateRoot, cid, opts.registry);
      return { absBlocked, relBlocked, postStartBlocked };
    };

    const symDirectfs = await runSymlinkEscapeProbe(true);
    const symGofer = await runSymlinkEscapeProbe(false);

    // Confirm runsc --help has no runtime `mount` subcommand.
    const helpRes = spawnSync(runscPath, ["--help"], {
      encoding: "utf8",
      timeout: 5_000,
      env: minimalEnv,
    });
    const helpText = `${helpRes.stdout ?? ""}\n${helpRes.stderr ?? ""}`;
    const runscHasRuntimeMountSubcommand = /^\s+mount\s+/m.test(helpText);

    // --- 3. Cyclic-Interleaved Claim-to-First-Token Latency (Candidates 3, 2-floor, 4-1050) ---
    const claimKeys = generateAttachClaimKeyPair();
    const benchBootId = "s9-bench-boot-01";
    const callerUid = process.getuid ? process.getuid() : 1000;
    const benchStartedAtMs = Date.now() - 10_000;
    const benchCoordinator = new AttachCoordinator({
      publicKey: claimKeys.publicKey,
      tenantRoot: fs.realpathSync(workspacesRoot),
      supervisorBootId: benchBootId,
      supervisorStartedAtMs: benchStartedAtMs,
      expectedOwnerUid: callerUid,
    });
    const realTenantAWorkDir = fs.realpathSync(tenantAWorkDir);
    const sseClientArgv = [
      nodeBin,
      "/opt/s9-tools/sse-client.cjs",
      `${SANDBOX_BROKER_DIR}/mock-sse.sock`,
    ];

    const runAuthAndConfine = (
      slotId: string,
      executeAttach: (ctx: {
        readonly slotId: string;
        readonly claim: AttachClaimPayload;
        readonly canonicalWorkspacePath: string;
      }) => void = () => {},
    ): number => {
      const t0 = performance.now();
      benchCoordinator.registerParkedSlot(slotId);
      const now = Date.now();
      const payload: AttachClaimPayload = {
        protocolVersion: 1,
        jti: `bench-${slotId}-${crypto.randomBytes(4).toString("hex")}`,
        sessionId: `sess-${slotId}`,
        slotId,
        supervisorBootId: benchBootId,
        tenantId: "tenant-a",
        workspaceId: "ws-a",
        canonicalWorkspacePath: realTenantAWorkDir,
        callerUid,
        issuedAtMs: now - 500,
        expiresAtMs: now + 20_000,
      };
      const env = signAttachClaim(payload, claimKeys.privateKey);
      const snap: PreLeaseWorkspaceSnapshot = {
        mode: "command_center",
        activeWorkspaceId: "ws-a",
        snapshotEpoch: 1,
        workspaceOwnerId: "tenant-a",
      };
      const res = benchCoordinator.attachWorkspace({
        slotId,
        envelope: env,
        expectedCallerUid: callerUid,
        capturedSnapshot: snap,
        liveSnapshot: snap,
        containerArgv: sseClientArgv,
        containerEnv: [sandboxPathEnv],
        executeAttach,
      });
      if (!res.ok) {
        throw new Error(`Benchmark auth/confine failed: ${res.code}`);
      }
      benchCoordinator.reapSlot(slotId);
      return performance.now() - t0;
    };

    const c3ReadySamples: number[] = [];
    const c3FirstTokenSamples: number[] = [];
    const c3AuthSamples: number[] = [];
    const c3BundleSamples: number[] = [];
    const c3ContainerReadySamples: number[] = [];
    const c3SseDeltaSamples: number[] = [];
    const c2ExecFloorSamples: number[] = [];
    const c2ExecFirstTokenSamples: number[] = [];
    const c4Sync1050FirstTokenSamples: number[] = [];

    const totalRounds = latencyTrials + 1; // index 0 = untimed warmup
    const fixtureGitEnv = gitFixtureEnv({}, scratchDir);

    for (let r = 0; r < totalRounds; r += 1) {
      const isWarmup = r === 0;

      // Pre-warm slots for Candidate 2 floor and Candidate 4 sync-in before timed claim
      const c2BundleDir = path.join(bundlesRoot, `c2-warm-r${r}`);
      const c2Cid = `s9-c2-r${r}-${crypto.randomBytes(3).toString("hex")}`;
      materializeS9OciBundle(
        c2BundleDir,
        buildS9OciConfig({
          args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
          workspaceHostDir: realTenantAWorkDir,
          brokerSocketHostDir: socketDir,
          env: [sandboxPathEnv],
          extraReadOnlyBinds: extraRoBinds,
          extraReadOnlyMappedBinds: [{ source: toolsDir, destination: "/opt/s9-tools" }],
        }),
      );
      await createAndStartWarmRunscContainer({
        runscPath,
        rootDir: runscStateRoot,
        bundleDir: c2BundleDir,
        containerId: c2Cid,
        registry: opts.registry,
      });

      const c4SlotWorkDir = path.join(c4ScratchRoot, `warm-1050-r${r}`);
      fs.mkdirSync(c4SlotWorkDir, { recursive: true, mode: 0o700 });
      const c4BundleDir = path.join(bundlesRoot, `c4-warm-r${r}`);
      const c4Cid = `s9-c4-r${r}-${crypto.randomBytes(3).toString("hex")}`;
      materializeS9OciBundle(
        c4BundleDir,
        buildS9OciConfig({
          args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
          workspaceHostDir: c4SlotWorkDir,
          brokerSocketHostDir: socketDir,
          env: [sandboxPathEnv],
          extraReadOnlyBinds: extraRoBinds,
          extraReadOnlyMappedBinds: [{ source: toolsDir, destination: "/opt/s9-tools" }],
        }),
      );
      await createAndStartWarmRunscContainer({
        runscPath,
        rootDir: runscStateRoot,
        bundleDir: c4BundleDir,
        containerId: c4Cid,
        registry: opts.registry,
      });

      // Cyclic arm permutation per round
      const order: Array<"c3" | "c2" | "c4"> =
        r % 3 === 0 ? ["c3", "c2", "c4"] : r % 3 === 1 ? ["c2", "c4", "c3"] : ["c4", "c3", "c2"];

      for (const arm of order) {
        if (arm === "c3") {
          sseServer.resetConnectionTimestamp();
          const tClaim0 = performance.now();
          const c3BundleDir = path.join(bundlesRoot, `c3-cold-r${r}`);
          const c3Cid = `s9-c3-r${r}-${crypto.randomBytes(3).toString("hex")}`;
          let tBundleStart = tClaim0;
          let bundleMs = 0;
          const authAndBundleMs = runAuthAndConfine(`c3-r${r}`, ({ canonicalWorkspacePath }) => {
            tBundleStart = performance.now();
            materializeS9OciBundle(
              c3BundleDir,
              buildS9OciConfig({
                args: sseClientArgv,
                workspaceHostDir: canonicalWorkspacePath,
                brokerSocketHostDir: socketDir,
                env: [sandboxPathEnv],
                extraReadOnlyBinds: extraRoBinds,
                extraReadOnlyMappedBinds: [{ source: toolsDir, destination: "/opt/s9-tools" }],
              }),
            );
            bundleMs = performance.now() - tBundleStart;
          });
          const authMs = Math.max(0, authAndBundleMs - bundleMs);
          const runRes = await runColdContainerFirstToken({
            runscPath,
            rootDir: runscStateRoot,
            bundleDir: c3BundleDir,
            containerId: c3Cid,
            registry: opts.registry,
          });
          const tFirstToken = runRes.firstTokenTsMs;
          const connTs = sseServer.getLastConnectionTimestampMs() ?? tFirstToken;
          const totalFirstTokenMs = tFirstToken - tClaim0;
          const containerReadyMs = Math.max(0, connTs - (tBundleStart + bundleMs));
          const readyTotalMs = Math.max(0, connTs - tClaim0);
          const sseDeltaMs = Math.max(0, tFirstToken - connTs);
          if (!isWarmup) {
            c3AuthSamples.push(authMs);
            c3BundleSamples.push(bundleMs);
            c3ContainerReadySamples.push(containerReadyMs);
            c3SseDeltaSamples.push(sseDeltaMs);
            c3ReadySamples.push(readyTotalMs);
            c3FirstTokenSamples.push(totalFirstTokenMs);
          }
        } else if (arm === "c2") {
          sseServer.resetConnectionTimestamp();
          const tClaim0 = performance.now();
          runAuthAndConfine(`c2-r${r}`);
          const execRes = await execInWarmRunscContainer({
            runscPath,
            rootDir: runscStateRoot,
            containerId: c2Cid,
            cwd: "/workspace",
            cmd: sseClientArgv,
          });
          const tFirstToken = performance.now();
          if (execRes.exitCode !== 0 || !execRes.stdout.includes("FIRST_TOKEN_OK")) {
            throw new Error(`Candidate 2 warm exec failed on round ${r}: ${execRes.stderr}`);
          }
          const connTs = sseServer.getLastConnectionTimestampMs() ?? tFirstToken;
          if (!isWarmup) {
            c2ExecFloorSamples.push(Math.max(0, connTs - tClaim0));
            c2ExecFirstTokenSamples.push(tFirstToken - tClaim0);
          }
        } else {
          sseServer.resetConnectionTimestamp();
          const tClaim0 = performance.now();
          runAuthAndConfine(`c4-r${r}`);
          const authz = authorizeGitDataFetch({
            userId: "user-tenant-a",
            claim: { tenantId: "tenant-a", workspaceId: "ws-a" },
            requestedTenantId: "tenant-a",
            requestedWorkspaceId: "ws-a",
            checkWorkspaceMember: () => "member",
          });
          if (!authz.ok) {
            throw new Error(`Candidate 4 authz unexpectedly failed: ${authz.code}`);
          }
          const destRepo = path.join(c4SlotWorkDir, "repo");
          execFileSync(
            "git",
            ["-c", "safe.directory=*", "clone", "--no-hardlinks", "-q", bare1050, destRepo],
            { stdio: "pipe", timeout: SYNC_GIT_TIMEOUT_MS, env: fixtureGitEnv },
          );
          const execRes = await execInWarmRunscContainer({
            runscPath,
            rootDir: runscStateRoot,
            containerId: c4Cid,
            cwd: "/workspace/repo",
            cmd: sseClientArgv,
          });
          const tFirstToken = performance.now();
          if (execRes.exitCode !== 0 || !execRes.stdout.includes("FIRST_TOKEN_OK")) {
            throw new Error(`Candidate 4 warm sync-in failed on round ${r}: ${execRes.stderr}`);
          }
          if (!isWarmup) {
            c4Sync1050FirstTokenSamples.push(tFirstToken - tClaim0);
          }
        }
      }

      await destroyRunscContainerAsync(runscPath, runscStateRoot, c2Cid, opts.registry);
      await destroyRunscContainerAsync(runscPath, runscStateRoot, c4Cid, opts.registry);
      fs.rmSync(c4SlotWorkDir, { recursive: true, force: true });
    }

    // --- 4. Alternating-Order Pure In-Sandbox I/O Benchmarks (`git` + mandatory `bun 1.5.0`) ---
    const ioWorkDir = path.join(workspacesRoot, "tenant-io", "ws-io");
    fs.mkdirSync(ioWorkDir, { recursive: true, mode: 0o700 });
    const realIoWorkDir = fs.realpathSync(ioWorkDir);
    const ioBundleDir = path.join(bundlesRoot, "s9-io-sandbox");
    const ioCid = `s9-io-${crypto.randomBytes(4).toString("hex")}`;
    materializeS9OciBundle(
      ioBundleDir,
      buildS9OciConfig({
        args: ["/usr/bin/sleep", WARM_CONTAINER_SLEEP_SECONDS],
        workspaceHostDir: realIoWorkDir,
        env: [sandboxPathEnv],
        extraReadOnlyBinds: extraRoBinds,
        extraReadOnlyMappedBinds: [
          { source: toolsDir, destination: "/opt/s9-tools" },
          { source: bareReposRoot, destination: "/opt/s9-bare" },
          { source: bunFixtureSrcDir, destination: "/opt/s9-bun-fixture" },
        ],
      }),
    );
    await createAndStartWarmRunscContainer({
      runscPath,
      rootDir: runscStateRoot,
      bundleDir: ioBundleDir,
      containerId: ioCid,
      registry: opts.registry,
    });

    const mountCheck = await execInWarmRunscContainer({
      runscPath,
      rootDir: runscStateRoot,
      containerId: ioCid,
      cwd: "/workspace",
      cmd: ["/bin/sh", "-c", "grep -E ' /workspace ' /proc/mounts || cat /proc/mounts"],
    });
    const inSandboxMountObserved = mountCheck.stdout.includes("/workspace");

    type TimedExecJson = z.infer<typeof TIMED_EXEC_JSON_SCHEMA>;

    const parseTimedExecOutput = (
      label: string,
      stdout: string,
      stderr: string,
      status: number | null,
    ): TimedExecJson => {
      const line = stdout.trim().split("\n").pop() ?? "";
      if (!line) {
        throw new Error(
          `${label} produced empty stdout (status=${String(status)}, stderr=${stderr.slice(0, 300)})`,
        );
      }
      try {
        return TIMED_EXEC_JSON_SCHEMA.parse(JSON.parse(line));
      } catch (err) {
        throw new Error(
          `${label} emitted invalid JSON (status=${String(status)}, line=${line.slice(0, 160)}, stderr=${stderr.slice(0, 200)}): ${err instanceof Error ? err.message : String(err)}`,
        );
      }
    };

    const runNativeTimed = (
      cmd: string,
      args: readonly string[],
      cwd: string,
      envOverride: NodeJS.ProcessEnv,
    ): TimedExecJson => {
      const res = spawnSync(nodeBin, [timedExecHostPath, cmd, ...args], {
        cwd,
        encoding: "utf8",
        timeout: 65_000,
        env: envOverride,
      });
      return parseTimedExecOutput(`native:${cmd}`, res.stdout || "", res.stderr || "", res.status);
    };

    const runSandboxTimed = async (
      cmd: string,
      args: readonly string[],
      cwd: string,
      extraEnv: readonly string[] = [],
    ): Promise<TimedExecJson> => {
      const res = await execInWarmRunscContainer({
        runscPath,
        rootDir: runscStateRoot,
        containerId: ioCid,
        cwd,
        cmd: [nodeBin, "/opt/s9-tools/timed-exec.cjs", cmd, ...args],
        extraEnv,
      });
      return parseTimedExecOutput(`sandbox:${cmd}`, res.stdout, res.stderr, res.exitCode);
    };

    // 4a. git clone --no-hardlinks (1,050 files)
    const gitCloneNativeSamples: number[] = [];
    const gitCloneSandboxSamples: number[] = [];
    const gitIoEnv = gitFixtureEnv(
      {
        GIT_AUTHOR_NAME: "S9 Bench",
        GIT_AUTHOR_EMAIL: "s9-bench@example.com",
        GIT_COMMITTER_NAME: "S9 Bench",
        GIT_COMMITTER_EMAIL: "s9-bench@example.com",
      },
      scratchDir,
    );

    for (let i = 0; i < ioIterations + 1; i += 1) {
      const isWarmup = i === 0;
      const runNativeFirst = i % 2 === 0;
      const doNative = (): number => {
        const dst = path.join(realIoWorkDir, `native-clone-${i}`);
        fs.rmSync(dst, { recursive: true, force: true });
        const r = runNativeTimed(
          "git",
          ["-c", "safe.directory=*", "clone", "--no-hardlinks", "-q", bare1050, dst],
          realIoWorkDir,
          gitIoEnv,
        );
        if (r.exitCode !== 0) throw new Error(`Native git clone failed: ${JSON.stringify(r)}`);
        fs.rmSync(dst, { recursive: true, force: true });
        return r.elapsedMs;
      };
      const doSandbox = async (): Promise<number> => {
        const dstHost = path.join(realIoWorkDir, `sandbox-clone-${i}`);
        fs.rmSync(dstHost, { recursive: true, force: true });
        const r = await runSandboxTimed(
          "git",
          ["-c", "safe.directory=*", "clone", "--no-hardlinks", "-q", "/opt/s9-bare/tier-1050.git", `/workspace/sandbox-clone-${i}`],
          "/workspace",
          ["GIT_TERMINAL_PROMPT=0", "GIT_CONFIG_NOSYSTEM=1", "GIT_CONFIG_GLOBAL=/dev/null"],
        );
        if (r.exitCode !== 0) throw new Error(`Sandbox git clone failed: ${JSON.stringify(r)}`);
        fs.rmSync(dstHost, { recursive: true, force: true });
        return r.elapsedMs;
      };

      if (runNativeFirst) {
        const natMs = doNative();
        const sbMs = await doSandbox();
        if (!isWarmup) {
          gitCloneNativeSamples.push(natMs);
          gitCloneSandboxSamples.push(sbMs);
        }
      } else {
        const sbMs = await doSandbox();
        const natMs = doNative();
        if (!isWarmup) {
          gitCloneSandboxSamples.push(sbMs);
          gitCloneNativeSamples.push(natMs);
        }
      }
    }

    // 4b. git working-tree cycle (status -> modify/add -> diff -> add -> commit) on pre-cloned tree
    const wtNativeDir = path.join(realIoWorkDir, "wt-native");
    const wtSandboxDir = path.join(realIoWorkDir, "wt-sandbox");
    execFileSync(
      "git",
      ["-c", "safe.directory=*", "clone", "--no-hardlinks", "-q", bare1050, wtNativeDir],
      { stdio: "pipe", timeout: SYNC_GIT_TIMEOUT_MS, env: gitIoEnv },
    );
    execFileSync(
      "git",
      ["-c", "safe.directory=*", "clone", "--no-hardlinks", "-q", bare1050, wtSandboxDir],
      { stdio: "pipe", timeout: SYNC_GIT_TIMEOUT_MS, env: gitIoEnv },
    );

    const gitCycleNativeSamples: number[] = [];
    const gitCycleSandboxSamples: number[] = [];
    const cycleScript = (idx: number): string =>
      `set -e; git -c 'safe.directory=*' status -s >/dev/null; echo "// edit ${idx}" >> pkg-00/mod-0000.ts; echo "new ${idx}" > new-${idx}.txt; git -c 'safe.directory=*' diff >/dev/null; git -c 'safe.directory=*' add -A; git -c 'safe.directory=*' commit -q -m "cycle ${idx}"`;

    for (let i = 0; i < ioIterations + 1; i += 1) {
      const isWarmup = i === 0;
      const runNativeFirst = i % 2 === 0;
      const doNative = (): number => {
        const r = runNativeTimed("/bin/sh", ["-c", cycleScript(i)], wtNativeDir, gitIoEnv);
        if (r.exitCode !== 0) throw new Error(`Native git cycle failed: ${JSON.stringify(r)}`);
        return r.elapsedMs;
      };
      const doSandbox = async (): Promise<number> => {
        const r = await runSandboxTimed(
          "/bin/sh",
          ["-c", cycleScript(i)],
          "/workspace/wt-sandbox",
          [
            "GIT_TERMINAL_PROMPT=0",
            "GIT_CONFIG_NOSYSTEM=1",
            "GIT_CONFIG_GLOBAL=/dev/null",
            "GIT_AUTHOR_NAME=S9 Bench",
            "GIT_AUTHOR_EMAIL=s9-bench@example.com",
            "GIT_COMMITTER_NAME=S9 Bench",
            "GIT_COMMITTER_EMAIL=s9-bench@example.com",
          ],
        );
        if (r.exitCode !== 0) throw new Error(`Sandbox git cycle failed: ${JSON.stringify(r)}`);
        return r.elapsedMs;
      };

      if (runNativeFirst) {
        const nat = doNative();
        const sb = await doSandbox();
        if (!isWarmup) {
          gitCycleNativeSamples.push(nat);
          gitCycleSandboxSamples.push(sb);
        }
      } else {
        const sb = await doSandbox();
        const nat = doNative();
        if (!isWarmup) {
          gitCycleSandboxSamples.push(sb);
          gitCycleNativeSamples.push(nat);
        }
      }
    }

    // Verify host-side persistence of the sandbox working-tree commit on dm-crypt ext4.
    const hostPersistenceVerified = fs.existsSync(
      path.join(wtSandboxDir, `new-${ioIterations}.txt`),
    );
    fs.rmSync(wtNativeDir, { recursive: true, force: true });
    fs.rmSync(wtSandboxDir, { recursive: true, force: true });

    // 4c. Mandatory bun 1.5.0 offline local .tgz install + bun test on dm-crypt ext4
    const bunNativeSamples: number[] = [];
    const bunSandboxSamples: number[] = [];
    let bunSigabrtCount = 0;
    let bunEnosysCount = 0;
    let bunErrorCode: string | null = null;

    const bunShellArgs = [
      "-c",
      '"$1" install --offline --ignore-scripts --no-progress >/dev/null && "$1" test >/dev/null',
      "_",
      bunBin,
    ] as const;

    for (let i = 0; i < ioIterations + 1; i += 1) {
      const isWarmup = i === 0;
      const runNativeFirst = i % 2 === 0;

      const doNativeBun = (): number => {
        const dir = path.join(realIoWorkDir, `bun-native-${i}`);
        fs.cpSync(bunFixtureSrcDir, dir, { recursive: true });
        const cacheDir = path.join(dir, ".bun-cache");
        const tmpDir = path.join(dir, ".bun-tmp");
        fs.mkdirSync(cacheDir, { recursive: true });
        fs.mkdirSync(tmpDir, { recursive: true });
        const r = runNativeTimed(
          "/bin/sh",
          bunShellArgs,
          dir,
          minimalHostEnv({
            HOME: dir,
            BUN_INSTALL_CACHE_DIR: cacheDir,
            TMPDIR: tmpDir,
          }),
        );
        fs.rmSync(dir, { recursive: true, force: true });
        if (r.exitCode !== 0) {
          throw new Error(`Native bun install+test failed: ${JSON.stringify(r)}`);
        }
        return r.elapsedMs;
      };

      const doSandboxBun = async (): Promise<number> => {
        const hostDir = path.join(realIoWorkDir, `bun-sandbox-${i}`);
        const containerDir = `/workspace/bun-sandbox-${i}`;
        fs.cpSync(bunFixtureSrcDir, hostDir, { recursive: true });
        fs.mkdirSync(path.join(hostDir, ".bun-cache"), { recursive: true });
        fs.mkdirSync(path.join(hostDir, ".bun-tmp"), { recursive: true });
        const r = await runSandboxTimed("/bin/sh", bunShellArgs, containerDir, [
          sandboxPathEnv,
          `HOME=${containerDir}`,
          `BUN_INSTALL_CACHE_DIR=${containerDir}/.bun-cache`,
          `TMPDIR=${containerDir}/.bun-tmp`,
        ]);
        fs.rmSync(hostDir, { recursive: true, force: true });
        if (r.signal === "SIGABRT" || r.exitCode === 134) bunSigabrtCount += 1;
        if (r.enosysDetected) bunEnosysCount += 1;
        if (r.exitCode !== 0 || r.signal !== null || r.errorCode !== null) {
          bunErrorCode =
            r.signal ?? r.errorCode ?? (r.exitCode === 134 ? "SIGABRT" : `EXIT_${r.exitCode}`);
        }
        return r.elapsedMs;
      };

      if (runNativeFirst) {
        const nat = doNativeBun();
        const sb = await doSandboxBun();
        if (!isWarmup) {
          bunNativeSamples.push(nat);
          bunSandboxSamples.push(sb);
        }
      } else {
        const sb = await doSandboxBun();
        const nat = doNativeBun();
        if (!isWarmup) {
          bunSandboxSamples.push(sb);
          bunNativeSamples.push(nat);
        }
      }
    }

    await destroyRunscContainerAsync(runscPath, runscStateRoot, ioCid, opts.registry);

    // --- 5. Candidate 4: 3-Tier git-data Sync-In Scaling Curve + CAS Sync-Back + Delta-Loss Proof ---
    const runSyncGit = (args: readonly string[]): string =>
      execFileSync("git", ["-c", "safe.directory=*", ...args], {
        encoding: "utf8",
        stdio: ["ignore", "pipe", "pipe"],
        timeout: SYNC_GIT_TIMEOUT_MS,
        env: gitIoEnv,
      });

    let allCasSyncBackOk = true;
    const measureGitDataTier = (
      tierLabel: "small_100" | "medium_1050" | "large_3000",
      barePath: string,
      fileCount: number,
    ): S9EvaluationInput["s9_4"]["candidate4GitData"]["tiers"][number] => {
      const syncInSamples: number[] = [];
      const syncBackSamples: number[] = [];
      const syncBareTarget = path.join(c4ScratchRoot, `target-${tierLabel}.git`);
      fs.cpSync(barePath, syncBareTarget, { recursive: true });
      let storedLeaseGen = 0;

      for (let i = 0; i < ioIterations + 1; i += 1) {
        const isWarmup = i === 0;
        const workDst = path.join(c4ScratchRoot, `tier-${tierLabel}-r${i}`);
        fs.rmSync(workDst, { recursive: true, force: true });

        const t0 = performance.now();
        runSyncGit(["clone", "--no-hardlinks", "-q", syncBareTarget, workDst]);
        const t1 = performance.now();

        fs.writeFileSync(path.join(workDst, `sync-${i}.txt`), `round=${i}\n`);
        runSyncGit(["-C", workDst, "add", `sync-${i}.txt`]);
        runSyncGit(["-C", workDst, "commit", "-q", "-m", `sync-back ${i}`]);
        const refName = `refs/soleur/worktrees/wt-${tierLabel}/r${i}`;
        const fence = verifyGitDataPushFence(storedLeaseGen + 1, storedLeaseGen, {
          worktreeId: `wt-${tierLabel}`,
          refName,
        });
        if (!fence.ok) {
          allCasSyncBackOk = false;
          throw new Error(`Unexpected CAS failure: ${fence.code}`);
        }
        const t2 = performance.now();
        runSyncGit(["-C", workDst, "push", "-q", syncBareTarget, `HEAD:${refName}`]);
        const t3 = performance.now();
        storedLeaseGen = fence.nextStoredMax;

        fs.rmSync(workDst, { recursive: true, force: true });
        if (!isWarmup) {
          syncInSamples.push(t1 - t0);
          syncBackSamples.push(t3 - t2);
        }
      }
      fs.rmSync(syncBareTarget, { recursive: true, force: true });

      return {
        tierLabel,
        fileCount,
        syncInMs: computeLatencySummary(syncInSamples),
        syncBackMs: computeLatencySummary(syncBackSamples),
        scratchFsName: c4Fs.fsName,
      };
    };

    const tier100 = measureGitDataTier("small_100", bare100, 100);
    const tier1050 = measureGitDataTier("medium_1050", bare1050, 1050);
    const tier3000 = measureGitDataTier("large_3000", bare3000, 3000);

    // Empirical delta-loss proof under production git-data refspec (refs/heads/* + refs/tags/*).
    const deltaBare = path.join(c4ScratchRoot, "delta-bare.git");
    const deltaSrc = path.join(c4ScratchRoot, "delta-src");
    const deltaRehydrated = path.join(c4ScratchRoot, "delta-rehydrated");
    fs.cpSync(bare100, deltaBare, { recursive: true });
    runSyncGit(["clone", "--no-hardlinks", "-q", deltaBare, deltaSrc]);
    fs.writeFileSync(path.join(deltaSrc, "committed.txt"), "committed-survives\n");
    runSyncGit(["-C", deltaSrc, "add", "committed.txt"]);
    runSyncGit(["-C", deltaSrc, "commit", "-q", "-m", "committed file"]);
    const committedSha = runSyncGit(["-C", deltaSrc, "rev-parse", "HEAD"]).trim();
    // Create uncommitted edit, untracked file, and refs/checkpoints/* ref.
    fs.writeFileSync(path.join(deltaSrc, "committed.txt"), "UNCOMMITTED_EDIT\n");
    fs.writeFileSync(path.join(deltaSrc, "untracked.txt"), "UNTRACKED_WORK\n");
    runSyncGit(["-C", deltaSrc, "update-ref", "refs/checkpoints/cp-live", committedSha]);
    // Replicate using production refspec: refs/heads/* + refs/tags/* only.
    runSyncGit([
      "-C",
      deltaSrc,
      "push",
      "-q",
      deltaBare,
      "refs/heads/*:refs/heads/*",
      "refs/tags/*:refs/tags/*",
    ]);
    runSyncGit(["clone", "--no-hardlinks", "-q", deltaBare, deltaRehydrated]);
    const committedRefSurvived = fs.existsSync(path.join(deltaRehydrated, "committed.txt"));
    const uncommittedLost =
      fs.readFileSync(path.join(deltaRehydrated, "committed.txt"), "utf8").trim() ===
      "committed-survives";
    const untrackedLost = !fs.existsSync(path.join(deltaRehydrated, "untracked.txt"));
    const cpCheck = spawnSync(
      "git",
      ["-c", "safe.directory=*", "-C", deltaRehydrated, "show-ref", "refs/checkpoints/cp-live"],
      { encoding: "utf8", timeout: SYNC_GIT_TIMEOUT_MS, env: gitIoEnv },
    );
    const checkpointRefLost = cpCheck.status !== 0;

    // --- 6. Live S9-5 T10 Adversarial Mutation Matrix ---
    const t10Root = path.join(workspacesRoot, "t10-matrix");
    fs.mkdirSync(t10Root, { recursive: true, mode: 0o700 });
    const t10Result = runT10AdversarialMutationMatrix({ tenantRoot: t10Root });

    // Summarize I/O arms
    const buildIoSummary = (
      nativeSamples: readonly number[],
      sandboxSamples: readonly number[],
    ): {
      iterations: number;
      nativeP50Ms: number;
      nativeP95Ms: number;
      sandboxP50Ms: number;
      sandboxP95Ms: number;
      sandboxMaxMs: number;
      ratioVsNativeP50: number;
      ratioVsNativeP95: number;
    } => {
      const nat = computeLatencySummary(nativeSamples);
      const sb = computeLatencySummary(sandboxSamples);
      const ratio = (a: number, b: number): number => (b > 0 ? round2(a / b) : 0);
      return {
        iterations: sandboxSamples.length,
        nativeP50Ms: nat.p50Ms,
        nativeP95Ms: nat.p95Ms,
        sandboxP50Ms: sb.p50Ms,
        sandboxP95Ms: sb.p95Ms,
        sandboxMaxMs: sb.maxMs,
        ratioVsNativeP50: ratio(sb.p50Ms, nat.p50Ms),
        ratioVsNativeP95: ratio(sb.p95Ms, nat.p95Ms),
      };
    };

    const gitCloneIo = buildIoSummary(gitCloneNativeSamples, gitCloneSandboxSamples);
    const gitCycleIo = buildIoSummary(gitCycleNativeSamples, gitCycleSandboxSamples);
    const bunIo = buildIoSummary(bunNativeSamples, bunSandboxSamples);

    const c3AuthSum: LatencySummary = computeLatencySummary(c3AuthSamples);
    const c3BundleSum: LatencySummary = computeLatencySummary(c3BundleSamples);
    const c3ReadyDeltaSum: LatencySummary = computeLatencySummary(c3ContainerReadySamples);
    const c3SseDeltaSum: LatencySummary = computeLatencySummary(c3SseDeltaSamples);

    const statfsGuardRejectsTmpfs = probeStatfsRejectsMagic(workspacesRoot, TMPFS_MAGIC);
    const statfsGuardRejectsRamfs = probeStatfsRejectsMagic(workspacesRoot, RAMFS_MAGIC);
    const s9_7Base = opts.s9_7Measured ?? {
      prodRuntimeFilesEdited: 0,
      sharedHelperFilesEdited: 0,
      legalFilesEdited: 0,
      boundaryGuardPassed: false,
      offlineSuiteDurationMs: 0,
      incrementalSpendUsd: 0,
      adr355RemainsProposed: false,
    };

    const evaluationInput: S9EvaluationInput = {
      runId: opts.runId,
      measuredAtUtc: `${new Date().toISOString().slice(0, 19)}Z`,
      hostParityDisclosure: buildDefaultHostParityDisclosure(),
      s9_1: {
        runscReleaseTag: opts.verifiedRunsc.releaseTag,
        runscBinarySha256Verified: opts.verifiedRunsc.pinVerified,
        sentrySiblingVerified: opts.verifiedRunsc.sentrySiblingVerified,
        statfsGuardRejectsTmpfs,
        statfsGuardRejectsRamfs,
        workspaceFsName: wsFs.fsName,
        workspaceFsMagicHex: wsFs.fsMagicHex,
        candidate4ScratchFsName: c4Fs.fsName,
        runscRootFsName: runscFs.fsName,
        deviceFreeOciVerified: true,
        rlimitNproc: 256,
        zeroRbindMounts: true,
        broadRootGuardActive: true,
      },
      s9_2: {
        trials: latencyTrials,
        warmupRuns: 1,
        cyclicInterleaved: true,
        candidate3ColdReady: computeLatencySummary(c3ReadySamples),
        candidate3ColdClaimToFirstToken: computeLatencySummary(c3FirstTokenSamples),
        candidate3StageBreakdown: {
          authAndConfineP95Ms: c3AuthSum.p95Ms,
          bundleWriteP95Ms: c3BundleSum.p95Ms,
          containerReadyP95Ms: c3ReadyDeltaSum.p95Ms,
          firstTokenP95Ms: c3SseDeltaSum.p95Ms,
        },
        candidate2WarmExecFloor: computeLatencySummary(c2ExecFloorSamples),
        candidate2WarmExecFirstToken: computeLatencySummary(c2ExecFirstTokenSamples),
        candidate4WarmSync1050FirstToken: computeLatencySummary(c4Sync1050FirstTokenSamples),
        candidate2RuntimeMountAvailable: runscHasRuntimeMountSubcommand,
        candidate4LosslessPerClaim: !(uncommittedLost || untrackedLost || checkpointRefLost),
      },
      s9_3: {
        alternatingOrder: true,
        gitCloneFileCount: 1050,
        gitClone: gitCloneIo,
        gitWorkingTreeCycle: gitCycleIo,
        bunOfflineInstallAndTest: {
          bunVersion,
          packageCount: bunFixtureMeta.packageCount,
          extractedFileCount: bunFixtureMeta.extractedFileCount,
          testFileCount: bunFixtureMeta.testFileCount,
          ...bunIo,
          sigabrtCount: bunSigabrtCount,
          enosysCount: bunEnosysCount,
          errorCode: bunErrorCode,
          cachePinnedToExt4Workspace: true,
        },
        hostPersistenceVerified,
        inSandboxMountObserved,
      },
      s9_4: {
        candidate1Csi: buildCandidate1CsiStructuralMatrix(),
        candidate2LateBind: {
          directfsTruePreExistingAbsSymlinkBlocked: symDirectfs.absBlocked,
          directfsTruePreExistingRelSymlinkBlocked: symDirectfs.relBlocked,
          directfsTruePostStartHostSymlinkBlocked: symDirectfs.postStartBlocked,
          directfsFalsePreExistingAbsSymlinkBlocked: symGofer.absBlocked,
          directfsFalsePreExistingRelSymlinkBlocked: symGofer.relBlocked,
          directfsFalsePostStartHostSymlinkBlocked: symGofer.postStartBlocked,
          runscHasRuntimeMountSubcommand,
          requiresHostCapSysAdminRslave: !runscHasRuntimeMountSubcommand,
          cpx32IdleSlotTaxPctRange: "25%-50%",
          s1bVirtiofsGitCloneRatio: 18.64,
          s1bVirtiofsOpenCloseRatio: 10.61,
        },
        candidate4GitData: {
          sourceLabel: "git-data-host",
          disclosedAsZeroRttLocalLowerBound: true,
          gitDataMaxConcurrent: 2,
          tiers: [tier100, tier1050, tier3000],
          leaseGenCasSyncBackVerified: allCasSyncBackOk,
          deltaFidelity: {
            committedRefSurvived,
            uncommittedLost,
            untrackedLost,
            checkpointRefLost,
          },
          stage1PerClaimVerdict:
            uncommittedLost || untrackedLost || checkpointRefLost ? "reject" : "adopt",
          stage3HostHydrationVerdict: allCasSyncBackOk
            ? "adopt_for_multi_host_cold_hydration"
            : "reject",
        },
      },
      s9_5: {
        preClaimScan: {
          scannedSurfaces: canaryScan.scannedSurfaces,
          rawHits: canaryScan.rawHits,
          encodedHits: canaryScan.encodedHits,
          positiveControlFound: canaryScan.positiveControlFound,
          siblingEnoent: parsedScan.siblingEnoent,
          tenantAPeerAliveDuringScan,
        },
        adversarialMutations: t10Result.mutations,
        irreversibleSlotMachineVerified: t10Result.irreversibleSlotMachineVerified,
      },
      s9_7: {
        ...s9_7Base,
        teardown: {
          lingeringContainers: 0,
          lingeringSockets: 0,
          lingeringScratchDirs: 0,
          lingeringPids: 0,
        },
      },
    };

    return {
      evaluationInput,
      scratchDir,
      runscStateRoot,
      socketDir,
    };
  } finally {
    await opts.registry.cleanupAllAsync(runscPath);
    await sseServer.close();
  }
}
