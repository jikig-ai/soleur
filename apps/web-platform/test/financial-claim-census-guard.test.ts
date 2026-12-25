// Guard 1 — Repo-wide §5A/§5B financial-claim census regression guard (#14514 / OD-08).
//
// PROPERTY. No active file across public docs (`plugins/soleur/docs/**`), canonical legal
// docs (`docs/legal/**`), active strategy/brand/sales/finance/legal/design KB roots
// (`knowledge-base/{marketing,sales,product,overview,finance,legal}/**`,
// `knowledge-base/engineering/architecture/domain-model.md`, and active `.pen` files),
// or live-app UI/disclosure modules (`apps/web-platform/{components,lib/legal}/**`)
// introduces an unqualified "hard cap", "never above the monthly limit",
// "no automatic overage", "no surprise overage", "stops in-flight billing within one turn",
// "no middle layer", "match to the cent", or stale "$2.00" leader-loop spawn ceiling claim.
//
// ASSEMBLY. Registered in `apps/web-platform/test/repo-wide-suites.ts` (enforced by
// `test/repo-wide-containment.test.ts`), so this suite runs ALWAYS on every PR including
// docs-only and KB-only diffs. Companion built-HTML/JSON-LD guard lives in
// `plugins/soleur/test/segment-b-positioning-guard.test.ts`.

import { describe, expect, it } from "vitest";
import {
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readdirSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import { extname, join, relative, resolve } from "node:path";

const REPO_ROOT = resolve(__dirname, "../../..");
const BLOG_CUTOFF = "2026-12-13";

export interface FinancialClaimRule {
  readonly id: string;
  readonly re: RegExp;
  readonly sampleOffender: string;
  readonly scopedPaths?: readonly string[];
}

export const OD08_BANNED_CLAIM_RULES: readonly FinancialClaimRule[] = [
  {
    id: "od08-hard-cap",
    re: /\bhard\s+(?:monthly\s+|spend(?:ing)?\s+)?cap\b/i,
    sampleOffender: "You set a monthly hard cap on spend.",
  },
  {
    id: "od08-never-above-monthly-limit",
    re: /\bnever\s+above\s+the\s+monthly\s+limit\b|\bspend\s+over\s+the\s+(?:monthly\s+)?limit\s+you\s+set\b/i,
    sampleOffender: "We are never above the monthly limit you configure.",
  },
  {
    id: "od08-no-automatic-overage",
    re: /\bno\s+automatic\s+overages?\b/i,
    sampleOffender: "Every workspace includes no automatic overage on AI usage.",
  },
  {
    id: "od08-no-surprise-overage",
    re: /\bno\s+surprise\s+overages?\b/i,
    sampleOffender: "Budget enforcement guarantees no surprise overages.",
  },
  {
    id: "od08-stops-in-flight-billing",
    re: /\bstops?\s+(?:any\s+)?in-flight\s+(?:run['’]s\s+)?billing\s+within\s+one\s+turn\b/i,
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
  { id: "webapp-components", relPath: "apps/web-platform/components", extensions: [".ts", ".tsx"] },
  { id: "webapp-legal-lib", relPath: "apps/web-platform/lib/legal", extensions: [".ts", ".tsx"] },
];

const EXCLUDED_PATH_PATTERNS: readonly RegExp[] = [
  /(?:^|\/)archive\//,
  /(?:^|\/)_site\//,
  /(?:^|\/)node_modules\//,
  /^knowledge-base\/legal\/audits\//,
  /^knowledge-base\/marketing\/(?:audits|distribution-content|copy)\//,
  /^knowledge-base\/product\/design\/hosted-opencode\//,
  /^knowledge-base\/project\//,
  /^knowledge-base\/operations\/expenses\.md$/,
];

const LEGAL_LAST_UPDATED_FILES = /^(?:docs\/legal|plugins\/soleur\/docs\/pages\/legal)\/[^/]+\.md$/;

/**
 * Strip append-only `Previous: ...` changelog history STRICTLY inside the `**Last Updated:**`
 * header paragraph of canonical/mirror legal markdown files (never strips body prose or the
 * current top-level amendment note before `Previous:`).
 */
export function stripLegalLastUpdatedHistory(content: string): string {
  return content
    .split("\n")
    .map((line) => {
      if (!/^\*\*Last Updated:\*\*/.test(line)) return line;
      const prevIdx = line.search(/\bPrevious:\s/);
      if (prevIdx === -1) return line;
      return line.slice(0, prevIdx).trimEnd();
    })
    .join("\n");
}

/**
 * Strip `//` line comments in `.ts`/`.tsx` files so non-rendered internal comments
 * (such as concurrency-slot comments) do not masquerade as user-facing copy while
 * keeping every string literal, JSX text node, and template literal fully scanned.
 */
function stripTsLineComments(content: string): string {
  return content
    .split("\n")
    .map((line) => (/^\s*\/\//.test(line) ? "" : line))
    .join("\n");
}

/**
 * Check whether the specific match at `matchIndex` on `line` sits inside an explicit
 * negation or policy-prohibition clause (e.g., "Never promise 'hard cap'",
 * "not a hard spending cap", "rather than a preventative hard spending cap",
 * "never 'no automatic overage'"). Scoped to the clause immediately preceding the match.
 */
export function isClauseNegatedOrProhibited(line: string, matchIndex: number): boolean {
  const before = line.slice(0, matchIndex);
  // Find the nearest clause boundary before the match.
  const clauseStart = Math.max(
    before.lastIndexOf("."),
    before.lastIndexOf(";"),
    before.lastIndexOf("\n"),
  );
  const clause = before.slice(clauseStart + 1);
  // Policy prohibition in brand-guide / content-strategy / guardrails ("Never promise ...", "banned ...").
  if (
    /\b(?:never\s+(?:promise|claim|say|use|write|state)|do\s+not\s+(?:promise|claim|say|use|write)|prohibit(?:ed)?|banned\s+claims?|instead\s+of|rather\s+than)\b/i.test(
      clause,
    )
  ) {
    return true;
  }
  // Local negation immediately governing the matched noun phrase (<= 36 chars before match).
  if (/\b(?:not|no|never|isn't|aren't|without|nor)\b[^.!?;]{0,36}$/i.test(clause)) {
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

export function scanFinancialClaimsInFile(
  relPath: string,
  rawContent: string,
  rules: readonly FinancialClaimRule[] = OD08_BANNED_CLAIM_RULES,
): Violation[] {
  const normalizedPath = relPath.split("\\").join("/");
  if (isPreCutoffBlogPost(normalizedPath, rawContent)) return [];

  let text = rawContent.replace(/\r\n?/g, "\n");
  if (LEGAL_LAST_UPDATED_FILES.test(normalizedPath)) {
    text = stripLegalLastUpdatedHistory(text);
  }
  if (normalizedPath.endsWith(".ts") || normalizedPath.endsWith(".tsx")) {
    text = stripTsLineComments(text);
  }

  const violations: Violation[] = [];
  const lines = text.split("\n");
  for (let idx = 0; idx < lines.length; idx++) {
    const line = lines[idx];
    // Append-only compliance-posture historical #4625 row carrying an explicit 2026-12-25
    // CORRECTION marker and its sibling Superseded blockquote are audit history, not live claims.
    if (
      normalizedPath === "knowledge-base/legal/compliance-posture.md" &&
      (line.includes("[2026-12-25 CORRECTION (#14514") ||
        line.startsWith("> **Superseded 2026-12-25 (#14514"))
    ) {
      continue;
    }

    for (const rule of rules) {
      if (rule.scopedPaths && !rule.scopedPaths.includes(normalizedPath)) continue;
      const g = new RegExp(rule.re.source, rule.re.flags.includes("g") ? rule.re.flags : `${rule.re.flags}g`);
      let m: RegExpExecArray | null;
      while ((m = g.exec(line)) !== null) {
        if (
          rule.id === "od08-stale-200-spawn-ceiling" &&
          /\braised\s+from\s+`?\$2\.00`?\b/i.test(line.slice(Math.max(0, m.index - 20), m.index + 10))
        ) {
          continue;
        }
        if (isClauseNegatedOrProhibited(line, m.index)) continue;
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
  return violations;
}

function collectFilesFailClosed(
  absPath: string,
  baseRoot: string,
  extensions: readonly string[],
  out: string[],
): void {
  const st = lstatSync(absPath);
  if (st.isSymbolicLink()) {
    throw new Error(`symlink-disallowed: ${relative(baseRoot, absPath)}`);
  }
  if (st.isDirectory()) {
    for (const entry of readdirSync(absPath).sort()) {
      const childAbs = join(absPath, entry);
      const childRel = relative(baseRoot, childAbs).split("\\").join("/");
      if (EXCLUDED_PATH_PATTERNS.some((re) => re.test(`${childRel}/`) || re.test(childRel))) {
        continue;
      }
      collectFilesFailClosed(childAbs, baseRoot, extensions, out);
    }
    return;
  }
  if (!st.isFile()) return;
  const rel = relative(baseRoot, absPath).split("\\").join("/");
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
    const absTarget = resolve(baseRoot, root.relPath);
    const files: string[] = [];
    collectFilesFailClosed(absTarget, baseRoot, root.extensions, files);
    if (files.length === 0) {
      throw new Error(`non-vacuity-floor-failed: root '${root.id}' (${root.relPath}) scanned 0 files`);
    }
    filesByRoot[root.id] = files.length;
    totalFiles += files.length;
    for (const rel of files) {
      const raw = readFileSync(resolve(baseRoot, rel), "utf8");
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
});
