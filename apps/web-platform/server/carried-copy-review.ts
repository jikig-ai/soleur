import { lstatSync, readdirSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import { createServiceClient } from "@/lib/supabase/service";
import {
  CARRIED_MARKER_PREFIX,
  CARRY_STRANDED_MARKER,
  gitDataMarkerRoot,
  LAST_SESSION_MARKER,
} from "./git-data-markers";
import { describeHostIdentity } from "./host-identity";
import { createChildLogger } from "./logger";
import { reportSilentFallback } from "./observability";
import { idHashPrefix, WORKSPACE_TREE_ERASURE_HOST_KEY_RE, type Rpc } from "./workspace-tree-erasure-ledger";
import {
  defaultReapDeps,
  proveReapRoots,
  readErasurePauseFlag,
  reapIfOwnerGone,
  type PauseRead,
  type ReapDeps,
  type RootProof,
} from "./workspace-tree-erasure-reconciler";

const log = createChildLogger("carried-copy-review");

const DAY_MS = 24 * 60 * 60_000;
export const CARRIED_COPY_REVIEW_INTERVAL_MS = 6 * 60 * 60_000;
export const CARRIED_COPY_REVIEW_AFTER_MS = 30 * DAY_MS;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

type Reason = "carried_copy_overdue" | "carried_copy_not_erased" | "carry_stranded";
const MESSAGES: Record<Reason, string> = {
  carried_copy_overdue: "a carried working copy needs its 30-day review",
  carried_copy_not_erased: "a carried working copy whose owner is gone could not be erased",
  carry_stranded: "a redeploy could not move a working copy; it is still in an earlier storage generation",
};

export interface CarriedCopyReviewDeps {
  identity: () => { id: string; source: string };
  markerRoot: () => string;
  now: () => number;
  service: () => Rpc;
  paused: () => Promise<PauseRead>;
  rootProof: () => RootProof;
  reapDeps: ReapDeps;
  report: typeof reportSilentFallback;
}

export function defaultCarriedCopyReviewDeps(): CarriedCopyReviewDeps {
  return {
    identity: () => describeHostIdentity(),
    markerRoot: () => gitDataMarkerRoot(),
    now: () => Date.now(),
    service: () => createServiceClient(),
    paused: readErasurePauseFlag,
    rootProof: () => proveReapRoots(),
    reapDeps: defaultReapDeps(),
    report: reportSilentFallback,
  };
}

/**
 * One review of the working copies that a redeploy carried over (#14806, ADR-358). Such a copy is kept without a limit, so this
 * alerts when nobody has used it for 30 days, erases it when its owner is gone, and alerts for a copy that a redeploy could not
 * move. `alerted` holds the last alert per reason and copy: each repeats at most daily. An alert names the workspace only by the
 * prefix of its keyed hash. Never throws.
 */
export async function reviewCarriedCopies(deps: CarriedCopyReviewDeps, alerted: Map<string, number>): Promise<void> {
  try {
    const { id: host, source } = deps.identity();
    if (source !== "web-host-key" || !WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(host)) return;
    const root = deps.markerRoot();
    const alert = (reason: Reason, id: string) => {
      const key = `${reason}:${id}`;
      const last = alerted.get(key);
      if (last !== undefined && deps.now() - last < DAY_MS) return;
      alerted.set(key, deps.now());
      deps.report(null, {
        feature: "workspaces-luks",
        op: "workspaces-luks-drift",
        message: MESSAGES[reason],
        tags: { reason, host },
        extra: { reason, host, workspaceIdHashPrefix: idHashPrefix(id) },
      });
    };
    for (const id of list(root) ?? []) {
      if (!UUID_RE.test(id)) continue;
      const markers = list(join(root, id));
      if (markers?.includes(CARRY_STRANDED_MARKER)) alert("carry_stranded", id);
      const carried = markers?.filter((m) => m.startsWith(CARRIED_MARKER_PREFIX));
      if (carried?.length === 0 || !isFolder(join(dirname(root), id))) continue;
      const verdict = await eraseIfOwnerGone(deps, id);
      if (verdict === "reaped") continue;
      if (verdict === "reap_failed") alert("carried_copy_not_erased", id);
      const first = carried ? Math.min(...carried.map(carriedAt)) : Number.NaN;
      // Compared this way round, a date that cannot be read alerts as well.
      if (!(Math.max(first, lastSessionAt(join(root, id)) ?? first) >= deps.now() - CARRIED_COPY_REVIEW_AFTER_MS)) {
        alert("carried_copy_overdue", id);
      }
    }
  } catch (err) {
    // The message can hold a path.
    log.warn({ errName: err instanceof Error ? err.name : "unknown" }, "the review of carried working copies stopped early");
  }
}

/** The names in a folder; empty when it does not exist, `null` when it cannot be read. */
function list(dir: string): string[] | null {
  try {
    return readdirSync(dir);
  } catch (err) {
    return (err as NodeJS.ErrnoException).code === "ENOENT" ? [] : null;
  }
}

function isFolder(path: string): boolean {
  return lstatSync(path, { throwIfNoEntry: false })?.isDirectory() ?? false;
}

/** The time in `carried-20261230T101500Z`; NaN when it is none. */
function carriedAt(marker: string): number {
  const m = /^(\d{4})(\d{2})(\d{2})T(\d{2})(\d{2})(\d{2})Z$/.exec(marker.slice(CARRIED_MARKER_PREFIX.length));
  return m ? Date.parse(`${m[1]}-${m[2]}-${m[3]}T${m[4]}:${m[5]}:${m[6]}Z`) : Number.NaN;
}

function lastSessionAt(dir: string): number | null {
  try {
    return statSync(join(dir, LAST_SESSION_MARKER)).mtimeMs;
  } catch {
    return null; // The first-carried date decides, which can only alert earlier.
  }
}

/** Nothing is erased while erasures are paused, or when the volume cannot be proven to be the right one. */
async function eraseIfOwnerGone(deps: CarriedCopyReviewDeps, id: string): Promise<string> {
  try {
    const pause = await deps.paused();
    if (!pause.answered || pause.value || !deps.rootProof().ok) return "skipped";
    return (await reapIfOwnerGone(deps.reapDeps, deps.service(), id)).verdict;
  } catch {
    return "skipped"; // The next pass asks again.
  }
}

/** Reviews once at startup and then every 6 hours. */
export function startCarriedCopyReview(deps: CarriedCopyReviewDeps = defaultCarriedCopyReviewDeps()): { stop: () => void } {
  const alerted = new Map<string, number>();
  let running = false;
  const pass = async () => {
    if (running) return;
    running = true;
    await reviewCarriedCopies(deps, alerted);
    running = false;
  };
  void pass();
  const timer = setInterval(() => void pass(), CARRIED_COPY_REVIEW_INTERVAL_MS);
  timer.unref?.();
  return { stop: () => clearInterval(timer) };
}
