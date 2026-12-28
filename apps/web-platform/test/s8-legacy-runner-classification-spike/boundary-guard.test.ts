/**
 * Stage-0 Spike S8 (#9850, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard (S8-6).
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-spike `test/` files import `test/s8-legacy-runner-classification-spike/`.
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     so any newly added spike file is automatically audited. Zero modules inside
 *     `test/s8-legacy-runner-classification-spike/` import any production `server/`/`lib/` module
 *     or any sibling spike directory. Allowed packages: Node built-ins + `typescript` + `zod/v4`
 *     (plus `vitest` and `test/approval/source-scan.ts`).
 *   - Anti-vacuity floors (`scannedCount >= 50`, `checkedCount >= 8`).
 *   - 5-row Mutation Matrix (4 RED + 1 compliant must-PASS).
 */
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  APP_ROOT,
  codeTree,
  diskReader,
  globPrefix,
  moduleEdges,
  overlay,
  PRODUCTION_FILES,
  PRODUCTION_TREES,
  resolveModuleFile,
  resolveSpecifier,
  stripComments,
  type SourceReader,
} from "../approval/source-scan";

const SPIKE_DIR = "test/s8-legacy-runner-classification-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 8;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:fs",
  "node:path",
  "node:url",
  "typescript",
  "zod/v4",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|\bnew\s+Function\b|\beval\s*\(|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

const IMPORT_META_GLOB_RE =
  /\bimport\b[\s\S]{0,80}\.\s*meta\b[\s\S]{0,80}(?:\.\s*glob(?:Eager)?\b|\[\s*["'`]glob(?:Eager)?["'`])/;

const scan1FileCache = new Map<string, { src: string; problems: string[] }>();
const scan2EdgesCache = new Map<string, { src: string; edges: ReturnType<typeof moduleEdges>; evasive: boolean }>();
const diskContentCache = new Map<string, string | undefined>();
const memoizedDiskReader: SourceReader = (file) => {
  if (diskContentCache.has(file)) return diskContentCache.get(file);
  const content = diskReader(file);
  diskContentCache.set(file, content);
  return content;
};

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
  if (spec.startsWith("@/")) return path.posix.normalize(spec.slice(2));
  if (spec.startsWith("/")) return path.posix.normalize(spec.slice(1));
  if (spec.startsWith("./") || spec.startsWith("../")) {
    return path.posix.normalize(path.posix.join(path.posix.dirname(from), spec));
  }
  return resolveSpecifier(from, spec);
}

function pointsIntoSpike(from: string, spec: string, isGlob: boolean): boolean {
  const effective = isGlob ? globPrefix(spec) : spec;
  if (effective.includes("s8-legacy-runner-classification-spike")) return true;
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
  }
  return false;
}

function auditExternalFileForSpikeLeak(file: string, src: string): string[] {
  const cached = scan1FileCache.get(file);
  if (cached !== undefined && cached.src === src) return cached.problems;

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s8-legacy-runner-classification-spike");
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
    (strippedDecoded.includes("s8-legacy-runner-classification-spike") &&
      EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-leak: ${file}`);
  }
  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s8-legacy-runner-classification-spike")) {
        problems.push(`scan1-computed-leak: ${file}`);
      }
      continue;
    }
    if (pointsIntoSpike(file, edge.spec, Boolean(edge.glob))) {
      problems.push(`scan1-leak: ${file} imports ${edge.spec}`);
    }
  }
  scan1FileCache.set(file, { src, problems });
  return problems;
}

function runScan1(read: SourceReader, extraFiles: readonly string[] = []): {
  readonly scannedCount: number;
  readonly problems: string[];
} {
  const prodFiles = new Set<string>([
    ...PRODUCTION_TREES.flatMap((t) => codeTree(APP_ROOT, t)),
    ...PRODUCTION_FILES,
    ...extraFiles,
  ]);
  if (read("proxy.ts") !== undefined) prodFiles.add("proxy.ts");
  for (const tf of codeTree(APP_ROOT, "test")) {
    if (!tf.startsWith(SPIKE_PREFIX) && tf !== "test/helpers/real-sdk-files.ts") {
      prodFiles.add(tf);
    }
  }

  const problems: string[] = [];
  let scannedCount = 0;
  for (const file of prodFiles) {
    const src = read(file);
    if (src === undefined) continue;
    scannedCount += 1;
    problems.push(...auditExternalFileForSpikeLeak(file, src));
  }
  return { scannedCount, problems };
}

function runScan2(read: SourceReader, extraSpikeFiles: readonly string[] = []): {
  readonly checkedCount: number;
  readonly problems: string[];
} {
  const spikeFiles = Array.from(
    new Set([...codeTree(APP_ROOT, SPIKE_DIR), ...extraSpikeFiles]),
  ).sort();
  const problems: string[] = [];
  let checkedCount = 0;

  for (const file of spikeFiles) {
    const src = read(file);
    if (src === undefined) continue;
    checkedCount += 1;
    const isTest = file.endsWith(".test.ts");

    let cached = scan2EdgesCache.get(file);
    if (!cached || cached.src !== src) {
      const stripped = decodeJsEscapes(stripComments(src, file));
      const evasive =
        file !== `${SPIKE_PREFIX}boundary-guard.test.ts` &&
        file !== `${SPIKE_PREFIX}second-bundle-gate.ts` &&
        EVASIVE_LOADER_RE.test(stripped);
      cached = { src, edges: moduleEdges(src, file), evasive };
      scan2EdgesCache.set(file, cached);
    }

    if (cached.evasive) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }

    for (const edge of cached.edges) {
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      if (edge.glob) {
        problems.push(`scan2-glob-import: ${file} (${edge.spec})`);
        continue;
      }
      const target = resolveModuleFile(file, edge.spec, read);
      if (target === null) {
        if (SPIKE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec)) continue;
        if (isTest && SPIKE_TEST_ONLY_PACKAGES.has(edge.spec)) continue;
        problems.push(`scan2-disallowed-package: ${file} imports ${edge.spec}`);
        continue;
      }
      if (target === undefined) {
        problems.push(`scan2-unresolved: ${file} imports ${edge.spec}`);
        continue;
      }
      if (target.startsWith(SPIKE_PREFIX) || target === SOURCE_SCAN_HELPER) continue;
      problems.push(`scan2-forbidden-module: ${file} imports ${target}`);
    }
  }

  // Also check closure stays strictly inside spike + source-scan (reusing cached edges)
  const seen = new Set<string>();
  const queue = [...spikeFiles];
  while (queue.length > 0) {
    const file = queue.shift() as string;
    if (seen.has(file)) continue;
    seen.add(file);
    if (file === SOURCE_SCAN_HELPER) continue;
    const src = read(file);
    if (src === undefined) {
      problems.push(`scan2-closure-unresolved: ${file}: unreadable`);
      continue;
    }
    let cached = scan2EdgesCache.get(file);
    if (!cached || cached.src !== src) {
      const stripped = decodeJsEscapes(stripComments(src, file));
      const evasive =
        file !== `${SPIKE_PREFIX}boundary-guard.test.ts` &&
        file !== `${SPIKE_PREFIX}second-bundle-gate.ts` &&
        EVASIVE_LOADER_RE.test(stripped);
      cached = { src, edges: moduleEdges(src, file), evasive };
      scan2EdgesCache.set(file, cached);
    }
    for (const e of cached.edges) {
      if (e.spec === null) {
        problems.push(`scan2-closure-unresolved: ${file}: computed import specifier`);
        continue;
      }
      if (e.glob && /[*?[{!]/.test(e.spec)) {
        problems.push(`scan2-closure-unresolved: ${file}: glob ${e.spec}`);
        continue;
      }
      const target = resolveModuleFile(file, e.spec, read);
      if (target === null) continue;
      if (target === undefined) {
        problems.push(`scan2-closure-unresolved: ${file}: unresolved ${e.spec}`);
        continue;
      }
      if (!seen.has(target)) queue.push(target);
    }
  }
  for (const f of seen) {
    if (!f.startsWith(SPIKE_PREFIX) && f !== SOURCE_SCAN_HELPER) {
      problems.push(`scan2-closure-escape: ${f}`);
    }
  }

  return { checkedCount, problems };
}

describe("S8-6 Quarantine Boundary Guard (Scan 1 + Scan 2 + Mutation Matrix)", () => {
  it("Scan 1 & Scan 2 pass on live worktree above anti-vacuity floors", () => {
    const s1 = runScan1(memoizedDiskReader);
    expect(s1.scannedCount).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(s1.problems).toEqual([]);

    const s2 = runScan2(memoizedDiskReader);
    expect(s2.checkedCount).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(s2.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): catches production file importing S8 spike", () => {
    const read = overlay({
      "server/__s8_scan1_mut.ts":
        'import { runS8Inventory } from "../test/s8-legacy-runner-classification-spike/tool-inventory";\nexport const x = runS8Inventory;\n',
    });
    const s1 = runScan1(read, ["server/__s8_scan1_mut.ts"]);
    expect(s1.problems.some((p) => p.includes("server/__s8_scan1_mut.ts"))).toBe(true);
  });

  it("Mutation Row 2 (RED): catches S8 spike module importing a production server module", () => {
    const read = overlay({
      [`${SPIKE_PREFIX}__s8_mut_prod.ts`]:
        'import { createServiceClient } from "@/lib/supabase/service";\nexport const s = createServiceClient;\n',
    });
    const s2 = runScan2(read, [`${SPIKE_PREFIX}__s8_mut_prod.ts`]);
    expect(s2.problems.some((p) => p.includes("scan2-forbidden-module"))).toBe(true);
  });

  it("Mutation Row 3 (RED): catches S8 spike module importing an unallowlisted package", () => {
    const read = overlay({
      [`${SPIKE_PREFIX}__s8_mut_pkg.ts`]:
        'import { createClient } from "@supabase/supabase-js";\nexport const c = createClient;\n',
    });
    const s2 = runScan2(read, [`${SPIKE_PREFIX}__s8_mut_pkg.ts`]);
    expect(s2.problems.some((p) => p.includes("scan2-disallowed-package"))).toBe(true);
  });

  it("Mutation Row 4 (RED): catches S8 spike module using evasive loader (`process.getBuiltinModule`)", () => {
    const read = overlay({
      [`${SPIKE_PREFIX}__s8_mut_evasive.ts`]:
        'export const f = () => (process as unknown as { getBuiltinModule: (k: string) => unknown }).getBuiltinModule("fs");\n',
    });
    const s2 = runScan2(read, [`${SPIKE_PREFIX}__s8_mut_evasive.ts`]);
    expect(s2.problems.some((p) => p.includes("scan2-evasive-loader"))).toBe(true);
  });

  it("Mutation Row 5 (GREEN): compliant S8 helper module passes Scan 2 cleanly", () => {
    const read = overlay({
      [`${SPIKE_PREFIX}__s8_mut_ok.ts`]: 'import { z } from "zod/v4";\nexport const S = z.object({ ok: z.boolean() });\n',
    });
    const s2 = runScan2(read, [`${SPIKE_PREFIX}__s8_mut_ok.ts`]);
    expect(s2.problems).toEqual([]);
  });
});
