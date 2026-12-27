/**
 * Stage 0 Spike S5 (#9847, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard.
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` (`importClosure`, `moduleEdges`,
 * `globPrefix`, `codeTree`, `PRODUCTION_TREES`, `PRODUCTION_FILES`, `overlay`, `stripComments`).
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-S5 `test/` suites import `test/s5-netns-egress-spike/` (including `@/` alias, relative,
 *     escaped literals, computed imports, and ancestor `import.meta.glob`).
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     and walks its transitive `importClosure`. Zero S5 modules import `server/`, `lib/`,
 *     sibling spike directories, or external packages; only allowlisted `node:` built-ins and
 *     sibling S5 files are permitted (plus `vitest` and `test/approval/source-scan.ts` strictly
 *     inside `*.test.ts`).
 *   - Anti-vacuity floors (`MIN_PROD_FILES_FLOOR = 50`, `MIN_SPIKE_FILES_FLOOR = 8`) enforced
 *     fail-closed inside the audit helpers.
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

const SPIKE_DIR = "test/s5-netns-egress-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 8;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:dns",
  "node:fs",
  "node:http",
  "node:net",
  "node:os",
  "node:path",
  "node:perf_hooks",
  "node:tls",
  "node:url",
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
  if (effective.includes("s5-netns-egress-spike")) return true;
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
  const mentionsSpike = decoded.includes("s5-netns-egress-spike");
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
    (strippedDecoded.includes("s5-netns-egress-spike") && EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s5-netns-egress-spike")) {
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
      `S5 Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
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
  const closure = importClosure(nonTestRoots, reader, { types: true });
  const allToAudit = new Set<string>([...seedSpikeFiles, ...closure.files]);

  for (const file of allToAudit) {
    const src = reader(file);
    if (src === undefined) continue;
    checkedCount += 1;
    const isTestFile = file.endsWith(".test.ts");
    const isSelfGuard = file === SELF_GUARD_FILE;

    if (!file.startsWith(SPIKE_PREFIX) && !(isTestFile && file === SOURCE_SCAN_HELPER)) {
      problems.push(`scan2-escaped-closure: ${file}`);
      continue;
    }

    const stripped = stripComments(src, file);
    if (!isSelfGuard && EVASIVE_LOADER_RE.test(stripped)) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }

    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        if (!isSelfGuard) {
          problems.push(`scan2-computed-import: ${file}`);
        }
        continue;
      }
      const spec = decodeJsEscapes(edge.spec);
      if (SPIKE_ALLOWED_RUNTIME_PACKAGES.has(spec)) continue;
      if (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(spec)) continue;

      const resolved = resolveModuleFile(file, spec, reader);
      if (resolved) {
        if (resolved.startsWith(SPIKE_PREFIX)) continue;
        if (isTestFile && resolved === SOURCE_SCAN_HELPER) continue;
        problems.push(`scan2-forbidden-import: ${file} imports ${spec} -> ${resolved}`);
        continue;
      }

      const norm = normalizeAliasOrRelative(file, spec);
      if (norm !== null && norm.startsWith(SPIKE_PREFIX)) continue;
      problems.push(`scan2-forbidden-package-or-unresolved: ${file} imports ${spec}`);
    }
  }

  const floor = opts.minSpikeFloorOverride ?? MIN_SPIKE_FILES_FLOOR;
  if (checkedCount < floor) {
    throw new Error(
      `S5 Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} files (minimum floor: ${floor})`,
    );
  }

  return { checkedCount, problems };
}

describe("S5 Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1 & Scan 2 pass on live worktree above anti-vacuity floors", () => {
    const q = runQuarantineScan(memoizedDiskReader);
    expect(q.scannedCount).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(q.problems).toEqual([]);

    const h = runSpikeHygieneScan(memoizedDiskReader);
    expect(h.checkedCount).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(h.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): catches relative, @/-alias, escaped-literal, and import.meta.glob prod leaks", () => {
    const cases: readonly { readonly name: string; readonly code: string }[] = [
      {
        name: "relative",
        code: `import { startEgressPolicyProxy } from "../test/s5-netns-egress-spike/egress-policy-proxy"; export const x = startEgressPolicyProxy;`,
      },
      {
        name: "alias",
        code: `import { startEgressPolicyProxy } from "@/test/s5-netns-egress-spike/egress-policy-proxy"; export const x = startEgressPolicyProxy;`,
      },
      {
        name: "escaped",
        code: `import { startEgressPolicyProxy } from "@/test/\\x735-netns-egress-spike/egress-policy-proxy"; export const x = startEgressPolicyProxy;`,
      },
      {
        name: "glob",
        code: `export const mods = import.meta.glob("../**/*.ts");`,
      },
    ];

    for (const c of cases) {
      const fakeProd = `server/__s5_mutation_${c.name}.ts`;
      const reader = overlayMemoized({ [fakeProd]: c.code });
      const res = runQuarantineScan(reader, { extraProdFiles: [fakeProd] });
      expect(res.problems.length, `expected RED for mutation ${c.name}`).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 2 (RED): catches non-compliant second spike file importing prod, sibling spike, or evasive loader", () => {
    const badFiles: Record<string, string> = {
      [`${SPIKE_PREFIX}__mut_prod.ts`]: `import { resolveByok } from "@/server/byok-resolver"; export const x = resolveByok;`,
      [`${SPIKE_PREFIX}__mut_sibling.ts`]: `import { RUNSC_PIN } from "../other-spike/runsc-pin"; export const x = RUNSC_PIN;`,
      [`${SPIKE_PREFIX}__mut_evasive.ts`]: `export const m = process.getBuiltinModule("node:module");`,
    };

    for (const [f, code] of Object.entries(badFiles)) {
      const reader = overlayMemoized({ [f]: code });
      const res = runSpikeHygieneScan(reader, { extraSpikeFiles: [f] });
      expect(res.problems.length, `expected RED for ${f}`).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 3 (RED): dispatch anti-vacuity floors throw on empty or unreadable overrides", () => {
    expect(() => runQuarantineScan(memoizedDiskReader, { prodFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
    expect(() => runSpikeHygieneScan(memoizedDiskReader, { spikeFilesOverride: [] })).toThrow(
      /vacuity failure/,
    );
    expect(() =>
      runSpikeHygieneScan(memoizedDiskReader, {
        spikeFilesOverride: [`${SPIKE_PREFIX}__nonexistent.ts`],
      }),
    ).toThrow(/vacuity failure/);
  });

  it("Mutation Row 4 (RED): harness floor & closure traversal fail when unresolved import or higher floor violated", () => {
    const badClosure = `${SPIKE_PREFIX}__mut_unresolved.ts`;
    const reader = overlayMemoized({
      [badClosure]: `import { nope } from "definitely-not-allowed-pkg"; export const y = nope;`,
    });
    const res = runSpikeHygieneScan(reader, { extraSpikeFiles: [badClosure] });
    expect(res.problems.some((p) => p.includes("scan2-forbidden-package-or-unresolved"))).toBe(true);

    expect(() =>
      runSpikeHygieneScan(memoizedDiskReader, { minSpikeFloorOverride: 999 }),
    ).toThrow(/vacuity failure/);
  });

  it("Mutation Row 5 (Non-canonical must-PASS): compliant extra S5 helper & comment-only prod mention pass", () => {
    const compliantSpike = `${SPIKE_PREFIX}__mut_ok.ts`;
    const commentOnlyProd = `server/__s5_comment_only.ts`;
    const reader = overlayMemoized({
      [compliantSpike]: `import crypto from "node:crypto"; import net from "node:net"; export const ok = [crypto, net];`,
      [commentOnlyProd]: `// Reference to test/s5-netns-egress-spike in comment only\nexport const v = 1;\n`,
    });

    const q = runQuarantineScan(reader, { extraProdFiles: [commentOnlyProd] });
    expect(q.problems).toEqual([]);

    const h = runSpikeHygieneScan(reader, { extraSpikeFiles: [compliantSpike] });
    expect(h.problems).toEqual([]);
  });
});
