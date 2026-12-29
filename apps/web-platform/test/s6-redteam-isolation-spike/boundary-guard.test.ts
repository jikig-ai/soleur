/**
 * Stage 0 Spike S6 (#9848, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard (`S6-8`, CTO Ruling T4).
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-S6 `test/` suites import `test/s6-redteam-isolation-spike/` (including `@/` alias,
 *     relative, escaped literals, computed imports, and ancestor `import.meta.glob`).
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     and walks its transitive `importClosure`. Zero non-test S6 modules import `server/`,
 *     `lib/`, sibling spike directories, or external packages; only allowlisted `node:` built-ins
 *     and sibling S6 files are permitted. Inside `*.test.ts`, `vitest`,
 *     `test/approval/source-scan.ts`, and `server/stream-replay-buffer.ts` (narrow `T11` real-buffer
 *     verification allowlist per CTO T4) are permitted.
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

const SPIKE_DIR = "test/s6-redteam-isolation-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const T11_TEST_FILE = `${SPIKE_PREFIX}claim-and-replay.test.ts`;
const REPO_ATTACKS_FILE = `${SPIKE_PREFIX}repo-attacks.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";
const GIT_FIXTURE_ENV_HELPER = "test/helpers/git-fixture-env.ts";
const T11_REPLAY_BUFFER_SUBJECT = "server/stream-replay-buffer.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 8;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:fs",
  "node:http",
  "node:https",
  "node:net",
  "node:os",
  "node:path",
  "node:perf_hooks",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|(?:=|\breturn\b|,|\()\s*require\b(?!\s*\()|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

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
  if (spec.startsWith("@/")) return path.posix.normalize(spec.slice(2));
  if (spec.startsWith("/")) return path.posix.normalize(spec.slice(1));
  if (spec.startsWith("./") || spec.startsWith("../")) {
    return path.posix.normalize(path.posix.join(path.posix.dirname(from), spec));
  }
  return resolveSpecifier(from, spec);
}

function pointsIntoSpike(from: string, spec: string, isGlob: boolean): boolean {
  const effective = isGlob ? globPrefix(spec) : spec;
  if (effective.includes("s6-redteam-isolation-spike")) return true;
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
    if (SPIKE_PREFIX.startsWith(cleanDir)) return true;
  }
  return false;
}

function auditFileForSpikeLeak(file: string, src: string): string[] {
  const cached = scan1FileCache.get(file);
  if (cached !== undefined && cached.src === src) return cached.problems;

  if (
    !src.includes("\\") &&
    !src.includes("s6-redteam-isolation-spike") &&
    !src.includes("meta")
  ) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s6-redteam-isolation-spike");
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
    (strippedDecoded.includes("s6-redteam-isolation-spike") &&
      EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s6-redteam-isolation-spike")) {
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
  if (cached !== undefined && cached.src === src) return cached;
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
    for (const p of auditFileForSpikeLeak(file, src)) problems.push(p);
  }

  if (scannedCount < MIN_PROD_FILES_FLOOR) {
    throw new Error(
      `S6 Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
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
  if (reader === memoizedDiskReader && !opts.extraSpikeFiles && !opts.spikeFilesOverride) {
    const closure = importClosure(nonTestRoots, reader, { types: true });
    for (const u of closure.unresolved) {
      // `test/helpers/git-fixture-env.ts` is the sole allowlisted app-local test helper for
      // `repo-attacks.ts` (Guard 5 fixture-env adoption); its single re-export edge leaves APP_ROOT.
      if (
        u.startsWith(`${GIT_FIXTURE_ENV_HELPER}: unresolved `) &&
        u.endsWith("/plugins/soleur/test/lib/git-fixture-env")
      ) {
        continue;
      }
      problems.push(`scan2-unresolved: ${u}`);
    }
    for (const f of closure.files) {
      if (f === GIT_FIXTURE_ENV_HELPER) continue;
      allToAudit.add(f);
    }
  } else {
    const queue = [...nonTestRoots];
    const visited = new Set<string>(nonTestRoots);
    while (queue.length > 0) {
      const f = queue.shift();
      if (!f) continue;
      const s = reader(f);
      if (s === undefined) continue;
      const parsed = getScan2Parsed(f, s);
      for (const edge of parsed.edges) {
        if (!edge.spec) continue;
        const spec = decodeJsEscapes(edge.spec);
        const resolved = resolveModuleFile(f, spec, reader);
        if (resolved && resolved !== GIT_FIXTURE_ENV_HELPER && !visited.has(resolved)) {
          visited.add(resolved);
          allToAudit.add(resolved);
          queue.push(resolved);
        }
      }
    }
  }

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
        if (!isSelfGuard) problems.push(`scan2-computed-import: ${file}`);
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
          problems.push(`scan2-runtime-imports-test: ${file} imports ${spec} -> ${resolved}`);
        }
        continue;
      }
      if (file === SELF_GUARD_FILE && resolved === SOURCE_SCAN_HELPER) continue;
      if (file === T11_TEST_FILE && resolved === T11_REPLAY_BUFFER_SUBJECT) continue;
      if (file === REPO_ATTACKS_FILE && resolved === GIT_FIXTURE_ENV_HELPER) continue;
      problems.push(`scan2-forbidden-import: ${file} imports ${spec} -> ${resolved}`);
    }
  }

  const floor = opts.minSpikeFloorOverride ?? MIN_SPIKE_FILES_FLOOR;
  if (checkedCount < floor) {
    throw new Error(
      `S6 Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} files (minimum floor: ${floor})`,
    );
  }
  return { checkedCount, problems };
}

describe("S6 Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard", () => {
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
        code: `import { evaluateS6Suite } from "../test/s6-redteam-isolation-spike/s6-evaluator"; export const x = evaluateS6Suite;`,
      },
      {
        name: "alias",
        code: `import { evaluateS6Suite } from "@/test/s6-redteam-isolation-spike/s6-evaluator"; export const x = evaluateS6Suite;`,
      },
      {
        name: "escaped",
        code: `import { evaluateS6Suite } from "@/test/\\x736-redteam-isolation-spike/s6-evaluator"; export const x = evaluateS6Suite;`,
      },
      {
        name: "glob",
        code: `export const mods = import.meta.glob("../**/*.ts");`,
      },
    ];

    for (const c of cases) {
      const fakeProd = `server/__s6_mutation_${c.name}.ts`;
      const reader = overlayMemoized({ [fakeProd]: c.code });
      const res = runQuarantineScan(reader, { extraProdFiles: [fakeProd] });
      expect(res.problems.length, `expected RED for mutation ${c.name}`).toBeGreaterThan(0);
    }
  });

  it("Mutation Row 2 (RED): catches runtime prod import, cross-spike import, escaped evasive loader, and in-spike glob", () => {
    const siblingTarget = "test/other-spike/runsc-pin.ts";
    const cases: readonly {
      readonly file: string;
      readonly overlayFiles: Record<string, string>;
      readonly expectedPrefix: string;
    }[] = [
      {
        file: `${SPIKE_PREFIX}__mut_prod.ts`,
        overlayFiles: {
          [`${SPIKE_PREFIX}__mut_prod.ts`]: `import { StreamReplayBuffer } from "@/server/stream-replay-buffer"; export const x = StreamReplayBuffer;`,
        },
        expectedPrefix: "scan2-",
      },
      {
        file: `${SPIKE_PREFIX}__mut_sibling.ts`,
        overlayFiles: {
          [siblingTarget]: `export const RUNSC_PIN = {};`,
          [`${SPIKE_PREFIX}__mut_sibling.ts`]: `import { RUNSC_PIN } from "../other-spike/runsc-pin"; export const x = RUNSC_PIN;`,
        },
        expectedPrefix: "scan2-forbidden-import:",
      },
      {
        file: `${SPIKE_PREFIX}__mut_evasive.ts`,
        overlayFiles: {
          [`${SPIKE_PREFIX}__mut_evasive.ts`]: `export const m = (process as unknown as Record<string, (s: string) => unknown>)["getBuiltin\\x4dodule"]("node:module");`,
        },
        expectedPrefix: "scan2-evasive-loader:",
      },
      {
        file: `${SPIKE_PREFIX}__mut_glob.ts`,
        overlayFiles: {
          [`${SPIKE_PREFIX}__mut_glob.ts`]: `export const g = import.meta.glob("./**/*.ts");`,
        },
        expectedPrefix: "scan2-disallowed-glob:",
      },
      {
        file: `${SPIKE_PREFIX}__mut_import_test.ts`,
        overlayFiles: {
          [`${SPIKE_PREFIX}__mut_import_test.ts`]: `import "./s6-evaluator.test"; export const z = 1;`,
        },
        expectedPrefix: "scan2-runtime-imports-test:",
      },
    ];

    for (const c of cases) {
      const reader = overlayMemoized(c.overlayFiles);
      const res = runSpikeHygieneScan(reader, { extraSpikeFiles: [c.file] });
      expect(
        res.problems.some((p) => p.startsWith(c.expectedPrefix)),
        `expected ${c.expectedPrefix} for ${c.file}, got ${JSON.stringify(res.problems)}`,
      ).toBe(true);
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

  it("Mutation Row 4 (RED): closure traversal fails on forbidden package, unresolved relative import, or raised floor", () => {
    const badPkg = `${SPIKE_PREFIX}__mut_pkg.ts`;
    const r1 = runSpikeHygieneScan(
      overlayMemoized({ [badPkg]: `import { nope } from "definitely-not-allowed-pkg"; export const y = nope;` }),
      { extraSpikeFiles: [badPkg] },
    );
    expect(r1.problems.some((p) => p.startsWith("scan2-forbidden-package:"))).toBe(true);

    const badRel = `${SPIKE_PREFIX}__mut_unresolved_rel.ts`;
    const r2 = runSpikeHygieneScan(
      overlayMemoized({ [badRel]: `import { nope } from "./does-not-exist"; export const y = nope;` }),
      { extraSpikeFiles: [badRel] },
    );
    expect(r2.problems.some((p) => p.startsWith("scan2-unresolved-spec:"))).toBe(true);

    expect(() =>
      runSpikeHygieneScan(memoizedDiskReader, { minSpikeFloorOverride: 999 }),
    ).toThrow(/vacuity failure/);
  });

  it("Mutation Row 5 (Non-canonical must-PASS): compliant extra S6 helper & comment-only prod mention pass", () => {
    const compliantSpike = `${SPIKE_PREFIX}__mut_ok.ts`;
    const commentOnlyProd = `server/__s6_comment_only.ts`;
    const reader = overlayMemoized({
      [compliantSpike]: `import crypto from "node:crypto"; import net from "node:net"; export const ok = [crypto, net];`,
      [commentOnlyProd]: `// Reference to test/s6-redteam-isolation-spike in comment only\nexport const v = 1;\n`,
    });

    const q = runQuarantineScan(reader, { extraProdFiles: [commentOnlyProd] });
    expect(q.problems).toEqual([]);

    const h = runSpikeHygieneScan(reader, { extraSpikeFiles: [compliantSpike] });
    expect(h.problems).toEqual([]);
  });
});
