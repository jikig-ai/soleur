/**
 * Is the repository a session's GitHub tools were built for still the one its workspace is connected to? Asked by the read tools
 * before every call (`cc-dispatcher.ts`) and by an approved push just before its token is requested (`push-branch.ts`, #14597).
 *
 * Three answers: `current`, `changed` (a real switch or a disconnect) and `unverifiable` (a read did not answer: nothing was
 * confirmed, which is not a switch). It compares repository identity and the stored installation id only, never visibility (a named
 * residual). The reads are membership-checked, so a member who was removed on another host reads as not `current` here. Named
 * residual: `resolveInstallationId` returns null both for a read error and for a workspace without an installation, so that case is
 * `unverifiable`. The two reads run in series: the second then uses the tenant client the first one minted.
 */
import { readCurrentRepoUrlResult } from "./current-repo-url";
import { errorClass, type ErrorClass } from "./errno-code";
import { parseConnectedRepo } from "./github-repo-parse";
import { resolveInstallationId } from "./resolve-installation-id";
import { RESOLVE_TIMEOUT_MS } from "./resolve-protected-branches";

/** What the tools were built with. */
export interface ConnectedRepoTarget {
  readonly userId: string;
  readonly workspaceId: string;
  readonly owner: string | undefined;
  readonly repo: string | undefined;
  readonly installationId: number | null;
}

/** Why nothing was confirmed. Closed: it goes into an event. */
export type RepoUnverifiableCause = "degraded" | "timeout" | "installation_null" | `threw:${ErrorClass}`;

export type ConnectedRepoCheck =
  | { readonly verdict: "current" }
  | { readonly verdict: "changed" }
  | { readonly verdict: "unverifiable"; readonly cause: RepoUnverifiableCause };

async function check(t: ConnectedRepoTarget): Promise<ConnectedRepoCheck> {
  const current = await readCurrentRepoUrlResult(t.userId, t.workspaceId);
  if (current.degraded) return { verdict: "unverifiable", cause: "degraded" };
  // Identity first: a disconnected or switched repository is a real change whatever the installation read says.
  const parsed = parseConnectedRepo(current.url);
  if (parsed?.owner !== t.owner || parsed?.repo !== t.repo) return { verdict: "changed" };
  const installation = await resolveInstallationId(t.userId, t.workspaceId);
  if (installation === null) return { verdict: "unverifiable", cause: "installation_null" };
  return { verdict: installation === t.installationId ? "current" : "changed" };
}

/** One read of its own, bounded: a read that hangs settles as `unverifiable`. Rejects when a read rejects. */
async function boundedCheck(t: ConnectedRepoTarget): Promise<ConnectedRepoCheck> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  const late = new Promise<ConnectedRepoCheck>((resolve) => {
    timer = setTimeout(() => resolve({ verdict: "unverifiable", cause: "timeout" }), RESOLVE_TIMEOUT_MS);
  });
  try {
    return await Promise.race([check(t), late]);
  } finally {
    clearTimeout(timer);
  }
}

/** For an approved push: always starts its own read, never joins one that is already running, and never rejects. */
export async function checkConnectedRepo(t: ConnectedRepoTarget): Promise<ConnectedRepoCheck> {
  try {
    return await boundedCheck(t);
  } catch (err) {
    return { verdict: "unverifiable", cause: `threw:${errorClass(err)}` };
  }
}

/**
 * For the read tools: concurrent calls of one turn share one running check, whose answer can therefore be up to one check old. A read
 * that rejects rejects here too (the caller reports its class name); the shared slot always clears.
 */
export function sharedConnectedRepoCheck(t: ConnectedRepoTarget): () => Promise<ConnectedRepoCheck["verdict"]> {
  let running: Promise<ConnectedRepoCheck["verdict"]> | null = null;
  return () => {
    running ??= boundedCheck(t)
      .then((r) => r.verdict)
      .finally(() => {
        running = null;
      });
    return running;
  };
}
