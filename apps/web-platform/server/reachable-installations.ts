import {
  awaitWithSignal,
  findInstallationForLoginDetailed,
  findRepoInstallation,
  checkCallerRepoWriteAccess,
  generateInstallationToken,
  probeOrgMembership,
} from "@/server/github-app";
import { reportSilentFallback } from "@/server/observability";
import { COVERED_PROBE_STAGE } from "@/server/covered-probe";
import {
  resolveGithubLoginForUser,
  type GithubLoginForUserResult,
} from "@/server/github-login";
import type { AppKind } from "@/server/github/app-private-key";
import { assertCustomerInstallationBound } from "@/server/github/customer-bindings";
import { isInstallationBindingRefusalError } from "@/server/github/installation-errors";
import { assertOpsInstallationAllowed } from "@/server/github/ops-bindings";

/** One deadline shared by every GitHub check of a single binding check (#14374). */
export const BINDING_AUTHORITY_DEADLINE_MS = 20_000;

interface ServiceClientLike {
  from: (table: string) => unknown; // PostgREST chain
}

type BindingAuthorityServiceLike = Parameters<typeof resolveGithubLoginForUser>[0];

/**
 * Membership-only installation ids for a user (branch (b) of ReachableSet).
 * Binding authority checks need only workspace-membership installs — never the
 * per-org `findInstallationForLoginDetailed` scan — because the resolver
 * checks personal and org reachability directly on the installation GitHub
 * names for the repository.
 */
export type MembershipInstallationSet = {
  membershipIds: number[];
  membershipDegraded: boolean;
};

/**
 * The installation ids a user can legitimately reach, with the faults that
 * could have made the set incomplete.
 *
 * Sources (unioned, de-duplicated into `ids`):
 *   (a) Personal/login-matched install — findInstallationForLoginDetailed.
 *       Covers the user's own account install AND org installs where GitHub
 *       reports the user as an org member.
 *   (b) Workspace-membership installs (`membershipIds`) — every
 *       github_installation_id carried by a workspace the user is a
 *       workspace_members member of (ADR-044).
 *
 * `membershipDegraded` — the workspace_members read failed (DB fault).
 * `loginLookupDegraded` — the login lookup reported (or threw on) a GitHub
 * fault, so an empty (a) is not a clean "no install".
 *
 * SECURITY: the membership read is service-role and scoped by an explicit
 * `.eq("user_id", userId)` filter, so it only returns installs for workspaces
 * THIS user belongs to. The login source is GitHub-authoritative.
 */
export type ReachableSet = {
  ids: number[];
  membershipIds: number[];
  membershipDegraded: boolean;
  loginLookupDegraded: boolean;
};

/**
 * Enumerates workspace-membership installation IDs for `userId` (customer App
 * only; `ops` returns an empty set). Never scans GitHub org memberships by
 * login, keeping binding-authority checks free of per-org GitHub scans.
 */
export async function resolveMembershipInstallationIdsDetailed(
  kind: AppKind,
  service: ServiceClientLike,
  userId: string,
  opts?: { quiet?: boolean },
): Promise<MembershipInstallationSet> {
  const quiet = opts?.quiet === true;
  const membershipIds = new Set<number>();
  let membershipDegraded = false;

  // Workspace-membership installs (service-role, user-scoped; customer App only —
  // workspaces.github_installation_id stores customer App bindings, never ops installs)
  switch (kind) {
    case "customer": {
      type MembershipChain = {
        select: (cols: string) => {
          eq: (
            col: string,
            val: string,
          ) => Promise<{ data: unknown[] | null; error: unknown }>;
        };
      };
      try {
        const { data, error } = await (
          service.from("workspace_members") as MembershipChain
        )
          .select("workspaces!inner(github_installation_id)")
          .eq("user_id", userId);
        if (error) {
          membershipDegraded = true;
          if (!quiet) {
            reportSilentFallback(null, {
              feature: "reachable-installations",
              op: "membership-installs",
              extra: { userId },
              message: "workspace_members install enumeration failed",
            });
          }
        } else {
          for (const row of data ?? []) {
            // PostgREST embed may be object or array depending on cardinality
            const ws = (row as { workspaces: unknown }).workspaces;
            const list = Array.isArray(ws) ? ws : ws ? [ws] : [];
            for (const w of list) {
              const id = (w as { github_installation_id: number | null })
                .github_installation_id;
              if (typeof id === "number" && id > 0) membershipIds.add(id);
            }
          }
        }
      } catch (err) {
        membershipDegraded = true;
        if (!quiet) {
          reportSilentFallback(null, {
            feature: "reachable-installations",
            op: "membership-installs",
            extra: { userId, errName: err instanceof Error ? err.name : undefined },
            message: "workspace_members install enumeration threw",
          });
        }
      }
      break;
    }
    case "ops":
      break;
    default: {
      const unreachable: never = kind;
      return unreachable;
    }
  }

  return {
    membershipIds: [...membershipIds],
    membershipDegraded,
  };
}

export async function resolveReachableInstallationIdsDetailed(
  kind: AppKind,
  service: ServiceClientLike,
  userId: string,
  login: string | null,
  signal?: AbortSignal,
): Promise<ReachableSet> {
  const ids = new Set<number>();
  let loginLookupDegraded = false;

  // Run the login-matched GitHub scan and workspace-membership DB read concurrently.
  const loginTask = login
    ? findInstallationForLoginDetailed(kind, login, signal).catch((err) => {
        loginLookupDegraded = true;
        reportSilentFallback(null, {
          feature: "reachable-installations",
          op: "login-install",
          extra: { userId, errName: err instanceof Error ? err.name : undefined },
          message:
            "findInstallationForLoginDetailed failed during reachable-install resolution",
        });
        return null;
      })
    : Promise.resolve(null);

  const [found, { membershipIds, membershipDegraded }] = await Promise.all([
    loginTask,
    resolveMembershipInstallationIdsDetailed(kind, service, userId),
  ]);

  if (found) {
    if (found.installationId) ids.add(found.installationId);
    if (found.degraded) loginLookupDegraded = true;
  }

  for (const id of membershipIds) ids.add(id);
  return {
    ids: [...ids],
    membershipIds,
    membershipDegraded,
    loginLookupDegraded,
  };
}

/**
 * The reachable installation ids as a plain list, for the repo-listing routes
 * (listing binds nothing). Faults degrade to a smaller list, as before.
 * Returns a deduped number[] (may be empty -> caller surfaces "not installed").
 */
export async function resolveReachableInstallationIds(
  kind: AppKind,
  service: ServiceClientLike,
  userId: string,
  githubLogin: string | null,
): Promise<number[]> {
  return (
    await resolveReachableInstallationIdsDetailed(kind, service, userId, githubLogin)
  ).ids;
}

export type IndeterminateStage =
  | "membership-degraded"
  | "lookup"
  | typeof COVERED_PROBE_STAGE
  | "write-check"
  | "deadline";


export type OwningInstallationOutcome =
  | { outcome: "owned"; installId: number }
  | { outcome: "installation-not-bound" }
  | { outcome: "no-write" }
  | { outcome: "not-visible" }
  | { outcome: "indeterminate"; stage: IndeterminateStage };

type Reachability = "reachable" | "not-reachable" | "fault";

/**
 * Is the installation GitHub named for the repository reachable by the caller
 * on its own terms? Workspace membership, the caller's own personal account
 * (case-insensitive login match), or a confirmed membership of its org.
 */
async function checkFoundInstallationReachable(
  kind: AppKind,
  reachable: MembershipInstallationSet,
  found: { installationId: number; account: { login: string; type: string } },
  callerLogin: string,
  signal?: AbortSignal,
  quiet?: boolean,
): Promise<Reachability> {
  if (reachable.membershipIds.includes(found.installationId)) return "reachable";
  const { account } = found;
  if (account.type === "User") {
    return account.login.toLowerCase() === callerLogin.toLowerCase()
      ? "reachable"
      : "not-reachable";
  }
  if (account.type !== "Organization") return "not-reachable";
  let token: string;
  try {
    token = await generateInstallationToken(kind, found.installationId, {
      signal,
      ...(quiet ? { quiet: true } : {}),
    });
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) throw err;
    return "fault";
  }
  try {
    const outcome = await probeOrgMembership(account.login, callerLogin, token, signal);
    switch (outcome) {
      case "member":
        return "reachable";
      case "not-member":
        return "not-reachable";
      case "indeterminate":
        return "fault";
      default: {
        const unreachable: never = outcome;
        return unreachable;
      }
    }
  } catch {
    return "fault";
  }
}

/**
 * The single authority for binding a repository to a workspace (authorization
 * hardening on the repo-setup path). `owned` only when all hold:
 *   - GitHub names the App installation covering `owner/repo`;
 *   - that installation is not suspended;
 *   - the caller can reach it (workspace membership, their personal account,
 *     or a confirmed member of its org);
 *   - the caller's GitHub account has `admin` or `write` on the repository.
 *
 * Steps, in order:
 *   1. `membershipDegraded` → indeterminate/membership-degraded, before any
 *      GitHub request (so the answer does not depend on which repository was asked).
 *   2. findRepoInstallation: not-found or suspended → not-visible;
 *      indeterminate → indeterminate/lookup.
 *   3. reachability of the FOUND installation: not reachable → not-visible;
 *      a probe or mint fault, or a deadline abort during the probe →
 *      indeterminate/covered-probe (refused like not-visible by the routes,
 *      transient for the cron and the re-check script).
 *   4. checkCallerRepoWriteAccess with the found id: write → owned;
 *      no-write → no-write; indeterminate → indeterminate/write-check.
 *   5. an aborted `signal` at any other step → indeterminate/deadline.
 *
 * The id returned in `owned` is the found installation's id — the id that was
 * authorized — never another id from the reachable set.
 */
export async function resolveOwningInstallationForRepoDetailed(kind: AppKind, args: {
  reachable: MembershipInstallationSet;
  owner: string;
  repo: string;
  callerLogin: string;
  signal?: AbortSignal;
  quiet?: boolean;
}): Promise<OwningInstallationOutcome> {
  const { reachable, owner, repo, callerLogin, signal, quiet } = args;
  const deadline: OwningInstallationOutcome = { outcome: "indeterminate", stage: "deadline" };

  if (reachable.membershipDegraded) {
    return { outcome: "indeterminate", stage: "membership-degraded" };
  }
  if (signal?.aborted) return deadline;

  const lookup = await findRepoInstallation(kind, { owner, repo, signal, quiet });
  if (signal?.aborted) return deadline;
  switch (lookup.status) {
    case "not-found":
      return { outcome: "not-visible" };
    case "indeterminate":
      return { outcome: "indeterminate", stage: "lookup" };
    case "found":
      break;
    default: {
      const unreachable: never = lookup;
      return unreachable;
    }
  }
  if (lookup.suspended) return { outcome: "not-visible" };
  try {
    switch (kind) {
      case "customer":
        await awaitWithSignal(
          assertCustomerInstallationBound(lookup.installationId),
          signal,
        );
        break;
      case "ops":
        await awaitWithSignal(
          assertOpsInstallationAllowed(lookup.installationId),
          signal,
        );
        break;
      default: {
        const unreachable: never = kind;
        return unreachable;
      }
    }
  } catch (err) {
    if (signal?.aborted) return deadline;
    if (isInstallationBindingRefusalError(err)) {
      return { outcome: "installation-not-bound" };
    }
    throw err;
  }
  if (signal?.aborted) return deadline;

  let reach: Awaited<ReturnType<typeof checkFoundInstallationReachable>>;
  try {
    reach = await checkFoundInstallationReachable(kind, reachable, lookup, callerLogin, signal, quiet);
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) return { outcome: "installation-not-bound" };
    throw err;
  }
  switch (reach) {
    case "reachable":
      if (signal?.aborted) return deadline;
      break;
    case "not-reachable":
      return { outcome: "not-visible" };
    case "fault":
      // A fault or a deadline abort inside the probe. Never `deadline`: that
      // would answer a covered repo differently from an uncovered one.
      return { outcome: "indeterminate", stage: COVERED_PROBE_STAGE };
    default: {
      const unreachable: never = reach;
      return unreachable;
    }
  }

  let write: Awaited<ReturnType<typeof checkCallerRepoWriteAccess>>;
  try {
    write = await checkCallerRepoWriteAccess(kind, {
      installationId: lookup.installationId,
      owner,
      repo,
      login: callerLogin,
      signal,
      quiet,
    });
  } catch (err) {
    if (isInstallationBindingRefusalError(err)) return { outcome: "installation-not-bound" };
    throw err;
  }
  if (signal?.aborted) return deadline;
  switch (write) {
    case "write":
      return { outcome: "owned", installId: lookup.installationId };
    case "no-write":
      return { outcome: "no-write" };
    case "indeterminate":
      return { outcome: "indeterminate", stage: "write-check" };
    default: {
      const unreachable: never = write;
      return unreachable;
    }
  }
}

/**
 * Closed outcome union for the shared binding-authority sequence (#14374).
 * Preserves `indeterminate/covered-probe` so caller-facing routes collapse it
 * to uniform 403 while non-caller consumers (cron backfill, re-check script)
 * treat it as transient.
 */
export type BindingAuthorityOutcome =
  | OwningInstallationOutcome
  | { outcome: "identity-required" }
  | { outcome: "identity-unavailable" };

/**
 * Single binding-authority helper shared across setup,
 * decideInstallationWriteForWorkspace, cron-workspace-sync-health, and
 * recheck-repo-bindings (#14374). Resolves caller identity (unless pre-resolved),
 * reads only workspace-membership installation ids (no per-org login scan),
 * and runs resolveOwningInstallationForRepoDetailed on one shared deadline.
 */
export async function checkBindingAuthority(
  kind: AppKind,
  args: {
    service: BindingAuthorityServiceLike;
    userId: string;
    owner: string;
    repo: string;
    feature: string;
    identity?: GithubLoginForUserResult;
    signal?: AbortSignal;
    quiet?: boolean;
  },
): Promise<BindingAuthorityOutcome> {
  const { service, userId, owner, repo, feature, quiet } = args;
  const deadline = args.signal ?? AbortSignal.timeout(BINDING_AUTHORITY_DEADLINE_MS);
  if (deadline.aborted) return { outcome: "indeterminate", stage: "deadline" };

  let identity: GithubLoginForUserResult;
  if (args.identity) {
    identity = args.identity;
  } else {
    try {
      identity = await awaitWithSignal(
        resolveGithubLoginForUser(service, userId, feature, { quiet }),
        deadline,
      );
    } catch (err) {
      if (deadline.aborted) return { outcome: "indeterminate", stage: "deadline" };
      throw err;
    }
  }
  if (!identity.ok) return { outcome: "identity-unavailable" };
  if (!identity.login) return { outcome: "identity-required" };
  if (deadline.aborted) return { outcome: "indeterminate", stage: "deadline" };

  let membership: MembershipInstallationSet;
  try {
    membership = await awaitWithSignal(
      resolveMembershipInstallationIdsDetailed(kind, service, userId, { quiet }),
      deadline,
    );
  } catch (err) {
    if (deadline.aborted) return { outcome: "indeterminate", stage: "deadline" };
    throw err;
  }
  if (deadline.aborted) return { outcome: "indeterminate", stage: "deadline" };

  return resolveOwningInstallationForRepoDetailed(kind, {
    reachable: membership,
    owner: owner.toLowerCase(),
    repo: repo.toLowerCase(),
    callerLogin: identity.login,
    signal: deadline,
    quiet,
  });
}
