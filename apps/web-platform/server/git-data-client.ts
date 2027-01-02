// Git-data READ-side client — epic #5274 Phase 3 Sub-PR 3.C / ADR-068 §6.
//
// The shared git-data bare store is reached over ONE cluster-wide SSH transport
// key (`GIT_TRANSPORT_SSH_PRIVATE_KEY`). That key authorizes the *transport*, not
// the *tenant*: nothing in the SSH layer (nor the agent sandbox bwrap, which only
// isolates the filesystem — agent-runner-sandbox-config.ts) gates WHICH
// workspace's objects a request may fetch. So the app MUST authorize membership
// before it fetches a workspace's refs on a user's behalf — the boundary bwrap
// cannot cover (ADR-068 §6 cross-tenant isolation; the fetch mirror of the
// git-data-replication.ts D2 write-boundary sentinel).
//
// AUTHORIZATION AUTHORITY: `is_workspace_member(p_workspace_id, p_user_id)` — the
// canonical SECURITY DEFINER membership substrate (migration 053; the same
// predicate `resolve_workspace_installation_id` itself gates on, mig 079 §2).
// It is used HERE — not `resolve_workspace_installation_id` directly — because
// that RPC returns NULL for BOTH a non-member AND a member whose workspace has no
// GitHub App installation; git-data is replicated for EVERY workspace (connected
// or not), so keying on the installation-id RPC would wrongly deny a legitimate
// member's own git-data. `is_workspace_member` returns a clean membership boolean.
// (Plan D0/D2 spec: "membership shape … NULL→deny" — the faithful reading is the
// membership predicate, not the credential resolver that conflates two states.)
//
// FAIL-CLOSED: any RPC error, any exception, a NULL/false result, or a missing
// userId DENIES. A cross-tenant attempt (genuine non-member) is a security event
// mirrored to Sentry; an RPC failure (membership indeterminable) is an error
// mirrored to Sentry — both surface under `feature: "git-data-authz"` so on-call
// can query `feature:git-data-authz op:*-deny` without SSH (Observability §).

import { mkdirSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { withRpcDeadline } from "@/lib/supabase/rpc-deadline";
import { getFreshTenantClient, RuntimeAuthError } from "@/lib/supabase/tenant";
import {
  hashUserId,
  hashUserIdForSentryTag,
  reportSilentFallback,
  warnSilentFallback,
} from "@/server/observability";
import { isGitDataStoreEnabled } from "@/server/workspace-resolver";
import { gitWithPrivateKeyAuth } from "@/server/git-auth";
import { assertNoUrlRewrite, assertNoUrlRewriteAsync } from "@/server/git-data-url-guard";
import { readGitDataKeyEnv } from "@/server/git-data-key";
// Pure transport helpers (call-time only) from the WRITE-side module. The two
// modules reference each other exclusively inside async function bodies (this
// file → gitDataRemoteUrl/assertSafeWorkspaceId; the write module →
// checkGitDataMembership), so the ESM cycle resolves via live bindings and never
// touches a partially-initialized export at module-eval time (intentional; keeps
// a SINGLE URL builder + a SINGLE authz authority, no drift).
import {
  assertSafeWorkspaceId,
  gitDataRemoteUrl,
  resolveGitDataHostKeyPin,
} from "@/server/git-data-replication";
import { assertSafeWorktreeId, resolveWorktreeId } from "@/server/worktree-write-lease";
import { GIT_DATA_MAX_DIFFERING_REFS, isFirstSessionStoreMiss, RESCUE_BRANCH_PREFIX } from "@/server/git-data-rescue";
import { parseFlushListing, STORE_WORKTREES_PATTERN, type StoreListing } from "@/server/git-data-flush-refs";
import { classifyGitDataUnavailable, reportGitDataUnavailable } from "@/server/git-data-availability";
import { classifyGitDataPinFault } from "@/server/git-data-pin-fault";
import { gitErrorFacts, gitErrorName } from "@/server/git-error-facts";
import logger from "@/server/logger";

/**
 * Thrown when a git-data access (fetch or push) is refused because the acting
 * user is not a member of the target workspace, or membership could not be
 * confirmed (fail-closed). `not-member` also covers a user who no longer exists
 * and a workspace erased while the save was running (#14696). Distinct type so
 * callers/tests can assert the DENY reason rather than string-matching a
 * generic error.
 */
export class GitDataAuthorizationError extends Error {
  constructor(
    readonly op: "fetch" | "write",
    readonly reason: "not-member" | "indeterminate" | "missing-user",
    message: string,
  ) {
    super(message);
    this.name = "GitDataAuthorizationError";
  }
}

/**
 * Fail-closed membership authorization for shared git-data access.
 *
 * Returns `true` IFF `userId` is a confirmed member of `workspaceId`, verified
 * via the `is_workspace_member` SECURITY DEFINER RPC through a fresh tenant
 * client (the RPC is REVOKE'd from `service_role` and GRANTed to `authenticated`,
 * so it MUST run under the user's own JWT — which is also why this module never
 * imports the service-role client). Every non-affirmative outcome returns `false`
 * (fail-closed) and mirrors telemetry:
 *   - genuine non-member (data === false)  → `warnSilentFallback` (security)
 *   - the user no longer exists             → one warn line, `git-data-user-gone`
 *   - RPC/tenant error or exception         → `reportSilentFallback` (error)
 *   - missing userId                        → `reportSilentFallback` (error)
 *
 * The check is keyed on the EXACT `workspaceId` the caller will use to build the
 * transport URL (no re-derivation — hr-write-boundary-sentinel-sweep-all-write-sites).
 */
export async function authorizeGitDataAccess(params: {
  userId: string | undefined;
  workspaceId: string;
  op: "fetch" | "write";
}): Promise<boolean> {
  return (await checkGitDataMembership(params)) === "member";
}

/** A membership answer: see {@link checkGitDataMembership}. */
export type GitDataMembership = "member" | "non-member" | "indeterminate";

/**
 * Whether another try can help. Only a `jwt_mint`: the hourly limit (`rotation`) does not clear in seconds and
 * `denied_jti` is a revoked session. Not for a user who is gone, and not on GoTrue's per-IP limit: more calls spend what
 * the other users on this server share.
 */
function isRetryableMintFailure(err: unknown): err is RuntimeAuthError {
  return (
    err instanceof RuntimeAuthError &&
    err.cause === "jwt_mint" &&
    err.mintFailure !== "over_request_rate_limit" &&
    err.mintFailure !== "user_gone"
  );
}

/**
 * The membership answer behind {@link authorizeGitDataAccess}, in three states (review A8, CLO F2): `member` (the RPC
 * said true), `non-member` (a DEFINITE answer: the RPC said false, or the user no longer exists) and `indeterminate` (no
 * userId, an RPC error, an answer that is neither true nor false, or a throw). Every non-member and indeterminate answer is reported exactly as
 * the authorization reports it. A caller that must not lose data on a Supabase blip (the backup-pending marker, which
 * decides whether a redeploy keeps the only copy of unsaved work) acts on `non-member` only.
 *
 * (#14696) With `mintRetryDelayMs`, a failed token mint is tried again after each delay, and this function reports only the
 * final answer. Without it (the session-start fetch, the marker re-check) one failure is final. A user who no longer
 * exists is logged, not reported as a refused access.
 */
export async function checkGitDataMembership(params: {
  userId: string | undefined;
  workspaceId: string;
  op: "fetch" | "write";
  /** The wait before the next check after failed check number `check`, or undefined when that failure is final. */
  mintRetryDelayMs?: (check: number) => number | undefined;
}): Promise<GitDataMembership> {
  const { userId, workspaceId, op, mintRetryDelayMs } = params;
  const workspaceIdHash = hashUserId(workspaceId);

  if (!userId) {
    // A push/fetch with no authorizing user is a logic bug once the flag is on
    // (both call sites derive userId from the session). Fail closed + loud.
    reportSilentFallback(
      new Error("git-data access with no authorizing userId"),
      {
        feature: "git-data-authz",
        op: `${op}-deny`,
        extra: { workspaceIdHash, reason: "missing-user" },
        tags: { sec: "true" },
        message:
          "git-data authorization refused — no userId to authorize the " +
          `${op}; refusing to reach the shared store without a member check`,
      },
    );
    return "indeterminate";
  }

  let check = 1;
  try {
    let tenant: Awaited<ReturnType<typeof getFreshTenantClient>>;
    for (; ; check++) {
      try {
        tenant = await getFreshTenantClient(userId);
        break;
      } catch (err) {
        if (!isRetryableMintFailure(err)) throw err;
        const delayMs = mintRetryDelayMs?.(check);
        if (delayMs === undefined) throw err;
        logger.warn(
          {
            feature: "git-data-authz",
            op: "git-data-mint-retry",
            check,
            cause: err.cause,
            mintFailure: err.mintFailure,
            userIdHash: hashUserId(userId),
          },
          "git-data membership check could not mint a token; waiting to check again",
        );
        await new Promise((resolve) => setTimeout(resolve, delayMs));
      }
    }
    const { data, error } = await withRpcDeadline(
      tenant.rpc("is_workspace_member", { p_workspace_id: workspaceId, p_user_id: userId }),
    );

    if (error) {
      reportSilentFallback(error, {
        feature: "git-data-authz",
        op: `${op}-deny`,
        extra: { userId, workspaceIdHash, reason: "indeterminate" },
        tags: { sec: "true" },
        message:
          "git-data membership RPC failed — authorization indeterminate; " +
          "denying (fail-closed)",
      });
      return "indeterminate";
    }

    if (data === true) return "member";
    if (data !== false) {
      // Neither true nor false: the RPC did not answer the question. Indeterminate, never a non-member.
      reportSilentFallback(null, {
        feature: "git-data-authz",
        op: `${op}-deny`,
        extra: { userId, workspaceIdHash, reason: "indeterminate" },
        tags: { sec: "true" },
        message: "git-data membership RPC returned no boolean — authorization indeterminate; denying (fail-closed)",
      });
      return "indeterminate";
    }

    // Genuine cross-tenant attempt: a confirmed non-member. Loud security event
    // (Observability failure_mode: git-data denial {workspace_id_hash, member:false}).
    warnSilentFallback(
      new Error("git-data cross-tenant access denied (non-member)"),
      {
        feature: "git-data-authz",
        op: `${op}-deny`,
        extra: { userId, workspaceIdHash, member: false, reason: "not-member" },
        tags: { sec: "true", cross_tenant: "true" },
        message:
          `git-data ${op} refused — user is not a member of the target ` +
          "workspace (cross-tenant boundary, fail-closed)",
      },
    );
    return "non-member";
  } catch (err) {
    // RuntimeAuthError (JWT mint failed) or any other throw → indeterminate → deny.
    if (!(err instanceof RuntimeAuthError)) {
      // Non-auth throws are unexpected; still fail closed, still mirror.
      reportSilentFallback(err, {
        feature: "git-data-authz",
        op: `${op}-deny`,
        extra: { userId, workspaceIdHash, reason: "indeterminate" },
        tags: { sec: "true" },
        message: "git-data authorization threw — denying (fail-closed)",
      });
      return "indeterminate";
    }
    if (err.mintFailure === "user_gone") {
      logger.warn(
        { feature: "git-data-authz", op: "git-data-user-gone", check, userIdHash: hashUserId(userId) },
        "git-data membership check: the user no longer exists",
      );
      return "non-member";
    }
    reportSilentFallback(err, {
      feature: "git-data-authz",
      op: `${op}-deny`,
      extra: {
        userId,
        workspaceIdHash,
        reason: "indeterminate",
        cause: err.cause,
        mintFailure: err.mintFailure,
        check,
      },
      tags: { sec: "true" },
      message:
        "git-data authorization could not mint a tenant client — denying " +
        "(fail-closed)",
    });
    return "indeterminate";
  }
}

/**
 * The refspecs of the overlay fetch, in ONE place so the real-git tests import the production
 * strings instead of keeping private copies.
 *
 * `negativeRescue` (#11704, CTO F13) is a NEGATIVE refspec: the store's rescue heads
 * (`soleur-store-tip-<hex>`, one more per distinct rescued store tip) are never overlaid into
 * `refs/remotes/git-data/*`; they come back as local branches through the separate, capped
 * {@link gitDataRescueFetchRefspec} fetch instead. Excluding them is NOT a prune: nothing in the
 * store is deleted (a prune here would delete store-only branches). The heads themselves still
 * accumulate in the store (one per distinct rescued store tip); a host-side
 * reaper is deferred and tracked (#11725), so "bounded by the existing gc" does not hold.
 * `soleur-store-tip-` is a RESERVED branch prefix: a user branch with that name is excluded from the
 * overlay too, and at session end it is treated as a rescue head: pushed (non-force) only while its
 * hex names the commit it holds, otherwise kept local.
 * REQUIRES git >= 2.29 (negative refspecs). The node:22-slim Debian git is 2.39, which has them, but
 * the container's git version was NOT measured.
 */
export function gitDataFetchRefspecs(worktreeId: string): { heads: string; negativeRescue: string; tags: string } {
  return {
    heads: `+refs/soleur/worktrees/${worktreeId}/heads/*:refs/remotes/git-data/*`,
    negativeRescue: `^refs/soleur/worktrees/${worktreeId}/heads/${RESCUE_BRANCH_PREFIX}*`,
    tags: `+refs/soleur/worktrees/${worktreeId}/tags/*:refs/tags/*`,
  };
}

/**
 * (#13891 review, CTO D3(b)) The store's rescue heads land as LOCAL `soleur-store-tip-*` branches at a fresh clone, so
 * work the pre-push check or an earlier overlay set aside stays visible to the user and the agent in every later session.
 * Non-force (`+` absent): on a fresh clone no such local branch exists, and an existing one is never overwritten. A
 * SEPARATE fetch from the overlay's, because a negative refspec applies to a whole fetch command.
 */
export function gitDataRescueFetchRefspec(worktreeId: string): string {
  return `refs/soleur/worktrees/${worktreeId}/heads/${RESCUE_BRANCH_PREFIX}*:refs/heads/${RESCUE_BRANCH_PREFIX}*`;
}

/**
 * The second, best-effort fetch of {@link gitDataRescueFetchRefspec}. Never throws: a failure is reported and the clone
 * stands (the heads stay in the store; the pre-push check never deletes a store head).
 */
async function fetchRescueHeads(args: {
  userId: string;
  worktreeId: string;
  workspacePath: string;
  remoteUrl: string;
  transportKey: string;
  hostKeyPin: string;
}): Promise<boolean> {
  // true = every rescue head is local (fetched, or the store holds none); false = the caller keeps overlay-pending,
  // and this function has already paged, so the card's "We've been alerted" holds (review B3/F2).
  const { userId, worktreeId, workspacePath, remoteUrl, transportKey, hostKeyPin } = args;
  const storePattern = `refs/soleur/worktrees/${worktreeId}/heads/${RESCUE_BRANCH_PREFIX}*`;
  try {
    const listing = String(
      await gitWithPrivateKeyAuth(["ls-remote", remoteUrl, storePattern], transportKey, hostKeyPin, {
        cwd: workspacePath,
        timeout: 60_000,
      }),
    );
    const count = listing.split("\n").filter((l) => l.includes(`\trefs/soleur/worktrees/${worktreeId}/heads/`)).length;
    if (count === 0) return true;
    if (count > GIT_DATA_MAX_DIFFERING_REFS) {
      // Counts and the page's own `user_id_hash` tag only. The page's reason is `other`; this line names the cause
      // and the tester for the runbook's companion query (this tester's storage is up: no outage message).
      logger.warn(
        {
          op: "git-data-rescue-heads-over-cap",
          count,
          max: GIT_DATA_MAX_DIFFERING_REFS,
          user_id_hash: hashUserIdForSentryTag(userId),
        },
        "git-data rescue heads over cap: none fetched at the fresh clone",
      );
      reportGitDataUnavailable({ reason: "other", phase: "session_start", userId });
      return false;
    }
    await gitWithPrivateKeyAuth(
      ["fetch", "--update-shallow", "--no-tags", remoteUrl, gitDataRescueFetchRefspec(worktreeId)],
      transportKey,
      hostKeyPin,
      { cwd: workspacePath, timeout: 60_000 },
    );
    return true;
  } catch (err) {
    // MESSAGE PATH (#8629), path-free: the transport's error embeds its argv (the store URL names the workspace id,
    // === auth.users.id, and the refspec the user's namespace), which no scrubber removes.
    reportSilentFallback(null, {
      feature: "git-data-client",
      op: "git-data-rescue-heads-fetch",
      message: "git-data rescue heads fetch failed at the fresh clone; the clone stands",
      extra: { userIdHash: hashUserId(userId), errName: gitErrorName(err), ...gitErrorFacts(err) },
    });
    if (classifyGitDataPinFault(err, "git") === null) {
      reportGitDataUnavailable({
        reason: classifyGitDataUnavailable(err, "git") ?? "other",
        phase: "session_start",
        userId,
      });
    }
    return false;
  }
}

interface StoreFetchParams {
  userId: string;
  workspaceId: string;
  worktreeId: string;
  workspacePath: string;
}

/** The checks in front of every fetch of a user's saved work: ids, membership, transport key, address, host pin. Throws. */
async function authorizedStoreAccess(params: StoreFetchParams): Promise<{ transportKey: string; remoteUrl: string; hostKeyPin: string }> {
  const { userId, workspaceId, worktreeId } = params;
  assertSafeWorkspaceId(workspaceId);
  assertSafeWorktreeId(worktreeId);

  // Three answers: the caller shows the card when nobody answered, and not to a confirmed non-member (#15006).
  const membership = await checkGitDataMembership({ userId, workspaceId, op: "fetch" });
  if (membership !== "member") {
    throw new GitDataAuthorizationError(
      "fetch",
      membership === "indeterminate" ? "indeterminate" : "not-member",
      `git-data fetch refused for workspace ${workspaceId} (membership denied)`,
    );
  }

  const transportKey = readGitDataKeyEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY");
  if (!transportKey) {
    throw new Error(
      "git-data: GIT_TRANSPORT_SSH_PRIVATE_KEY is unset — cannot fetch from the " +
        "git-data host. It is delivered to the container from Doppler prd.",
    );
  }

  // Fetch by the EXPLICIT URL built from the AUTHORIZED workspaceId — NOT the
  // named `git-data` remote resolved from `workspacePath`'s local config. This
  // binds the transport target to the exact workspaceId membership just authorized
  // (mirror of the write path's inline `ensureGitDataRemote(workspacePath,
  // workspaceId)`): a clone whose local `git-data` remote pointed at a DIFFERENT
  // workspace could otherwise pull tenant-B objects while authz passed for tenant-A.
  const remoteUrl = gitDataRemoteUrl(workspaceId);
  // (#7226, #5914) Guard before the transport: an absent or malformed pin throws here,
  // whatever the store flag says, into the caller's existing failure report
  // (ensure-workspace-repo's fail-soft overlay), and nothing is fetched unpinned.
  const hostKeyPin = resolveGitDataHostKeyPin();
  return { transportKey, remoteUrl, hostKeyPin };
}

const FRESH_FETCH_TIMEOUT_MS = 60_000;
/** A session waits for this one, so it is shorter; still longer than ssh needs to give up on a dead host (git-auth.ts). */
const LIVE_FETCH_TIMEOUT_MS = 25_000;

/**
 * Authorized fetch of a workspace's per-user worktree namespace from the shared
 * git-data store into `destPath`'s local `refs/heads/*` (the reverse of the
 * git-data-replication.ts write refspec: the write pushes local `refs/heads/*` →
 * `refs/soleur/worktrees/<worktreeId>/heads/*`, so the read maps that namespace
 * back). Membership is authorized FIRST (fail-closed); on a DENY nothing touches
 * the transport and a {@link GitDataAuthorizationError} is thrown. NO-OP (returns
 * without fetching) at flag-off — the whole read side is dark until the 3.D flip.
 *
 * `destPath` must already be a git work tree with a configured `git-data` remote
 * (see `ensureGitDataRemote`). Retains `origin`→GitHub untouched — GitHub stays
 * the canonical rehydration source (ADR-068 §1; never orphan).
 *
 * Then a SEPARATE best-effort fetch brings the store's `soleur-store-tip-*` rescue heads back as LOCAL branches
 * (review D3(b), {@link gitDataRescueFetchRefspec}); above {@link GIT_DATA_MAX_DIFFERING_REFS} none is fetched and the
 * operator is paged. It never throws.
 *
 * PRECONDITION (3.D, CTO ruling): FRESH-GRAFT-ONLY — do NOT call on a live worktree.
 * The fetch lands worktree heads in remote-tracking `refs/remotes/git-data/*` (never
 * a local branch), but the `+…tags/*:refs/tags/*` force-fetch would clobber a
 * local-only tag on a live tree. The sole caller wires this on the fresh-clone path
 * (ensure-workspace-repo, past the `isValidGitWorkTree` early-return), where by
 * construction no local-only refs exist. git-data ⊇ GitHub origin in committed-ref
 * completeness (syncPush only auto-commits `knowledge-base/**` + reroutes protected
 * pushes to a PR branch; replicateToGitData pushes every local head and tag that differs
 * from the store, each under its own `--force-with-lease`, and keeps a store tip it would
 * replace on a rescue branch first), so rehydration = clone(GitHub) → overlay(git-data).
 */
export async function fetchFromGitData(params: StoreFetchParams): Promise<boolean> {
  if (!isGitDataStoreEnabled()) return true;
  const { userId, worktreeId, workspacePath } = params;
  const { transportKey, remoteUrl, hostKeyPin } = await authorizedStoreAccess(params);

  // Map this user's OWN namespace into REMOTE-TRACKING refs (`refs/remotes/git-data/*`),
  // NOT local `refs/heads/*` (3.D, CTO ruling). A `+…:refs/heads/*` force-fetch would
  // target the destination clone's CHECKED-OUT branch — which git refuses, or under
  // force discards local-only commits (silent user-data loss). Landing in a
  // remote-tracking namespace is one git can never refuse and can never overwrite a
  // live branch; the fresh-graft caller (ensure-workspace-repo) then does a guarded
  // `reset --hard refs/remotes/git-data/<primary>` to overlay the latest tip. Tags
  // keep `refs/tags/*` — safe ONLY because this is a fresh-graft-only call (see the
  // precondition in the doc comment above; a live worktree could hold local-only tags).
  // Store tips are not ancestry-checked here: the fence's lease generation orders writers, the
  // write side is a per-ref `--force-with-lease` push whose pre-push check rescues any store tip it
  // would replace, and the fresh-graft caller's ancestry gate decides whether to adopt the tip.
  // Cross-user visibility is a separate explicit fetch of the peer namespace (ADR-068 D0-ref), not
  // this call.
  const fetchRefspecs = gitDataFetchRefspecs(worktreeId);
  // A `url.<base>.insteadOf` in the workspace config could rewrite the explicit URL to another tenant's repository on the
  // same host and pull its objects here: refuse before the transport (preflight, not a structural control).
  assertNoUrlRewrite(workspacePath);
  await gitWithPrivateKeyAuth(
    [
      "fetch",
      // (#8211 fix-forward 2) The workspace clone is always `--depth 1`, and the
      // store itself is shallow once it accepts shallow pushes
      // (receive.shallowUpdate): a pack cut at the store's boundary carries
      // objects that need new shallow roots, which `git fetch` refuses by
      // default (`shallow roots are not allowed to be updated` — quietly, with
      // no ref landed). `--update-shallow` updates .git/shallow and accepts such
      // refs; on a non-shallow or boundary-agnostic fetch it is inert.
      "--update-shallow",
      remoteUrl,
      fetchRefspecs.heads,
      fetchRefspecs.negativeRescue,
      fetchRefspecs.tags,
    ],
    transportKey,
    hostKeyPin,
    { cwd: workspacePath, timeout: FRESH_FETCH_TIMEOUT_MS },
  );
  // true when every store rescue head is local; false keeps the caller's overlay-pending marker (already paged)
  return fetchRescueHeads({ userId, worktreeId, workspacePath, remoteUrl, transportKey, hostKeyPin });
}

/**
 * The same authorized fetch for a copy that is in use (#15006): the user's saved heads into `refs/remotes/git-data/*`, and nothing
 * else in the copy changes. {@link fetchFromGitData} must not run there. What differs, and why:
 *
 * - `--no-tags` and no tag refspec: a tag that exists only here would be replaced.
 * - no rescue heads: a rescue branch that was merged and deleted would come back.
 * - `--prune`: in a shared workspace, another member's fetch leaves their heads under the same names. A stale one must not be
 *   taken for this user's.
 * - `--no-auto-maintenance`: maintenance can expire the reflog that shows what the user undid.
 * - `--no-write-fetch-head`: the user's own `git pull` reads that file.
 * - no fetch from a promisor remote, and the config guard does not block the event loop.
 *
 * `signal` ends the call early; the membership check is not interrupted, but nothing is sent to the store after it.
 */
export async function fetchStoreHeads(params: StoreFetchParams, signal?: AbortSignal): Promise<void> {
  const { worktreeId, workspacePath } = params;
  const { transportKey, remoteUrl, hostKeyPin } = await authorizedStoreAccess(params);
  const { heads, negativeRescue } = gitDataFetchRefspecs(worktreeId);
  await assertNoUrlRewriteAsync(workspacePath);
  signal?.throwIfAborted(); // execFile starts the child even when the signal has already fired
  await gitWithPrivateKeyAuth(
    [
      "fetch",
      "--update-shallow",
      "--prune",
      "--no-tags",
      "--no-recurse-submodules",
      "--no-auto-maintenance",
      "--no-write-fetch-head",
      remoteUrl,
      heads,
      negativeRescue,
    ],
    transportKey,
    hostKeyPin,
    { cwd: workspacePath, timeout: LIVE_FETCH_TIMEOUT_MS, signal, noLazyFetch: true },
  );
}

/**
 * The refspec of the DSAR export fetch (#13366; CLO ruling of 2026-12-02 on co-members): the SUBJECT'S OWN worktree
 * namespace only, `refs/soleur/worktrees/<subject user id>/heads/*` (the worktree id IS the user id,
 * `resolveWorktreeId`), the `soleur-store-tip-*` rescue heads included (an Art. 15/20 export wants every saved tip,
 * unlike the overlay's `negativeRescue`). A co-member's namespace is never named, so none of its refs or objects is
 * fetched. Tags are not fetched (`--no-tags`, and no tag refspec). The tips land under `refs/export/<worktree>/heads/*`.
 */
export function exportFetchRefspec(worktreeId: string): string {
  assertSafeWorktreeId(worktreeId);
  return `+refs/soleur/worktrees/${worktreeId}/heads/*:refs/export/${worktreeId}/heads/*`;
}

/**
 * Bound of the export fetch (one attempt; the caller retries a transient failure up to 3 times). Larger than the
 * overlay fetch's 60 s because the export takes every saved tip of the subject's namespace at once, rescue heads
 * included, and runs in a background job, not on a session start.
 */
export const EXPORT_FETCH_TIMEOUT_MS = 120_000;

export type ExportFetchResult = { status: "fetched" } | { status: "store_disabled" };

/**
 * Create a fresh, empty, non-bare repository at `destDir` without running `git init`: an inert minimal layout
 * (`HEAD`, `config`, `objects/`, `refs/`). No template directory is copied (so no hook can ride in), and no host git
 * exec site is added for a one-shot directory the server itself creates. `destDir` must not exist yet.
 */
export function initExportRepo(destDir: string): void {
  mkdirSync(destDir, { mode: 0o700 });
  const gitDir = join(destDir, ".git");
  mkdirSync(gitDir, { mode: 0o700 });
  for (const d of ["objects", "refs", join("refs", "heads"), join("refs", "tags")]) {
    mkdirSync(join(gitDir, d), { mode: 0o700 });
  }
  writeFileSync(join(gitDir, "HEAD"), "ref: refs/heads/main\n", { mode: 0o600 });
  writeFileSync(
    join(gitDir, "config"),
    "[core]\n\trepositoryformatversion = 0\n\tfilemode = true\n\tbare = false\n",
    { mode: 0o600 },
  );
}

/**
 * Authorized fetch of the subject's OWN worktree namespace of `workspaceId` from the git-data store into a fresh
 * repository at `destDir`, for the DSAR export (#13366, plan Phase 4, architecture P1-1; X1, CLO co-member ruling).
 * `fetchFromGitData` cannot be reused: it maps into remote-tracking refs and excludes the rescue tips.
 *
 * Same boundary as `fetchFromGitData`: the store flag first, the workspace id shape, the membership check on the
 * subject's own `userId` (fail-closed, {@link GitDataAuthorizationError}), the transport key, the host-key pin, the
 * explicit URL built from the authorized id, and the url-rewrite preflight on `destDir` (which is created here, so the
 * preflight reads a real git config). Unlike `fetchFromGitData`, a disabled store is a distinct RESULT, not a silent
 * return, so the export can tell "no store on this host" apart from "fetched nothing". `signal` (the export job's)
 * kills the fetch when the job is aborted.
 */
export async function fetchWorkspaceForExport(params: {
  userId: string;
  workspaceId: string;
  destDir: string;
  signal?: AbortSignal;
}): Promise<ExportFetchResult> {
  if (!isGitDataStoreEnabled()) return { status: "store_disabled" };
  const { userId, workspaceId, destDir, signal } = params;
  assertSafeWorkspaceId(workspaceId);
  const refspec = exportFetchRefspec(resolveWorktreeId(userId));

  const authorized = await authorizeGitDataAccess({ userId, workspaceId, op: "fetch" });
  if (!authorized) {
    throw new GitDataAuthorizationError(
      "fetch",
      "not-member",
      "git-data export fetch refused (membership denied)",
    );
  }

  const transportKey = readGitDataKeyEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY");
  if (!transportKey) {
    throw new Error(
      "git-data: GIT_TRANSPORT_SSH_PRIVATE_KEY is unset — cannot fetch from the " +
        "git-data host. It is delivered to the container from Doppler prd.",
    );
  }
  const remoteUrl = gitDataRemoteUrl(workspaceId);
  const hostKeyPin = resolveGitDataHostKeyPin();

  initExportRepo(destDir);
  assertNoUrlRewrite(destDir);
  await gitWithPrivateKeyAuth(
    // `--update-shallow`: the store is shallow (see fetchFromGitData). `--no-tags`: only the namespace refspec lands.
    ["fetch", "--update-shallow", "--no-tags", remoteUrl, refspec],
    transportKey,
    hostKeyPin,
    // gitWithPrivateKeyAuth spreads its options into `execFile`, which honours `signal` (the child is killed on
    // abort). A unit test (dsar-workspace-source.test.ts, X3) asserts the signal reaches gitWithPrivateKeyAuth (mocked
    // there); the hand-off from it to `execFile` rests on that spread and is not asserted.
    { cwd: destDir, timeout: EXPORT_FETCH_TIMEOUT_MS, signal },
  );
  return { status: "fetched" };
}

const STORE_LISTING_TIMEOUT_MS = 60_000;

/**
 * Every ref the store holds for one workspace, read fresh, for the unflushed-work count (ADR-358). It acts for the host and not
 * for a user, so there is no membership check: names and shas only, nothing is fetched, and the caller logs neither.
 * `absent` is the store's own answer that it has no such repository. Any other failure is `failed`, and never an empty listing;
 * it is retried once, unless the pinned host identity is at fault. It is reported without the `pin_fault` tag, which pages: the
 * boot and push paths own that page.
 */
export async function listGitDataStore(workspaceId: string): Promise<StoreListing> {
  const failed = (cause: string, reason: "store_unreadable" | "store_pin_fault" = "store_unreadable"): StoreListing => {
    // MESSAGE PATH, path-free (#8629): the transport's error embeds the store URL, which names the workspace.
    reportSilentFallback(null, {
      feature: "git-data-client",
      op: "worktree-flush-store-listing",
      message: "git-data store listing failed",
      extra: { reason, cause },
    });
    return { kind: "failed", reason };
  };
  if (!isGitDataStoreEnabled()) return failed("store_disabled");
  const remoteUrl = gitDataRemoteUrl(workspaceId);
  const transportKey = readGitDataKeyEnv("GIT_TRANSPORT_SSH_PRIVATE_KEY");
  if (!transportKey) return failed("transport_key_absent");
  for (let attempt = 1; ; attempt++) {
    try {
      const out = await gitWithPrivateKeyAuth(["ls-remote", remoteUrl, STORE_WORKTREES_PATTERN], transportKey, resolveGitDataHostKeyPin(), {
        timeout: STORE_LISTING_TIMEOUT_MS,
      });
      return { kind: "listed", refs: parseFlushListing(out.toString("utf8")) };
    } catch (err) {
      if (isFirstSessionStoreMiss(err)) return { kind: "absent" };
      const pinFault = classifyGitDataPinFault(err, "git");
      if (pinFault !== null) return failed(pinFault, "store_pin_fault");
      if (attempt === 2) return failed(classifyGitDataUnavailable(err, "git") ?? gitErrorName(err));
    }
  }
}
