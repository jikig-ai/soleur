// Workspace sync-health probe — detects workspaces that are connected
// (repo_status='ready') but UNREACHABLE by the webhook-driven reconcile
// because their github_installation_id is NULL.
//
// Why this exists: KB sync is driven entirely by the GitHub push webhook,
// which resolves target workspaces with
//   WHERE github_installation_id = <push.installation.id> AND repo_url = <repo>
// (workspace-reconcile-on-push.ts). A workspace whose github_installation_id
// is NULL — e.g. a legacy connection that predates the GitHub App model, or a
// row left behind by an incomplete re-auth — can NEVER match that filter, so
// it silently never syncs AND writes zero kb_sync_history rows (it never even
// enters the fan-out loop). That exact state froze the founder's own KB for
// ~5 weeks before anyone noticed, because nothing was loud.
//
// This cron makes that class loud AND self-heals the recoverable subset (#5675):
// arm-1 is a daily scan of `repo_status='ready' AND github_installation_id IS
// NULL` workspaces that, for each SOLO finding, asks the same binding
// authority the setup route uses (`checkBindingAuthority` — owner's login via
// `resolveGithubLoginForUser`, membership-only installation ids, and
// `resolveOwningInstallationForRepoDetailed` on one shared deadline) and, on `owned`, BACKFILLS
// github_installation_id via the canonical writeRepoColsToWorkspace boundary,
// conditionally on the row still having a NULL installation and the same
// repo_url — so the workspace becomes reachable by the push reconcile and the
// standing Sentry signal clears on the next scan. Team workspaces (never
// auto-detect their install — see detect-installation) and findings the
// authority does not answer `owned` for keep a visible per-reason
// reportSilentFallback signal, except typed installation-not-bound refusals,
// which emit one info breadcrumb without a per-tick Sentry error. Other signals
// fold recurring occurrences into one issue per reason, no daily flood. An
// inconclusive answer no-ops as transient,
// self-recovers next fire, and is folded into one arm1-indeterminate signal
// per run. It NEVER flips `repo_status` (a state flip to 'error'
// would 409 the /api/kb/tree read and BLANK the user's tree — strictly worse
// than a stale-but-visible tree), carrying forward only that narrow ADR-044
// sub-rule. No migration, no UI change; the only write is the entitlement-scoped
// solo-only credential backfill.
//
// ADR-033 invariants: I1 (all IO inside step.run), I2 (no claude/BYOK),
// I5 (deterministic step.run return shapes), I6 (emits no Inngest events).

import * as Sentry from "@sentry/nextjs";
import { inngest } from "@/server/inngest/client";
import { assertCustomerInstallationBound } from "@/server/github/customer-bindings";
import { isInstallationNotBoundError } from "@/server/github/installation-errors";
import { notifyInboxItem } from "@/server/notifications";
import { reportSilentFallback } from "@/server/observability";
import { getDefaultBranchHeadCommitAt } from "@/server/github-app";
import { checkBindingAuthority } from "@/server/reachable-installations";
import { parseGithubOwnerRepoStrict } from "@/server/github-repo-parse";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import { writeRepoColsToWorkspace } from "@/server/workspace-repo-mirror";
import { resolveInstallationIdForWorkspace } from "@/server/resolve-installation-id-for-workspace";
import { postSentryHeartbeat, type HandlerArgs } from "./_cron-shared";
// #5689 item 2 — immediate re-sync after backfill. `moduleLogger` (the pino
// module logger) is required by syncWorkspace's typed `Logger` param; arm-1's
// loose HandlerArgs `logger` is not assignable (mirrors reconcile-on-push).
import { promises as fs } from "node:fs";
import moduleLogger from "@/server/logger";
import { syncWorkspace } from "@/server/workspace-sync";
import { workspacePathForWorkspaceId } from "@/server/workspace-resolver";
import {
  ERROR_CLASS_WORKSPACE_NOT_READY,
  ERROR_CLASS_INSTALLATION_NOT_BOUND,
  appendKbSyncRowForWorkspace,
} from "@/server/session-sync";

// Duplicated from workspace-reconcile-on-push.ts (private local there; taste:
// duplication over coupling for a 6-line fs probe). Readiness = filesystem
// existence (ADR-044). A reconciled `ready` row whose dir is absent skips the
// sync without touching git.
async function workspaceDirExists(path: string): Promise<boolean> {
  try {
    const st = await fs.stat(path);
    return st.isDirectory();
  } catch {
    return false;
  }
}

const SENTRY_MONITOR_SLUG = "cron-workspace-sync-health";
const SENTRY_FEATURE = "workspace-sync-health";

function addInstallationNotBoundBreadcrumb(
  op: string,
  workspaceId: string,
  installationId?: number,
): void {
  Sentry.addBreadcrumb({
    category: "workspace-sync-health",
    message: "installation-not-bound",
    level: "info",
    data: {
      op,
      reason: "installation-not-bound",
      workspaceIdHash: hashUserIdValue(workspaceId),
      ...(installationId === undefined ? {} : { installationId }),
    },
  });
}

// Arm 3 (#4717) — went-quiet detection tuning.
// Cross-clock guard: the default-branch HEAD `committer.date` comes from GitHub's
// clock, lastOk from ours. The slack must exceed GitHub↔our NTP skew (sub-second
// in practice); 5min is generous headroom. It is NOT a tuning knob — keep it a
// file-local literal. (committer.date is client-rewritable; see the arm-3 block.)
const FRESHNESS_SLACK_MS = 5 * 60 * 1000;
// Staleness floor. A blank or `0` env var must NOT yield a 0-day firehose, so the
// guard rejects non-finite AND non-positive values (mirrors WORKSPACE_RECONCILE_
// IGNORE_REPOS — non-secret, .env.example, not Doppler).
const KB_WENT_QUIET_MAX_GAP_DAYS = (() => {
  const n = Number(process.env.KB_WENT_QUIET_MAX_GAP_DAYS);
  return Number.isFinite(n) && n > 0 ? n : 3;
})();

interface ScanResult {
  ok: boolean;
  findings: { workspaceId: string; repoUrl: string | null }[];
  error: string | null;
}

// PR-2b Shape B (#5437) shared Step-A query for arms 2 & 3. PURE: it does ONLY
// the authoritative-readiness query against `workspaces` and returns the rows +
// error — it owns NO step boundary, NO reportSilentFallback, NO projection, and
// NO early-return policy. Each arm keeps those itself (own op-slug, own
// {reported:0}/{wentQuiet:0} shape, own readyIds/repoUrlById projection) so the
// arms stay independently observable and their step-return contracts are local.
//
// INTENTIONAL team-workspace drop (data-integrity): this returns ALL ready
// workspaces incl. TEAM rows (team workspaces have a fresh-uuid id). Step B's
// `.in("id", readyIds)` against `users` matches nothing for a team id (a team
// uuid is never a users.id), so team workspaces are silently dropped from arms
// 2 & 3 — INTENTIONAL: kb_sync_history is users-keyed (mig 017); team sync-health
// is out of scope for these arms (arm 1 still reports team workspaces, with a
// null install). `workspaces.repo_status` has no index (seq scan; negligible at
// current scale — the future optimization is a partial index
// `workspaces_repo_status_ready_idx WHERE repo_status='ready'`, NOT added here
// to keep this PR migration-free).
type ReadyWorkspaceRow = { id: string; repo_url: string | null };
// Minimal structural shape of the service-role client this helper needs — the
// `.from(table).select(cols).eq(col,val)` thenable. Mirrors the injected-client
// pattern in resolve-installation-id-for-workspace.ts (no full SupabaseClient
// type dependency, no `any`).
type ReadyScanChain = {
  select: (cols: string) => ReadyScanChain;
  eq: (col: string, val: string) => ReadyScanChain;
  then: (
    resolve: (v: {
      data: ReadyWorkspaceRow[] | null;
      error: { message: string } | null;
    }) => unknown,
  ) => Promise<unknown>;
};
async function scanReadyWorkspaces(service: {
  from: (table: string) => unknown;
}): Promise<{
  rows: ReadyWorkspaceRow[];
  error: { message: string } | null;
}> {
  const { data, error } = await (service.from("workspaces") as ReadyScanChain)
    .select("id, repo_url")
    .eq("repo_status", "ready");
  return { rows: data ?? [], error };
}

// Parse `owner/repo` from a canonical `https://host/owner/repo(.git)` URL.
// Returns null on a falsy owner|repo (malformed/legacy row). Used by arm-3's
// went-quiet probe (read-only); arm-1 binds, so it uses the strict parser.
function parseOwnerRepo(repoUrl: string): [string, string] | null {
  const slug = repoUrl
    .replace(/^https?:\/\/[^/]+\//i, "")
    .replace(/\.git$/i, "");
  const [owner, repo] = slug.split("/");
  if (!owner || !repo) return null;
  return [owner, repo];
}

// Arm-1 reconcile decision (#5675). A 3-outcome union (simplicity review):
//   reconciled → backfill the owned install via a conditional
//                writeRepoColsToWorkspace.
//   skip       → keep the visible per-reason reportSilentFallback signal,
//                except installation-not-bound, which gets an info breadcrumb
//                and no per-tick error. Other reasons stay visible, including a
//                malformed repo_url; the caller emits op:ready-null-installation
//                carrying the reason.
//   transient  → an inconclusive answer (identity read, GitHub, membership read
//                or deadline); no write, no per-finding signal, self-recovers;
//                folded into one arm1-indeterminate signal per run.
export type Arm1SkipReason =
  | "team-workspace-never-auto-detect"
  | "malformed-repo-url"
  | "owner-login-unresolved"
  | "owner-lacks-repo-write"
  | "installation-not-bound"
  | "needs-reauth";
type Arm1Outcome =
  | { kind: "reconciled"; installId: number; repoUrl: string }
  | { kind: "skip"; reason: Arm1SkipReason }
  | { kind: "transient"; stage: string };

/**
 * Compile-time static, PII-free reconnect prompt for verified solo owners
 * skipped by arm-1 (#14378, CPO + CLO sign-off).
 */
export const SOLO_OWNER_RECONNECT_TITLE =
  "Reconnect GitHub in Settings so Soleur can keep your project up to date.";

/** Direct anchor to the Settings project card so mobile founders land on Reconnect (#14429). */
export const SOLO_OWNER_RECONNECT_PATH = "/dashboard/settings#project";

/**
 * Notify a verified solo owner ONLY for owner-actionable skip reasons.
 * Excludes `installation-not-bound` (#14580 / Gate-A hold) and
 * `team-workspace-never-auto-detect`.
 */
export function shouldNotifySoloOwnerOnArm1Skip(
  isSolo: boolean,
  reason: Arm1SkipReason,
): boolean {
  if (!isSolo) return false;
  switch (reason) {
    case "owner-login-unresolved":
    case "owner-lacks-repo-write":
    case "needs-reauth":
    case "malformed-repo-url":
      return true;
    case "installation-not-bound":
    case "team-workspace-never-auto-detect":
      return false;
    default: {
      const unreachable: never = reason;
      return unreachable;
    }
  }
}

/** Monthly workspace-scoped dedup key for solo-owner reconnect notifications (UTC YYYY-MM). */
export function soloReconnectDedupKey(now: Date = new Date()): string {
  return `repo-reconnect:${now.toISOString().slice(0, 7)}`;
}

const ARM1_OWNER_CHUNK = 100;
const ARM1_OWNER_PAGE_SIZE = 1000;
const ARM1_OWNER_MAX_PAGES = 100;

// Minimal service shape `decideArm1Reconcile` needs: the service accepted by
// checkBindingAuthority — avoids a full SupabaseClient dependency here. The
// caller passes the same client to writeRepoColsToWorkspace separately (its own
// structural ServiceClientLike).
type Arm1Service = Parameters<typeof checkBindingAuthority>[1]["service"];

// Decide arm-1's action for ONE finding with the same binding authority as the
// setup route: owner/repo from the strict parser, then checkBindingAuthority
// (owner's login for user_id == the solo workspace id, ADR-038 N2; membership-
// only install set; shared 20 s deadline). Only `owned` is backfilled, so an
// installation the owner cannot reach, or a repository the owner cannot write,
// is never bound. Pure decision: it performs NO write and NO signal — the
// caller does, inside the per-workspace step.run boundary, so the outcome stays
// a deterministic value.
async function decideArm1Reconcile(
  service: Arm1Service,
  finding: { workspaceId: string; repoUrl: string | null },
  isSolo: boolean,
): Promise<Arm1Outcome> {
  // 1. Team / no-resolvable-owner: NEVER auto-detect a team install.
  if (!isSolo) {
    return { kind: "skip", reason: "team-workspace-never-auto-detect" };
  }
  // 2. owner/repo from repo_url (strict github.com shape). A malformed/legacy
  //    row is still a stuck ready+NULL-install workspace, so it keeps the
  //    visible signal (the caller emits op:ready-null-installation).
  const repoUrl = finding.repoUrl;
  const parsed = repoUrl === null ? null : parseGithubOwnerRepoStrict(repoUrl);
  if (repoUrl === null || !parsed) return { kind: "skip", reason: "malformed-repo-url" };
  // 3. The shared binding authority (GitHub path segments are lowercased inside).
  const owning = await checkBindingAuthority("customer", {
    service,
    userId: finding.workspaceId,
    owner: parsed.owner,
    repo: parsed.repo,
    feature: SENTRY_FEATURE,
  });
  switch (owning.outcome) {
    case "owned":
      return { kind: "reconciled", installId: owning.installId, repoUrl };
    case "identity-unavailable":
      return { kind: "transient", stage: "identity" };
    case "identity-required":
      return { kind: "skip", reason: "owner-login-unresolved" };
    case "no-write":
      return { kind: "skip", reason: "owner-lacks-repo-write" };
    case "installation-not-bound":
      return { kind: "skip", reason: "installation-not-bound" };
    case "not-visible":
      return { kind: "skip", reason: "needs-reauth" };
    case "indeterminate":
      return { kind: "transient", stage: owning.stage };
    default: {
      const unreachable: never = owning;
      return unreachable;
    }
  }
}

export async function cronWorkspaceSyncHealthHandler({
  step,
  logger,
}: HandlerArgs): Promise<ScanResult> {
  // Step 1: scan workspaces for the ready-but-unreconcilable class.
  const scan = await step.run("scan-ready-null-installation", async (): Promise<ScanResult> => {
    const { createServiceClient } = await import("@/lib/supabase/service");
    const service = createServiceClient();
    // `workspaces.repo_status` has no index (seq scan; negligible at current
    // scale; the future optimization is a partial index
    // `workspaces_repo_status_ready_idx WHERE repo_status='ready'` — NOT added
    // here to keep this PR migration-free). Same applies to arms 2/3's Step-A.
    const { data, error } = await service
      .from("workspaces")
      .select("id, repo_url")
      .eq("repo_status", "ready")
      .is("github_installation_id", null);
    if (error) {
      reportSilentFallback(error, {
        feature: SENTRY_FEATURE,
        op: "scan",
        message: "Workspace sync-health scan failed",
      });
      return { ok: false, findings: [], error: error.message };
    }
    const rows = (data as { id: string; repo_url: string | null }[] | null) ?? [];
    return {
      ok: true,
      findings: rows.map((r) => ({ workspaceId: r.id, repoUrl: r.repo_url })),
      error: null,
    };
  });

  // Step 2: reconcile each unreachable workspace (#5675). Each is a workspace
  // the user believes is connected ('ready') but that the reconcile can never
  // select. For a SOLO finding we resolve the owner's entitlement-scoped owning
  // install and backfill it; team/unresolvable findings keep the visible folded
  // signal; a degraded probe no-ops. NEVER flips repo_status.
  if (scan.ok && scan.findings.length > 0) {
    // Solo classification (#14378, P1-1): verify true solo ownership against
    // `workspace_members` — strictly 1 member row whose `user_id === workspace_id`
    // AND `role === "owner"`. Checking `users` alone would treat an N2 workspace
    // that added members or transferred ownership as solo, risking a targeted
    // reconnect notification to a demoted or former member.
    // On a lookup error we fall back to null → every finding is treated as
    // non-solo (skip + keep the visible signal, zero notifications, zero writes).
    const ownerById = await step.run(
      "scan-arm1-owners",
      async (): Promise<Record<string, string | null> | null> => {
        const { createServiceClient } = await import("@/lib/supabase/service");
        const service = createServiceClient();
        const ids = [...new Set(scan.findings.map((f) => f.workspaceId))];
        const membersByWorkspace = new Map<
          string,
          { workspace_id: string; user_id: string; role: string }[]
        >();
        for (let i = 0; i < ids.length; i += ARM1_OWNER_CHUNK) {
          const chunk = ids.slice(i, i + ARM1_OWNER_CHUNK);
          let chunkDone = false;
          for (let pageIndex = 0; pageIndex < ARM1_OWNER_MAX_PAGES; pageIndex++) {
            const from = pageIndex * ARM1_OWNER_PAGE_SIZE;
            const { data, error } = await service
              .from("workspace_members")
              .select("workspace_id, user_id, role")
              .in("workspace_id", chunk)
              .order("workspace_id", { ascending: true })
              .order("user_id", { ascending: true })
              .range(from, from + ARM1_OWNER_PAGE_SIZE - 1);
            if (error) {
              reportSilentFallback(error, {
                feature: SENTRY_FEATURE,
                op: "scan-arm1-owners",
                message:
                  "Arm-1 owner lookup failed — treating all findings as non-solo (skip + keep signal)",
              });
              return null;
            }
            const page =
              (data as
                | { workspace_id: string; user_id: string; role: string }[]
                | null) ?? [];
            for (const row of page) {
              const list = membersByWorkspace.get(row.workspace_id) ?? [];
              list.push(row);
              membersByWorkspace.set(row.workspace_id, list);
            }
            if (page.length < ARM1_OWNER_PAGE_SIZE) {
              chunkDone = true;
              break;
            }
          }
          if (!chunkDone) {
            reportSilentFallback(null, {
              feature: SENTRY_FEATURE,
              op: "scan-arm1-owners",
              message:
                "Arm-1 owner lookup exceeded page bound — treating all findings as non-solo (skip + keep signal)",
            });
            return null;
          }
        }
        const soloIds: Record<string, null> = {};
        for (const wsId of ids) {
          const rows = membersByWorkspace.get(wsId) ?? [];
          if (
            rows.length === 1 &&
            rows[0].user_id === wsId &&
            rows[0].role === "owner"
          ) {
            soloIds[wsId] = null;
          }
        }
        return soloIds;
      },
    );

    let reconciled = 0;
    let skipped = 0;
    let transient = 0;
    let raced = 0;
    let synced = 0;
    const transientStages = new Set<string>();
    for (const f of scan.findings) {
      // Per-workspace step boundary (ADR-033 I5): each backfill memoizes
      // independently so a mid-loop throw does not re-probe/re-write others.
      const outcome = await step.run(
        `reconcile-${f.workspaceId}`,
        async (): Promise<Arm1Outcome & { synced?: boolean; raced?: boolean }> => {
          const { createServiceClient } = await import(
            "@/lib/supabase/service"
          );
          const service = createServiceClient();
          const skipInstallationNotBound = (installationId?: number) => {
            addInstallationNotBoundBreadcrumb(
              "ready-null-installation",
              f.workspaceId,
              installationId,
            );
            return {
              kind: "skip" as const,
              reason: "installation-not-bound" as const,
            };
          };
          const isSolo = ownerById !== null && f.workspaceId in ownerById;
          const decision = await decideArm1Reconcile(service, f, isSolo);
          let didSync: boolean | undefined;
          if (decision.kind === "reconciled") {
            // Canonical write boundary, keyed on the finding's own id and
            // conditional on the row still having no installation and the same
            // repo_url (a concurrent connect or disconnect wins). A 0-row result
            // under the match is an expected race: no Sentry event, no re-sync.
            // A db error is still mirrored by the helper.
            let written: boolean;
            try {
              const result = await writeRepoColsToWorkspace(
                service,
                f.workspaceId,
                { github_installation_id: decision.installId },
                { match: { github_installation_id: null, repo_url: decision.repoUrl } },
              );
              written = result.written;
            } catch (err) {
              if (isInstallationNotBoundError(err)) {
                return skipInstallationNotBound(decision.installId);
              }
              throw err;
            }
            if (!written) return { ...decision, raced: true };
            // #5689 item 2 — immediate re-sync. The backfill above COMMITS FIRST
            // (re-entrancy: the row leaves arm-1's ready+NULL-install scan, so a
            // failed sync is never re-backfilled and arm-1 does NOT re-sync it —
            // push + arm-2 stale-sync-failed own the failure loudness). syncWorkspace
            // pulls the live default-branch HEAD as a system job (D43: no acting user,
            // the repo row keyed on f.workspaceId); the workspace-keyed audit writer
            // takes f.workspaceId too. Truthful `reconcile_backfill` trigger (never
            // webhook_push); op "manual" = the system-resync convention (no op-union
            // widening). No Inngest event — ADR-033 I6 preserved.
            const workspacePath = workspacePathForWorkspaceId(f.workspaceId);
            const completedAt = Date.now();
            const auditBase = {
              at: new Date(completedAt).toISOString(),
              trigger: "reconcile_backfill" as const,
              sync_completed_at: completedAt,
              workspace_id: f.workspaceId,
            };
            if (!(await workspaceDirExists(workspacePath))) {
              await appendKbSyncRowForWorkspace(service, f.workspaceId, {
                ...auditBase,
                ok: false,
                error_class: ERROR_CLASS_WORKSPACE_NOT_READY,
              });
              didSync = false;
            } else {
              const syncResult = await syncWorkspace(
                decision.installId,
                workspacePath,
                moduleLogger,
                // D43: a system job, so the self-heal reads the repo by the finding's own workspace id through the
                // service client (a tenant mint for a workspace id that is not a user returns no row: remote_state).
                { system: true, workspaceId: f.workspaceId, op: "manual" },
              );
              if (syncResult.ok) {
                await appendKbSyncRowForWorkspace(service, f.workspaceId, {
                  ...auditBase,
                  ok: true,
                  ...(syncResult.recovered ? { recovered: true } : {}),
                });
                didSync = true;
              } else {
                // #12600 D23 / #14429: designed holds (`held`) and expected binding refusals
                // (`installation_not_bound`) are already emitted upstream; skip duplicate capture
                // and keep the audit row.
                if (
                  !syncResult.held &&
                  syncResult.errorClass !== ERROR_CLASS_INSTALLATION_NOT_BOUND
                ) {
                  reportSilentFallback(syncResult.error, {
                    feature: SENTRY_FEATURE,
                    op: "reconcile-backfill-sync",
                    extra: { workspaceId: f.workspaceId },
                    message: "Immediate re-sync after backfill failed",
                  });
                }
                await appendKbSyncRowForWorkspace(service, f.workspaceId, {
                  ...auditBase,
                  ok: false,
                  error_class: syncResult.errorClass,
                });
                didSync = false;
              }
            }
          } else if (decision.kind === "skip") {
            const reason = decision.reason;
            if (reason === "installation-not-bound") {
              return skipInstallationNotBound();
            }
            // Other skip reasons keep their visible per-reason signal. Message
            // path (null first argument) preserves the reason tag and fingerprint.
            reportSilentFallback(null, {
              feature: SENTRY_FEATURE,
              op: "ready-null-installation",
              tags: { reason },
              fingerprint: [SENTRY_FEATURE, "ready-null-installation", reason],
              extra: { workspaceId: f.workspaceId },
              message: "workspace has a repository but no installation binding",
            });
            // #14378 Part 2: notify verified solo owners on owner-actionable skips
            // so they can reconnect in Settings (deduplicated monthly per workspace).
            if (shouldNotifySoloOwnerOnArm1Skip(isSolo, reason)) {
              await notifyInboxItem({
                workspaceId: f.workspaceId,
                userId: f.workspaceId,
                severity: "action_required",
                source: "system",
                title: SOLO_OWNER_RECONNECT_TITLE,
                sourceRef: { path: SOLO_OWNER_RECONNECT_PATH },
                deepLinkPath: SOLO_OWNER_RECONNECT_PATH,
                dedupKey: soloReconnectDedupKey(),
              });
            }
          }
          return { ...decision, synced: didSync };
        },
      );
      if (outcome.kind === "reconciled") {
        if (outcome.raced) {
          raced++;
        } else {
          reconciled++;
          if (outcome.synced) synced++;
        }
      } else if (outcome.kind === "transient") {
        transient++;
        transientStages.add(outcome.stage);
      } else skipped++;
    }
    // One folded signal per run for every inconclusive finding, inside a
    // memoized step so an Inngest replay of later steps does not repeat it.
    const transientCount = transient;
    const stage =
      transientStages.size === 1 ? [...transientStages][0] : "mixed";
    await step.run("report-arm1-indeterminate", async () => {
      if (transientCount > 0) {
        reportSilentFallback(null, {
          feature: SENTRY_FEATURE,
          op: "arm1-indeterminate",
          tags: { stage },
          extra: { count: transientCount },
          message: "workspace-sync-health arm-1 could not decide some findings",
        });
      }
      return { reported: transientCount > 0 };
    });
    logger.info(
      { fn: "cron-workspace-sync-health", reconciled, skipped, transient, raced, synced },
      "Arm-1 reconcile complete",
    );
  }

  // Step 2b (item 2, #4712): ready + INSTALLED workspaces whose owner's LATEST
  // kb_sync_history row is ok:false — a persistent recorded sync failure that
  // item-1's NULL-install scan can never catch (those write zero rows). This
  // class IS installed, so the webhook reaches it, but the sync keeps failing
  // and the user just sees a stale tree.
  //
  // PR-2b Shape B (#5437): READINESS is now read from the authoritative
  // `workspaces.repo_status` (mig 108 source of truth, written by #5466), NOT the
  // STALE `users.repo_status`. Step A scans `workspaces` for repo_status='ready'
  // (mirrors arm 1's idiom); Step B fetches `kb_sync_history` from `users` by the
  // same ids (`.in("id", ids)`) — that column lives on `users` only (mig 017) and
  // ADR-044 deliberately did NOT relocate it; the solo workspaces.id == users.id
  // (ADR-038/053 N2). The INSTALL is resolved per-row from the user's solo
  // `workspaces` row via resolveInstallationIdForWorkspace (#5470). This fixes a
  // BIDIRECTIONAL latent bug: newly-connected users (no `users.repo_status` write
  // but `workspaces.repo_status='ready'`) are now CAUGHT (Direction A), and
  // stale-`users.repo_status`-ready users whose live workspace is NOT ready are
  // now correctly DROPPED (Direction B). Read-only; reports in-place and
  // deliberately does NOT widen the function's ScanResult return.
  await step.run("scan-stale-sync-failed", async (): Promise<{ reported: number }> => {
    const { createServiceClient } = await import("@/lib/supabase/service");
    const service = createServiceClient();
    // Step A: authoritative readiness from workspaces (solo id == users.id) via
    // the shared PURE helper. The reportSilentFallback (own op-slug) + the
    // {reported:0} early-return policy stay HERE in the arm, not in the helper.
    const { rows: wsRows, error: wsError } = await scanReadyWorkspaces(service);
    if (wsError) {
      reportSilentFallback(wsError, {
        feature: SENTRY_FEATURE,
        op: "scan-stale",
        message: "Stale-sync-failed scan failed",
      });
      return { reported: 0 };
    }
    const readyIds = wsRows.map((w) => w.id);
    // Step-scoped early return MUST return the step's shape ({reported:0}) — it
    // returns from THIS callback, never bubbling to the handler (a bare bubble
    // would skip the separate sentry-heartbeat step and false-alarm a missed
    // checkin). Mirrors the "Heartbeat isolation is STRUCTURAL" contract.
    if (readyIds.length === 0) return { reported: 0 };
    // Step B: kb_sync_history lives on users only — fetch by the same ids. Reuse
    // the scan-stale op slug on error (no new slug — op-contract continuity).
    // Cardinality: internal-only/solo-workspace scale keeps `readyIds` small; if
    // ready-workspace cardinality crosses ~few-hundred, chunk this `.in()`
    // (PostgREST URL-length ceiling ~200-400 ids).
    const { data, error } = await service
      .from("users")
      .select("id, kb_sync_history")
      .in("id", readyIds);
    if (error) {
      reportSilentFallback(error, {
        feature: SENTRY_FEATURE,
        op: "scan-stale",
        message: "Stale-sync-failed scan failed",
      });
      return { reported: 0 };
    }
    const rows = (data as { id: string; kb_sync_history: unknown }[] | null) ?? [];
    let reported = 0;
    for (const r of rows) {
      // Latest row only (at(-1)) — NOT .some(): a since-recovered repo whose
      // history contains an old ok:false must not fire. Legacy {date,count}
      // rows and ok:true rows are excluded by the `'ok' in latest` guard.
      const history = Array.isArray(r.kb_sync_history) ? r.kb_sync_history : [];
      const latest = history.at(-1);
      if (
        typeof latest === "object" &&
        latest !== null &&
        "ok" in latest &&
        (latest as { ok: unknown }).ok === false
      ) {
        // Resolve the install from the user's solo workspace. A null result
        // (not connected) is the dropped install predicate's per-row
        // equivalent — skip, do not report. Newly-connected users (whose legacy
        // `users` install column is NULL but whose `workspaces` row is
        // populated) are now CAUGHT here, where the old `users` predicate
        // false-negatively excluded them (#5470 Test Scenario 6).
        const install = await resolveInstallationIdForWorkspace(r.id, service);
        if (install === null) continue;
        try {
          await assertCustomerInstallationBound(install);
        } catch (err) {
          if (!isInstallationNotBoundError(err)) throw err;
          addInstallationNotBoundBreadcrumb("stale-sync-failed", r.id, install);
          continue;
        }
        reportSilentFallback(
          new Error("ready+installed workspace's latest KB sync failed"),
          {
            feature: SENTRY_FEATURE,
            op: "stale-sync-failed",
            // reportSilentFallback hashes extra.userId → userIdHash. Static
            // Error message above carries no PII (deepen security note).
            extra: { userId: r.id },
            message:
              "Latest kb_sync_history row is ok:false on an installed workspace — KB stale despite installed app; needs investigation",
          },
        );
        reported++;
      }
    }
    return { reported };
  });

  // Step 2c (item 3, #4717): the WENT-QUIET class — ready + INSTALLED users
  // whose LATEST kb_sync_history row is ok:true but whose repo's DEFAULT branch
  // has commits that were never synced (webhook pushes stopped → zero new rows →
  // the latest row stays ok:true forever and looks healthy). kb_sync_history can
  // never reveal this (went-quiet erases its own record), so the signal is
  // out-of-band: GitHub's default-branch HEAD commit date vs. the last ok:true
  // sync. Fire only when BOTH (a) the repo pushed since the last sync (+slack,
  // cross-clock) AND (b) the last sync is older than N days — clause (a)
  // suppresses the idle-repo false positive.
  //
  // PR-2b Shape B (#5437): like arm 2, readiness AND repo_url now come from the
  // authoritative `workspaces` row (Step A: scan repo_status='ready' → {id,
  // repo_url}), not the STALE `users.repo_url`/`users.repo_status`. Step B fetches
  // `kb_sync_history` from `users` by the same ids. The arm-2/arm-3 partition is
  // POLARITY-based (latest-row ok:false vs ok:true), enforced PER-ROW below — it
  // does NOT depend on the two arms scanning an identical row-set, so each running
  // its own workspaces scan at its own step boundary is harmless (idempotent
  // loud-reporter, daily cadence; "never double-report" rests on the polarity
  // check, not a shared population).
  //
  // DEFAULT BRANCH is the correct probe target (not "any branch"): the reconcile
  // only ever syncs the default branch — webhook-push-reconcilable.ts drops
  // non-default-branch pushes, tags, and deletions — so default-branch HEAD is
  // exactly "the content we should have synced." This is also why a feature-
  // branch push can't false-positive here. NOTE: GitHub's `committer.date` is
  // client-rewritable (rebase/amend/fabricated date); a force-push that backdates
  // HEAD could mask a real change (false negative) or future-dating could over-
  // fire — both rare, accepted at p3 (plan Risks).
  //
  // Legacy-tail blind spot: a user whose latest row is a legacy {date,count} row
  // (no `ok` key) is deliberately skipped — we cannot assert freshness from it.
  // Largely moot (the legacy writer is RLS-blocked; only pre-existing historical
  // data can have a legacy tail), but it IS an accepted coverage gap, not health.
  //
  // Heartbeat isolation is STRUCTURAL: the heartbeat is its own later step.run and
  // consumes only arm-1's `scan.ok` — it never reads arm-3 state. Unexpected
  // errors are mirrored and rethrown so credential/unknown failures propagate;
  // typed installation refusals are handled per row before the GitHub probe.
  await step.run("scan-went-quiet", async (): Promise<{ wentQuiet: number }> => {
    try {
      const { createServiceClient } = await import("@/lib/supabase/service");
      const service = createServiceClient();
      // Step A: authoritative readiness + repo_url from workspaces via the shared
      // PURE helper. The reportSilentFallback (own op-slug), the {wentQuiet:0}
      // early-return, and the repoUrlById projection all stay HERE in the arm.
      // Build the Map DIRECTLY from wsRows (not via a derived ids index) so it
      // can't drift if anyone later filters ids.
      const { rows: wsRows, error: wsError } = await scanReadyWorkspaces(service);
      if (wsError) {
        reportSilentFallback(wsError, {
          feature: SENTRY_FEATURE,
          op: "scan-went-quiet",
          message: "Went-quiet scan failed",
        });
        return { wentQuiet: 0 };
      }
      const repoUrlById = new Map(wsRows.map((w) => [w.id, w.repo_url]));
      const readyIds = [...repoUrlById.keys()];
      // Step-scoped early return (returns the step's {wentQuiet:0} shape, never
      // bubbles to the handler → sentry-heartbeat still fires).
      if (readyIds.length === 0) return { wentQuiet: 0 };
      // Step B: kb_sync_history lives on users only — fetch by the same ids.
      // Cardinality: internal-only/solo-workspace scale keeps `readyIds` small;
      // if ready-workspace cardinality crosses ~few-hundred, chunk this `.in()`
      // (PostgREST URL-length ceiling ~200-400 ids).
      const { data, error } = await service
        .from("users")
        .select("id, kb_sync_history")
        .in("id", readyIds);
      if (error) {
        reportSilentFallback(error, {
          feature: SENTRY_FEATURE,
          op: "scan-went-quiet",
          message: "Went-quiet scan failed",
        });
        return { wentQuiet: 0 };
      }
      const rows =
        (data as
          | {
              id: string;
              kb_sync_history: unknown;
            }[]
          | null) ?? [];
      const now = Date.now();
      const maxGapMs = KB_WENT_QUIET_MAX_GAP_DAYS * 24 * 60 * 60 * 1000;
      let wentQuiet = 0;
      for (const r of rows) {
        // Need a repo to probe; repo_url comes from the workspaces Step-A Map
        // (PR-2b — no longer a users column). The install is resolved per-row
        // below (from the user's solo workspace) just before the GitHub probe.
        const repoUrl = repoUrlById.get(r.id) ?? null;
        if (!repoUrl) continue;
        // Latest row only — `at(-1).ok === true` is the went-quiet gate AND the
        // mutual-exclusion boundary with arm 2 (which fires on `ok === false`).
        // The `'ok' in latest` guard excludes legacy {date,count} rows.
        const history = Array.isArray(r.kb_sync_history) ? r.kb_sync_history : [];
        const latest = history.at(-1);
        if (
          typeof latest !== "object" ||
          latest === null ||
          !("ok" in latest) ||
          (latest as { ok: unknown }).ok !== true
        ) {
          continue;
        }
        // `at` is a required KbSyncRow field; the NaN guard is defensive only.
        const atStr = (latest as { at?: unknown }).at;
        const lastOkSyncAt = typeof atStr === "string" ? Date.parse(atStr) : NaN;
        if (Number.isNaN(lastOkSyncAt)) continue;
        if (now - lastOkSyncAt <= maxGapMs) continue; // fresh — clause (b) fails

        // owner/repo from the workspace's repo_url (Step-A Map, NOT _cron-shared
        // constants, which point at Soleur's own repo). Mirrors workspace-reconcile-
        // on-push's repoSlug. repo_url is canonical `https://github.com/owner/repo`
        // at write time (normalizeRepoUrl), so a falsy owner/repo here is a
        // near-impossible legacy/malformed row — skipping it silently is benign
        // (the helper encodeURIComponent-guards the segments regardless).
        const parsed = parseOwnerRepo(repoUrl);
        if (!parsed) continue;
        const [owner, repo] = parsed;

        // Resolve the install from the user's solo workspace (replaces the
        // dropped `users` install select+predicate, #5470). Null → not
        // connected → skip, exactly as the old predicate filtered it out.
        const install = await resolveInstallationIdForWorkspace(r.id, service);
        if (install === null) continue;
        try {
          await assertCustomerInstallationBound(install);
        } catch (err) {
          if (!isInstallationNotBoundError(err)) throw err;
          addInstallationNotBoundBreadcrumb("went-quiet-probe", r.id, install);
          continue;
        }

        let headCommitAt: number | null;
        try {
          headCommitAt = await getDefaultBranchHeadCommitAt(
            "customer",
            install,
            owner,
            repo,
          );
        } catch (err) {
          if (isInstallationNotBoundError(err)) {
            addInstallationNotBoundBreadcrumb("went-quiet-probe", r.id, install);
            continue;
          }
          // One unreachable repo (revoked install, deleted repo) must not abort
          // the scan for everyone else.
          reportSilentFallback(err, {
            feature: SENTRY_FEATURE,
            op: "went-quiet-probe",
            extra: { userId: r.id },
            message: "Went-quiet GitHub probe failed",
          });
          continue;
        }
        if (headCommitAt === null) continue; // empty repo — nothing to sync

        // Clause (b) already held above; check clause (a) (cross-clock slack).
        if (headCommitAt > lastOkSyncAt + FRESHNESS_SLACK_MS) {
          reportSilentFallback(
            new Error(
              "ready+installed user went quiet — default-branch commits since last sync but no new kb_sync_history row",
            ),
            {
              feature: SENTRY_FEATURE,
              op: "went-quiet",
              // reportSilentFallback hashes extra.userId → userIdHash; no PII in
              // the static message above.
              extra: { userId: r.id },
              message:
                "KB went quiet — the default branch has commits the workspace never synced; needs investigation",
            },
          );
          wentQuiet++;
        }
      }
      logger.info(
        { fn: "cron-workspace-sync-health", wentQuiet },
        "Went-quiet scan complete",
      );
      return { wentQuiet };
    } catch (err) {
      reportSilentFallback(err, {
        feature: SENTRY_FEATURE,
        op: "scan-went-quiet",
        message: "Went-quiet scan threw unexpectedly",
      });
      throw err;
    }
  });

  // Step 3: Sentry heartbeat. ok = the scan itself ran (findings are expected
  // signal, not a probe failure).
  await step.run("sentry-heartbeat", async () => {
    await postSentryHeartbeat({
      ok: scan.ok,
      sentryMonitorSlug: SENTRY_MONITOR_SLUG,
      cronName: "cron-workspace-sync-health",
      logger,
    });
  });

  return scan;
}

export const cronWorkspaceSyncHealth = inngest.createFunction(
  {
    id: "cron-workspace-sync-health",
    concurrency: [
      { scope: "fn", limit: 1 },
      { scope: "account", key: '"cron-platform"', limit: 1 },
    ],
    retries: 1,
    triggers: [
      { cron: "23 6 * * *" },
      { event: "cron/workspace-sync-health.manual-trigger" },
    ],
  },
  cronWorkspaceSyncHealthHandler as unknown as Parameters<typeof inngest.createFunction>[1],
);
