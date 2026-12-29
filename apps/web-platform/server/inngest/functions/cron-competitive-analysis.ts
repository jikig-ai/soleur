// TR9 PR-10 (closes #4448) — Migrated from the GHA scheduled-competitive-analysis
// workflow (deleted in the same PR per TR9 I-13 hygiene). Fifth handler
// ported via the claude-code-spawn pattern; structural template is PR-7's
// cron-roadmap-review.ts (closest sibling — same WebSearch+WebFetch+Task
// allowlist cohort and same dual-side-effect shape: filing an issue AND
// opening a follow-up PR, persisted handler-side via safeCommitAndPr
// since #5111).
//
// ADR-033 invariants (binding all cron-*.ts files):
//   I1 — claude binary spawned INSIDE step.run (Inngest replay memoization).
//   I2 — Operator ANTHROPIC_API_KEY only; never founder BYOK. Enforced at
//        build time by test/server/cron-no-byok-lease-sweep.test.ts.
//   I3 — AbortSignal aborts at MAX_TURN_DURATION_MS (50 min). Manual
//        SIGTERM→SIGKILL escalation via process-group kill (detached:true).
//   I4 — claude binary resolved at spawn time via filesystem checks; the
//        CLAUDE_BIN env var is the override hatch for fresh-host bootstraps.
//   I5 — Deterministic step.run return shape: {ok, exitCode, signal,
//        abortedByTimeout, durationMs}. stdout is NOT captured.
//   I6 — Event payloads emitted by cron-*.ts MUST carry actor: "platform".
//        (This handler emits none.)
//
// NAME NOTE: Sentry monitor slug "scheduled-competitive-analysis" is NEW —
// the GHA predecessor had NO Sentry check-in (it ran on GHA's runner pool).
// The new Terraform resource sentry_cron_monitor.scheduled_competitive_analysis
// is added in the same PR (apps/web-platform/infra/sentry/cron-monitors.tf).
//
// SHAPE DIFF vs PR-7 cron-roadmap-review.ts:
//   - --model claude-opus-5-6 — competitive-analysis
//     skill uses opus for cross-tier landscape reasoning.
//   - --max-turns 60 (was 45) — multi-tier fan-out (tiers 0,3) plus
//     index + N shard writes and the 4-specialist cascade.
//   - --allowedTools adds Task to PR-7's set (Bash,Read,Write,Edit,Glob,Grep,
//     WebSearch,WebFetch + Task) — competitive-analysis skill delegates
//     per-tier scans via sub-agent invocations.
//   - Cron: monthly 1st @ 09:00 UTC (was weekly Monday).
//   - Side-effect class: issue-creator + pr-creator (persistence runs
//     handler-side via safeCommitAndPr after the eval — #5111; the prompt
//     forbids the spawned claude from running git/gh-pr verbs).
//
// PLUGIN-LOADING — Verbatim PR-5/PR-7 ephemeral-workspace pattern:
//   - repo/                          (in-handler `git clone --depth=1`)
//   - repo/plugins/soleur            (the clone's tracked tree; never loaded — #12824)
//   - repo/.claude/settings.json     (DEFAULT_SETTINGS overlay)
// Plugin resolution under headless `--print` requires the explicit
// `--plugin-dir` flag, which the substrate sets to the read-only deployed root (`loadPlugin: true`, #12824) — the
// plugins/soleur dir is NOT auto-discovered from spawn cwd in headless mode (the
// interactive marketplace/enabledPlugins trust flow does not run under --print).
// See #4993 / #4987.
//
// GH TOKEN — installation token minted via createProbeOctokit() →
// installation discovery → generateInstallationToken(installation.id), narrowed
// to DEFAULT_CRON_TOKEN_PERMISSIONS scoped to [REPO_NAME] (#5199).
// Injected as GH_TOKEN so the spawned claude can run the allowlisted
// `gh issue create` + `gh label` verbs (persistence runs handler-side via
// safeCommitAndPr — #5111; the prompt forbids git/gh-pr verbs and the
// containment hook denies `gh api`).

import {
  redactToken,
  mintInstallationToken,
  deferIfTier2Cron,
  artifactCommittedSince,
  digestIssueExistsForDate,
  injectRunDate,
  postSentryHeartbeat,
  resolveOutputAwareOk,
  ensureScheduledAuditIssue,
  finalizeOutputAwareHeartbeat,
  deferDeployOnFinalAttempt,
  unwrapSetupVerdict,
  type WorkspaceSetupVerdict,
  DEFAULT_CRON_TOKEN_PERMISSIONS,
  REPO_NAME,
  type HandlerArgs,
} from "./_cron-shared";
import {
  setupEphemeralWorkspace,
  teardownEphemeralWorkspace,
  spawnClaudeEval,
  makeThrewSpawnResult,
  type SpawnResult,
} from "./_cron-claude-eval-substrate";
import { safeCommitAndPr } from "./_cron-safe-commit";
import {
  emitCronDedupSkip,
  emitCronDigestLiveness,
  emitCronPersistSkipped,
  type CronDigestLivenessMarker,
} from "@/server/cron-liveness-marker";
import { inngest } from "@/server/inngest/client";
import { reportSilentFallback } from "@/server/observability";
import { AUDIT_CLI_ARGS } from "@/server/inngest/model-tiers";
import { CLAUDE_EVAL_THROTTLE } from "@/server/inngest/cron-budgets";
import { CRON_GIT_CONFIG_PIN } from "@/server/host-git";

// =============================================================================
// Constants
// =============================================================================

const SENTRY_MONITOR_SLUG = "scheduled-competitive-analysis";

// Token-lifetime floor passed to generateInstallationToken: claude-eval's
// 50-min wall-clock budget + 10-min slack for setup + teardown + retry.
const TOKEN_MIN_LIFETIME_MS = 50 * 60 * 1000 + 10 * 60 * 1000;

// 50 min wall-clock budget. Math: 50min / 60turns = ~1.1 min/turn,
// above the 0.75 min/turn floor. Exported for test parity
// (cron-competitive-analysis.test.ts imports to avoid hard-coded timing
// drift across SUT tuning).
export const MAX_TURN_DURATION_MS = 50 * 60 * 1000;
export { KILL_ESCALATION_MS } from "./_cron-claude-eval-substrate";

// claude-code spawn argv. `--` is load-bearing per #4017 bug 8/8 (variadic
// --allowedTools consumes the prompt as a tool name without the end-of-
// options marker). The prompt is the SOLE positional argument after `--`.
//
// HISTORICAL GHA contract (scheduled-competitive-analysis.yml, removed by the
// TR9 Inngest migration — this file is now authoritative, there is no mirror):
//   --model claude-opus-5-6
//   --max-turns 45
//   --allowedTools Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch,Task
const CLAUDE_CODE_FLAGS = [
  "--print",
  ...AUDIT_CLI_ARGS,
  "--max-turns",
  "60",
  "--allowedTools",
  "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch,Task,Skill",
  "--",
];

// Verbatim prompt extracted from
// .github/workflows/scheduled-competitive-analysis.yml lines 67-95 (the
// `prompt: |` block body, 12-space YAML indentation stripped). #5111
// removed the prompt-level commit block (the platform persists
// handler-side via safeCommitAndPr — the #5091 consolidation pattern).
// Verbatim-extraction discipline: anchor strings ("MILESTONE RULE:",
// "Run /soleur:competitive-analysis --tiers 0,3", the PERSISTENCE
// directive's opening line (quoted only inside the prompt so the test's
// whole-file anchor cannot be satisfied by this comment),
// "[Scheduled] Competitive Analysis", "scheduled-competitive-analysis",
// "competitive-intelligence.md") asserted by the test suite to catch
// silent paraphrasing across plan→work cycles.
export const COMPETITIVE_ANALYSIS_PROMPT = `IMPORTANT: This is an automated CI workflow. The AGENTS.md rule
Do NOT push directly to main.

MILESTONE RULE: Every gh issue create command must include --milestone "Post-MVP / Later".

Run /soleur:competitive-analysis --tiers 0,3 on this repository.
After your analysis is complete, create a GitHub issue titled
"[Scheduled] Competitive Analysis - {{RUN_DATE}}"
with the label "scheduled-competitive-analysis" summarizing your findings.

SEGMENT B GUARDRAILS (#13980 — standing policy; retain after Wave 2b):
- Pricing guard: NEVER add a public Soleur price, dollar tier table, or "$49/$149/$499" figure to knowledge-base/product/pricing-strategy.md — commercial terms during beta are principles-only and agreed per partner.
- Battlecards: follow the Segment B Tier 0 primary deal alternatives (Dev Agencies & Freelancers, Fractional CTOs, DIY AI Builders, Devin/Cofounder, Cursor) and keep Tier 3 CaaS battlecards marked as Phase 2+ vision competitors. Category-benchmark Tier 0 rows (Dev Agencies & Freelancers, Fractional CTOs) do not require per-vendor WebFetch sweeps.
- Queue rows: rows appended to knowledge-base/marketing/seo-refresh-queue.md may only be Segment B topics or Segment B Tier 0 primary deal alternatives (Dev Agencies & Freelancers, Fractional CTOs, DIY AI Builders, Devin/Cofounder, Cursor). NEVER add a Tier 3 CaaS (Company-as-a-Service) comparison row, and never a row whose topic states a Soleur price — the content generator publishes these rows and Guard 1 blocks them.
- Financial-claim guard (OD-08, #14514): NEVER emit banned claims from knowledge-base/marketing/brand-guide.md — specifically unqualified "hard cap", "never above the monthly limit", "no automatic overage", "no surprise overage", "stops in-flight billing within one turn", "no middle layer", or "match to the cent" — in competitive-intelligence.md, competitive-intelligence/, pricing-strategy.md, battlecards/, content-strategy.md, or seo-refresh-queue.md. Always describe spending limits accurately (new work pauses at your monthly limit until approved; running work finishes; connected provider accounts bill directly under their own limits).

Cascade forwarding: Pass the Segment B guardrails above verbatim into the Task prompts for soleur:product:competitive-intelligence and its Phase 2 cascade specialists.

PERSISTENCE: Do NOT run git add, git commit, git push, or gh pr create/merge.
The platform commits and opens a PR for your changes automatically after the run.
Only changes under knowledge-base/product/competitive-intelligence.md and knowledge-base/product/competitive-intelligence/ (the report index + its shard files), knowledge-base/marketing/content-strategy.md, knowledge-base/product/pricing-strategy.md, knowledge-base/sales/battlecards/, and knowledge-base/marketing/seo-refresh-queue.md are persisted — keep all edits inside those paths.
Creating the analysis issue above is REQUIRED: the platform only persists your changes after it verifies the issue exists.
`;

// Persistence allowlist (#5111): the full cascade write-set, NOT just the
// report file — the Cascade Delegation Table in
// plugins/soleur/agents/product/competitive-intelligence.md routes findings
// to growth-strategist (content-strategy.md), pricing-strategist
// (pricing-strategy.md), deal-architect (battlecards/), and
// programmatic-seo-specialist (seo-refresh-queue.md). This is a deliberate widening: the old prompt
// committed ONLY competitive-intelligence.md and silently discarded the
// cascade outputs. The agent file's CASCADE LIMIT-4 comment caps the
// specialist fan-out at 4 — widening the cascade there requires widening
// this list in lockstep.
// #6750 (ADR-126 amendment) — this producer's class, single-sourced against
// scripts/cron-artifact-age.sh's `class` column by a parity test so the shell
// detector and the handler's liveness table cannot drift apart silently.
//
// Read by cron-safe-commit-parity.test.ts as SOURCE TEXT rather than imported:
// importing a handler pulls its whole static graph (server/inngest/client.ts)
// into the test, which throws `INNGEST_SIGNING_KEY missing at startup` at module
// eval under CI's env. Exported so the declaration is an explicit part of the
// module contract rather than an unread local.
export const PRODUCER_CLASS = "B";

// Single-sourced so the freshness probe below cannot drift from the message
// safeCommitAndPr actually writes — and so both agree with the detector's
// anchor_regex column.
const COMMIT_MESSAGE = "docs: update competitive intelligence report";

export const COMPETITIVE_ANALYSIS_ALLOWED_PATHS = [
  "knowledge-base/product/competitive-intelligence.md",
  // Trailing-slash dir entry is REQUIRED: isPathAllowed is a bare
  // startsWith, so the ".md" file entry never matches shard paths and a
  // bare dir stem would also match "competitive-intelligence-evil/".
  "knowledge-base/product/competitive-intelligence/",
  "knowledge-base/marketing/content-strategy.md",
  "knowledge-base/product/pricing-strategy.md",
  "knowledge-base/sales/battlecards/",
  "knowledge-base/marketing/seo-refresh-queue.md",
] as const;

// Spawn-env allowlist (NOT a denylist). PR-5 shape verbatim — the keys
// below are the COMPLETE set the spawned claude is allowed to see;
// anything not listed (notably RESEND_API_KEY, SENTRY_*, DOPPLER_*,
// GITHUB_APP_PRIVATE_KEY) is excluded.
function buildSpawnEnv(installationToken: string): NodeJS.ProcessEnv {
  return {
    PATH: process.env.PATH,
    HOME: process.env.HOME,
    NODE_ENV: process.env.NODE_ENV,
    ANTHROPIC_API_KEY: process.env.ANTHROPIC_API_KEY,
    GH_TOKEN: installationToken,
    ...CRON_GIT_CONFIG_PIN,
  };
}

// =============================================================================
// Handler
// =============================================================================

export async function cronCompetitiveAnalysisHandler({
  step,
  logger,
  attempt,
  maxAttempts,
  runId,
}: HandlerArgs): Promise<{ ok: boolean }> {
  // D6 (#5018) / #5046 PR-2: still Tier-2-deferred — the firewall landed but
  // this cron needs per-construct Bash-allowlist refinement or non-GitHub
  // egress coverage before restore (see TIER2_DEFERRED_CRONS). Posts an
  // honest on-schedule check-in and skips the claude spawn (no fail-closed
  // FAILED-issue/RED-monitor storm); the scheduled output issue visibly stops.
  if (
    await deferIfTier2Cron({
      cronName: "cron-competitive-analysis",
      sentryMonitorSlug: SENTRY_MONITOR_SLUG,
      step,
      logger,
    })
  ) {
    return { ok: true };
  }

  // Run-window start for the post-run output check (replay-stable).
  const runStartedAt = await step.run(
    "run-started-at",
    async () => new Date().toISOString(),
  );

  // #5786 — producer-side date-dedup (extends the #5751 community-monitor fix).
  // If a real `[Scheduled] Competitive Analysis - <date>` digest already exists
  // for today, skip the eval and post a healthy OK heartbeat — do NOT fall
  // through to verify-output, whose run-window (updated_at >= THIS runStartedAt)
  // would exclude the earlier issue and false-RED the skip.
  // concurrency:{scope:"fn",limit:1} (registration below) serializes the two
  // invocations, so the second's FRESH LIST read sees the first's create. Date
  // anchor is runStartedAt.slice(0,10) (replay-stable). Fail-OPEN: a read error
  // → spawn (a duplicate paper-cut beats a missed digest).
  const digestAlreadyExists = await step.run("dedup-digest-check", async () =>
    digestIssueExistsForDate({
      label: SENTRY_MONITOR_SLUG,
      titlePrefix: "[Scheduled] Competitive Analysis -",
      date: runStartedAt.slice(0, 10),
      cronName: "cron-competitive-analysis",
    }),
  );
  // #6750 (ADR-126 amendment), P0 — the dedup early-return used to post GREEN and
  // return on ISSUE-PRESENCE ALONE, which is a GREEN-with-no-artifact path by
  // construction. Observed shape: run 1 files a genuine issue but fails to commit;
  // run 2 dedups on that issue and posts GREEN with nothing landed — the exact
  // 2026-07-14 -> 07-19 state. It SURVIVES the captured-return and livenessOk
  // fixes below unless closed HERE, because this branch returns BEFORE
  // finalizeOutputAwareHeartbeat ever runs. So the short-circuit now requires BOTH
  // the issue AND the artifact on the default branch.
  const artifactCommitted = digestAlreadyExists
    ? await step.run("dedup-digest-committed-check", async () =>
        // FRESHNESS probe, not existence: this producer overwrites a permanent
        // file/directory, so a contents read would return 200 forever and the
        // "hardened" guard could never fail — reproducing the always-green defect
        // inside its own fix. Asks instead whether THIS cron's commit landed on
        // main today, the same signal scripts/cron-artifact-age.sh measures.
        artifactCommittedSince({
          // Date-bound: this is the PR TITLE safeCommitAndPr builds, which the
          // squash merge carries into the commit subject. Anchoring on the
          // message alone would match a PREVIOUS day's artifact that merged
          // after midnight, and dedup GREEN on it.
          anchorPrefix: `${COMMIT_MESSAGE} ${runStartedAt.slice(0, 10)}`,
          sinceIso: `${runStartedAt.slice(0, 10)}T00:00:00.000Z`,
          cronName: "cron-competitive-analysis",
        }),
      )
    : false;
  if (digestAlreadyExists) {
    // Emitted on BOTH outcomes — the healthy dedup-and-return case AND the
    // issue-without-artifact recovery case. An emit on only one arm could not
    // distinguish them. Placement is load-bearing: OUTSIDE step.run and BEFORE
    // the gate below.
    emitCronDedupSkip({
      cron: "cron-competitive-analysis",
      date: runStartedAt.slice(0, 10),
      digest_committed: artifactCommitted ? 1 : 0,
    });
  }
  if (digestAlreadyExists && artifactCommitted) {
    await step.run("sentry-heartbeat", async () => {
      await postSentryHeartbeat({
        ok: true,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-competitive-analysis",
        logger,
      });
    });
    return { ok: true };
  }

  // --- Step 1: mint installation token (memoized across replays) ---
  // The raw token string is the return value (NEVER log this value).
  const installationToken = await step.run(
    "mint-installation-token",
    async () => {
      return mintInstallationToken({
        tokenMinLifetimeMs: TOKEN_MIN_LIFETIME_MS,
        permissions: DEFAULT_CRON_TOKEN_PERMISSIONS,
        repositories: [REPO_NAME],
      });
    },
  );

  // --- Step 2: setup ephemeral workspace (clone + settings + sentinel) ---
  let verdict: WorkspaceSetupVerdict;
  try {
    verdict = await step.run("setup-workspace", async () =>
      deferDeployOnFinalAttempt(
        () => setupEphemeralWorkspace({ installationToken, cronName: "cron-competitive-analysis" }),
        { attempt, maxAttempts },
      ),
    );
  } catch (err) {
    // Redact token if it sneaks into the error message (defense-in-depth).
    const e = err as Error;
    const redactedMsg = redactToken(e.message ?? "", installationToken);
    const redacted = new Error(redactedMsg);
    redacted.name = e.name;
    reportSilentFallback(redacted, {
      feature: "cron-competitive-analysis",
      op: "setup-ephemeral-workspace",
      message: "Failed to scaffold ephemeral cron workspace",
      extra: { fn: "cron-competitive-analysis" },
    });
    await step.run("sentry-heartbeat", async () => {
      await postSentryHeartbeat({ ok: false, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-competitive-analysis", logger });
    });
    return { ok: false };
  }

  // Outside the catch, before the try/finally — see unwrapSetupVerdict (#8726).
  const { ephemeralRoot, spawnCwd } = unwrapSetupVerdict(verdict, "cron-competitive-analysis");

  // Wrap the entire post-setup pipeline in try/finally so the ephemeral
  // workspace is torn down even if claude-eval throws at the Inngest step
  // boundary. The teardown side-effect outside step.run is acceptable
  // because rm {recursive:true, force:true} is idempotent.
  //
  // #6750 — the previous version of this comment claimed a replay "re-creates a
  // fresh ephemeralRoot from setup-workspace's memoization (or the existsSync
  // guard at the top of spawnClaudeEval rebuilds it)". BOTH halves were false:
  // memoization is precisely why setup-workspace does NOT re-run, and the
  // existsSync guard (_cron-claude-eval-substrate.ts, anchor `no longer exists`)
  // THROWS rather than rebuilding. A replay after teardown cannot recover, which
  // is why every finalizeOutputAwareHeartbeat caller now passes
  // `retryEligible: false`.
  try {
    // #5728 — flag pattern. The body (claude-eval → verify-output →
    // safe-commit-pr) runs in an inner try whose throw sets `threw`; the single
    // terminal heartbeat is posted (or skipped-for-retry) by
    // finalizeOutputAwareHeartbeat below — NOT from a second catch-site (which,
    // under retries:1 memoization, would replay a stale `ok` while posting a
    // conflicting `error`). A throw before the heartbeat previously propagated
    // out → the heartbeat step never ran → silent `missed`. spawnResult is
    // hoisted so the silence-hole audit issue can read it even when a later step
    // threw.
    let heartbeatOk = false;
    // #6750 — the LIVENESS signal, split from heartbeatOk by ADDITION.
    // heartbeatOk is asserted as LITERAL SOURCE TEXT by
    // cron-safe-commit-parity.test.ts across all 8 cohort files, so it keeps
    // both its name and its role as the persistence gate; renaming it would
    // break a cohort invariant to fix a colour bug.
    //
    // heartbeatOk answers "did a labelled issue land". livenessOk answers "did
    // the artifact the operator actually consumes get COMMITTED".
    //
    // Initialised FALSE and set true ONLY by an observed positive. A signal that
    // votes GREEN on an UNOBSERVED artifact is precisely the defect ADR-126
    // exists to close, so fail-closed is the only defensible default. The retry
    // consequence is handled by `retryEligible: false` at the finalize call
    // rather than by weakening the signal.
    let livenessOk = false;
    let threw = false;
    let spawnResult: SpawnResult | null = null;
    try {
      // --- Step 3: claude-eval (50-min AbortController) ---
      spawnResult = await step.run(
        "claude-eval",
        async (): Promise<SpawnResult> => {
          return spawnClaudeEval({
            loadPlugin: true, // #12824 — the substrate owns --plugin-dir (read-only root)
            spawnCwd: spawnCwd,
            installationToken,
            flags: CLAUDE_CODE_FLAGS,
            prompt: injectRunDate(COMPETITIVE_ANALYSIS_PROMPT, runStartedAt),
            maxTurnDurationMs: MAX_TURN_DURATION_MS,
            cronName: "cron-competitive-analysis",
            buildSpawnEnv,
            logger,
            runId,
            attempt,
          });
        },
      );

      if (spawnResult.abortedByTimeout) {
        reportSilentFallback(
          new Error(
            `claude-eval aborted by timeout (${MAX_TURN_DURATION_MS}ms budget exceeded)`,
          ),
          {
            feature: "cron-competitive-analysis",
            op: "claude-eval-timeout",
            message: "claude-eval aborted by AbortController",
            extra: {
              fn: "cron-competitive-analysis",
              durationMs: spawnResult.durationMs,
              maxMs: MAX_TURN_DURATION_MS,
            },
          },
        );
      }

      // --- Step 4: output-aware heartbeat. A clean exit that produced no
      //     `scheduled-competitive-analysis` issue in the run window turns the
      //     monitor RED (and emits `scheduled-output-missing`) instead of
      //     false-green. ---
      heartbeatOk = await step.run("verify-output", async () =>
        resolveOutputAwareOk({
          spawnOk: spawnResult!.ok,
          pluginReseeded: spawnResult!.pluginReseeded,
          unfinishedStop: spawnResult!.unfinishedStop,
          label: SENTRY_MONITOR_SLUG,
          runStartedAt,
          cronName: "cron-competitive-analysis",
          stderrTail: spawnResult!.stderrTail,
          exitCode: spawnResult!.exitCode,
          stdoutTail: spawnResult!.stdoutTail,
        }),
      );
      // --- Step 4.5: deterministic persistence (#5111, pattern from #5091 /
      //     cron-seo-aeo-audit.ts). Gated on the issue-verified output rather
      //     than the spawn exit code: exit-0-with-no-issue is unverified
      //     (possibly mid-edit) work that must not auto-merge, while
      //     issue-created + non-zero exit is the documented healthy #4747 case
      //     whose diff must not be discarded. (Caveat: resolveOutputAwareOk
      //     falls back to the spawn exit code when its GitHub verify-read
      //     THROWS — a tri-state gate is tracked in #5139.) abortedByTimeout also skips —
      //     a hard kill can land mid-edit, and the timeout is already loud via
      //     the reportSilentFallback above. Guard aborts / persistence failures
      //     self-report inside the helper (Sentry + issue comment).
      if (heartbeatOk && !spawnResult.abortedByTimeout) {
        const commitResult = await step.run("safe-commit-pr", async () =>
          safeCommitAndPr({
            spawnCwd: spawnCwd,
            installationToken,
            cronName: "cron-competitive-analysis",
            commitMessage: COMMIT_MESSAGE,
            allowedPaths: COMPETITIVE_ANALYSIS_ALLOWED_PATHS,
            runStartedAt,
            scheduledIssueLabel: SENTRY_MONITOR_SLUG,
            logger,
          }),
        );

        // The liveness table (Class B — change-conditional producer). A run that
        // legitimately produces no diff is HEALTHY for this producer, so
        // "no-changes" is GREEN here where it is RED for Class A. The prompt's own
        // no-artifact stop paths are why: false-REDing them would page the operator
        // for a correct run.
        let livenessReason: CronDigestLivenessMarker["reason"] =
          "persistence-not-committed";
        if (commitResult.status === "committed") {
          if (commitResult.paths === undefined) {
            // NOT DETERMINED, never "nothing committed" — see the Class A note.
            livenessOk = commitResult.resumed === true;
            livenessReason = commitResult.resumed
              ? "undetermined-replay-resume"
              : "undetermined-contract-drift";
          } else if (
            // Scope, stated honestly. safeCommitAndPr ALREADY filters staged entries
            // through `allowedPaths.some((p) => e.path.startsWith(p))`
            // (_cron-safe-commit.ts, anchor `allowedPaths.some`), so in production
            // every member of `paths` is under the allowlist and this predicate
            // reduces to `paths.length > 0`. It is kept in full deliberately, as a
            // CONSUMER-SIDE restatement of that contract: if safeCommitAndPr ever
            // returns a path outside the allowlist, this votes RED instead of GREEN.
            //
            // What it is NOT is independent evidence that the consumed artifact
            // landed. A change-conditional producer cannot supply that evidence by
            // construction — which is precisely why Class B's ceiling is the
            // independent-vantage detector (scripts/cron-artifact-age.sh) and why its
            // silent window is written down as a named residual in the ADR-126
            // amendment rather than papered over here.
            //
            // Stronger than first documented, and stated plainly: this predicate
            // is UNREACHABLE-FALSE in production, not merely reducible. On top of
            // the allowlist pre-filter, safeCommitAndPr returns `no-changes` when
            // `matched.length === 0` (anchor `no committable changes inside
            // allowedPaths`), so a defined `paths` is also always non-empty. Both
            // conjuncts are therefore constant-true against the real producer.
            // It is retained as a consumer-side contract restatement — if
            // safeCommitAndPr ever returns an empty or out-of-allowlist `paths`,
            // this votes RED rather than GREEN — and it is falsifiable only
            // against the unit tests, which inject shapes the real producer
            // cannot emit. Class B's genuine liveness ceiling is the detector.
            commitResult.paths.length > 0 &&
            commitResult.paths.some((p) => COMPETITIVE_ANALYSIS_ALLOWED_PATHS.some((a) => p.startsWith(a)))
          ) {
            livenessOk = true;
            livenessReason = "allowlisted-commit-no-artifact";
          } else {
            // Committed, but nothing under the allowlist (or nothing at all).
            livenessReason = "digest-absent-from-commit";
          }
        } else if (commitResult.status === "no-changes") {
          // Class B ONLY. Healthy, but deliberately NOT reported as
          // "digest-committed": "this producer had nothing to do" is not evidence
          // of liveness, and conflating the two would rebuild the blind spot.
          // Staleness for this arm is caught by the independent-vantage detector
          // (scripts/cron-artifact-age.sh), whose window for this cron is recorded
          // as a named residual in the ADR-126 amendment.
          livenessOk = true;
          livenessReason = "no-changes-change-conditional";
        }
        // The VERDICT plus the arm that decided it. Without this the RED arms are
        // indistinguishable in Better Stack.
        emitCronDigestLiveness({
          cron: "cron-competitive-analysis",
          run_id: runId ?? "unknown",
          attempt: attempt ?? 0,
          ok: livenessOk ? 1 : 0,
          reason: livenessReason,
        });
      } else {
        // This gate had NO else, so a RED or timed-out run skipped persistence
        // leaving no trace on any operator-reachable surface. abortedByTimeout is
        // checked first because a timed-out run is usually also red, and the
        // timeout is the more specific cause.
        emitCronPersistSkipped({
          cron: "cron-competitive-analysis",
          reason: spawnResult.abortedByTimeout ? "timeout" : "red",
        });
        // Nothing was persisted. The case that matters is a timed-out run whose
        // ISSUE landed, which was GREEN-with-no-artifact before #6750.
        //
        // This assignment is PROVABLY REDUNDANT and is kept only as an explicit
        // statement of intent: livenessOk is initialised false and is set true
        // ONLY inside the `if (heartbeatOk && !abortedByTimeout)` branch, which
        // is mutually exclusive with this else. A mutation battery confirms it —
        // deleting this line does not turn any test red. It is NOT a guard, and
        // it must not be read as one; the falsification that actually carries
        // this arm is the initialiser.
        livenessOk = false;
        emitCronDigestLiveness({
          cron: "cron-competitive-analysis",
          run_id: runId ?? "unknown",
          attempt: attempt ?? 0,
          ok: 0,
          reason: "persistence-skipped",
        });
      }
    } catch (err) {
      // #5728 — any throw here is a real failure — flag it;
      // finalizeOutputAwareHeartbeat decides error-vs-retry below.
      threw = true;
      const e = err as Error;
      const redactedMsg = redactToken(e.message ?? "", installationToken);
      const redacted = new Error(redactedMsg);
      redacted.name = e.name;
      reportSilentFallback(redacted, {
        feature: "cron-competitive-analysis",
        op: "handler-body-threw",
        message:
          "cron-competitive-analysis body threw before the terminal heartbeat",
        extra: {
          fn: "cron-competitive-analysis",
          attempt: attempt ?? 0,
          producedOutput: heartbeatOk,
        },
      });
    }

    // #6750 — the liveness signal APPLIED. Placed HERE, after the inner
    // try/catch closes, for two reasons:
    // (1) AFTER persistence: heartbeatOk also gates safeCommitAndPr, so
    //     lowering it any earlier would discard the very artifact whose
    //     absence is being reported.
    // (2) OUTSIDE the try: as the try's last statement it would be skipped
    //     whenever a trailing step threw — exactly the compound-failure run.
    //
    // Reachability note for the `threw && !heartbeatOk → retry` hazard: it IS
    // reachable. A throw out of safe-commit-pr skips the liveness table
    // entirely, so livenessOk keeps its `false` initialiser and this line
    // lowers heartbeatOk on a run that also threw. (Scenario 10 exercises
    // exactly that and asserts {ok:false}.) What makes it safe is NOT
    // unreachability — it is `retryEligible: false` at the finalize call, which
    // turns that combination into one honest terminal RED instead of a replay.
    if (!livenessOk) heartbeatOk = false;

    // --- Single authoritative terminal heartbeat (memoization-safe,
    //     final-attempt gated). On a genuine non-final failure the helper skips
    //     the whole heartbeat step and returns retry:true (we rethrow to trigger
    //     the Inngest retry, filing NO premature FAILED issue). On the post path,
    //     the Step-5 silence-hole fallback (#4960/#4978) files a FAILED audit
    //     issue when red, ordered BEFORE the heartbeat so the heartbeat stays the
    //     genuine last step. ---
    const { retry } = await finalizeOutputAwareHeartbeat({
      step,
      heartbeatOk,
      threw,
      attempt,
      maxAttempts,
      sentryMonitorSlug: SENTRY_MONITOR_SLUG,
      cronName: "cron-competitive-analysis",
      logger,
      // #6750 (ADR-126 amendment) — a replay CANNOT recover a failure inside the
      // guarded body: `setup-workspace` is memoized inside step.run, so an Inngest
      // replay reads back an ephemeralRoot the `finally` below already deleted, and
      // the re-spawned agent burns real Anthropic spend against a path that no
      // longer exists. One honest terminal RED beats a retry that cannot succeed.
      // Scoped precisely: throws BEFORE the try (token mint, setup-workspace
      // itself) are unaffected and still retry into a fresh workspace.
      //
      // This is a PREREQUISITE for consuming safeCommitAndPr's return value, not a
      // peer of it: that consumption lowers heartbeatOk, which on a run that also
      // threw would otherwise flip `failed` true and buy exactly the useless replay
      // above — one that additionally comments a misleading "PR withheld: safe-commit
      // failed at stage `workspace-lost`" onto the operator's own issue.
      retryEligible: false,
      onBeforeHeartbeat: heartbeatOk
        ? undefined
        : async () => {
            await step.run("ensure-audit-issue", async () => {
              try {
                await ensureScheduledAuditIssue({
                  label: SENTRY_MONITOR_SLUG,
                  titlePrefix: "[Scheduled] Competitive Analysis -",
                  cronName: "cron-competitive-analysis",
                  runStartedAt,
                  spawnResult: spawnResult ?? makeThrewSpawnResult("cron-competitive-analysis"),
                  installationToken,
                });
              } catch (err) {
                reportSilentFallback(err, {
                  feature: "cron-competitive-analysis",
                  op: "ensure-audit-issue-failed",
                  message:
                    "Handler-level fallback audit-issue create failed; run remains silent until watchdog threshold",
                  extra: { fn: "cron-competitive-analysis", runStartedAt },
                });
              }
            });
          },
    });
    if (retry) {
      throw new Error(
        "cron-competitive-analysis failed on a non-final attempt; retrying",
      );
    }

    return { ok: heartbeatOk };
  } finally {
    // Best-effort teardown (idempotent rm -rf with force:true). The
    // teardown helper already mirrors any failure to Sentry — wrapping
    // in .catch() here is a paranoid double-net to ensure a teardown
    // throw can never escape the finally and mask a real upstream error.
    await teardownEphemeralWorkspace(ephemeralRoot, "cron-competitive-analysis").catch((err) => {
      reportSilentFallback(err, {
        feature: "cron-competitive-analysis",
        op: "teardown-ephemeral-workspace-finally",
        message: "teardownEphemeralWorkspace threw in finally block",
        extra: { fn: "cron-competitive-analysis", ephemeralRoot },
      });
    });
  }
}

// =============================================================================
// Registration
// =============================================================================
//
// Triggers: scheduled cron (0 9 1 * * UTC — monthly, 1st of each month at
// 09:00) + manual operator event `cron/competitive-analysis.manual-trigger`.
// account-scope concurrency "cron-platform" limits to 1 simultaneous cron-*
// invocation across the Hetzner node (PR-1 / PR-4 / PR-5 / PR-7 / PR-8
// precedent).

export const cronCompetitiveAnalysis = inngest.createFunction(
  {
    id: "cron-competitive-analysis",
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    throttle: { ...CLAUDE_EVAL_THROTTLE }, // #8611 manual-fire bound (cron-budgets.ts)
    triggers: [
      { cron: "0 9 1 * *" },
      { event: "cron/competitive-analysis.manual-trigger" },
    ],
  },
  cronCompetitiveAnalysisHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
