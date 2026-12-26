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
 *   - Scan 2 (Spike dependency hygiene): Zero modules inside `test/gvisor-canary-spike/` import any
 *     production server/lib/Supabase/BYOK/cc-dispatcher/model-relay module or external package;
 *     only Node built-ins and sibling spike modules are allowed.
 *   - 5-row Mutation Matrix (4 RED + 1 non-canonical must-PASS).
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

const SPIKE_MODULE_FILES: readonly string[] = [
  `${SPIKE_PREFIX}runsc-pin.ts`,
  `${SPIKE_PREFIX}oci-bundle.ts`,
  `${SPIKE_PREFIX}runsc-runner.ts`,
  `${SPIKE_PREFIX}mock-anthropic-sse.ts`,
  `${SPIKE_PREFIX}workloads.ts`,
  `${SPIKE_PREFIX}run-canary.ts`,
];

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

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\(\s*require\s*\)|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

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
    if (pointsIntoSpike(file, edge.spec, Boolean(edge.glob))) {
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

function runQuarantineScan(
  reader: SourceReader,
  extraProdFiles: readonly string[] = [],
): {
  readonly scannedCount: number;
  readonly problems: readonly string[];
} {
  const files = [...getDefaultProdFiles(reader), ...extraProdFiles];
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

  return { scannedCount, problems };
}

function runSpikeHygieneScan(reader: SourceReader): {
  readonly checkedCount: number;
  readonly problems: readonly string[];
} {
  const allowedLocal = new Set<string>(SPIKE_MODULE_FILES);
  const closure = importClosure(SPIKE_MODULE_FILES, reader, { types: true });
  const problems: string[] = [];

  for (const u of closure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }

  let checkedCount = 0;
  for (const file of closure.files) {
    const src = reader(file);
    if (src === undefined) continue;
    checkedCount += 1;

    if (!allowedLocal.has(file)) {
      problems.push(`scan2-unexpected-local: ${file}`);
    }

    const stripped = stripComments(src, file);
    if (EVASIVE_LOADER_RE.test(stripped)) {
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
        if (!SPIKE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec)) {
          problems.push(`scan2-forbidden-package: ${file} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        problems.push(`scan2-unresolved-spec: ${file} -> ${edge.spec}`);
      } else if (!allowedLocal.has(resolved)) {
        problems.push(`scan2-forbidden-module: ${file} -> ${resolved}`);
      }
    }
  }

  return { checkedCount, problems };
}

describe("S1a Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1: zero production trees/files or non-spike test files import test/gvisor-canary-spike/", () => {
    const result = runQuarantineScan(memoizedDiskReader);
    expect(result.scannedCount).toBeGreaterThanOrEqual(100);
    expect(result.problems).toEqual([]);
  });

  it("Scan 2: S1a spike modules import zero production server/lib/Supabase/BYOK modules", () => {
    const result = runSpikeHygieneScan(memoizedDiskReader);
    expect(result.checkedCount).toBe(SPIKE_MODULE_FILES.length);
    expect(result.problems).toEqual([]);
  });

  it("Mutation 1 (RED): production server file importing test/gvisor-canary-spike/ via @/ fails Scan 1", () => {
    const mutated = overlayMemoized({
      "server/z-s1a-mut-1.ts":
        'import { RUNSC_PIN } from "@/test/gvisor-canary-spike/runsc-pin";\nexport const p = RUNSC_PIN;\n',
    });
    const result = runQuarantineScan(mutated, ["server/z-s1a-mut-1.ts"]);
    expect(result.problems.length).toBeGreaterThan(0);
  });

  it("Mutation 2 (RED): root/ancestor import.meta.glob reaching spike fails Scan 1", () => {
    const mutated = overlayMemoized({
      "server/z-s1a-mut-2.ts": 'const m = import.meta.glob("../**/*.ts");\nexport const x = m;\n',
    });
    const result = runQuarantineScan(mutated, ["server/z-s1a-mut-2.ts"]);
    expect(result.problems.length).toBeGreaterThan(0);
  });

  it("Mutation 3 (RED): spike module importing @supabase/supabase-js fails Scan 2", () => {
    const mutated = overlayMemoized({
      "test/gvisor-canary-spike/workloads.ts":
        'import { createClient } from "@supabase/supabase-js";\nexport const c = createClient;\n',
    });
    const result = runSpikeHygieneScan(mutated);
    expect(result.problems.some((p) => p.includes("@supabase/supabase-js"))).toBe(true);
  });

  it("Mutation 4 (RED): evasive process.getBuiltinModule in spike fails Scan 2", () => {
    const mutated = overlayMemoized({
      "test/gvisor-canary-spike/runsc-pin.ts":
        'export const mod = process.getBuiltinModule("node:fs");\n',
    });
    const result = runSpikeHygieneScan(mutated);
    expect(result.problems.some((p) => p.includes("scan2-evasive-loader"))).toBe(true);
  });

  it("Mutation 5 (PASS — non-canonical comment mentioning gvisor-canary-spike does not false-positive)", () => {
    const commentOnly = overlayMemoized({
      "server/z-s1a-mut-5.ts":
        "// Stage 0 gvisor-canary-spike is strictly quarantined; zero runtime imports.\nexport const ok = true;\n",
    });
    const result = runQuarantineScan(commentOnly, ["server/z-s1a-mut-5.ts"]);
    expect(result.problems).toEqual([]);
    expect(APP_ROOT.endsWith("web-platform")).toBe(true);
  });
});
