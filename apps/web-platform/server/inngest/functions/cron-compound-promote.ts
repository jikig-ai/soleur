// TR9 PR-11 (Refs #3948) — Migrated from the GHA scheduled-compound-promote
// workflow (deleted in the same PR per TR9 I-13 hygiene). Pure TS port —
// scripts/compound-promote.sh remains on disk for operator-local
// hand-testing but is NOT the runtime contract (gh CLI absent from
// Hetzner Dockerfile per TR9 PR-6 deepen-pass verification).
//
// ADR-033 invariants (binding all cron-*.ts files):
//   I1 — Octokit + node:fs reads called INSIDE step.run (replay memoization).
//   I2 — Operator-owned data only; never founder BYOK. Auto-asserted by
//        test/server/cron-no-byok-lease-sweep.test.ts via cron-*.ts glob.
//   I3 — Outer wall-clock safety via Promise.race (MAX_RUN_DURATION_MS).
//   I4 — N/A (no claude binary; pure TS + Anthropic fetch).
//   I5 — Deterministic step.run return shape per step (see handler).
//   I6 — No event payloads emitted.
//
// PURE-TS PATTERN — PR-6 shape (cron-strategy-review.ts), NOT PR-7 claude-
// eval-spawn shape. See ADR-027 (stateless self-modifying cron).

import { randomBytes } from "node:crypto";
import { spawn } from "node:child_process";
import { existsSync } from "node:fs";
import {
  appendFile,
  mkdir,
  mkdtemp,
  readFile,
  readdir,
  rm,
  stat,
  writeFile,
} from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, join, relative, resolve, sep } from "node:path";
import { Octokit } from "@octokit/core";
import { inngest } from "@/server/inngest/client";
import {
  emitOutcomeMarker,
  type ClusterUnusableReason,
  type CompoundPromoteOutcome,
  type CompoundPromoteStatus,
  type RefusalDetailEntry,
  CREATE_MARKER_NUMBERS,
} from "@/server/compound-promote-marker";
import { unfinishedTurn } from "@/server/anthropic-stop-report";
import { redactGithubSourcedText } from "@/lib/safety/redaction-allowlist";
import { reportSilentFallback } from "@/server/observability";
import { CRON_GIT_CONFIG_PIN } from "@/server/host-git";
import {
  REPO_OWNER,
  REPO_NAME,
  redactToken,
  buildAuthenticatedCloneUrl,
  resolveCronWorkspaceRoot,
  warnIfCronWorkspaceLowOnDisk,
  mintInstallationToken,
  postAnthropicMessage,
  postSentryHeartbeat,
  type HandlerArgs,
} from "./_cron-shared";
import { SYNTHETIC_CHECK_NAMES, safeCommitAndPr } from "./_cron-safe-commit";
import {
  fenceBlock,
  loadOpenPatterns,
  patternsPayloadBytes,
  renderPatternsTail,
  untrustedDataSentence,
  type PatternPage,
} from "@/server/compound-promote-patterns";
import {
  LedgerReadError,
  PROMOTE_BRANCH_PREFIX,
  decideSuppression,
  promotePrTitle,
  readLedger,
  type LedgerEntry,
  type LedgerOctokit,
} from "@/server/compound-promote-ledger";
import { EXECUTION_MODEL } from "@/server/inngest/model-tiers";
import { CREDENTIAL_RE, PII_REGEX, computeClusterHash } from "@/server/compound-promote-screens";
import {
  runCreatePersistStep,
  runCreateProposeStep,
  type CreatePersistResult,
  type CreateStepVerdict,
  type CreateVerdictCreate,
} from "@/server/compound-promote-create-arm";
import type { CreateRefusal, CreateVerdict } from "@/server/compound-promote-create";

// Re-exported so every existing importer (tests included) keeps its import path; the leaf owns the definitions.
export { CREDENTIAL_RE, PII_REGEX };

// =============================================================================
// Constants
// =============================================================================

const SENTRY_MONITOR_SLUG = "scheduled-compound-promote";

export const MAX_RUN_DURATION_MS = 10 * 60 * 1000;
const TOKEN_MIN_LIFETIME_MS = 15 * 60 * 1000;

const WEEK_CAP_DEFAULT = 2;
export const MAX_DIFF_BYTES = 16384;
/** Sanity bound (not a product limit) for the `create_offered` count read back from a memoized step output; a value above it yields no key. */
const MAX_CREATE_OFFERED = 1000;
/**
 * The quorum: the fewest DISTINCT, corpus-resolved source learnings a cluster may cite and
 * still be drafted. The phase-1 prompt, the refusal in `draftAdditiveEdit` and the
 * `Threshold-Hit: N/<quorum>` trailer all read this one constant (census Guard 1d).
 *
 * A code constant on purpose, not `promotion-config.yml`: a config-only change must not be
 * able to weaken what may be proposed into the always-loaded rules. Changing the value needs
 * an ADR-092 Amendment and the matching line in `compound-promote-runbook.md`.
 */
export const PROMOTION_QUORUM = 5;

// Always-loaded (AGENTS.md + AGENTS.rules.md) byte budgets.
//
// Source of truth: scripts/lint-agents-rule-budget.py (B_ALWAYS_REJECT /
// B_ALWAYS_WARN). Agreement across every restatement site is enforced by
// scripts/lint-agents-compound-sync.sh — change a value here without changing
// the linter (or vice versa) and that guard fails the build. Do not edit either
// side alone; that de-sync is what issue #6461 was filed for.
//
// UNIT (unit-exact, #6794): both measurement sites below run through
// measureAlwaysLoadedBytes, which measures on the SAME basis the linter's
// thresholds are defined over (scripts/lint-agents-rule-budget.py: b_index RAW +
// b_corpus FRONTMATTER-STRIPPED). The previously-documented raw-vs-stripped skew
// (~73 B, the frontmatter block on the rule corpus — the only always-loaded file
// with frontmatter) is closed; the comparison is exact, not merely fail-safe.
// The over-strip guard inside the helper keeps the DANGEROUS (falsely-smaller)
// direction fail-safe by falling back to RAW bytes if a malformed strip drops a
// rule line.
//
// Hard ceiling for the POST-APPLY gate: mirrors the commit gate exactly, so an
// applied diff that would be rejected at commit time is reverted here instead.
// Per ADR-092 / AP-017 this byte cap is the only VOLUMETRIC brake on the
// additive envelope of the harness self-edit path, so it must track the real
// ceiling rather than sit at an arbitrary lower value.
const MAX_ALWAYS_LOADED_BYTES = 46000;

// Budget the clustering LLM is told to propose against. Deliberately the WARN
// floor, not the reject ceiling: the promoter's job is not "propose anything the
// gate would not reject" — it is "propose something that leaves headroom" for the
// next promotion and for hand-authored rules. Binding this to the reject ceiling
// would let a cluster land at exactly the cap and pin the registry there.
const PROPOSE_ALWAYS_LOADED_BUDGET = 44000;

// Shrink floor for the promotion TARGET (#8281 review). A promotion is additive,
// so the target may not lose more than a rewording's worth of bytes. 0.85 is
// deliberately loose enough that tightening one rule's prose passes and tight
// enough that replacing a 40 kB corpus with 40 bytes cannot. The rule-COUNT
// floor beside it is exact: zero rule lines may be removed.
export const MIN_TARGET_RETENTION = 0.85;

/**
 * The shrink predicate, extracted so its boundary is unit-testable without
 * driving the handler: exactly-at-floor passes, one byte under refuses, and a
 * rule-count drop of ONE refuses regardless of bytes.
 */
export function promotionShrankTarget(m: {
  rulesBefore: number;
  rulesAfter: number;
  bytesBefore: number;
  bytesAfter: number;
}): boolean {
  if (m.rulesAfter < m.rulesBefore) return true;
  return m.bytesAfter < Math.floor(m.bytesBefore * MIN_TARGET_RETENTION);
}

// #6794 (inlined per #6860): the frontmatter-strip contract
// (scripts/lib/frontmatter-strip/SPEC.md; parity-pinned across strip.sh/py/ts by
// scripts/lib/frontmatter-strip.test.sh). Inlined here rather than imported from
// repo-root scripts/ because the Next.js Docker build context copies only
// apps/web-platform/ (+ the vendored plugin), NOT repo-root scripts/ — a
// cross-root import compiles under a local `next build` (full repo present) but
// fails the containerized build with "Module not found: ../../../../../scripts/…".
// This body is byte-identical in behavior to strip.py/strip.ts; keep it in
// lockstep with SPEC.md (a ~6-line startsWith/split, near-zero drift surface).
function stripFrontmatter(text: string): string {
  if (!text.startsWith("---\n")) {
    return text;
  }
  const lines = text.split("\n");
  for (let i = 1; i < lines.length; i++) {
    if (lines[i] === "---") {
      return lines.slice(i + 1).join("\n");
    }
  }
  // Opening delimiter with no close — malformed; consume everything (over-strip).
  return "";
}

// #6794: measure the always-loaded (AGENTS.md + AGENTS.rules.md) payload on the
// SAME basis as the commit gate's authority (scripts/lint-agents-rule-budget.py):
// b_index RAW (`file_bytes`, no strip) + b_core FRONTMATTER-STRIPPED.
// measureAlwaysLoadedBytes mirrors that split exactly — stripping only the corpus,
// which is the only always-loaded file that carries frontmatter. Extracted +
// exported so the promoter-vs-B_ALWAYS invariant is unit-testable without
// invoking the handler.
//
// OVER-STRIP GUARD (the DANGEROUS direction): a malformed/unterminated `---`
// consumes the corpus to EMPTY → a falsely-SMALLER byte count that could
// falsely PASS the cap. Mirrors the linter's guard: if the strip drops any
// `- …[id: …]` rule line, fall back to RAW bytes (fail-safe) + emit a distinct
// Sentry signal. The anchored regex matches lint-agents-rule-budget.py's
// `_RULE_LINE_RE = ^- .*\[id: ` line-for-line (pinned by
// scripts/lib/rule-line-regex-parity.test.sh).
const RULE_LINE_RE = /^- .*\[id: /;

function ruleLineCount(text: string): number {
  let n = 0;
  for (const line of text.split("\n")) {
    if (RULE_LINE_RE.test(line)) n++;
  }
  return n;
}

function measureFileStrippedBytes(text: string, file: string): number {
  const stripped = stripFrontmatter(text);
  if (ruleLineCount(stripped) < ruleLineCount(text)) {
    // Over-strip: malformed frontmatter consumed rule bodies. Never trust the
    // (smaller) stripped count — it could pass an oversized payload. Fall back
    // to raw and page.
    reportSilentFallback(
      new Error("frontmatter over-strip dropped rule lines"),
      {
        feature: "cron-compound-promote",
        op: "frontmatter-overstrip-fallback",
        extra: { file },
      },
    );
    return Buffer.byteLength(text, "utf8");
  }
  return Buffer.byteLength(stripped, "utf8");
}

/**
 * Always-loaded byte total, byte-exact with the commit-gate authority (#6794).
 * The index (AGENTS.md) is measured RAW and only the corpus (AGENTS.rules.md)
 * is frontmatter-stripped — exactly `lint-agents-rule-budget.py`'s
 * `b_index = file_bytes(index)` + `b_corpus = len(strip(corpus))`. This is
 * faithful in ALL cases, not just while AGENTS.md happens to carry no
 * frontmatter: were a `---` block ever added to the index, uniformly stripping
 * it would UNDER-count vs the authority (the dangerous direction) and the
 * over-strip guard could not catch it (an index over-strip drops no `[id:]`
 * pointer line).
 *
 * Callers MUST pass real file contents. Passing "" for a missing file (the old
 * existsSync-guarded behavior) silently under-reports the payload and invents
 * phantom headroom — the exact fail-open ADR-151 removed. `readAlwaysLoaded`
 * below throws instead.
 */
export function measureAlwaysLoadedBytes(
  indexText: string,
  corpusText: string,
): number {
  return (
    Buffer.byteLength(indexText, "utf8") +
    measureFileStrippedBytes(corpusText, "AGENTS.rules.md")
  );
}

/**
 * Read the always-loaded pair, failing LOUD if either file is absent.
 *
 * Before ADR-151 both reads were `existsSync(p) ? await readFile(p) : ""`. When
 * the corpus filename changed, a deployed build running against a newer checkout
 * read the absent old file as 0 bytes, collapsing the measured payload from
 * ~40 kB to ~5 kB. That invented ~35 kB of headroom for the proposer AND
 * disabled the post-apply overflow guard, which compares against the same
 * falsely-low number. A governance instrument that under-reports its own input
 * is the #7008 defect class; refuse instead.
 */
async function readAlwaysLoaded(
  repoRoot: string,
): Promise<{ indexText: string; corpusText: string }> {
  const indexPath = join(repoRoot, "AGENTS.md");
  const corpusPath = join(repoRoot, "AGENTS.rules.md");
  for (const p of [indexPath, corpusPath]) {
    if (!existsSync(p)) {
      throw new Error(
        `compound-promote: ${relative(repoRoot, p)} missing — refusing to compute the always-loaded ` +
          `byte budget from a partial corpus (would invent phantom headroom).`,
      );
    }
  }
  return {
    indexText: await readFile(indexPath, "utf8"),
    corpusText: await readFile(corpusPath, "utf8"),
  };
}

export const TARGET_ALLOW_RE =
  /^(AGENTS\.rules\.md|plugins\/soleur\/skills\/[A-Za-z0-9_-]+\/SKILL\.md)$/;

// =============================================================================
// Outcome marker (#8281)
// =============================================================================

/**
 * What one cluster's `apply-and-pr` step DID, carried in the step's RETURN
 * VALUE rather than pushed into a handler-scope array.
 *
 * Inngest memoizes a completed `step.run`'s return value and re-executes the
 * surrounding handler body on every resume WITHOUT re-entering the callback.
 * The accumulators used to be plain arrays in the body, mutated from inside
 * these callbacks -- so on the pass that finally reaches the `completed`
 * marker every cluster step is memoized, no push has happened, and the marker
 * emitted `refusals: []` / `clusters_opened: 0` for a run that refused every
 * cluster. That is byte-identical to a genuinely quiet corpus, which is the
 * exact distinction #8281 exists to make. A returned value replays; a closure
 * mutation does not.
 */
type ClusterOutcome =
  | { kind: "opened" }
  | {
      kind: "refused";
      reason: string;
      /**
       * #8427. Optional because only the `checkDiffPaths` branch has them; every
       * other refusal site carries its cause entirely in `reason`.
       *
       * These travel ON THE OUTCOME, computed INSIDE the memoized step callback,
       * because `refusalDetail.push(...)` runs OUTSIDE it. An earlier revision
       * pushed into a handler-scope array from inside the callback and emitted
       * `refusals: []` on every real run — Guard 3 of the outcome-census suite
       * exists for that regression.
       *
       * NO `detail` HERE. An earlier revision carried git's diagnostic string on
       * this outcome, which made it a `step.run` RETURN VALUE — Inngest
       * serializes and persists those, so a 20-cluster run would have held up to
       * ~1.28 MB of model-authored step state where it previously held
       * `{kind, reason}`. The string is used at the refusal site for the Sentry
       * copy and does not survive the step boundary.
       */
      diff_len?: number;
      diff_fenced?: boolean;
      diff_header_pair?: boolean;
      diff_hunk?: boolean;
    };

// =============================================================================
// Diff path derivation (#8274)
// =============================================================================

/**
 * CO-MOVING ARTIFACTS (#8427). Adding or removing a member of `reason` below is
 * never a local edit. Five artifacts must move together, and only the first two
 * are MACHINE-ENFORCED — the AST census in
 * `cron-compound-promote-outcome-census.test.ts` fails the build when they
 * disagree, and it pins the per-site COUNT, not just the set:
 *
 *   1. this union;                                              [enforced]
 *   2. the `reason:` literal on every `ok: false` return inside
 *      `checkDiffPaths`;                                        [enforced]
 *   3. that site's behavioural row in
 *      `cron-compound-promote-allowlist.test.ts`;               [by convention]
 *   4. the refusal-enum table in
 *      `knowledge-base/engineering/operations/runbooks/betterstack-log-query.md`;
 *                                                               [by convention]
 *   5. this change's plan, under its Guard 1 section.           [by convention]
 *
 * Items 3–5 are held by THIS COMMENT and nothing else. That is stated rather
 * than implied because an earlier revision listed SEVEN artifacts and read as
 * though all seven were gated; two of them were not even coupled to this enum —
 * the plan's `failure_modes` block names two members of eight, and Processing
 * Activity 8's categories cell in the Art. 30 register is coupled to the
 * `refusal_detail[]` FIELD SET, not to these values. A list that overstates its
 * own enforcement is worse than a shorter honest one.
 *
 * Before #8427 SIX structurally different conditions all returned the single
 * literal `underivable`, so a refusal told an operator that path derivation had
 * failed and nothing about why. A broken checkout and a model emitting a fenced
 * code block were the same string.
 *
 * `empty` deliberately does NOT carry the `underivable` prefix. The emit site
 * renders these as `diff-<reason>`, so the five `underivable-*` members stay
 * prefix-compatible with a saved `diff-underivable` query while `diff-empty`
 * does not — that is a RECLASSIFICATION, not an oversight. An empty proposal was
 * never a derivation failure.
 */
export type DiffPathVerdict =
  | { ok: true; paths: string[] }
  | {
      ok: false;
      reason:
        | "structural-op"
        | "empty"
        | "underivable-read-tree"
        | "underivable-apply"
        | "underivable-diff-index"
        | "underivable-empty-pathset"
        | "underivable-unparsable-record"
        | "path-refused";
      detail: string;
    };

/**
 * The observable SHAPE of a proposal diff — never its content.
 *
 * `git apply` answers four structurally different inputs with the byte-identical
 * message `No valid patches in input (allow with "--allow-empty")`: an empty
 * string, a whitespace-only string, a markdown-fenced block, and a `---`/`+++`
 * header pair with no `@@` hunk. Measured against git 2.55.0.
 *
 * TWO of those four are why the `empty` arm exists, not why this does. Since
 * that arm decides emptiness at the function entry, an empty or whitespace-only
 * proposal never reaches `git apply` and can never carry
 * `underivable-apply` — so an operator hunting that reason with `diff_len: 0`
 * is hunting a row that cannot exist. The ambiguity THIS record resolves is the
 * remaining one: a fenced block versus a hunk-less header pair versus any other
 * malformed patch, all of which do reach the apply arm and are indistinguishable
 * from its message alone.
 *
 * `PII_REGEX` exists to keep the diff body out of logs, so the record is numbers
 * and booleans only — decidable, and free of proposal text by construction.
 */
export interface DiffShape {
  diff_len: number;
  diff_fenced: boolean;
  diff_header_pair: boolean;
  diff_hunk: boolean;
}

/** Derive {@link DiffShape} from a proposal diff. Pure; never throws. */
export function diffShape(diff: string): DiffShape {
  return {
    diff_len: diff.length,
    // MULTILINE, not anchored at index 0. The anchored form missed the
    // dominant failure shape: a model that writes "Here is the patch:" before
    // its fence returned `false`, and catching that is the field's entire
    // reason to exist. A fence INSIDE a hunk is diff content, not a wrapper,
    // and stays excluded because an added line renders as "+```" and a removed
    // one as "-```" — neither matches a line-initial fence. Residual, accepted
    // and stated rather than hidden: a CONTEXT line (space-prefixed) that is
    // itself a fence does match.
    diff_fenced: /^[ \t]*(?:```|~~~)/m.test(diff),
    // ADJACENT **and before the first hunk**. Two independent existence tests
    // fired on diff CONTENT — a removed line beginning "-- " renders as "--- "
    // and an added one beginning "++ " as "+++ ", both plausible in a Markdown
    // corpus — and adjacency alone does not separate them, because those two
    // content lines sit next to each other just as real headers do. Position
    // does: a header pair precedes the first hunk, content follows it.
    diff_header_pair: headerPairBeforeFirstHunk(diff),
    // `@@+` so a combined/merge hunk ("@@@ -1,2 -1,2 +1,2 @@@") is not reported
    // as hunk-less.
    diff_hunk: HUNK_RE.test(diff),
  };
}

/** First hunk header, or -1. `@@+` covers combined/merge hunks. */
const HUNK_RE = /^@@+ /m;

function headerPairBeforeFirstHunk(diff: string): boolean {
  const pair = /^--- [^\n]*\n\+\+\+ /m.exec(diff);
  if (pair === null) return false;
  const hunk = HUNK_RE.exec(diff);
  return hunk === null || pair.index < hunk.index;
}

/**
 * Decide whether a proposal diff may be applied, deriving the affected paths
 * from git ITSELF rather than from a hand-written header parser.
 *
 * Two measured facts drive the shape:
 *
 *  1. `git apply` with no `-p` strips ONE leading path component, whatever it
 *     is. The shipped filter matched `+++ b/` literally, so `+++ x/…` and
 *     `+++ w/…` wrote files it never saw and the allowlist passed vacuously.
 *
 *  2. `--numstat` reports only a rename's DESTINATION. A diff renaming
 *     `AGENTS.rules.md` to an allowlisted `SKILL.md` path therefore yields a
 *     fully-allowlisted path set while the apply DELETES the rule corpus — so a
 *     numstat-only derivation would have shipped a second bypass of the guard
 *     it was fixing.
 *
 * An earlier revision of this guard answered (2) with `git apply --summary`,
 * on the stated invariant that a non-empty summary means create/delete/rename/
 * copy/mode-change and an EMPTY one means a pure content edit. **That invariant
 * is false, and review measured it false.** `--summary` reports a rename only
 * when the patch carries explicit `rename from` / `rename to` headers. For an
 * IMPLICIT rename — a `diff --git a/X b/Y` whose `---` and `+++` name different
 * files with no rename headers — `--summary` is EMPTY, `--numstat` reports only
 * Y, and `git apply` still DELETES X. Measured (git 2.55.0):
 *
 *     --- a/plugins/soleur/skills/alpha/SKILL.md
 *     +++ b/AGENTS.rules.md
 *   → summary "", numstat "1\t0\tAGENTS.rules.md", apply rc 0,
 *     status "AD plugins/soleur/skills/alpha/SKILL.md" — the source is GONE.
 *
 * That is the corpus-deleting shape the guard exists to refuse, and it passed.
 * The previous test row only caught the rename because `git mv` emits the
 * explicit headers; a model authoring a diff by hand is under no such
 * obligation. So the derivation no longer asks git what a patch SAYS it will
 * do — it applies the patch to a throwaway index and asks what it DID, which
 * names both sides of every operation by construction.
 *
 * Creation is deliberately refused HERE too, and stays refused: a new skill is the gated create arm's job (#10550,
 * `compound-promote-create.ts` `checkCreate`, its own closed verdict union and six-path set under the ADR-092
 * create-only amendment). This guard, `TARGET_ALLOW_RE` and `isAdditiveDiff` never accept status `A`.
 */
export async function checkDiffPaths(
  diff: string,
  repoRoot: string,
): Promise<DiffPathVerdict> {
  // A binary hunk is invisible to BOTH this guard's path derivation (it shows
  // as an ordinary modify) and to `diffRemovesHardRule` (base85 payload lines
  // never start with `-`), and the post-apply byte budget only catches GROWTH.
  // Measured: a `GIT binary patch` replaced AGENTS.rules.md wholesale at rc 0
  // with every gate green. These targets are Markdown; a binary patch to one
  // is never an edit.
  // FIRST, ahead of the binary-patch test and every spawnGitCapture call.
  // `git apply` rejects an empty or whitespace-only patch with the same message
  // it gives a fenced block or a hunk-less header pair, so before #8427 a no-op
  // proposal was reported as a path-DERIVATION failure — a diagnosis about git
  // for a condition git never saw. Decided from the string alone.
  //
  // `trim()`, not `=== ""`: a whitespace-only proposal is equally a no-op, and
  // it is the member a stop-at-first predicate would miss.
  if (diff.trim() === "") {
    return { ok: false, reason: "empty", detail: "empty or whitespace-only diff" };
  }

  if (/^(GIT binary patch|literal \d+|delta \d+)$/m.test(diff)) {
    return { ok: false, reason: "structural-op", detail: "binary patch" };
  }

  const indexFile = join(await mkdtemp(join(tmpdir(), "compound-idx-")), "index");
  try {
    const env = { GIT_INDEX_FILE: indexFile };
    const read = await spawnGitCapture(["read-tree", "HEAD"], repoRoot, "", env);
    if (read.exitCode !== 0) {
      return { ok: false, reason: "underivable-read-tree", detail: stripControl(read.stderr) };
    }
    // `--cached` applies to the throwaway index only: a dry run that leaves the
    // worktree untouched while producing git's own account of every path.
    const applied = await spawnGitCapture(["apply", "--cached"], repoRoot, diff, env);
    if (applied.exitCode !== 0) {
      return { ok: false, reason: "underivable-apply", detail: stripControl(applied.stderr) };
    }
    const named = await spawnGitCapture(
      ["diff-index", "--cached", "-z", "HEAD"],
      repoRoot,
      "",
      env,
    );
    if (named.exitCode !== 0) {
      return { ok: false, reason: "underivable-diff-index", detail: stripControl(named.stderr) };
    }

    // RAW format, not `--name-status`: records alternate
    //   `:<srcmode> <dstmode> <srcsha> <dstsha> <status>` \0 `<path>` \0
    // `--name-status` was the first attempt and it reports a mode-only change
    // as plain `M`, so an all-`M` rule ACCEPTED chmod 644→755 — caught by the
    // existing mode-change row. The raw form carries both modes, so the mode
    // is checked rather than inferred from a status letter that cannot express
    // it. A rename/copy emits `R100`/`C100` with TWO paths; a non-`M` status is
    // refused before its arity matters, and any record we cannot parse is
    // refused too, never dropped.
    const fields = named.stdout.split("\0").filter((f) => f.length > 0);
    if (fields.length === 0) {
      // An empty derived set must REFUSE. Reading it as "no forbidden paths"
      // is the vacuous pass a header-less diff exploited.
      return { ok: false, reason: "underivable-empty-pathset", detail: "diff changed nothing" };
    }
    const paths: string[] = [];
    for (let i = 0; i < fields.length; i += 2) {
      const meta = fields[i];
      const path = fields[i + 1];
      if (meta === undefined || path === undefined || !meta.startsWith(":")) {
        return { ok: false, reason: "underivable-unparsable-record", detail: "unparsable diff-index record" };
      }
      const parts = meta.slice(1).split(" ");
      const [srcMode, dstMode, , , status] = parts;
      if (parts.length !== 5 || srcMode === undefined || dstMode === undefined || !status) {
        return { ok: false, reason: "underivable-unparsable-record", detail: "unparsable diff-index record" };
      }
      if (status !== "M") {
        // Create (A), delete (D), rename (R), copy (C) and type-change (T) all
        // land here, named by the status git itself assigned. The implicit
        // rename that defeated the `--summary` derivation surfaces here as a
        // `D` record for the source alongside the `M` for the destination.
        //
        // EQUIVALENT-MUTANT NOTE, with the enumeration that makes it a claim
        // rather than an excuse: disabling this branch does NOT redden the
        // suite, because the mode comparison below already refuses every
        // status this branch can currently see. Enumerated over what
        // `diff-index` emits WITHOUT `-M`/`-C` (which we deliberately do not
        // pass): A is `000000 => <mode>`, D is `<mode> => 000000`, T is
        // e.g. `100644 => 120000` — all three have differing modes; R and C
        // are unreachable without the rename/copy detection flags. So this is
        // defence in depth against a future caller adding `-M`, not dead code,
        // and it is deliberately kept unreachable-alone rather than removed.
        // If `-M` is ever added here, this branch becomes load-bearing and
        // needs its own must-REFUSE row.
        return { ok: false, reason: "structural-op", detail: stripControl(`${status} ${path}`) };
      }
      if (srcMode !== dstMode) {
        return {
          ok: false,
          reason: "structural-op",
          detail: stripControl(`mode ${srcMode} => ${dstMode} ${path}`),
        };
      }
      paths.push(path);
    }

    // No `.trim()`: a trailing-space filename is a DIFFERENT file, and trimming
    // made the string we checked differ from the path git wrote. No digit
    // filter either: it silently DROPPED an all-digit path so it was never
    // allowlist-checked at all. Both were measured live.
    const bad = paths.find((p) => !TARGET_ALLOW_RE.test(p));
    if (bad !== undefined) {
      return { ok: false, reason: "path-refused", detail: stripControl(bad) };
    }
    return { ok: true, paths };
  } finally {
    await rm(dirname(indexFile), { recursive: true, force: true }).catch(() => {});
  }
}

// The prefix is the ledger module's constant, so the branch the apply step opens and the head: prefix
// the ledger searches cannot drift apart.
const BRANCH_SHAPE_RE = new RegExp(
  `^${PROMOTE_BRANCH_PREFIX.replace(/[.*+?^${}()|[\]\\/]/g, "\\$&")}[0-9a-f]{64}-[0-9]{4}-[0-9]{2}-[0-9]{2}$`,
);

export const ANTHROPIC_MODEL = EXECUTION_MODEL;
export const ANTHROPIC_MAX_TOKENS = 16384;
// Structured-output schema (#5186): the model returns clusters wrapped in an
// object (structured-output roots are objects, not top-level arrays). Every
// object needs `additionalProperties: false`; numeric/array constraints are
// NOT supported by the API — the slice(0, editCap) cap stays a post-parse TS
// slice. The prompt and the parse-site read are kept in lockstep with this wrapper.
export const CLUSTER_OUTPUT_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["clusters"],
  properties: {
    clusters: {
      type: "array",
      items: {
        type: "object",
        additionalProperties: false,
        required: [
          "cluster_hash",
          "tier",
          "target_path",
          "source_learnings",
          "rationale",
        ],
        properties: {
          cluster_hash: { type: "string" },
          tier: { type: "string", enum: ["skill", "agents-core"] },
          target_path: { type: "string" },
          source_learnings: { type: "array", items: { type: "string" } },
          rationale: { type: "string" },
        },
      },
    },
  },
} as const;

// PII_REGEX and CREDENTIAL_RE live in the leaf module `@/server/compound-promote-screens` (imported above and
// re-exported below): the create arm shares them, and a leaf is the only cycle-free home. The byte-for-byte parity
// with scripts/compound-promote.sh is still asserted by cron-compound-promote.test.ts (AC8).

// =============================================================================
// Types
// =============================================================================

/** What the clustering call returns. It no longer offers a diff or a byte impact (#10552). */
interface ProposedCluster {
  cluster_hash: string;
  tier: "skill" | "agents-core";
  target_path: string;
  source_learnings: string[];
  rationale: string;
  /**
   * The length of the model's raw `source_learnings` list BEFORE normalisation. Diagnostic
   * only: the handler copies it into the Sentry `extra` of a quorum refusal (never the outcome
   * marker), so one event separates "the model proposed too few" from "normalisation dropped
   * unknown or duplicate paths".
   */
  raw_source_count: number;
}

/** Memoized step output. `unusable` is null when the answer was read, also when it held no cluster. */
interface ClusterCallResult {
  clusters: ProposedCluster[];
  unusable: ClusterUnusableReason | null;
  /** Only in outputs from before #14551. */
  truncated?: boolean;
}

/** A proposal plus the diff the SERVER derived for it; the only shape the apply step reads. */
interface Cluster extends Omit<ProposedCluster, "raw_source_count"> {
  proposed_diff_unified: string;
}

/**
 * What one cluster's `draft-edit` step DID. A type of its own, not `ClusterOutcome`: the
 * census's apply-step window requires `Promise<ClusterOutcome>` to occur exactly once.
 * Carries only the derived diff or a reason -- never target-file text, which would be
 * persisted as Inngest step state.
 */
type DraftOutcome =
  | { kind: "drafted"; diff: string }
  | { kind: "refused"; reason: string };

interface HandlerResult {
  ok: boolean;
  status: CompoundPromoteStatus;
  clustersOpened?: number;
}

// =============================================================================
// Helpers
// =============================================================================

function spawnGit(
  args: string[],
  opts?: { cwd?: string },
): Promise<{ exitCode: number | null; signal: NodeJS.Signals | null }> {
  return new Promise((resolve) => {
    // #12757 — env after ...opts, built at call time (never a module-load snapshot).
    const child = spawn("git", args, { stdio: "ignore", ...opts, env: { ...process.env, ...CRON_GIT_CONFIG_PIN } });
    child.on("exit", (exitCode, signal) => resolve({ exitCode, signal }));
    child.on("error", () => resolve({ exitCode: -1, signal: null }));
  });
}

/**
 * Run git with the diff on stdin and capture stdout. `spawnGit` uses
 * `stdio: "ignore"`, so it cannot answer a question ABOUT a diff — only whether
 * a command succeeded. The allowlist derivation needs git's own report of what
 * a patch would write, which is stdout.
 */
function spawnGitCapture(
  args: string[],
  cwd: string,
  stdin: string,
  extraEnv?: Record<string, string>,
): Promise<{ exitCode: number | null; stdout: string; stderr: string }> {
  return new Promise((resolve) => {
    // Strip every GIT_* key by PREFIX rather than by a hand-listed set. A
    // `git` child honours an inherited GIT_DIR / GIT_INDEX_FILE over both its
    // cwd and `-C`, so an unconstructed environment makes the derivation
    // answer about a DIFFERENT repository than the one we are guarding
    // (#7833). A name list is a claim about which variables git honours, and
    // it is wrong the moment git adds one.
    const env: Record<string, string> = { ...extraEnv };
    for (const [k, v] of Object.entries(process.env)) {
      if (!k.startsWith("GIT_") && v !== undefined) env[k] = v;
    }
    Object.assign(env, extraEnv ?? {});
    env.GIT_CONFIG_NOSYSTEM = "1";
    env.GIT_CONFIG_GLOBAL = "/dev/null";
    const child = spawn("git", args, {
      cwd,
      stdio: ["pipe", "pipe", "pipe"] as const,
      env: env as NodeJS.ProcessEnv,
    });
    let stdout = "";
    let stderr = "";
    child.stdout?.setEncoding("utf8");
    child.stdout?.on("data", (chunk: string) => {
      stdout += chunk;
    });
    child.stderr?.setEncoding("utf8");
    child.stderr?.on("data", (chunk: string) => {
      // Bounded: git's diagnostic is the diagnosis a refusal carries, but it
      // is rendered from MODEL-SUPPLIED paths, so it is untrusted and capped.
      //
      // #8427 made this cut EXACT. It was `if (stderr.length < 4096) stderr +=
      // chunk`, which tested the length BEFORE appending, so the final string
      // overshot by up to one chunk and no straddle could be pinned by a test.
      //
      // The bound stays at 4096. An earlier revision raised it to 64_000 on the
      // theory that `redactGithubSourcedText`'s MAX_INPUT_LEN should own the
      // only cut ahead of redaction. Review falsified both halves: that constant
      // IS 64_000 and its guard is `s.length > MAX_INPUT_LEN`, so a string cut
      // to exactly 64_000 never takes the truncation branch and the `[…]` marker
      // it appends is unreachable — the raise made this slice the silent cut it
      // claimed to remove. And it bought nothing: every consumer of this stderr
      // is head-anchored at 200 characters (`safeDetail`), so a credential past
      // that offset cannot reach a sink whatever the bound. It also made
      // `EMAIL_RE` backtrack quadratically — measured 8.1 s on a 64,000-char
      // dotted path, versus 22 ms at this bound.
      if (stderr.length >= 4096) return;
      stderr = (stderr + chunk).slice(0, 4096);
    });
    // `close`, not `exit`: `exit` can fire before the child's stdout/stderr have been fully
    // delivered, so under load a successful command resolved with a TRUNCATED or EMPTY stdout
    // (observed: `git ls-tree` reading as "path absent"). `close` fires after the streams end.
    child.on("close", (exitCode) => resolve({ exitCode, stdout, stderr }));
    child.on("error", (err) => resolve({ exitCode: -1, stdout: "", stderr: String(err) }));
    child.stdin?.on("error", () => {
      // A diff large enough to trip EPIPE must not crash the handler; the
      // non-zero exit below is the refusal.
    });
    child.stdin?.end(stdin);
  });
}

/**
 * Strip control characters and the Unicode line separators that survive
 * `JSON.stringify`. Every `detail` we emit is rendered by git from a
 * MODEL-SUPPLIED path, so it is attacker-influenced text on its way to a
 * third-party log store.
 *
 * DOES NOT TRUNCATE. Truncation is {@link safeDetail}'s job, and every consumer
 * of a `detail` string goes through that — there is no longer a sink-side cap,
 * because the marker no longer carries the string at all (see
 * `RefusalDetailEntry`).
 *
 * The strip class includes C1 (U+0080–U+009F). U+0085 (NEL) is a line
 * terminator for Python's `str.splitlines()` (verified) and for Unicode-aware
 * `(?m)` regex engines — exactly the derived-pipeline and log-viewer readers
 * U+2028/U+2029 were added for — and `JSON.stringify` escapes only C0
 * (verified), so it reaches an NDJSON row raw. No legitimate git stderr carries
 * C1. Escape sequences only, per `cq-regex-unicode-separators-escape-only`.
 *
 * Java was named here too and has been dropped: `String.lines()` and
 * `BufferedReader.readLine()` do NOT treat U+0085 as a terminator — only
 * `java.util.regex` with `UNIX_LINES` off does. Unverified on this host, and
 * the claim was stated more broadly than it holds.
 */
function stripControl(s: string): string {
  // eslint-disable-next-line no-control-regex
  return s.replace(/[\u0000-\u001f\u007f-\u009f\u2028\u2029]/g, " ");
}

/**
 * {@link stripControl} plus the 200-character cap. Every `detail`-shaped string
 * that leaves this module goes through here, at the PRODUCER. An earlier
 * revision of #8427 introduced a second, sink-side cap for the marker copy and
 * documented the asymmetry at length; the marker no longer carries the string,
 * so there is one cap again and it is this one.
 */
function safeDetail(s: string): string {
  return stripControl(s).slice(0, 200);
}

async function setupEphemeralWorkspace(
  token: string,
): Promise<{ ephemeralRoot: string; repoRoot: string }> {
  const ephemeralRoot = await mkdtemp(
    join(resolveCronWorkspaceRoot(), "soleur-cron-compound-promote-"),
  );
  const repoRoot = join(ephemeralRoot, "repo");
  await warnIfCronWorkspaceLowOnDisk(ephemeralRoot, "cron-compound-promote");
  const cloneUrl = buildAuthenticatedCloneUrl(token);
  const result = await spawnGit(["clone", "--depth=1", cloneUrl, repoRoot]);
  if (result.exitCode !== 0) {
    throw new Error(
      `git clone failed (exit ${result.exitCode}, signal ${result.signal}) for ${REPO_OWNER}/${REPO_NAME}`,
    );
  }
  if (!existsSync(join(repoRoot, "knowledge-base", "project", "learnings"))) {
    throw new Error(
      "Sentinel: knowledge-base/project/learnings/ absent after clone",
    );
  }
  return { ephemeralRoot, repoRoot };
}

async function teardownEphemeralWorkspace(
  ephemeralRoot: string | null,
): Promise<void> {
  if (!ephemeralRoot) return;
  try {
    await rm(ephemeralRoot, { recursive: true, force: true });
  } catch (err) {
    reportSilentFallback(err, {
      feature: "cron-compound-promote",
      op: "teardown-ephemeral-workspace",
      message: "Failed to remove ephemeral workspace",
      extra: { fn: "cron-compound-promote", ephemeralRoot },
    });
  }
}

// FR2: extract enabled flag with YAML 1.1 coercion tolerance.
export function extractEnabledFlag(raw: string): boolean {
  const match = raw.match(
    /^[ \t]*enabled[ \t]*:[ \t]*["']?([^#\n"']+?)["']?[ \t]*(?:#.*)?$/m,
  );
  if (!match) return false;
  const val = match[1].trim().toLowerCase();
  return val === "true" || val === "yes" || val === "1";
}

// FR10: refuse any cluster whose diff removes a line containing `[id: hr-`
export function diffRemovesHardRule(diff: string): boolean {
  return diff.split("\n").some((line) => {
    return line.startsWith("-") && /\[id:\s*hr-/.test(line);
  });
}

// I3: wall-clock guard via Promise.race. Wraps heavy step callbacks
// so a hung fetch/spawn terminates before Inngest's global timeout.
function withTimeout<T>(fn: () => Promise<T>, ms: number): Promise<T> {
  return Promise.race([
    fn(),
    new Promise<never>((_, reject) => {
      const id = setTimeout(
        () => reject(new Error(`wall-clock exceeded (${ms}ms)`)),
        ms,
      );
      if (typeof id === "object" && "unref" in id) id.unref();
    }),
  ]);
}

async function applyDiffToWorkspace(
  diff: string,
  repoRoot: string,
): Promise<boolean> {
  // Write the patch inside a per-invocation private temp directory (mode 0700
  // via mkdtemp) rather than a predictable `tmpdir()/...-${Date.now()}.patch`
  // name in the world-readable OS temp dir. A guessable name in a shared dir is
  // pre-creatable/symlinkable by another local user (js/insecure-temporary-file).
  const tmpDir = await mkdtemp(join(tmpdir(), "compound-promote-"));
  const diffFile = join(tmpDir, "diff.patch");
  await writeFile(diffFile, diff);
  try {
    const check = await spawnGit(["apply", "--check", diffFile], {
      cwd: repoRoot,
    });
    if (check.exitCode !== 0) return false;
    // Read the REAL apply's exit code. It used to be discarded and `true`
    // returned unconditionally, so an apply that failed after a passing
    // `--check` (ENOSPC, EACCES, a signal) left `applied` true: the run went
    // on to append a promotion-log row asserting a promotion whose diff never
    // landed, committed that row alone, and counted the cluster as opened.
    // A success path that reports ok while doing nothing is the defect class
    // this whole branch exists to close.
    const applied = await spawnGit(["apply", diffFile], { cwd: repoRoot });
    return applied.exitCode === 0;
  } finally {
    await rm(tmpDir, { recursive: true, force: true }).catch(() => {});
  }
}

// =============================================================================
// Additive edit drafting (#10552)
// =============================================================================
//
// The model no longer writes a unified diff. Three consecutive weekly runs each failed
// `git apply` in a different way (no hunk, wrong hunk counts, unparseable hunk header)
// because the model was asked for line-numbered output about a file it was never shown.
// Phase 2 now asks for an ANCHOR line and the lines to insert after it; the server
// splices them into the real HEAD text of an allowlisted target and derives the diff
// with git. Every downstream gate (`checkDiffPaths`, `diffRemovesHardRule`, the byte
// budget, the shrink floor) reads the same `proposed_diff_unified` it always read.
//
// CO-MOVING ARTIFACTS for `EDIT_REFUSAL_REASONS`: the census in
// `cron-compound-promote-outcome-census.test.ts` (Guard 1b) pins each member to exactly
// one emit site; the refusal-enum table in `betterstack-log-query.md`, the runbook and
// the follow-through probe's P/F/N classes
// (`scripts/followthroughs/compound-promote-draft-edit-10552.sh`) move with it.
// `quorum-not-met` (the PROMOTION_QUORUM refusal) is not an `edit-*` member but moves with
// the same artifacts, and census Guard 1d pins its single declaration, single emit site and
// the three places that read the constant.

export const DRAFT_EDIT_TIMEOUT_MS = 120_000;
export const DRAFT_EDIT_MAX_TOKENS = 4_096;
/** About 30k tokens. 4 of the 104 allowlisted targets exceed it today (#10551 shortens them). */
export const EDIT_TARGET_MAX_BYTES = 120_000;
const EDIT_NEW_LINES_MAX = 20;
/**
 * The hard cap on one model-written `AGENTS.rules.md` line. It equals the corpus lint's
 * `PER_RULE_CAP` in scripts/lint-agents-rule-budget.py (600 UTF-8 bytes), and a vitest reads that
 * constant and asserts equality (the SITES row in the compound-sync lint pins it too, in
 * lefthook and CI), so the validator never accepts a line the lint rejects and never
 * refuses one the lint accepts (#10552: a 500 cap refused real rules, 26 of the 99 rule bullets in
 * AGENTS.rules.md are longer than 500). Characters equal bytes here because PRINTABLE_ASCII_RE admits only ASCII.
 */
export const AGENTS_EDIT_LINE_MAX_CHARS = 600;
/**
 * The hard cap on one model-written `SKILL.md` line. No lint governs SKILL.md line length (1071
 * existing lines are over 600), so this constant has no pin by design; revisit it only if refusal
 * rows (`edit-invalid` / `too-long`) show 1000 being hit. The apply step's MAX_DIFF_BYTES (a
 * LENGTH check, in characters) still bounds the whole diff, so at most 16 full lines is the reachable
 * maximum: 20 full lines pass this validator and are then refused `diff-size-exceeded` by name.
 */
export const SKILL_EDIT_LINE_MAX_CHARS = 1000;
/**
 * Ceiling on the assembled `after` text `deriveDiff` writes to its scratch
 * dir: base (<= EDIT_TARGET_MAX_BYTES on the real read path) + the insert
 * (<= EDIT_NEW_LINES_MAX lines x SKILL_EDIT_LINE_MAX_CHARS, the wider of the
 * two per-target caps) + slack for separators and the trailing LF. Enforced at
 * the write sink so the bound holds however `base` was produced.
 */
export const DERIVE_FILE_MAX_BYTES =
  EDIT_TARGET_MAX_BYTES + EDIT_NEW_LINES_MAX * SKILL_EDIT_LINE_MAX_CHARS + 1024;
/** The soft target the prompt asks for; the hard cap of the target is what is enforced. */
export const EDIT_LINE_TARGET_CHARS = 500;

/** The one place a line cap is chosen: the validator and the prompt builder both call it. */
function editLineMaxChars(targetPath: string): number {
  return targetPath === "AGENTS.rules.md" ? AGENTS_EDIT_LINE_MAX_CHARS : SKILL_EDIT_LINE_MAX_CHARS;
}

export const EDIT_REFUSAL_REASONS = [
  "edit-target-unreadable",
  "edit-target-too-large",
  "edit-invalid",
  "edit-anchor-not-found",
  "edit-anchor-ambiguous",
  "edit-target-duplicate",
  "edit-derive-failed",
] as const;
export type EditRefusalReason = (typeof EDIT_REFUSAL_REASONS)[number];
export type EditRefusal = {
  ok: false;
  reason: EditRefusalReason | "target-path-refused";
  /** Closed vocabulary; goes to the Sentry tag, never to the marker. */
  cause: string;
  /** Set when the model's answer did not end on `end_turn`: extra Sentry tags for the same report. */
  stopTags?: Record<string, string>;
};
/**
 * The server-enforced promotion quorum (ADR-092 Amendment 2026-10-20). Its own member rather
 * than a widened `EditRefusal`: it is deliberately not an `edit-*` reason (Guard 1b pins that
 * prefix to the seven in EDIT_REFUSAL_REASONS; `target-path-refused` is the precedent) and it
 * alone carries a count. `sourceCount` is a bare integer for the Sentry `extra`, never the marker.
 */
export type QuorumRefusal = {
  ok: false;
  reason: "quorum-not-met";
  cause: "below-quorum";
  sourceCount: number;
};
export type DraftEditResult = { ok: true; diff: string } | EditRefusal | QuorumRefusal;

export const EDIT_OUTPUT_SCHEMA = {
  type: "object",
  additionalProperties: false,
  required: ["insert_after_line", "new_lines"],
  properties: {
    insert_after_line: { type: "string" },
    new_lines: { type: "array", items: { type: "string" } },
  },
} as const;

// Printable ASCII only. The TS gate counts rule lines with split("\n") while
// scripts/lint-agents-rule-budget.py uses splitlines(), so U+2028 / U+0085 would count
// as one line in one and two in the other; zero-width, tag-block and bidi characters are
// invisible to a PR reviewer.
const PRINTABLE_ASCII_RE = /^[\x20-\x7e]*$/;
// One `[id: ...]` per line, and a class prefix the corpus lint (scripts/lint-rule-ids.py RID_RE)
// accepts. `hr-` and `wg-` are deliberately absent: ADR-092 gates those bodies for human review,
// so the cron may only mint the ordinary rule classes.
const AGENTS_ID_TOKEN_RE = /\[id\s*:[^\]]*\]/gi;
const AGENTS_NEW_ID_RE = /^\[id: ((?:cq|rf|pdr|cm)-[a-z0-9-]{3,60})\]$/;
// A hard-rule or workflow-gate id named anywhere in the line (prose, a second token) is refused too.
const HARD_RULE_TOKEN_RE = /(?:^|[^a-z0-9])(?:hr|wg)-[a-z0-9]/i;
// Text that changes how the harness or a markdown renderer reads what follows it.
// Also links and images other than RELATIVE ones (`](./x`, `](../x` are ordinary skill reference
// links), URLs (`://`) and command substitution (`$(`): each is an active-content or exfiltration
// carrier in a one-line rule or skill bullet.
const RENDER_HAZARD_RE = /```|~~~|<!--|--!?>|!`|\]\((?!\.{1,2}\/)|:\/\/|\$\(/;
// A rule-class or enforcement tag the model must not assert (`[mandates-filing]` grants a
// different gate an exemption; the others claim an enforcement that does not exist).
const AGENTS_TAG_RE = /\[(?:mandates-filing|compliance-tier|hook-enforced|skill-enforced|scanner-enforced)/i;
// A bullet must carry real rule text, not just a pointer-shaped `- [id: x]`.
const AGENTS_MIN_RULE_TEXT = 6;

/** An errno code (ENOSPC, EACCES, ...) for diagnostics: a short string or nothing, never free text. */
function errnoCode(err: unknown): string | undefined {
  const code = (err as NodeJS.ErrnoException | null)?.code;
  return typeof code === "string" && /^[A-Z0-9_]{1,32}$/.test(code) ? code : undefined;
}

function assertAllowedTarget(targetPath: string): EditRefusal | null {
  // A future caller or test helper must not get traversal on `join(tmp, "a", path)`,
  // and a model string must not reach `git show` unchecked.
  return TARGET_ALLOW_RE.test(targetPath)
    ? null
    : { ok: false, reason: "target-path-refused", cause: "allowlist" };
}

function invalidEdit(cause: string): EditRefusal {
  return { ok: false, reason: "edit-invalid", cause };
}

function mustGit(
  r: { exitCode: number | null; stderr: string },
  what: string,
): void {
  // Anything other than a clean exit THROWS: a lost workspace or a broken git must stay a
  // loud run error, not become a weekly refusal that the probe would read as a model fault.
  if (r.exitCode !== 0) {
    throw new Error(`git ${what} failed (exit ${r.exitCode}): ${safeDetail(r.stderr)}`);
  }
}

/**
 * The reads that happen BEFORE the model is called, so an infra fault is loud and nothing
 * is billed for it. Only "the path is not a readable regular file in HEAD" is a refusal.
 */
export async function readEditTarget(
  repoRoot: string,
  targetPath: string,
): Promise<{ ok: true; base: string } | EditRefusal> {
  const refused = assertAllowedTarget(targetPath);
  if (refused) return refused;

  // HEAD is main at every draft: the apply step ends with reset --hard, clean and a
  // checked `checkout main`, and throws if main is not restored.
  const tree = await spawnGitCapture(["ls-tree", "HEAD", "--", targetPath], repoRoot, "");
  mustGit(tree, "ls-tree");
  const entry = tree.stdout.trim();

  let unreadable: string | null = null;
  let tooLarge = false;
  let base = "";
  if (entry === "") {
    unreadable = "absent";
  } else if (!entry.startsWith("100644 blob ")) {
    // A symlink (120000) returns its link text from `git show`.
    unreadable = "not-regular";
  } else {
    const size = await spawnGitCapture(["cat-file", "-s", `HEAD:${targetPath}`], repoRoot, "");
    mustGit(size, "cat-file -s");
    // Before any bytes are buffered: spawnGitCapture caps stderr, not stdout.
    if (Number.parseInt(size.stdout.trim(), 10) > EDIT_TARGET_MAX_BYTES) {
      tooLarge = true;
    } else {
      const shown = await spawnGitCapture(["show", `HEAD:${targetPath}`], repoRoot, "");
      mustGit(shown, "show");
      base = shown.stdout;
      // Appending to a base with no trailing newline would rewrite its last line.
      if (!base.endsWith("\n")) unreadable = "no-trailing-newline";
      else if (base.includes("\r")) unreadable = "carriage-return";
    }
  }
  if (tooLarge) return { ok: false, reason: "edit-target-too-large", cause: "size" };
  if (unreadable !== null) {
    return { ok: false, reason: "edit-target-unreadable", cause: unreadable };
  }
  return { ok: true, base };
}

/** True iff the diff has a hunk and no content line after it removes anything. */
export function isAdditiveDiff(diff: string): boolean {
  const lines = diff.split("\n");
  const first = lines.findIndex((l) => l.startsWith("@@"));
  if (first === -1) return false;
  for (let i = first; i < lines.length; i++) {
    const l = lines[i];
    if (l.startsWith("@@") || l.startsWith("+") || l.startsWith(" ")) continue;
    if (l === "" && i === lines.length - 1) continue;
    return false;
  }
  return true;
}

function newLinesCause(lines: string[], targetPath: string, base: string): string | null {
  if (lines.length === 0) return "empty";
  if (lines.length > EDIT_NEW_LINES_MAX) return "too-many";
  if (!lines.every((l) => PRINTABLE_ASCII_RE.test(l))) return "charset";
  const lineCap = editLineMaxChars(targetPath);
  if (lines.some((l) => l.length > lineCap)) return "too-long";
  if (lines.every((l) => l.trim() === "")) return "empty";
  // A bare `---` would open or close a frontmatter block.
  if (lines.some((l) => l === "---")) return "shape";
  if (lines.some((l) => CREDENTIAL_RE.test(l))) return "credential";
  // A fence, comment or preprocessing marker would change how the rest of the file or the committed
  // text is read (the draft PR body carries source-learning paths and rule slugs, never the diff).
  if (lines.some((l) => RENDER_HAZARD_RE.test(l))) return "shape";
  if (targetPath === "AGENTS.rules.md") {
    // A model cannot mint an `hr-` or `wg-` rule (ADR-092 reserves those for human review);
    // every line is exactly one rule bullet with ONE new id of an accepted class.
    const seen = new Set<string>();
    for (const l of lines) {
      const tokens = l.match(AGENTS_ID_TOKEN_RE) ?? [];
      const token = tokens[0] ?? "";
      const id = tokens.length === 1 ? AGENTS_NEW_ID_RE.exec(token)?.[1] : undefined;
      if (!l.startsWith("- ") || id === undefined || HARD_RULE_TOKEN_RE.test(l)) return "shape";
      if (AGENTS_TAG_RE.test(l)) return "shape";
      if (l.slice(2).replace(token, "").trim().length < AGENTS_MIN_RULE_TEXT) return "shape";
      if (base.includes(`[id: ${id}]`) || seen.has(id)) return "shape";
      seen.add(id);
    }
  }
  return null;
}

/** "frontmatter" / "fence" when inserting after line `idx` would land inside one. */
function anchorRegionCause(baseLines: string[], idx: number): string | null {
  if (idx < 0) return null;
  let start = 0;
  if (baseLines[0] === "---") {
    const close = baseLines.findIndex((l, i) => i > 0 && l === "---");
    if (close === -1 || idx < close) return "frontmatter";
    start = close + 1;
  }
  let open: string | null = null;
  for (let i = start; i <= idx; i++) {
    const m = /^ {0,3}(`{3,}|~{3,})/.exec(baseLines[i]);
    if (m === null) continue;
    if (open === null) open = m[1][0];
    else if (m[1][0] === open) open = null;
  }
  return open === null ? null : "fence";
}

async function deriveDiff(
  targetPath: string,
  base: string,
  at: number,
  newLines: string[],
): Promise<{ diff: string } | { failure: string }> {
  const fail = (cause: string, extra?: Record<string, unknown>): { failure: string } => {
    // MESSAGE path (err = null) with TAGS, on purpose: on the Error path the pino mirror
    // captures the same Error first and Sentry drops the tagged capture, so `op` and the cause
    // never arrive (see server/anthropic-credit.ts, #8629).
    reportSilentFallback(null, {
      feature: "cron-compound-promote",
      op: "draft-edit-error",
      message: `additive edit derivation failed: ${cause}`,
      tags: { cause },
      extra,
    });
    return { failure: cause };
  };
  if (!base.endsWith("\n") || base.includes("\r")) return fail("bad-base");
  // Bound the assembled text HERE, at the write sink — not by trusting the
  // upstream caps (`readEditTarget`'s EDIT_TARGET_MAX_BYTES, `newLinesCause`'s
  // count/line limits) to compose correctly. `after` is always >= base, so
  // one bound on the assembled bytes covers both scratch writes (CodeQL
  // js/http-to-file-access alert #280).
  const assembledBytes =
    Buffer.byteLength(base, "utf8") +
    newLines.reduce((n, l) => n + Buffer.byteLength(l, "utf8") + 1, 0) +
    1;
  if (assembledBytes > DERIVE_FILE_MAX_BYTES) return fail("too-large");
  let dir: string | null = null;
  try {
    dir = await mkdtemp(join(tmpdir(), "compound-edit-"));
    const baseLines = base.split("\n");
    baseLines.pop(); // the empty element after the trailing LF
    const after =
      [...baseLines.slice(0, at), ...newLines, ...baseLines.slice(at)].join("\n") + "\n";
    for (const [side, text] of [
      ["a", base],
      ["b", after],
    ] as const) {
      const p = resolve(dir, side, targetPath);
      // Defense in depth: the allowlist already admits only repo-relative paths, but a write
      // outside the scratch directory must be impossible rather than merely unexpected.
      if (!p.startsWith(resolve(dir, side) + sep)) return fail("bad-base");
      await mkdir(dirname(p), { recursive: true });
      await writeFile(p, text);
    }
    // Deriving the hunk by hand was considered and rejected: hand-computed hunk counts are
    // the failure class this removes. `--no-prefix` keeps the header `a/<path> b/<path>`
    // (without it the paths double to `a/a/...` and checkDiffPaths refuses).
    const r = await spawnGitCapture(
      ["diff", "--no-index", "--no-color", "--no-prefix", "--no-ext-diff", "--no-textconv",
        "--", `a/${targetPath}`, `b/${targetPath}`],
      dir,
      "",
    );
    if (r.exitCode !== 1) return fail("git-exit", { git_exit: r.exitCode });
    // Splicing only inserts, so a removed line is a server bug.
    if (!isAdditiveDiff(r.stdout)) return fail("non-additive");
    return { diff: r.stdout };
  } catch (err) {
    reportSilentFallback(null, {
      feature: "cron-compound-promote",
      op: "draft-edit-error",
      message: "additive edit derivation threw",
      tags: { cause: "error" },
      extra: {
        error_class: err instanceof Error ? err.name : typeof err,
        // The errno code (ENOSPC / EACCES / ENOENT) is the diagnosis; the class is just "Error".
        error_code: errnoCode(err),
      },
    });
    return { failure: "error" };
  } finally {
    if (dir !== null) await rm(dir, { recursive: true, force: true }).catch(() => {});
  }
}

/**
 * The chokepoint that authors `proposed_diff_unified`. Takes the model's answer as
 * `unknown` and NEVER throws: a throw after a billed response re-bills on the Inngest
 * retry. Order matters -- content constraints, then the anchor, then the anchor's region.
 */
export async function buildAdditiveEditDiff(input: {
  targetPath: string;
  base: string;
  edit: unknown;
}): Promise<DraftEditResult> {
  const refused = assertAllowedTarget(input.targetPath);
  if (refused) return refused;
  const { targetPath, base, edit } = input;

  const e = edit as { insert_after_line?: unknown; new_lines?: unknown } | null;
  const schemaOk =
    typeof e === "object" &&
    e !== null &&
    !Array.isArray(e) &&
    Object.keys(e).sort().join(",") === "insert_after_line,new_lines" &&
    typeof e.insert_after_line === "string" &&
    Array.isArray(e.new_lines) &&
    e.new_lines.every((l) => typeof l === "string");
  if (!schemaOk) return invalidEdit("schema");
  const anchor = e!.insert_after_line as string;
  const newLines = e!.new_lines as string[];

  const baseLines = base.split("\n");
  baseLines.pop();
  const append = anchor === "";
  const hits: number[] = [];
  if (!append) baseLines.forEach((l, i) => l === anchor && hits.push(i));

  let invalid = newLinesCause(newLines, targetPath, base);
  if (invalid === null && hits.length === 1) invalid = anchorRegionCause(baseLines, hits[0]);
  if (invalid === null && append) invalid = anchorRegionCause(baseLines, baseLines.length - 1);
  if (invalid !== null) return invalidEdit(invalid);
  if (!append && hits.length === 0) {
    return { ok: false, reason: "edit-anchor-not-found", cause: "absent" };
  }
  if (hits.length > 1) {
    return { ok: false, reason: "edit-anchor-ambiguous", cause: "multiple" };
  }

  const derived = await deriveDiff(
    targetPath,
    base,
    append ? baseLines.length : hits[0] + 1,
    newLines,
  );
  if ("failure" in derived) {
    return { ok: false, reason: "edit-derive-failed", cause: derived.failure };
  }
  return { ok: true, diff: derived.diff };
}

/**
 * Phase 2: ask the model for an anchor and the lines to insert, against the REAL file.
 * Anthropic API errors and infra faults on the pre-call reads propagate (the function has
 * `retries: 1`); only a model-side or content problem is a refusal, and a cluster with fewer
 * than PROMOTION_QUORUM distinct corpus-resolved sources is refused first of all.
 */
export async function draftAdditiveEdit(args: {
  cluster: { target_path: string; rationale: string; source_learnings: string[] };
  repoRoot: string;
  apiKey: string;
  runId?: string;
  corpusSummaries: Map<string, string>;
  /** Always-loaded byte headroom for THIS cluster (already divided across the clusters left). */
  headroomBytes: number;
  post?: typeof postAnthropicMessage;
}): Promise<DraftEditResult> {
  const { cluster, repoRoot, apiKey, runId, corpusSummaries, headroomBytes } = args;
  const post = args.post ?? postAnthropicMessage;

  // Summaries come from a Map built from the already-collected corpus. A model-supplied
  // path that is not a key is DROPPED, never read from disk: `readFile(join(repoRoot, p))`
  // on a model string would send an arbitrary file to Anthropic. This loop is pure (a Map
  // lookup), so it sits ABOVE every git read. (The draft step that calls this function still
  // checks the API key and reads the always-loaded files first; they are not git reads.)
  const sources: Array<{ path: string; summary: string }> = [];
  for (const p of cluster.source_learnings) {
    const summary = corpusSummaries.get(p);
    if (summary !== undefined && !sources.some((s) => s.path === p)) {
      sources.push({ path: p, summary });
    }
  }
  // The server-side quorum (ADR-092 Amendment 2026-10-20). `sources` is exactly the set the
  // model would be shown, so this counts what phase 2 would actually draw on. It is the FIRST
  // statement that can refuse: before `readEditTarget` (no git read) and before the model
  // call (no spend). Zero sources is below any positive quorum, so the former
  // `edit-invalid`/`no-source` cause is subsumed here.
  if (sources.length < PROMOTION_QUORUM) {
    return { ok: false, reason: "quorum-not-met", cause: "below-quorum", sourceCount: sources.length };
  }

  const target = await readEditTarget(repoRoot, cluster.target_path);
  if (!target.ok) return target;

  // Per-call nonce: a hostile learning cannot pre-write the closing marker.
  const nonce = randomBytes(8).toString("hex");
  // The fence is shared with the patterns arm (compound-promote-patterns.ts); same bytes as before.
  const block = (label: string, body: string): string => fenceBlock(nonce, label, body);
  const prompt = [
    `You are adding ONE small, additive edit to a rules file, drawing on the learnings below.`,
    untrustedDataSentence(nonce),
    `Contract: return insert_after_line and new_lines. insert_after_line MUST be copied verbatim from the target file and appear in it exactly once (use "" to append at the end of the file). new_lines are the lines to insert after it. Append new lines only; never restate, edit or delete an existing line.`,
    `Each new line is printable ASCII, at most ${editLineMaxChars(cluster.target_path)} characters (aim for ${EDIT_LINE_TARGET_CHARS} or fewer; a line over the hard cap refuses the whole edit); at most ${EDIT_NEW_LINES_MAX} lines.`,
    cluster.target_path === "AGENTS.rules.md"
      ? `Every new line must be one rule bullet of the form "- <rule text> [id: <new-id>]" with exactly one [id: ...] per line, an id of class cq-, rf-, pdr- or cm- (3-60 lowercase letters, digits or hyphens after the prefix) that is not already in the file, and no mention of any hr- or wg- rule anywhere in the line, and no enforcement tags such as [skill-enforced] or [mandates-filing]. No links, URLs, code fences or HTML comments. Always-loaded byte headroom for this edit: ${headroomBytes} bytes.`
      : `Do not insert inside the frontmatter or inside a fenced code block. Links must be relative (starting ./ or ../); no URLs, no $( command substitution, no code fences or HTML comments.`,
    `Target path: ${cluster.target_path}`,
    block("rationale", cluster.rationale.slice(0, 2000)),
    ...sources.map((s) => block(`learning ${s.path}`, s.summary)),
    block("target_file", target.base),
  ].join("\n\n");

  const { text, stopReason, refusalCategory } = await post({
    apiKey,
    model: ANTHROPIC_MODEL,
    maxTokens: DRAFT_EDIT_MAX_TOKENS,
    // An AbortSignal.timeout, not withTimeout(): wrapping alone abandons the fetch without
    // cancelling it and leaves a billed zombie call.
    timeoutMs: DRAFT_EDIT_TIMEOUT_MS,
    messages: [{ role: "user", content: prompt }],
    outputConfig: { effort: "medium", format: { type: "json_schema", schema: EDIT_OUTPUT_SCHEMA } },
    markerSource: "cron-compound-promote",
    // The run's id UNCHANGED: it is the correlation id joining a cost row to its
    // reportSilentFallback row (#8392). Per-phase spend is not separable, and that is accepted.
    markerRunId: runId,
  });

  const unfinished = unfinishedTurn({ stopReason, category: refusalCategory, model: ANTHROPIC_MODEL });
  if (unfinished) return { ...invalidEdit(unfinished.stop), stopTags: unfinished.tags };
  let edit: unknown;
  try {
    edit = JSON.parse(text);
  } catch {
    // Empty text lands here too.
    return invalidEdit("schema");
  }
  return buildAdditiveEditDiff({ targetPath: cluster.target_path, base: target.base, edit });
}

/** The target prefix the skill-conflict guard applies to (module-level, so the handler holds one definition). */
export const SKILL_TARGET_PREFIX = "plugins/soleur/skills/";
/** Open-PR list pages (100 per page) the skill-conflict scan reads: 300 PRs. */
export const SKILL_GUARD_PR_PAGES = 3;
/** File-list pages (100 per page) read per open PR: 1000 changed files. */
export const SKILL_GUARD_FILE_PAGES_PER_PR = 10;
/** File-list requests the whole run may spend across every open PR. */
export const SKILL_GUARD_FILE_REQUEST_BUDGET = 150;
const SKILL_GUARD_PAGE_SIZE = 100;
/** Per-request timeout: a hung socket must not hold one request open. */
export const SKILL_GUARD_REQUEST_TIMEOUT_MS = 20_000;
/**
 * Total wall-clock bound for the whole scan (the account-wide cron slot is held while it runs).
 * Passing it (a clock strictly later) records bound `time`: unverifiable, never clear. Checked before every request.
 */
export const SKILL_GUARD_DEADLINE_MS = 120_000;
/**
 * The one author skipped, to save requests. This is an accepted exclusion, not a derivation: the
 * path match never runs for a skipped PR, so a Dependabot PR that did edit the target would not be
 * seen (Dependabot edits manifests and lockfiles, not SKILL.md).
 */
const SKILL_GUARD_SKIPPED_AUTHOR = "dependabot[bot]";

export type SkillScanBound = "prs" | "files" | "requests" | "time";
/**
 * The run-wide result of the skill-conflict scan. JSON-serialisable on purpose: it is a memoized
 * step output, so it must survive an Inngest replay. `changed` holds ONLY paths equal to one of
 * the requested targets (first open PR wins), which bounds it at one entry per skill cluster and
 * keeps attacker-controlled file names out of stored or logged values.
 */
export type SkillScan = {
  changed: Record<string, number>;
  incomplete: SkillScanBound | null;
  /** The exact targets this scan was asked about: a target outside it was never checked. */
  scanned: string[];
  /**
   * CREATE VARIANT ONLY (#10550): the open PRs' changed file names under the requested `collectPrefixes`,
   * de-duplicated and capped at `maxCollected` (a PR file name is attacker-influenced, so the set is bounded and only
   * ever compared by `startsWith`, never logged). The key is ABSENT unless `collectPrefixes` was passed, so every
   * existing consumer sees exactly the shape it always did.
   */
  touched?: string[];
};
/** Cap on `SkillScan.touched` (create variant). Reaching it records bound `files`: unverifiable, never clear. */
export const SKILL_GUARD_COLLECT_MAX = 500;
export type SkillVerdict =
  | { kind: "clear" }
  | { kind: "conflict"; pr: number }
  | { kind: "unverifiable"; bound: SkillScanBound | "targets" };

/**
 * One scan over the open PRs' changed files, answering "does some open PR change one of these
 * exact files?" (#10552, replacing a title/body search that never tested file overlap). It makes
 * two literal-route requests only, never writes, and throws on any request error or non-array
 * payload (fixed strings: a payload is never echoed), so the step fails and Inngest retries
 * instead of reading a fault as "no conflict". Hitting a bound is recorded in `incomplete` and the
 * scan keeps going where it still can, so a later match is never lost.
 */
export async function scanOpenPrSkillPaths(input: {
  octokit: Pick<Octokit, "request">;
  owner: string;
  repo: string;
  targets: string[];
  /** Clock, injectable so the deadline is testable without waiting. */
  now?: () => number;
  /** Create variant (#10550): also record changed file names under these prefixes; disables the early return. */
  collectPrefixes?: readonly string[];
  maxCollected?: number;
}): Promise<SkillScan> {
  const { octokit, owner, repo } = input;
  const collectPrefixes = input.collectPrefixes;
  const maxCollected = input.maxCollected ?? SKILL_GUARD_COLLECT_MAX;
  const touched = new Set<string>();
  const now = input.now ?? Date.now;
  const deadline = now() + SKILL_GUARD_DEADLINE_MS;
  const wanted = new Set(input.targets);
  const scanned = [...wanted];
  const changed: Record<string, number> = {};
  let incomplete: SkillScanBound | null = null;
  const noteBound = (b: SkillScanBound): void => {
    incomplete ??= b;
  };
  let fileRequests = 0;

  prPages: for (let page = 1; page <= SKILL_GUARD_PR_PAGES; page++) {
    if (now() > deadline) {
      noteBound("time");
      break;
    }
    const { data: prs } = await octokit.request("GET /repos/{owner}/{repo}/pulls", {
      owner, repo, state: "open", per_page: SKILL_GUARD_PAGE_SIZE, page,
      request: { signal: AbortSignal.timeout(SKILL_GUARD_REQUEST_TIMEOUT_MS) },
    });
    if (!Array.isArray(prs)) throw new Error("skill-conflict scan: pulls payload was not an array");
    for (const pr of prs) {
      if (!Number.isInteger(pr.number)) throw new Error("skill-conflict scan: pull request without a number");
      if (pr.user?.login === SKILL_GUARD_SKIPPED_AUTHOR) continue;
      for (let filePage = 1; filePage <= SKILL_GUARD_FILE_PAGES_PER_PR; filePage++) {
        if (fileRequests >= SKILL_GUARD_FILE_REQUEST_BUDGET) {
          noteBound("requests");
          break prPages;
        }
        if (now() > deadline) {
          noteBound("time");
          break prPages;
        }
        fileRequests++;
        const { data: files } = await octokit.request("GET /repos/{owner}/{repo}/pulls/{pull_number}/files", {
          owner, repo, pull_number: pr.number, per_page: SKILL_GUARD_PAGE_SIZE, page: filePage,
          request: { signal: AbortSignal.timeout(SKILL_GUARD_REQUEST_TIMEOUT_MS) },
        });
        if (!Array.isArray(files)) throw new Error("skill-conflict scan: files payload was not an array");
        for (const f of files) {
          for (const name of [f.filename, f.previous_filename]) {
            if (typeof name === "string" && wanted.has(name) && !Object.hasOwn(changed, name)) {
              changed[name] = pr.number;
            }
            if (collectPrefixes !== undefined && typeof name === "string" && collectPrefixes.some((p) => name.startsWith(p))) {
              if (touched.size < maxCollected) touched.add(name);
              else if (!touched.has(name)) noteBound("files");
            }
          }
        }
        if (files.length < SKILL_GUARD_PAGE_SIZE) break;
        if (filePage === SKILL_GUARD_FILE_PAGES_PER_PR) noteBound("files");
      }
      if (collectPrefixes === undefined && wanted.size > 0 && Object.keys(changed).length === wanted.size) return { changed, incomplete, scanned };
    }
    if (prs.length < SKILL_GUARD_PAGE_SIZE) break;
    if (page === SKILL_GUARD_PR_PAGES) noteBound("prs");
  }
  return collectPrefixes === undefined ? { changed, incomplete, scanned } : { changed, incomplete, scanned, touched: [...touched] };
}

/**
 * The only place a skill-conflict verdict is made. `changed` crosses a JSON round trip on replay,
 * so membership is `Object.hasOwn`, never `in` (a target named like an Object.prototype member
 * must not read as a conflict). A conflict outranks an incomplete scan; an incomplete scan with no
 * match is never "clear", and neither is a target the scan was never asked about (`targets`).
 */
export function skillConflictVerdict(scan: SkillScan, targetPath: string): SkillVerdict {
  if (Object.hasOwn(scan.changed, targetPath)) return { kind: "conflict", pr: scan.changed[targetPath] };
  if (!Array.isArray(scan.scanned) || !scan.scanned.includes(targetPath)) return { kind: "unverifiable", bound: "targets" };
  if (scan.incomplete !== null) return { kind: "unverifiable", bound: scan.incomplete };
  return { kind: "clear" };
}

/**
 * The draft PR body line for an `AGENTS.rules.md` proposal. The cron edits exactly one file, but
 * `scripts/lint-rule-ids.py` requires every rule body to have a pointer line in `AGENTS.md`, so
 * the draft's CI is red until a reviewer adds it. Say so at the point of action and name each
 * slug, so the red check reads as expected rather than as a defect (CTO ruling, #10552).
 */
export function agentsPointerNote(targetPath: string, diff: string): string {
  if (targetPath !== "AGENTS.rules.md") return "";
  const added = diff.split("\n").filter((l) => l.startsWith("+") && !l.startsWith("+++"));
  const slugs = [...added.join("\n").matchAll(/\[id: ([a-z0-9-]+)\]/g)].map((m) => m[1]);
  if (slugs.length === 0) return "";
  const list = slugs.map((id) => `\`- [id: ${id}]\``).join(", ");
  return (
    `\n\nCI \`lint-rule-ids\` will fail until a reviewer adds ${list} to \`AGENTS.md\`. ` +
    `This is expected: the cron edits a single file (ADR-092).`
  );
}

/**
 * The targets phase 2 can actually edit, with their sizes, computed from the clone so
 * phase 1 does not pick a file that is certain to be refused (`review`, `work`, `ship` and `brainstorm`
 * SKILL.md exceed the cap). The refusal stays as the fallback for a model that picks an
 * ineligible path anyway.
 */
async function listEligibleTargets(repoRoot: string): Promise<string> {
  const out: string[] = [];
  const consider = async (rel: string): Promise<void> => {
    try {
      const size = (await stat(join(repoRoot, rel))).size;
      if (size <= EDIT_TARGET_MAX_BYTES) out.push(`${rel} (${size})`);
    } catch {
      // review: swallowed -- an absent target is simply not eligible; phase 2 re-reads HEAD and
      // refuses (edit-target-unreadable/absent) if a model names it anyway.
    }
  };
  await consider("AGENTS.rules.md");
  let skills: string[] = [];
  try {
    skills = (await readdir(join(repoRoot, "plugins", "soleur", "skills"))).sort();
  } catch (err) {
    // No skills directory (or it is unreadable): phase 1 is then offered AGENTS.rules.md alone.
    // Loud, because a silently narrowed target list reads as "nothing to promote".
    reportSilentFallback(null, {
      feature: "cron-compound-promote",
      op: "eligible-targets-unreadable",
      message: "could not list plugins/soleur/skills for the eligible-target list",
      extra: {
        error_class: err instanceof Error ? err.name : typeof err,
        error_code: errnoCode(err),
      },
    });
  }
  for (const name of skills) {
    const rel = `plugins/soleur/skills/${name}/SKILL.md`;
    if (TARGET_ALLOW_RE.test(rel)) await consider(rel);
  }
  return out.join(", ");
}

// =============================================================================
// Run options (#8293)
// =============================================================================

type RunInput = "corpus" | "patterns";

/** A manual trigger carried an `input` that is neither `corpus` nor `patterns`. The raw value is never echoed. */
class InvalidRunOptionError extends Error {
  constructor() {
    super("invalid-run-option: input must be corpus or patterns");
    this.name = "InvalidRunOptionError";
  }
}

/**
 * The scheduled run ignores `input` entirely (the default and the baseline stay `corpus`); only a manual
 * trigger may select `patterns`. A present-but-unknown manual value is an error, not a silent coercion: a
 * typo that quietly ran the corpus arm would corrupt the one comparison the layer exists to make.
 */
function readRunOptions(
  event: { data?: Record<string, unknown> } | undefined,
  trigger: "cron" | "manual",
): { input: RunInput; allowCreate: boolean } | { invalid: true } {
  if (trigger !== "manual") return { input: "corpus", allowCreate: false };
  const raw = event?.data?.input;
  if (raw === undefined) return { input: "corpus", allowCreate: false };
  if (raw !== "corpus" && raw !== "patterns") return { invalid: true };
  // #10550 -- the gated create arm. The SINGLE parse site of `allow_create`, reached only after the manual and the
  // `patterns` checks above: it is true ONLY for trigger=manual AND input=patterns AND the BOOLEAN true. A truthy
  // non-boolean ("true", 1) is ignored, never coerced. Default off; the scheduled run and a manual corpus run are
  // byte-identical to before the arm existed (test/server/inngest/cron-compound-promote-create-handler.test.ts).
  return { input: raw, allowCreate: raw === "patterns" && event?.data?.allow_create === true };
}

/** Learning paths named by `scripts/retired-rule-ids.txt`; shared by both input arms. */
async function readRetiredPaths(repoRoot: string): Promise<Set<string>> {
  const retiredPaths = new Set<string>();
  const retiredFile = join(repoRoot, "scripts", "retired-rule-ids.txt");
  if (existsSync(retiredFile)) {
    const content = await readFile(retiredFile, "utf-8");
    const pathRe = /knowledge-base\/[^ |]+\.md/g;
    for (const line of content.split("\n")) {
      let m: RegExpExecArray | null;
      while ((m = pathRe.exec(line)) !== null) {
        retiredPaths.add(m[0]);
      }
    }
  }
  return retiredPaths;
}

// =============================================================================
// Handler
// =============================================================================

export async function cronCompoundPromoteHandler({
  step,
  logger,
  event,
  runId,
}: HandlerArgs): Promise<HandlerResult> {
  // POSITIVE detection on the event NAME (the run-log middleware's rule:
  // "derive from the event NAME, never trust data"). Inngest delivers a cron
  // fire as `inngest/scheduled.timer`; ONLY that name is `cron`. The first
  // revision derived `cron` from the ABSENCE of a data field, so a dashboard
  // invoke, a raw `inngest.send`, or the trigger endpoint fired with empty
  // data all read as scheduled -- and the #8281 soak probe requires
  // `trigger == "cron"`, so any of them would have closed the tracker.
  // Unknown ⇒ `manual` is the fail-safe direction for that probe.
  const trigger: "cron" | "manual" = event?.name === "inngest/scheduled.timer" ? "cron" : "manual";
  let ephemeralRoot: string | null = null;
  let installationToken = "";
  // Hoisted ABOVE the try so the error marker can carry them. They used to be
  // scoped inside it, so `status: "error"` was emitted with no counts at all:
  // cluster 1 opens a PR, cluster 2's GitHub search throws 502, and the marker
  // reported a failed run with zero work while the repo held a real PR and a
  // promotion-log row asserting it. Under-reporting a landed write to zero.
  let corpusCount: number | undefined;
  let corpusInputBytes: number | undefined;
  let clustersProposed: number | undefined;
  let clustersOpened = 0;
  // #8293: which input arm this run uses, and the patterns-path counters. Hoisted for the same
  // reason as the counts above (the error marker must carry them). `readRunOptions` cannot throw; an
  // invalid manual option is raised INSIDE the try below, so the one catch reports it like any failure.
  const runOptions = readRunOptions(event, trigger);
  const inputSource: RunInput = "input" in runOptions ? runOptions.input : "corpus";
  const allowCreate = "allowCreate" in runOptions && runOptions.allowCreate;
  let patternsOpen: number | undefined;
  let ledgerRead: "ok" | "failed" | undefined;
  let ledgerScanned: number | undefined;
  let ledgerTitleSkipped: number | undefined;
  let ledgerSuppressed = 0;
  // Names the stage that is running so the outer catch can say which one died without a nested catch.
  let stage: "start" | "ledger-read" | "after-ledger" = "start";
  // Early terminal rows (disabled / deduped / week-cap-reached) exit before the ledger or the pages are
  // read, so they carry only the discriminator: without it a patterns request that exited there reads
  // exactly like a corpus run. Empty on the corpus arm.
  const inputMarker = (): Partial<CompoundPromoteOutcome> =>
    inputSource === "patterns"
      ? {
          input_source: "patterns",
          // #10550: every manual PATTERNS row records whether the create arm was requested, so each switch-on is
          // visible without SSH (also on the early terminal rows). SCOPE: this is the ONE key a manual-patterns row
          // gains when the arm did not run; the scheduled row and the manual-corpus row stay byte-identical to before
          // the arm existed (pinned by the key-set test in cron-compound-promote-create-handler.test.ts).
          ...(trigger === "manual" ? { create_requested: allowCreate } : {}),
        }
      : {};
  // Patterns-path marker fields. EMPTY on the corpus arm, so a scheduled row has exactly the keys it had before.
  const patternsMarker = (): Partial<CompoundPromoteOutcome> =>
    inputSource === "patterns"
      ? {
          ...inputMarker(),
          patterns_open: patternsOpen,
          ledger_read: ledgerRead,
          ledger_suppressed: ledgerSuppressed,
          ledger_prs_scanned: ledgerScanned,
          ledger_title_skipped: ledgerTitleSkipped,
        }
      : {};
  // #10550 -- the create arm's marker state. Hoisted like the counters above so the error marker can carry it. EMPTY
  // (and `createArmRan` false) on the scheduled and corpus paths, so those rows keep exactly the keys they had.
  let createArmRan = false;
  let createOutcome: "no_action" | "refused" | "opened" | undefined;
  let createNoAction: Extract<CreateVerdict, { kind: "no_action" }>["reason"] | undefined;
  let createRefusal: CreateRefusal | undefined;
  let createPr: number | undefined;
  // #10550 -- the number of candidate patterns the create arm offered to the model (a count, never text). Assigned from the
  // MEMOIZED step return, outside the step callback, so a replay still reports it; absent when the memo has none.
  let createOffered: number | undefined;
  const createMarker = (): Partial<CompoundPromoteOutcome> => {
    if (!createArmRan) return {};
    const n = createRefusal?.numbers ?? {};
    return {
      kind: "create",
      create_arm: "ran",
      ...(createOutcome === undefined ? {} : { create_outcome: createOutcome }),
      ...(createNoAction === undefined ? {} : { create_no_action_reason: createNoAction }),
      ...(createOffered === undefined ? {} : { create_offered: createOffered }),
      ...(createRefusal === undefined ? {} : { create_refusal_class: createRefusal.class, create_detail: createRefusal.detail }),
      // Only these numbers reach the marker (an allowlist: a number the pure module adds is Sentry-only until named here).
      ...Object.fromEntries(Object.entries(CREATE_MARKER_NUMBERS).flatMap(([from, to]) => (n[from] === undefined ? [] : [[to, n[from]]]))),
      ...(createPr === undefined ? {} : { create_pr: createPr }),
    };
  };
  // #8281: why a run produced nothing is the datum that was missing. One
  // entry per refusal that fired, plus a bounded per-cluster detail so a
  // cluster refused EVERY week is distinguishable from a quiet corpus.
  const refusals: string[] = [];
  const refusalDetail: RefusalDetailEntry[] = [];
  // ONE accumulation helper shared by refused drafts and refused/opened applies, defined
  // OUTSIDE every step callback and called from the handler body on the MEMOIZED outcome,
  // so a replay (which re-enters no step callback) still counts every cluster. Known
  // limit: a run already in flight at deploy whose `apply-and-pr-*` step is memoized
  // `opened` has no memoized `draft-edit-*`; its draft re-runs on replay and, if refused,
  // would be recorded as a refusal. The same window covers #10552's new `skill-conflict-scan`
  // step: a run already in flight at deploy that resumes on this code finds a step id its saved
  // sequence lacks, and the SDK may stop it (NON_DETERMINISTIC_FUNCTION) outside the handler's
  // catch, so no outcome marker is emitted for that run. Runs last under 10 minutes and fire
  // weekly, so this is accepted and documented rather than guarded.
  // Every cluster hash the edit loop recorded this run (opened or attempted). The create arm treats each as
  // suppressed: both arms build `self-healing/auto-<hash>-<date>`, so a create on one of these would find the EDIT PR.
  const runHashes = new Set<string>();
  const record = (hash: string, o: ClusterOutcome): void => {
    runHashes.add(hash);
    if (o.kind === "opened") {
      clustersOpened++;
      return;
    }
    refusals.push(o.reason);
    // Destructured, never spread. A spread would relay every future field of
    // ClusterOutcome into the marker around the sink's transform, and an allowlist
    // that decides which ENTRIES pass is not an allowlist of what they CARRY.
    refusalDetail.push({
      cluster_hash: hash,
      reason: o.reason,
      ...(o.diff_len === undefined ? {} : { diff_len: o.diff_len }),
      ...(o.diff_fenced === undefined ? {} : { diff_fenced: o.diff_fenced }),
      ...(o.diff_header_pair === undefined ? {} : { diff_header_pair: o.diff_header_pair }),
      ...(o.diff_hunk === undefined ? {} : { diff_hunk: o.diff_hunk }),
    });
  };

  try {
    if ("invalid" in runOptions) {
      // Before any step, so no workspace is cloned and no Anthropic call can happen. The raw value is
      // deliberately absent from every sink.
      reportSilentFallback(null, {
        feature: "cron-compound-promote",
        op: "invalid-run-option",
        message: "manual trigger carried an unknown input option",
        tags: { cause: "enum" },
      });
      throw new InvalidRunOptionError();
    }

    // Memoized run-start timestamp — safeCommitAndPr pins commit dates from
    // it (replay-stable, #5111); branch names use the per-cluster override.
    const runStartedAt = await step.run(
      "run-started-at",
      async () => new Date().toISOString(),
    );

    installationToken = await step.run(
      "mint-installation-token",
      async () => mintInstallationToken({ tokenMinLifetimeMs: TOKEN_MIN_LIFETIME_MS }),
    );

    const config = await step.run("read-config", async () => {
      const ws = await setupEphemeralWorkspace(installationToken);
      ephemeralRoot = ws.ephemeralRoot;

      const configPath = join(
        ws.repoRoot,
        "knowledge-base",
        "project",
        "promotion-config.yml",
      );
      if (!existsSync(configPath)) {
        return { enabled: false, repoRoot: ws.repoRoot, ephemeralRoot: ws.ephemeralRoot };
      }
      const raw = await readFile(configPath, "utf-8");
      return {
        enabled: extractEnabledFlag(raw),
        repoRoot: ws.repoRoot,
        ephemeralRoot: ws.ephemeralRoot,
      };
    });

    // Recover the workspace path from the MEMOIZED step return BEFORE the
    // enabled branch. On a resumed request `read-config` is memoized, its
    // callback (which set `ephemeralRoot`) does not run, and the `disabled`
    // return below left `ephemeralRoot` null — so `teardownEphemeralWorkspace`
    // short-circuited and the depth-1 clone leaked on every disabled run.
    ephemeralRoot = config.ephemeralRoot;

    if (!config.enabled) {
      await step.run("sentry-heartbeat-ok-disabled", () =>
        postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger }),
      );
      emitOutcomeMarker({ trigger, run_id: runId, status: "disabled", ...inputMarker() });
      return { ok: true, status: "disabled" };
    }

    const repoRoot = config.repoRoot;

    // FR3: dedup check via Octokit
    const dedupResult = await step.run("dedup-check", async () => {
      const octokit = new Octokit({ auth: installationToken });
      const { data } = await octokit.request("GET /search/issues", {
        q: `is:issue is:open label:self-healing/auto repo:${REPO_OWNER}/${REPO_NAME} "[Scheduled] Compound Promotion" in:title`,
        per_page: 5,
      });
      if (data.total_count > 0) {
        const sixDaysAgo = Date.now() - 6 * 24 * 60 * 60 * 1000;
        const recent = data.items.some(
          (item) => new Date(item.created_at).getTime() > sixDaysAgo,
        );
        return { deduped: recent };
      }
      return { deduped: false };
    });

    if (dedupResult.deduped) {
      await step.run("sentry-heartbeat-ok-dedup", () =>
        postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger }),
      );
      emitOutcomeMarker({ trigger, run_id: runId, status: "deduped", ...inputMarker() });
      return { ok: true, status: "deduped" };
    }

    // FR4: week cap via Octokit
    const weekCapResult = await step.run("week-cap", async () => {
      const octokit = new Octokit({ auth: installationToken });
      const { data } = await octokit.request("GET /search/issues", {
        q: `is:pr is:open label:self-healing/auto repo:${REPO_OWNER}/${REPO_NAME}`,
        per_page: 1,
      });
      const remaining = WEEK_CAP_DEFAULT - data.total_count;
      return { remaining: Math.max(remaining, 0) };
    });

    if (weekCapResult.remaining <= 0) {
      await step.run("sentry-heartbeat-ok-week-cap", () =>
        postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger }),
      );
      emitOutcomeMarker({ trigger, run_id: runId, status: "week-cap-reached", ...inputMarker() });
      return { ok: true, status: "week-cap-reached" };
    }

    // #10550 -- slots the EDIT loop may use. On an `allow_create` run one free slot is held back for the create arm
    // (amended 2026-10-27 after the live-fire refusal: the loop used to take both slots, so with two qualifying edit
    // clusters the arm was unreachable and ended `create-refused` class `week-cap`). `allowCreate` is false on every
    // scheduled, corpus and non-`true` run, so for those `editCap === weekCapResult.remaining` and the prompt text and the
    // slice below are byte-identical to before. With one free slot `editCap` is 0 and the cluster step returns empty
    // without a model call.
    const editCap = allowCreate ? Math.max(weekCapResult.remaining - 1, 0) : weekCapResult.remaining;

    // #8293 patterns path only: read the bot's prior proposal outcomes from PR state. The scheduled path has
    // no new step, no new error path and no new marker field. Fail-closed-loud: an unprovable read ends the
    // run `status=error` with `ledger_read=failed`, never as silent zero output.
    let ledgerEntries: LedgerEntry[] = [];
    if (inputSource === "patterns") {
      stage = "ledger-read";
      const ledger = await step.run("ledger-read", async () => {
        const octokit = new Octokit({ auth: installationToken });
        const adapter: LedgerOctokit = {
          // The ledger asks for exactly one route. The call below stays a LITERAL template (the egress census
          // in test/github-url.test.ts forbids a pass-through of a caller-supplied route), so anything else is refused.
          request: (route, params) => {
            if (route !== "GET /search/issues") throw new Error("ledger adapter: unexpected route");
            return octokit.request("GET /search/issues", params as never) as unknown as Promise<{ data: unknown }>;
          },
        };
        try {
          return await readLedger({ octokit: adapter, owner: REPO_OWNER, repo: REPO_NAME });
        } catch (err) {
          // MESSAGE path with TAGS (see draft-edit-refused): the Error path would lose the tagged `op` (#8629).
          // `ledgerCause` is a closed enum; the Octokit message is never forwarded.
          reportSilentFallback(null, {
            feature: "cron-compound-promote",
            op: "ledger-read-failed",
            message: "prior-proposal ledger read failed",
            tags: { cause: err instanceof LedgerReadError ? err.ledgerCause : "transport" },
            // The pino mirror carries `extra`, not `tags`: repeat the closed cause so Better Stack has it too.
            extra: { cause: err instanceof LedgerReadError ? err.ledgerCause : "transport" },
          });
          throw err;
        }
      });
      stage = "after-ledger";
      ledgerRead = "ok";
      ledgerEntries = ledger.entries;
      ledgerScanned = ledger.scanned;
      ledgerTitleSkipped = ledger.titleSkipped;
    }

    // FR5/FR6: collect corpus with PII + retired-rule pre-pass. On the patterns path the input is the open
    // pattern pages' evidence learnings instead (same `{path, summary}` shape), so the quorum is unchanged.
    let patternRows: PatternPage[] = [];
    let patternsDirReadable = true;
    const collected = inputSource === "patterns"
      ? await step.run("collect-patterns", async () => {
      const loaded = await loadOpenPatterns({
        repoRoot,
        piiRegex: PII_REGEX,
        retiredPaths: await readRetiredPaths(repoRoot),
      });
      for (const d of loaded.dropped) {
        // The slug is validated by the loader (a kebab slug or the constant `invalid-slug`), never raw page text.
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "pattern-page-dropped",
          message: "a pattern page was dropped before the prompt",
          tags: { cause: d.cause },
          extra: { slug: d.slug, cause: d.cause },
        });
      }
      for (const d of loaded.droppedEvidence) {
        // A page can survive with fewer evidence keys, which changes its cluster hash: make the attrition visible.
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "pattern-evidence-dropped",
          message: "evidence learnings were dropped from open pattern pages",
          tags: { cause: d.cause },
          extra: { count: d.count, cause: d.cause },
        });
      }
      return { entries: loaded.evidenceEntries, patterns: loaded.patterns, open: loaded.open, dirReadable: loaded.dirReadable };
    })
      : await step.run("collect-corpus", async () => {
      const learningsDir = join(repoRoot, "knowledge-base", "project", "learnings");
      if (!existsSync(learningsDir)) {
        return { entries: [] as { path: string; summary: string }[] };
      }

      const retiredPaths = await readRetiredPaths(repoRoot);

      const entries: { path: string; summary: string }[] = [];
      const walkDir = async (dir: string): Promise<void> => {
        const items = await readdir(dir, { withFileTypes: true });
        for (const item of items) {
          if (item.name === "archive") continue;
          const full = join(dir, item.name);
          if (item.isDirectory()) {
            await walkDir(full);
          } else if (item.name.endsWith(".md")) {
            const relPath = relative(repoRoot, full);
            if (retiredPaths.has(relPath)) {
              logger.info({ fn: "cron-compound-promote", path: relPath }, "retired-excluded");
              continue;
            }
            const content = await readFile(full, "utf-8");
            if (PII_REGEX.test(content)) {
              logger.info({ fn: "cron-compound-promote", path: relPath }, "pii-excluded");
              continue;
            }
            const lines = content.split("\n").slice(0, 10).join("\n");
            entries.push({ path: relPath, summary: lines });
          }
        }
      };
      await walkDir(learningsDir);
      return { entries };
    });
    if (inputSource === "patterns") {
      // step.run's inferred return is a JSON projection of a union; the patterns arm is the only one with these keys.
      const fromPatterns = collected as unknown as { patterns: PatternPage[]; open: number; dirReadable: boolean };
      patternRows = fromPatterns.patterns;
      patternsOpen = fromPatterns.open;
      patternsDirReadable = fromPatterns.dirReadable;
    }
    const corpus: { entries: { path: string; summary: string }[] } = { entries: collected.entries };

    // #8281: the measured cost driver. The 2026-09-13 run sent 516,512 input
    // tokens and opened nothing; this is the term that made it so.
    // On the patterns arm the payload is the index plus the evidence entries.
    corpusInputBytes =
      inputSource === "patterns"
        ? patternsPayloadBytes(patternRows, corpus.entries)
        : Buffer.byteLength(JSON.stringify(corpus.entries), "utf8");
    corpusCount = corpus.entries.length;

    if (corpus.entries.length === 0) {
      // The patterns-empty report lives INSIDE the memoized heartbeat step so it fires once per run, not
      // once per replay. A broken seed or every page closed: say so, and never fall back to the legacy
      // corpus (that would hide the broken seed and corrupt the comparison).
      await step.run("sentry-heartbeat-ok-empty", async () => {
        if (inputSource === "patterns") {
          reportSilentFallback(null, {
            feature: "cron-compound-promote",
            op: "patterns-empty",
            message: "the patterns arm found no open pattern with usable evidence",
            tags: { cause: patternsDirReadable ? "no-open-patterns" : "dir-unreadable" },
            extra: { cause: patternsDirReadable ? "no-open-patterns" : "dir-unreadable" },
          });
        }
        return postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger });
      });
      emitOutcomeMarker({ trigger, run_id: runId, status: "empty-corpus", corpus_count: 0, ...patternsMarker() });
      return { ok: true, status: "empty-corpus" };
    }

    // FR7/FR8: Anthropic cluster call (I3: wall-clock guard)
    const clusterResult = await step.run("anthropic-cluster", () => withTimeout(async (): Promise<ClusterCallResult> => {
      // One free slot on an `allow_create` run is reserved for the arm: nothing to cluster, no model call.
      if (editCap === 0) return { clusters: [], unusable: null };
      const apiKey = process.env.ANTHROPIC_API_KEY;
      if (!apiKey) throw new Error("ANTHROPIC_API_KEY not set");

      const { indexText, corpusText } = await readAlwaysLoaded(repoRoot);
      const alwaysLoadedNow = measureAlwaysLoadedBytes(indexText, corpusText);
      const eligibleTargets = await listEligibleTargets(repoRoot);

      // Patterns arm: ONE nonce (generated inside this memoized step) fences the index AND every
      // evidence excerpt, and there is no unfenced `Corpus:` tail. The scheduled arm keeps its prompt
      // byte-for-byte (its unfenced tail is a tracked follow-up).
      const patternsArm = inputSource === "patterns";
      const nonce = randomBytes(8).toString("hex");
      const prompt = [
        `You are a clustering agent. Cluster the following learnings by problem/root-cause similarity. Return up to ${editCap} qualifying clusters (each with >=${PROMOTION_QUORUM} source learnings; the server refuses a cluster with fewer, so do not return one).`,
        `Schema: {clusters:[{cluster_hash:'', tier:'skill'|'agents-core', target_path:string, source_learnings:[paths], rationale:string}]}. Each source_learnings entry must be an exact path key from the corpus, ${PROMOTION_QUORUM} or more distinct ones per cluster. You do NOT write any diff: a later step edits the file.`,
        `Apply AGENTS.md cq-agents-md-tier-gate: already-enforced -> skip; domain-scoped -> skill; cross-cutting -> agents-core targeting AGENTS.rules.md.`,
        `Current always-loaded payload (AGENTS.md + AGENTS.rules.md) is ${alwaysLoadedNow} bytes; propose against a budget of ${PROPOSE_ALWAYS_LOADED_BUDGET} bytes (the warn floor — leave headroom, do not aim for the hard ceiling).`,
        `target_path MUST be one of: AGENTS.rules.md, plugins/soleur/skills/<skill-name>/SKILL.md. The workflow refuses any other path. cluster_hash is ignored (the workflow computes it).`,
        `Eligible targets with their byte sizes (a larger file is refused): ${eligibleTargets}.`,
        `Each cluster must name a DIFFERENT target_path: a second cluster on a file already chosen in this answer is refused.`,
        ...(patternsArm
          ? [
              untrustedDataSentence(nonce),
              `A pattern index of recurring failure classes follows, then the learnings it cites, each labelled "learning <path>". Every source_learnings entry must be one of those exact paths.`,
            ]
          : []),
        `Output ONLY a JSON object with a "clusters" key, nothing else.`,
      ].join("\n");
      const tail = patternsArm
        ? renderPatternsTail(patternRows, corpus.entries, nonce)
        : "\n\nCorpus:\n" + JSON.stringify(corpus.entries);

      const { text, stopReason, refusalCategory } = await postAnthropicMessage({
        apiKey,
        model: ANTHROPIC_MODEL,
        maxTokens: ANTHROPIC_MAX_TOKENS,
        messages: [{ role: "user", content: prompt + tail }],
        outputConfig: { effort: "high", format: { type: "json_schema", schema: CLUSTER_OUTPUT_SCHEMA } },
        // #cost-attribution (plan Phase 2, choke point #3): real per-cron spend.
        markerSource: "cron-compound-promote",
        markerRunId: runId,
      });

      const unfinished = unfinishedTurn({ stopReason, category: refusalCategory, model: ANTHROPIC_MODEL });
      if (unfinished) {
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "anthropic-cluster",
          message: "Anthropic cluster answer did not finish",
          tags: unfinished.tags,
        });
        return { clusters: [], unusable: unfinished.stop };
      }

      // err = null here and below: the error path loses `op` (#8629).
      if (!text) {
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "anthropic-cluster",
          message: "Anthropic returned empty content",
        });
        return { clusters: [], unusable: "empty" };
      }

      // Structured output guarantees schema-valid JSON — parse directly, no fence strip.
      let parsed: { clusters?: unknown };
      try {
        parsed = JSON.parse(text) as { clusters?: unknown };
      } catch {
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "anthropic-cluster",
          message: "Anthropic response is not valid JSON",
        });
        return { clusters: [], unusable: "malformed" };
      }

      if (!Array.isArray(parsed.clusters)) {
        reportSilentFallback(null, {
          feature: "cron-compound-promote",
          op: "anthropic-cluster-shape-invalid",
          message: "Anthropic response has no clusters array",
        });
        return { clusters: [], unusable: "malformed" };
      }

      // Known consequence (ADR-092 Amendment 2026-10-20): this slice runs BEFORE the
      // normalisation below, so a cluster the server later refuses `quorum-not-met` still
      // occupies one of the `editCap` proposal slots. Moving the quorum filter ahead of
      // the slice would need the corpus-key check inside this step (replay risk) and would
      // hide refusals from the marker, so it is documented, not fixed. The same applies to #8293
      // suppression on the patterns arm: a cluster that a prior PR already covers also occupies one of
      // the (at most two; one on an `allow_create` run) slots, and the model is not told which hashes are suppressed, so a repeatedly
      // proposed rejected or merged cluster can end a week `no-qualifying-clusters` (ruling C3, slot
      // top-up cut; trigger tracked in #10977).
      return { clusters: (parsed.clusters as ProposedCluster[]).slice(0, editCap), unusable: null };
    }, MAX_RUN_DURATION_MS));
    // A step memoized before `unusable` existed says `truncated` instead.
    const clusterUnusable = clusterResult.unusable ?? (clusterResult.truncated ? "max_tokens" : null);
    const noClusterStatus = clusterUnusable === null ? "no-qualifying-clusters" : "anthropic-truncated";

    // Summaries for phase 2 come from the corpus already collected, keyed by path. A
    // model-supplied source_learnings path that is not a key is dropped, never read.
    const corpusSummaries = new Map(corpus.entries.map((e) => [e.path, e.summary] as const));
    const draftedTargets = new Set<string>();
    let skillScan: SkillScan | undefined;

    // The parse above is a cast of model output. Rebuild each proposal field by field and keep
    // only source learnings that are keys of the collected corpus: they flow into the cluster
    // hash, the commit trailers and the PR body, where a newline in a model-invented path would
    // forge a trailer. A cluster left with fewer than PROMOTION_QUORUM is refused
    // `quorum-not-met` by `draftAdditiveEdit`, before any model call.
    const normalised: ProposedCluster[] = clusterResult.clusters
      .filter((c) => typeof c === "object" && c !== null)
      .map((c) => ({
      cluster_hash: typeof c.cluster_hash === "string" ? c.cluster_hash : "",
      tier: c.tier === "skill" ? "skill" : "agents-core",
      target_path: typeof c.target_path === "string" ? c.target_path : "",
      rationale: typeof c.rationale === "string" ? c.rationale : "",
      // Captured BEFORE the filter below: a diagnostic integer for a quorum refusal's Sentry event.
      raw_source_count: Array.isArray(c.source_learnings) ? c.source_learnings.length : 0,
      // Deduped: N copies of one path must not read as N learnings (`Threshold-Hit`).
      source_learnings: [
        ...new Set(
          (Array.isArray(c.source_learnings) ? c.source_learnings : []).filter(
            (p): p is string => typeof p === "string" && corpusSummaries.has(p),
          ),
        ),
      ],
    }));

    // #8293 (patterns path only): suppress a cluster whose recomputed hash a prior bot PR already
    // carries (open, merged, or closed under 60 days). Normalisation is hoisted ABOVE the empty check so
    // the verdict is made on the hash the draft would use; on the scheduled arm `proposals === normalised`.
    // An off-allowlist target is NOT suppressed here: `target-path-refused` must win, and the draft step
    // is the site that raises it (`assertAllowedTarget` keeps the handler at two `TARGET_ALLOW_RE.test(` sites).
    const runNow = new Date(runStartedAt);
    let proposals: ProposedCluster[] = normalised;
    if (inputSource === "patterns") {
      const kept: ProposedCluster[] = [];
      const seenHashes = new Set<string>();
      for (const proposed of normalised) {
        const h = computeClusterHash(proposed.source_learnings);
        if (assertAllowedTarget(proposed.target_path) === null) {
          if (decideSuppression({ entries: ledgerEntries, hash: h, now: runNow })) {
            record(h, { kind: "refused", reason: "ledger-suppressed" });
            ledgerSuppressed++;
            continue;
          }
          // Patterns arm only: two clusters citing the same evidence set hash identically and would build
          // the same branch, so refuse the second by name. (The scheduled arm keeps its pre-existing behaviour.)
          if (seenHashes.has(h)) {
            record(h, { kind: "refused", reason: "cluster-duplicate" });
            continue;
          }
          seenHashes.add(h);
        }
        kept.push(proposed);
      }
      proposals = kept;
    }

    // #10550 -- the gated create arm. Reached ONLY when `readRunOptions` said so (trigger=manual, input=patterns,
    // allow_create===true); on every other run `allowCreate` is false and none of this code executes. It runs AFTER
    // the edit loop and shares the week cap with whatever the loop opened; because the loop is held to `editCap`
    // (the free slots minus one on this path), `capLeft` below is at least 1 whenever the arm is reached. It is two
    // steps: a memoized, never-throwing `create-propose` and ONE `create-persist`. The work lives in `compound-promote-create-arm.ts` so this source
    // gains no commit call and no synthetic-check list of its own; every outcome is accumulated HERE, from the
    // MEMOIZED step returns, so a replay still reports it.
    const recordCreateRefusal = (r: CreateRefusal): void => {
      createOutcome = "refused";
      createRefusal = r;
      refusals.push("create-refused");
    };
    const runCreateArm = async (): Promise<void> => {
      createArmRan = true;
      const capLeft = weekCapResult.remaining - clustersOpened;
      const proposed: CreateStepVerdict = await step.run("create-propose", async () => {
        const octokit = new Octokit({ auth: installationToken });
        return runCreateProposeStep({
          repoRoot,
          octokit,
          patterns: patternRows,
          ledgerEntries,
          runStartedAt,
          capLeft,
          sameRunHashes: [...runHashes],
          apiKey: process.env.ANTHROPIC_API_KEY,
          runId,
          scanOpenPrPaths: async (prefixes) => {
            const scan = await scanOpenPrSkillPaths({ octokit, owner: REPO_OWNER, repo: REPO_NAME, targets: [], collectPrefixes: prefixes });
            return { paths: scan.touched ?? [], incomplete: scan.incomplete };
          },
        });
      });
      // The step output is memoized JSON that outlives a deploy, so `offered` is optional on read: an older memo has none,
      // and only a non-negative integer within the pattern bound reaches the marker (anything else yields no key).
      const stamped: unknown = proposed.offered;
      createOffered = typeof stamped === "number" && Number.isInteger(stamped) && stamped >= 0 && stamped <= MAX_CREATE_OFFERED ? stamped : undefined;
      if (proposed.kind === "refused") {
        recordCreateRefusal(proposed);
        return;
      }
      if (proposed.kind === "no_action") {
        createOutcome = "no_action";
        createNoAction = proposed.reason;
        return;
      }
      if (proposed.kind === "suppressed") {
        // The pattern is already proposed (open, merged or closed under 60 days): the existing ledger reason, no new one.
        // A hash the edit loop recorded this run is already in the marker (opened, or one `refusal_detail` entry): the
        // backstop hit is not a second suppression, so it is neither recorded nor counted again.
        if (!runHashes.has(proposed.clusterHash)) {
          record(proposed.clusterHash, { kind: "refused", reason: "ledger-suppressed" });
          ledgerSuppressed++;
        }
        createOutcome = "no_action";
        createNoAction = "other";
        return;
      }
      const verdict: CreateVerdictCreate = proposed;
      const persisted: CreatePersistResult = await step.run("create-persist", async () =>
        runCreatePersistStep({
          repoRoot,
          installationToken,
          runStartedAt,
          octokit: new Octokit({ auth: installationToken }),
          logger,
          verdict,
          // The arm resolves the verdict's page from this list, so a missing page is its own mirrored refusal.
          patterns: patternRows,
        }),
      );
      if (persisted.kind === "opened") {
        createOutcome = "opened";
        createPr = persisted.pr;
        return;
      }
      recordCreateRefusal(persisted);
    };

    if (clusterResult.clusters.length === 0 || clusterUnusable !== null || (inputSource === "patterns" && proposals.length === 0)) {
      if (allowCreate && clusterUnusable === null) await runCreateArm();
      await step.run("sentry-heartbeat-ok-no-clusters", () =>
        postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger }),
      );
      emitOutcomeMarker({ trigger, run_id: runId,
        status: noClusterStatus,
        ...(clusterUnusable === null ? {} : { cluster_unusable: clusterUnusable }),
        corpus_count: corpus.entries.length,
        clusters_proposed: clusterResult.clusters.length,
        clusters_opened: 0,
        corpus_input_bytes: corpusInputBytes,
        // `undefined` (not `[]`) when nothing was refused, so a scheduled-path row keeps its exact key set.
        refusals: refusals.length > 0 ? refusals : undefined,
        refusal_detail: refusalDetail.length > 0 ? refusalDetail : undefined,
        ...patternsMarker(),
        ...createMarker(),
      });
      return { ok: true, status: noClusterStatus };
    }

    // FR9-FR18: apply clusters and open PRs
    clustersProposed = clusterResult.clusters.length;

    // The skill files this run may draft: the scan records only these exact paths. The allowlist
    // check is the module-level `assertAllowedTarget` (the handler keeps its two inline sites).
    const skillScanTargets = [
      ...new Set(
        proposals
          .filter((c) => c.target_path.startsWith(SKILL_TARGET_PREFIX) && assertAllowedTarget(c.target_path) === null)
          .map((c) => c.target_path),
      ),
    ];

    for (const [clusterIndex, proposed] of proposals.entries()) {
      const clusterHash = computeClusterHash(proposed.source_learnings);
      // Derived from the MEMOIZED run start, never a fresh Date — the branch
      // name embeds this suffix and the helper's replay-resume is keyed on
      // the branch, so a replay crossing UTC midnight must not re-key it.
      const dateSuffix = runStartedAt.slice(0, 10);

      // #10552: the server derives the diff from the real HEAD text; the model only names
      // an anchor and the lines to insert. A target already drafted successfully this run
      // is refused: both PRs would fork from the same base and both append a promotion-log
      // row, so the second would conflict. HEAD is main at every draft: the apply step
      // ends with reset --hard, clean and a checked `checkout main`.
      const draft: DraftOutcome = draftedTargets.has(proposed.target_path)
        ? { kind: "refused", reason: "edit-target-duplicate" }
        : await step.run(
        `draft-edit-${clusterHash.slice(0, 8)}`,
        async (): Promise<DraftOutcome> => {
        // The allowlist must precede any `git show` on a model-supplied path, so this
        // site moved here from the apply step (which keeps its own: it builds
        // `join(repoRoot, target_path)` and `allowedPaths` from the string again).
        if (!TARGET_ALLOW_RE.test(proposed.target_path)) {
          // `target_path` is model-supplied and this branch fires PRECISELY when the
          // allowlist has just rejected it, so it is arbitrary by construction. Both sinks
          // reach Better Stack and `util.inspect` passes U+2028 through RAW, hence the strip.
          const refusedTarget = safeDetail(redactGithubSourcedText(proposed.target_path));
          logger.warn({ fn: "cron-compound-promote", path: refusedTarget }, "target-path-refused");
          reportSilentFallback(new Error("target_path not in allowlist"), {
            feature: "cron-compound-promote", op: "target-path-refused",
            extra: { path: refusedTarget },
          });
          return { kind: "refused", reason: "target-path-refused" };
        }
        const apiKey = process.env.ANTHROPIC_API_KEY;
        if (!apiKey) throw new Error("ANTHROPIC_API_KEY not set");
        const { indexText, corpusText } = await readAlwaysLoaded(repoRoot);
        // Each cluster is measured independently against main, so two clusters that each
        // pass could together exceed the ceiling: divide the headroom by the clusters left.
        const headroomBytes = Math.floor(
          Math.max(0, PROPOSE_ALWAYS_LOADED_BUDGET - measureAlwaysLoadedBytes(indexText, corpusText)) /
            (proposals.length - clusterIndex),
        );
        const result = await draftAdditiveEdit({
          cluster: proposed, repoRoot, apiKey, runId, corpusSummaries, headroomBytes,
        });
        if (!result.ok) {
          logger.warn(
            { fn: "cron-compound-promote", hash: clusterHash, reason: result.reason, cause: result.cause },
            "draft-edit-refused",
          );
          // MESSAGE path (err = null) with TAGS, on purpose: on the Error path the pino mirror
          // captures the same Error first and Sentry drops the tagged capture, so `op`, the
          // reason and the cause never arrive (server/anthropic-credit.ts, #8629). `reason` and
          // `cause` are closed vocabularies, so they are safe as low-cardinality tags.
          reportSilentFallback(null, {
            feature: "cron-compound-promote", op: "draft-edit-refused",
            message: `draft edit refused: ${result.reason} (${result.cause})`,
            tags: { reason: result.reason, cause: result.cause, ...("stopTags" in result ? result.stopTags : {}) },
            extra: {
              cluster_hash: clusterHash,
              // Bare integers (a length is not model text). Quorum refusals only: the counts
              // separate "the model proposed too few" from "normalisation dropped paths".
              ...(result.reason === "quorum-not-met"
                ? {
                    source_count: result.sourceCount,
                    proposed_count: proposed.raw_source_count,
                  }
                : {}),
            },
          });
          return { kind: "refused", reason: result.reason };
        }
        return { kind: "drafted", diff: result.diff };
        },
      );
      if (draft.kind === "drafted") draftedTargets.add(proposed.target_path);
      // The ONLY assignment of `proposed_diff_unified`: it comes from the derived diff.
      // Built field by field, never with a spread: a model-supplied extra property (the phase-1
      // schema no longer offers `proposed_diff_unified`, but the parse is a cast) must not be
      // able to ride into the apply step and override the derived diff.
      const cluster: Cluster = {
        cluster_hash: proposed.cluster_hash,
        tier: proposed.tier,
        target_path: proposed.target_path,
        source_learnings: proposed.source_learnings,
        rationale: proposed.rationale,
        proposed_diff_unified: draft.kind === "drafted" ? draft.diff : "",
      };

      // #10552: one run-wide scan of the open PRs' changed files, taken lazily (only a DRAFTED skill
      // cluster needs it, so suppressed, duplicate, sub-quorum and refused clusters and an
      // AGENTS.rules.md-only run make zero pulls requests) and shared by every skill cluster. It is
      // a memoized step, assigned OUTSIDE any step callback. The verdict is made here too, so the
      // apply callback only reads a constant; a scan the step could not complete throws and the
      // run retries, it is never read as "no conflict".
      // The scan and the verdict share `needsSkillGuard`, so a drafted skill cluster always gets a
      // verdict. The scan's target set is built separately (prefix AND allowlist), so a drafted target
      // outside it is `unverifiable` (`targets`), never clear: that branch is a tripwire, unreachable
      // today because the draft step already refuses an off-allowlist target.
      const needsSkillGuard = draft.kind === "drafted" && proposed.target_path.startsWith(SKILL_TARGET_PREFIX);
      let skillVerdict: SkillVerdict | null = null;
      if (needsSkillGuard) {
        skillScan ??= await step.run("skill-conflict-scan", async () =>
          scanOpenPrSkillPaths({
            octokit: new Octokit({ auth: installationToken }),
            owner: REPO_OWNER,
            repo: REPO_NAME,
            targets: skillScanTargets,
          }),
        );
        skillVerdict = skillConflictVerdict(skillScan, proposed.target_path);
      }

      // A refused draft skips the apply step.
      const outcome: ClusterOutcome = draft.kind === "refused"
        ? { kind: "refused", reason: draft.reason }
        : await step.run(
        `apply-and-pr-${clusterHash.slice(0, 8)}`,
        async (): Promise<ClusterOutcome> => {
        const octokit = new Octokit({ auth: installationToken });

        if (!TARGET_ALLOW_RE.test(cluster.target_path)) {
          // `cluster.target_path` is model-supplied and this branch fires
          // PRECISELY when the allowlist has just rejected it, so it is
          // arbitrary by construction — the tool schema declares it `{type:
          // "string"}` with no pattern and no maxLength. Both sinks below reach
          // Better Stack (the ctx logger via journald/Vector, reportSilentFallback
          // via the app's pino instance), and `util.inspect` passes U+2028
          // through RAW, so the un-stripped form defeats the separator handling
          // `stripControl` exists for. Same write-boundary class as the
          // diff-path refusal below; swept here rather than left for later.
          const refusedTarget = safeDetail(redactGithubSourcedText(cluster.target_path));
          logger.warn({ fn: "cron-compound-promote", path: refusedTarget }, "target-path-refused");
          reportSilentFallback(new Error("target_path not in allowlist"), {
            feature: "cron-compound-promote", op: "target-path-refused",
            extra: { path: refusedTarget },
          });
          return { kind: "refused", reason: "target-path-refused" };
        }

        if (cluster.proposed_diff_unified.length > MAX_DIFF_BYTES) {
          logger.warn({ fn: "cron-compound-promote" }, "diff-size-exceeded");
          return { kind: "refused", reason: "diff-size-exceeded" };
        }

        // #8274: derive the affected paths from git itself. The previous
        // `+++ b/` filter was vacuous — `git apply` strips ONE leading
        // component whatever it is, so `+++ x/…` wrote files it never saw.
        const pathVerdict = await checkDiffPaths(cluster.proposed_diff_unified, repoRoot);
        if (!pathVerdict.ok) {
          const reason = `diff-${pathVerdict.reason}`;
          const shape = diffShape(cluster.proposed_diff_unified);
          // `detail` is DELIBERATELY absent from this line. It used to be passed
          // bare, which was harmless only while `verdict.detail` was already the
          // 200-char capped form; #8427 widens it to the untruncated
          // `stripControl` string, and this `logger` is the Inngest ctx
          // ProxyLogger — journald -> Vector -> the SAME Better Stack source the
          // marker uses. Passing it here would ship an unredacted, unclassified,
          // 64 KB-capable attacker-influenced string to the exact sink the
          // marker's transform exists to protect. The marker now carries it,
          // redacted, classified and capped, which is the point of this change.
          logger.warn(
            { fn: "cron-compound-promote", hash: clusterHash, reason, ...shape },
            "diff-path-refused",
          );
          // MESSAGE path with TAGS (see draft-edit-refused above): on the Error path the `op` that
          // tells `diff-underivable-apply` from `edit-derive-failed` never reaches Sentry.
          reportSilentFallback(null, {
            feature: "cron-compound-promote",
            op: "diff-path-refused",
            message: `diff refused: ${pathVerdict.reason}`,
            tags: { reason },
            // safeDetail, not the bare value: Sentry keeps the FULL path for
            // forensics but still gets the control-strip and the 200-char cap.
            extra: {
              cluster_hash: clusterHash,
              reason,
              // redact THEN cap. reportSilentFallback's logger is the app's main
              // pino instance, which reaches the SAME Better Stack source as the
              // marker — so "it only goes to Sentry" was never true, and
              // `safeDetail` alone does not scrub credential shapes.
              detail: safeDetail(redactGithubSourcedText(pathVerdict.detail)),
              ...shape,
            },
          });
          // `detail` deliberately NOT returned: see the ClusterOutcome comment.
          return { kind: "refused", reason: reason, ...shape };
        }

        if (cluster.target_path === "AGENTS.rules.md" && diffRemovesHardRule(cluster.proposed_diff_unified)) {
          logger.warn({ fn: "cron-compound-promote", hash: clusterHash }, "agents-core-hr-rule-edit-refused");
          reportSilentFallback(new Error("Cluster proposes hr- rule edit"), {
            feature: "cron-compound-promote", op: "agents-core-hr-rule-edit-refused",
            extra: { cluster_hash: clusterHash },
          });
          return { kind: "refused", reason: "agents-core-hr-rule-edit-refused" };
        }

        // #10552: the verdict was made OUTSIDE this callback from the run-wide scan (one memoized
        // step shared by every skill cluster). WARN, not info: `app_container_warn_filter` keeps
        // level >= 40, so an info line never reaches Better Stack and the exit would be invisible.
        if (skillVerdict !== null && skillVerdict.kind === "conflict") {
          logger.warn(
            {
              fn: "cron-compound-promote",
              hash: clusterHash,
              pr: Number.isInteger(skillVerdict.pr) ? skillVerdict.pr : undefined,
              target: cluster.target_path,
            },
            "skill-conflict-guard-refused",
          );
          return { kind: "refused", reason: "skill-conflict-guard" };
        }
        if (skillVerdict !== null && skillVerdict.kind === "unverifiable") {
          logger.warn(
            { fn: "cron-compound-promote", hash: clusterHash, bound: skillVerdict.bound },
            "skill-conflict-guard-unverifiable",
          );
          // MESSAGE path (err = null) with TAGS: see draft-edit-refused above (#8629).
          reportSilentFallback(null, {
            feature: "cron-compound-promote", op: "skill-conflict-guard-unverifiable",
            message: `skill conflict scan incomplete: ${skillVerdict.bound}`,
            tags: { bound: skillVerdict.bound },
            extra: { cluster_hash: clusterHash },
          });
          return { kind: "refused", reason: "skill-conflict-guard-unverifiable" };
        }

        const branchName = `${PROMOTE_BRANCH_PREFIX}${clusterHash}-${dateSuffix}`;
        if (!BRANCH_SHAPE_RE.test(branchName)) {
          logger.warn({ fn: "cron-compound-promote", branch: branchName }, "branch-name-shape-failed");
          return { kind: "refused", reason: "branch-name-shape-failed" };
        }

        // PRE-apply measurement for the shrink floor below. The byte budget
        // was upper-bound only: a diff that removed every line of the corpus
        // and left a 0-byte file was a "content edit" to every gate (allowlisted
        // path, no structural op, under the ceiling). diffRemovesHardRule saw
        // only `hr-` removals, so deleting every cq-/wg-/rf-/pdr-/cm- rule was
        // refused by nothing, and a SKILL.md target had no content guard at all.
        // The derived path set must be exactly the declared target.
        // `target_path` is MODEL-SUPPLIED and every downstream content guard
        // (diffRemovesHardRule, the shrink floor) is keyed on it -- so a diff
        // that DECLARES a SKILL.md target but EDITS AGENTS.rules.md skipped
        // both while the allowlist passed each path individually. Explicit
        // now; it was only implicitly bounded by safeCommitAndPr staging the
        // declared target alone.
        const offTarget = pathVerdict.paths.find((p) => p !== cluster.target_path);
        if (offTarget !== undefined) {
          logger.warn(
            { fn: "cron-compound-promote", hash: clusterHash, target: cluster.target_path, path: safeDetail(offTarget) },
            "diff-path-off-target",
          );
          return { kind: "refused", reason: "diff-path-off-target" };
        }
        const targetPathAbs = join(repoRoot, cluster.target_path);
        // Refuse rather than throw: a model-supplied `target_path` naming a
        // SKILL.md that does not exist passes TARGET_ALLOW_RE, and an ENOENT
        // escaping this step would retry a deterministic failure and land
        // the whole run as `error` with the remaining clusters abandoned.
        let preTargetText: string;
        try {
          preTargetText = await readFile(targetPathAbs, "utf8");
        } catch {
          logger.warn({ fn: "cron-compound-promote", hash: clusterHash, target: cluster.target_path }, "target-missing");
          return { kind: "refused", reason: "target-missing" };
        }
        const preTargetBytes = Buffer.byteLength(preTargetText, "utf8");
        const preCorpus = await readAlwaysLoaded(repoRoot);
        const preRuleCount = ruleLineCount(preCorpus.corpusText);

        const applied = await applyDiffToWorkspace(cluster.proposed_diff_unified, repoRoot);
        if (!applied) {
          logger.warn({ fn: "cron-compound-promote", hash: clusterHash }, "git-apply-check-failed");
          reportSilentFallback(new Error("git apply --check failed"), {
            feature: "cron-compound-promote", op: "git-apply-check-failed",
          });
          return { kind: "refused", reason: "git-apply-check-failed" };
        }

        // Post-apply byte budget check (frontmatter-stripped basis, #6794 —
        // mirrors the commit gate exactly).
        const post = await readAlwaysLoaded(repoRoot);
        const postBytes = measureAlwaysLoadedBytes(
          post.indexText,
          post.corpusText,
        );
        if (postBytes > MAX_ALWAYS_LOADED_BYTES) {
          logger.warn({ fn: "cron-compound-promote", bytes: postBytes }, "byte-budget-overflow");
          reportSilentFallback(new Error("Post-apply byte budget exceeded"), {
            feature: "cron-compound-promote", op: "byte-budget-overflow",
            extra: { bytes: postBytes, cap: MAX_ALWAYS_LOADED_BYTES },
          });
          await spawnGit(["checkout", "--", "."], { cwd: repoRoot });
          return { kind: "refused", reason: "byte-budget-overflow" };
        }

        // SHRINK FLOOR — the lower bound the ceiling above never had. A
        // promotion is ADDITIVE by contract (ADR-092 / AP-017), so the rule
        // count may never fall, and the target may not lose more than a
        // rewording's worth of bytes. This is the one check that converts an
        // implicit rename, a binary overwrite and a truncation-to-empty from
        // silent corpus destruction into a logged refusal, whatever gate they
        // slipped past upstream — it asserts the PROPERTY on the tree, not a
        // proxy on the diff.
        const postRuleCount = ruleLineCount(post.corpusText);
        const postTargetBytes = Buffer.byteLength(await readFile(targetPathAbs, "utf8"), "utf8");
        if (
          promotionShrankTarget({
            rulesBefore: preRuleCount,
            rulesAfter: postRuleCount,
            bytesBefore: preTargetBytes,
            bytesAfter: postTargetBytes,
          })
        ) {
          logger.warn(
            {
              fn: "cron-compound-promote",
              hash: clusterHash,
              rules_before: preRuleCount,
              rules_after: postRuleCount,
              bytes_before: preTargetBytes,
              bytes_after: postTargetBytes,
            },
            "corpus-shrink-refused",
          );
          reportSilentFallback(new Error("promotion shrank its target"), {
            feature: "cron-compound-promote", op: "corpus-shrink-refused",
            extra: { rules_before: preRuleCount, rules_after: postRuleCount, bytes_before: preTargetBytes, bytes_after: postTargetBytes },
          });
          await spawnGit(["checkout", "--", "."], { cwd: repoRoot });
          return { kind: "refused", reason: "corpus-shrink-refused" };
        }

        // Audit log row — atomic O_APPEND write instead of existsSync→read→
        // concat→writeFile, which CodeQL flags as a TOCTOU race
        // (js/file-system-race: the file can change between the existence check
        // and the rewrite, clobbering a concurrent append). promotion-log.md is
        // repo-committed so it always exists at runtime; appendFile also creates
        // it if absent, so the prior existsSync guard was redundant.
        const logPath = join(repoRoot, "knowledge-base", "project", "learnings", "promotion-log.md");
        const row = `\n| ${dateSuffix} | ${clusterHash} | ${cluster.target_path} | ${cluster.source_learnings.length} | pending | ${cluster.tier} | (PR pending) |\n`;
        await appendFile(logPath, row);

        // Persist via safeCommitAndPr (#5111) — per-cluster branch override,
        // commit trailers via commitBody, draft PR with mergeMode "none"
        // (human review required; the helper never touches merge endpoints).
        // Gains the deletion guard, dirty-index precondition, and dropped-
        // path warn. Replay caveat: a crash-replay of this step re-runs
        // applyDiffToWorkspace BEFORE the helper, so a crash AFTER commit
        // fails the re-apply `--check` and early-returns above — the
        // helper's branch-keyed replay-resume covers only crashes inside
        // its own push/PR tail. The whole cluster step is memoized, so a
        // COMPLETED cluster never re-executes.
        const titleLine = `chore(self-healing): promote cluster ${clusterHash} to ${cluster.target_path}`;
        const trailer = [
          `Bot-Author: compound-promotion-loop@${process.env.GITHUB_SHA ?? "local"}`,
          `Source-Learnings: ${cluster.source_learnings.join(",")}`,
          `Threshold-Hit: ${cluster.source_learnings.length}/${PROMOTION_QUORUM}`,
          `Cluster-Hash: ${clusterHash}`,
          `Tier: ${cluster.tier}`,
        ].join("\n");
        const prBody =
          `Promoted by compound-promotion-loop. Source learnings: ${cluster.source_learnings.join(" ")}. ` +
          `Tier: ${cluster.tier}. Cluster-Hash: ${clusterHash}. ` +
          `Reviewer: verify the diff respects cq-agents-md-tier-gate and cq-agents-md-why-single-line; ` +
          `merge to apply, close to reject.\n\nhuman review required` +
          agentsPointerNote(cluster.target_path, cluster.proposed_diff_unified);

        const result = await safeCommitAndPr({
          spawnCwd: repoRoot,
          installationToken,
          cronName: "cron-compound-promote",
          commitMessage: titleLine,
          commitBody: trailer,
          allowedPaths: [
            cluster.target_path,
            "knowledge-base/project/learnings/promotion-log.md",
          ],
          runStartedAt,
          scheduledIssueLabel: SENTRY_MONITOR_SLUG,
          branchName,
          prTitle: promotePrTitle(clusterHash, dateSuffix),
          prBody,
          prDraft: true,
          prLabels: ["self-healing/auto"],
          syntheticChecks: {
            // `test` is DELIBERATELY EXCLUDED for this cron — the #8203
            // doctrine applied one cron over. `test` carries the corpus
            // linters (lint-agents-rule-budget, lint-agents-enforcement-tags,
            // lint-migrated-rule-ids, lint-agents-compound-sync), which are
            // CONTENT-SCOPED over AGENTS.rules.md — the surface this cron
            // writes. Synthesizing green for it fabricates the one verdict
            // that can refuse a bad rule edit. The App-token push triggers
            // real CI (#8166), so the context is EARNED by the real run; a
            // draft PR with mergeMode "none" loses nothing by waiting on it.
            names: SYNTHETIC_CHECK_NAMES.filter((n) => n !== "test"),
            summary: "self-healing/auto promotion — operator review required",
          },
          mergeMode: "none",
          octokit,
          logger,
        });

        // Non-committed exits (deletion-guard, dirty-index, no-changes after
        // an allowlist drop, …) leave this cluster's applied diff and its
        // promotion-log row UNSTAGED in the worktree. The pre-#5111 throwing
        // git pipeline halted the loop here; the non-throwing helper
        // continues — so reset the worktree or cluster A's residue rides
        // into cluster B's commit (promotion-log.md is in EVERY allowlist).
        // UNCONDITIONAL, not only on the non-committed branch. checkDiffPaths
        // permits a multi-file diff while `allowedPaths` stages only the
        // target, so a committed cluster can still leave a second allowlisted
        // file dirty — and it rode into the next cluster's commit. reset
        // --hard after a successful commit is a no-op for the committed
        // content and discards exactly that residue. The clone is ephemeral.
        await spawnGit(["reset", "--hard", "HEAD"], { cwd: repoRoot });
        await spawnGit(["clean", "-fd"], { cwd: repoRoot });
        const back = await spawnGit(["checkout", "main"], { cwd: repoRoot });
        if (back.exitCode !== 0) {
          // A failed return to main leaves the NEXT cluster branching from
          // this cluster's tip, so cluster A's commit lands inside B's PR.
          throw new Error(`checkout main failed between clusters (rc ${back.exitCode})`);
        }
          if (result.status === "committed") {
            return { kind: "opened" };
          }
          // Previously unlogged and uncounted: a non-committed exit
          // (deletion-guard, dirty index, no changes after an allowlist drop)
          // left the run reporting zero opened and zero refusals.
          logger.warn(
            { fn: "cron-compound-promote", hash: clusterHash, status: result.status },
            "cluster-not-committed",
          );
          return { kind: "refused", reason: `not-committed-${result.status}` };
        },
      );

      // Accumulate from the MEMOIZED return value, in the handler body (see `record`).
      record(clusterHash, outcome);
    }

    if (allowCreate) await runCreateArm();

    await step.run("sentry-heartbeat", () => postSentryHeartbeat({ ok: true, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger }));
    emitOutcomeMarker({ trigger, run_id: runId,
      status: "completed",
      corpus_count: corpus.entries.length,
      clusters_proposed: clusterResult.clusters.length,
      clusters_opened: clustersOpened,
      refusals,
      refusal_detail: refusalDetail,
      corpus_input_bytes: corpusInputBytes,
      ...patternsMarker(),
      ...createMarker(),
    });
    return { ok: true, status: "completed", clustersOpened };
  } catch (err) {
    // A thrown non-Error (a string, null, a rejected promise value) has no
    // `.message`; normalise once so every consumer below reads a real Error.
    const e = err instanceof Error ? err : new Error(String(err));
    // Which stage died: only the ledger read flips `ledger_read` to failed; a later-stage error keeps `ok`.
    if (stage === "ledger-read") ledgerRead = "failed";
    if (installationToken) {
      e.message = redactToken(e.message, installationToken);
    }
    // `redactToken` above knows only the CURRENT installation token, and
    // Sentry's exception value is not content-scrubbed (server/sentry-scrub.ts
    // is key-based) — so the shape scrub runs once here for both sinks.
    const scrubbed = redactGithubSourcedText(e.message);
    reportSilentFallback(e, {
      feature: "cron-compound-promote",
      op: "handler-top-level",
      message: scrubbed,
    });
    try {
      await postSentryHeartbeat({ ok: false, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-compound-promote", logger });
    } catch {
      // best-effort
    }
    emitOutcomeMarker({
      trigger,
      run_id: runId,
      status: "error",
      corpus_count: corpusCount,
      clusters_proposed: clustersProposed,
      clusters_opened: clustersOpened,
      refusals,
      refusal_detail: refusalDetail,
      corpus_input_bytes: corpusInputBytes,
      // Which stage died, so four `error` weeks are a named cause rather than
      // an undecidable one for the #8293 gate. Bounded and scrubbed: the
      // message can carry a model-rendered path.
      error_class: err instanceof Error ? e.constructor.name : typeof err,
      error_message: safeDetail(scrubbed),
      ...patternsMarker(),
      ...createMarker(),
    });
    return { ok: false, status: "error" };
  } finally {
    await teardownEphemeralWorkspace(ephemeralRoot);
  }
}

// =============================================================================
// Registration
// =============================================================================

export const cronCompoundPromote = inngest.createFunction(
  {
    id: "cron-compound-promote",
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    triggers: [
      { cron: "0 0 * * 0" },
      { event: "cron/compound-promote.manual-trigger" },
    ],
  },
  cronCompoundPromoteHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
