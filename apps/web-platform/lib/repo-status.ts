/**
 * Single source of truth for the `needsReconnect` signal (#4712).
 *
 * The #4706 incident froze a Knowledge Base for ~5 weeks: the workspace had
 * `repo_status='ready'` but `github_installation_id IS NULL`, so the push
 * webhook reconcile (which selects by `github_installation_id`) never matched
 * it — silent staleness with no in-product signal. This predicate is the
 * deterministic flag both derivation sites (`/api/kb/tree` + `settings/page`)
 * import. Do NOT re-derive it inline anywhere — selector divergence is the
 * incident's own bug class.
 */
export function repoNeedsReconnect(
  repoStatus: string | null,
  installationId: number | bigint | null | undefined,
): boolean {
  // Loose `== null` is intentional: matches null OR undefined (the SELECT may
  // return either). The rest of the codebase is `===`; this is the exception.
  return repoStatus === "ready" && installationId == null;
}

/**
 * Capability-aware reconnect signal (#4712 follow-up).
 *
 * `repoNeedsReconnect` above reads ONLY `users.github_installation_id`, but for
 * an org-owned / workspace-shared install (the ADR-044 membership case) that
 * column is NULL *by design* — `detect-installation` never writes it, yet sync
 * resumes via the workspace-scoped credential (`resolve_workspace_installation_id`
 * RPC). The pure predicate therefore reports `needsReconnect=true` forever even
 * though syncing works, leaving the orange banner stuck on after a successful
 * reconnect. This resolver reads the SAME sync-capability signal the manual sync
 * path uses — the membership-checked `resolve_workspace_installation_id` RPC via
 * `resolveInstallationId`. (#5005: `app/api/kb/sync/route.ts` now resolves it
 * through `resolveActiveWorkspaceRepoMeta`, which calls the same RPC keyed to the
 * caller's active workspace id; this predicate self-derives the active id via the
 * single-arg `resolveInstallationId(userId)` below.) So the banner reflects true
 * capability.
 *
 * Short-circuits before the RPC on the common paths (non-ready status, or a
 * personal install already on the user column) so only the `ready + NULL user
 * column` cohort pays the extra workspace-credential read.
 *
 * Fail toward the alarm: resolveInstallationId converts the expected failure
 * modes (non-member, no install, RPC error, tenant-auth error) to `null`
 * itself (all Sentry-mirrored), and `null` keeps `needsReconnect=true` so the
 * genuine #4706 silent freeze still surfaces the banner. A truly unexpected
 * (non-RuntimeAuthError) throw propagates and fails loud — matching the
 * `kb/sync` precedent rather than being swallowed to `false`. Do NOT add a
 * catch that returns `false`.
 */
export async function resolveNeedsReconnect(
  repoStatus: string | null,
  userInstallationId: number | bigint | null | undefined,
  userId: string,
): Promise<boolean> {
  // Cheap paths first — no RPC round-trip on non-ready or personal-install rows.
  if (repoStatus !== "ready") return false;
  if (userInstallationId != null) return false;

  // ready + NULL user column: only NOW resolve the workspace-scoped credential.
  // Dynamic import mirrors the kb/sync precedent and keeps the server-only
  // Supabase deps out of any eager import graph of this lib module.
  const { resolveInstallationId } = await import(
    "@/server/resolve-installation-id"
  );
  const wsInstall = await resolveInstallationId(userId);
  return wsInstall == null;
}

/**
 * Orthogonal read-surface connection state for a connected repository (#14429).
 *
 * - `needsReconnect`: missing installation ID on a `ready` workspace (#4706/#4712),
 *   recoverable via `useReconnect`.
 * - `connectionNotEligible`: `ready` workspace with a resolved installation ID that
 *   is explicitly `"unbound"` under the customer GitHub App binding gate (suspended,
 *   uninstalled, or offboarded). Transient `"unknown"`, credential errors, and
 *   unexpected errors stay `false` on read surfaces so active workspaces are never
 *   instructed to Disconnect; execution gates remain fail-closed.
 */
export interface RepoConnectionState {
  readonly needsReconnect: boolean;
  readonly connectionNotEligible: boolean;
}

const MAX_SAFE_BIGINT = BigInt(Number.MAX_SAFE_INTEGER);
const READ_SURFACE_BINDING_TIMEOUT_MS = 1_000;
const READ_SURFACE_UNKNOWN_COOLDOWN_MS = 15_000;
const READ_SURFACE_COOLDOWN_MAX_ENTRIES = 512;

/**
 * Bounded per-installation cooldown for read-surface `"unknown"` / timeout
 * outcomes (#14429 review P2-2). Execution gates in `customer-bindings.ts`
 * remain uncached and fail-closed; this short TTL only prevents repeated 5s
 * latency cliffs on Settings SSR and tab-focus `GET /api/kb/tree` during a
 * GitHub API outage.
 */
const readSurfaceUnknownUntil = new Map<number, number>();

/** Test-only helper to clear the read-surface unknown cooldown map. */
export function __resetRepoStatusCooldownForTests(): void {
  readSurfaceUnknownUntil.clear();
}

function isInReadSurfaceUnknownCooldown(installationId: number, now: number): boolean {
  const until = readSurfaceUnknownUntil.get(installationId);
  if (until === undefined) return false;
  if (now < until) return true;
  readSurfaceUnknownUntil.delete(installationId);
  return false;
}

function markReadSurfaceUnknownCooldown(installationId: number, now: number): void {
  if (
    readSurfaceUnknownUntil.size >= READ_SURFACE_COOLDOWN_MAX_ENTRIES &&
    !readSurfaceUnknownUntil.has(installationId)
  ) {
    const oldestKey = readSurfaceUnknownUntil.keys().next().value;
    if (oldestKey !== undefined) {
      readSurfaceUnknownUntil.delete(oldestKey);
    }
  }
  readSurfaceUnknownUntil.set(
    installationId,
    now + READ_SURFACE_UNKNOWN_COOLDOWN_MS,
  );
}

async function warnReadSurface(
  op: string,
  errorClass: string,
  message: string,
  extra: Record<string, unknown>,
): Promise<void> {
  const { mirrorWarnWithDebounce } = await import("@/server/observability");
  mirrorWarnWithDebounce(
    null,
    {
      feature: "github-app",
      op,
      extra,
      message,
    },
    "repo-status",
    errorClass,
  );
}

function normalizePositiveSafeInstallId(raw: number | bigint): number | null {
  if (typeof raw === "bigint") {
    return raw > 0n && raw <= MAX_SAFE_BIGINT ? Number(raw) : null;
  }
  return Number.isSafeInteger(raw) && raw > 0 ? raw : null;
}

function isAppCredentialsMissingError(err: unknown): boolean {
  return (
    typeof err === "object" &&
    err !== null &&
    "name" in err &&
    err.name === "AppCredentialsMissingError"
  );
}

/**
 * Derive `{ needsReconnect, connectionNotEligible }` in a single installation
 * resolution pass for read surfaces (`SettingsPage`, `GET /api/kb/tree`).
 *
 * Keeps all `@/server/*` imports lazy so client-reachable helpers in this file
 * stay free of server-only dependencies.
 */
export async function resolveRepoConnectionState(
  repoStatus: string | null,
  installationId: number | bigint | null | undefined,
  userId: string,
  activeWorkspaceId?: string,
): Promise<RepoConnectionState> {
  if (repoStatus !== "ready") {
    return { needsReconnect: false, connectionNotEligible: false };
  }

  let rawId: number | bigint | null | undefined = installationId;
  if (rawId == null) {
    const { resolveInstallationId } = await import(
      "@/server/resolve-installation-id"
    );
    rawId =
      activeWorkspaceId !== undefined
        ? await resolveInstallationId(userId, activeWorkspaceId)
        : await resolveInstallationId(userId);
  }

  if (rawId == null) {
    return { needsReconnect: true, connectionNotEligible: false };
  }

  const effectiveId = normalizePositiveSafeInstallId(rawId);
  if (effectiveId === null) {
    await warnReadSurface(
      "repo-status-invalid-id",
      "repo-status-invalid-id",
      "Invalid installation ID on read surface; suppressing not-eligible banner",
      { errName: "InvalidInstallationId" },
    );
    return { needsReconnect: false, connectionNotEligible: false };
  }

  const now = Date.now();
  if (isInReadSurfaceUnknownCooldown(effectiveId, now)) {
    return { needsReconnect: false, connectionNotEligible: false };
  }

  try {
    const { isCustomerInstallationBound } = await import(
      "@/server/github/customer-bindings"
    );
    const lookupPromise = isCustomerInstallationBound(effectiveId);
    // Prevent an unhandled rejection if the read-surface budget fires first.
    lookupPromise.catch(() => {});

    let timer: ReturnType<typeof setTimeout> | undefined;
    const state = await Promise.race([
      lookupPromise,
      new Promise<"unknown">((resolve) => {
        timer = setTimeout(
          () => resolve("unknown"),
          READ_SURFACE_BINDING_TIMEOUT_MS,
        );
      }),
    ]).finally(() => {
      if (timer !== undefined) clearTimeout(timer);
    });

    switch (state) {
      case "unbound":
        readSurfaceUnknownUntil.delete(effectiveId);
        return { needsReconnect: false, connectionNotEligible: true };
      case "bound":
        readSurfaceUnknownUntil.delete(effectiveId);
        return { needsReconnect: false, connectionNotEligible: false };
      case "unknown": {
        markReadSurfaceUnknownCooldown(effectiveId, Date.now());
        await warnReadSurface(
          "repo-status-binding-unknown",
          "repo-status-binding-unknown",
          "Customer installation binding check returned unknown on read surface; suppressing not-eligible banner",
          { state: "unknown" },
        );
        return { needsReconnect: false, connectionNotEligible: false };
      }
      default: {
        const _exhaustive: never = state;
        return _exhaustive;
      }
    }
  } catch (err: unknown) {
    if (isAppCredentialsMissingError(err)) {
      return { needsReconnect: false, connectionNotEligible: false };
    }
    const errName = err instanceof Error ? err.name : typeof err;
    await warnReadSurface(
      "repo-status-binding-error",
      "repo-status-binding-error",
      "Customer installation binding check threw on read surface; suppressing not-eligible banner",
      { errName },
    );
    return { needsReconnect: false, connectionNotEligible: false };
  }
}
