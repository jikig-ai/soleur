/**
 * Stage-0 Bundled S2 Phase B + S0 cpx32 Conformance (#9844, #9859, ADR-355) —
 * Guard 1: Quarantine & Zero-Production-Leakage Boundary Guard.
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in PRODUCTION_TREES, PRODUCTION_FILES, proxy.ts, or
 *     non-S0 test/ suites import test/s0-cpx32-conformance-spike/.
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates codeTree(APP_ROOT, SPIKE_DIR)
 *     and walks its transitive importClosure. Zero S0 conformance modules import server/, lib/,
 *     sibling spike directories (incl. test/s2-runsc-supervisor-spike/), or non-allowlisted
 *     packages; only allowlisted node: built-ins, zod/v4, and sibling files inside SPIKE_DIR
 *     are permitted (plus vitest and test/approval/source-scan.ts strictly in *.test.ts).
 *   - Anti-vacuity floors (MIN_PROD_FILES_FLOOR = 50, MIN_SPIKE_FILES_FLOOR = 5).
 *   - 5-row Mutation Matrix (4 RED + 1 non-canonical must-PASS).
 */
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  APP_ROOT,
  codeTree,
  diskReader,
  importClosure,
  moduleEdges,
  overlay,
  PRODUCTION_FILES,
  PRODUCTION_TREES,
  resolveModuleFile,
  stripComments,
  type SourceReader,
} from "../approval/source-scan";

const SPIKE_DIR = "test/s0-cpx32-conformance-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 5;

const ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:fs",
  "node:http",
  "node:net",
  "node:os",
  "node:path",
  "node:url",
  "zod/v4",
]);

const ALLOWED_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const diskContentCache = new Map<string, string | undefined>();
const memoizedDiskReader: SourceReader = (file) => {
  if (diskContentCache.has(file)) return diskContentCache.get(file);
  const content = diskReader(file);
  diskContentCache.set(file, content);
  return content;
};

function overlayMemoized(files: Record<string, string>): SourceReader {
  const inner = overlay(files);
  return (file) =>
    Object.prototype.hasOwnProperty.call(files, file) ? inner(file) : memoizedDiskReader(file);
}

let cachedProdFiles: readonly string[] | null = null;
let cachedSpikeFiles: readonly string[] | null = null;

function getProdAndOtherTestFiles(read: SourceReader): readonly string[] {
  if (cachedProdFiles === null) {
    const otherTests = codeTree(APP_ROOT, "test").filter(
      (f) => !f.startsWith(SPIKE_PREFIX) && f !== SPIKE_DIR,
    );
    cachedProdFiles = [
      ...PRODUCTION_TREES.flatMap((dir) => codeTree(APP_ROOT, dir)),
      ...otherTests,
    ];
  }
  const rootProd = [...PRODUCTION_FILES, "proxy.ts"].filter((f) => read(f) !== undefined);
  return [...cachedProdFiles, ...rootProd];
}

function getSpikeFiles(): readonly string[] {
  if (cachedSpikeFiles === null) {
    cachedSpikeFiles = codeTree(APP_ROOT, SPIKE_DIR);
  }
  return cachedSpikeFiles;
}

function scanProductionForSpikeImports(
  read: SourceReader,
  files: readonly string[],
): string[] {
  const violations: string[] = [];
  for (const file of files) {
    const raw = read(file);
    if (!raw || !raw.includes("s0-cpx32-conformance-spike")) continue;
    const stripped = stripComments(raw, file);
    if (!stripped.includes("s0-cpx32-conformance-spike")) continue;
    for (const edge of moduleEdges(raw, file)) {
      if (!edge.spec) continue;
      const resolved = resolveModuleFile(file, edge.spec, read);
      if (
        (resolved && (resolved === SPIKE_DIR || resolved.startsWith(SPIKE_PREFIX))) ||
        edge.spec.includes("s0-cpx32-conformance-spike")
      ) {
        violations.push(`${file} imports ${edge.spec}`);
      }
    }
  }
  return violations;
}

function scanSpikeDependencyHygiene(
  read: SourceReader,
  spikeFiles: readonly string[],
): string[] {
  const violations: string[] = [];
  const nonTestRoots = spikeFiles.filter((f) => !f.endsWith(".test.ts"));
  const toAudit = new Set<string>(spikeFiles);

  if (nonTestRoots.length > 0) {
    const closure = importClosure(nonTestRoots, read, { types: true });
    for (const f of closure.files) {
      toAudit.add(f);
    }
  }

  for (const file of toAudit) {
    const isTestFile = file.endsWith(".test.ts");
    const raw = read(file);
    if (!raw) continue;
    for (const edge of moduleEdges(raw, file)) {
      const spec = edge.spec;
      if (!spec) continue;
      if (ALLOWED_RUNTIME_PACKAGES.has(spec)) continue;
      if (isTestFile && ALLOWED_TEST_ONLY_PACKAGES.has(spec)) continue;
      if (spec === "./uds-bridge.cjs" && file.startsWith(SPIKE_PREFIX)) continue;
      const resolved = resolveModuleFile(file, spec, read);
      if (!resolved) {
        violations.push(`${file}: disallowed external/unresolvable import "${spec}"`);
        continue;
      }
      if (resolved.startsWith(SPIKE_PREFIX)) continue;
      if (file === SELF_GUARD_FILE && resolved === SOURCE_SCAN_HELPER) continue;
      violations.push(`${file}: forbidden out-of-spike import "${spec}" -> ${resolved}`);
    }
  }
  return violations;
}

describe("Stage-0 S2/S0 cpx32 conformance boundary guard (quarantine)", () => {
  it("clears anti-vacuity floors and reports zero production or cross-spike leakage", () => {
    const prodFiles = getProdAndOtherTestFiles(memoizedDiskReader);
    const spikeFiles = getSpikeFiles();
    expect(prodFiles.length).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(spikeFiles.length).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);

    expect(scanProductionForSpikeImports(memoizedDiskReader, prodFiles)).toEqual([]);
    expect(scanSpikeDependencyHygiene(memoizedDiskReader, spikeFiles)).toEqual([]);
  });

  it("catches synthetic quarantine & hygiene mutations (4 RED + 1 must-PASS)", () => {
    const prodFiles = getProdAndOtherTestFiles(memoizedDiskReader);
    const spikeFiles = getSpikeFiles();
    const targetProd = prodFiles.find((f) => f.startsWith("server/")) ?? "server/index.ts";
    const targetSpike = `${SPIKE_PREFIX}conformance-evaluator.ts`;

    // M1 (RED): prod file imports spike evaluator via alias path
    const m1Reader = overlayMemoized({
      [targetProd]: `import { evaluateBundledConformanceReport } from "@/test/s0-cpx32-conformance-spike/conformance-evaluator";\nexport const x = evaluateBundledConformanceReport;\n`,
    });
    expect(scanProductionForSpikeImports(m1Reader, [targetProd]).length).toBeGreaterThan(0);

    // M2 (RED): spike non-test file imports production server module
    const m2Reader = overlayMemoized({
      [targetSpike]: `import * as s from "@/server/env";\nexport const x = s;\n`,
    });
    expect(scanSpikeDependencyHygiene(m2Reader, [targetSpike]).length).toBeGreaterThan(0);

    // M3 (RED): spike file imports sibling spike directory
    const up = ["..", ".."].join(path.posix.sep);
    const m3Reader = overlayMemoized({
      [targetSpike]: `import * as sib from "${up}/test/s6-redteam-isolation-spike/runsc-pin";\nexport const x = sib;\n`,
    });
    expect(scanSpikeDependencyHygiene(m3Reader, [targetSpike]).length).toBeGreaterThan(0);

    // M4 (RED): spike file imports non-allowlisted external npm package
    const m4Reader = overlayMemoized({
      [targetSpike]: `import axios from "axios";\nexport const x = axios;\n`,
    });
    expect(scanSpikeDependencyHygiene(m4Reader, [targetSpike]).length).toBeGreaterThan(0);

    // M5 (must-PASS): comment mentioning spike dir in prod file is NOT a false positive
    const m5Reader = overlayMemoized({
      [targetProd]: `// reference note about s0-cpx32-conformance-spike\nexport const ok = true;\n`,
    });
    expect(scanProductionForSpikeImports(m5Reader, [targetProd])).toEqual([]);
    expect(spikeFiles.length).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
  });
});
