// session-router.ts — co-located, stateless user-sticky session router (epic
// #5274 Phase 3 Sub-PR 3.B, ADR-068 D0 amendment 2026-07-01).
//
// Under user-sticky routing each USER of a workspace owns a per-user worktree
// write-lease (`resolveWorktreeId(userId)`); the host holding that lease is the
// host that serves that user's sessions. This module is the placement DECISION:
// given an inbound WS for (workspaceId, userId), it reads the live lease holder
// and returns local-serve / proxy-to-owner / owner-unresolved. It carries NO
// state and forwards NO control ops — a conversation's abort/gate/grace resolve
// LOCALLY on the owning host precisely because every frame for it routes there by
// this same sticky decision.
//
// PLACEMENT HOOK POINT (ADR-068 amendment 2026-07-01, CTO ruling — b2): the
// decision is taken at FIRST-MESSAGE AUTH (the earliest point `userId` exists
// under our first-message-auth model), before `auth_ok` and before any session
// bootstrap — NOT at the raw TCP `upgrade` event (where no token/userId exists).
// A peer-owned session is then TRANSPARENTLY PROXIED to the owner over one-way
// TLS with NO client-visible reconnect. The preserved fly-replay invariant is
// "never upgrade-then-REDIRECT" (no client reconnect/blip) — not "decide before
// the TCP upgrade", which is impossible under first-message auth and unnecessary
// (a transparent socket relay preserves stream continuity). Gated on
// isGitDataStoreEnabled() at the call site → entirely inert (no per-connection DB
// read) until the 3.D cutover.
//
// The proxy transport is one-way TLS over the private net (proxy-tls.ts); the
// owning host re-verifies membership before serving a proxied session (AP-2).

import { mirrorWithDebounce, reportSilentFallback } from "./observability";
import {
  classifyHostIdForLog,
  readWorktreeLeaseHolder,
  resolveWorktreeId,
} from "./worktree-write-lease";
import { loadHostRoster } from "./host-roster";
import { readHostPrivateIp } from "./host-private-ip";
import { hashUserIdValue } from "./userid-pseudonymize";

/** Minimal structural supabase shape for the membership re-verify (mirrors
 *  workspace-resolver's SupabaseLike). */
interface SupabaseLike {
  from: (table: string) => unknown;
}

/**
 * Where an inbound session is served:
 *   - `local` — this host owns the user's lease (or the session is cold and this
 *     host will acquire it on write, becoming owner);
 *   - `proxy` — a PEER host owns it and this host's own private IP is verified
 *     distinct from `ownerAddress`; dial `ownerAddress` over one-way TLS;
 *   - `owner-unresolved` — a peer owns it but its address is not in the roster
 *     (or maps to this host's own IP) — fail-loud, do not guess;
 *   - `routing-unavailable` — lease holder read errored (`lease-read-error`) or
 *     this host's private IP is unset/invalid on a peer-proxy path
 *     (`host-ip-unresolved`) — fail-closed (Vehicle #3, Ref #14081, CTO Fork T3).
 */
export type SessionRouteDecision =
  | { readonly decision: "local"; readonly reason: "owner" | "cold" }
  | { readonly decision: "proxy"; readonly ownerHostId: string; readonly ownerAddress: string }
  | { readonly decision: "owner-unresolved"; readonly ownerHostId: string }
  | { readonly decision: "routing-unavailable"; readonly reason: "lease-read-error" }
  | {
      readonly decision: "routing-unavailable";
      readonly reason: "host-ip-unresolved";
      readonly ownerHostId: string;
    };

/** Resolve an owning `host_id` to its private-net address, or `null` when the
 *  host is not in the roster. Guards against prototype keys (`Object.hasOwn`). */
export function resolveHostAddress(hostId: string): string | null {
  const roster = loadHostRoster();
  return Object.hasOwn(roster, hostId) ? roster[hostId]! : null;
}

/**
 * Decide where the session for `(workspaceId, userId)` is served, from the LIVE
 * per-user worktree lease holder. Read-only (no acquire) so the router never
 * steals the lease. Fail-closed on DB/malformed lease reads and on null private
 * IP in the peer-proxy path (CTO Fork T3).
 */
export async function resolveSessionRoute(params: {
  workspaceId: string;
  userId: string;
  myHostId: string;
}): Promise<SessionRouteDecision> {
  const { workspaceId, userId, myHostId } = params;
  const worktreeId = resolveWorktreeId(userId);
  const holderRead = await readWorktreeLeaseHolder(workspaceId, worktreeId);

  switch (holderRead.status) {
    case "error":
      return { decision: "routing-unavailable", reason: "lease-read-error" };
    case "cold":
      return { decision: "local", reason: "cold" };
    case "live":
      break;
    default: {
      const _exhaustive: never = holderRead;
      return _exhaustive;
    }
  }

  const { holder } = holderRead;

  // We own it -> serve locally.
  if (holder.hostId === myHostId) return { decision: "local", reason: "owner" };

  // A peer owns it -> proxy to its private address if the roster resolves it.
  const ownerAddress = resolveHostAddress(holder.hostId);
  const safeOwnerHostId = classifyHostIdForLog(holder.hostId);
  const safeMyHostId = classifyHostIdForLog(myHostId);
  const workspaceIdHash = hashUserIdValue(workspaceId);
  if (!ownerAddress) {
    reportSilentFallback(
      new Error(
        `session-router: owning host '${safeOwnerHostId}' is not in SOLEUR_HOST_ROSTER — ` +
          `cannot proxy the session (owner-unresolved)`,
      ),
      {
        feature: "control_plane_route",
        op: "resolveSessionRoute.owner-unresolved",
        extra: { workspaceIdHash, ownerHostId: safeOwnerHostId, myHostId: safeMyHostId },
      },
    );
    return { decision: "owner-unresolved", ownerHostId: holder.hostId };
  }

  // Fail closed when this host cannot prove its own private IP before proxying to
  // a peer (Vehicle #3, CTO Fork T3): without a known local IP we cannot prove we
  // are not self-proxying to our own address under a stale lease id.
  const myPrivateIp = readHostPrivateIp();
  if (myPrivateIp === null) {
    mirrorWithDebounce(
      new Error(
        `session-router: SOLEUR_HOST_PRIVATE_IP is unresolved while routing peer lease '${safeOwnerHostId}' — ` +
          `refusing to proxy without self-proxy guard (host-ip-unresolved)`,
      ),
      {
        feature: "control_plane_route",
        op: "resolveSessionRoute.host-ip-unresolved",
        extra: { workspaceIdHash, ownerHostId: safeOwnerHostId, myHostId: safeMyHostId },
      },
      workspaceId,
      "host-ip-unresolved",
    );
    return {
      decision: "routing-unavailable",
      reason: "host-ip-unresolved",
      ownerHostId: holder.hostId,
    };
  }

  // The roster maps the owner to OUR OWN address: this host is the owner under an
  // id it no longer resolves to (#12910). Proxying would relay to ourselves.
  if (ownerAddress === myPrivateIp) {
    mirrorWithDebounce(
      new Error(
        `session-router: owning host '${safeOwnerHostId}' maps to this host's own address — ` +
          `this host's lease id changed under a live lease (owner-unresolved)`,
      ),
      {
        feature: "control_plane_route",
        op: "resolveSessionRoute.owner-is-self",
        extra: { workspaceIdHash, ownerHostId: safeOwnerHostId, myHostId: safeMyHostId },
      },
      workspaceId,
      "owner-is-self",
    );
    return { decision: "owner-unresolved", ownerHostId: holder.hostId };
  }
  return { decision: "proxy", ownerHostId: holder.hostId, ownerAddress };
}

/**
 * AP-2 (CLO): the OWNING host re-verifies that `userId` is a member of
 * `workspaceId` before serving a session PROXIED from a peer host. The proxy
 * carries user identity across the private net, so the owner must not trust it
 * blind — a compromised/buggy peer or a stale route could present a cross-tenant
 * `(userId, workspaceId)` pair. Fail-CLOSED: any DB error → deny.
 *
 * Solo shortcut: per the N2 invariant a user is always a member of their own solo
 * workspace (`workspace_id === userId`), so no query is issued (mirrors the
 * resolveActiveWorkspace solo shortcut). Service-role read at the call site
 * (authoritative membership, bypasses RLS); the `.eq("user_id", userId)` self-
 * scopes the probe regardless.
 */
export async function verifyProxiedSessionMembership(
  userId: string,
  workspaceId: string,
  supabase: SupabaseLike,
): Promise<boolean> {
  if (workspaceId === userId) return true; // N2 solo — always a member of own ws

  type ChainShape = {
    select: (cols: string) => ChainShape;
    eq: (col: string, val: string) => ChainShape;
    maybeSingle: () => ChainShape;
  } & PromiseLike<{ data: { user_id: string } | null; error: unknown }>;

  const chain = supabase.from("workspace_members") as ChainShape;
  const { data, error } = await (chain
    .select("user_id")
    .eq("workspace_id", workspaceId)
    .eq("user_id", userId)
    .maybeSingle() as PromiseLike<{ data: { user_id: string } | null; error: unknown }>);

  if (error) {
    reportSilentFallback(error, {
      feature: "control_plane_route",
      op: "verifyProxiedSessionMembership",
      extra: {
        userIdHash: hashUserIdValue(userId),
        workspaceIdHash: hashUserIdValue(workspaceId),
      },
    });
    return false; // fail-closed — never serve a session we cannot authorize
  }
  return data != null;
}
