/**
 * Stage 0 Spike S1a (#9843, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard.
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`,
 * `globPrefix`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`, `stripComments`).
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-spike `test/` helpers/suites import `test/gvisor-canary-spike/` (including `@/` alias,
 *     relative `../`, escaped string literals, computed imports, and ancestor `import.meta.glob`).
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     so any newly added spike file is automatically audited. Zero modules inside
 *     `test/gvisor-canary-spike/` import any production server/lib/Supabase/BYOK/cc-dispatcher/
 *     model-relay module or external package; only Node built-ins and sibling spike modules are
 *     allowed (plus `vitest` and `test/approval/source-scan.ts` strictly inside `*.test.ts`).
 *   - Anti-vacuity floors enforced fail-closed inside the audit helpers (`scannedCount < 50`,
 *     `checkedCount < 6`).
 *   - Full 5-row Mutation Matrix from the S1a plan (4 RED + 1 non-canonical must-PASS).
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

const SPIKE_DIR = "test/gvisor-canary-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 6;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:fs",
  "node:http",
  "node:net",
  "node:os",
  "node:path",
  "node:perf_hooks",
  "node:url",
  "node:zlib",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|(?:=|\breturn\b|,|\()\s*require\b(?!\s*\()|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

const IMPORT_META_GLOB_RE =
  /\bimport\b[\s\S]{0,80}\.\s*meta\b[\s\S]{0,80}(?:\.\s*glob(?:Eager)?\b|\[\s*["'`]glob(?:Eager)?["'`])/;

const scan1FileCache = new Map<string, { src: string; problems: string[] }>();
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
  if (effective.includes("gvisor-canary-spike")) return true;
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

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("gvisor-canary-spike");
  const mentionsGlob = IMPORT_META_GLOB_RE.test(decoded);
  if (!mentionsSpike && !mentionsGlob) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const problems: string[] = [];
  const stripped = stripComments(src, file);
  const strippedDecoded = decodeJsEscapes(stripped);

  if (
    (strippedDecoded.includes("gvisor-canary-spike") && EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("gvisor-canary-spike")) {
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
}

function runQuarantineScan(
  reader: SourceReader,
  opts: Pick<BoundaryAuditOptions, "extraProdFiles" | "prodFilesOverride"> = {},
): {
  readonly scannedCount: number;
  readonly problems: readonly string[];
} {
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
      `S1a Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
    );
  }

  return { scannedCount, problems };
}

function runSpikeHygieneScan(
  reader: SourceReader,
  opts: Pick<BoundaryAuditOptions, "extraSpikeFiles" | "spikeFilesOverride"> = {},
): {
  readonly checkedCount: number;
  readonly problems: readonly string[];
} {
  const seedSpikeFiles = opts.spikeFilesOverride
    ? [...opts.spikeFilesOverride]
    : [...getDefaultSpikeFiles(), ...(opts.extraSpikeFiles ?? [])];

  const nonTestSpikeFiles = seedSpikeFiles.filter((f) => !f.endsWith(".test.ts"));
  const closure = importClosure(nonTestSpikeFiles, reader, { types: true });
  const allToAudit = new Set<string>([...seedSpikeFiles, ...closure.files]);
  const problems: string[] = [];

  for (const u of closure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }

  let checkedCount = 0;
  for (const file of allToAudit) {
    const src = reader(file);
    if (src === undefined) continue;
    checkedCount += 1;

    const isTestFile = file.endsWith(".test.ts");
    const isInsideSpike = file.startsWith(SPIKE_PREFIX);

    if (!isInsideSpike) {
      problems.push(`scan2-unexpected-local: ${file}`);
      continue;
    }

    const stripped = stripComments(src, file);
    const strippedDecoded = decodeJsEscapes(stripped);
    if (file !== SELF_GUARD_FILE && EVASIVE_LOADER_RE.test(strippedDecoded)) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }

    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      if (edge.glob) {
        problems.push(`scan2-disallowed-glob: ${file} (${edge.spec})`);
        continue;
      }
      const resolved = resolveModuleFile(file, edge.spec, reader);
      if (resolved === null) {
        const pkgAllowed =
          SPIKE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec) ||
          (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(edge.spec));
        if (!pkgAllowed) {
          problems.push(`scan2-forbidden-package: ${file} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan2-unresolved-spec: ${file} -> ${edge.spec}`);
      } else {
        const localAllowed =
          resolved.startsWith(SPIKE_PREFIX) ||
          (isTestFile && resolved === SOURCE_SCAN_HELPER);
        if (!localAllowed) {
          problems.push(`scan2-forbidden-module: ${file} -> ${resolved}`);
        }
      }
    }
  }

  if (checkedCount < MIN_SPIKE_FILES_FLOOR) {
    throw new Error(
      `S1a Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} spike files (minimum floor: ${MIN_SPIKE_FILES_FLOOR})`,
    );
  }

  return { checkedCount, problems };
}

function runS1aBoundaryAudit(
  reader: SourceReader,
  opts: BoundaryAuditOptions = {},
): {
  readonly scannedProdCount: number;
  readonly checkedSpikeCount: number;
  readonly problems: readonly string[];
} {
  const scan1 = runQuarantineScan(reader, opts);
  const scan2 = runSpikeHygieneScan(reader, opts);
  return {
    scannedProdCount: scan1.scannedCount,
    checkedSpikeCount: scan2.checkedCount,
    problems: [...scan1.problems, ...scan2.problems],
  };
}

describe("S1a Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1 & Scan 2: zero production leakage and zero forbidden imports across all dynamic spike files", () => {
    const result = runS1aBoundaryAudit(memoizedDiskReader);
    expect(result.scannedProdCount).toBeGreaterThanOrEqual(100);
    expect(result.checkedSpikeCount).toBeGreaterThanOrEqual(13);
    expect(result.problems).toEqual([]);
    expect(APP_ROOT.endsWith("web-platform")).toBe(true);
  });

  it("Mutation 1 (RED): relative, unnormalized @/, escaped-literal, and ancestor import.meta.glob prod leaks fail Scan 1", () => {
    const relativeMut = overlayMemoized({
      "server/z-s1a-prod-leak.ts":
        'import { RUNSC_PIN } from "../test/gvisor-canary-spike/runsc-pin";\nexport const p = RUNSC_PIN;\n',
    });
    expect(
      runQuarantineScan(relativeMut, { extraProdFiles: ["server/z-s1a-prod-leak.ts"] }).problems
        .length,
    ).toBeGreaterThan(0);

    const aliasMut = overlayMemoized({
      "server/z-s1a-alias-leak.ts":
        'import { RUNSC_PIN } from "@/server/../test/gvisor-canary-spike/runsc-pin";\nexport const p = RUNSC_PIN;\n',
    });
    expect(
      runQuarantineScan(aliasMut, { extraProdFiles: ["server/z-s1a-alias-leak.ts"] }).problems
        .length,
    ).toBeGreaterThan(0);

    const escapedMut = overlayMemoized({
      "server/z-s1a-escaped-leak.ts":
        'import { RUNSC_PIN } from "../test/gvisor\\-canary-spike/runsc-pin";\nexport const p = RUNSC_PIN;\n',
    });
    expect(
      runQuarantineScan(escapedMut, { extraProdFiles: ["server/z-s1a-escaped-leak.ts"] }).problems
        .length,
    ).toBeGreaterThan(0);

    const ocLeakMut = overlayMemoized({
      "server/z-s0-oc-prod-leak.ts":
        'import { OPENCODE_EXACT_IMAGE_PIN } from "../test/gvisor-canary-spike/opencode-runsc-gate";\nexport const p = OPENCODE_EXACT_IMAGE_PIN;\n',
    });
    expect(
      runQuarantineScan(ocLeakMut, { extraProdFiles: ["server/z-s0-oc-prod-leak.ts"] }).problems
        .length,
    ).toBeGreaterThan(0);

    const globMut = overlayMemoized({
      "server/z-s1a-glob-leak.ts":
        'const m = import.meta.glob("../**/*.ts");\nexport const x = m;\n',
    });
    expect(
      runQuarantineScan(globMut, { extraProdFiles: ["server/z-s1a-glob-leak.ts"] }).problems
        .length,
    ).toBeGreaterThan(0);
  });

  it("Mutation 2 (RED): Supabase service client, @supabase/supabase-js, and evasive loaders in spike fail Scan 2", () => {
    const serviceClientMut = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        'import { createServiceClient } from "@/lib/supabase/service";\nexport const c = createServiceClient;\n',
    });
    expect(
      runSpikeHygieneScan(serviceClientMut).problems.some((p) =>
        p.includes("lib/supabase/service"),
      ),
    ).toBe(true);

    const pkgMut = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        'import { createClient } from "@supabase/supabase-js";\nexport const c = createClient;\n',
    });
    expect(
      runSpikeHygieneScan(pkgMut).problems.some((p) => p.includes("@supabase/supabase-js")),
    ).toBe(true);

    const evasiveDirect = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        'export const mod = process?.getBuiltinModule?.("node:module");\n',
    });
    expect(
      runSpikeHygieneScan(evasiveDirect).problems.some((p) => p.includes("scan2-evasive-loader")),
    ).toBe(true);

    const evasiveEscaped = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        'export const mod = process["getBuiltin\\x4dodule"]("node:module");\n',
    });
    expect(
      runSpikeHygieneScan(evasiveEscaped).problems.some((p) => p.includes("scan2-evasive-loader")),
    ).toBe(true);

    const evasiveRequireAlias = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        "const r = require;\nexport const mod = r;\n",
    });
    expect(
      runSpikeHygieneScan(evasiveRequireAlias).problems.some((p) =>
        p.includes("scan2-evasive-loader"),
      ),
    ).toBe(true);

    const evasiveCreateRequire = overlayMemoized({
      "test/gvisor-canary-spike/run-canary.ts":
        'import { createRequire } from "node:module";\nexport const r = createRequire;\n',
    });
    expect(
      runSpikeHygieneScan(evasiveCreateRequire).problems.some((p) =>
        p.includes("scan2-evasive-loader"),
      ),
    ).toBe(true);
  });

  it("Mutation 3 (RED): BYOK resolver import inside workloads.ts fails Scan 2", () => {
    const ocRouteMut = overlayMemoized({
      "test/gvisor-canary-spike/opencode-runsc-gate.ts":
        'import { OPENCODE_BINARY_SHA256 } from "@/server/opencode-route-config";\nexport const s = OPENCODE_BINARY_SHA256;\n',
    });
    expect(
      runSpikeHygieneScan(ocRouteMut).problems.some((p) =>
        p.includes("server/opencode-route-config"),
      ),
    ).toBe(true);

    const ocEvasiveMut = overlayMemoized({
      "test/gvisor-canary-spike/mock-openai-sse.ts":
        'export const mod = process?.getBuiltinModule?.("node:module");\n',
    });
    expect(
      runSpikeHygieneScan(ocEvasiveMut).problems.some((p) => p.includes("scan2-evasive-loader")),
    ).toBe(true);

    const byokMut = overlayMemoized({
      "test/gvisor-canary-spike/workloads.ts":
        'import { resolveKeyOwnerThenLease } from "@/server/byok-resolver";\nexport const fn = resolveKeyOwnerThenLease;\n',
    });
    const res = runSpikeHygieneScan(byokMut);
    expect(res.problems.some((p) => p.includes("server/byok-resolver"))).toBe(true);
  });

  it("Mutation 4 (RED): vacuity guard throws on empty/unreadable prodFiles or empty spikeFiles", () => {
    expect(() =>
      runS1aBoundaryAudit(memoizedDiskReader, { prodFilesOverride: [] }),
    ).toThrow(/vacuity failure/);

    expect(() =>
      runS1aBoundaryAudit(memoizedDiskReader, {
        prodFilesOverride: ["server/does-not-exist-s1a-1.ts", "server/does-not-exist-s1a-2.ts"],
      }),
    ).toThrow(/vacuity failure/);

    expect(() =>
      runS1aBoundaryAudit(memoizedDiskReader, { spikeFilesOverride: [] }),
    ).toThrow(/vacuity failure/);
  });

  it("Mutation 5 (PASS): compliant extra spike helper and comment-only prod mention both pass cleanly", () => {
    const compliant = overlayMemoized({
      "test/gvisor-canary-spike/extra-stats.ts":
        'import crypto from "node:crypto";\nimport fs from "node:fs";\nexport const ok = Boolean(crypto && fs);\n',
      "server/z-s1a-mut-5.ts":
        "// Stage 0 gvisor-canary-spike is strictly quarantined; zero runtime imports.\nexport const ok = true;\n",
    });
    const res = runS1aBoundaryAudit(compliant, {
      extraProdFiles: ["server/z-s1a-mut-5.ts"],
      extraSpikeFiles: ["test/gvisor-canary-spike/extra-stats.ts"],
    });
    expect(res.problems).toEqual([]);
  });
});
