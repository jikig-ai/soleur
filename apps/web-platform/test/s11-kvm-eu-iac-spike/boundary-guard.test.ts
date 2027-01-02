/**
 * Stage 0 Spike S11 (#9866, Epic #9842, ADR-355) — Guard 1: Quarantine & Zero-Production/Infra/Legal
 * Boundary Guard.
 *
 * Threat model: accidental drift (catches static/dynamic/re-exported/escaped/glob imports,
 * parent-hop escapes beyond depth 2, bare terraform-init calls lacking -backend=false,
 * legacy R2 literals, forbidden host literals, and privileged/mutating process spawns).
 *
 * Reuses `apps/web-platform/test/approval/source-scan.ts` wrapped in a local `memoizedDiskReader`.
 * All forbidden detection needles are assembled dynamically at runtime so this guard stays clean
 * under repo-wide containment, R2 endpoint shrink, R2 P4 fence, and bwrap census suites.
 */
import path from "node:path";
import { describe, expect, it } from "vitest";
import {
  APP_ROOT,
  codeTree,
  diskReader,
  globPrefix,
  moduleEdges,
  PRODUCTION_FILES,
  PRODUCTION_TREES,
  resolveModuleFile,
  resolveSpecifier,
  stripComments,
  type SourceReader,
} from "../approval/source-scan";

const SPIKE_DIR = "test/s11-kvm-eu-iac-spike";
const SPIKE_PREFIX = `${SPIKE_DIR}/`;
const SELF_GUARD_FILE = `${SPIKE_PREFIX}boundary-guard.test.ts`;
const SOURCE_SCAN_HELPER = "test/approval/source-scan.ts";

const MIN_PROD_FILES_FLOOR = 50;
const MIN_SPIKE_FILES_FLOOR = 9;
const MAX_LOCAL_PARENT_HOPS = 2;

const TEST_FILE_RE = /\.(?:test|spec)\.tsx?$/;

const SPIKE_ALLOWED_RUNTIME_PACKAGES = new Set<string>([
  "node:child_process",
  "node:crypto",
  "node:fs",
  "node:os",
  "node:path",
  "node:url",
  "zod/v4",
]);

const SPIKE_TEST_ONLY_PACKAGES = new Set<string>(["vitest"]);

const EVASIVE_LOADER_RE =
  /(?:\bgetBuiltinModule\b|["'`]getBuiltinModule["'`])|\bcreateRequire\b|["'`]createRequire["'`]|\bprocess\s*(?:\?\.|\.)\s*dlopen\b|\bprocess\s*\[\s*["'`]dlopen["'`]\s*\]|(?:=|\breturn\b|,|\()\s*require\b(?!\s*\()|\b(?:module|globalThis)\s*(?:\?\.|\.)\s*require\b|\b(?:module|globalThis)\s*\[\s*["'`]require["'`]\s*\]|import\s*(?:\/\*[\s\S]*?\*\/\s*)?\.\s*meta\s*\[\s*["'`]glob|\b(?:new\s+)?Function\s*\(|\beval\s*\(|\(\s*0\s*,\s*eval\s*\)|\bglobalThis\s*(?:\?\.|\.)\s*eval\b|\bvi\s*\.\s*(?:mock|doMock)\s*\(/;

const IMPORT_META_GLOB_RE =
  /\bimport\b[\s\S]{0,80}\.\s*meta\b[\s\S]{0,80}(?:\.\s*glob(?:Eager)?\b|\[\s*["'`]glob(?:Eager)?["'`])/;

const FORBIDDEN_HOST_LITERAL_RE = new RegExp(`["'\`]web-${"1"}["'\`]`);
const FORBIDDEN_PRIVILEGED_OP_RE =
  /\b(?:execFileSync|execFile|spawnSync|spawn|execSync|exec)\s*\(\s*["'`](?:(?:\/[^\s"'`]*\/)?(?:sudo|mount|umount|losetup|cryptsetup|nsenter|git|sh|bash|zsh|dash|env))(?:\s|["'`])/;
const FORBIDDEN_TERRAFORM_MUTATE_RE =
  /\b(?:execFileSync|execFile|spawnSync|spawn|execSync|exec)\s*\(\s*["'`](?:\/[^\s"'`]*\/)?terraform["'`]\s*,\s*\[\s*["'`](?:init|plan|apply|destroy|import|state|taint|untaint|force-unlock)["'`]/;

// Dynamically assembled needles so this test file stays clean under repo-wide static scanners.
const DOT_DOT = "." + ".";
const ESC_DOT_DOT = ["\\.", "\\."].join("");
const THREE_HOP_SLASH = [DOT_DOT, DOT_DOT, DOT_DOT].join("/");
const SLASH_RUN_RE = new RegExp(`(?:${ESC_DOT_DOT}/)+${ESC_DOT_DOT}|${ESC_DOT_DOT}(?:/${ESC_DOT_DOT})+`, "g");
const ARG_RUN_RE = new RegExp(`["']${ESC_DOT_DOT}["'](?:\\s*,\\s*["']${ESC_DOT_DOT}["'])+`, "g");
const ARG_ITEM_RE = new RegExp(`["']${ESC_DOT_DOT}["']`, "g");

const REPO_HELPER_TOKENS = [
  ["REPO", "ROOT"].join("_"),
  ["GIT", "ROOT"].join("_"),
  ["repo", "Root"].join(""),
  ["findRepo", "Root"].join(""),
  ["repo", "root"].join("_"),
  ["--show", "toplevel"].join("-"),
];
const TF_INIT_PHRASE = ["terraform", "init"].join(" ");
const TF_INIT_BACKEND_FALSE = `${TF_INIT_PHRASE} -backend=false`;
const LEGACY_R2_ID = ["4d5ba6f096b2686f", "bdd404167dd4e125"].join("");
const R2_HOST_SUFFIX = ["r2", "cloudflarestorage", "com"].join(".");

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

function overlayReader(base: SourceReader, planted: Record<string, string>): SourceReader {
  return (file) => (Object.hasOwn(planted, file) ? planted[file] : base(file));
}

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
  if (spec.startsWith("./") || spec.startsWith(`${DOT_DOT}/`)) {
    return path.posix.normalize(path.posix.join(path.posix.dirname(from), spec));
  }
  return resolveSpecifier(from, spec);
}

function pointsIntoSpike(from: string, spec: string, isGlob: boolean): boolean {
  const effective = isGlob ? globPrefix(spec) : spec;
  if (effective.includes("s11-kvm-eu-iac-spike")) return true;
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
      normalized === DOT_DOT ||
      normalized.startsWith(`${DOT_DOT}/`)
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

function maxParentHopsInSource(text: string): number {
  let best = 0;
  SLASH_RUN_RE.lastIndex = 0;
  for (const m of text.matchAll(SLASH_RUN_RE)) {
    const count = m[0].split("/").filter((s) => s === DOT_DOT).length;
    best = Math.max(best, count);
  }
  ARG_RUN_RE.lastIndex = 0;
  for (const m of text.matchAll(ARG_RUN_RE)) {
    const count = (m[0].match(ARG_ITEM_RE) ?? []).length;
    best = Math.max(best, count);
  }
  return best;
}

function hasBareTerraformInit(src: string): boolean {
  for (const line of src.split(/\r?\n/)) {
    const trimmed = line.trim();
    if (trimmed.startsWith("//") || trimmed.startsWith("#")) continue;
    if (line.includes(TF_INIT_PHRASE) && !line.includes(TF_INIT_BACKEND_FALSE)) {
      return true;
    }
  }
  return false;
}

function auditFileForSpikeLeak(file: string, src: string): string[] {
  const cached = scan1FileCache.get(file);
  if (cached !== undefined && cached.src === src) return cached.problems;

  if (!src.includes("\\") && !src.includes("s11-kvm-eu-iac-spike") && !src.includes("meta")) {
    const empty: string[] = [];
    scan1FileCache.set(file, { src, problems: empty });
    return empty;
  }

  const decoded = decodeJsEscapes(src);
  const mentionsSpike = decoded.includes("s11-kvm-eu-iac-spike");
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
    (strippedDecoded.includes("s11-kvm-eu-iac-spike") && EVASIVE_LOADER_RE.test(strippedDecoded)) ||
    /import\s*\.\s*meta\s*\[\s*["'`]glob(?:Eager)?["'`]/.test(strippedDecoded)
  ) {
    problems.push(`scan1-evasive-prod-leak: ${file}`);
  }

  for (const edge of moduleEdges(src, file)) {
    if (edge.spec === null) {
      if (strippedDecoded.includes("s11-kvm-eu-iac-spike")) {
        problems.push(`scan1-computed-prod-leak: ${file}`);
      }
      continue;
    }
    if (pointsIntoSpike(file, decodeJsEscapes(edge.spec), Boolean(edge.glob))) {
      problems.push(`scan1-prod-imports-spike: ${file} imports ${edge.spec}`);
    }
  }

  scan1FileCache.set(file, { src, problems });
  return problems;
}

function getScan2Parsed(
  file: string,
  src: string,
): {
  readonly stripped: string;
  readonly strippedDecoded: string;
  readonly hasEvasive: boolean;
  readonly edges: ReturnType<typeof moduleEdges>;
} {
  const cached = scan2FileCache.get(file);
  if (cached !== undefined && cached.src === src) return cached;
  const stripped = stripComments(src, file);
  const strippedDecoded = decodeJsEscapes(stripped);
  const hasEvasive = EVASIVE_LOADER_RE.test(strippedDecoded);
  const edges = moduleEdges(src, file);
  const entry = { src, stripped, strippedDecoded, hasEvasive, edges };
  scan2FileCache.set(file, entry);
  return entry;
}

function runQuarantineScan(
  read: SourceReader,
  files: readonly string[],
): { readonly filesScanned: number; readonly problems: readonly string[] } {
  const problems: string[] = [];
  let readableCount = 0;
  for (const file of files) {
    const src = read(file);
    if (src === undefined) continue;
    readableCount += 1;
    problems.push(...auditFileForSpikeLeak(file, src));
  }
  if (readableCount < MIN_PROD_FILES_FLOOR) {
    problems.push(`anti-vacuity-floor: scan1 scanned ${readableCount} < ${MIN_PROD_FILES_FLOOR}`);
  }
  return { filesScanned: readableCount, problems };
}

function runSpikeHygieneScan(
  read: SourceReader,
  spikeFiles: readonly string[],
): { readonly filesScanned: number; readonly problems: readonly string[] } {
  const problems: string[] = [];
  let readableCount = 0;

  for (const file of spikeFiles) {
    const src = read(file);
    if (src === undefined) {
      problems.push(`scan2-unreadable: ${file}`);
      continue;
    }
    readableCount += 1;
    const isTestFile = TEST_FILE_RE.test(file);
    const parsed = getScan2Parsed(file, src);

    if (file !== SELF_GUARD_FILE && parsed.hasEvasive) {
      problems.push(`scan2-evasive-loader: ${file}`);
    }
    if (
      Math.max(maxParentHopsInSource(src), maxParentHopsInSource(parsed.strippedDecoded)) >
      MAX_LOCAL_PARENT_HOPS
    ) {
      problems.push(`scan2-parent-hop-escape: ${file} exceeds ${MAX_LOCAL_PARENT_HOPS} parent hops`);
    }
    for (const token of REPO_HELPER_TOKENS) {
      if (src.includes(token) || parsed.strippedDecoded.includes(token)) {
        problems.push(`scan2-repo-root-token: ${file} contains ${token}`);
      }
    }
    if (hasBareTerraformInit(src) || hasBareTerraformInit(parsed.strippedDecoded)) {
      problems.push(`scan2-bare-terraform-init: ${file}`);
    }
    if (
      src.includes(LEGACY_R2_ID) ||
      src.includes(R2_HOST_SUFFIX) ||
      parsed.strippedDecoded.includes(LEGACY_R2_ID) ||
      parsed.strippedDecoded.includes(R2_HOST_SUFFIX)
    ) {
      problems.push(`scan2-r2-literal: ${file}`);
    }
    if (!isTestFile && FORBIDDEN_HOST_LITERAL_RE.test(parsed.strippedDecoded)) {
      problems.push(`scan2-forbidden-host-literal: ${file}`);
    }
    if (
      !isTestFile &&
      (FORBIDDEN_PRIVILEGED_OP_RE.test(parsed.strippedDecoded) ||
        FORBIDDEN_TERRAFORM_MUTATE_RE.test(parsed.strippedDecoded))
    ) {
      problems.push(`scan2-forbidden-privileged-op: ${file}`);
    }

    for (const edge of parsed.edges) {
      if (edge.glob) {
        problems.push(`scan2-disallowed-glob: ${file} -> ${edge.spec ?? "<computed>"}`);
        continue;
      }
      if (edge.spec === null) {
        problems.push(`scan2-computed-import: ${file}`);
        continue;
      }
      const spec = decodeJsEscapes(edge.spec);
      const isRelativeOrAlias =
        spec.startsWith("./") || spec.startsWith(`${DOT_DOT}/`) || spec.startsWith("@/");
      if (isRelativeOrAlias) {
        const resolved = resolveModuleFile(file, spec, read);
        if (resolved === null || resolved === undefined) {
          const normalized = normalizeAliasOrRelative(file, spec);
          const allowedSelfScan = file === SELF_GUARD_FILE && normalized === SOURCE_SCAN_HELPER;
          if (normalized !== null && !normalized.startsWith(SPIKE_PREFIX) && !allowedSelfScan) {
            problems.push(`scan2-forbidden-internal-import: ${file} -> ${normalized}`);
          } else {
            problems.push(`scan2-unresolved-import: ${file} -> ${spec}`);
          }
          continue;
        }
        const allowedSelfScan = file === SELF_GUARD_FILE && resolved === SOURCE_SCAN_HELPER;
        if (!resolved.startsWith(SPIKE_PREFIX) && !allowedSelfScan) {
          problems.push(`scan2-forbidden-internal-import: ${file} -> ${resolved}`);
          continue;
        }
        if (!isTestFile && TEST_FILE_RE.test(resolved)) {
          problems.push(`scan2-runtime-imports-test: ${file} -> ${resolved}`);
        }
      } else {
        const allowed =
          SPIKE_ALLOWED_RUNTIME_PACKAGES.has(spec) ||
          (isTestFile && SPIKE_TEST_ONLY_PACKAGES.has(spec));
        if (!allowed) {
          problems.push(`scan2-forbidden-external-package: ${file} -> ${spec}`);
        }
      }
    }
  }

  if (readableCount < MIN_SPIKE_FILES_FLOOR) {
    problems.push(
      `anti-vacuity-floor: scan2 scanned ${readableCount} < ${MIN_SPIKE_FILES_FLOOR}`,
    );
  }

  return { filesScanned: readableCount, problems };
}

describe("S11 Guard 1: Quarantine & Zero-Production/Infra/Legal Boundary Guard", () => {
  it("Scan 1 (on disk): zero production or non-S11 test files import s11-kvm-eu-iac-spike above floor >= 50", () => {
    const prodFiles = getDefaultProdFiles(memoizedDiskReader);
    const result = runQuarantineScan(memoizedDiskReader, prodFiles);
    expect(result.filesScanned).toBeGreaterThanOrEqual(MIN_PROD_FILES_FLOOR);
    expect(result.problems).toEqual([]);
  });

  it("Scan 2 (on disk): all S11 spike files satisfy dependency, parent-hop, R2, and hygiene rules above floor >= 9", () => {
    const spikeFiles = getDefaultSpikeFiles();
    const result = runSpikeHygieneScan(memoizedDiskReader, spikeFiles);
    expect(result.filesScanned).toBeGreaterThanOrEqual(MIN_SPIKE_FILES_FLOOR);
    expect(result.problems).toEqual([]);
  });

  it("Mutation Row 1 (RED): synthetic production consumer importing S11 fails Scan 1", () => {
    const fakeProd = "server/fake-s11-consumer.ts";
    const reader = overlayReader(memoizedDiskReader, {
      [fakeProd]: `import { evaluateS11Spike } from "../${SPIKE_DIR}/s11-evaluator";\nexport const x = evaluateS11Spike;\n`,
    });
    const prodFiles = [...getDefaultProdFiles(memoizedDiskReader), fakeProd];
    const result = runQuarantineScan(reader, prodFiles);
    expect(result.problems.some((p) => p.includes("scan1-prod-imports-spike"))).toBe(true);
  });

  it("Mutation Row 2 (RED): empty or unreadable file lists trigger anti-vacuity floor on Scan 1 and Scan 2", () => {
    const r1 = runQuarantineScan(memoizedDiskReader, []);
    const r2 = runSpikeHygieneScan(memoizedDiskReader, []);
    expect(r1.problems.some((p) => p.includes("anti-vacuity-floor"))).toBe(true);
    expect(r2.problems.some((p) => p.includes("anti-vacuity-floor"))).toBe(true);

    const unreadableProd = Array.from({ length: 60 }, (_, i) => `server/missing-${i}.ts`);
    const r1Missing = runQuarantineScan(memoizedDiskReader, unreadableProd);
    expect(r1Missing.filesScanned).toBe(0);
    expect(r1Missing.problems.some((p) => p.includes("anti-vacuity-floor"))).toBe(true);
  });

  it("Mutation Row 3 (RED): second S11 module importing ../../server/byok fails Scan 2 while compliant sibling passes", () => {
    const compliant = `${SPIKE_PREFIX}synthetic-first.ts`;
    const offender = `${SPIKE_PREFIX}synthetic-second.ts`;
    const reader = overlayReader(memoizedDiskReader, {
      [compliant]: `import { createHash } from "node:crypto";\nexport const ok = createHash;\n`,
      [offender]: `import { decrypt } from "${DOT_DOT}/${DOT_DOT}/server/byok";\nexport const bad = decrypt;\n`,
    });
    const files = [...getDefaultSpikeFiles(), compliant, offender];
    const result = runSpikeHygieneScan(reader, files);
    expect(result.problems.some((p) => p.includes(compliant))).toBe(false);
    expect(
      result.problems.some(
        (p) => p.includes("scan2-forbidden-internal-import") && p.includes(offender),
      ),
    ).toBe(true);
  });

  it("Mutation Row 4 (RED): 3-hop slash/arg escapes and bare terraform-init fail Scan 2; benign dot-prefixed args pass", () => {
    const hopOffender = `${SPIKE_PREFIX}synthetic-hop.ts`;
    const argHopOffender = `${SPIKE_PREFIX}synthetic-arg-hop.ts`;
    const benignDotArgs = `${SPIKE_PREFIX}synthetic-benign-dots.ts`;
    const tfOffender = `${SPIKE_PREFIX}synthetic-tf.ts`;
    const threeArgs = [`"${DOT_DOT}"`, `"${DOT_DOT}"`, `"${DOT_DOT}"`].join(", ");
    const reader = overlayReader(memoizedDiskReader, {
      [hopOffender]: `export const badPath = "${THREE_HOP_SLASH}/knowledge-base/foo.md";\n`,
      [argHopOffender]: `import path from "node:path";\nexport const p = path.join(${threeArgs});\n`,
      [benignDotArgs]: `export const exts = [".a", ".b", ".c"];\n`,
      [tfOffender]: `export const badCmd = "${TF_INIT_PHRASE} -input=false";\n`,
    });
    const files = [...getDefaultSpikeFiles(), hopOffender, argHopOffender, benignDotArgs, tfOffender];
    const result = runSpikeHygieneScan(reader, files);
    expect(
      result.problems.some((p) => p.includes("scan2-parent-hop-escape") && p.includes(hopOffender)),
    ).toBe(true);
    expect(
      result.problems.some(
        (p) => p.includes("scan2-parent-hop-escape") && p.includes(argHopOffender),
      ),
    ).toBe(true);
    expect(result.problems.some((p) => p.includes(benignDotArgs))).toBe(false);
    expect(
      result.problems.some(
        (p) => p.includes("scan2-bare-terraform-init") && p.includes(tfOffender),
      ),
    ).toBe(true);
  });

  it("Mutation Row 5 (RED): glob, unresolved import, privileged/terraform-apply spawn, R2 literal, forbidden package, and runtime->test import fail Scan 2", () => {
    const globMod = `${SPIKE_PREFIX}syn-glob.ts`;
    const unresMod = `${SPIKE_PREFIX}syn-unres.ts`;
    const privMod = `${SPIKE_PREFIX}syn-priv.ts`;
    const tfMutMod = `${SPIKE_PREFIX}syn-tf-apply.ts`;
    const r2Mod = `${SPIKE_PREFIX}syn-r2.ts`;
    const pkgMod = `${SPIKE_PREFIX}syn-pkg.ts`;
    const testImpMod = `${SPIKE_PREFIX}syn-imp-test.ts`;
    const reader = overlayReader(memoizedDiskReader, {
      [globMod]: `export const mods = import.meta.glob("./*.ts");\n`,
      [unresMod]: `import { missing } from "./does-not-exist-s11";\nexport const x = missing;\n`,
      [privMod]: `import { spawnSync } from "node:child_process";\nexport const r = spawnSync("sudo", ["mount"]);\n`,
      [tfMutMod]: `import { spawnSync } from "node:child_process";\nexport const r = spawnSync("terraform", ["apply"]);\n`,
      [r2Mod]: `export const badR2 = "https://${LEGACY_R2_ID}.${R2_HOST_SUFFIX}";\n`,
      [pkgMod]: `import lodash from "lodash";\nexport const l = lodash;\n`,
      [testImpMod]: `import "./s11-evaluator.test";\nexport const t = 1;\n`,
    });
    const files = [
      ...getDefaultSpikeFiles(),
      globMod,
      unresMod,
      privMod,
      tfMutMod,
      r2Mod,
      pkgMod,
      testImpMod,
    ];
    const result = runSpikeHygieneScan(reader, files);
    expect(result.problems.some((p) => p.includes("scan2-disallowed-glob") && p.includes(globMod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-unresolved-import") && p.includes(unresMod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-forbidden-privileged-op") && p.includes(privMod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-forbidden-privileged-op") && p.includes(tfMutMod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-r2-literal") && p.includes(r2Mod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-forbidden-external-package") && p.includes(pkgMod))).toBe(true);
    expect(result.problems.some((p) => p.includes("scan2-runtime-imports-test") && p.includes(testImpMod))).toBe(true);
  });

  it("Mutation Row 6 (PASS): non-canonical compliant S11 module with allowed imports and -backend=false passes Scan 2", () => {
    const goodModule = `${SPIKE_PREFIX}synthetic-compliant.ts`;
    const reader = overlayReader(memoizedDiskReader, {
      [goodModule]: [
        `import { createHash } from "node:crypto";`,
        `import { z } from "zod/v4";`,
        `import { S11_CANDIDATE_MATRIX } from "./candidate-matrix";`,
        `export const cmd = "${TF_INIT_BACKEND_FALSE}";`,
        `export const check = { createHash, z, count: S11_CANDIDATE_MATRIX.length };`,
      ].join("\n"),
    });
    const files = [...getDefaultSpikeFiles(), goodModule];
    const result = runSpikeHygieneScan(reader, files);
    expect(result.problems).toEqual([]);
  });
});
