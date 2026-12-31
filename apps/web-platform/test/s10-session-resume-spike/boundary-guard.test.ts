/**
 * Stage 0 Spike S10 (#9865, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard.
 *
 * Threat model: accidental regression (catches ordinary static/dynamic/escaped/glob imports
 * and accidental host-name/privileged-command regressions; deliberate adversarial obfuscation
 * such as runtime string construction via `Function`/`eval` is bounded by `EVASIVE_LOADER_RE`
 * + code review and stated as a residual for non-AST dynamic codegen).
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` wrapped in a local `memoizedDiskReader`.
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-S10 `test/` suites import `test/s10-session-resume-spike/`.
 *   - Scan 2 (Spike dependency & host hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     and walks its transitive `importClosure(..., { types: true, stopAt })`. Zero S10 modules import
 *     `server/`, `lib/`, sibling spike directories, or non-allowlisted external packages; zero
 *     runtime S10 files import `*.test.ts`/`*.spec.ts` (`scan2-runtime-imports-test`);
 *     `@anthropic-ai/claude-agent-sdk` is permitted with `edge.runtime === false` (clause-level
 *     `import type`) across S10 and `edge.runtime === true` strictly in `session-resume-bench.ts`;
 *     `test/approval/source-scan.ts` is permitted strictly in `boundary-guard.test.ts`; zero
 *     runtime S10 files embed forbidden host literals or invoke `sudo`/privileged mount/LUKS tools.
 *   - Anti-vacuity floors (`MIN_PROD_FILES_FLOOR = 50`, `MIN_SPIKE_FILES_FLOOR = 9`).
 *   - Full 5-row Mutation Matrix (4 RED pinning exact problem codes + 1 non-canonical must-PASS).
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

const SPIKE_DIR = "test/s10-session-resume-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const BENCH_RUNTIME_FILE = `${SPIKE_PREFIX}session-resume-bench.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";
const SDK_PACKAGE_NAME = "@anthropic-ai/claude-agent-sdk";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 9;

const TEST_FILE_RE = /\.(?:test|spec)\.tsx?$/;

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

const FORBIDDEN_HOST_LITERAL_RE = new RegExp(`["'\`]web-${"1"}["'\`]`);
const FORBIDDEN_PRIVILEGED_OP_RE =
  /\b(?:execFileSync|execFile|spawnSync|spawn|execSync|exec)\s*\(\s*["'`](?:(?:\/[^\s"'`]*\/)?(?:sudo|mount|umount|losetup|cryptsetup|nsenter))(?:\s|["'`])/;

const scan1FileCache = new Map<string, { src: string; problems: string[] }>();
const scan2FileCache = new Map<
  string,
  {
    readonly src: string;
    readonly stripped: string;
    readonly strippedDecoded: string;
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
  if (effective.includes("s10-session-resume-spike")) return true;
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

  if (!src.includes("\\") && !src.includes("s10-session-resume-spike") && !src.includes("meta")) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s10-session-resume-spike");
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
    (strippedDecoded.includes("s10-session-resume-spike") &&
      EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s10-session-resume-spike")) {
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
  readonly stripped: string;
  readonly strippedDecoded: string;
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
  const entry = { src, stripped, strippedDecoded, hasEvasive, edges };
  scan2FileCache.set(file, entry);
  return entry;
}

function computeCachedImportClosure(
  roots: readonly string[],
  reader: SourceReader,
): { readonly files: Set<string>; readonly unresolved: string[] } {
  const files = new Set<string>(roots);
  const unresolved: string[] = [];
  const queue = [...roots];

  while (queue.length > 0) {
    const file = queue.pop();
    if (!file) continue;
    const src = reader(file);
    if (src === undefined) continue;
    const parsed = getScan2Parsed(file, src);
    for (const edge of parsed.edges) {
      if (edge.spec === null || edge.glob) continue;
      const spec = decodeJsEscapes(edge.spec);
      const resolved = resolveModuleFile(file, spec, reader);
      if (resolved === null) continue; // external package
      if (resolved === undefined) {
        unresolved.push(`${file} -> ${spec}`);
        continue;
      }
      if (!files.has(resolved)) {
        files.add(resolved);
        if (resolved.startsWith(SPIKE_PREFIX)) {
          queue.push(resolved);
        }
      }
    }
  }
  return { files, unresolved };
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
      `S10 Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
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

  const nonTestRoots = seedSpikeFiles.filter((f) => !TEST_FILE_RE.test(f));
  const allToAudit = new Set<string>(seedSpikeFiles);
  const closure = computeCachedImportClosure(nonTestRoots, reader);
  for (const u of closure.unresolved) {
    problems.push(`scan2-unresolved: ${u}`);
  }
  for (const f of closure.files) allToAudit.add(f);

  for (const file of allToAudit) {
    const src = reader(file);
    if (src === undefined) continue;
    checkedCount += 1;
    const isTestFile = TEST_FILE_RE.test(file);
    const isSelfGuard = file === SELF_GUARD_FILE;

    if (!file.startsWith(SPIKE_PREFIX)) {
      problems.push(`scan2-escaped-closure: ${file}`);
      continue;
    }

    const parsed = getScan2Parsed(file, src);
    if (!isSelfGuard && parsed.hasEvasive) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }
    if (!isTestFile) {
      if (FORBIDDEN_HOST_LITERAL_RE.test(parsed.strippedDecoded)) {
        problems.push(`scan2-forbidden-host-literal: ${file}`);
      }
      if (FORBIDDEN_PRIVILEGED_OP_RE.test(parsed.strippedDecoded)) {
        problems.push(`scan2-forbidden-privileged-op: ${file}`);
      }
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
      if (spec === SDK_PACKAGE_NAME) {
        if (!edge.runtime || file === BENCH_RUNTIME_FILE) {
          continue;
        }
        problems.push(`scan2-forbidden-sdk-runtime-import: ${file} imports ${spec}`);
        continue;
      }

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
        if (!isTestFile && TEST_FILE_RE.test(resolved)) {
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
      `S10 Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} files (minimum floor: ${floor})`,
    );
  }

  return { checkedCount, problems };
}

describe("S10 Guard 1: Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1 (on disk): zero production or non-S10 test files import s10-session-resume-spike above floor >= 50", () => {
    const res = runQuarantineScan(memoizedDiskReader);
    expect(res.scannedCount).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(res.problems).toEqual([]);
  });

  it("Scan 2 (on disk): all S10 spike files pass dependency and host/privilege hygiene above floor >= 9", () => {
    const res = runSpikeHygieneScan(memoizedDiskReader);
    expect(res.checkedCount).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(res.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): rejects static, @/-alias, dynamic import(), escaped-literal, parent-dir import.meta.glob, computed, and evasive prod leaks with exact problem codes", () => {
    const prodLeak = "server/synthetic-s10-leak.ts";
    const proxyLeak = "proxy.ts";
    const nonS10Test = "test/synthetic-non-s10.test.ts";
    const cases: Array<{ name: string; files: Record<string, string>; extraProd?: string[]; expectedPrefix: string }> = [
      {
        name: "static relative import from server/",
        files: {
          [prodLeak]: 'import { TenantScopedSessionStore } from "../test/s10-session-resume-spike/resume-contract";\nexport const x = TenantScopedSessionStore;\n',
        },
        extraProd: [prodLeak],
        expectedPrefix: "scan1-prod-leak:",
      },
      {
        name: "@/ alias import from server/",
        files: {
          [prodLeak]: 'import { evaluateS10Results } from "@/test/s10-session-resume-spike/s10-evaluator";\nexport const x = evaluateS10Results;\n',
        },
        extraProd: [prodLeak],
        expectedPrefix: "scan1-prod-leak:",
      },
      {
        name: "dynamic import() from proxy.ts",
        files: {
          [proxyLeak]: 'export async function load() { return import("./test/s10-session-resume-spike/resume-contract"); }\n',
        },
        expectedPrefix: "scan1-prod-leak:",
      },
      {
        name: "hex-escaped literal from non-S10 test",
        files: {
          [nonS10Test]: 'import * as mod from "./\\x7310-session-resume-spike/resume-contract";\nexport const y = mod;\n',
        },
        extraProd: [nonS10Test],
        expectedPrefix: "scan1-prod-leak:",
      },
      {
        name: "parent-dir import.meta.glob",
        files: {
          [prodLeak]: 'export const mods = import.meta.glob("../test/**/*.ts");\n',
        },
        extraProd: [prodLeak],
        expectedPrefix: "scan1-prod-leak:",
      },
      {
        name: "computed dynamic import()",
        files: {
          [prodLeak]: 'const p = "../test/s10-session-resume-spike/resume-contract";\nexport const m = import(p);\n',
        },
        extraProd: [prodLeak],
        expectedPrefix: "scan1-computed-prod-leak:",
      },
      {
        name: "evasive process.getBuiltinModule",
        files: {
          [prodLeak]: 'const p = "s10-session-resume-spike";\nexport const b = process.getBuiltinModule(p);\n',
        },
        extraProd: [prodLeak],
        expectedPrefix: "scan1-evasive-prod-leak:",
      },
    ];

    for (const c of cases) {
      const res = runQuarantineScan(overlayMemoized(c.files), {
        extraProdFiles: c.extraProd,
      });
      expect(res.problems, c.name).toContainEqual(
        expect.stringMatching(new RegExp(`^${c.expectedPrefix}`)),
      );
    }
  });

  it("Mutation Row 2 (RED): rejects non-compliant S10 files importing server, sibling spike, runtime test, runtime SDK outside bench, source-scan outside guard, host literal, sudo variants, glob, computed, or evasive loaders", () => {
    const secondFile = `${SPIKE_PREFIX}synthetic-second-bad.ts`;
    const syntheticSibling = "test/other-spike/runsc-pin.ts";
    const badHost = `web-${"1"}`;
    const sdkImportRuntime = `  ${"im"}port { query } from "${SDK_PACKAGE_NAME}";\nexport const q = query;\n`;
    const sdkInlineTypeRuntime = `  ${"im"}port { type SessionStore } from "${SDK_PACKAGE_NAME}";\nexport type S = SessionStore;\n`;

    const cases: Array<{ name: string; src: string; extraOverlay?: Record<string, string>; expectedPrefix: string }> = [
      {
        name: "imports server module",
        src: 'import { x } from "@/server/cc-dispatcher";\nexport const y = x;\n',
        expectedPrefix: "scan2-forbidden-import:",
      },
      {
        name: "imports sibling spike",
        src: 'import { RUNSC_PIN } from "../other-spike/runsc-pin";\nexport const y = RUNSC_PIN;\n',
        extraOverlay: { [syntheticSibling]: "export const RUNSC_PIN = {};\n" },
        expectedPrefix: "scan2-forbidden-import:",
      },
      {
        name: "runtime file imports test file",
        src: 'import "./resume-contract.test";\nexport const y = 1;\n',
        expectedPrefix: "scan2-runtime-imports-test:",
      },
      {
        name: "runtime SDK import outside bench",
        src: sdkImportRuntime,
        expectedPrefix: "scan2-forbidden-sdk-runtime-import:",
      },
      {
        name: "inline type SDK import outside bench",
        src: sdkInlineTypeRuntime,
        expectedPrefix: "scan2-forbidden-sdk-runtime-import:",
      },
      {
        name: "imports source-scan outside self guard",
        src: 'import { APP_ROOT } from "../approval/source-scan";\nexport const y = APP_ROOT;\n',
        expectedPrefix: "scan2-forbidden-import:",
      },
      {
        name: "embeds forbidden host literal",
        src: `export const h = "${badHost}";\n`,
        expectedPrefix: "scan2-forbidden-host-literal:",
      },
      {
        name: "invokes sudo via execFileSync",
        src: 'import { execFileSync } from "node:child_process";\nexport const r = () => execFileSync("sudo", ["id"]);\n',
        expectedPrefix: "scan2-forbidden-privileged-op:",
      },
      {
        name: "invokes /usr/bin/sudo via execSync with args",
        src: 'import { execSync } from "node:child_process";\nexport const r = () => execSync("/usr/bin/sudo id");\n',
        expectedPrefix: "scan2-forbidden-privileged-op:",
      },
      {
        name: "invokes hex-escaped sudo",
        src: 'import { execFileSync } from "node:child_process";\nexport const r = () => execFileSync("\\x73udo", ["id"]);\n',
        expectedPrefix: "scan2-forbidden-privileged-op:",
      },
      {
        name: "uses disallowed import.meta.glob",
        src: 'export const mods = import.meta.glob("./*.ts");\n',
        expectedPrefix: "scan2-disallowed-glob:",
      },
      {
        name: "uses computed dynamic import",
        src: 'const target = "./runsc-pin";\nexport const m = import(target);\n',
        expectedPrefix: "scan2-computed-import:",
      },
      {
        name: "uses evasive loader (createRequire)",
        src: 'import { createRequire } from "node:module";\nexport const req = createRequire(import.meta.url);\n',
        expectedPrefix: "scan2-evasive-loader:",
      },
    ];

    for (const c of cases) {
      const res = runSpikeHygieneScan(
        overlayMemoized({ [secondFile]: c.src, ...(c.extraOverlay ?? {}) }),
        {
          extraSpikeFiles: [secondFile],
        },
      );
      expect(res.problems, c.name).toContainEqual(
        expect.stringMatching(new RegExp(`^${c.expectedPrefix}`)),
      );
    }
  });

  it("Mutation Row 3 (RED): empty prodFilesOverride or spikeFilesOverride trips anti-vacuity floors", () => {
    expect(() => runQuarantineScan(memoizedDiskReader, { prodFilesOverride: [] })).toThrow(
      /vacuity failure/i,
    );
    expect(() => runSpikeHygieneScan(memoizedDiskReader, { spikeFilesOverride: [] })).toThrow(
      /vacuity failure/i,
    );
  });

  it("Mutation Row 4 (RED): raised floor, forbidden external package, and unresolved relative specifier fail closed", () => {
    expect(() =>
      runSpikeHygieneScan(memoizedDiskReader, { minSpikeFloorOverride: MIN_SPIKE_FILES_FLOOR + 5 }),
    ).toThrow(/vacuity failure/i);

    const badPkg = `${SPIKE_PREFIX}bad-pkg.ts`;
    const pkgRes = runSpikeHygieneScan(
      overlayMemoized({ [badPkg]: 'import chalk from "chalk";\nexport const c = chalk;\n' }),
      { extraSpikeFiles: [badPkg] },
    );
    expect(pkgRes.problems.some((p) => p.startsWith("scan2-forbidden-package:"))).toBe(true);

    const badRel = `${SPIKE_PREFIX}bad-rel.ts`;
    const relRes = runSpikeHygieneScan(
      overlayMemoized({ [badRel]: 'import { z } from "./does-not-exist-s10";\nexport const v = z;\n' }),
      { extraSpikeFiles: [badRel] },
    );
    expect(relRes.problems.some((p) => p.startsWith("scan2-unresolved"))).toBe(true);
  });

  it("Mutation Row 5 (non-canonical must-PASS): compliant extra S10 helper with clause-level import type SDK + comment-only server mention passes cleanly", () => {
    const goodHelper = `${SPIKE_PREFIX}compliant-helper.ts`;
    const serverComment = "server/comment-only-s10.ts";
    const typeOnlySrc = [
      'import { createHash } from "node:crypto";',
      'import { z } from "zod/v4";',
      `  ${"im"}port type { SessionStore } from "${SDK_PACKAGE_NAME}";`,
      "export const schema = z.string();",
      "export type StoreRef = SessionStore;",
      'export const h = () => createHash("sha256").update("ok").digest("hex");',
    ].join("\n");
    const reader = overlayMemoized({
      [goodHelper]: typeOnlySrc,
      [serverComment]: "// historical note: see s10-session-resume-spike results\nexport const ok = true;\n",
    });

    const scan1 = runQuarantineScan(reader, { extraProdFiles: [serverComment] });
    expect(scan1.problems).toEqual([]);

    const scan2 = runSpikeHygieneScan(reader, { extraSpikeFiles: [goodHelper] });
    expect(scan2.problems).toEqual([]);
  });
});
