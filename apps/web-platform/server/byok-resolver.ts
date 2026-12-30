// byok-resolver.ts
// BYOK Delegations PR-A (#4232; parent #4229). The TS-layer entry point
// that resolves "whose api_keys row should this run lease?" via the
// public.resolve_byok_key_owner SECURITY DEFINER RPC, then opens a
// `runWithByokLease` scope around `fn`.
//
// Behavior:
//   - Flag OFF: direct passthrough to runWithByokLease (zero overhead).
//   - Flag ON + caller has own api_keys row: resolver returns
//     (callerUserId, NULL) — solo behavior preserved bit-for-bit.
//   - Flag ON + caller has no own key + active delegation in workspace:
//     lease scope is opened with `keyOwnerUserId = grantor` and the
//     lease carries `delegationId` so the cost-writer routes the audit
//     through `check_and_record_byok_delegation_use`.
//
// SECURITY INVARIANT (SS F3, load-bearing).
//
//   `callerUserId` MUST be derived from authenticated session/JWT
//   context, NEVER from request body/params. Passing user-controlled
//   input here would let an attacker name an arbitrary user as caller
//   and harvest delegations targeted at that user. The 6 prod call
//   sites (agent-runner.ts startAgentSession + routing lease, cc-dispatcher.ts
//   realSdkQueryFactory, chapter-pick.ts, cfo-on-payment-failed.ts,
//   github-on-event.ts) pass `args.userId` which IS server-derived; the PR body enumerates the
//   provenance of `callerUserId` at every call site. Future call sites
//   MUST preserve this invariant.

import {
  runWithByokLease,
  type ByokLease,
} from "./byok-lease";
import type { AuthModeResolverFn } from "./auth-mode-error";
import { createServiceClient } from "@/lib/supabase/service";
import { createChildLogger } from "@/server/logger";
import { reportSilentFallback } from "@/server/observability";
import { hashUserIdValue } from "@/server/userid-pseudonymize";
import { isByokDelegationsEnabled, ANON_IDENTITY, type Identity } from "@/lib/feature-flags/server";
import { resolveCurrentWorkspaceId } from "./current-workspace-id";
import { resolveGranteeAcceptanceStatus } from "./byok-delegation-ui-resolver";

const log = createChildLogger("byok-resolver");

// ─── Error hierarchy ──────────────────────────────────────────────────
//
// Abstract `ByokDelegationError` base so catch sites can use a single
// `instanceof` clause + the `.reason` discriminator. Five thin sibling
// classes carry the same structured fields.

export type ByokDelegationErrorReason =
  | "revoked_post_grace"
  | "consent_withdrawn"
  | "expired"
  | "hourly_cap_exceeded"
  | "daily_cap_exceeded"
  | "cross_tenant";

export abstract class ByokDelegationError extends Error {
  public abstract readonly reason: ByokDelegationErrorReason;
  public readonly delegationId?: string;
  public readonly workspaceIdHash?: string;

  constructor(message: string, delegationId?: string, workspaceIdHash?: string) {
    super(message);
    this.name = "ByokDelegationError";
    this.delegationId = delegationId;
    this.workspaceIdHash = workspaceIdHash;
  }
}

export class ByokDelegationRevokedError extends ByokDelegationError {
  public readonly reason = "revoked_post_grace" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation revoked past 60s grace window", delegationId, workspaceIdHash);
    this.name = "ByokDelegationRevokedError";
  }
}

/**
 * Per-turn consent re-gate (#4625 / mig 084 §7): the grantee withdrew consent
 * mid-run, so the turn is refused and DEBITED TO THE GRANTEE. Added by #7829
 * — before mig 137 this reason had no TS sibling at all, so every
 * consent-withdrawal refusal landed in cost-writer's catch-all as
 * `op=merged-rpc-failure`, destroying that slug's distinctness.
 *
 * REPORT-ONLY today. The only construction site is `cost-writer.ts`, which
 * hands it to `reportSilentFallback` and never throws it. Adding a throw site
 * puts `delegation_consent_withdrawn` on the WS wire via ws-handler's
 * `delegation_${err.reason}` cast, which then needs the matching triple:
 * `lib/types.ts` WSErrorCode, `lib/ws-zod-schemas.ts` enum, and a copy entry in
 * `components/chat/delegation-error-card.tsx` (which renders null for an
 * unknown code).
 */
export class ByokDelegationConsentWithdrawnError extends ByokDelegationError {
  public readonly reason = "consent_withdrawn" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation consent withdrawn mid-run", delegationId, workspaceIdHash);
    this.name = "ByokDelegationConsentWithdrawnError";
  }
}

export class ByokDelegationExpiredError extends ByokDelegationError {
  public readonly reason = "expired" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation expired", delegationId, workspaceIdHash);
    this.name = "ByokDelegationExpiredError";
  }
}

export class ByokDelegationHourlyCapError extends ByokDelegationError {
  public readonly reason = "hourly_cap_exceeded" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation hourly cap exceeded", delegationId, workspaceIdHash);
    this.name = "ByokDelegationHourlyCapError";
  }
}

export class ByokDelegationDailyCapError extends ByokDelegationError {
  public readonly reason = "daily_cap_exceeded" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation daily cap exceeded", delegationId, workspaceIdHash);
    this.name = "ByokDelegationDailyCapError";
  }
}

export class ByokDelegationCrossTenantError extends ByokDelegationError {
  public readonly reason = "cross_tenant" as const;
  constructor(delegationId?: string, workspaceIdHash?: string) {
    super("BYOK delegation crosses tenant boundary (Art. 33 territory)", delegationId, workspaceIdHash);
    this.name = "ByokDelegationCrossTenantError";
  }
}

// ─── Resolver ────────────────────────────────────────────────────────

type ResolveRow = {
  key_owner_user_id: string;
  delegation_id: string | null;
};

/**
 * How the lease learns the conversation's auth mode (#11591). REQUIRED on every call so `tsc` fails any
 * caller that forgets to choose: an Agent-SDK caller passes the conversation's resolver; a caller that only
 * uses `getRestApiKey` (structurally api_key only) passes `{ restOnly: true }`. A caller that omits the
 * resolver but then calls `getAgentCredential()` for an owner holding a subscription row fails closed.
 */
export type LeaseModeOpts =
  | { resolveAuthMode: AuthModeResolverFn }
  | { restOnly: true };

/**
 * Resolve the BYOK key owner and run `fn` inside a freshly bound
 * `ByokLease`. See module docstring for behavior + the security
 * invariant on `callerUserId`.
 */
export async function resolveKeyOwnerThenLease<T>(
  callerUserId: string,
  workspaceContextUserId: string,
  fn: (lease: ByokLease) => Promise<T>,
  opts: LeaseModeOpts,
): Promise<T> {
  // One chokepoint for all five lease branches below: the mode resolver (or its explicit absence)
  // cannot be dropped by a single branch (#11591).
  const resolveAuthMode = "resolveAuthMode" in opts ? opts.resolveAuthMode : undefined;
  // `delegationWorkspaceId` rides with an active delegation only (#11594): the cross-owner api-key skip requires the
  // conversation binding's workspace to equal the workspace the delegation was resolved in.
  const run = (keyOwnerUserId: string, delegationId?: string, delegationWorkspaceId?: string): Promise<T> =>
    runWithByokLease(
      { workspaceContextUserId, keyOwnerUserId, delegationId, delegationWorkspaceId, resolveAuthMode },
      fn,
    );

  const supabase = createServiceClient();

  // Derive the member's ACTIVE workspace — the shared workspace an owner
  // granted a delegation into — via the canonical ADR-044 resolver (the same
  // one current-repo-url / resolve-installation-id use). It supersedes the old
  // getDefaultWorkspaceForUser (MIN(created_at) = the member's oldest/solo
  // workspace), which resolved the WRONG workspace for an invited member who
  // already had a solo account (#4767). resolveCurrentWorkspaceId does not
  // throw on a handled query error: it Sentry-mirrors and returns the caller's
  // own solo workspace (never a sibling). The catch below remains a defensive
  // guard for an unhandled transport-level rejection — its fall-to-direct-lease
  // direction is the safe one if it ever does fire.
  let workspaceId: string;
  try {
    workspaceId = await resolveCurrentWorkspaceId(workspaceContextUserId, supabase);
  } catch (err) {
    log.warn({ err, userIdHash: hashUserIdValue(workspaceContextUserId) }, "byok-resolver: workspace lookup failed; falling back to direct lease");
    return run(callerUserId);
  }

  const orgId = await resolveOrgIdForWorkspace(workspaceId);
  const identity: Identity = { userId: callerUserId, role: "prd", orgId, email: null, subscriptionStatus: null };
  if (!(await isByokDelegationsEnabled(orgId, identity))) {
    return run(callerUserId);
  }

  // Flag fully on for this org. Consult the SQL resolver.
  const { data, error } = await supabase
    .rpc("resolve_byok_key_owner", {
      p_caller_user_id: callerUserId,
      p_workspace_id: workspaceId,
    })
    .maybeSingle<ResolveRow>();

  if (error) {
    log.warn(
      // Without the workspace id, which is the user id for a founder who works alone.
      { err: error, userIdHash: hashUserIdValue(callerUserId) },
      "byok-resolver: resolve_byok_key_owner failed; falling back to direct lease",
    );
    return run(callerUserId);
  }

  if (!data) {
    // No own-key AND no active delegation. The lease body will raise
    // `MissingByokKeyError` when getApiKey() is invoked, which is the
    // desired fail-closed UX.
    return run(callerUserId);
  }

  const delegationId = data.delegation_id ?? undefined;
  return run(data.key_owner_user_id, delegationId, delegationId !== undefined ? workspaceId : undefined);
}

// ─── Effective-key gate (feat-skip-api-key-onboarding #4642) ──────────
//
// Routing/UX-only mirror of the lease's own-key-first + flag-gated-delegation
// sequence. Used by the onboarding redirect gates (callback, accept-terms)
// and the degraded-state banner endpoint. The chat-time enforcement path
// (`getUserApiKey` → KeyInvalidError) is authoritative and untouched.

/**
 * Whether `callerUserId` has a USABLE BYOK key: an own VALID anthropic key
 * OR an active, accepted delegation. Usability ≠ presence — an own *invalid*
 * key does NOT count (the chat path would still reject it, so the user must
 * keep seeing /setup-key).
 *
 * Mirrors `resolveKeyOwnerThenLease`'s sequence intentionally:
 *   1. own VALID anthropic key (matches the lease's actual success
 *      requirement — the RPC's own-key short-circuit at mig 083 is UNFILTERED,
 *      so we must filter `is_valid=true` ourselves and NOT trust a
 *      `delegation_id === null` row to mean "usable key").
 *   2. else derive the SAME active workspace the runtime uses → org → flag.
 *      Flag off → false (never broaden the gate past enforcement).
 *   3. flag on → resolve_byok_key_owner; usable ONLY when `delegation_id`
 *      is a real delegation row (own-key rows were handled in step 1).
 *
 * On any thrown/error path: Sentry-mirror and return `opts.onErrorReturn`.
 * Callers pick direction — redirect gates pass `true` (fail-open: never trap
 * a possibly-delegated user at /setup-key; chat enforcement is authoritative),
 * the status endpoint passes `false` (fail-closed: show the banner rather than
 * hide it and lie to a keyless user). Never serializes a ByokDelegationError
 * subtype — the boolean carries no workspace/delegation identifiers.
 */
export async function userHasEffectiveByokKey(
  callerUserId: string,
  opts: { onErrorReturn: boolean },
): Promise<boolean> {
  try {
    const supabase = createServiceClient();

    // 1. Own VALID anthropic key — short-circuits regardless of the flag.
    const { data: keys, error: keysError } = await supabase
      .from("api_keys")
      .select("id")
      .eq("user_id", callerUserId)
      .eq("provider", "anthropic")
      .eq("is_valid", true)
      .limit(1);
    if (keysError) throw keysError;
    if (keys && keys.length > 0) return true;

    // 2. Derive workspace → org → flag (same active workspace as the lease).
    const { workspaceId, flagEnabled } = await resolveByokDelegationContext(
      callerUserId,
      supabase,
    );
    if (!flagEnabled) return false;

    // 3. Resolver row — usable ONLY for a real delegation (delegation_id != null).
    const { data, error } = await supabase
      .rpc("resolve_byok_key_owner", {
        p_caller_user_id: callerUserId,
        p_workspace_id: workspaceId,
      })
      .maybeSingle<ResolveRow>();
    if (error) throw error;
    return data?.delegation_id != null;
  } catch (err) {
    reportSilentFallback(err, {
      feature: "byok-resolver",
      op: "userHasEffectiveByokKey",
      extra: { userId: callerUserId },
    });
    return opts.onErrorReturn;
  }
}

/**
 * Whether `callerUserId` has been GRANTED a BYOK delegation they have not yet
 * accepted at the current side-letter version (or have since withdrawn). Drives
 * the degraded-banner "accept your grant" branch so a grant-holder is never
 * told to buy a separate Anthropic account when one click would unblock them.
 *
 * Fail-quiet: any error → false + Sentry mirror (the banner then falls back to
 * the generic add-key CTA, which is safe).
 */
export async function userHasPendingByokDelegation(
  callerUserId: string,
): Promise<boolean> {
  try {
    const supabase = createServiceClient();
    const { workspaceId, flagEnabled } = await resolveByokDelegationContext(
      callerUserId,
      supabase,
    );
    if (!flagEnabled) return false;

    const { data: delegation } = await supabase
      .from("byok_delegations")
      .select("id")
      .eq("grantee_user_id", callerUserId)
      .eq("workspace_id", workspaceId)
      .is("revoked_at", null)
      .maybeSingle<{ id: string }>();
    if (!delegation) return false;

    const status = await resolveGranteeAcceptanceStatus(callerUserId, delegation.id);
    const acceptedCurrent =
      status.accepted &&
      !status.withdrawn &&
      status.sideLetterVersion === status.currentVersion;
    return !acceptedCurrent;
  } catch (err) {
    reportSilentFallback(err, {
      feature: "byok-resolver",
      op: "userHasPendingByokDelegation",
      extra: { userId: callerUserId },
    });
    return false;
  }
}

// ─── Helpers ──────────────────────────────────────────────────────────

/**
 * Resolve the BYOK delegation context for an effective-key / pending check:
 * the caller's ACTIVE workspace (the SAME one `resolveKeyOwnerThenLease` uses)
 * and whether the org-targeted delegations flag is on. Shared by both
 * `userHasEffectiveByokKey` and `userHasPendingByokDelegation`.
 *
 * Workspace derivation is `resolveCurrentWorkspaceId` (the canonical ADR-044
 * active-workspace resolver), NOT the old getDefaultWorkspaceForUser
 * (MIN(created_at) = the caller's oldest/solo workspace). For an invited member
 * who already had a solo account, the delegation lives in the SHARED workspace
 * the owner granted into, while MIN(created_at) resolved their solo workspace —
 * the keyless-banner bug (#4767). resolveCurrentWorkspaceId does not throw on a
 * handled query error (it Sentry-mirrors and fails closed to the caller's own
 * solo workspace, never a sibling), so the org lookup below is the primary
 * remaining throw site each caller's outer catch handles (fail-open redirect
 * gate vs fail-closed status / fail-quiet banner).
 */
async function resolveByokDelegationContext(
  callerUserId: string,
  supabase: ReturnType<typeof createServiceClient>,
): Promise<{ workspaceId: string; flagEnabled: boolean }> {
  const workspaceId = await resolveCurrentWorkspaceId(callerUserId, supabase);
  const orgId = await resolveOrgIdForWorkspace(workspaceId);
  const identity: Identity = { userId: callerUserId, role: "prd", orgId, email: null, subscriptionStatus: null };
  const flagEnabled = await isByokDelegationsEnabled(orgId, identity);
  return { workspaceId, flagEnabled };
}


async function resolveOrgIdForWorkspace(workspaceId: string): Promise<string | null> {
  const supabase = createServiceClient();
  const { data, error } = await supabase
    .from("workspaces")
    .select("organization_id")
    .eq("id", workspaceId)
    .maybeSingle<{ organization_id: string | null }>();
  if (error || !data) return null;
  return data.organization_id ?? null;
}
