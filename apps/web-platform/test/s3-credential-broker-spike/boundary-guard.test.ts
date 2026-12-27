/**
 * Stage 0 Spike S3 (#9845, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production-Leakage
 * Boundary Guard.
 *
 * Enforces:
 *   - Scan 1 (Quarantine): Zero files in `PRODUCTION_TREES`, `PRODUCTION_FILES`, `proxy.ts`, or
 *     non-spike `test/` files import `test/s3-credential-broker-spike/`.
 *   - Scan 2 (Spike dependency hygiene): Dynamically enumerates `codeTree(APP_ROOT, SPIKE_DIR)`
 *     so any newly added spike file is automatically audited. Zero modules inside
 *     `test/s3-credential-broker-spike/` import any production `server/`/`lib/` module or any
 *     other spike directory (`gvisor-canary-spike`, `kata-canary-spike`, `remote-query-spike`).
 *     Allowed packages: Node built-ins + `zod/v4` (plus `vitest` and `test/approval/source-scan.ts`
 *     strictly inside `*.test.ts`).
 *   - Anti-vacuity floors (`scannedCount < 50`, `checkedCount < 8`).
 *   - 5-row Mutation Matrix (4 RED + 1 compliant must-PASS).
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

const SPIKE_DIR = "test/s3-credential-broker-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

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
  "node:tls",
  "node:url",
  "node:zlib",
  "zod/v4",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|\brequire\b(?!\s*\()|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|\bnew\s+Function\b|\beval\s*\(|\bvi\s*(?:\.\s*(?:do)?[Mm]ock\b|\[\s*["'`](?:import(?:Actual|Mock)|(?:do)?[Mm]ock)["'`]\s*\])|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob/;

const IMPORT_META_GLOB_RE =
  /\bimport\b[\s\S]*?\.\s*meta\b[\s\S]*?(?:\.\s*glob(?:Eager)?\b|\[\s*["'`]glob(?:Eager)?["'`])/;

const scan1FileCache = new Map<string, { src: string; problems: string[] }>();
const scan2FileCache = new Map<string, { src: string; problems: string[] }>();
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
  if (effective.includes("s3-credential-broker-spike")) return true;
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

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s3-credential-broker-spike");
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
    (strippedDecoded.includes("s3-credential-broker-spike") && EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s3-credential-broker-spike")) {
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
      `S3 Guard 1 vacuity failure: Scan 1 inspected only ${scannedCount} files (minimum floor: ${MIN_PROD_FILES_FLOOR})`,
    );
  }

  return { scannedCount, problems };
}

function runSpikeHygieneScan(
  reader: SourceReader,
  opts: Pick<BoundaryAuditOptions, "extraSpikeFiles" | "spikeFilesOverride"> = {},
): { readonly checkedCount: number; readonly problems: readonly string[] } {
  const seedSpikeFiles = opts.spikeFilesOverride
    ? [...opts.spikeFilesOverride]
    : [...getDefaultSpikeFiles(), ...(opts.extraSpikeFiles ?? [])];

  const nonTestSpikeFiles = seedSpikeFiles.filter((f) => !f.endsWith(".test.ts"));
  const closure = importClosure(nonTestSpikeFiles, reader, {
    types: true,
    stopAt: (file) => !path.posix.normalize(file).startsWith(SPIKE_PREFIX),
  });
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
    if (!normFile.startsWith(SPIKE_PREFIX) || normFile.startsWith("..") || normFile.startsWith("/")) {
      problems.push(`scan2-unexpected-local: ${file}`);
      continue;
    }

    const cached = scan2FileCache.get(file);
    if (cached !== undefined && cached.src === src) {
      for (const p of cached.problems) problems.push(p);
      continue;
    }

    const fileProblems: string[] = [];
    const isTestFile = normFile.endsWith(".test.ts");

    if (normFile !== SELF_GUARD_FILE && EVASIVE_LOADER_RE.test(decodeJsEscapes(src))) {
      const strippedDecoded = decodeJsEscapes(stripComments(src, file));
      if (EVASIVE_LOADER_RE.test(strippedDecoded)) {
        fileProblems.push(`scan2-evasive-loader: ${file}`);
      }
    }

    for (const edge of moduleEdges(src, file)) {
      if (edge.spec === null) {
        fileProblems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      if (edge.glob) {
        fileProblems.push(`scan2-disallowed-glob: ${file} (${edge.spec})`);
        continue;
      }
      // Normalize @/ and relative specifiers explicitly so @/test/s3-credential-broker-spike/../<other> cannot bypass Scan 2.
      const normalizedSpecTarget = normalizeAliasOrRelative(normFile, decodeJsEscapes(edge.spec));
      const resolved = resolveModuleFile(file, edge.spec, reader);
      if (resolved === null) {
        const pkgAllowed =
          SPIKE_ALLOWED_RUNTIME_PACKAGES.has(edge.spec) ||
          (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(edge.spec));
        if (!pkgAllowed) {
          fileProblems.push(`scan2-forbidden-package: ${file} imports ${edge.spec}`);
        }
      } else if (resolved === undefined) {
        fileProblems.push(`scan2-unresolved-spec: ${file} -> ${edge.spec}`);
      } else {
        const normResolved = path.posix.normalize(resolved);
        const normTarget = normalizedSpecTarget ?? normResolved;
        const localAllowed =
          (normResolved.startsWith(SPIKE_PREFIX) &&
            !normResolved.startsWith("..") &&
            !normResolved.startsWith("/") &&
            normTarget.startsWith(SPIKE_PREFIX) &&
            !normTarget.startsWith("..") &&
            !normTarget.startsWith("/")) ||
          (isTestFile && normResolved === SOURCE_SCAN_HELPER);
        if (!localAllowed) {
          fileProblems.push(`scan2-forbidden-module: ${file} -> ${normResolved}`);
        }
      }
    }

    scan2FileCache.set(file, { src, problems: fileProblems });
    for (const p of fileProblems) problems.push(p);
  }

  if (checkedCount < MIN_SPIKE_FILES_FLOOR) {
    throw new Error(
      `S3 Guard 1 vacuity failure: Scan 2 inspected only ${checkedCount} spike files (minimum floor: ${MIN_SPIKE_FILES_FLOOR})`,
    );
  }

  return { checkedCount, problems };
}

function runS3BoundaryAudit(reader: SourceReader, opts: BoundaryAuditOptions = {}) {
  const scan1 = runQuarantineScan(reader, opts);
  const scan2 = runSpikeHygieneScan(reader, opts);
  return {
    scannedProdCount: scan1.scannedCount,
    checkedSpikeCount: scan2.checkedCount,
    problems: [...scan1.problems, ...scan2.problems],
  };
}

describe("S3 Guard 1 — Quarantine & Zero-Production-Leakage Boundary Guard", () => {
  it("Scan 1 & Scan 2: zero production leakage and zero forbidden/cross-spike imports", () => {
    const result = runS3BoundaryAudit(memoizedDiskReader);
    expect(result.scannedProdCount).toBeGreaterThanOrEqual(100);
    expect(result.checkedSpikeCount).toBeGreaterThanOrEqual(10);
    expect(result.problems).toEqual([]);
  });

  it("Mutation 1 (RED): production or sibling test importing s3-credential-broker-spike (static, alias, re-export, dynamic, require, vi.mock) fails Scan 1", () => {
    const prodLeak = overlayMemoized({
      "server/z-s3-prod-leak.ts":
        'import { startAnthropicModelBroker } from "../test/s3-credential-broker-spike/model-broker";\nexport const fn = startAnthropicModelBroker;\n',
    });
    expect(
      runQuarantineScan(prodLeak, { extraProdFiles: ["server/z-s3-prod-leak.ts"] }).problems.some(
        (p) => p.includes("scan1-prod-leak") && p.includes("server/z-s3-prod-leak.ts"),
      ),
    ).toBe(true);

    const aliasLeak = overlayMemoized({
      "server/z-s3-alias-leak.ts":
        'export * from "@/server/../test/s3-credential-broker-spike/runsc-pin";\n',
    });
    expect(
      runQuarantineScan(aliasLeak, { extraProdFiles: ["server/z-s3-alias-leak.ts"] }).problems.some(
        (p) => p.includes("scan1-prod-leak") && p.includes("server/z-s3-alias-leak.ts"),
      ),
    ).toBe(true);

    const siblingDynLeak = overlayMemoized({
      "test/z-s3-sibling-leak.test.ts":
        'export const p = () => import("./s3-credential-broker-spike/model-broker");\n',
    });
    expect(
      runQuarantineScan(siblingDynLeak, { extraProdFiles: ["test/z-s3-sibling-leak.test.ts"] }).problems.some(
        (p) => p.includes("scan1-prod-leak") && p.includes("test/z-s3-sibling-leak.test.ts"),
      ),
    ).toBe(true);

    const mockLeak = overlayMemoized({
      "test/z-s3-mock-leak.test.ts":
        'vi.mock("./s3-credential-broker-spike/model-broker");\n',
    });
    expect(
      runQuarantineScan(mockLeak, { extraProdFiles: ["test/z-s3-mock-leak.test.ts"] }).problems.some(
        (p) => p.includes("scan1-evasive-prod-leak") && p.includes("test/z-s3-mock-leak.test.ts"),
      ),
    ).toBe(true);
  });

  it("Mutation 2 (RED): importing production server/lib or Supabase inside S3 spike fails Scan 2", () => {
    const modelRelayMut = overlayMemoized({
      "test/s3-credential-broker-spike/model-broker.ts":
        'import { startModelRelay } from "@/server/model-relay";\nexport const x = startModelRelay;\n',
    });
    expect(
      runSpikeHygieneScan(modelRelayMut).problems.some((p) => p.includes("server/model-relay")),
    ).toBe(true);

    const supabaseMut = overlayMemoized({
      "test/s3-credential-broker-spike/jwt-refresh-broker.ts":
        'import { mintFounderJwt } from "@/lib/supabase/tenant";\nexport const x = mintFounderJwt;\n',
    });
    expect(
      runSpikeHygieneScan(supabaseMut).problems.some((p) => p.includes("lib/supabase/tenant")),
    ).toBe(true);

    const aliasTraversalProdMut = overlayMemoized({
      "test/s3-credential-broker-spike/model-broker.ts":
        'import { startModelRelay } from "@/test/s3-credential-broker-spike/../../server/model-relay";\nexport const x = startModelRelay;\n',
    });
    expect(
      runSpikeHygieneScan(aliasTraversalProdMut).problems.some((p) =>
        p.includes("scan2-forbidden-module") || p.includes("scan2-unexpected-local"),
      ),
    ).toBe(true);
  });

  it("Mutation 3 (RED): cross-spike import (relative or @/ traversal) or evasive loader fails Scan 2", () => {
    const siblingS1a = `${"gvisor"}-canary-spike`;
    const crossSpike = overlayMemoized({
      "test/s3-credential-broker-spike/runsc-pin.ts":
        `import { RUNSC_PIN } from "../${siblingS1a}/runsc-pin";\nexport const p = RUNSC_PIN;\n`,
    });
    expect(
      runSpikeHygieneScan(crossSpike).problems.some((p) => p.includes(siblingS1a)),
    ).toBe(true);

    const aliasTraversalCrossSpike = overlayMemoized({
      "test/s3-credential-broker-spike/runsc-pin.ts":
        `import { RUNSC_PIN } from "@/test/s3-credential-broker-spike/../${siblingS1a}/runsc-pin";\nexport const p = RUNSC_PIN;\n`,
    });
    expect(
      runSpikeHygieneScan(aliasTraversalCrossSpike).problems.some((p) => p.includes(siblingS1a)),
    ).toBe(true);

    const evasive = overlayMemoized({
      "test/s3-credential-broker-spike/model-broker.ts":
        'export const mod = process?.getBuiltinModule?.("node:module");\n',
    });
    expect(
      runSpikeHygieneScan(evasive).problems.some((p) => p.includes("scan2-evasive-loader")),
    ).toBe(true);
  });

  it("Mutation 4 (RED): vacuity guard throws when prod or spike file lists drop below floor", () => {
    expect(() =>
      runS3BoundaryAudit(memoizedDiskReader, { prodFilesOverride: [] }),
    ).toThrow(/vacuity failure/);
    expect(() =>
      runS3BoundaryAudit(memoizedDiskReader, { spikeFilesOverride: [] }),
    ).toThrow(/vacuity failure/);
  });

  it("Mutation 5 (PASS): compliant helper and comment-only prod mention pass cleanly", () => {
    const compliant = overlayMemoized({
      "test/s3-credential-broker-spike/extra-helper.ts":
        'import crypto from "node:crypto";\nexport const ok = Boolean(crypto);\n',
      "server/z-s3-comment-only.ts":
        "// Stage 0 s3-credential-broker-spike is quarantined.\nexport const ok = true;\n",
    });
    const res = runS3BoundaryAudit(compliant, {
      extraProdFiles: ["server/z-s3-comment-only.ts"],
      extraSpikeFiles: ["test/s3-credential-broker-spike/extra-helper.ts"],
    });
    expect(res.problems).toEqual([]);
  });
});
