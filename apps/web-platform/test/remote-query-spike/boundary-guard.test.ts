/**
 * Stage 0 Spike S4 (#9846) — Guard 1: Transport-Neutrality, Executor Isolation,
 * & Zero-Production-Leakage Boundary Guard (T-U5).
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`,
 * `globPrefix`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`).
 */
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

/** Closed external package allowlist for the transport-neutral RemoteQuery core (Guard 1 Scan 1). */
const CORE_ALLOWED_PACKAGES = new Set<string>([
  "node:crypto",
  "zod",
  "zod/v4",
  "@anthropic-ai/claude-agent-sdk",
]);

/** Forbidden control-plane specifiers/paths for executor query construction & worker (Guard 1 Scan 2). */
const EXECUTOR_DENIED_PATTERNS: readonly RegExp[] = [
  /^@?\/?lib\/supabase\//,
  /(?:^|\/)lib\/supabase\//,
  /(?:^|\/)server\/byok/,
  /(?:^|\/)server\/cc-dispatcher/,
  /(?:^|\/)control-plane-prep(?:\.ts)?$/,
];

const SPIKE_PREFIX = "test/remote-query-spike/";

export interface BoundaryAuditResult {
  readonly checkedCoreFiles: number;
  readonly checkedExecutorFiles: number;
  readonly checkedProdFiles: number;
  readonly problems: string[];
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
  const baseProdFiles =
    opts?.prodFiles ?? [
      ...PRODUCTION_TREES.flatMap((dir) => codeTree(APP_ROOT, dir)),
      ...PRODUCTION_FILES.filter((f) => read(f) !== undefined),
    ];
  const prodFiles = [...baseProdFiles, ...(opts?.extraProdFiles ?? [])];

  // Anti-vacuity floors (Mutation Row 4).
  if (coreEntries.length < 3) {
    throw new Error(`Guard 1 vacuity failure: checkedCoreFiles=${coreEntries.length} < 3`);
  }
  if (executorEntries.length < 2) {
    throw new Error(`Guard 1 vacuity failure: checkedExecutorFiles=${executorEntries.length} < 2`);
  }
  if (prodFiles.length < 50) {
    throw new Error(`Guard 1 vacuity failure: checkedProdFiles=${prodFiles.length} < 50`);
  }

  const problems: string[] = [];

  // Scan 1: Transport-neutral core (type + runtime closure + closed package allowlist via moduleEdges).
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
    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        problems.push(`scan1-computed-import: ${file}`);
        continue;
      }
      const resolved = resolveModuleFile(file, edge.spec, read);
      if (resolved === null) {
        // External/node package — enforce closed allowlist!
        if (!CORE_ALLOWED_PACKAGES.has(edge.spec)) {
          problems.push(`scan1-forbidden-package: ${file} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan1-unresolved-spec: ${file} -> ${edge.spec}`);
      } else if (!allowedCoreSet.has(resolved)) {
        problems.push(`scan1-forbidden-module: ${file} -> ${resolved}`);
      }
    }
  }

  // Scan 2: Executor query construction & worker have zero Supabase / BYOK / cc-dispatcher / prep edges.
  const execClosure = importClosure(executorEntries, read, { types: false });
  for (const u of execClosure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }
  for (const file of execClosure.files) {
    const src = read(file) ?? "";
    for (const edge of moduleEdges(src, file)) {
      if (!edge.runtime) continue;
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      const resolved = resolveModuleFile(file, edge.spec, read);
      const target = resolved ?? edge.spec;
      if (EXECUTOR_DENIED_PATTERNS.some((re) => re.test(target) || re.test(edge.spec as string))) {
        problems.push(`scan2-forbidden-executor-dep: ${file} -> ${target}`);
      }
    }
  }

  // Scan 3: Zero production files import any file under test/remote-query-spike/.
  for (const file of prodFiles) {
    const src = read(file);
    if (src === undefined) continue;
    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) continue;
      const specToCheck = edge.glob ? globPrefix(edge.spec) : edge.spec;
      const resolvedPath = resolveSpecifier(file, specToCheck);
      if (resolvedPath !== null && (resolvedPath.startsWith(SPIKE_PREFIX) || resolvedPath === "test/remote-query-spike")) {
        problems.push(`scan3-prod-leak: ${file} imports ${edge.spec}`);
      }
    }
  }

  return {
    checkedCoreFiles: coreClosure.files.length,
    checkedExecutorFiles: execClosure.files.length,
    checkedProdFiles: prodFiles.length,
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

  it("Mutation Row 1 (RED): catches transport package (node:tls) leaked into core remote-query.ts", () => {
    const base = diskReader("test/remote-query-spike/remote-query.ts") ?? "";
    const mutated = overlay({
      "test/remote-query-spike/remote-query.ts": `import tls from "node:tls";\nvoid tls;\n${base}`,
    });
    const res = runS4BoundaryAudit(mutated);
    expect(res.problems.some((p) => p.includes("scan1-forbidden-package") && p.includes("node:tls"))).toBe(true);
  });

  it("Mutation Row 2 (RED): catches Supabase service-role import leaked into executor-query.ts", () => {
    const base = diskReader("test/remote-query-spike/executor-query.ts") ?? "";
    const mutated = overlay({
      "test/remote-query-spike/executor-query.ts": `import { createServiceClient } from "@/lib/supabase/service";\nvoid createServiceClient;\n${base}`,
    });
    const res = runS4BoundaryAudit(mutated);
    expect(res.problems.some((p) => p.includes("scan2-forbidden-executor-dep"))).toBe(true);
  });

  it("Mutation Row 3 (RED): catches second production file after compliant files importing test/remote-query-spike/protocol", () => {
    const mutated = overlay({
      "server/z-second-prod-file.ts": `import { PROTOCOL_VERSION } from "../test/remote-query-spike/protocol";\nexport const v = PROTOCOL_VERSION;\n`,
    });
    const res = runS4BoundaryAudit(mutated, {
      extraProdFiles: ["server/z-second-prod-file.ts"],
    });
    expect(res.problems.some((p) => p.includes("scan3-prod-leak") && p.includes("server/z-second-prod-file.ts"))).toBe(
      true,
    );
  });

  it("Mutation Row 4 (RED): dispatch vacuity throws when given an empty file list", () => {
    expect(() => runS4BoundaryAudit(diskReader, { coreEntries: [] })).toThrow(/vacuity failure/);
    expect(() => runS4BoundaryAudit(diskReader, { executorEntries: [] })).toThrow(/vacuity failure/);
    expect(() => runS4BoundaryAudit(diskReader, { prodFiles: [] })).toThrow(/vacuity failure/);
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
