import { readFileSync, readdirSync } from "node:fs";
import { join } from "node:path";
import { describe, it, expect } from "vitest";

// R6-9 (PR #13387 review): the DSAR export runbooks name what the code emits. Every Sentry op the export path
// sends under a `dsar-export-*` name and every `dsar_export_jobs.failure_reason` value appears backticked in
// `dsar-export-failed-job.md`, so an on-call reader who has only the Sentry event or the row finds its row. Both
// sets are DERIVED from source, not restated: a new op or reason fails here until the runbook names it. The reverse
// direction catches a stale name (an op the code no longer emits). The guarded production writes keep their guards.

const appRoot = join(__dirname, "..");
const repoRoot = join(appRoot, "..", "..");
const runbookDir = join(repoRoot, "knowledge-base/engineering/operations/runbooks");
const failedJob = readFileSync(join(runbookDir, "dsar-export-failed-job.md"), "utf8");
const oversize = readFileSync(join(runbookDir, "dsar-export-oversize.md"), "utf8");

// Drops comment-only lines (line, block-open and JSDoc continuation). Line-based on purpose: a block-comment regex
// misreads a string literal that holds a comment marker (a glob, a URL) and can swallow real code.
const stripJs = (t: string): string =>
  t
    .split("\n")
    .filter((l) => !/^\s*(?:\/\/|\/\*|\*)/.test(l))
    .join("\n");

/** Non-test .ts sources under server/ (recursive), comments stripped. */
const serverSources: Array<{ file: string; code: string }> = (
  readdirSync(join(appRoot, "server"), { recursive: true }) as string[]
)
  .filter((f) => f.endsWith(".ts") && !/\.test\.ts$/.test(f) && !f.includes("node_modules"))
  .map((f) => ({ file: f, code: stripJs(readFileSync(join(appRoot, "server", f), "utf8")) }));

/** `op: "dsar-export-x"` literals, plus `op: NAME` where `const NAME = "dsar-export-x"` in the same file. */
function dsarExportOpsIn(code: string): string[] {
  const ops = new Set<string>();
  for (const m of code.matchAll(/\bop:\s*"(dsar-export-[a-z0-9-]+)"/g)) ops.add(m[1]);
  for (const m of code.matchAll(/\bconst\s+([A-Z][A-Z0-9_]*)\s*(?::\s*string\s*)?=\s*"(dsar-export-[a-z0-9-]+)"/g)) {
    if (new RegExp(`\\bop:\\s*${m[1]}\\b`).test(code)) ops.add(m[2]);
  }
  return [...ops];
}

/** Every quoted `"dsar-export-*"` literal (whatever its role), to catch an op reached by another indirection. */
const quotedDsarExportLiterals = (code: string): string[] =>
  [...code.matchAll(/["'`](dsar-export-[a-z0-9-]+)["'`]/g)].map((m) => m[1]);

/** The members of `export type DsarExportFailureReason = | "a" | "b" ...;` and the account-deletion constant. */
function failureReasonsIn(code: string): string[] {
  const reasons = new Set<string>();
  const union = code.match(/export type DsarExportFailureReason\s*=([^;]+);/);
  if (union) for (const m of union[1].matchAll(/"([a-z_]+)"/g)) reasons.add(m[1]);
  const cascade = code.match(/export const DSAR_ACCOUNT_DELETED_FAILURE_REASON\b[^=]*=\s*"([a-z_]+)"/);
  if (cascade) reasons.add(cascade[1]);
  return [...reasons];
}

/** The token appears as a whole backtick code span (`token`), not only as plain text or inside a longer span. */
const backticked = (md: string, token: string): boolean =>
  new RegExp("`" + token.replace(/[.*+?^${}()|[\]\\]/g, "\\$&") + "`").test(md);

/** `dsar-export-*` names inside code spans that are not file names (`dsar-export-oversize.md` is a file). */
function dsarExportNamesInCodeSpans(md: string): string[] {
  const names = new Set<string>();
  for (const span of md.match(/`[^`\n]+`/g) ?? []) {
    for (const m of span.matchAll(/dsar-export-[a-z0-9-]*[a-z0-9](?![a-z0-9.-])/g)) names.add(m[0]);
  }
  return [...names];
}

const ops = [...new Set(serverSources.flatMap((s) => dsarExportOpsIn(s.code)))].sort();
/** Wherever the union is declared (it moved out of dsar-export.ts to break an import cycle), not a pinned path. */
const reasons = [...new Set(serverSources.flatMap((s) => failureReasonsIn(s.code)))].sort();

describe("DSAR export runbook vocabulary (R6-9)", () => {
  it("derives a non-vacuous op set and reason set from source", () => {
    // Floors: the four ops and five reasons at the time of writing; a parser that silently matches nothing fails here.
    expect(ops.length).toBeGreaterThanOrEqual(4);
    expect(ops).toEqual(expect.arrayContaining(["dsar-export-claim-stamp", "dsar-export-failed-update-unknown"]));
    expect(reasons.length).toBeGreaterThanOrEqual(5);
    expect(reasons).toEqual(expect.arrayContaining(["archive_error", "account_deleted_during_export"]));
  });

  it("every quoted dsar-export-* literal in server code is a Sentry op the scan sees (no indirection hides one)", () => {
    for (const { file, code } of serverSources) {
      for (const lit of quotedDsarExportLiterals(code)) expect(ops, `${file}: "${lit}"`).toContain(lit);
    }
  });

  it("every dsar-export-* op appears backticked in dsar-export-failed-job.md", () => {
    const missing = ops.filter((op) => !backticked(failedJob, op));
    expect(missing).toEqual([]);
  });

  it("every failure_reason value appears backticked in dsar-export-failed-job.md", () => {
    const missing = reasons.filter((r) => !backticked(failedJob, r));
    expect(missing).toEqual([]);
  });

  it("neither runbook names a dsar-export-* op the code does not emit", () => {
    for (const [name, md] of [
      ["dsar-export-failed-job.md", failedJob],
      ["dsar-export-oversize.md", oversize],
    ] as const) {
      const stale = dsarExportNamesInCodeSpans(md).filter((n) => !ops.includes(n));
      expect(stale, name).toEqual([]);
    }
  });

  it("every dsar_export_jobs UPDATE is guarded (id, status, live account) and reports what it changed", () => {
    const updates = [failedJob, oversize].flatMap((md) => md.match(/UPDATE public\.dsar_export_jobs\b[^"]*/g) ?? []);
    // Floor: step 5 re-queue, the stuck `running` re-queue, the bundle-missing `completed` -> `failed`, oversize close.
    expect(updates.length).toBeGreaterThanOrEqual(4);
    for (const u of updates) {
      expect(u, u).toMatch(/WHERE (?:j\.)?id = '<job-id>' AND (?:j\.)?status = '[a-z]+'/);
      expect(u, u).toMatch(/AND (?:j\.)?user_id IS NOT NULL/);
      expect(u, u).toMatch(/RETURNING (?:j\.)?id$/);
    }
  });

  it("the read-only row read reports whether the account is gone, and the bundle check reads the export bucket", () => {
    expect(failedJob).toMatch(/SELECT status, failure_reason, [^"]*user_id IS NULL AS account_deleted[^"]*WHERE id = '<job-id>'"/);
    expect(failedJob).toMatch(/storage\.objects o WHERE o\.bucket_id = 'dsar-exports' AND o\.name = j\.user_id::text \|\| '\/' \|\| j\.id::text \|\| '\.zip'/);
  });

  describe("negative controls (the checkers are not vacuous)", () => {
    it("op scan: literal and constant forms found, a non-op constant and a comment are not", () => {
      const src = stripJs(
        [
          'reportSilentFallback(e, { feature: "dsar-export", op: "dsar-export-alpha" });',
          'const BETA_OP = "dsar-export-beta";',
          "warnSilentFallback(e, { op: BETA_OP });",
          'const NOT_AN_OP = "dsar-export-gamma";',
          '// op: "dsar-export-delta"',
        ].join("\n"),
      );
      expect(dsarExportOpsIn(src).sort()).toEqual(["dsar-export-alpha", "dsar-export-beta"]);
      expect(quotedDsarExportLiterals(src)).toContain("dsar-export-gamma");
    });

    it("reason scan: union members and the cascade constant", () => {
      const src = [
        'export type DsarExportFailureReason =\n  | "one_reason"\n  | "two_reason";',
        'export const DSAR_ACCOUNT_DELETED_FAILURE_REASON: DsarExportFailureReason = "three_reason";',
      ].join("\n");
      expect(failureReasonsIn(src).sort()).toEqual(["one_reason", "three_reason", "two_reason"]);
      const satisfiesForm = 'export const DSAR_ACCOUNT_DELETED_FAILURE_REASON = "four_reason" satisfies DsarExportFailureReason;';
      expect(failureReasonsIn(satisfiesForm)).toEqual(["four_reason"]);
      expect(failureReasonsIn("export type Other = \"x\";")).toEqual([]);
    });

    it("backticked: plain text and a longer code span do not count", () => {
      expect(backticked("the `job_timeout` row", "job_timeout")).toBe(true);
      expect(backticked("the job_timeout row", "job_timeout")).toBe(false);
      expect(backticked("`extra.reason=job_timeout`", "job_timeout")).toBe(false);
    });

    it("stale-name scan: an op in a code span is seen, a file name is not", () => {
      const md = "see `dsar-export-oversize.md` and `dsar-export-oversize.sh`; search `op:dsar-export-gone`";
      expect(dsarExportNamesInCodeSpans(md)).toEqual(["dsar-export-gone"]);
      expect(dsarExportNamesInCodeSpans('`mirrorWithDebounce(*, "dsar-export-failed")`')).toEqual(["dsar-export-failed"]);
    });
  });
});
