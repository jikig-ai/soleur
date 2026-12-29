/**
 * Stage 0 Spike S1b (#9863, Epic #9842, ADR-355) — Guard 1: Quarantine, S1a-Decoupling,
 * & Zero-Production-Leakage Boundary Guard (5-row Mutation Matrix, always-on offline).
 *
 * Strictly quarantined under `apps/web-platform/test/kata-canary-spike/`.
 * Zero production imports, zero sibling-spike imports, zero real credentials.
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

const SPIKE_DIR = "test/kata-canary-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";
const SIBLING_S1A_DIR = `test/${"gvisor"}-canary-spike`;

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
  if (effective.includes("kata-canary-spike")) return true;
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
  const mentionsSpike = decoded.includes("kata-canary-spike");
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
    (strippedDecoded.includes("kata-canary-spike") && EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("kata-canary-spike")) {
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
      `S1b Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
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

    const normFile = path.posix.normalize(file);
    const isTestFile = normFile.endsWith(".test.ts");
    const isInsideSpike =
      normFile !== ".." && !normFile.startsWith("../") && normFile.startsWith(SPIKE_PREFIX);

    if (!isInsideSpike) {
      problems.push(`scan2-unexpected-local: ${normFile}`);
      continue;
    }

    const stripped = stripComments(src, normFile);
    const strippedDecoded = decodeJsEscapes(stripped);
    if (normFile !== SELF_GUARD_FILE && EVASIVE_LOADER_RE.test(strippedDecoded)) {
      problems.push(`scan2-evasive-loader: ${normFile}`);
    }

    for (const edge of moduleEdges(src, normFile)) {
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${normFile}`);
        continue;
      }
      if (edge.glob) {
        problems.push(`scan2-disallowed-glob: ${normFile} (${edge.spec})`);
        continue;
      }
      const resolved = resolveModuleFile(normFile, edge.spec, reader);
      if (resolved === null) {
        const pkgAllowed =
          SPIKE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec) ||
          (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(edge.spec));
        if (!pkgAllowed) {
          problems.push(`scan2-forbidden-package: ${normFile} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan2-unresolved-spec: ${normFile} -> ${edge.spec}`);
      } else {
        const normResolved = path.posix.normalize(resolved);
        if (normResolved === ".." || normResolved.startsWith("../")) {
          problems.push(`scan2-forbidden-module: ${normFile} -> ${normResolved}`);
        } else if (normResolved.startsWith(`${SIBLING_S1A_DIR}/`)) {
          problems.push(`scan2-forbidden-sibling-s1a: ${normFile} -> ${normResolved}`);
        } else {
          const localAllowed =
            normResolved.startsWith(SPIKE_PREFIX) ||
            (isTestFile && normResolved === SOURCE_SCAN_HELPER);
          if (!localAllowed) {
            problems.push(`scan2-forbidden-module: ${normFile} -> ${normResolved}`);
          }
        }
      }
    }
  }

  if (checkedCount < MIN_SPIKE_FILES_FLOOR) {
    throw new Error(
      `S1b Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} spike files (minimum floor: ${MIN_SPIKE_FILES_FLOOR})`,
    );
  }

  return { checkedCount, problems };
}

function runS1bBoundaryAudit(reader: SourceReader, opts: BoundaryAuditOptions = {}) {
  const scan1 = runQuarantineScan(reader, opts);
  const scan2 = runSpikeHygieneScan(reader, opts);
  return {
    scannedProdFiles: scan1.scannedCount,
    checkedSpikeFiles: scan2.checkedCount,
    problems: [...scan1.problems, ...scan2.problems],
  };
}

describe("S1b Guard 1 — Quarantine, S1a-Decoupling, & Zero-Production-Leakage Boundary Guard", () => {
  it("shipped tree passes Scan 1 (quarantine) and Scan 2 (spike hygiene) above anti-vacuity floors", () => {
    const res = runS1bBoundaryAudit(memoizedDiskReader);
    expect(res.scannedProdFiles).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(res.checkedSpikeFiles).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(res.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): catches production import of kata-canary-spike via relative, @/ unnormalized, and ancestor glob", () => {
    const fakeRel = "server/z-s1b-prod-leak-rel.ts";
    const fakeAlias = "server/z-s1b-prod-leak-alias.ts";
    const fakeGlob = "server/z-s1b-prod-leak-glob.ts";

    const r1 = runQuarantineScan(
      overlayMemoized({
        [fakeRel]: 'import { KATA_PIN } from "../test/kata-canary-spike/kata-pin";\nexport const x = KATA_PIN;\n',
      }),
      { extraProdFiles: [fakeRel] },
    );
    expect(r1.problems.some((p) => p.includes("scan1-prod-leak"))).toBe(true);

    const r2 = runQuarantineScan(
      overlayMemoized({
        [fakeAlias]: 'import { KATA_PIN } from "@/server/../test/kata-canary-spike/kata-pin";\nexport const x = KATA_PIN;\n',
      }),
      { extraProdFiles: [fakeAlias] },
    );
    expect(r2.problems.some((p) => p.includes("scan1-prod-leak"))).toBe(true);

    const r3 = runQuarantineScan(
      overlayMemoized({
        [fakeGlob]: 'const mods = import.meta.glob("../**/*.ts");\nexport const m = mods;\n',
      }),
      { extraProdFiles: [fakeGlob] },
    );
    expect(r3.problems.some((p) => p.includes("scan1-prod-leak"))).toBe(true);
  });

  it("Mutation Row 2 (RED): catches production Supabase/BYOK imports and evasive loaders planted in spike", () => {
    const target = `${SPIKE_PREFIX}run-canary.ts`;

    const r1 = runSpikeHygieneScan(
      overlayMemoized({
        [target]: 'import { createServiceClient } from "@/lib/supabase/service";\nexport const c = createServiceClient;\n',
      }),
    );
    expect(r1.problems.some((p) => p.includes("scan2-forbidden-module"))).toBe(true);

    const r2 = runSpikeHygieneScan(
      overlayMemoized({
        [target]: 'import { createClient } from "@supabase/supabase-js";\nexport const c = createClient;\n',
      }),
    );
    expect(r2.problems.some((p) => p.includes("scan2-forbidden-package"))).toBe(true);

    const r3 = runSpikeHygieneScan(
      overlayMemoized({
        [target]: 'const m = process?.getBuiltinModule?.("node:module");\nexport const x = m;\n',
      }),
    );
    expect(r3.problems.some((p) => p.includes("scan2-evasive-loader"))).toBe(true);
  });

  it("Mutation Row 3 (RED): catches cross-spike import from sibling S1a directory (both relative and unnormalized @/)", () => {
    const target = `${SPIKE_PREFIX}workloads.ts`;
    const siblingName = `${"gvisor"}-canary-spike`;
    const rRel = runSpikeHygieneScan(
      overlayMemoized({
        [target]: `import { computeLatencySummary } from "../${siblingName}/workloads";\nexport const f = computeLatencySummary;\n`,
      }),
    );
    expect(rRel.problems.some((p) => p.includes("scan2-forbidden-sibling-s1a"))).toBe(true);

    const rAlias = runSpikeHygieneScan(
      overlayMemoized({
        [target]: `import { computeLatencySummary } from "@/test/kata-canary-spike/../${siblingName}/workloads";\nexport const f = computeLatencySummary;\n`,
      }),
    );
    expect(rAlias.problems.some((p) => p.includes("scan2-forbidden-sibling-s1a"))).toBe(true);
  });

  it("Mutation Row 4 (RED): vacuity failure throws when prod or spike file lists are empty", () => {
    expect(() => runQuarantineScan(memoizedDiskReader, { prodFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
    expect(() => runSpikeHygieneScan(memoizedDiskReader, { spikeFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
  });

  it("Mutation Row 5 (non-canonical must-PASS): compliant spike helper importing only node:crypto + node:fs stays GREEN", () => {
    const extraHelper = `${SPIKE_PREFIX}extra-stats.ts`;
    const res = runS1bBoundaryAudit(
      overlayMemoized({
        [extraHelper]:
          'import { createHash } from "node:crypto";\nimport fs from "node:fs";\nexport const hashFile = (p: string) => createHash("sha256").update(fs.readFileSync(p)).digest("hex");\n',
      }),
      { extraSpikeFiles: [extraHelper] },
    );
    expect(res.problems).toEqual([]);
  });
});
