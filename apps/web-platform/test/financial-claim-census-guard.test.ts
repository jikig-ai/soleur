// Guard 1 — Repo-wide §5A/§5B financial-claim census regression guard (#14514 / OD-08).
//
// PROPERTY. No active file across public docs (`plugins/soleur/docs/**`), canonical legal
// docs (`docs/legal/**`), active strategy/brand/sales/finance/legal/design KB roots
// (`knowledge-base/{marketing,sales,product,overview,finance,legal}/**`,
// `knowledge-base/engineering/architecture/domain-model.md`, and active `.pen` files),
// or live-app UI/disclosure/email modules (`apps/web-platform/{app,components,lib/legal,supabase/templates}/**`)
// introduces an unqualified "hard cap" / "hard monthly spend cap" / "hard monthly spend limit",
// "never above the monthly limit" / "We never: Spend over the limit you set",
// "no/zero automatic overage", "no/zero surprise overage", "stops in-flight billing within one turn" /
// "billed back to you within one turn", "no middle layer", "match to the cent",
// `monthly_hard_cap(_usd)`, or stale "$2.00" leader-loop spawn ceiling claim.
//
// ASSEMBLY. Registered in `apps/web-platform/test/repo-wide-suites.ts` (enforced by
// `test/repo-wide-containment.test.ts`), so this suite runs ALWAYS on every PR including
// docs-only and KB-only diffs. Companion built-HTML/JSON-LD guard lives in
// `plugins/soleur/test/segment-b-positioning-guard.test.ts`.

import { describe, expect, it } from "vitest";
import {
  closeSync,
  constants as fsConstants,
  fstatSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  openSync,
  readdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { extname, join, relative, resolve, sep } from "node:path";

const REPO_ROOT = resolve(__dirname, "../../..");
const BLOG_CUTOFF = "2026-12-13";

export interface FinancialClaimRule {
  readonly id: string;
  readonly re: RegExp;
  readonly sampleOffender: string;
  /** True ONLY for positive-polarity noun-phrase rules (e.g. "hard cap") that can legitimately appear immediately after "not a" / "rather than a". */
  readonly descriptivelyNegatable?: boolean;
  readonly scopedPaths?: readonly string[];
}

export const OD08_BANNED_CLAIM_RULES: readonly FinancialClaimRule[] = [
  {
    id: "od08-hard-cap",
    re: /\bhard\s+(?:(?:monthly|daily|hourly|spend(?:ing)?|billing|cost|budget)\s+){0,2}caps?\b|\bhard\s+(?:monthly\s+)?spend(?:ing)?\s+limits?\b|\b(?:monthly|spend(?:ing)?|billing)\s+hard-caps?\b/i,
    sampleOffender: "You set a monthly hard cap on spend.",
    descriptivelyNegatable: true,
  },
  {
    id: "od08-never-above-monthly-limit",
    re: /\bnever\s+above\s+the\s+monthly\s+limit\b|\b(?:we\s+never(?:\s*:\s*|\s+))?spend\s+over\s+the\s+(?:monthly\s+)?limit\s+you\s+set\b/i,
    sampleOffender: "We are never above the monthly limit you configure.",
  },
  {
    id: "od08-no-automatic-overage",
    re: /\b(?:no|zero)\s+automatic\s+overages?\b/i,
    sampleOffender: "Every workspace includes no automatic overage on AI usage.",
  },
  {
    id: "od08-no-surprise-overage",
    re: /\b(?:no|zero)\s+surprise\s+overages?\b/i,
    sampleOffender: "Budget enforcement guarantees no surprise overages.",
  },
  {
    id: "od08-stops-in-flight-billing",
    re: /\bstops?\s+(?:any\s+)?in-flight\s+(?:run['’]s\s+)?billing\s+within\s+one\s+turn\b|\bbilled\s+back\s+to\s+you\s+within\s+one\s+turn\b/i,
    sampleOffender: "Withdrawal stops in-flight billing within one turn.",
  },
  {
    id: "od08-no-middle-layer",
    re: /\bno\s+middle\s+layer\b/i,
    sampleOffender: "There is no middle layer between you and the provider.",
  },
  {
    id: "od08-match-to-the-cent",
    re: /\bmatch\s+to\s+the\s+cent\b/i,
    sampleOffender: "Recorded spend and provider invoices match to the cent.",
  },
  {
    id: "od08-monthly-hard-cap-field",
    re: /\bmonthly_hard_cap(?:_usd)?\b/i,
    sampleOffender: "Contract exposes monthly_hard_cap_usd to the client.",
  },
  {
    id: "od08-stale-200-spawn-ceiling",
    re: /\$2\.00\b/,
    sampleOffender: "Per-spawn safety ceiling is $2.00 per run.",
    scopedPaths: [
      "apps/web-platform/components/dashboard/failure-reason-copy.ts",
      "knowledge-base/legal/art-22-assessments/PA-22.md",
      "knowledge-base/legal/data-processing-agreements/anthropic.md",
    ],
  },
];

// Precompiled global regex cache keyed by rule.re — avoids per-line RegExp compilation
// and eliminates non-literal RegExp construction inside loops.
const GLOBAL_RE_CACHE = new WeakMap<RegExp, RegExp>();
function globalRegexFor(re: RegExp): RegExp {
  let cached = GLOBAL_RE_CACHE.get(re);
  if (!cached) {
    const flags = re.flags.includes("g") ? re.flags : `${re.flags}g`;
    cached = new RegExp(re.source, flags);
    GLOBAL_RE_CACHE.set(re, cached);
  }
  return cached;
}

// Pre-warm cache for all default rules at module load.
for (const rule of OD08_BANNED_CLAIM_RULES) {
  globalRegexFor(rule.re);
}

export interface ScanRoot {
  readonly id: string;
  readonly relPath: string;
  readonly extensions: readonly string[];
  readonly singleFile?: boolean;
}

export const ACTIVE_SCAN_ROOTS: readonly ScanRoot[] = [
  { id: "public-docs", relPath: "plugins/soleur/docs", extensions: [".njk", ".md"] },
  { id: "canonical-legal", relPath: "docs/legal", extensions: [".md"] },
  { id: "kb-marketing", relPath: "knowledge-base/marketing", extensions: [".md"] },
  { id: "kb-sales", relPath: "knowledge-base/sales", extensions: [".md"] },
  { id: "kb-product", relPath: "knowledge-base/product", extensions: [".md", ".pen"] },
  { id: "kb-overview", relPath: "knowledge-base/overview", extensions: [".md"] },
  { id: "kb-finance", relPath: "knowledge-base/finance", extensions: [".md"] },
  { id: "kb-legal", relPath: "knowledge-base/legal", extensions: [".md"] },
  {
    id: "domain-model",
    relPath: "knowledge-base/engineering/architecture/domain-model.md",
    extensions: [".md"],
    singleFile: true,
  },
  { id: "webapp-app", relPath: "apps/web-platform/app", extensions: [".ts", ".tsx"] },
  { id: "webapp-components", relPath: "apps/web-platform/components", extensions: [".ts", ".tsx"] },
  { id: "webapp-legal-lib", relPath: "apps/web-platform/lib/legal", extensions: [".ts", ".tsx"] },
  { id: "webapp-email-templates", relPath: "apps/web-platform/supabase/templates", extensions: [".html"] },
];

// Excluded immutable archival/historical/published-social records and server API handlers:
// - `knowledge-base/marketing/distribution-content/` holds dated historical social posts (`status: published`)
//   already covered for post-cutoff scheduling by `segment-b-positioning-guard.test.ts` (`scanDistribution`).
// - `apps/web-platform/app/api/` holds server route handlers (no rendered page JSX; covered by `lib/legal`).
const EXCLUDED_PATH_PATTERNS: readonly RegExp[] = [
  /(?:^|\/)archive\//,
  /(?:^|\/)_site\//,
  /(?:^|\/)node_modules\//,
  /^knowledge-base\/legal\/audits\//,
  /^knowledge-base\/marketing\/(?:audits|distribution-content|copy)\//,
  /^knowledge-base\/product\/design\/hosted-opencode\//,
  /^apps\/web-platform\/app\/api\//,
];

const LEGAL_LAST_UPDATED_FILES = /^(?:docs\/legal|plugins\/soleur\/docs\/pages\/legal)\/[^/]+\.md$/;

// Explicit internal policy/specification files that legitimately quote banned phrases
// in "Never promise '...'" rules. Customer-facing docs/legal/*, plugins/soleur/docs/*,
// and apps/web-platform/* are NEVER eligible for meta-policy prohibition exemption.
const POLICY_PROHIBITION_FILES = new Set<string>([
  "knowledge-base/marketing/brand-guide.md",
  "knowledge-base/marketing/content-strategy.md",
  "knowledge-base/product/design/icp-realignment/designer-alignment-pack.md",
]);

const POLICY_PROHIBITION_RE =
  /\b(?:never\s+(?:promise|claim|say|use|write|state)|do\s+not\s+(?:promise|claim|say|use|write)|prohibit(?:ed)?|banned\s+claims?)\b/i;

// Strictly descriptive noun-phrase negation immediately before a positive-polarity rule
// (e.g. "not a hard spending cap", "**not** a hard billing cap", "(no hard billing cap)",
// "never a hard billing cap", "rather than a preventative hard spending cap").
// Never crosses commas, colons, semicolons, or dashes.
const DESCRIPTIVE_NEGATION_RE =
  /\b(?:not|no|never|rather\s+than)[*_]{0,2}\s+(?:a\s+|an\s+|any\s+)?(?:(?:preventative|unqualified|provider-side|provider)\s+){0,2}$/i;

const RAISED_FROM_200_RE = /\braised\s+from\s+`?\$2\.00(?:`|(?=\b|\W))/i;

const LOOKBACK_WINDOW = 512;

/**
 * Strip append-only `Previous: ...` changelog history STRICTLY inside the `**Last Updated:**`
 * header paragraph of canonical/mirror legal markdown files (never strips body prose or the
 * current top-level amendment note before `Previous:`).
 */
export function stripLegalLastUpdatedHistoryLine(line: string): string {
  if (!/^\*\*Last Updated:\*\*/.test(line)) return line;
  const prevIdx = line.search(/\bPrevious:\s/);
  if (prevIdx === -1) return line;
  return line.slice(0, prevIdx).trimEnd();
}

/**
 * Check whether the specific match at `matchIndex` on `text` sits inside:
 * (1) an explicit meta-policy prohibition clause inside an allowlisted internal policy doc
 *     (`allowPolicyProhibition === true`, e.g., `brand-guide.md`), OR
 * (2) for `descriptivelyNegatable` positive-polarity rules ONLY, an immediate descriptive
 *     negation directly governing the noun phrase (e.g., "not a hard spending cap",
 *     "rather than a preventative hard spending cap").
 */
export function isClauseNegatedOrProhibited(
  text: string,
  matchIndex: number,
  descriptivelyNegatable = false,
  allowPolicyProhibition = false,
): boolean {
  const windowStart = Math.max(0, matchIndex - LOOKBACK_WINDOW);
  const before = text.slice(windowStart, matchIndex);
  const clauseStart = Math.max(
    before.lastIndexOf("."),
    before.lastIndexOf(";"),
    before.lastIndexOf("\n"),
  );
  const clause = before.slice(clauseStart + 1);
  if (allowPolicyProhibition && POLICY_PROHIBITION_RE.test(clause)) {
    return true;
  }
  if (descriptivelyNegatable && DESCRIPTIVE_NEGATION_RE.test(clause)) {
    return true;
  }
  return false;
}

function isPreCutoffBlogPost(relPath: string, content: string): boolean {
  if (!/^plugins\/soleur\/docs\/blog\/[^/]+\.md$/.test(relPath)) return false;
  const fm = content.match(/^---\r?\n([\s\S]*?)\r?\n---/);
  if (!fm) return false;
  const dateMatch = fm[1].match(/^date:\s*["']?(\d{4}-\d{2}-\d{2})/m);
  if (!dateMatch) return false;
  return dateMatch[1] < BLOG_CUTOFF;
}

export interface Violation {
  readonly file: string;
  readonly line: number;
  readonly rule: string;
  readonly excerpt: string;
}

function scanTextLines(
  normalizedPath: string,
  lines: string[],
  rules: readonly FinancialClaimRule[],
): Violation[] {
  const violations: Violation[] = [];
  const isLegalLastUpdated = LEGAL_LAST_UPDATED_FILES.test(normalizedPath);
  const isTs = normalizedPath.endsWith(".ts") || normalizedPath.endsWith(".tsx");
  const isCompliancePosture = normalizedPath === "knowledge-base/legal/compliance-posture.md";
  const allowPolicyProhibition = POLICY_PROHIBITION_FILES.has(normalizedPath);
  const flaggedRules = new Set<string>();

  // Track cleaned lines for the multi-line/wrapped paragraph pass below.
  const cleanedLines: string[] = new Array(lines.length);

  for (let idx = 0; idx < lines.length; idx++) {
    let line = lines[idx];
    // Intentional conservative `//`-only strip in `.ts`/`.tsx` so non-rendered internal
    // comments (such as concurrency-slot comments) do not false-positive while all JSX
    // text nodes, string literals, and template literals remain scanned.
    if (isTs && /^\s*\/\//.test(line)) {
      cleanedLines[idx] = "";
      continue;
    }
    if (isLegalLastUpdated) {
      line = stripLegalLastUpdatedHistoryLine(line);
    }
    // Append-only compliance-posture historical #4625 row carrying an explicit 2026-12-25
    // CORRECTION marker and its sibling Superseded blockquote are audit history, not live claims.
    if (
      isCompliancePosture &&
      (line.includes("[2026-12-25 CORRECTION (#14514") ||
        line.startsWith("> **Superseded 2026-12-25 (#14514"))
    ) {
      cleanedLines[idx] = "";
      continue;
    }
    cleanedLines[idx] = line;
    const scanLine = isTs && line.includes("+") ? line.replace(/["'`]\s*\+\s*["'`]/g, "") : line;

    for (const rule of rules) {
      const g = globalRegexFor(rule.re);
      g.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = g.exec(scanLine)) !== null) {
        if (
          rule.id === "od08-stale-200-spawn-ceiling" &&
          RAISED_FROM_200_RE.test(scanLine.slice(Math.max(0, m.index - 20), m.index + 10))
        ) {
          continue;
        }
        if (
          isClauseNegatedOrProhibited(
            scanLine,
            m.index,
            rule.descriptivelyNegatable === true,
            allowPolicyProhibition,
          )
        ) {
          continue;
        }
        flaggedRules.add(rule.id);
        violations.push({
          file: normalizedPath,
          line: idx + 1,
          rule: rule.id,
          excerpt: line.trim().slice(0, 180),
        });
        break;
      }
    }
  }

  // Paragraph / wrapped-line & TS string-concatenation pass: catches multi-word claims
  // wrapped across consecutive lines (e.g., 80-col Markdown/JSX `"match\n  to the cent"`
  // or TS `"monthly hard " +\n  "cap"`) or `\n` inside `.pen` JSON content strings.
  const isPen = normalizedPath.endsWith(".pen");
  let paraStart = -1;
  let paraBuf: string[] = [];

  const flushParagraph = (): void => {
    if (paraBuf.length <= 1 && !isPen) {
      paraStart = -1;
      paraBuf = [];
      return;
    }
    let joined = paraBuf.join(" ");
    if (isTs) {
      // Collapse JS/TS string-concat joins (`"foo " + "bar"` -> `"foo bar"`).
      joined = joined.replace(/["'`]\s*\+\s*["'`]/g, "");
    }
    if (isPen) {
      joined = joined.replace(/\\n/g, " ");
    }
    joined = joined.replace(/\s+/g, " ");

    for (const rule of rules) {
      if (flaggedRules.has(rule.id)) continue;
      const g = globalRegexFor(rule.re);
      g.lastIndex = 0;
      let m: RegExpExecArray | null;
      while ((m = g.exec(joined)) !== null) {
        if (
          rule.id === "od08-stale-200-spawn-ceiling" &&
          RAISED_FROM_200_RE.test(joined.slice(Math.max(0, m.index - 20), m.index + 10))
        ) {
          continue;
        }
        if (
          isClauseNegatedOrProhibited(
            joined,
            m.index,
            rule.descriptivelyNegatable === true,
            allowPolicyProhibition,
          )
        ) {
          continue;
        }
        flaggedRules.add(rule.id);
        violations.push({
          file: normalizedPath,
          line: paraStart + 1,
          rule: rule.id,
          excerpt: joined.slice(Math.max(0, m.index - 40), m.index + 140).trim(),
        });
        break;
      }
    }
    paraStart = -1;
    paraBuf = [];
  };

  for (let idx = 0; idx < cleanedLines.length; idx++) {
    const trimmed = cleanedLines[idx].trim();
    if (trimmed === "") {
      if (paraBuf.length > 0) flushParagraph();
    } else {
      if (paraStart === -1) paraStart = idx;
      paraBuf.push(trimmed);
    }
  }
  if (paraBuf.length > 0) flushParagraph();

  return violations;
}

export function scanFinancialClaimsInFile(
  relPath: string,
  rawContent: string,
  rules: readonly FinancialClaimRule[] = OD08_BANNED_CLAIM_RULES,
): Violation[] {
  const normalizedPath = relPath.split("\\").join("/");
  if (isPreCutoffBlogPost(normalizedPath, rawContent)) return [];

  const applicableRules = rules.filter(
    (r) => !r.scopedPaths || r.scopedPaths.includes(normalizedPath),
  );
  if (applicableRules.length === 0) return [];

  // Fast file-level pre-check computed ONCE per file (hoisted outside `.filter`) so
  // ~98% of clean files short-circuit without line splitting or repeated full-file copies.
  const isTs = normalizedPath.endsWith(".ts") || normalizedPath.endsWith(".tsx");
  const isPen = normalizedPath.endsWith(".pen");
  let fastProbe = rawContent;
  if (isTs && fastProbe.includes("+")) {
    fastProbe = fastProbe.replace(/["'`]\s*\+\s*["'`]/g, "");
  }
  if (isPen && fastProbe.includes("\\n")) {
    fastProbe = fastProbe.replace(/\\n/g, " ");
  }
  const foldedProbe = fastProbe.includes("\n")
    ? fastProbe.replace(/\r?\n[ \t]*/g, " ")
    : fastProbe;
  const candidateRules = applicableRules.filter((r) => r.re.test(foldedProbe));
  if (candidateRules.length === 0) return [];

  const text = rawContent.includes("\r") ? rawContent.replace(/\r\n?/g, "\n") : rawContent;
  return scanTextLines(normalizedPath, text.split("\n"), candidateRules);
}

/** Assert no intermediate path segment between `baseRoot` and `relPath` is a symlink. */
function assertNoSymlinkAncestors(baseRoot: string, relPath: string): void {
  const parts = relPath.split("/").filter(Boolean);
  let cur = baseRoot;
  for (const part of parts) {
    cur = join(cur, part);
    const st = lstatSync(cur);
    if (st.isSymbolicLink()) {
      throw new Error(`symlink-disallowed: ${relative(baseRoot, cur).split(sep).join("/")}`);
    }
  }
}

/** Open and read a regular file with `O_NOFOLLOW` + `fstatSync` (closes lstat->open TOCTOU). */
function readRegularFileNoFollow(absPath: string, baseRoot: string): string {
  const fd = openSync(absPath, fsConstants.O_RDONLY | fsConstants.O_NOFOLLOW);
  try {
    const st = fstatSync(fd);
    if (!st.isFile()) {
      throw new Error(`non-regular-file: ${relative(baseRoot, absPath).split(sep).join("/")}`);
    }
    return readFileSync(fd, "utf8");
  } finally {
    closeSync(fd);
  }
}

function collectFilesFailClosed(
  absPath: string,
  baseRoot: string,
  extensions: readonly string[],
  out: string[],
  singleFile = false,
): void {
  const st = lstatSync(absPath);
  if (st.isSymbolicLink()) {
    throw new Error(`symlink-disallowed: ${relative(baseRoot, absPath).split(sep).join("/")}`);
  }
  if (singleFile && !st.isFile()) {
    throw new Error(`single-file-root-not-file: ${relative(baseRoot, absPath).split(sep).join("/")}`);
  }
  if (st.isDirectory()) {
    for (const entry of readdirSync(absPath).sort()) {
      const childAbs = join(absPath, entry);
      const childRel = relative(baseRoot, childAbs).split(sep).join("/");
      if (EXCLUDED_PATH_PATTERNS.some((re) => re.test(`${childRel}/`) || re.test(childRel))) {
        continue;
      }
      collectFilesFailClosed(childAbs, baseRoot, extensions, out);
    }
    return;
  }
  if (!st.isFile()) return;
  const rel = relative(baseRoot, absPath).split(sep).join("/");
  if (EXCLUDED_PATH_PATTERNS.some((re) => re.test(rel))) return;
  if (extensions.includes(extname(absPath).toLowerCase())) {
    out.push(rel);
  }
}

export function scanFinancialClaimsInDir(
  baseRoot: string,
  roots: readonly ScanRoot[] = ACTIVE_SCAN_ROOTS,
  rules: readonly FinancialClaimRule[] = OD08_BANNED_CLAIM_RULES,
): { filesByRoot: Record<string, number>; totalFiles: number; violations: Violation[] } {
  const filesByRoot: Record<string, number> = {};
  const violations: Violation[] = [];
  let totalFiles = 0;

  for (const root of roots) {
    assertNoSymlinkAncestors(baseRoot, root.relPath);
    const absTarget = resolve(baseRoot, root.relPath);
    const files: string[] = [];
    collectFilesFailClosed(absTarget, baseRoot, root.extensions, files, root.singleFile === true);
    if (files.length === 0) {
      throw new Error(`non-vacuity-floor-failed: root '${root.id}' (${root.relPath}) scanned 0 files`);
    }
    filesByRoot[root.id] = files.length;
    totalFiles += files.length;
    for (const rel of files) {
      const raw = readRegularFileNoFollow(resolve(baseRoot, rel), baseRoot);
      violations.push(...scanFinancialClaimsInFile(rel, raw, rules));
    }
  }

  return { filesByRoot, totalFiles, violations };
}

function withTempDir(prefix: string, fn: (dir: string) => void): void {
  const dir = mkdtempSync(join(tmpdir(), prefix));
  try {
    fn(dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

describe("OD-08 repo-wide §5A/§5B financial-claim census guard (#14514)", () => {
  it("reports zero unresolved §5A/§5B conflicts across all active repository roots with non-vacuity floors", () => {
    const { filesByRoot, totalFiles, violations } = scanFinancialClaimsInDir(REPO_ROOT);
    for (const root of ACTIVE_SCAN_ROOTS) {
      expect(filesByRoot[root.id]).toBeGreaterThan(0);
    }
    expect(totalFiles).toBeGreaterThan(50);
    expect(violations).toEqual([]);
  });

  // Guard Contract Row 1: Body-italics offender in plugins/soleur/docs/pages/ -> RED
  it("Mutation Row 1: catches body-paragraph offenders including italicized *hard cap* (body italics never stripped)", () => {
    withTempDir("od08-row1-", (dir) => {
      const pagesDir = join(dir, "plugins/soleur/docs/pages");
      mkdirSync(pagesDir, { recursive: true });
      writeFileSync(
        join(pagesDir, "pricing.njk"),
        "<p>You set a monthly *hard cap* with no automatic overage.</p>\n",
      );
      const { violations } = scanFinancialClaimsInDir(dir, [
        { id: "public-docs", relPath: "plugins/soleur/docs", extensions: [".njk", ".md"] },
      ]);
      const rules = violations.map((v) => v.rule);
      expect(rules).toContain("od08-hard-cap");
      expect(rules).toContain("od08-no-automatic-overage");
    });
  });

  // Guard Contract Row 2: Empty root (0 files) and symlink entry -> RED fail-closed
  it("Mutation Row 2: fails closed on empty root directory (non-vacuity floor) and on symlinks", () => {
    withTempDir("od08-row2-empty-", (dir) => {
      const emptyRoot = join(dir, "plugins/soleur/docs");
      mkdirSync(emptyRoot, { recursive: true });
      expect(() =>
        scanFinancialClaimsInDir(dir, [
          { id: "public-docs", relPath: "plugins/soleur/docs", extensions: [".njk", ".md"] },
        ]),
      ).toThrow(/non-vacuity-floor-failed/);
    });

    withTempDir("od08-row2-symlink-", (dir) => {
      const pagesDir = join(dir, "plugins/soleur/docs");
      mkdirSync(pagesDir, { recursive: true });
      const target = join(pagesDir, "clean.md");
      writeFileSync(target, "Clean copy.\n");
      symlinkSync(target, join(pagesDir, "sneaky-link.md"));
      expect(() =>
        scanFinancialClaimsInDir(dir, [
          { id: "public-docs", relPath: "plugins/soleur/docs", extensions: [".njk", ".md"] },
        ]),
      ).toThrow(/symlink-disallowed/);
    });
  });

  // Guard Contract Row 3: Second offending file after compliant first file -> RED
  it("Mutation Row 3: catches offending second file after compliant first file in the same root", () => {
    withTempDir("od08-row3-", (dir) => {
      const legalDir = join(dir, "knowledge-base/legal");
      mkdirSync(legalDir, { recursive: true });
      writeFileSync(join(legalDir, "a-first.md"), "Best-effort stop-new-requests control.\n");
      writeFileSync(
        join(legalDir, "z-second.md"),
        "Mid-run withdrawal stops in-flight billing within one turn.\n",
      );
      const { filesByRoot, violations } = scanFinancialClaimsInDir(dir, [
        { id: "kb-legal", relPath: "knowledge-base/legal", extensions: [".md"] },
      ]);
      expect(filesByRoot["kb-legal"]).toBe(2);
      expect(violations).toHaveLength(1);
      expect(violations[0]).toMatchObject({
        file: "knowledge-base/legal/z-second.md",
        rule: "od08-stops-in-flight-billing",
      });
    });
  });

  // Guard Contract Row 4: Legal body paragraph (outside **Last Updated:**) + .tsx string literal -> RED
  it("Mutation Row 4: catches banned claims in legal body paragraphs and in TSX string literals", () => {
    withTempDir("od08-row4-", (dir) => {
      mkdirSync(join(dir, "docs/legal"), { recursive: true });
      mkdirSync(join(dir, "apps/web-platform/components/settings"), { recursive: true });
      writeFileSync(
        join(dir, "docs/legal/privacy-policy.md"),
        "**Last Updated:** December 25, 2026 *(Historical note.)*\n\n## Section 2\nSpend is never above the monthly limit.\n",
      );
      writeFileSync(
        join(dir, "apps/web-platform/components/settings/api-usage-section.tsx"),
        'export const note = "Totals match to the cent with your provider bill.";\n',
      );
      const { violations } = scanFinancialClaimsInDir(dir, [
        { id: "canonical-legal", relPath: "docs/legal", extensions: [".md"] },
        { id: "webapp-components", relPath: "apps/web-platform/components", extensions: [".ts", ".tsx"] },
      ]);
      expect(violations.map((v) => `${v.file}:${v.rule}`)).toEqual([
        "docs/legal/privacy-policy.md:od08-never-above-monthly-limit",
        "apps/web-platform/components/settings/api-usage-section.tsx:od08-match-to-the-cent",
      ]);
    });
  });

  // Guard Contract Row 5: Harness self-test verifying every exported rule fires on its synthetic offender
  it("Mutation Row 5: every exported OD08 rule catches its own synthetic offender (and dropping a rule fails coverage)", () => {
    expect(OD08_BANNED_CLAIM_RULES.length).toBeGreaterThanOrEqual(9);
    for (const rule of OD08_BANNED_CLAIM_RULES) {
      const targetPath = rule.scopedPaths?.[0] ?? "plugins/soleur/docs/pages/synthetic.njk";
      const hits = scanFinancialClaimsInFile(targetPath, rule.sampleOffender, OD08_BANNED_CLAIM_RULES);
      expect(hits.map((h) => h.rule)).toContain(rule.id);

      const withoutRule = OD08_BANNED_CLAIM_RULES.filter((r) => r.id !== rule.id);
      const missed = scanFinancialClaimsInFile(targetPath, rule.sampleOffender, withoutRule);
      expect(missed.map((h) => h.rule)).not.toContain(rule.id);
    }
  });

  // Guard Contract Row 6: Must-PASS non-canonical inputs -> GREEN
  it("Mutation Row 6: allows legal Last-Updated Previous: history, Banned Claims policy sentences, and remediation copy", () => {
    const legalHistory =
      "**Last Updated:** December 25, 2026 *(Clarified best-effort stop-new-requests controls.)* Previous: May 29, 2026 *(PR #4627: stops in-flight billing within one turn.)*\n\n" +
      "Section 2.3(w): post-hoc accounting control, rather than a preventative hard spending cap.\n";
    expect(scanFinancialClaimsInFile("docs/legal/data-protection-disclosure.md", legalHistory)).toEqual([]);

    const brandPolicy =
      '- **Never promise an unqualified "hard cap", "never above the monthly limit", or "no automatic overage".**\n' +
      '- **Never promise "stops in-flight billing within one turn", "no middle layer", or "match to the cent".**\n';
    expect(scanFinancialClaimsInFile("knowledge-base/marketing/brand-guide.md", brandPolicy)).toEqual([]);

    const remediationCopy =
      "We pause new work at your monthly limit until you approve more. Running work finishes; your own providers bill directly.\n" +
      "We never: Start new paid work past the monthly spending limit you set without your approval.\n";
    expect(scanFinancialClaimsInFile("plugins/soleur/docs/index.njk", remediationCopy)).toEqual([]);
  });

  // Review regression pins (negation-bypass closure, widened forms, multi-line & TS concat).
  it("catches literal pre-PR offenders that negative-polarity/comma negation or line wrapping would otherwise bypass", () => {
    expect(
      scanFinancialClaimsInFile(
        "plugins/soleur/docs/pages/pricing.njk",
        "We never: Spend over the monthly limit you set.\n",
      ).map((v) => v.rule),
    ).toContain("od08-never-above-monthly-limit");

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/components/settings/api-usage-section.tsx",
        'const s = "No markup, no middle layer — you pay the API directly.";\n',
      ).map((v) => v.rule),
    ).toContain("od08-no-middle-layer");

    expect(
      scanFinancialClaimsInFile(
        "knowledge-base/sales/battlecards/tier-0-devin-cofounder.md",
        "Instead of agency retainers, you get a hard monthly spend cap with zero automatic overages.\n",
      ).map((v) => v.rule),
    ).toEqual(expect.arrayContaining(["od08-hard-cap", "od08-no-automatic-overage"]));

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/components/settings/delegation-acceptance-modal.tsx",
        '<p>Any in-flight run is billed back to you within one turn.</p>\n',
      ).map((v) => v.rule),
    ).toContain("od08-stops-in-flight-billing");

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/components/settings/api-usage-section.tsx",
        "<p>\n  Recorded totals match to\n  the cent.\n</p>\n",
      ).map((v) => v.rule),
    ).toContain("od08-match-to-the-cent");

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/lib/legal/disclosures.ts",
        'export const X =\n  "You set a monthly hard " +\n  "cap on all usage.";\n',
      ).map((v) => v.rule),
    ).toContain("od08-hard-cap");

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/lib/legal/disclosures.ts",
        'export const Y =\n  "You set a monthly hard "\n  + "cap on all usage.";\n',
      ).map((v) => v.rule),
    ).toContain("od08-hard-cap");

    expect(
      scanFinancialClaimsInFile(
        "apps/web-platform/lib/legal/disclosures.ts",
        'export const Z = "You set a monthly hard " + "cap on all usage.";\n',
      ).map((v) => v.rule),
    ).toContain("od08-hard-cap");

    // Customer-facing legal and public pages must NEVER be muted by POLICY_PROHIBITION_RE.
    expect(
      scanFinancialClaimsInFile(
        "docs/legal/privacy-policy.md",
        "Where prohibited by law, we guarantee a hard cap and no automatic overage.\n",
      ).map((v) => v.rule),
    ).toEqual(expect.arrayContaining(["od08-hard-cap", "od08-no-automatic-overage"]));

    expect(
      scanFinancialClaimsInFile(
        "plugins/soleur/docs/pages/pricing.njk",
        "We never say it depends — you get a hard monthly cap and no automatic overage.\n",
      ).map((v) => v.rule),
    ).toEqual(expect.arrayContaining(["od08-hard-cap", "od08-no-automatic-overage"]));
  });
});
