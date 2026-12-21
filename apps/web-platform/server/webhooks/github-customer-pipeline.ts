import { NextResponse } from "next/server";
import type { SupabaseClient } from "@supabase/supabase-js";
import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { reportSilentFallback } from "@/server/observability";
import { PG_UNIQUE_VIOLATION } from "@/lib/postgres-errors";
import { isGranted } from "@/server/scope-grants/is-granted";
import type { ActionClass } from "@/server/scope-grants/action-class-map";
import { isReconcilablePush } from "@/server/webhook-push-reconcilable";
import { resolveSoloFounderForInstallation } from "@/server/resolve-founder-for-installation";
import { normalizeRepoUrl } from "@/lib/repo-url";
import {
  WORKSPACE_RECONCILE_REQUESTED_EVENT,
  WORKSPACE_RECONCILE_SCHEMA_V,
} from "@/server/session-sync";
import { sendInngestWithRetry } from "@/server/inngest/send-with-retry";
import { isDraftPrCiRun, type WorkflowRunFields } from "@/server/webhook-draft-ci-run";

/** Customer App subscriptions; null marks push's dedicated reconcile branch. */
export const CUSTOMER_GITHUB_EVENT_TABLE: Record<string, ActionClass | null> = {
  pull_request: "engineering.pr_review_pending",
  workflow_run: "engineering.ci_failed",
  issues: "triage.p0p1_issue",
  push: null,
};

export interface CustomerWebhookBody {
  installation?: {
    id?: number;
    account?: { id?: number } | null;
  };
  action?: string;
  workflow_run?: WorkflowRunFields & { conclusion?: string | null };
  ref?: string;
  before?: string;
  after?: string;
  repository?: {
    default_branch?: string;
    full_name?: string;
    owner?: { id?: number } | null;
  } | null;
}

/**
 * Cheap payload pre-filter only. Repository owner wins whenever repository is
 * present; installation.account is used only when repository is absent. The
 * positive decision still requires the customer-JWT binding lookup.
 */
export function ownerIdForDelivery(body: CustomerWebhookBody): number | null {
  if (body.repository !== undefined && body.repository !== null) {
    return body.repository.owner?.id ?? null;
  }
  return body.installation?.account?.id ?? null;
}

/** ADR-036 drop-before-dedup claim, immediately before each dispatch. */
export async function claimDedupRow(
  supabase: SupabaseClient,
  deliveryId: string,
  githubEvent: string,
): Promise<NextResponse | null> {
  const { error: dedupErr } = await supabase
    .from("processed_github_events")
    .insert({ delivery_id: deliveryId });
  if (!dedupErr) return null;
  if (dedupErr.code === PG_UNIQUE_VIOLATION) {
    logger.info(
      { deliveryId, githubEvent },
      "GitHub webhook replay — delivery_id already processed, skipping",
    );
    return NextResponse.json({ received: true });
  }
  logger.error(
    { err: dedupErr, deliveryId },
    "GitHub webhook dedup insert failed — returning 500",
  );
  Sentry.captureException(dedupErr, {
    tags: { feature: "github-webhook", op: "dedup-insert", appKind: "customer" },
    extra: { deliveryId, githubEvent },
  });
  return NextResponse.json({ error: "DB error" }, { status: 500 });
}

/** Release a claimed row after dispatch failure; delete failure is tolerated. */
export async function releaseDedupRow(
  supabase: SupabaseClient,
  deliveryId: string,
): Promise<void> {
  const { error } = await supabase
    .from("processed_github_events")
    .delete()
    .eq("delivery_id", deliveryId);
  if (error) {
    logger.error(
      { err: error, deliveryId },
      "GitHub webhook: failed to release dedup row on handler error — redelivery will be short-circuited",
    );
    Sentry.captureException(error, {
      tags: { feature: "github-webhook", op: "dedup-release", appKind: "customer" },
      extra: { deliveryId },
    });
  }
}

interface DispatchCustomerEventArgs {
  supabase: SupabaseClient;
  rawBody: string;
  deliveryId: string;
  githubEvent: string;
  installationId: number;
  body: CustomerWebhookBody;
}

/**
 * Post-binding pipeline moved from the ops route. Drop filters still precede
 * dedup; every claim is immediately before its send and every send failure
 * releases the claim. No service client is constructed in this module.
 */
export async function dispatchCustomerEvent({
  supabase,
  rawBody,
  deliveryId,
  githubEvent,
  installationId,
  body,
}: DispatchCustomerEventArgs): Promise<NextResponse> {
  if (githubEvent === "workflow_run" && body.workflow_run?.conclusion !== "failure") {
    return NextResponse.json({ received: true });
  }

  if (githubEvent === "push") {
    const reconcilable = isReconcilablePush({
      ...body,
      repository: body.repository ?? undefined,
    });
    if (!reconcilable.ok) {
      logger.warn(
        { deliveryId, reason: reconcilable.reason, ref: body.ref },
        "GitHub webhook push: not reconcilable — drop",
      );
      return NextResponse.json({ received: true });
    }
    const claimed = await claimDedupRow(supabase, deliveryId, githubEvent);
    if (claimed) return claimed;
    try {
      const { inngest } = await import("@/server/inngest/client");
      await sendInngestWithRetry(
        () =>
          inngest.send({
            id: `github-${deliveryId}`,
            name: WORKSPACE_RECONCILE_REQUESTED_EVENT,
            v: WORKSPACE_RECONCILE_SCHEMA_V,
            data: {
              installationId,
              deliveryId,
              defaultBranch: reconcilable.defaultBranch,
              headSha: reconcilable.headSha,
              beforeSha: reconcilable.beforeSha,
              fullName: reconcilable.fullName,
              pushReceivedAt: Date.now(),
            },
          } as Parameters<typeof inngest.send>[0]),
        { feature: "github-webhook", deliveryId },
      );
    } catch (err) {
      reportSilentFallback(
        {
          name: err instanceof Error ? err.name : typeof err,
          message: err instanceof Error ? err.message : String(err),
        },
        {
          feature: "github-webhook",
          op: "inngest-send-push",
          tags: { appKind: "customer" },
          extra: { deliveryId, installationId },
          message: "GitHub webhook push: inngest.send failed — releasing dedup row",
        },
      );
      await releaseDedupRow(supabase, deliveryId);
      return NextResponse.json({ error: "Dispatch failed" }, { status: 500 });
    }
    return NextResponse.json({ received: true });
  }

  const fullName = body.repository?.full_name;
  if (!fullName) {
    logger.warn(
      { installationId, deliveryId, githubEvent },
      "GitHub webhook: non-push event has no repository.full_name — cannot repo-scope founder, 404",
    );
    return NextResponse.json(
      { error: "No repository for installation" },
      { status: 404 },
    );
  }
  const targetRepoUrl = normalizeRepoUrl(`https://github.com/${fullName}`);
  const founderResolution = await resolveSoloFounderForInstallation(
    installationId,
    targetRepoUrl,
    supabase,
    { appKind: "customer" },
  );
  if (founderResolution.kind === "db-error") {
    logger.error(
      { installationId, deliveryId },
      "GitHub webhook: founder resolution DB error",
    );
    return NextResponse.json({ error: "DB error" }, { status: 500 });
  }
  if (founderResolution.kind === "ambiguous") {
    Sentry.captureException(
      new Error("ambiguous founder for installation (>1 solo workspaces)"),
      {
        level: "error",
        tags: { feature: "github-webhook", op: "founder-ambiguous", appKind: "customer" },
        extra: { installationId, deliveryId, count: founderResolution.count },
      },
    );
    return NextResponse.json(
      { error: "Ambiguous founder for installation" },
      { status: 404 },
    );
  }
  if (founderResolution.kind === "none") {
    logger.warn(
      { installationId, deliveryId, githubEvent },
      "GitHub webhook: no founder for installation_id — 404",
    );
    return NextResponse.json({ error: "No founder for installation" }, { status: 404 });
  }
  const founderId = founderResolution.founderId;

  const actionClass = CUSTOMER_GITHUB_EVENT_TABLE[githubEvent];
  if (!actionClass) {
    logger.info(
      { githubEvent, deliveryId },
      "GitHub webhook: unsupported event — ignoring",
    );
    return NextResponse.json({ received: true });
  }

  const grant = await isGranted(supabase, founderId, actionClass);
  if (!grant) {
    logger.info(
      { founderId, actionClass, deliveryId },
      "GitHub webhook: no active scope_grant — skip inngest.send (fail-closed)",
    );
    return NextResponse.json({ received: true });
  }

  if (githubEvent === "workflow_run") {
    const draftCi = await isDraftPrCiRun({
      installationId,
      fullName,
      run: body.workflow_run,
      appKind: "customer",
    });
    if (draftCi.drop) {
      logger.info(
        {
          deliveryId,
          installationId,
          fullName,
          prNumber: draftCi.prNumber,
          headSha: draftCi.headSha,
        },
        "GitHub webhook workflow_run: draft PR CI run (light by design) — dropped, no ci_failed card",
      );
      return NextResponse.json({ received: true });
    }
  }

  const claimed = await claimDedupRow(supabase, deliveryId, githubEvent);
  if (claimed) return claimed;

  try {
    const { inngest } = await import("@/server/inngest/client");
    const { redactGithubSourcedText } = await import("@/lib/safety/redaction-allowlist");
    const redactedRawBody = redactGithubSourcedText(rawBody);
    await sendInngestWithRetry(
      () =>
        inngest.send({
          id: `github-${deliveryId}`,
          name: actionClass,
          v: "1",
          data: {
            founderId,
            installationId,
            deliveryId,
            githubEvent,
            action: body.action ?? null,
            tier: grant.tier,
            rawBody: redactedRawBody,
          },
        } as Parameters<typeof inngest.send>[0]),
      { feature: "github-webhook", deliveryId },
    );
  } catch (err) {
    reportSilentFallback(
      {
        name: err instanceof Error ? err.name : typeof err,
        message: err instanceof Error ? err.message : String(err),
      },
      {
        feature: "github-webhook",
        op: "inngest-send",
        tags: { appKind: "customer" },
        extra: { deliveryId, actionClass, founderId },
        message: "GitHub webhook: inngest.send failed — releasing dedup row",
      },
    );
    await releaseDedupRow(supabase, deliveryId);
    return NextResponse.json({ error: "Dispatch failed" }, { status: 500 });
  }

  return NextResponse.json({ received: true });
}
