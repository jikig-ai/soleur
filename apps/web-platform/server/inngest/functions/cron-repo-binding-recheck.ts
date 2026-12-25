/**
 * cron-repo-binding-recheck — daily read-only re-verification of stored
 * repository bindings (#14378, Ref #13980).
 *
 * Evaluates every workspace with both `repo_url` and `github_installation_id`
 * set against the shared `checkBindingAuthority` predicate via the pure
 * read-only leaf `server/repo-binding-recheck.ts`.
 *
 * Strict invariants:
 *   - Zero tenant/binding DB writes, zero GitHub resource writes (proven by
 *     Guard 1 AST scan in test/recheck-repo-bindings.test.ts).
 *   - Counts-only output: NEVER prints per-binding lines, workspace IDs, user
 *     IDs, GitHub logins, or repository URLs to stdout, Inngest step state, or
 *     Sentry. Underlying helpers run in `quiet: true` mode.
 *   - Emits ONE structured counts-only WARN marker (`repo_binding_recheck_summary`)
 *     through a module-scope pino instance (level 40 -> Vector -> Better Stack)
 *     so manual triggers and daily runs are verifiable without SSH.
 *   - Posts a Sentry cron check-in (`cron-repo-binding-recheck`, ok when
 *     `status === "ok"`) and returns `{ ok, ...summary }` for RunLogMiddleware.
 *
 * ADR-033 invariants: I1 (all IO inside step.run), I2 (no claude/BYOK),
 * I5 (deterministic counts-only step.run return shapes), I6 (emits no events).
 */

import pino from "pino";
import { inngest } from "@/server/inngest/client";
import { createServiceClient } from "@/lib/supabase/service";
import { checkAppAuth } from "@/server/github-app";
import { checkBindingAuthority } from "@/server/reachable-installations";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import { reportSilentFallback } from "@/server/observability";
import {
  RECHECK_SENTRY_FEATURE,
  runRepoBindingRecheck,
  type RecheckRunResult,
} from "@/server/repo-binding-recheck";
import { eventIdOf } from "@/server/inngest/event-id";
import {
  postSentryHeartbeat,
  type HandlerArgs,
} from "./_cron-shared";

const FUNCTION_NAME = "cron-repo-binding-recheck";
const SENTRY_MONITOR_SLUG = "cron-repo-binding-recheck";
const SENTRY_FEATURE = RECHECK_SENTRY_FEATURE;
const RECHECK_BUDGET_MS = 120_000;
const RECHECK_CONCURRENCY = 4;

// Dedicated module-scope pino at WARN (level 40) so Vector's
// `app_container_warn_filter` ships it to Better Stack (mirroring
// cron-keyward-deploy-watch.ts). Carries aggregate counts and run metadata only.
const summaryLog = pino({ base: { fn: FUNCTION_NAME } });

export type CronRecheckStatus = RecheckRunResult["status"] | "app-auth-failed";

export interface CronRecheckSummary {
  readonly status: CronRecheckStatus;
  readonly total: number;
  readonly pass: number;
  readonly fail: number;
  readonly indeterminate: number;
}

export interface CronRecheckReturn extends CronRecheckSummary {
  readonly ok: boolean;
  readonly errorSummary?: CronRecheckStatus;
}

export async function cronRepoBindingRecheckHandler({
  event,
  step,
  logger,
  runId,
}: HandlerArgs): Promise<CronRecheckReturn> {
  // Step 1: read-only re-verification inside one memoized step. Catches all
  // throws so Steps 2 and 3 always execute; returns counts only (zero IDs/URLs).
  const summary = await step.run(
    "recheck-repo-bindings",
    async (): Promise<CronRecheckSummary> => {
      let appAuthOk: boolean;
      try {
        appAuthOk = await checkAppAuth("customer");
      } catch {
        appAuthOk = false;
      }
      if (!appAuthOk) {
        return {
          status: "app-auth-failed",
          total: 0,
          pass: 0,
          fail: 0,
          indeterminate: 0,
        };
      }

      try {
        const service = createServiceClient();
        const result = await runRepoBindingRecheck(
          {
            service,
            checkBindingAuthority,
            parseGithubOwnerRepoStrict,
          },
          {
            budgetMs: RECHECK_BUDGET_MS,
            concurrency: RECHECK_CONCURRENCY,
            quiet: true,
          },
        );
        return {
          status: result.status,
          total: result.total,
          pass: result.pass,
          fail: result.fail,
          indeterminate: result.indeterminate,
        };
      } catch {
        return {
          status: "select-failed",
          total: 0,
          pass: 0,
          fail: 0,
          indeterminate: 0,
        };
      }
    },
  );

  // Step 2: emit counts-only Better Stack WARN marker and fingerprinted Sentry
  // summary signals (memoized so replays never duplicate).
  await step.run("report-recheck-summary", async () => {
    const trigger = event?.name ?? "unknown";
    const eventId = eventIdOf(event, runId);
    try {
      summaryLog.warn(
        {
          status: summary.status,
          total: summary.total,
          pass: summary.pass,
          fail: summary.fail,
          indeterminate: summary.indeterminate,
          trigger,
          event_id: eventId,
        },
        `repo_binding_recheck_summary status=${summary.status} total=${summary.total} pass=${summary.pass} fail=${summary.fail} indeterminate=${summary.indeterminate} trigger=${trigger} event_id=${eventId}`,
      );
    } catch {
      // Fail-open: a logging error must never drop Sentry reporting or heartbeat.
    }

    const counts = {
      total: summary.total,
      pass: summary.pass,
      fail: summary.fail,
      indeterminate: summary.indeterminate,
    };

    if (summary.status !== "ok") {
      reportSilentFallback(null, {
        feature: SENTRY_FEATURE,
        op: "recheck-failed",
        tags: { reason: summary.status },
        fingerprint: [SENTRY_FEATURE, "recheck-failed", summary.status],
        extra: counts,
        message: "Periodic repo-binding re-verification did not complete cleanly",
      });
    }
    if (summary.fail > 0) {
      reportSilentFallback(null, {
        feature: SENTRY_FEATURE,
        op: "bindings-failed",
        fingerprint: [SENTRY_FEATURE, "bindings-failed"],
        extra: counts,
        message: "Periodic repo-binding re-verification found failing bindings",
      });
    }
    if (summary.indeterminate > 0) {
      reportSilentFallback(null, {
        feature: SENTRY_FEATURE,
        op: "bindings-indeterminate",
        fingerprint: [SENTRY_FEATURE, "bindings-indeterminate"],
        extra: counts,
        message: "Periodic repo-binding re-verification had indeterminate bindings",
      });
    }

    return { reported: true };
  });

  // Step 3: liveness check-in. Probe execution health (`status === "ok"`) drives
  // `ok`; a clean run with failing bindings checks in ok so unfixed user drift
  // never blinds missed-run detection.
  const ok = summary.status === "ok";
  await step.run("sentry-heartbeat", async () => {
    await postSentryHeartbeat({
      ok,
      sentryMonitorSlug: SENTRY_MONITOR_SLUG,
      cronName: FUNCTION_NAME,
      logger,
    });
  });

  return {
    ok,
    ...summary,
    ...(ok ? {} : { errorSummary: summary.status }),
  };
}

export const cronRepoBindingRecheck = inngest.createFunction(
  {
    id: FUNCTION_NAME,
    // Dedicated account lane: this portable read-only probe spawns no Claude/git
    // child and must not queue behind 50-60 min claude-eval crons on "cron-platform"
    // (which would miss its 30-min Sentry cron check-in margin; ADR-033).
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-repo-binding-recheck"', limit: 1 },
    ],
    timeouts: { finish: "10m" },
    retries: 1,
    triggers: [
      { cron: "11 7 * * *" },
      { event: "cron/repo-binding-recheck.manual-trigger" },
    ],
  },
  cronRepoBindingRecheckHandler as unknown as Parameters<
    typeof inngest.createFunction
  >[1],
);
