import type { SupabaseClient } from "@supabase/supabase-js";
import { createServiceClient } from "@/lib/supabase/service";
import { abortAllUserSessions } from "@/server/agent-runner";
import { purgeWorkspaceLogoObjects, reapWorkspaceTenantArtifacts } from "@/server/workspace";
import { removeGitDataRepo } from "@/server/git-data-replication";
import {
  abortAllSessionsForWorkspace,
  drainBeforeReap,
  waitForUserSessionsToDeregister,
  waitForWorkspaceSessionsToDeregister,
} from "@/server/agent-session-registry";
import {
  WORKSPACE_TREE_ERASURE_OP,
  WorkspaceReapError,
  type ReapFailure,
} from "@/server/workspace-reap-error";
import { recordGitDataErasurePendingBestEffort } from "@/server/git-data-erasure-ledger";
import { DSAR_ACCOUNT_DELETED_FAILURE_REASON } from "@/server/dsar-failure-reason";
import { removeUserGitDataMarkers } from "@/server/git-data-markers";
import {
  idHashPrefix,
  recordWorkspaceTreeErasureRequestWithRetry,
  revokeInvitationsAndReadMembers,
  WorkspaceTreeLedgerAbsentError,
  WorkspaceTreeLedgerRpcError,
} from "@/server/workspace-tree-erasure-ledger";
import { createChildLogger } from "./logger";
import { eraseFactoryTenant } from "@/server/factory-orchestrator-privacy";
import { hashUserId, reportSilentFallback, warnSilentFallback } from "@/server/observability";

/**
 * Sentry tag literals of the Art. 17 git-data erasure report. `sentry_alert.art17_erasure_incomplete`
 * (infra/sentry/issue-alerts.tf) filters on exactly these two, and
 * sentry-git-data-pin-fault-alert-op-contract.test.ts pins the rule to them (#8572).
 */
export const ART17_ERASURE_FEATURE = "account-delete";
export const ART17_ERASURE_OP = "git-data-bare-repo-erasure";
// The LOCAL working-tree leg of the same erasure; paged by its own sibling alert rule.
export const ART17_WORKSPACE_TREE_ERASURE_OP = WORKSPACE_TREE_ERASURE_OP;

const log = createChildLogger("account-delete");

const PAGE_SIZE = 1_000;
const MAX_PAGES = 100; // Safety bound: 100k objects per folder

/**
 * List all object names in a Storage folder, paginating through all pages.
 * Supabase Storage uses offset-based pagination.
 */
async function listAllStorageObjects(
  storage: SupabaseClient["storage"],
  bucket: string,
  folder: string,
): Promise<string[]> {
  const names: string[] = [];
  let offset = 0;

  for (let page = 0; page < MAX_PAGES; page++) {
    const { data } = await storage
      .from(bucket)
      .list(folder, { limit: PAGE_SIZE, offset });

    if (!data || data.length === 0) break;

    names.push(...data.map((obj) => obj.name));

    if (data.length < PAGE_SIZE) break;
    offset += PAGE_SIZE;
  }

  return names;
}

export interface DeleteAccountResult {
  success: boolean;
  error?: string;
  /**
   * (#8094) True when the account was deleted but the git-data bare-repo erasure was
   * NOT observed to complete — the host refused it, or was unreachable. The cascade
   * deliberately still succeeds (a git-data fault must not strand the auth-user
   * deletion), so this is how the caller learns not to claim the erasure happened.
   *
   * Absent/false means one of two things that are both honest to report as done: the
   * erasure completed, or this environment never had git-data to erase.
   */
  gitDataErasurePending?: boolean;
}

/**
 * Deletes a user account with full cascade per plan rev-2 AC25.
 *
 * Cascade order is load-bearing:
 *   1. abort-dsar-jobs  — UPDATE in-flight DSAR exports to status='failed'.
 *                         MUST come first: an in-flight worker reading
 *                         against a tombstoned user_id would fire
 *                         assertReadScope cross-tenant P0 against itself.
 *   0. membership read + erasure request (#13364, PR #13387) — read workspace_members of the user's own
 *                         workspace and record the cross-host erasure request (RETAINED when other members
 *                         remain) BEFORE anything is deleted; either failing refuses the deletion.
 *   2. abort            — abort any active agent session.
 *   3. workspace        — delete the workspace's host-local tenant artifacts (solo workspaces only). Right
 *                         before, ONE call revokes the workspace's pending invitations and re-reads its members
 *                         (R3-5 a, R4-2; solo path only, R5-1): a member who joined meanwhile turns the request
 *                         RETAINED and skips every reap; a failure refuses the deletion. The kept-workspace
 *                         path makes no call (co-owners' invitations stay; it is already RETAINED and reaps
 *                         nothing).
 *   4. storage-purge    — purge chat-attachments/<userId>/ AND
 *                         dsar-exports/<userId>/ Storage blobs.
 *   5. anonymise-dsar-audit — anonymise_dsar_export_audit_pii RPC.
 *                             MUST come before auth-delete so the
 *                             WORM-trigger GUC is available before
 *                             the auth row vanishes.
 *   5.5 anonymise-tc-acceptances — anonymise_tc_acceptances RPC (migration 044).
 *                             MUST come before auth-delete: tc_acceptances.user_id
 *                             has ON DELETE RESTRICT, so the auth cascade to
 *                             public.users would abort without prior anonymisation.
 *   5.6 anonymise-workspace-attestations — anonymise_workspace_member_attestations
 *                             RPC (migration 058). FK-reverse: attestations
 *                             reference users via inviter_user_id +
 *                             invitee_user_id (RESTRICT).
 *   5.7 anonymise-workspace-members — anonymise_workspace_members RPC
 *                             (migration 058). DELETEs membership rows
 *                             (workspace_id RESTRICT to workspaces).
 *   5.8 anonymise-organization-membership — anonymise_organization_membership
 *                             RPC (migration 058). Orphan-cleanup or reassign-
 *                             owner; breaks the RESTRICT FK to public.users.
 *   5.9 anonymise-workspace-member-actions — anonymise_workspace_member_actions
 *                             RPC (migration 063, #4231). NULL-sets actor_user_id
 *                             + target_user_id on the audit log; lineage
 *                             (workspace_id, action_type, role, created_at,
 *                             attestation_id) preserved. Cascade DELETEs from
 *                             3.91 do NOT create new audit rows because
 *                             anonymise_workspace_members SET LOCAL
 *                             session_replication_role='replica' suppresses
 *                             the AFTER trigger — this step only anonymises
 *                             rows from prior legitimate invite/remove RPC calls.
 *   5.10 anonymise-byok-delegations — anonymise_byok_delegations RPC
 *                             (migration 064, BYOK Delegations PR-A #4232).
 *                             Active rows take WORM Shape 1 (revoke flip with
 *                             reason='art_17_anonymise'), then WORM Shape 2
 *                             nulls identity + workspace + actor cols in a
 *                             single txn. Required: byok_delegations.{grantor,
 *                             grantee,created_by,revoked_by,cap_updated_by}
 *                             all REFERENCES users(id) ON DELETE RESTRICT —
 *                             without this step the auth-delete cascade
 *                             would abort.
 *   5.11 anonymise-byok-delegation-acceptances —
 *                             anonymise_byok_delegation_acceptances RPC
 *                             (migration 074, BYOK Delegations PR-B #4232).
 *                             Nulls user_id + ip_hash + user_agent on the
 *                             consent ledger. Required: acceptances.user_id
 *                             REFERENCES users(id) ON DELETE RESTRICT.
 *   5.12 anonymise-byok-delegation-withdrawals —
 *                             anonymise_byok_delegation_withdrawals RPC
 *                             (migration 084, #4625). Nulls user_id +
 *                             ip_hash + user_agent on the consent-withdrawal
 *                             ledger. Required: withdrawals.user_id
 *                             REFERENCES users(id) ON DELETE RESTRICT.
 *   5.13 anonymise-email-triage-items —
 *                             anonymise_email_triage_items RPC (migration
 *                             102, #5103). Nulls user_id + sender under the
 *                             GUC-gated WORM bypass; statutory rows retained
 *                             anonymised per Art. 17(3)(b). Required:
 *                             email_triage_items.user_id REFERENCES
 *                             users(id) ON DELETE RESTRICT.
 *   5.14 anonymise-routine-runs —
 *                             anonymise_routine_runs RPC (migration 107,
 *                             #5345 / #5372). Nulls actor_id +
 *                             delegating_principal under the GUC-gated WORM
 *                             bypass (app.worm_bypass); the append-only run-log
 *                             row is retained anonymised. Required:
 *                             routine_runs.actor_id / .delegating_principal
 *                             REFERENCE users(id) ON DELETE RESTRICT.
 *   5.15 erase-egress-audit-rollup —
 *                             erase_egress_audit_rollup RPC (migration 162,
 *                             #9545). Deletes the solo workspace's egress
 *                             audit rollup rows by workspace_id (= user id);
 *                             the workspace row survives erasure (migration
 *                             065), so the FK cascade does not cover it. Runs
 *                             after the member-row anonymise step: the RPC only
 *                             erases a workspace that has no member left, so a
 *                             workspace that still has members keeps its history.
 *   5.16 anonymise-approval-request —
 *                             anonymise_approval_request RPC (migration 180,
 *                             #4672). Expires the user's live requests, nulls
 *                             requested_by_user_id / decided_by / revoked_by and
 *                             the action text (canonical_action) where the user
 *                             was the requester. Then, only when the workspace
 *                             whose id equals the user's id (the personal
 *                             workspace; the workspace row survives erasure, so
 *                             the table's workspace cascade never fires for it)
 *                             has NO member left, it DELETES every approval_request
 *                             row of that workspace and its approval_required
 *                             inbox rows. A workspace that still has other members
 *                             keeps its record (user columns nulled, filed under
 *                             the workspace id). Runs after 5.7 (members removed).
 *                             The user FKs are ON DELETE SET NULL, so the nulling
 *                             is not FK-driven; this step exists to erase the
 *                             action text and the solo-workspace rows now, and to
 *                             settle live requests.
 *   5.17 erase-credential-broker-b1-b11-user —
 *                             erase_credential_broker_b1_b11_user RPC (migration
 *                             202, #11637 PR-3c, PA-43). Deletes the user's rows
 *                             in credential_broker_b1_personnel and
 *                             credential_broker_b11_notices (with ON DELETE
 *                             CASCADE as DB backstop) AND deletes any memberless
 *                             solo credential_broker_b1_workspaces row
 *                             (workspace_id = user_id; the workspace row survives
 *                             erasure per mig 065) while keeping multi-member
 *                             workspaces intact. Runs after 5.7/5.16 and before
 *                             step 6. Idempotent; failure aborts before auth-delete.
 *   5.18 factory-orchestrator-erasure (step 3.9995) —
 *                             Solo-only (!membersRemain) signed Worker erase
 *                             via eraseFactoryTenant() (ADR-344, #14038, PA-42).
 *                             Disabled no-op while PA-42 is NOT LIVE; fails
 *                             closed if half-configured or Worker errors.
 *   5.19 factory-orchestrator-db-erasure (step 3.9996) —
 *                             Unconditional factory_erase_tenant_state RPC
 *                             (migrations 204/205, CLO L-G3P-2): scrubs
 *                             requested_by/approved_by and expires pending/
 *                             approved approvals across all workspaces; deletes
 *                             solo tenant rows only when !membersRemain and SQL
 *                             confirms memberless workspace.
 *   6. auth             — auth.admin.deleteUser(); FK cascade handles
 *                         public.users and all children atomically.
 *
 * Recoverability invariant: anonymise-dsar-audit and anonymise-tc-acceptances
 * are both idempotent. If a later step fails, re-running this cascade is safe.
 *
 * GDPR Article 17 — Right to Erasure
 */
type MembershipRead = { ok: true; membersRemain: boolean } | { ok: false; cause: string; pgCode?: string };

/**
 * #13364 / PR #13387: does anyone other than `userId` belong to the deleted user's workspace (workspace_id ===
 * userId, mig 053 N2)? Never throws; a failed or malformed read is `ok: false` with closed, id-free words only.
 */
async function readOtherMembers(service: SupabaseClient, userId: string): Promise<MembershipRead> {
  try {
    const { data: memberRows, error: membersErr } = await service
      .from("workspace_members")
      .select("user_id")
      .eq("workspace_id", userId);
    if (membersErr || !Array.isArray(memberRows)) {
      return {
        ok: false,
        cause: membersErr ? "rpc_error" : "malformed",
        ...(typeof membersErr?.code === "string" ? { pgCode: membersErr.code } : {}),
      };
    }
    return { ok: true, membersRemain: memberRows.some((r) => (r as { user_id?: unknown }).user_id !== userId) };
  } catch {
    return { ok: false, cause: "threw" };
  }
}

/**
 * R3-5 (a), R4-2: revoke the pending invitations of the deleted user's own workspace AND read its members in one
 * database call (migration 197), so a read failure rolls the revoke back. Called on the SOLO path only (R5-1: the
 * revoke covers every pending invitation of the workspace, co-owners' included). Never throws; a failure is `ok: false`
 * with a closed cause word (`revoke_read_*`) and the SQLSTATE only. The user's own row does not count.
 */
async function revokeInvitationsAndReadOtherMembers(service: SupabaseClient, userId: string): Promise<MembershipRead> {
  try {
    const { memberUserIds } = await revokeInvitationsAndReadMembers(service, userId);
    return { ok: true, membersRemain: memberUserIds.some((id) => id !== userId) };
  } catch (err) {
    if (err instanceof WorkspaceTreeLedgerAbsentError) return { ok: false, cause: "revoke_read_absent" };
    if (err instanceof WorkspaceTreeLedgerRpcError) {
      if (err.code === "malformed") return { ok: false, cause: "revoke_read_malformed" };
      return { ok: false, cause: "revoke_read_rpc_error", ...(err.code ? { pgCode: err.code } : {}) };
    }
    return { ok: false, cause: "revoke_read_threw" };
  }
}

/** The membership-read refusal: one Sentry event (hash prefix + closed words), and the refusal result. */
function refuseOnMembershipRead(
  userId: string,
  read: { cause: string; pgCode?: string },
  phase: "pre-delete" | "pre-reap",
): DeleteAccountResult {
  reportSilentFallback(null, {
    feature: ART17_ERASURE_FEATURE,
    op: ART17_WORKSPACE_TREE_ERASURE_OP,
    tags: { kind: "membership-read-failed" },
    // 8-hex hash prefix and closed words only, never the id nor the raw error (it can echo the id).
    extra: {
      workspaceIdHashPrefix: idHashPrefix(userId),
      phase,
      cause: read.cause,
      ...(read.pgCode ? { pgCode: read.pgCode } : {}),
    },
    message:
      phase === "pre-delete"
        ? "workspace membership could not be read before Art. 17 deletion; the deletion was refused before anything was deleted"
        : "the workspace's pending invitations could not be revoked and its membership re-read (one call, rolled back together) before the Art. 17 local reap; the deletion was refused before anything was reaped",
  });
  return { success: false, error: "Account deletion failed at workspace-membership-read. Please try again." };
}

/** The request-write refusal (CTO B-10): one Sentry event, and the refusal result. */
function refuseOnRequestWrite(userId: string, treeRequest: { attempts: number; cause: string }): DeleteAccountResult {
  reportSilentFallback(null, {
    feature: ART17_ERASURE_FEATURE,
    op: ART17_WORKSPACE_TREE_ERASURE_OP,
    tags: { kind: "ledger-write-failed" },
    // 8-hex hash prefix only, never the id (CLO L1; Art. 30 PA-39 (c)); `cause` is a closed word.
    extra: { workspaceIdHashPrefix: idHashPrefix(userId), attempts: treeRequest.attempts, cause: treeRequest.cause },
    message:
      "workspace tree erasure request could not be recorded after every attempt; the deletion was refused before anything was deleted",
  });
  return { success: false, error: "Account deletion failed at workspace-erasure-record. Please try again." };
}

/**
 * An EXPECTED outcome (other members remain, so the tree, git-data store, transcripts and logo are kept; CLO
 * co-member ruling): one plain non-JSON stdout line, never Sentry. Every event under
 * ART17_WORKSPACE_TREE_ERASURE_OP emails the op-only art17_workspace_tree_erasure_incomplete rule, so this is not
 * one. NOT a pino INFO line: vector.toml ships non-JSON stdout lines but drops pino JSON below level 40, so an INFO
 * line would never reach Better Stack (the reconciler's tick line uses the same channel). 8-hex hash prefix and
 * closed words only: no id, no co-member id, no count.
 */
function logRetained(userId: string, phase: "pre-delete" | "pre-reap"): void {
  try {
    process.stdout.write(
      `workspace_tree_erasure_retained kind=retained-members-remain workspace_hash_prefix=${idHashPrefix(userId)} phase=${phase}\n`,
    );
  } catch {
    /* stdout gone: the retained request row is the record */
  }
}

export async function deleteAccount(
  userId: string,
  confirmEmail: string,
): Promise<DeleteAccountResult> {
  const service = createServiceClient();

  // 1. Verify user exists and email matches
  const { data, error: getUserError } = await service.auth.admin.getUserById(userId);

  if (getUserError || !data?.user) {
    log.warn({ userId, err: getUserError }, "User not found during deletion");
    return { success: false, error: "User not found" };
  }

  if (data.user.email !== confirmEmail) {
    return { success: false, error: "Email does not match. Please type your exact email to confirm." };
  }

  // 1.1 W38 / CLO C7 (GDPR Art. 17(3)(e)): Check active OpenCode legal preservation hold
  //     STRICTLY BEFORE step 1.2 membership read and step 1.3 workspace-tree erasure ledgering.
  //     Fails closed on RPC error, thrown exception, or non-boolean data so no destructive step
  //     can execute while legal-hold state is active or unverifiable.
  const preDeleteHashPrefix = idHashPrefix(userId);
  try {
    const { data: holdActive, error: holdErr } = await service.rpc(
      "has_active_opencode_legal_hold_for_user",
      { p_user_id: userId },
    );
    if (holdErr || typeof holdActive !== "boolean") {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "opencode-legal-hold-check",
        extra: {
          workspaceIdHashPrefix: preDeleteHashPrefix,
          code:
            typeof holdErr?.code === "string"
              ? holdErr.code
              : typeof holdActive !== "boolean"
                ? "non_boolean"
                : undefined,
        },
        message: "has_active_opencode_legal_hold_for_user failed or returned non-boolean — aborting deletion fail-closed",
      });
      return {
        success: false,
        error: "Account deletion could not be verified right now. Please try again.",
      };
    }
    if (holdActive === true) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "opencode-legal-hold-pause",
        extra: { workspaceIdHashPrefix: preDeleteHashPrefix },
        message: "Account deletion paused due to active OpenCode legal preservation hold (GDPR Art. 17(3)(e))",
      });
      return {
        success: false,
        error:
          "Self-serve account deletion is temporarily paused due to an active legal preservation hold (GDPR Art. 17(3)(e)). Contact legal@jikigai.com (Jikigai operates Soleur) to request review or erasure of non-held personal data. Under GDPR Art. 12(4), you may also lodge a complaint with a supervisory authority (such as the CNIL) or seek a judicial remedy.",
      };
    }
  } catch (err) {
    reportSilentFallback(null, {
      feature: "account-delete",
      op: "opencode-legal-hold-check",
      extra: {
        workspaceIdHashPrefix: preDeleteHashPrefix,
        errName: err instanceof Error ? err.name : typeof err,
      },
      message: "has_active_opencode_legal_hold_for_user threw — aborting deletion fail-closed",
    });
    return {
      success: false,
      error: "Account deletion could not be verified right now. Please try again.",
    };
  }

  // 1.2 #13364 / PR #13387 (CLO co-member ruling): does anyone else still belong to the deleted user's
  //     workspace (workspace_id === userId, mig 053 N2)? Read BEFORE anything is deleted. A read failure
  //     REFUSES the deletion (the B-10 fail-closed pattern): guessing "solo" would reap the co-members'
  //     working data, guessing "members remain" would keep the subject's. The user's own row does not count.
  //     Solo: re-read once more right before the local reap (step 3.0, R2-1, R5-1).
  const firstRead = await readOtherMembers(service, userId);
  if (!firstRead.ok) return refuseOnMembershipRead(userId, firstRead, "pre-delete");
  let membersRemain = firstRead.membersRemain;
  // R3-11 (CLO L1, Art. 30 PA-39 (c)): the 8-hex HMAC prefix of the workspace id (= userId, mig 053 N2). It is
  // the ONLY id-derived value the warn lines of the workspace-tree erasure path carry, from here through the logo
  // purge: step 1.5's DSAR-job abort, step 2's user- and workspace-session aborts, step 3's two session drains,
  // step 3.6's logo purge. Every other log line of this cascade keeps the ADR-029 pseudonym, the FULL userIdHash:
  // the lines that pass `userId` (step 1's user-not-found, step 3.5's attachment and dsar-exports purges, 3.75 and
  // the later cascade warns, the final success info) have it renamed to userIdHash by pino's formatters.log hook,
  // and step 3.92's organization-membership info/warn pass userIdHash directly. Never the raw id. The Sentry
  // events of the workspace-tree-erasure op carry this prefix.
  const workspaceIdHashPrefix = idHashPrefix(userId);

  // 1.3 #13364 (CTO B-10): record ONE cross-host erasure request BEFORE anything is deleted. It is the
  //     only way this deletion reaches the other web hosts (each host's reconciler reaps the requests that
  //     lack its own done row). The roster is never read here (CTO A-P1). Up to 3 attempts; if all fail the
  //     deletion FAILS CLOSED with the same refusal pattern as the other fail-closed steps. Nothing has been
  //     deleted yet, and a retry is safe: the row is an upsert that keeps the first requested_at. This host's
  //     own done row is written by its next reconciler tick, so a local reap failure below is re-driven too.
  //     Members remain -> the request is RETAINED (retained_reason='workspace_has_members'): terminal, never
  //     listed, finalized, counted or escalated, so no host reaps the co-members' workspace.
  const treeRequest = await recordWorkspaceTreeErasureRequestWithRetry(
    service,
    userId,
    membersRemain ? { retainedReason: "workspace_has_members" } : {},
  );
  if (!treeRequest.recorded) return refuseOnRequestWrite(userId, treeRequest);
  if (membersRemain) logRetained(userId, "pre-delete");

  // 1.5 Abort in-flight legacy DSAR export jobs FIRST per plan rev-2 AC25.
  // An in-flight worker reading against a soon-to-be-tombstoned user_id
  // would fire assertReadScope cross-tenant P0 against itself; flip
  // status before the auth row vanishes so the next poller tick sees
  // a terminal-state job and skips.
  try {
    const { error: abortDsarErr } = await service
      .from("dsar_export_jobs")
      .update({
        status: "failed",
        failure_reason: DSAR_ACCOUNT_DELETED_FAILURE_REASON,
        completed_at: new Date().toISOString(),
      })
      .eq("user_id", userId)
      .eq("notice_snapshot_required", false)
      .in("status", ["pending", "running"]);
    if (abortDsarErr) {
      log.warn(
        { workspaceIdHashPrefix, err: abortDsarErr },
        "Failed to abort in-flight DSAR jobs (non-fatal)",
      );
    }
  } catch (err) {
    log.warn(
      { workspaceIdHashPrefix, err },
      "abort-dsar-jobs threw during deletion (non-fatal)",
    );
  }

  // 2. Abort active session (best-effort — session may not exist). The user's own sessions always; every
  //    session bound to the workspace only when it is about to be reaped (solo, CTO D1). Members remain ->
  //    the co-members' sessions keep running on their retained workspace.
  try {
    abortAllUserSessions(userId);
  } catch (err) {
    log.warn({ workspaceIdHashPrefix, err }, "Failed to abort session during deletion (non-fatal)");
  }
  if (!membersRemain) {
    try {
      abortAllSessionsForWorkspace(userId, "workspace_erased");
    } catch (err) {
      log.warn({ workspaceIdHashPrefix, err }, "Failed to abort workspace sessions during deletion (non-fatal)");
    }
  }

  // 3. Delete the workspace's host-local tenant artifacts: SOLO workspaces only.
  //
  // `userId` === `workspaces.id` per migration 053 §1.1.7 N2 invariant. The membership reads of step 1.2 and (solo
  // only) step 3.0 (below, right before the reap) decide whether the user is the ONLY member left: when other members
  // remain, nothing below is reaped (the tree, the git-data store and the transcripts are the co-members' working
  // data too; CLO co-member ruling, PR #13387) and the request is recorded RETAINED.
  //
  // #5275 erasure cascade: in-flight checkpoint refs (`refs/checkpoints/*`) live
  // ON this clone, so removing the directory reaps them with no extra step. The
  // unreferenced git objects they pointed at are reclaimed by the clone's normal
  // gc — moot here since the whole directory is removed.
  //
  // Abort only SIGNALS: wait (bounded) for the sessions to deregister before the rm. The user's own
  // sessions first, then (solo) every session bound to the workspace (CTO D1, the reconciler's drain).
  await drainBeforeReap(() => waitForUserSessionsToDeregister(userId), log, { workspaceIdHashPrefix });
  if (!membersRemain) {
    await drainBeforeReap(() => waitForWorkspaceSessionsToDeregister(userId), log, { workspaceIdHashPrefix });
  }

  // 3.0 R2-1, R3-5 (a), R4-2, R5-1: SOLO path only (no other member at step 1.2). Immediately before the local reap
  //     and store removal, ONE call (migration 197) revokes every pending invitation of the workspace and re-reads
  //     its members; a read failure rolls the revoke back. The revoke covers every pending invitation of a
  //     workspace being erased, whoever sent it: that is the reason it is correct, not who the senders are.
  //     "No other member" is measured at step 1.2, so a co-owner who joined during the drain loses the
  //     invitations they sent in that window, and a former co-owner's still-pending invitations are revoked too
  //     (no migration revokes a removed member's invitations). The workspace is being erased, so none of them
  //     may stay open. (When the re-read below then finds that joiner, the request turns RETAINED and the
  //     revoked invitations stay revoked; the joiner can send them again.)
  //     accept_workspace_invitation (mig 090) locks the invitation row FOR UPDATE and refuses a revoked one, so the
  //     revoke closes the invitation-accept path: an accept that committed first shows in the re-read, any later
  //     accept of a revoked invitation is refused. A member added directly by an owner (migrations 058/063), or
  //     through an invitation created after this call, is caught by finalize, which marks the request RETAINED.
  //     A member present now joined after step 1.2; their working data must not be reaped. The request is
  //     re-recorded RETAINED (the upsert keeps the first requested_at) and every reap below is skipped; peers are
  //     protected regardless (owner_gone requires no workspace_members row, migration 197). A failure refuses the
  //     deletion; nothing has been reaped or erased yet. (The workspace's sessions were already aborted in step 2:
  //     a joiner's session in that window restarts.)
  //     The kept-workspace path makes NO call. A workspace can have several owners (ADR-073, mig 117; mig 075 lets
  //     any owner invite, role `owner` included), and 197 revokes every pending invitation of the workspace, so the
  //     call would cancel co-owners' invitations. That path is already RETAINED at step 1.3 and nothing on it is
  //     reaped. The invitations the deleting user sent to the kept workspace stay pending; anonymisation nulls
  //     their invitee email, which turns 090's intended-invitee check NULL instead of false (the pre-existing 090
  //     NULL-email bypass). The RPC is granted to service_role only, and its one caller, the accept-invite route,
  //     refuses an invitation whose invitee email is NULL unless the caller is its invitee_user_id (anonymisation
  //     nulls both), and never calls it on a failed or empty invitation read.
  //     #13453 closes the bypass in the database itself.
  if (!membersRemain) {
    const reRead = await revokeInvitationsAndReadOtherMembers(service, userId);
    if (!reRead.ok) return refuseOnMembershipRead(userId, reRead, "pre-reap");
    if (reRead.membersRemain) {
      const retained = await recordWorkspaceTreeErasureRequestWithRetry(service, userId, { retainedReason: "workspace_has_members" });
      if (!retained.recorded) return refuseOnRequestWrite(userId, retained);
      membersRemain = true;
      logRetained(userId, "pre-reap");
    }
  }

  // 3.002 #13891 (CLO L1): the user's host-only git-data markers (`<WORKTREE_ROOT>/.soleur-markers/<ws>/<kind>-<hash>`)
  //     carry a keyed hash of the user id, pseudonymous personal data. Removed in EVERY workspace on this host, the
  //     retained (members remain) workspace included: the co-members keep their own markers, never this user's. A
  //     failure never stops the erasure (the markers only drive an in-chat card; the pre-push check does not read
  //     them): removeUserGitDataMarkers never throws and reports it with the 8-hex prefix only, never the path.
  removeUserGitDataMarkers(userId);

  // Members remain -> the git-data store is the co-members' too: kept, so nothing is pending for this user.
  let gitDataErasurePending = false;
  if (!membersRemain) {
    // reapWorkspaceTenantArtifacts reaps EVERY tenant root (WORKSPACES_ROOT/<id> and WORKTREE_ROOT/<id>,
    // #8211) on THIS host, plus the session transcripts and DSAR export temp dirs of the id (#13364 T1),
    // attempts them all, and throws a WorkspaceReapError. A move-aside
    // (tree renamed, not erased) counts as a failure. A failure is an Art. 17 compliance event
    // but must NEVER block the cascade (removeGitDataRepo and the user delete still run), so
    // it is mirrored to Sentry instead of thrown; the `art17_workspace_tree_erasure_incomplete`
    // rule pages on it. MESSAGE path (err === null): only path-free summaries travel (root
    // LABEL, failure kind, errno code). WorkspaceReapError's own messages carry no id; the
    // raw rm/unlink/lstat errors do embed `<root>/<uuid>`, so they are never forwarded.
    // The id travels only as its 8-hex HMAC prefix (Art. 30 PA-39 (c)), like every other event of the op.
    try {
      await reapWorkspaceTenantArtifacts(userId);
    } catch (err) {
      const failures: readonly ReapFailure[] = err instanceof WorkspaceReapError ? err.failures : [];
      reportSilentFallback(null, {
        feature: ART17_ERASURE_FEATURE,
        op: ART17_WORKSPACE_TREE_ERASURE_OP,
        extra: {
          workspaceIdHashPrefix: idHashPrefix(userId),
          errorName: err instanceof Error ? err.name : typeof err,
          failedRoots: failures.map((f) => (f.label ? `${f.root}:${f.label}` : f.root)),
          failureKinds: failures.map((f) => f.kind),
          errorCodes: [...new Set(failures.flatMap((f) => (f.code ? [f.code] : [])))],
        },
        message:
          "workspace tree erasure failed: reapWorkspaceTenantArtifacts did not reap every tenant artifact " +
          "during Art. 17 deletion; the cascade continued",
      });
    }

    // 3.01 Art. 17 erasure of the SHARED git-data bare repo (#5274 Sub-PR 3.D, DL-1/AC9).
    // reapWorkspaceTenantArtifacts above reaps only host-local artifacts; when the multi-host
    // git-data split is live the workspace's refs also live in a bare repo on the git-data
    // host, which must be erased too. Keyed on userId (=== workspaces.id, mig 053 N2 —
    // the sole-owned workspace's git-data repo id). Gated on arming, not on the live flag:
    // no REMOVE key and nothing armed gives `skipped` (no-op, no ledger row). An armed env
    // attempts the erase regardless of GIT_DATA_STORE_ENABLED, and any non-erased outcome or
    // throw is ledgered for the re-drive (#8211).
    // Best-effort, mirroring the attachments/logo purges: reports, never throws — a
    // reachability blip must not abort the auth-user deletion that follows.
    // (#8094) The OUTCOME is consumed, not discarded. `removeGitDataRepo` used to return
    // void, so a refusal by the host and a completed erasure were the same value here and
    // both fell through to `{ success: true }` — the user was told the account was
    // permanently deleted while their bare repository may still have been on the host.
    // Still non-fatal, still reported to Sentry; the change is that we no longer claim an
    // erasure we did not observe.
    try {
      const outcome = await removeGitDataRepo(userId);
      if (outcome.status !== "erased" && outcome.status !== "skipped") {
        gitDataErasurePending = true;
        // The five non-terminal states mean genuinely different things and need different
        // operator responses, so the discriminator rides a TAG, not only `extra`:
        //   refused      — the host looked and declined; the repo is probably still there.
        //   unauthorized — the REMOVE key was rejected. PERMANENT and fleet-wide until a
        //                  host replace re-bakes authorized_keys; every repo is un-erased.
        //   unconfigured — a config fault; nothing was dialed. `detail` leads with the cause:
        //                  remove_key_absent — the remove key is missing while git-data is
        //                    otherwise armed. Remedy: restore GIT_REMOVE_SSH_PRIVATE_KEY in
        //                    Doppler prd and redeploy.
        //                  pin_invalid | pin_absent — GIT_DATA_SSH_HOST_KEY is malformed or
        //                    unset, whatever the store flag says (#7226, #5914). Remedy:
        //                    republish the pin (the replace job does), or re-run
        //                    git-data-cutover.yml mode=redeploy if the secret is present but not loaded,
        //                    then sweep the refused erasures (runbook pin-fault row).
        //                  ssh_client_absent — the image has no `ssh` (#5914): ship
        //                    openssh-client in the runner stage, then sweep.
        //   unreachable  — no answer at all; the repo's state is unknown, which is not the
        //                  same as un-erased.
        //   host_key_mismatch — ssh reached a host whose key does not match the pin (#7226).
        //                  The repo is un-erased. Remedy: the web app holds a stale or wrong
        //                  pin — redeploy; or the host was re-keyed outside the replace job.
        // Sentry does not index `extra`, so an alert rule cannot key on a value that lives
        // only there — which is why `outcome` moved out of it.
        //
        // MESSAGE path (err === null, #5914): an Error-path report is pre-captured by the
        // pino mirror with only `feature=pino-mirror` and the tagged capture is dropped
        // (#8629), so art17_erasure_incomplete — which filters on `feature`/`op` — would
        // never see it. The status (and, for `unconfigured`, the fixed reason word) leads the
        // message so each fault groups into its own Sentry issue, and a `remove_key_absent`
        // issue can never hide a later `pin_absent`. Since #8572 the rule also re-pages per
        // event (`event_frequency_count {1h, 0}`, throttled by its 5-minute per-issue action
        // interval), so an open issue no longer swallows the next fault; before, it paged
        // only on first-seen / reappeared / regression. An archived or ignored issue fires
        // no trigger at all, so these issues are resolved after the sweep, never archived.
        const reason =
          outcome.status === "unconfigured" ? /^([a-z_]+): /.exec(outcome.detail)?.[1] : undefined;
        reportSilentFallback(null, {
          feature: ART17_ERASURE_FEATURE,
          op: ART17_ERASURE_OP,
          tags: { erasure_outcome: outcome.status, ...(reason ? { erasure_reason: reason } : {}) },
          extra: {
            userId,
            // DELIBERATE, and not a duplicate of `userId` above: `reportSilentFallback`
            // pseudonymizes `extra.userId` by policy (ADR-029), which is correct for a
            // subject identifier and fatal for this one — `workspaceId === auth.users.id`
            // is the bare-repo NAME on the host, and the users/workspaces rows are deleted
            // seconds later in this same cascade. Hashed, the record names an outstanding
            // erasure nobody can locate; the sweep runbook's `.extra.userId` query already
            // returns "no-user-id" for exactly this reason.
            // Lawful basis for retaining it: completing the Art. 17 erasure the subject
            // requested. It is the minimum needed to identify the object still to delete,
            // and it is scrubbed out of `detail` (see scrubErasureDetail) so this is the
            // single, documented carrier rather than an incidental one.
            gitDataRepoId: userId,
            ...(outcome.status === "refused" ? { exitCode: outcome.exitCode } : {}),
            detail: outcome.detail,
          },
          message:
            `git-data erasure ${outcome.status}${reason ? ` (${reason})` : ""}: bare-repo erasure ` +
            "did not complete during Art. 17 deletion — the repo may persist on the git-data host",
        });
        // #8211: make the owed erasure durable so the re-drive cron can finish it. Best-effort and
        // AFTER the report above, so a ledger fault can neither alter that event nor the response.
        await recordGitDataErasurePendingBestEffort(service, userId, outcome.status);
      }
    } catch (err) {
      // An unexpected throw (assertSafeWorkspaceId, a programming fault) must reach the
      // SAME honest answer as a refusal. Before #8094 this arm existed and set nothing, so
      // it was the one route that could still report an unobserved success.
      gitDataErasurePending = true;
      // MESSAGE path, like the outcome report above (#8629): the Error path never reaches
      // art17_erasure_incomplete. The thrown MESSAGE is deliberately not carried —
      // assertSafeWorkspaceId's embeds the raw id — only the error's name. The known throws
      // here are pre-dial (`refusing unsafe workspace_id`, `GIT_DATA_SSH_HOST is unset in
      // production`), so the host was not reached.
      reportSilentFallback(null, {
        feature: ART17_ERASURE_FEATURE,
        op: ART17_ERASURE_OP,
        tags: { erasure_outcome: "threw" },
        extra: { userId, gitDataRepoId: userId, errorName: err instanceof Error ? err.name : typeof err },
        message:
          "git-data erasure threw: removeGitDataRepo threw during Art. 17 deletion — bare repo may " +
          "persist on the git-data host",
      });
      await recordGitDataErasurePendingBestEffort(service, userId, "threw"); // #8211, never throws, 5 s bound
    }
  }

  // 3.6 Purge the workspace logo Storage object (#4916). Sole-owned teardown
  // only — `userId === workspaces.id` per the N2 invariant (mig 053), so the
  // deterministic key is `<userId>/logo.webp`. Members remain -> SKIPPED: the
  // logo is content of the surviving workspace, the same rationale as the CLO
  // co-member ruling that keeps its tree, store and transcripts (PR #13387).
  // Best-effort; reports, never throws.
  if (!membersRemain) {
    try {
      await purgeWorkspaceLogoObjects(userId, service);
    } catch (err) {
      log.warn({ workspaceIdHashPrefix, err }, "Failed to purge workspace logo during deletion (non-fatal)");
    }
  }

  // 3.5 Purge Storage blobs for all user attachments AND DSAR export
  // bundles (DB rows are FK-cascaded, but Storage objects are not).
  // Plan rev-2 AC25 extends the storage-purge step to cover
  // dsar-exports/<userId>/ so a half-completed export bundle does not
  // outlive the user account.
  //
  // NOTE (mig 068 #4318): a more surgical owned-conv-only purge using
  // message_attachments ⨝ conversations.user_id was considered (would
  // preserve the user's uploads in shared-workspace conversations under
  // an Art. 17 controller's-legitimate-interest carve-out, with uploader
  // identity already nulled by step 3.901). Deferred to a follow-up
  // because the wide-purge regression tests at test/account-delete.test.ts
  // would need a substantial rewrite. Today: bytes AND identity both
  // wiped on full account-delete; co-members see broken thumbnails for
  // departed-user files in shared convs. Acceptable Art. 17 compliance;
  // the carve-out is a UX optimization to revisit when the flag flips.
  try {
    const folders = await listAllStorageObjects(service.storage, "chat-attachments", userId);

    if (folders.length > 0) {
      const allPaths: string[] = [];
      for (const folderName of folders) {
        const files = await listAllStorageObjects(
          service.storage,
          "chat-attachments",
          `${userId}/${folderName}`,
        );
        allPaths.push(...files.map((f) => `${userId}/${folderName}/${f}`));
      }
      if (allPaths.length > 0) {
        await service.storage.from("chat-attachments").remove(allPaths);
      }
    }
  } catch (err) {
    log.warn({ userId, err }, "Failed to purge attachment blobs during deletion (non-fatal)");
  }

  try {
    const dsarFiles = await listAllStorageObjects(
      service.storage,
      "dsar-exports",
      userId,
    );
    if (dsarFiles.length > 0) {
      const paths = dsarFiles.map((f) => `${userId}/${f}`);
      await service.storage.from("dsar-exports").remove(paths);
    }
  } catch (err) {
    log.warn(
      { userId, err },
      "Failed to purge dsar-exports blobs during deletion (non-fatal)",
    );
  }

  // 3.75 Anonymise dsar_export_audit_pii rows for this user BEFORE
  // auth-delete per plan rev-2 AC25. The RPC is SECURITY DEFINER + the
  // ONLY SET-site for app.dsar_audit_anonymise_in_progress (WORM
  // bypass gate per AC29); the auth row must still exist when the
  // function fires so the FK relationship is in place. Idempotent —
  // re-running on already-anonymised rows is a no-op.
  try {
    const { error: anonErr } = await service.rpc(
      "anonymise_dsar_export_audit_pii",
      { p_user_id: userId },
    );
    if (anonErr) {
      log.warn(
        { userId, err: anonErr },
        "anonymise_dsar_export_audit_pii failed (non-fatal but flagged)",
      );
    }
  } catch (err) {
    log.warn(
      { userId, err },
      "anonymise-dsar-audit threw during deletion (non-fatal)",
    );
  }

  // 3.82 Anonymise action_sends rows for this user BEFORE anonymise_scope_grants
  //      (migration 052, PR-H #4077). FK action_sends.user_id → users.id is ON
  //      DELETE RESTRICT, AND action_sends.grant_id → scope_grants.id is a bare
  //      REFERENCES (NO ACTION) — so anonymise_action_sends MUST land BEFORE
  //      anonymise_scope_grants (which we keep below) and BEFORE auth.admin.deleteUser.
  //      The RPC bypasses the action_sends WORM trigger via SET LOCAL app.worm_bypass.
  //      Failure here is FATAL on the same reasoning as 3.85: skipping it
  //      guarantees auth-delete fails, leaving a half-deleted user (GDPR Art. 17
  //      violation). Idempotent.
  try {
    const { error: anonAsErr } = await service.rpc(
      "anonymise_action_sends",
      { p_user_id: userId },
    );
    if (anonAsErr) {
      reportSilentFallback(anonAsErr, {
        feature: "account-delete",
        op: "anonymise-action-sends",
        extra: { userId },
        message: "anonymise_action_sends failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-action-sends. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-action-sends",
      extra: { userId },
      message: "anonymise_action_sends threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-action-sends. Please try again." };
  }

  // 3.83 Anonymise template_authorizations rows for this user BETWEEN
  //      anonymise_action_sends and anonymise_scope_grants (migration 053,
  //      PR-I #4078). SEMANTIC ordering, NOT FK-driven: anonymise_* is
  //      UPDATE, so scope_grants FK ON DELETE RESTRICT does not fire. The
  //      required invariant is that `dsr_erasure` reason MUST be set on
  //      child rows BEFORE the parent scope_grant's user_id is nulled —
  //      otherwise Art. 5(2) audit-trail attribution breaks. SECURITY
  //      DEFINER RPC, idempotent (UPDATE … WHERE founder_id = p_user_id
  //      is a no-op on already-anonymised rows; COALESCE preserves any
  //      prior revocation_reason). Failure here is FATAL on the same
  //      reasoning as 3.85.
  try {
    const { error: anonTaErr } = await service.rpc(
      "anonymise_template_authorizations",
      { p_user_id: userId },
    );
    if (anonTaErr) {
      reportSilentFallback(anonTaErr, {
        feature: "account-delete",
        op: "anonymise-template-authorizations",
        extra: { userId },
        message: "anonymise_template_authorizations failed — aborting deletion to avoid Art. 5(2) attribution break",
      });
      return {
        success: false,
        error: "Account deletion failed at anonymise-template-authorizations. Please try again.",
      };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-template-authorizations",
      extra: { userId },
      message: "anonymise_template_authorizations threw — aborting deletion to avoid Art. 5(2) attribution break",
    });
    return {
      success: false,
      error: "Account deletion failed at anonymise-template-authorizations. Please try again.",
    };
  }

  // 3.84 Anonymise scope_grants rows for this user BEFORE the tc_acceptances
  //      cascade (migration 048, PR-G #3947). FK is ON DELETE RESTRICT — the
  //      auth.admin.deleteUser call would abort without this. Runs BEFORE
  //      anonymise_tc_acceptances so the cascade sequence matches FK order;
  //      both target public.users(id). Failure here is FATAL on the same
  //      reasoning as 3.85. SECURITY DEFINER RPC, idempotent (UPDATE …
  //      WHERE founder_id = p_user_id is a no-op on already-anonymised rows).
  try {
    const { error: anonSgErr } = await service.rpc(
      "anonymise_scope_grants",
      { p_user_id: userId },
    );
    if (anonSgErr) {
      reportSilentFallback(anonSgErr, {
        feature: "account-delete",
        op: "anonymise-scope-grants",
        extra: { userId },
        message: "anonymise_scope_grants failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-scope-grants. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-scope-grants",
      extra: { userId },
      message: "anonymise_scope_grants threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-scope-grants. Please try again." };
  }

  // 3.85 Anonymise tc_acceptances rows for this user BEFORE auth-delete
  //      (migration 044). FK is ON DELETE RESTRICT — the cascade from
  //      auth.users → public.users would abort without this. Failure here
  //      is FATAL: skipping it guarantees the auth-delete fails too, leaving
  //      a half-deleted user (GDPR Art. 17 violation). SECURITY DEFINER RPC,
  //      idempotent (UPDATE … WHERE user_id IS NOT NULL).
  try {
    const { error: anonTcErr } = await service.rpc(
      "anonymise_tc_acceptances",
      { p_user_id: userId },
    );
    if (anonTcErr) {
      reportSilentFallback(anonTcErr, {
        feature: "account-delete",
        op: "anonymise-tc-acceptances",
        extra: { userId },
        message: "anonymise_tc_acceptances failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-tc-acceptances. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-tc-acceptances",
      extra: { userId },
      message: "anonymise_tc_acceptances threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-tc-acceptances. Please try again." };
  }

  // 3.86 Anonymise audit_github_token_use rows for this user BEFORE
  //      auth-delete (migration 052, PR-H #3244). The FK is ON DELETE
  //      SET NULL so the auth-delete cascade scrubs founder_id natively
  //      — this explicit call is defense-in-depth + symmetry with the
  //      043/044/048 anonymise RPCs above. Failure here is NON-FATAL
  //      (the SET-NULL cascade will run anyway during auth-delete).
  //      SECURITY DEFINER RPC, idempotent.
  try {
    const { error: anonGhErr } = await service.rpc(
      "anonymise_audit_github_token_use",
      { p_founder_id: userId },
    );
    if (anonGhErr) {
      warnSilentFallback(anonGhErr, {
        feature: "account-delete",
        op: "anonymise-audit-github-token-use",
        extra: { userId },
        message: "anonymise_audit_github_token_use failed — relying on ON DELETE SET NULL cascade (non-fatal)",
      });
    }
  } catch (err) {
    warnSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-audit-github-token-use",
      extra: { userId },
      message: "anonymise_audit_github_token_use threw — relying on ON DELETE SET NULL cascade (non-fatal)",
    });
  }

  // 3.90 Anonymise workspace_member_attestations BEFORE workspace_members
  //      (migration 058, feat-team-workspace-multi-user). FK-reverse
  //      order per Phase 7.4 AC-GDPR-17-CALLER:
  //        attestations → workspace_members → organizations → auth.users
  //      attestations.invitee_user_id + .inviter_user_id are both ON
  //      DELETE RESTRICT, so they MUST be NULLed before the auth-delete
  //      cascade reaches them. SECURITY DEFINER + idempotent.
  //      FATAL: skipping guarantees auth-delete fails on the RESTRICT FK,
  //      leaving a half-deleted user (GDPR Art. 17 violation).
  try {
    const { error: anonAttErr } = await service.rpc(
      "anonymise_workspace_member_attestations",
      { p_user_id: userId },
    );
    if (anonAttErr) {
      reportSilentFallback(anonAttErr, {
        feature: "account-delete",
        op: "anonymise-workspace-member-attestations",
        extra: { userId },
        message: "anonymise_workspace_member_attestations failed — aborting deletion",
      });
      return { success: false, error: "Account deletion failed at anonymise-workspace-member-attestations. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-member-attestations",
      extra: { userId },
      message: "anonymise_workspace_member_attestations threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-workspace-member-attestations. Please try again." };
  }

  // 3.802 anonymise-workspace-invitations — anonymise_workspace_invitations
  //       RPC NULLs PII columns (inviter_user_id, invitee_email,
  //       invitee_user_id) for invitations where the departing user was
  //       either the inviter or the invitee. Migration 075.
  //       Graceful degradation: if the RPC doesn't exist yet (migration
  //       not applied), skip silently — the table has no rows to anonymise.
  try {
    const { error: anonInvErr } = await service.rpc(
      "anonymise_workspace_invitations",
      { p_user_id: userId },
    );
    if (anonInvErr) {
      const msg = anonInvErr.message ?? "";
      if (msg.includes("function") && msg.includes("does not exist")) {
        // Migration 075 not yet applied — table has no rows; skip.
      } else {
        reportSilentFallback(anonInvErr, {
          feature: "account-delete",
          op: "anonymise-workspace-invitations",
          message: "anonymise_workspace_invitations failed — aborting deletion",
        });
        return { success: false, error: "Account deletion failed at anonymise-workspace-invitations. Please try again." };
      }
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-invitations",
      message: "anonymise_workspace_invitations threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-workspace-invitations. Please try again." };
  }

  // 3.901 Cascade-pseudonymise messages.user_id on shared-workspace
  //       conversations the departing user authored attachments in
  //       (migration 068, #4318). Sets messages.user_id = NULL on
  //       authored-with-attachments rows in conversations the
  //       departing user does NOT own — preserves the message body
  //       for surviving co-members while severing PII linkage. Runs
  //       BEFORE 3.905 (workspace_member_removals anonymise) so the
  //       cascade RPC iterates workspaces while membership rows are
  //       still resolvable. Runs BEFORE 3.91 (workspace_members
  //       DELETE) so is_workspace_member predicates inside the RPC
  //       still return true. Phase 0 emergent finding E-1: pseudonym
  //       is NULL (not 'member_<hex>') because messages.user_id has
  //       an FK to auth.users(id) ON DELETE CASCADE.
  //
  //       Runtime ordering guard (architecture P1-3): if no
  //       workspace_members row exists for this user at invocation
  //       time, a sibling step already ran out-of-order and the
  //       cascade would silently skip. Sentry-warn but do not abort.
  try {
    const { count: memberCount, error: memberCountErr } = await service
      .from("workspace_members")
      .select("workspace_id", { count: "exact", head: true })
      .eq("user_id", userId);
    if (memberCountErr) {
      reportSilentFallback(memberCountErr, {
        feature: "account-delete",
        op: "anonymise-authored-messages-shared-workspaces",
        extra: { userId },
        message: "ordering-guard probe failed — proceeding to RPC",
      });
    } else if ((memberCount ?? 0) === 0) {
      // Cascade-order regression detector: a sibling step already
      // emptied workspace_members. The RPC will return 0 affected
      // rows; Sentry-warn at structured P1.
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "anonymise-authored-messages-shared-workspaces",
        extra: { userId },
        message:
          "ordering-guard tripped: workspace_members empty before cascade — sibling step ran out of order",
      });
    }
    const { data: anonCount, error: anonErr } = await service.rpc(
      "anonymise_departed_user_across_workspaces",
      { p_departing_user: userId },
    );
    if (anonErr) {
      reportSilentFallback(anonErr, {
        feature: "account-delete",
        op: "anonymise-authored-messages-shared-workspaces",
        extra: { userId },
        message:
          "anonymise_departed_user_across_workspaces failed — aborting deletion",
      });
      return { success: false, error: "Account deletion failed at anonymise-authored-messages-shared-workspaces. Please try again." };
    }
    log.info(
      { userId, anonymisedMessageCount: anonCount ?? 0 },
      "anonymise_departed_user_across_workspaces completed",
    );
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-authored-messages-shared-workspaces",
      extra: { userId },
      message:
        "anonymise_departed_user_across_workspaces threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-authored-messages-shared-workspaces. Please try again." };
  }

  // 3.9015 Purge Storage objects for co-member uploads in conversations
  //        owned by the departing user (#4444). The wide purge at step 3.5
  //        covers {departingUserId}/... but NOT {coMemberUserId}/{convId}/...
  //        paths. Non-fatal: identity linkage is already severed at 3.901;
  //        orphaned bytes are a resource leak, not a compliance violation.
  try {
    // visibility-sweep-audit: owner-scoped — deletion cascade is per-user
    const { data: ownedConvs } = await service
      .from("conversations")
      .select("id")
      .eq("user_id", userId);
    const ownedConvIds = (ownedConvs ?? []).map((r) => r.id).filter(Boolean);
    if (ownedConvIds.length > 0) {
      let coMemberMsgIds: string[] = [];
      for (let i = 0; i < ownedConvIds.length; i += 500) {
        const convBatch = ownedConvIds.slice(i, i + 500);
        const { data: coMemberMsgs } = await service
          .from("messages")
          .select("id")
          .in("conversation_id", convBatch)
          .neq("user_id", userId)
          .not("user_id", "is", null);
        coMemberMsgIds = coMemberMsgIds.concat(
          (coMemberMsgs ?? []).map((r) => r.id).filter(Boolean),
        );
      }
      if (coMemberMsgIds.length > 0) {
        let storagePaths: string[] = [];
        for (let i = 0; i < coMemberMsgIds.length; i += 500) {
          const msgBatch = coMemberMsgIds.slice(i, i + 500);
          const { data: attachRows } = await service
            .from("message_attachments")
            .select("storage_path")
            .in("message_id", msgBatch);
          storagePaths = storagePaths.concat(
            (attachRows ?? []).map((r) => r.storage_path).filter(Boolean),
          );
        }
        for (let i = 0; i < storagePaths.length; i += 1000) {
          const batch = storagePaths.slice(i, i + 1000);
          await service.storage.from("chat-attachments").remove(batch);
        }
      }
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "purge-shared-conv-attachments",
      extra: { userId },
      message:
        "step 3.9015 co-member Storage purge failed (non-fatal — identity already severed at 3.901)",
    });
  }

  // 3.905 Anonymise workspace_member_removals (migration 063, #4230).
  //      NULLs removed_user_id + removed_by_user_id for every removal
  //      row where the deleted user appears on either side. Mirrors
  //      3.90's pattern: lineage (id, workspace_id, removed_at) is
  //      preserved (WORM); PII columns transition NOT NULL → NULL via
  //      the SECURITY DEFINER RPC. Both FK columns are ON DELETE
  //      RESTRICT — skipping this step would leave the auth-delete
  //      cascade unable to clear users(id), same failure mode as 3.90.
  //      Runs AFTER attestations to preserve the 058-cascade convention
  //      (each ledger anonymise step covers its own table's user-FK).
  try {
    const { error: anonRemErr } = await service.rpc(
      "anonymise_workspace_member_removals",
      { p_user_id: userId },
    );
    if (anonRemErr) {
      reportSilentFallback(anonRemErr, {
        feature: "account-delete",
        op: "anonymise-workspace-member-removals",
        extra: { userId },
        message: "anonymise_workspace_member_removals failed — aborting deletion",
      });
      return { success: false, error: "Account deletion failed at anonymise-workspace-member-removals. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-member-removals",
      extra: { userId },
      message: "anonymise_workspace_member_removals threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-workspace-member-removals. Please try again." };
  }

  // 3.91 Anonymise workspace_members rows (migration 058). DELETEs every
  //      membership row keyed on user_id, including the user's solo
  //      backfill owner row. FK workspace_members.workspace_id +
  //      .attestation_id are RESTRICT — attestations were already
  //      NULLed in 3.90, and workspaces stay live (they're cleaned up by
  //      anonymise_organization_membership in 3.92 if they orphan).
  try {
    const { error: anonMemErr } = await service.rpc(
      "anonymise_workspace_members",
      { p_user_id: userId },
    );
    if (anonMemErr) {
      reportSilentFallback(anonMemErr, {
        feature: "account-delete",
        op: "anonymise-workspace-members",
        extra: { userId },
        message: "anonymise_workspace_members failed — aborting deletion",
      });
      return { success: false, error: "Account deletion failed at anonymise-workspace-members. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-members",
      extra: { userId },
      message: "anonymise_workspace_members threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-workspace-members. Please try again." };
  }

  // 3.92 Anonymise organization membership (migration 058, simplified by
  //      migration 065 Part 3). For every organization where the deleted
  //      user was owner with other members remaining, the RPC reassigns
  //      owner_user_id to the oldest remaining member. Orphan orgs (no
  //      other members) are NOT hard-deleted here; mig 065 Part 1 changed
  //      organizations.owner_user_id from RESTRICT to SET NULL, so the
  //      cascade-induced auth.users delete naturally NULLs the owner. The
  //      orphan org survives as a record-of-existence with NULL owner,
  //      reachable by no live user via RLS, eventually purged by a janitor.
  try {
    const { data: orgsReassigned, error: anonOrgErr } = await service.rpc(
      "anonymise_organization_membership",
      { p_user_id: userId },
    );
    if (anonOrgErr) {
      reportSilentFallback(anonOrgErr, {
        feature: "account-delete",
        op: "anonymise-organization-membership",
        extra: { userId },
        message: "anonymise_organization_membership failed — aborting deletion",
      });
      // Truthy here (the enclosing `if`), so never null.
      const detail = typeof anonOrgErr === "object" && "message" in anonOrgErr ? (anonOrgErr as { message: string }).message : String(anonOrgErr);
      return { success: false, error: `Account deletion failed at anonymise-organization-membership: ${detail}` };
    }
    // Surface the reassign count + count of soon-to-be-orphan orgs so a
    // janitor / dashboard can detect runaway null-owner growth.
    // `anonymise_organization_membership` returns the reassign count; an
    // orphan org count is the live count of orgs owned by this user before
    // the SET NULL cascade fires at auth-delete.
    try {
      const { data: orphanRows } = await service
        .from("organizations")
        .select("id", { count: "exact", head: true })
        .eq("owner_user_id", userId);
      // Use userIdHash directly per the userid-bypass-lint convention
      // (#3698) — the pino formatter rename hook covers grandfathered
      // sites but new emits must compute the hash at the call site.
      log.info(
        {
          userIdHash: hashUserId(userId),
          orgsReassigned: orgsReassigned ?? 0,
          orphanOrgsPendingSetNull: orphanRows ?? 0,
        },
        "Art-17 cascade: organization-membership state",
      );
    } catch (probeErr) {
      // Observability-only; do not fail the cascade.
      log.warn(
        { userIdHash: hashUserId(userId), err: probeErr },
        "orphan-org probe failed (non-fatal)",
      );
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-organization-membership",
      extra: { userId },
      message: "anonymise_organization_membership threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-organization-membership. Please try again." };
  }

  // 3.93 Anonymise workspace_member_actions audit rows (migration 063, #4231).
  //      NULL-sets actor_user_id + target_user_id for every row referencing
  //      the departing user. Lineage columns (workspace_id, action_type,
  //      old_role, new_role, created_at, attestation_id) preserved. Idempotent
  //      (re-run's WHERE matches zero already-NULLed rows). MUST run BEFORE
  //      auth.admin.deleteUser — public.users FK is RESTRICT, so the auth
  //      cascade aborts without prior anonymisation. Cascade DELETEs at
  //      step 3.91 do NOT create new audit rows because anonymise_workspace_
  //      members SET LOCAL session_replication_role='replica' suppresses the
  //      AFTER trigger; step 3.93 only anonymises rows from prior legitimate
  //      invite/remove RPC calls.
  try {
    const { error: anonAuditErr } = await service.rpc(
      "anonymise_workspace_member_actions",
      { p_user_id: userId },
    );
    if (anonAuditErr) {
      reportSilentFallback(anonAuditErr, {
        feature: "account-delete",
        op: "anonymise-workspace-member-actions",
        extra: { userId },
        message: "anonymise_workspace_member_actions failed — aborting deletion",
      });
      return { success: false, error: "Account deletion failed at anonymise-workspace-member-actions. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-member-actions",
      extra: { userId },
      message: "anonymise_workspace_member_actions threw — aborting deletion",
    });
    return { success: false, error: "Account deletion failed at anonymise-workspace-member-actions. Please try again." };
  }

  // 3.935 Anonymise workspace_activity rows (migration 076, #4521 PR-B).
  //       NULL-sets actor_user_id + empties metadata for every row
  //       referencing the departing user. Best-effort — activity feed
  //       events are ephemeral (90-day pg_cron purge) and the SET NULL FK
  //       handles the auth cascade; this step is defense-in-depth for
  //       metadata scrubbing.
  try {
    const { error: anonActivityErr } = await service.rpc(
      "anonymise_workspace_activity",
      { p_user_id: userId },
    );
    if (anonActivityErr) {
      reportSilentFallback(anonActivityErr, {
        feature: "account-delete",
        op: "anonymise-workspace-activity",
        extra: { userId },
      });
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-workspace-activity",
      extra: { userId },
    });
  }

  // 3.94 Anonymise byok_delegations (migration 064, #4232 PR-A).
  //      byok_delegations.{grantor,grantee,created_by,revoked_by,
  //      cap_updated_by}_user_id all reference users(id) ON DELETE
  //      RESTRICT — without this step the auth-delete cascade would
  //      abort with FK 23503. The RPC writes WORM Shape 1 (revoke
  //      flip with revocation_reason='art_17_anonymise') for any
  //      currently-active rows, then WORM Shape 2 nulls identity +
  //      workspace + actor cols in a single txn. Idempotent: re-runs
  //      no-op once every row referencing this user has been
  //      anonymised. Sibling-error shape with anonymise_workspace_
  //      member_actions above.
  try {
    const { error: anonByokErr } = await service.rpc(
      "anonymise_byok_delegations",
      { p_user_id: userId },
    );
    if (anonByokErr) {
      log.error(
        { userId, err: anonByokErr },
        "anonymise_byok_delegations failed — aborting deletion to avoid FK-block",
      );
      return { success: false, error: "Account deletion failed at unknown. Please try again." };
    }
  } catch (err) {
    log.error(
      { userId, err },
      "anonymise_byok_delegations threw — aborting deletion to avoid FK-block",
    );
    return { success: false, error: "Account deletion failed at unknown. Please try again." };
  }

  // 3.95 Anonymise byok_delegation_acceptances (migration 074, #4232 PR-B).
  //      byok_delegation_acceptances.user_id references users(id) ON DELETE
  //      RESTRICT — without this step the auth-delete cascade would abort
  //      with FK 23503. The RPC nulls user_id + ip_hash + user_agent via
  //      session_replication_role='replica' WORM bypass. Idempotent.
  try {
    const { error: anonAcceptErr } = await service.rpc(
      "anonymise_byok_delegation_acceptances",
      { p_user_id: userId },
    );
    if (anonAcceptErr) {
      log.error(
        { userId, err: anonAcceptErr },
        "anonymise_byok_delegation_acceptances failed — aborting deletion to avoid FK-block",
      );
      return { success: false, error: "Account deletion failed at unknown. Please try again." };
    }
  } catch (err) {
    log.error(
      { userId, err },
      "anonymise_byok_delegation_acceptances threw — aborting deletion to avoid FK-block",
    );
    return { success: false, error: "Account deletion failed at unknown. Please try again." };
  }

  // 3.96 Anonymise byok_delegation_withdrawals (migration 084, #4625).
  //      byok_delegation_withdrawals.user_id references users(id) ON DELETE
  //      RESTRICT — without this step the auth-delete cascade would abort
  //      with FK 23503. The RPC nulls user_id + ip_hash + user_agent via
  //      session_replication_role='replica' WORM bypass. The table has NO
  //      UNIQUE(user_id, delegation_id), so anonymising ≥2 withdrawal rows
  //      for the same delegation cannot collide on (NULL, delegation_id)
  //      (AC14). Idempotent.
  try {
    const { error: anonWithdrawErr } = await service.rpc(
      "anonymise_byok_delegation_withdrawals",
      { p_user_id: userId },
    );
    if (anonWithdrawErr) {
      log.error(
        { userId, err: anonWithdrawErr },
        "anonymise_byok_delegation_withdrawals failed — aborting deletion to avoid FK-block",
      );
      return { success: false, error: "Account deletion failed at unknown. Please try again." };
    }
  } catch (err) {
    log.error(
      { userId, err },
      "anonymise_byok_delegation_withdrawals threw — aborting deletion to avoid FK-block",
    );
    return { success: false, error: "Account deletion failed at unknown. Please try again." };
  }

  // 3.97 Anonymise email_triage_items (migration 102, #5103).
  //      email_triage_items.user_id references users(id) ON DELETE RESTRICT —
  //      without this step the auth-delete cascade would abort with FK 23503
  //      (and a no-delete WORM trigger would block a CASCADE anyway). The RPC
  //      NULLs user_id + sender under the GUC-gated WORM bypass
  //      (app.email_triage_anonymise_in_progress); statutory rows are retained
  //      anonymised per Art. 17(3)(b) — see the PA-27 LIA. Idempotent: re-runs
  //      no-op once every row referencing this user is anonymised.
  try {
    const { error: anonTriageErr } = await service.rpc(
      "anonymise_email_triage_items",
      { p_user_id: userId },
    );
    if (anonTriageErr) {
      log.error(
        { userId, err: anonTriageErr },
        "anonymise_email_triage_items failed — aborting deletion to avoid FK-block",
      );
      return { success: false, error: "Account deletion failed at anonymise-email-triage-items. Please try again." };
    }
  } catch (err) {
    log.error(
      { userId, err },
      "anonymise_email_triage_items threw — aborting deletion to avoid FK-block",
    );
    return { success: false, error: "Account deletion failed at anonymise-email-triage-items. Please try again." };
  }

  // 3.98 Anonymise email_suppression rows for this user BEFORE auth-delete
  //      (migration 104, #5325). email_suppression.owner_id → users(id) is ON
  //      DELETE RESTRICT, so auth-delete would FK-block (23503) without this.
  //      service_role-only RPC (no self-service erasure). Idempotent.
  try {
    const { error: anonSuppErr } = await service.rpc(
      "anonymise_email_suppression",
      { p_user_id: userId },
    );
    if (anonSuppErr) {
      reportSilentFallback(anonSuppErr, {
        feature: "account-delete",
        op: "anonymise-email-suppression",
        extra: { userId },
        message: "anonymise_email_suppression failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-email-suppression. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-email-suppression",
      extra: { userId },
      message: "anonymise_email_suppression threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-email-suppression. Please try again." };
  }

  // 3.99 Anonymise outbound_sends rows for this user BEFORE auth-delete
  //      (migration 104, #5325). outbound_sends.owner_id → users(id) is ON
  //      DELETE RESTRICT; the RPC bypasses the WORM trigger via SET LOCAL
  //      session_replication_role. service_role-only (no self-service erasure
  //      of the third-party accountability audit). Idempotent.
  try {
    const { error: anonOutErr } = await service.rpc(
      "anonymise_outbound_sends",
      { p_user_id: userId },
    );
    if (anonOutErr) {
      reportSilentFallback(anonOutErr, {
        feature: "account-delete",
        op: "anonymise-outbound-sends",
        extra: { userId },
        message: "anonymise_outbound_sends failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-outbound-sends. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-outbound-sends",
      extra: { userId },
      message: "anonymise_outbound_sends threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-outbound-sends. Please try again." };
  }

  // 3.995 Anonymise routine_runs (migration 107, #5345 / #5372).
  //      routine_runs.actor_id / .delegating_principal reference users(id)
  //      ON DELETE RESTRICT — without this step the auth-delete cascade aborts
  //      with FK 23503 (and the WORM no-mutate trigger would block a SET NULL/
  //      CASCADE anyway). The RPC NULLs both columns under the GUC-gated WORM
  //      bypass (app.worm_bypass), preserving the append-only run-log row
  //      (Art. 17 = scrub the subject's PII, keep the operational-audit row).
  //      MUST run BEFORE auth.admin.deleteUser. Idempotent: re-runs no-op once
  //      every row referencing this user is anonymised.
  try {
    const { error: anonRoutineErr } = await service.rpc(
      "anonymise_routine_runs",
      { p_user_id: userId },
    );
    if (anonRoutineErr) {
      reportSilentFallback(anonRoutineErr, {
        feature: "account-delete",
        op: "anonymise-routine-runs",
        extra: { userId },
        message: "anonymise_routine_runs failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-routine-runs. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-routine-runs",
      extra: { userId },
      message: "anonymise_routine_runs threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-routine-runs. Please try again." };
  }

  // 3.996 Anonymise engine settings and run ownership (migration 138).
  //       Engine lineage and lifecycle events remain for operational
  //       accountability, while user identity references are severed before
  //       auth deletion. The service-role-only RPC is idempotent.
  try {
    const { error: anonEngineErr } = await service.rpc(
      "anonymise_agent_engine_data",
      { p_user_id: userId },
    );
    if (anonEngineErr) {
      reportSilentFallback(anonEngineErr, {
        feature: "account-delete",
        op: "anonymise-agent-engine-data",
        extra: { userId },
        message: "anonymise_agent_engine_data failed — aborting deletion to avoid FK-block",
      });
      return { success: false, error: "Account deletion failed at anonymise-agent-engine-data. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "anonymise-agent-engine-data",
      extra: { userId },
      message: "anonymise_agent_engine_data threw — aborting deletion to avoid FK-block",
    });
    return { success: false, error: "Account deletion failed at anonymise-agent-engine-data. Please try again." };
  }

  // 3.997 Erase the egress audit rollup for the solo workspace (migration 162,
  //       #9545, step 5.15). userId === workspaces.id for a sole-owned workspace
  //       (migration 053 N2). The cascade does NOT cover this: the saga leaves the
  //       orphan workspace row (migration 065), so ON DELETE CASCADE from
  //       workspaces never fires on account erasure. Team workspaces the user
  //       owned persist for the remaining members and keep their rows under the
  //       30-day retention (the rows hold no per-user data). The RPC erases only a
  //       workspace with NO member row left (anonymise_workspace_members has
  //       already deleted this user's), so it cannot over-erase a team workspace
  //       and the ingest RPC skips such an orphan afterwards. Required step:
  //       a failure aborts before auth-delete like the other Art. 17 steps.
  //       Idempotent (a re-run deletes nothing).
  try {
    const { error: eraseEgressErr } = await service.rpc(
      "erase_egress_audit_rollup",
      { p_workspace: userId },
    );
    if (eraseEgressErr) {
      reportSilentFallback(eraseEgressErr, {
        feature: "account-delete",
        op: "erase-egress-audit-rollup",
        extra: { userId },
        message: "erase_egress_audit_rollup failed — aborting deletion (Art. 17)",
      });
      return { success: false, error: "Account deletion failed at erase-egress-audit-rollup. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(err, {
      feature: "account-delete",
      op: "erase-egress-audit-rollup",
      extra: { userId },
      message: "erase_egress_audit_rollup threw — aborting deletion (Art. 17)",
    });
    return { success: false, error: "Account deletion failed at erase-egress-audit-rollup. Please try again." };
  }

  // 3.998 Anonymise approval_request rows for this user (migration 180, #4672,
  //       step 5.16). The user columns are ON DELETE SET NULL, so the auth-delete
  //       would null them anyway; what the cascade does NOT do is (a) erase the
  //       action text (canonical_action: email bodies, recipients, repository
  //       names), which the table otherwise keeps until the 30-day scrub, or (b)
  //       delete the rows of the user's personal workspace: workspaces.id equals
  //       users.id and the workspace row survives erasure by design (mig 065), so
  //       the table's workspace-cascade never fires. The RPC expires the user's
  //       live requests, nulls requested_by_user_id / decided_by / revoked_by and,
  //       for rows the user requested, the action text; then, ONLY if that
  //       workspace has no member left (step 3.91 above already removed the
  //       membership), it deletes every approval_request row of the workspace and
  //       its approval_required inbox rows. A workspace that still has members
  //       keeps its record. Required step: a failure aborts before auth-delete
  //       like the other Art. 17 steps, so a retry re-runs it. Idempotent (a
  //       re-run touches only rows that still carry the user id).
  try {
    const { error: anonApprovalErr } = await service.rpc(
      "anonymise_approval_request",
      { p_user_id: userId },
    );
    if (anonApprovalErr) {
      // First arg is a literal null: handing the helper an Error lets the pino mirror capture it first, WITHOUT the
      // feature/op tags, and the art17_approval_anonymise_failed alert (feature=account-delete, op=anonymise-approval-request)
      // could then never fire. The error contributes only its class and SQLSTATE in `extra` (database text can echo rows).
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "anonymise-approval-request",
        extra: { userId, code: typeof anonApprovalErr.code === "string" ? anonApprovalErr.code : undefined },
        message: "anonymise_approval_request failed — aborting deletion (Art. 17)",
      });
      return { success: false, error: "Account deletion failed at anonymise-approval-request. Please try again." };
    }
  } catch (err) {
    // Literal null first arg, as above (an Error here would be captured by the pino mirror without the alert's tags).
    reportSilentFallback(null, {
      feature: "account-delete",
      op: "anonymise-approval-request",
      extra: { userId, errName: err instanceof Error ? err.name : typeof err },
      message: "anonymise_approval_request threw — aborting deletion (Art. 17)",
    });
    return { success: false, error: "Account deletion failed at anonymise-approval-request. Please try again." };
  }

  // 3.999 Erase credential broker B-1 / B-11 rows for this user (migration 202,
  //       #11637 PR-3c, step 5.17, AC-C1 / AC-L10). Both user_id FKs carry
  //       ON DELETE CASCADE as a DB backstop; this explicit step deletes
  //       credential_broker_b1_personnel, credential_broker_b11_notices, AND any
  //       memberless solo credential_broker_b1_workspaces row (workspace_id ===
  //       userId; the orphan workspace row survives erasure per mig 065) while
  //       leaving multi-member workspaces intact. Runs after step 5.7
  //       (anonymise_workspace_members) and step 5.16, before auth-delete.
  //       Idempotent; failure aborts before auth-delete so a retry re-runs it.
  try {
    const { error: eraseBrokerErr } = await service.rpc(
      "erase_credential_broker_b1_b11_user",
      { p_user_id: userId },
    );
    if (eraseBrokerErr) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "erase-credential-broker-b1-b11-user",
        extra: { userId, code: typeof eraseBrokerErr.code === "string" ? eraseBrokerErr.code : undefined },
        message: "erase_credential_broker_b1_b11_user failed — aborting deletion (Art. 17)",
      });
      return { success: false, error: "Account deletion failed at erase-credential-broker-b1-b11-user. Please try again." };
    }
  } catch (err) {
    reportSilentFallback(null, {
      feature: "account-delete",
      op: "erase-credential-broker-b1-b11-user",
      extra: { userId, errName: err instanceof Error ? err.name : typeof err },
      message: "erase_credential_broker_b1_b11_user threw — aborting deletion (Art. 17)",
    });
    return { success: false, error: "Account deletion failed at erase-credential-broker-b1-b11-user. Please try again." };
  }

  // 3.9995 ADR-344 Gate 3 solo-workspace Factory Orchestrator Worker erasure (Ref #14038,
  //        CLO L-G3P-2, CTO T2). Runs STRICTLY when !membersRemain and BEFORE step 3.9996
  //        so the Worker can install the 30-day SHA-256 tombstone, enumerate & cancel active
  //        Cloudflare Workflows while factory_runs rows still exist in Postgres, erase Postgres
  //        state, and purge/verify R2. Disabled no-op when FACTORY_ORCHESTRATOR_URL and
  //        PRIVACY_HMAC_SECRET are both unset (PA-42 NOT LIVE); fails closed if half-configured
  //        or if the Worker returns an error / persistent 503 art17_purge_incomplete.
  if (!membersRemain) {
    try {
      const factoryErase = await eraseFactoryTenant(userId, { totalTimeoutMs: 20_000 });
      if (factoryErase.status === "error") {
        reportSilentFallback(null, {
          feature: "account-delete",
          op: "factory-orchestrator-erasure",
          tags: { erasure_outcome: factoryErase.reason },
          extra: {
            workspaceIdHashPrefix,
            reason: factoryErase.reason,
            ...(factoryErase.attempts !== undefined ? { attempts: factoryErase.attempts } : {}),
            ...(factoryErase.httpStatus !== undefined ? { httpStatus: factoryErase.httpStatus } : {}),
            ...(factoryErase.errName !== undefined ? { errName: factoryErase.errName } : {}),
          },
          message: "Factory Orchestrator Art. 17 erasure failed",
        });
        return {
          success: false,
          error: "Account deletion failed. Please try again.",
        };
      }
    } catch (err) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "factory-orchestrator-erasure",
        tags: { erasure_outcome: "factory_privacy_threw" },
        extra: { workspaceIdHashPrefix, errName: err instanceof Error ? err.name : typeof err },
        message: "Factory Orchestrator Art. 17 erasure threw",
      });
      return {
        success: false,
        error: "Account deletion failed. Please try again.",
      };
    }
  }

  // 3.9996 ADR-344 Gate 3 Postgres Factory state erasure & user-principal scrub (migrations 204/205,
  //        Ref #14038, CLO L-G3P-2). Runs unconditionally on every account deletion: nulls
  //        requested_by / approved_by and expires pending/approved approvals referencing userId
  //        across all workspaces (preserving co-member workspaces), and acts as an idempotent DB
  //        backstop erasing solo tenant rows only when !membersRemain and memberless in SQL.
  const normalizedFactoryUserId = userId.trim().toLowerCase();
  try {
    const { data: factoryDbData, error: factoryDbErr } = await service.rpc(
      "factory_erase_tenant_state",
      {
        p_user_id: normalizedFactoryUserId,
        p_tenant_id: normalizedFactoryUserId,
        p_erase_tenant: !membersRemain,
      },
    );
    if (factoryDbErr) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "factory-orchestrator-db-erasure",
        extra: {
          workspaceIdHashPrefix,
          code: typeof factoryDbErr.code === "string" ? factoryDbErr.code : undefined,
        },
        message: "factory_erase_tenant_state failed — aborting deletion (Art. 17)",
      });
      return {
        success: false,
        error: "Account deletion failed. Please try again.",
      };
    }
    const soloEraseRefused =
      !membersRemain &&
      (typeof factoryDbData !== "object" ||
        factoryDbData === null ||
        Array.isArray(factoryDbData) ||
        (factoryDbData as { tenantErased?: unknown }).tenantErased !== true);
    if (soloEraseRefused) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "factory-orchestrator-db-erasure",
        tags: { erasure_outcome: "tenant_erase_refused" },
        extra: { workspaceIdHashPrefix, reason: "tenant_erase_refused" },
        message: "factory_erase_tenant_state refused solo-tenant erasure — aborting deletion (Art. 17)",
      });
      return {
        success: false,
        error: "Account deletion failed. Please try again.",
      };
    }
  } catch (err) {
    reportSilentFallback(null, {
      feature: "account-delete",
      op: "factory-orchestrator-db-erasure",
      extra: { workspaceIdHashPrefix, errName: err instanceof Error ? err.name : typeof err },
      message: "factory_erase_tenant_state threw — aborting deletion (Art. 17)",
    });
    return {
      success: false,
      error: "Account deletion failed. Please try again.",
    };
  }

  // 3.9997 Atomic advisory-locked Art. 17 anonymisation across migrations 212 -> 211 -> 209 -> 208 -> 207
  //        (#14404 Stage-2.5b / W38 / CLO C7). Acquires deterministic sorted workspace advisory locks,
  //        re-asserts no active legal hold, and preserves immutable ARCH-06 tombstones and WORM audit rows
  //        while NULLing ciphertext and user identities before auth-delete.
  try {
    const { error: opencodeAnonErr } = await service.rpc(
      "anonymise_opencode_all_with_legal_hold_guard",
      { p_user_id: userId },
    );
    if (opencodeAnonErr) {
      reportSilentFallback(null, {
        feature: "account-delete",
        op: "anonymise-opencode-all",
        extra: {
          workspaceIdHashPrefix,
          code: typeof opencodeAnonErr.code === "string" ? opencodeAnonErr.code : undefined,
        },
        message: "anonymise_opencode_all_with_legal_hold_guard failed — aborting deletion (Art. 17)",
      });
      return {
        success: false,
        error: "Account deletion failed. Please try again.",
      };
    }
  } catch (err) {
    reportSilentFallback(null, {
      feature: "account-delete",
      op: "anonymise-opencode-all",
      extra: {
        workspaceIdHashPrefix,
        errName: err instanceof Error ? err.name : typeof err,
      },
      message: "anonymise_opencode_all_with_legal_hold_guard threw — aborting deletion (Art. 17)",
    });
    return {
      success: false,
      error: "Account deletion failed. Please try again.",
    };
  }

  // 4. Delete auth record — FK cascade handles public.users and all children
  //    IMPORTANT: auth deletion runs LAST among destructive steps. If it
  //    fails, the preceding steps are idempotent (anonymise re-runs as a
  //    no-op; abort-dsar-jobs re-runs against already-failed rows; storage
  //    purges have no orphan harm) so the user can retry the cascade
  //    safely. If auth-delete ran FIRST and a later step failed, the user
  //    would have an auth record but no data (GDPR Article 17 violation).
  const { error: deleteAuthError } = await service.auth.admin.deleteUser(userId);

  if (deleteAuthError) {
    reportSilentFallback(deleteAuthError, {
      feature: "account-delete",
      op: "auth-delete",
      extra: { userId },
      message: "Failed to delete auth record",
    });
    return { success: false, error: "Account deletion failed at auth-delete. Please try again." };
  }

  log.info({ userId }, "Account deleted successfully (GDPR Art. 17)");
  // OMITTED when nothing is outstanding, not set to `false`. The field means "an erasure
  // is still owed"; its absence is the ordinary, honest shape, and four sibling cascade
  // tests assert `toEqual({ success: true })` on the happy path. Returning an explicit
  // `false` broke deep equality in all four while saying nothing extra — the flag is
  // read for truthiness at every call site.
  return gitDataErasurePending ? { success: true, gitDataErasurePending: true } : { success: true };
}
