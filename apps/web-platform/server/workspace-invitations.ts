import { randomBytes, createHash } from "node:crypto";
import { createServiceClient } from "@/lib/supabase/service";
import { createChildLogger } from "@/server/logger";
import { reportSilentFallback } from "@/server/observability";

const log = createChildLogger("workspace-invitations");

const INVITE_EXPIRY_DAYS = 7;

export function generateInviteToken(): string {
  return randomBytes(32).toString("base64url");
}

export function hashToken(token: string): string {
  return createHash("sha256").update(token).digest("hex");
}

export interface InvitationDetails {
  ok: true;
  invitation_id: string;
  workspace_id: string;
  workspace_name: string;
  inviter_name: string;
  /** NULL once anonymised (085 anonymise_workspace_invitations). */
  invitee_email: string | null;
  role: string;
  expires_at: string;
}

export type LookupResult =
  | InvitationDetails
  | { ok: false; reason: string };

/** The invitation columns the identity check reads. `invitee_user_id` is
 *  absent on the invite page: lookup_invitation_by_token returns only the
 *  email, so the page gate is email-only and the routes keep the user-id leg. */
export interface InviteeIdentityRow {
  invitee_user_id?: string | null;
  invitee_email: string | null;
}

/**
 * Is the caller the account this invitation was sent to? One check for
 * accept-invite, decline-invite and the invite page.
 *
 * An invitation with an `invitee_user_id` matches only that user. Otherwise
 * the email leg needs BOTH sides present: anonymisation (085) NULLs
 * `invitee_user_id` and `invitee_email`, and an account with no email would
 * otherwise match it through `undefined === undefined`. The RPC's own
 * `LOWER(NULL) <> ...` check is NULL, not true, so it does not catch this
 * either; the routes must never skip this check (a failed or empty read
 * refuses before the RPC).
 */
export function isIntendedInvitee(
  row: InviteeIdentityRow,
  userId: string | null,
  email: string | null | undefined,
): boolean {
  if (row.invitee_user_id) return !!userId && row.invitee_user_id === userId;
  return (
    row.invitee_email != null &&
    !!email &&
    row.invitee_email.toLowerCase() === email.toLowerCase()
  );
}

export type InvitationIdentityRead<Row> =
  | { ok: true; row: Row }
  | {
      ok: false;
      status: 404 | 503;
      error: "invitation_not_found" | "invitation_read_failed";
    };

/**
 * The read accept-invite and decline-invite make before `isIntendedInvitee`.
 * That check is the only one that holds for an anonymised invitation (the
 * RPC's own is NULL, not true), so it is never skipped: a failed read is 503
 * (mirrored to Sentry under `op`) and an absent row is 404, and the caller
 * returns either before the RPC. PGRST116 is PostgREST's "no rows" answer to
 * `.single()`. `invitationId` must already be shape-checked (isUuid), so
 * caller text never reaches the database error path and from there Sentry.
 */
export async function readInvitationForIdentity<Row extends InviteeIdentityRow>(
  service: ReturnType<typeof createServiceClient>,
  invitationId: string,
  columns: string,
  op: string,
): Promise<InvitationIdentityRead<Row>> {
  const { data, error } = await service
    .from("workspace_invitations")
    .select(columns)
    .eq("id", invitationId)
    .single();

  if (error && error.code !== "PGRST116") {
    reportSilentFallback(
      { code: error.code, message: error.message },
      {
        feature: "workspace-invitations",
        op,
        message: `invitation read before the identity check failed: ${error.message}`,
      },
    );
    return { ok: false, status: 503, error: "invitation_read_failed" };
  }
  if (!data) {
    return { ok: false, status: 404, error: "invitation_not_found" };
  }
  return { ok: true, row: data as unknown as Row };
}

export async function lookupInvitationByToken(
  tokenHash: string,
): Promise<LookupResult> {
  const service = createServiceClient();
  const { data, error } = await service.rpc("lookup_invitation_by_token", {
    p_token_hash: tokenHash,
  });

  if (error) {
    log.error({ err: error.message }, "lookup_invitation_by_token RPC failed");
    return { ok: false, reason: "rpc_failed" };
  }

  return data as LookupResult;
}

export interface PendingInvite {
  id: string;
  workspace_id: string;
  workspace_name: string;
  inviter_name: string;
  role: string;
  expires_at: string;
  created_at: string;
}

export async function getPendingInvitesForUser(
  userId: string,
  email: string,
): Promise<PendingInvite[]> {
  const service = createServiceClient();
  const now = new Date().toISOString();
  const selectFields = `
    id,
    workspace_id,
    role,
    expires_at,
    created_at,
    workspaces!inner(name),
    inviter:users!workspace_invitations_inviter_user_id_fkey(
      email
    )
  `;

  const [byUserId, byEmail] = await Promise.all([
    service
      .from("workspace_invitations")
      .select(selectFields)
      .eq("invitee_user_id", userId)
      .is("accepted_at", null)
      .is("declined_at", null)
      .is("revoked_at", null)
      .gt("expires_at", now),
    service
      .from("workspace_invitations")
      .select(selectFields)
      .eq("invitee_email", email.toLowerCase())
      .is("accepted_at", null)
      .is("declined_at", null)
      .is("revoked_at", null)
      .gt("expires_at", now),
  ]);

  if (byUserId.error) {
    log.error({ err: byUserId.error.message }, "Failed to query pending invites by userId");
    reportSilentFallback(null, {
      feature: "workspace-invitations",
      op: "get-pending-by-userid",
      message: `Failed to query pending invites: ${byUserId.error.message}`,
    });
  }
  if (byEmail.error) {
    log.error({ err: byEmail.error.message }, "Failed to query pending invites by email");
    reportSilentFallback(null, {
      feature: "workspace-invitations",
      op: "get-pending-by-email",
      message: `Failed to query pending invites: ${byEmail.error.message}`,
    });
  }

  const allRows = [...(byUserId.data ?? []), ...(byEmail.data ?? [])];
  const seen = new Set<string>();

  return allRows
    .filter((row: Record<string, unknown>) => {
      const id = row.id as string;
      if (seen.has(id)) return false;
      seen.add(id);
      return true;
    })
    .map((row: Record<string, unknown>) => {
      const workspace = row.workspaces as { name: string } | null;
      const inviter = row.inviter as {
        email: string | null;
      } | null;

      return {
        id: row.id as string,
        workspace_id: row.workspace_id as string,
        workspace_name: workspace?.name ?? "Workspace",
        inviter_name: inviter?.email ?? "A team member",
        role: row.role as string,
        expires_at: row.expires_at as string,
        created_at: row.created_at as string,
      };
    });
}

export interface CreateInvitationArgs {
  callerUserId: string;
  workspaceId: string;
  inviteeEmail: string;
  role: "owner" | "member";
  attestationText: string;
}

export type CreateInvitationResult =
  | { ok: true; invitationId: string; attestationId: string; token: string }
  | { ok: false; reason: string };

export async function createWorkspaceInvitation(
  args: CreateInvitationArgs,
): Promise<CreateInvitationResult> {
  const token = generateInviteToken();
  const tokenHash = hashToken(token);

  const service = createServiceClient();
  const { data, error } = await service.rpc("create_workspace_invitation", {
    p_workspace_id: args.workspaceId,
    p_invitee_email: args.inviteeEmail,
    p_role: args.role,
    p_token_hash: tokenHash,
    p_attestation_text: args.attestationText,
    p_caller_user_id: args.callerUserId,
  });

  if (error) {
    const msg = error.message ?? "";
    if (msg.includes("caller_not_owner")) {
      return { ok: false, reason: "caller_not_owner" };
    }
    if (msg.includes("invitee_already_member")) {
      return { ok: false, reason: "invitee_already_member" };
    }
    if (msg.includes("duplicate_pending_invite")) {
      return { ok: false, reason: "duplicate_pending_invite" };
    }
    log.error({ err: msg }, "create_workspace_invitation RPC failed");
    return { ok: false, reason: "rpc_failed" };
  }

  const result = data as { ok: boolean; invitation_id: string; attestation_id: string };

  return {
    ok: true,
    invitationId: result.invitation_id,
    attestationId: result.attestation_id,
    token,
  };
}

// Named union (mirrors RevokeInvitationReason) so the route's reason→status
// switch and the client reasonToMessage mapper get compile-time exhaustiveness —
// an unmapped reason is exactly the bug class this fix closes (`revoked`/`unknown`
// silently hitting the generic "Something went wrong").
export type AcceptInvitationReason =
  | "invitation_not_found"
  | "already_accepted"
  | "already_declined"
  | "revoked"
  | "expired"
  | "already_member"
  | "not_intended_invitee"
  | "rpc_failed"
  | "unknown";

export type AcceptInvitationResult =
  | { ok: true; workspaceId: string; attestationId: string }
  | { ok: false; reason: AcceptInvitationReason };

export async function acceptWorkspaceInvitation(
  invitationId: string,
  accepterUserId: string,
): Promise<AcceptInvitationResult> {
  const service = createServiceClient();
  const { data, error } = await service.rpc("accept_workspace_invitation", {
    p_invitation_id: invitationId,
    p_accepter_user_id: accepterUserId,
  });

  if (error) {
    log.error({ err: error.message }, "accept_workspace_invitation RPC failed");
    // Pass a slimmed `{ code, message }` (NOT the raw PostgrestError) so
    // sqlStateFromError still emits the SQLSTATE as a queryable `pg_code` Sentry
    // tag — turning this failure class (e.g. the P0001 attestation-immutability
    // conflict fixed in migration 090) from a dark "Something went wrong" into a
    // one-grep diagnosis (#4695) — WITHOUT shipping the PostgrestError's
    // `details`/`hint` fields (which can embed offending row values) into the
    // unscrubbed Sentry `extra`.
    reportSilentFallback(
      { code: error.code, message: error.message },
      {
        feature: "workspace-invitations",
        op: "accept",
        message: `accept_workspace_invitation RPC failed: ${error.message}`,
      },
    );
    return { ok: false, reason: "rpc_failed" };
  }

  const result = data as { ok: boolean; reason?: AcceptInvitationReason; workspace_id?: string; attestation_id?: string };
  if (!result.ok) {
    const reason: AcceptInvitationReason = result.reason ?? "unknown";
    // A reasonless ok=false means the RPC contract drifted — mirror to Sentry
    // (cq-silent-fallback-must-mirror-to-sentry), matching revokeWorkspaceInvitation.
    if (reason === "unknown") {
      log.error("accept_workspace_invitation returned ok=false with no reason");
      reportSilentFallback(null, {
        feature: "workspace-invitations",
        op: "accept",
        message: "accept_workspace_invitation returned ok=false with no reason",
      });
    }
    return { ok: false, reason };
  }

  return {
    ok: true,
    workspaceId: result.workspace_id!,
    attestationId: result.attestation_id!,
  };
}

export type DeclineInvitationResult =
  | { ok: true }
  | { ok: false; reason: string };

export async function declineWorkspaceInvitation(
  invitationId: string,
  declinerUserId: string,
): Promise<DeclineInvitationResult> {
  const service = createServiceClient();
  const { data, error } = await service.rpc("decline_workspace_invitation", {
    p_invitation_id: invitationId,
    p_decliner_user_id: declinerUserId,
  });

  if (error) {
    log.error({ err: error.message }, "decline_workspace_invitation RPC failed");
    return { ok: false, reason: "rpc_failed" };
  }

  const result = data as { ok: boolean; reason?: string };
  if (!result.ok) {
    return { ok: false, reason: result.reason ?? "unknown" };
  }

  return { ok: true };
}

export type RevokeInvitationReason =
  | "invitation_not_found"
  | "caller_not_owner"
  | "already_accepted"
  | "already_declined"
  | "already_revoked"
  | "rpc_failed"
  | "unknown";

export type RevokeInvitationResult =
  | { ok: true }
  | { ok: false; reason: RevokeInvitationReason };

/**
 * Owner-side cancellation of a pending invite (feat-cancel-pending-invite,
 * #4634). Soft revoke via the revoke_workspace_invitation RPC; the RPC
 * re-checks the caller is a workspace owner (defense-in-depth alongside the
 * route owner-check). Mirrors declineWorkspaceInvitation.
 */
export async function revokeWorkspaceInvitation(
  invitationId: string,
  callerUserId: string,
): Promise<RevokeInvitationResult> {
  const service = createServiceClient();
  const { data, error } = await service.rpc("revoke_workspace_invitation", {
    p_invitation_id: invitationId,
    p_caller_user_id: callerUserId,
  });

  if (error) {
    log.error({ err: error.message }, "revoke_workspace_invitation RPC failed");
    reportSilentFallback(null, {
      feature: "workspace-invitations",
      op: "revoke",
      message: `revoke_workspace_invitation RPC failed: ${error.message}`,
    });
    return { ok: false, reason: "rpc_failed" };
  }

  const result = data as { ok: boolean; reason?: RevokeInvitationReason };
  if (!result.ok) {
    const reason = result.reason ?? "unknown";
    // A reasonless ok=false means the RPC contract drifted — mirror to Sentry
    // (cq-silent-fallback-must-mirror-to-sentry) rather than 500-ing silently.
    if (reason === "unknown") {
      log.error("revoke_workspace_invitation returned ok=false with no reason");
      reportSilentFallback(null, {
        feature: "workspace-invitations",
        op: "revoke",
        message: "revoke_workspace_invitation returned ok=false with no reason",
      });
    }
    return { ok: false, reason };
  }

  return { ok: true };
}
