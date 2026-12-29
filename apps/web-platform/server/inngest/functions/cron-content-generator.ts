// TR9 Phase 2 — Migrated from the GHA scheduled-content-generator workflow
// (deleted in the same PR per TR9 I-13 hygiene). claude-code-spawn pattern;
// structural template is cron-roadmap-review.ts.
//
// ADR-033 invariants (binding all cron-*.ts files):
//   I1 — claude binary spawned INSIDE step.run (Inngest replay memoization).
//   I2 — Operator ANTHROPIC_API_KEY only; never founder BYOK. Enforced at
//        build time by test/server/cron-no-byok-lease-sweep.test.ts.
//   I3 — AbortSignal aborts at MAX_TURN_DURATION_MS (55 min). Manual
//        SIGTERM→SIGKILL escalation via process-group kill (detached:true).
//   I4 — claude binary resolved at spawn time via filesystem checks; the
//        CLAUDE_BIN env var is the override hatch for fresh-host bootstraps.
//   I5 — Deterministic step.run return shape: {ok, exitCode, signal,
//        abortedByTimeout, durationMs}. stdout is NOT captured.
//   I6 — Event payloads emitted by cron-*.ts MUST carry actor: "platform".
//        (This handler emits none.)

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
  REPO_OWNER,
  REPO_NAME,
  fetchAllPages,
  type HandlerArgs,
} from "./_cron-shared";
import {
  setupEphemeralWorkspace,
  teardownEphemeralWorkspace,
  spawnClaudeEval,
  makeThrewSpawnResult,
  type SpawnResult,
} from "./_cron-claude-eval-substrate";
import { deriveBranchPrefix, safeCommitAndPr } from "./_cron-safe-commit";
import {
  emitCronDedupSkip,
  emitCronDigestLiveness,
  emitCronOpenPrSkip,
  emitCronPersistSkipped,
  type CronDigestLivenessMarker,
} from "@/server/cron-liveness-marker";
import { createProbeOctokit } from "@/server/github/probe-octokit";
import { redactGithubSourcedText } from "@/lib/safety/redaction-allowlist";
import { inngest } from "@/server/inngest/client";
import { reportSilentFallback } from "@/server/observability";
import { EXECUTION_MODEL } from "@/server/inngest/model-tiers";
import { CLAUDE_EVAL_THROTTLE } from "@/server/inngest/cron-budgets";
import { CRON_GIT_CONFIG_PIN } from "@/server/host-git";

// =============================================================================
// Constants
// =============================================================================

const SENTRY_MONITOR_SLUG = "scheduled-content-generator";

// Token-lifetime floor passed to generateInstallationToken: claude-eval's
// 55-min wall-clock budget + 10-min slack for setup + teardown + retry.
const TOKEN_MIN_LIFETIME_MS = 55 * 60 * 1000 + 10 * 60 * 1000;

// 55 min wall-clock budget (from 60 min GHA timeout minus headroom).
// Exported for test parity.
export const MAX_TURN_DURATION_MS = 55 * 60 * 1000;
export { KILL_ESCALATION_MS } from "./_cron-claude-eval-substrate";

// claude-code spawn argv. `--` is load-bearing per #4017 bug 8/8 (variadic
// --allowedTools consumes the prompt as a tool name without the end-of-
// options marker). The prompt is the SOLE positional argument after `--`.
//
// #4987 — content-generator's prompt invokes plugin skills
// (/soleur:content-writer, social-distribute, growth). This is the FIRST
// producer fixed for headless plugin-skill resolution; sibling producers that
// invoke /soleur:* skills in their prompts (cron-competitive-analysis,
// cron-legal-audit, cron-growth-audit, …) almost certainly share the same
// latent gap and are tracked for a fleet audit in #4993. Two flags make skill
// invocation work in a headless `claude --print` run:
//   - `--allowedTools` is an explicit allowlist, so `Skill` (invoke a plugin
//     skill) and `Task` (content-writer's fact-checker subagent; the `Task`
//     precedent is cron-competitive-analysis / cron-legal-audit, which already
//     allow it) must be listed or the skill cannot run at all. --max-turns
//     stays 50.
//   - `--plugin-dir` REGISTERS the plugin. Per
//     `claude --plugin-dir <path>` ("Load a plugin from a directory or .zip"),
//     loading a directory-based plugin in a headless `--print` run requires the
//     flag explicitly — a bare plugins/ dir is NOT auto-discovered
//     (the interactive marketplace/enabledPlugins trust flow does not run under
//     --print). The substrate sets it (`loadPlugin: true`) to the read-only
//     deployed root, before every caller flag (#12824).
const CLAUDE_CODE_FLAGS = [
  "--print",
  "--model",
  EXECUTION_MODEL,
  "--max-turns",
  "50",
  "--allowedTools",
  "Bash,Read,Write,Edit,Glob,Grep,WebSearch,WebFetch,Skill,Task",
  "--",
];

// Verbatim prompt extracted from
// .github/workflows/scheduled-content-generator.yml.
export const CONTENT_GENERATOR_PROMPT = `IMPORTANT: This is an automated CI workflow. Do NOT push directly to main.

MILESTONE RULE: Every gh issue create command must include --milestone "Post-MVP / Later".

SEGMENT B GUARDRAILS (#13980 — standing policy; retain after Wave 2b):
- Topics: write only for the Segment B reader (a non-technical founder who already runs a SaaS) or the Segment B Tier 0 primary deal alternatives (Dev Agencies & Freelancers, Fractional CTOs, DIY AI Builders, Devin/Cofounder, Cursor). NEVER write a Tier 3 CaaS (Company-as-a-Service) article or state a Soleur price, even when a queue row asks for one — skip that row and select the next open item.

STEP 1 — Select topic from queue:
Read knowledge-base/marketing/seo-refresh-queue.md and identify the highest-priority open item without a "generated_date" annotation (skip sections/rows marked [DONE] or Done, skip Priority 3 Monitoring and Refresh Schedule, and NEVER read knowledge-base/marketing/archive/). Priority order: Segment B Topics first (P1 rows before P2), then Priority 1, then Priority 2 pillar, then Priority 2 comparison.

If ALL open items have a generated_date:
  STEP 1b — Run /soleur:growth plan "AI Engineering Department content for non-technical founders who already run a SaaS"
  Extract the single highest-priority P1 content suggestion.
  If no usable topic, create issue "[Scheduled] Content Generator - {{RUN_DATE}}" with label "scheduled-content-generator" and stop.

STEP 2 — Generate article:
Run /soleur:content-writer <topic> --headless
Write the blog file as plugins/soleur/docs/blog/<slug>.md with NO YYYY-MM-DD- filename prefix (put the publication date in unquoted frontmatter date: YYYY-MM-DD only — date-prefixed filenames require a blog_redirect_pairs entry in apps/web-platform/infra/seo-bulk-redirects.tf, which is outside your allowlist).
Do NOT set a pillar: frontmatter key on generated posts (plugins/soleur/docs/_data/pillars.js is outside your allowlist and Guard 3 fails on unregistered pillar keys).
If content-writer aborts due to FAIL citations, create issue and stop.

STEP 3 — Generate distribution content:
Run /soleur:social-distribute <article-path> --headless
Ensure frontmatter has: publish_date: <today>, status: scheduled, channels: discord, x, bluesky, linkedin-company
(NOTE: use your self-computed <today> for publish_date here — only the issue TITLE date is pre-filled by the platform.)

STEP 4 — Validation runs in CI (do NOT build locally):
This ephemeral workspace is a shallow clone with no node_modules, so a local "npx @11ty/eleventy" build cannot run here. Validation happens on the PR the platform opens from your changes after the run: CI runs "npx @11ty/eleventy" and "scripts/validate-blog-links.sh", and the PR only auto-merges once those required checks pass. Your job is to make CI green — ensure the article's Eleventy frontmatter is valid and every internal link resolves. Do NOT attempt a local build or run the validation scripts yourself.
Before finishing, re-read the article and its distribution content: no Soleur price, no Company-as-a-Service as the current offer, and no banned claims (knowledge-base/marketing/brand-guide.md §Banned claims). The PR's required \`test\` check runs Guard 1 (plugins/soleur/test/segment-b-positioning-guard.test.ts) on the built site.

STEP 5 — Record topic in queue:
Update seo-refresh-queue.md with generated_date annotation.

STEP 6 — Create audit issue:
"[Scheduled] Content Generator - {{RUN_DATE}}" with label "scheduled-content-generator"

PERSISTENCE: Do NOT run git add, git commit, git push, or gh pr create/merge.
The platform commits and opens a PR for your changes automatically after the run.
Only changes under knowledge-base/marketing/ and plugins/soleur/docs/blog/ are persisted — keep all edits inside those paths.
Creating the audit issue in STEP 6 is REQUIRED: the platform only persists your changes after it verifies the issue exists.
`;

// Persistence allowlist (#5091): the article + distribution content + queue
// annotation land under knowledge-base/marketing/; content-writer's default
// article path is plugins/soleur/docs/blog/ (committable from the clone now
// that the substrate no longer symlink-shadows plugins/soleur).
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
const COMMIT_MESSAGE = "feat(content): auto-generate article";

export const CONTENT_GENERATOR_ALLOWED_PATHS = [
  "knowledge-base/marketing/",
  "plugins/soleur/docs/blog/",
] as const;

// Spawn-env allowlist (NOT a denylist). The keys below are the COMPLETE set
// the spawned claude is allowed to see; anything not listed (notably
// RESEND_API_KEY, SENTRY_*, DOPPLER_*, GITHUB_APP_PRIVATE_KEY) is excluded.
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
// Silence-hole fallback guard (#4960)
// =============================================================================
//
// The prompt's STEP 1b/2/6 "create issue and stop" guards are the ONLY
// producers of the `scheduled-content-generator` audit issue. Any termination
// that bypasses the prompt — a mid-eval crash, an upstream Anthropic API 500
// that kills `claude --print` (the #4960 case, confirmed via Sentry event
// 141195ed…: exitCode 1, ~6.1 min, "API Error: 500"), or a max-turns kill —
// produces NO issue, so the run is silent and the cron-cloud-task-heartbeat
// watchdog only notices ~9 days later (maxGapDays threshold).
//
// This handler-level guard fires AFTER the output-aware check determines no
// `scheduled-content-generator` issue exists in the run window, and self-reports
// a FAILED audit issue so the run is never silent. It lives above the prompt so
// it survives an eval kill that bypasses every prompt step. ~8 sibling crons
// already create issues from the handler (cron-skill-freshness, cron-oauth-probe,
// cron-strategy-review, …); this is the first always-create producer to use the
// primitive as a *fallback* gated on the output-aware result.
//
// `octokit` is injectable purely so unit tests can drive the read/create shape
// without the App-JWT mint path; production callers pass the already-minted
// installation token (issues:write — the same token the spawn's `gh issue
// create` uses; `hr-github-app-auth-not-pat`).

// =============================================================================
// Single-in-flight open-PR dedup helper (#13981)
// =============================================================================

/**
 * Discriminated union returned by `findOpenContentGeneratorPrs`.
 *
 * Narrow on `result.oldestPr !== null` (rather than `result.count > 0`) so
 * TypeScript refines `oldestPr` to `number` with zero type assertions.
 */
export type OpenContentPrCheckResult =
  | { readonly count: 0; readonly oldestPr: null }
  | { readonly count: number; readonly oldestPr: number };

/**
 * Minimal Octokit surface required by `findOpenContentGeneratorPrs` to list
 * open pull requests targeting `main`.
 */
export interface OpenPrListOctokit {
  request(
    route: "GET /repos/{owner}/{repo}/pulls",
    params: {
      owner: string;
      repo: string;
      state: "open";
      base: "main";
      sort: "created";
      direction: "asc";
      per_page: number;
      page: number;
      headers: { "X-GitHub-Api-Version": string };
      request: { signal: AbortSignal };
    },
  ): Promise<{ data: unknown }>;
}

const OPEN_PR_CHECK_TIMEOUT_MS = 30_000;
const MAX_STEP_ERROR_MSG_CHARS = 440;
const MAX_STEP_ERROR_NAME_CHARS = 128;

function isRecord(v: unknown): v is Record<string, unknown> {
  return typeof v === "object" && v !== null && !Array.isArray(v);
}

function sanitizeStepErrorText(raw: string, maxLen: number): string {
  return redactGithubSourcedText(raw)
    .replace(/[\p{Cc}\u2028\u2029]/gu, " ")
    .trim()
    .slice(0, maxLen);
}

function abortError(signal: AbortSignal): Error {
  return signal.reason instanceof Error
    ? signal.reason
    : new Error("open-pr dedup check timed out");
}

async function raceWithAbort<T>(
  fn: () => Promise<T>,
  signal: AbortSignal,
): Promise<T> {
  if (signal.aborted) {
    throw abortError(signal);
  }
  const promise = fn();
  // Absorb late rejections if the abort race settles first so Node never
  // observes an unhandledRejection from the losing promise.
  void promise.catch(() => {});
  let onAbort: (() => void) | undefined;
  const abortPromise = new Promise<never>((_resolve, reject) => {
    onAbort = () => reject(abortError(signal));
    signal.addEventListener("abort", onAbort, { once: true });
  });
  try {
    return await Promise.race([promise, abortPromise]);
  } finally {
    if (onAbort) {
      signal.removeEventListener("abort", onAbort);
    }
  }
}

/**
 * Enumerate trusted open `ci/content-generator-*` PRs targeting `main`.
 *
 * Fail-closed: any probe-octokit error, HTTP failure, timeout, non-array 200
 * payload (including iterable HTML/empty strings), malformed PR element
 * (including missing/malformed non-null `head.repo`), or 20-page cap exhaustion
 * throws a fresh, redacted, length-capped Error with HTTP status folded into
 * the message (Inngest `StepError` drops `.status` across the step boundary).
 *
 * @param octokit Optional pre-built Octokit instance for unit tests; defaults to
 *   a fresh `createProbeOctokit({ signal })` bounded by the shared 30s timeout.
 */
export async function findOpenContentGeneratorPrs(
  octokit?: OpenPrListOctokit,
): Promise<OpenContentPrCheckResult> {
  try {
    const signal = AbortSignal.timeout(OPEN_PR_CHECK_TIMEOUT_MS);
    const client: OpenPrListOctokit =
      octokit ?? (await raceWithAbort(() => createProbeOctokit({ signal }), signal));
    const branchPrefix = deriveBranchPrefix("cron-content-generator");
    const expectedRepoFullName = `${REPO_OWNER}/${REPO_NAME}`.toLowerCase();

    // Validate and project each page to `number | null` inside fetchPage so
    // peak heap stays bounded across up to 20 pages while preserving exact
    // `data.length === perPage` pagination stop and cap detection.
    const projected = await raceWithAbort(
      () =>
        fetchAllPages<number | null>(
        async (page) => {
          const res = await client.request("GET /repos/{owner}/{repo}/pulls", {
            owner: REPO_OWNER,
            repo: REPO_NAME,
            state: "open",
            base: "main",
            sort: "created",
            direction: "asc",
            per_page: 100,
            page,
            headers: { "X-GitHub-Api-Version": "2022-11-28" },
            request: { signal },
          });
          const raw: unknown = res?.data;
          if (!Array.isArray(raw)) {
            throw new Error("open-pr dedup: pulls payload was not an array");
          }
          const pageMatches: (number | null)[] = raw.map((pr: unknown) => {
            if (!isRecord(pr) || !isRecord(pr.head) || !isRecord(pr.base)) {
              throw new Error("open-pr dedup: malformed PR object in pulls response");
            }
            if (
              typeof pr.head.ref !== "string" ||
              typeof pr.base.ref !== "string" ||
              typeof pr.number !== "number" ||
              !Number.isInteger(pr.number) ||
              pr.number <= 0
            ) {
              throw new Error(
                "open-pr dedup: PR missing required ref or positive integer number",
              );
            }
            if (typeof pr.state === "string" && pr.state !== "open") {
              return null;
            }
            // Deleted-fork PRs legitimately carry `head.repo === null`; ignore cleanly.
            // Any other non-record / missing `head.repo` (including `undefined` or `{}`)
            // is a degraded payload and must fail closed.
            if (pr.head.repo === null) {
              return null;
            }
            if (
              !isRecord(pr.head.repo) ||
              typeof pr.head.repo.full_name !== "string"
            ) {
              throw new Error("open-pr dedup: PR missing valid head.repo.full_name");
            }
            if (pr.head.repo.full_name.toLowerCase() !== expectedRepoFullName) {
              return null;
            }
            if (pr.base.ref !== "main") {
              return null;
            }
            if (!pr.head.ref.startsWith(branchPrefix)) {
              return null;
            }
            return pr.number;
          });
          return { data: pageMatches };
        },
        { perPage: 100 },
      ),
      signal,
    );

    const matched = new Set<number>();
    for (const prNumber of projected) {
      if (prNumber !== null) {
        matched.add(prNumber);
      }
    }

    if (matched.size === 0) {
      return { count: 0, oldestPr: null };
    }
    return { count: matched.size, oldestPr: Math.min(...matched) };
  } catch (err) {
    const rawMsg = err instanceof Error ? err.message : String(err);
    const status =
      isRecord(err) && typeof err.status === "number" && Number.isFinite(err.status)
        ? err.status
        : undefined;
    const scrubbed = sanitizeStepErrorText(rawMsg, MAX_STEP_ERROR_MSG_CHARS);
    const suffix = status !== undefined ? ` (status ${status})` : "";
    const clean = new Error(`${scrubbed || "open-pr dedup check failed"}${suffix}`);
    const rawName = err instanceof Error ? err.name : "Error";
    clean.name = sanitizeStepErrorText(rawName, MAX_STEP_ERROR_NAME_CHARS) || "Error";
    throw clean;
  }
}

// =============================================================================
// Handler
// =============================================================================

export async function cronContentGeneratorHandler({
  step,
  logger,
  attempt,
  maxAttempts,
  runId,
}: HandlerArgs): Promise<{ ok: boolean; errorSummary?: string }> {
  // D6 (#5018) / #5046 PR-2: still Tier-2-deferred — the firewall landed but
  // this cron needs per-construct Bash-allowlist refinement or non-GitHub
  // egress coverage before restore (see TIER2_DEFERRED_CRONS). Posts an
  // honest on-schedule check-in and skips the claude spawn (no fail-closed
  // FAILED-issue/RED-monitor storm); the scheduled output issue visibly stops.
  if (
    await deferIfTier2Cron({
      cronName: "cron-content-generator",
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
  // If a real `[Scheduled] Content Generator - <date>` digest already exists for
  // today, skip the eval and post a healthy OK heartbeat — do NOT fall through
  // to verify-output, whose run-window (updated_at >= THIS runStartedAt) would
  // exclude the earlier issue and false-RED the skip.
  // concurrency:{scope:"fn",limit:1} (registration below) serializes the two
  // invocations, so the second's FRESH LIST read sees the first's create. Date
  // anchor is runStartedAt.slice(0,10) (replay-stable). Fail-OPEN: a read error
  // → spawn (a duplicate paper-cut beats a missed digest).
  const digestAlreadyExists = await step.run("dedup-digest-check", async () =>
    digestIssueExistsForDate({
      label: SENTRY_MONITOR_SLUG,
      titlePrefix: "[Scheduled] Content Generator -",
      date: runStartedAt.slice(0, 10),
      cronName: "cron-content-generator",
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
        // FRESHNESS probe, for a reason specific to THIS producer: its blog slug
        // is TOPIC-derived, so the handler cannot predict the artifact path at
        // all and an exact-path existence probe is not merely vacuous here, it is
        // unwritable. Asks instead whether THIS cron's commit landed on main
        // today, the same signal scripts/cron-artifact-age.sh measures.
        artifactCommittedSince({
          // Date-bound: this is the PR TITLE safeCommitAndPr builds, which the
          // squash merge carries into the commit subject. Anchoring on the
          // message alone would match a PREVIOUS day's artifact that merged
          // after midnight, and dedup GREEN on it.
          anchorPrefix: `${COMMIT_MESSAGE} ${runStartedAt.slice(0, 10)}`,
          sinceIso: `${runStartedAt.slice(0, 10)}T00:00:00.000Z`,
          cronName: "cron-content-generator",
        }),
      )
    : false;
  if (digestAlreadyExists) {
    // Emitted on BOTH outcomes — the healthy dedup-and-return case AND the
    // issue-without-artifact recovery case. An emit on only one arm could not
    // distinguish them. Placement is load-bearing: OUTSIDE step.run and BEFORE
    // the gate below.
    emitCronDedupSkip({
      cron: "cron-content-generator",
      date: runStartedAt.slice(0, 10),
      digest_committed: artifactCommitted ? 1 : 0,
    });
  }
  if (digestAlreadyExists && artifactCommitted) {
    await step.run("sentry-heartbeat", async () => {
      await postSentryHeartbeat({
        ok: true,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-content-generator",
        logger,
      });
    });
    return { ok: true };
  }

  // #13981 — single-in-flight-PR gate (CTO T1-T4). Runs AFTER dedup-digest-check
  // (preserving cron-cohort-dedup AC2 ordering) and BEFORE mint-installation-token.
  // Skips emit SOLEUR_CRON_OPEN_PR_SKIP (ADR-126 enumerable GREEN); stuck PRs are
  // escalated independently by cron-bot-pr-reaper (armed PRs, 2h/6h/24h),
  // stale_bot_pr (all open bot PRs incl. disarmed/draft, 48h),
  // cron-cloud-task-heartbeat (9d issue silence), and scripts/cron-artifact-age.sh (13d).
  let openPrs: OpenContentPrCheckResult;
  try {
    openPrs = await step.run("check-open-content-prs", async () =>
      findOpenContentGeneratorPrs(),
    );
  } catch (err) {
    const rawName = err instanceof Error ? err.name : "Error";
    const rawMsg = err instanceof Error ? err.message : String(err);
    const errorName =
      sanitizeStepErrorText(rawName, MAX_STEP_ERROR_NAME_CHARS) || "Error";
    const errorMessage =
      sanitizeStepErrorText(rawMsg, MAX_STEP_ERROR_MSG_CHARS + 32) ||
      "open-pr dedup check failed";
    await step.run("sentry-heartbeat", async () => {
      // #8629: pass null so pino-mirror does not capture first and strip feature/op tags.
      reportSilentFallback(null, {
        feature: "cron-content-generator",
        op: "open-pr-dedup-read-failed",
        message: "Failed to list open content-generator PRs (failing closed without spawning)",
        extra: { fn: "cron-content-generator", errorName, errorMessage },
      });
      await postSentryHeartbeat({
        ok: false,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-content-generator",
        logger,
      });
    });
    return {
      ok: false,
      errorSummary: `open-pr-dedup-read-failed: ${errorMessage}`,
    };
  }
  const { count: openPrCount, oldestPr } = openPrs;
  if (oldestPr !== null) {
    await step.run("sentry-heartbeat", async () => {
      emitCronOpenPrSkip({
        cron: "cron-content-generator",
        date: runStartedAt.slice(0, 10),
        open_pr_count: openPrCount,
        oldest_pr: oldestPr,
      });
      await postSentryHeartbeat({
        ok: true,
        sentryMonitorSlug: SENTRY_MONITOR_SLUG,
        cronName: "cron-content-generator",
        logger,
      });
    });
    return { ok: true };
  }

  // --- Step 1: mint installation token (memoized across replays) ---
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
        () => setupEphemeralWorkspace({ installationToken, cronName: "cron-content-generator" }),
        { attempt, maxAttempts },
      ),
    );
  } catch (err) {
    const e = err as Error;
    const redactedMsg = redactToken(e.message ?? "", installationToken);
    const redacted = new Error(redactedMsg);
    redacted.name = e.name;
    reportSilentFallback(redacted, {
      feature: "cron-content-generator",
      op: "setup-ephemeral-workspace",
      message: "Failed to scaffold ephemeral cron workspace",
      extra: { fn: "cron-content-generator" },
    });
    await step.run("sentry-heartbeat", async () => {
      await postSentryHeartbeat({ ok: false, sentryMonitorSlug: SENTRY_MONITOR_SLUG, cronName: "cron-content-generator", logger });
    });
    return { ok: false };
  }

  // Outside the catch, before the try/finally — see unwrapSetupVerdict (#8726).
  const { ephemeralRoot, spawnCwd } = unwrapSetupVerdict(verdict, "cron-content-generator");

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
      // --- Step 3: claude-eval (55-min AbortController) ---
      spawnResult = await step.run(
        "claude-eval",
        async (): Promise<SpawnResult> => {
          return spawnClaudeEval({
            loadPlugin: true, // #12824 — the substrate owns --plugin-dir (read-only root)
            spawnCwd: spawnCwd,
            installationToken,
            flags: CLAUDE_CODE_FLAGS,
            prompt: injectRunDate(CONTENT_GENERATOR_PROMPT, runStartedAt),
            maxTurnDurationMs: MAX_TURN_DURATION_MS,
            cronName: "cron-content-generator",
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
            feature: "cron-content-generator",
            op: "claude-eval-timeout",
            message: "claude-eval aborted by AbortController",
            extra: {
              fn: "cron-content-generator",
              durationMs: spawnResult.durationMs,
              maxMs: MAX_TURN_DURATION_MS,
            },
          },
        );
      }

      // --- Step 4: output-aware heartbeat. The prompt's STEP 6 always
      //     creates a `scheduled-content-generator` audit issue (even on the
      //     no-topic / FAIL-citation early exits); a clean run that produced none
      //     turns the monitor RED instead of false-green. ---
      heartbeatOk = await step.run("verify-output", async () =>
        resolveOutputAwareOk({
          spawnOk: spawnResult!.ok,
          pluginReseeded: spawnResult!.pluginReseeded,
          unfinishedStop: spawnResult!.unfinishedStop,
          label: SENTRY_MONITOR_SLUG,
          runStartedAt,
          cronName: "cron-content-generator",
          stderrTail: spawnResult!.stderrTail,
          exitCode: spawnResult!.exitCode,
          stdoutTail: spawnResult!.stdoutTail,
        }),
      );
      // --- Step 4.5: deterministic persistence (#5091). Gated on the
      //     issue-verified output (NOT the spawn exit code) and on
      //     !abortedByTimeout — see cron-seo-aeo-audit.ts for the full
      //     rationale. Guard aborts / persistence failures self-report inside
      //     the helper (Sentry + issue comment).
      if (heartbeatOk && !spawnResult.abortedByTimeout) {
        const commitResult = await step.run("safe-commit-pr", async () =>
          safeCommitAndPr({
            spawnCwd: spawnCwd,
            installationToken,
            cronName: "cron-content-generator",
            commitMessage: COMMIT_MESSAGE,
            allowedPaths: CONTENT_GENERATOR_ALLOWED_PATHS,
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
            commitResult.paths.some((p) => CONTENT_GENERATOR_ALLOWED_PATHS.some((a) => p.startsWith(a)))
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
          cron: "cron-content-generator",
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
          cron: "cron-content-generator",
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
          cron: "cron-content-generator",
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
        feature: "cron-content-generator",
        op: "handler-body-threw",
        message:
          "cron-content-generator body threw before the terminal heartbeat",
        extra: {
          fn: "cron-content-generator",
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
      cronName: "cron-content-generator",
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
                  titlePrefix: "[Scheduled] Content Generator -",
                  cronName: "cron-content-generator",
                  runStartedAt,
                  spawnResult: spawnResult ?? makeThrewSpawnResult("cron-content-generator"),
                  installationToken,
                });
              } catch (err) {
                reportSilentFallback(err, {
                  feature: "cron-content-generator",
                  op: "ensure-audit-issue-failed",
                  message:
                    "Handler-level fallback audit-issue create failed; run remains silent until watchdog threshold",
                  extra: { fn: "cron-content-generator", runStartedAt },
                });
              }
            });
          },
    });
    if (retry) {
      throw new Error(
        "cron-content-generator failed on a non-final attempt; retrying",
      );
    }

    return { ok: heartbeatOk };
  } finally {
    await teardownEphemeralWorkspace(ephemeralRoot, "cron-content-generator").catch((err) => {
      reportSilentFallback(err, {
        feature: "cron-content-generator",
        op: "teardown-ephemeral-workspace-finally",
        message: "teardownEphemeralWorkspace threw in finally block",
        extra: { fn: "cron-content-generator", ephemeralRoot },
      });
    });
  }
}

// =============================================================================
// Registration
// =============================================================================
//
// Triggers: scheduled cron (0 10 * * 2,4 UTC — Tuesday/Thursday 10:00) +
// manual operator event `cron/content-generator.manual-trigger`. account-scope
// concurrency "cron-platform" limits to 1 simultaneous cron-* invocation.

export const cronContentGenerator = inngest.createFunction(
  {
    id: "cron-content-generator",
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    throttle: { ...CLAUDE_EVAL_THROTTLE }, // #8611 manual-fire bound (cron-budgets.ts)
    triggers: [
      { cron: "0 10 * * 2,4" },
      { event: "cron/content-generator.manual-trigger" },
    ],
  },
  cronContentGeneratorHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
