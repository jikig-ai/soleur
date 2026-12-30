/**
 * Stage 0 Spike S9 (#9864, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard.
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` wrapped in a local `memoizedDiskReader`.
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-S9 `test/` suites import `test/s9-warm-pool-luks-spike/`.
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     and walks its transitive `importClosure(..., { types: true })`. Zero S9 modules import
 *     `server/`, `lib/`, sibling spike directories, or non-allowlisted external packages; zero
 *     runtime S9 files import `*.test.ts` (`scan2-runtime-imports-test`); `test/approval/source-scan.ts`
 *     is permitted strictly in `boundary-guard.test.ts`.
 *   - Anti-vacuity floors (`MIN_PROD_FILES_FLOOR = 50`, `MIN_SPIKE_FILES_FLOOR = 8`).
 *   - Full 5-row Mutation Matrix (4 RED + 1 non-canonical must-PASS).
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

const SPIKE_DIR = "test/s9-warm-pool-luks-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 8;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:fs",
  "node:fs/promises",
  "node:http",
  "node:net",
  "node:os",
  "node:path",
  "node:perf_hooks",
  "node:url",
  "node:util",
  "node:zlib",
  "zod/v4",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|(?:=|\breturn\b|,|\()\s*require\b(?!\s*\()|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob|\bnew\s+Function\b|\beval\s*\(/;

const IMPORT_META_GLOB_RE =
  /\bimport\b[\s\S]{0,80}\.\s*meta\b[\s\S]{0,80}(?:\.\s*glob(?:Eager)?\b|\[\s*["'`]glob(?:Eager)?["'`])/;

const scan1FileCache = new Map<string, { src: string; problems: string[] }>();
const scan2FileCache = new Map<
  string,
  {
    readonly src: string;
    readonly hasEvasive: boolean;
    readonly edges: ReturnType<typeof moduleEdges>;
  }
>();
const diskContentCache = new Map<string, string | undefined>();
const memoizedDiskReader: SourceReader = (file) => {
  if (diskContentCache.has(file)) return diskContentCache.get(file);
  const content = diskReader(file);
  diskContentCache.set(file, content);
  return content;
};

let cachedDiskProdFiles: readonly string[] | null = null;
let cachedDiskSpikeFiles: readonly string[] | null = null;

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

function getDefaultSpikeFiles(): readonly string[] {
  if (cachedDiskSpikeFiles === null) {
    cachedDiskSpikeFiles = codeTree(APP_ROOT, SPIKE_DIR);
  }
  return cachedDiskSpikeFiles;
}

function decodeJsEscapes(src: string): string {
  if (!src.includes("\\")) return src;
  return src
    .replace(/\\\r?\n/g, "")
    .replace(
      /\\u\{([0-9a-fA-F]{1,6})\}|\\u([0-9a-fA-F]{4})|\\x([0-9a-fA-F]{2})/g,
      (_m, uBrace: string | undefined, u4: string | undefined, x2: string | undefined) => {
        const hex = uBrace ?? u4 ?? x2 ?? "0";
        const cp = Number.parseInt(hex, 16);
        return Number.isFinite(cp) && cp <= 0x10ffff ? String.fromCodePoint(cp) : "";
      },
    )
    .replace(/\\([^ux0-7])/g, "$1");
}

function normalizeAliasOrRelative(from: string, spec: string): string | null {
  if (spec.startsWith("@/")) {
    return path.posix.normalize(spec.slice(2));
  }
  if (spec.startsWith("/")) {
    return path.posix.normalize(spec.slice(1));
  }
  if (spec.startsWith("./") || spec.startsWith("../")) {
    return path.posix.normalize(path.posix.join(path.posix.dirname(from), spec));
  }
  return resolveSpecifier(from, spec);
}

function pointsIntoSpike(from: string, spec: string, isGlob: boolean): boolean {
  const effective = isGlob ? globPrefix(spec) : spec;
  if (effective.includes("s9-warm-pool-luks-spike")) return true;
  const normalized = normalizeAliasOrRelative(from, effective);
  if (normalized === null) return false;
  if (
    normalized === SPIKE_DIR ||
    normalized.startsWith(SPIKE_PREFIX) ||
    normalized.includes(`/${SPIKE_DIR}`)
  ) {
    return true;
  }
  if (isGlob) {
    if (
      normalized === "." ||
      normalized === "./" ||
      normalized === "" ||
      normalized === ".." ||
      normalized.startsWith("../")
    ) {
      return true;
    }
    const cleanDir = normalized.endsWith("/") ? normalized : `${normalized}/`;
    if (SPIKE_PREFIX.startsWith(cleanDir)) {
      return true;
    }
  }
  return false;
}

function auditFileForSpikeLeak(file: string, src: string): string[] {
  const cached = scan1FileCache.get(file);
  if (cached !== undefined && cached.src === src) return cached.problems;

  if (!src.includes("\\") && !src.includes("s9-warm-pool-luks-spike") && !src.includes("meta")) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s9-warm-pool-luks-spike");
  const mentionsGlob = decoded.includes("meta") && IMPORT_META_GLOB_RE.test(decoded);
  if (!mentionsSpike && !mentionsGlob) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const problems: string[] = [];
  const stripped = stripComments(src, file);
  const strippedDecoded = decodeJsEscapes(stripped);

  if (
    (strippedDecoded.includes("s9-warm-pool-luks-spike") &&
      EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s9-warm-pool-luks-spike")) {
        problems.push(`scan1-computed-prod-leak: ${file}`);
      }
      continue;
    }
    if (pointsIntoSpike(file, decodeJsEscapes(edge.spec), Boolean(edge.glob))) {
      problems.push(`scan1-prod-leak: ${file} imports ${edge.spec}`);
    }
  }

  scan1FileCache.set(file, { src, problems });
  return problems;
}

function getScan2Parsed(file: string, src: string): {
  readonly hasEvasive: boolean;
  readonly edges: ReturnType<typeof moduleEdges>;
} {
  const cached = scan2FileCache.get(file);
  if (cached !== undefined && cached.src === src) {
    return cached;
  }
  const stripped = stripComments(src, file);
  const strippedDecoded = decodeJsEscapes(stripped);
  const hasEvasive = EVASIVE_LOADER_RE.test(strippedDecoded);
  const edges = moduleEdges(src, file);
  const entry = { src, hasEvasive, edges };
  scan2FileCache.set(file, entry);
  return entry;
}

function overlayMemoized(files: Record<string, string>): SourceReader {
  const inner = overlay(files);
  return (file) =>
    Object.prototype.hasOwnProperty.call(files, file) ? inner(file) : memoizedDiskReader(file);
}

interface BoundaryAuditOptions {
  readonly extraProdFiles?: readonly string[];
  readonly prodFilesOverride?: readonly string[];
  readonly extraSpikeFiles?: readonly string[];
  readonly spikeFilesOverride?: readonly string[];
  readonly minSpikeFloorOverride?: number;
}

function runQuarantineScan(
  reader: SourceReader,
  opts: Pick<BoundaryAuditOptions, "extraProdFiles" | "prodFilesOverride"> = {},
): { readonly scannedCount: number; readonly problems: readonly string[] } {
  const files = opts.prodFilesOverride
    ? [...opts.prodFilesOverride]
    : [...getDefaultProdFiles(reader), ...(opts.extraProdFiles ?? [])];
  const problems: string[] = [];
  let scannedCount = 0;

  for (const file of files) {
    const src = reader(file);
    if (src === undefined) continue;
    scannedCount += 1;
    for (const p of auditFileForSpikeLeak(file, src)) {
      problems.push(p);
    }
  }

  if (scannedCount < MIN_PROD_FILES_FLOOR) {
    throw new Error(
      `S9 Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
    );
  }

  return { scannedCount, problems };
}

function runSpikeHygieneScan(
  reader: SourceReader,
  opts: Pick<
    BoundaryAuditOptions,
    "extraSpikeFiles" | "spikeFilesOverride" | "minSpikeFloorOverride"
  > = {},
): { readonly checkedCount: number; readonly problems: readonly string[] } {
  const seedSpikeFiles = opts.spikeFilesOverride
    ? [...opts.spikeFilesOverride]
    : [...getDefaultSpikeFiles(), ...(opts.extraSpikeFiles ?? [])];
  const problems: string[] = [];
  let checkedCount = 0;

  const nonTestRoots = seedSpikeFiles.filter((f) => !f.endsWith(".test.ts"));
  const allToAudit = new Set<string>(seedSpikeFiles);
  const closure = importClosure(nonTestRoots, reader, { types: true });
  for (const u of closure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }
  for (const f of closure.files) allToAudit.add(f);

  for (const file of allToAudit) {
    const src = reader(file);
    if (src === undefined) continue;
    checkedCount += 1;
    const isTestFile = file.endsWith(".test.ts");
    const isSelfGuard = file === SELF_GUARD_FILE;

    if (!file.startsWith(SPIKE_PREFIX)) {
      problems.push(`scan2-escaped-closure: ${file}`);
      continue;
    }

    const parsed = getScan2Parsed(file, src);
    if (!isSelfGuard && parsed.hasEvasive) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }

    for (const edge of parsed.edges) {
      if (edge.spec === null) {
        if (!isSelfGuard) {
          problems.push(`scan2-computed-import: ${file}`);
        }
        continue;
      }
      if (edge.glob) {
        problems.push(`scan2-disallowed-glob: ${file} (${edge.spec})`);
        continue;
      }
      const spec = decodeJsEscapes(edge.spec);
      if (SPIKE_ALLOWED_RUNTIME_PACKAGES.has(spec)) continue;
      if (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(spec)) continue;

      const resolved = resolveModuleFile(file, spec, reader);
      if (resolved === null) {
        problems.push(`scan2-forbidden-package: ${file} imports ${spec}`);
        continue;
      }
      if (resolved === undefined) {
        problems.push(`scan2-unresolved-spec: ${file} imports ${spec}`);
        continue;
      }
      if (resolved.startsWith(SPIKE_PREFIX)) {
        if (!isTestFile && resolved.endsWith(".test.ts")) {
          problems.push(`scan2-runtime-imports-test: ${file} imports ${resolved}`);
        }
        continue;
      }
      if (isSelfGuard && resolved === SOURCE_SCAN_HELPER) continue;
      problems.push(`scan2-forbidden-import: ${file} imports ${spec} -> ${resolved}`);
    }
  }

  const floor = opts.minSpikeFloorOverride ?? MIN_SPIKE_FILES_FLOOR;
  if (checkedCount < floor) {
    throw new Error(
      `S9 Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} files (minimum floor: ${floor})`,
    );
  }

  return { checkedCount, problems };
}

describe("S9 Guard 1: Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1 (on disk): zero production or non-S9 test files import s9-warm-pool-luks-spike above floor >= 50", () => {
    const res = runQuarantineScan(memoizedDiskReader);
    expect(res.scannedCount).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(res.problems).toEqual([]);
  });

  it("Scan 2 (on disk): all S9 spike files pass dependency hygiene above floor >= 8", () => {
    const res = runSpikeHygieneScan(memoizedDiskReader);
    expect(res.checkedCount).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(res.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): rejects static, @/-alias, dynamic import(), escaped-literal, and import.meta.glob prod/test leaks into S9", () => {
    const prodLeak = "server/synthetic-s9-leak.ts";
    const proxyLeak = "proxy.ts";
    const cases: Array<Record<string, string>> = [
      { [prodLeak]: `import { AttachCoordinator } from "../test/s9-warm-pool-luks-spike/warm-pool-t10-gate";\nexport const x = AttachCoordinator;` },
      { [prodLeak]: `import { AttachCoordinator } from "@/test/s9-warm-pool-luks-spike/warm-pool-t10-gate";\nexport const x = AttachCoordinator;` },
      { [prodLeak]: `export async function f() { return import("../test/s9-warm-pool-luks-spike/runsc-pin"); }` },
      { [prodLeak]: `export async function f() { return import("../test/s9\\x2dwarm-pool-luks-spike/runsc-pin"); }` },
      { [proxyLeak]: `export const g = import.meta.glob("./test/s9-warm-pool-luks-spike/*.ts");` },
    ];
    for (const files of cases) {
      const reader = overlayMemoized(files);
      const extraProdFiles = Object.keys(files).filter((k) => k !== proxyLeak);
      const res = runQuarantineScan(reader, { extraProdFiles });
      expect(res.problems.length).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 2 (RED): rejects S9 importing @/server/*, sibling spike, runtime importing *.test.ts, non-guard importing source-scan.ts, or evasive loader", () => {
    const badRuntime = `${SPIKE_PREFIX}bad-runtime.ts`;
    const badTest = `${SPIKE_PREFIX}bad-other.test.ts`;
    const cases: Array<{ files: Record<string, string>; extra: string[] }> = [
      {
        files: { [badRuntime]: `import { x } from "@/server/byok-resolver";\nexport const y = x;` },
        extra: [badRuntime],
      },
      {
        files: { [badRuntime]: `import { x } from "../other-spike/runsc-pin";\nexport const y = x;` },
        extra: [badRuntime],
      },
      {
        files: { [badRuntime]: `import "./warm-pool-t10-gate.test";\nexport const y = 1;` },
        extra: [badRuntime],
      },
      {
        files: { [badTest]: `import { diskReader } from "../approval/source-scan";\nexport const y = diskReader;` },
        extra: [badTest],
      },
      {
        files: { [badRuntime]: `export const m = process.getBuiltinModule("node:module");` },
        extra: [badRuntime],
      },
    ];
    for (const c of cases) {
      const reader = overlayMemoized(c.files);
      const res = runSpikeHygieneScan(reader, { extraSpikeFiles: c.extra });
      expect(res.problems.length).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 3 (RED): anti-vacuity floors reject empty prodFilesOverride or spikeFilesOverride", () => {
    expect(() => runQuarantineScan(memoizedDiskReader, { prodFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
    expect(() => runSpikeHygieneScan(memoizedDiskReader, { spikeFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
  });

  it("Mutation Row 4 (RED): rejects minSpikeFloorOverride above disk count and unresolved specifiers / forbidden packages", () => {
    expect(() =>
      runSpikeHygieneScan(memoizedDiskReader, { minSpikeFloorOverride: 999 }),
    ).toThrow(/vacuity failure/);

    const badPkg = `${SPIKE_PREFIX}bad-pkg.ts`;
    const res = runSpikeHygieneScan(
      overlayMemoized({ [badPkg]: `import chalk from "chalk";\nexport const c = chalk;` }),
      { extraSpikeFiles: [badPkg] },
    );
    expect(res.problems.some((p) => p.startsWith("scan2-forbidden-package:"))).toBe(true);
  });

  it("Mutation Row 5 (non-canonical must-PASS): compliant extra S9 helper with node:zlib + zod/v4 and comment-only server mention pass cleanly", () => {
    const goodHelper = `${SPIKE_PREFIX}good-extra-helper.ts`;
    const commentServer = "server/comment-only-s9.ts";
    const reader = overlayMemoized({
      [goodHelper]: `import { createHash } from "node:crypto";\nimport { gzipSync } from "node:zlib";\nimport { z } from "zod/v4";\nexport const ok = [createHash, gzipSync, z];`,
      [commentServer]: `// Notes on Stage-0 s9-warm-pool-luks-spike (comment only, no import)\nexport const clean = true;`,
    });

    const qRes = runQuarantineScan(reader, { extraProdFiles: [commentServer] });
    expect(qRes.problems).toEqual([]);

    const hRes = runSpikeHygieneScan(reader, { extraSpikeFiles: [goodHelper] });
    expect(hRes.problems).toEqual([]);
  });
});
