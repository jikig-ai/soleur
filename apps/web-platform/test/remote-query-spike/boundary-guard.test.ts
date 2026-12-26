/**
 * Stage 0 Spike S4 (#9846) — Guard 1: Transport-Neutrality, Executor Isolation,
 * & Zero-Production-Leakage Boundary Guard (T-U5).
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`,
 * `globPrefix`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`, `stripComments`).
 *
 * Hardened against every bypass enumerated by the structural-enumeration seat:
 *   - Scan 1: enforces type-only `@anthropic-ai/claude-agent-sdk` (`!edge.runtime`), closed
 *     package allowlist, and checks comment-stripped source for `process.getBuiltinModule`,
 *     indirect `require`, and `import.meta["glob"]`.
 *   - Scan 2: closed allowlist for BOTH in-repo modules and external/Node packages across
 *     runtime + type edges (zero DB/BYOK/cc-dispatcher/model-relay/hash-key/node:module),
 *     plus `@/` normalization.
 *   - Scan 3: normalizes `@/` paths, flags `../` traversal back into `web-platform/test/remote-query-spike`,
 *     checks ancestor/root-relative `import.meta.glob`, flags computed imports naming the spike,
 *     scans non-spike `test/` barrels, includes `proxy.ts` when present, and counts readable files
 *     for the anti-vacuity floor.
 */
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  APP_ROOT,
  codeTree,
  diskReader,
  globPrefix,
  importClosure,
  moduleEdges,
  overlay,
  PRODUCTION_FILES,
  PRODUCTION_TREES,
  resolveModuleFile,
  resolveSpecifier,
  stripComments,
  type SourceReader,
} from "../approval/source-scan";

const CORE_FILES: readonly string[] = [
  "test/remote-query-spike/protocol.ts",
  "test/remote-query-spike/framing.ts",
  "test/remote-query-spike/remote-query.ts",
];

const EXECUTOR_FILES: readonly string[] = [
  "test/remote-query-spike/executor-query.ts",
  "test/remote-query-spike/executor-worker.ts",
];

/** Runtime packages admitted in the transport-neutral core (Scan 1). */
const CORE_ALLOWED_RUNTIME_PACKAGES = new Set<string>(["node:crypto", "zod", "zod/v4"]);
/** Packages admitted strictly as type-only (`!edge.runtime`) in core & executor (Scan 1 & 2). */
const TYPE_ONLY_PACKAGES = new Set<string>(["@anthropic-ai/claude-agent-sdk"]);

/** Closed allowlists for Scan 2 (executor-query.ts vs executor-worker.ts). */
const EXECUTOR_QUERY_ALLOWED_MODULES = new Set<string>(["test/remote-query-spike/protocol.ts"]);
const EXECUTOR_WORKER_ALLOWED_MODULES = new Set<string>([...CORE_FILES, ...EXECUTOR_FILES]);
const EXECUTOR_WORKER_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:crypto",
  "node:net",
  "node:readline",
  "node:stream",
  "node:tls",
  "zod",
  "zod/v4",
]);

/** Dynamic/indirect module loader bypass tokens scanned on comment-stripped source. */
const EVASIVE_LOADER_RE =
  /\bprocess\s*\.\s*getBuiltinModule\b|\(\s*require\s*\)|\b(?:module|globalThis)\s*\.\s*require\b|import\s*\.\s*meta\s*\[\s*["'`]glob/;

const SPIKE_PREFIX = "test/remote-query-spike/";
const SPIKE_DIR = "test/remote-query-spike";

/** Memoize per-file Scan 3 AST results keyed by exact file content so overlay mutations re-parse only modified files. */
const scan3FileCache = new Map<string, { src: string; problems: string[] }>();

/**
 * Sound fast prefilter for Scan 3: every violation branch in `auditProdFileForSpikeLeak` requires
 * `remote-query-spike`, `import.meta` (glob expression), or a string-escape (`\u`/`\x`).
 * Files matching none of these tokens provably have zero Scan 3 violations without invoking TS AST parse.
 * Transitive non-spike barrels under `test/` are scanned directly as members of `prodFiles`.
 */
const MAY_REFERENCE_SPIKE_RE = /remote-query-spike|import\s*\.\s*meta|\\[ux]/;

function auditProdFileForSpikeLeak(file: string, src: string): string[] {
  const cached = scan3FileCache.get(file);
  if (cached !== undefined && cached.src === src) {
    return cached.problems;
  }
  if (!MAY_REFERENCE_SPIKE_RE.test(src)) {
    const empty: string[] = [];
    scan3FileCache.set(file, { src, problems: empty });
    return empty;
  }
  const fileProblems: string[] = [];
  // Only invoke expensive token-level `stripComments` when raw `src` actually mentions `remote-query-spike`
  // (blanking comments can never introduce that token).
  const stripped = src.includes("remote-query-spike") ? stripComments(src, file) : null;
  if (stripped !== null && stripped.includes("remote-query-spike") && EVASIVE_LOADER_RE.test(stripped)) {
    fileProblems.push(`scan3-evasive-prod-leak: ${file}`);
  }
  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (stripped !== null && stripped.includes("remote-query-spike")) {
        fileProblems.push(`scan3-computed-prod-leak: ${file}`);
      }
      continue;
    }
    if (pointsIntoSpike(file, edge.spec, Boolean(edge.glob))) {
      fileProblems.push(`scan3-prod-leak: ${file} imports ${edge.spec}`);
    }
  }
  scan3FileCache.set(file, { src, problems: fileProblems });
  return fileProblems;
}

function normalizeAliasOrRelative(from: string, spec: string): string | null {
  if (spec.startsWith("@/")) {
    return path.posix.normalize(spec.slice(2));
  }
  if (spec.startsWith("/")) {
    return path.posix.normalize(spec.slice(1));
  }
  if (spec.startsWith("./") || spec.startsWith("../")) {
    const rawJoined = path.posix.join(path.posix.dirname(from), spec);
    return path.posix.normalize(rawJoined);
  }
  return resolveSpecifier(from, spec);
}

function pointsIntoSpike(from: string, spec: string, isGlob: boolean): boolean {
  const effective = isGlob ? globPrefix(spec) : spec;
  if (effective.includes("remote-query-spike")) return true;
  const normalized = normalizeAliasOrRelative(from, effective);
  if (normalized === null) return false;
  if (
    normalized === SPIKE_DIR ||
    normalized.startsWith(SPIKE_PREFIX) ||
    normalized.includes(`/${SPIKE_DIR}`)
  ) {
    return true;
  }
  // Ancestor glob check (e.g. `../test/*/protocol.ts` -> normalized `"test/"` or `"test"`).
  if (isGlob) {
    const cleanDir = normalized.endsWith("/") ? normalized : `${normalized}/`;
    if (SPIKE_PREFIX.startsWith(cleanDir)) {
      return true;
    }
  }
  return false;
}

export interface BoundaryAuditResult {
  readonly checkedCoreFiles: number;
  readonly checkedExecutorFiles: number;
  readonly checkedProdFiles: number;
  readonly problems: string[];
}

let cachedDiskProdFiles: readonly string[] | null = null;

function getDefaultProdFiles(read: SourceReader): readonly string[] {
  if (cachedDiskProdFiles === null) {
    const nonSpikeTestFiles = codeTree(APP_ROOT, "test").filter(
      (f) => !f.startsWith(SPIKE_PREFIX) && f !== SPIKE_DIR,
    );
    cachedDiskProdFiles = [
      ...PRODUCTION_TREES.flatMap((dir) => codeTree(APP_ROOT, dir)),
      ...nonSpikeTestFiles,
    ];
  }
  const rootProdFiles = [...PRODUCTION_FILES, "proxy.ts"].filter((f) => read(f) !== undefined);
  return [...cachedDiskProdFiles, ...rootProdFiles];
}

export function runS4BoundaryAudit(
  read: SourceReader,
  opts?: {
    coreEntries?: readonly string[];
    executorEntries?: readonly string[];
    prodFiles?: readonly string[];
    extraProdFiles?: readonly string[];
  },
): BoundaryAuditResult {
  const coreEntries = opts?.coreEntries ?? CORE_FILES;
  const executorEntries = opts?.executorEntries ?? EXECUTOR_FILES;
  const baseProdFiles = opts?.prodFiles ?? getDefaultProdFiles(read);
  const prodFiles = [...baseProdFiles, ...(opts?.extraProdFiles ?? [])];

  // Anti-vacuity floors on entry counts.
  if (coreEntries.length < 3) {
    throw new Error(`Guard 1 vacuity failure: checkedCoreFiles=${coreEntries.length} < 3`);
  }
  if (executorEntries.length < 2) {
    throw new Error(`Guard 1 vacuity failure: checkedExecutorFiles=${executorEntries.length} < 2`);
  }

  const problems: string[] = [];

  // Scan 1: Transport-neutral core (type + runtime closure + closed package allowlist + type-only SDK).
  const coreClosure = importClosure(coreEntries, read, { types: true });
  for (const u of coreClosure.unresolved) {
    problems.push(`scan1-unresolved: ${u}`);
  }
  const allowedCoreSet = new Set<string>(coreEntries);
  for (const file of coreClosure.files) {
    if (!allowedCoreSet.has(file)) {
      problems.push(`scan1-core-out-of-bounds: ${file}`);
    }
    const src = read(file) ?? "";
    const stripped = stripComments(src, file);
    if (EVASIVE_LOADER_RE.test(stripped)) {
      problems.push(`scan1-evasive-loader: ${file}`);
    }
    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        problems.push(`scan1-computed-import: ${file}`);
        continue;
      }
      const resolved = resolveModuleFile(file, edge.spec, read);
      if (resolved === null) {
        if (TYPE_ONLY_PACKAGES.has(edge.spec)) {
          if (edge.runtime) {
            problems.push(`scan1-runtime-type-only-package: ${file} runtime-imports ${edge.spec}`);
          }
        } else if (!CORE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec)) {
          problems.push(`scan1-forbidden-package: ${file} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan1-unresolved-spec: ${file} -> ${edge.spec}`);
      } else if (!allowedCoreSet.has(resolved)) {
        problems.push(`scan1-forbidden-module: ${file} -> ${resolved}`);
      }
    }
  }

  // Scan 2: Closed allowlist across BOTH runtime and type edges for executor-query.ts & executor-worker.ts.
  const execClosure = importClosure(executorEntries, read, { types: true });
  for (const u of execClosure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }
  for (const file of execClosure.files) {
    const isQueryFile = file === "test/remote-query-spike/executor-query.ts";
    if (!EXECUTOR_WORKER_ALLOWED_MODULES.has(file)) {
      problems.push(`scan2-forbidden-executor-dep: ${file}`);
    }
    const src = read(file) ?? "";
    const stripped = stripComments(src, file);
    if (EVASIVE_LOADER_RE.test(stripped)) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }
    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      const normalized = normalizeAliasOrRelative(file, edge.spec);
      const resolved = resolveModuleFile(file, edge.spec, read);
      if (resolved === null) {
        if (TYPE_ONLY_PACKAGES.has(edge.spec)) {
          if (edge.runtime) {
            problems.push(`scan2-runtime-type-only-package: ${file} runtime-imports ${edge.spec}`);
          }
        } else if (isQueryFile || !EXECUTOR_WORKER_ALLOWED_RUNTIME_PACKAGES.has(edge.spec)) {
          problems.push(`scan2-forbidden-executor-package: ${file} -> ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan2-unresolved-spec: ${file} -> ${edge.spec}`);
      } else {
        const canonicalTarget = path.posix.normalize(resolved);
        const allowedModSet = isQueryFile ? EXECUTOR_QUERY_ALLOWED_MODULES : EXECUTOR_WORKER_ALLOWED_MODULES;
        if (!allowedModSet.has(canonicalTarget)) {
          problems.push(`scan2-forbidden-executor-dep: ${file} -> ${canonicalTarget}`);
        }
        if (isQueryFile && edge.runtime) {
          problems.push(`scan2-executor-query-runtime-import: ${file} -> ${canonicalTarget}`);
        }
        // Also guard against unnormalized `@/` strings (e.g., `@/lib/./supabase/service`).
        if (normalized !== null && !allowedModSet.has(canonicalTarget)) {
          problems.push(`scan2-normalized-forbidden: ${file} -> ${normalized}`);
        }
      }
    }
  }

  // Scan 3: Zero production files (or non-spike test barrels) import test/remote-query-spike/.
  let readableProdFiles = 0;
  for (const file of prodFiles) {
    const src = read(file);
    if (src === undefined) continue;
    readableProdFiles += 1;
    for (const p of auditProdFileForSpikeLeak(file, src)) {
      problems.push(p);
    }
  }

  if (readableProdFiles < 50) {
    throw new Error(`Guard 1 vacuity failure: readableProdFiles=${readableProdFiles} < 50`);
  }

  return {
    checkedCoreFiles: coreClosure.files.length,
    checkedExecutorFiles: execClosure.files.length,
    checkedProdFiles: readableProdFiles,
    problems,
  };
}

describe("Guard 1 (T-U5): S4 transport-neutrality, executor isolation, & zero production leakage", () => {
  it("passes cleanly on the shipped repository tree", () => {
    const res = runS4BoundaryAudit(diskReader);
    expect(res.problems).toEqual([]);
    expect(res.checkedCoreFiles).toBeGreaterThanOrEqual(3);
    expect(res.checkedExecutorFiles).toBeGreaterThanOrEqual(2);
    expect(res.checkedProdFiles).toBeGreaterThanOrEqual(50);
  });

  it("Mutation Row 1 (RED): catches transport package (node:tls) AND runtime SDK import leaked into core remote-query.ts", () => {
    const base = diskReader("test/remote-query-spike/remote-query.ts") ?? "";
    const mutatedTls = overlay({
      "test/remote-query-spike/remote-query.ts": `import tls from "node:tls";\nvoid tls;\n${base}`,
    });
    const resTls = runS4BoundaryAudit(mutatedTls);
    expect(resTls.problems.some((p) => p.includes("scan1-forbidden-package") && p.includes("node:tls"))).toBe(true);

    const mutatedSdkRuntime = overlay({
      "test/remote-query-spike/remote-query.ts": `import { query } from "@anthropic-ai/claude-agent-sdk";\nvoid query;\n${base}`,
    });
    const resSdk = runS4BoundaryAudit(mutatedSdkRuntime);
    expect(resSdk.problems.some((p) => p.includes("scan1-runtime-type-only-package"))).toBe(true);
  });

  it("Mutation Row 2 (RED): catches Supabase service-role (including unnormalized @/lib/./supabase/service) and @supabase/supabase-js in executor", () => {
    const baseQuery = diskReader("test/remote-query-spike/executor-query.ts") ?? "";
    const mutatedUnnorm = overlay({
      "test/remote-query-spike/executor-query.ts": `import { createServiceClient } from "@/lib/./supabase/service";\nvoid createServiceClient;\n${baseQuery}`,
    });
    const resUnnorm = runS4BoundaryAudit(mutatedUnnorm);
    expect(resUnnorm.problems.some((p) => p.includes("scan2-forbidden-executor-dep"))).toBe(true);

    const baseWorker = diskReader("test/remote-query-spike/executor-worker.ts") ?? "";
    const mutatedPkg = overlay({
      "test/remote-query-spike/executor-worker.ts": `import { createClient } from "@supabase/supabase-js";\nvoid createClient;\n${baseWorker}`,
    });
    const resPkg = runS4BoundaryAudit(mutatedPkg);
    expect(resPkg.problems.some((p) => p.includes("scan2-forbidden-executor-package"))).toBe(true);
  });

  it("Mutation Row 3 (RED): catches second production file (canonical AND unnormalized @/server/../) importing test/remote-query-spike/protocol", () => {
    const mutated = overlay({
      "server/z-second-prod-file.ts": `import { PROTOCOL_VERSION } from "../test/remote-query-spike/protocol";\nexport const v = PROTOCOL_VERSION;\n`,
      "server/z-unnorm-prod-file.ts": `import { PROTOCOL_VERSION } from "@/server/../test/remote-query-spike/protocol";\nexport const v = PROTOCOL_VERSION;\n`,
    });
    const res = runS4BoundaryAudit(mutated, {
      extraProdFiles: ["server/z-second-prod-file.ts", "server/z-unnorm-prod-file.ts"],
    });
    expect(res.problems.some((p) => p.includes("scan3-prod-leak") && p.includes("z-second-prod-file.ts"))).toBe(true);
    expect(res.problems.some((p) => p.includes("scan3-prod-leak") && p.includes("z-unnorm-prod-file.ts"))).toBe(true);
  });

  it("Mutation Row 4 (RED): dispatch vacuity throws when given empty or unreadable file lists", () => {
    expect(() => runS4BoundaryAudit(diskReader, { coreEntries: [] })).toThrow(/vacuity failure/);
    expect(() => runS4BoundaryAudit(diskReader, { executorEntries: [] })).toThrow(/vacuity failure/);
    expect(() => runS4BoundaryAudit(diskReader, { prodFiles: [] })).toThrow(/vacuity failure/);
    const fakeUnreadable = Array.from({ length: 60 }, (_, i) => `server/does-not-exist-${i}.ts`);
    expect(() => runS4BoundaryAudit(diskReader, { prodFiles: fakeUnreadable })).toThrow(/vacuity failure/);
  });

  it("Mutation Row 5 (PASS): non-canonical compliant helper importing only node:crypto and zod passes GREEN", () => {
    const mutated = overlay({
      "test/remote-query-spike/extra-helper.ts": `import { createHash } from "node:crypto";\nimport { z } from "zod/v4";\nexport const S = z.string();\nexport const h = (x: string) => createHash("sha256").update(x).digest("hex");\n`,
    });
    const res = runS4BoundaryAudit(mutated, {
      coreEntries: [...CORE_FILES, "test/remote-query-spike/extra-helper.ts"],
    });
    expect(res.problems).toEqual([]);
    expect(res.checkedCoreFiles).toBe(4);
  });
});
