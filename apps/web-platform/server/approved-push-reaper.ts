/**
 * Removes what an approved push left behind (#14597, ADR-309 9b).
 *
 * A run removes its own directory in its `finally`. This module covers the process that stopped before that: one pass at
 * boot and one every 15 minutes, with the same rule. An entry goes when it is older than 30 minutes and no registered run
 * holds it. There is no host-identity condition, because the first container of a host starts without an identity.
 *
 * After a redeploy the new container has a directory of its own; there the remover is `reap_worktrees_generations` in
 * `infra/ci-deploy.sh`. Account erasure has its own step in `server/workspace.ts`.
 *
 * Everything is asynchronous. A link is removed as a link and never followed, also when `.soleur-push` itself is one.
 */
import { lstat, readdir, unlink } from "node:fs/promises";
import { join } from "node:path";

import { reportSilentFallback } from "@/server/observability";

import { removeTree } from "./approved-push-remove";
import { isApprovedPushRunLive, liveApprovedPushRuns } from "./approved-push-runs";
import { removeApprovedPushRunDir } from "./approved-push-store";
import { errnoCode } from "./errno-code";
import { approvedPushRoot, parseApprovedPushRunName } from "./git-hardened-env";

/** The longest possible run is about 14 minutes: queue, preparation, token and push (12; a test compares them with the limits), then the removal. */
const MAX_AGE_MS = 30 * 60_000;
export const APPROVED_PUSH_REAPER_INTERVAL_MS = 15 * 60_000;

interface PassCounts {
  readonly removed: number;
  readonly errors: number;
  /** Runs older than the age limit that are still registered. */
  readonly heldStale: number;
  /** Ticks in a row that found the previous pass still running. */
  readonly skipped: number;
}

/** Plain text on purpose, with a closing ` {}`: see "Observability" in ADR-309's addendum. No id, no path. */
function report({ removed, errors, heldStale, skipped }: PassCounts, code: string | null = null): void {
  process.stdout.write(`approved_push_reaper removed=${removed} errors=${errors} held_stale=${heldStale} skipped=${skipped} {}\n`);
  if (errors > 0 || heldStale > 0 || skipped > 1) {
    reportSilentFallback(null, {
      feature: "approved-push-reaper",
      op: "approved-push-reaper-pass",
      message: "Directories of approved pushes could not be cleaned up as expected",
      extra: { removed, errors, held_stale: heldStale, skipped, ...(code ? { code } : {}) },
    });
  }
}

/**
 * The names in `.soleur-push`. No directory is an empty list. When the root itself is a link, the link is removed and nothing
 * behind it is read. Any other failure rejects.
 */
export async function listApprovedPushRoot(root: string): Promise<string[]> {
  try {
    if ((await lstat(root)).isSymbolicLink()) {
      await unlink(root);
      return [];
    }
    return await readdir(root);
  } catch (err) {
    if (errnoCode(err) === "ENOENT") return [];
    throw err;
  }
}

/** One pass. Prints its line and never rejects. */
export async function runApprovedPushReaperOnce(): Promise<void> {
  const oldest = Date.now() - MAX_AGE_MS;
  let [removed, errors] = [0, 0];
  let code: string | null = null;
  const failed = (err: unknown): void => {
    errors++;
    code ??= errnoCode(err);
  };
  const held = new Set<string>(liveApprovedPushRuns().filter((r) => r.startedAt < oldest).map((r) => r.id));
  try {
    const root = approvedPushRoot();
    for (const name of await listApprovedPushRoot(root)) {
      if (!name.startsWith("run-")) continue;
      const path = join(root, name);
      try {
        if ((await lstat(path)).mtimeMs >= oldest) continue;
        const runId = parseApprovedPushRunName(name)?.runId;
        if (runId !== undefined && isApprovedPushRunLive(runId)) {
          held.add(runId);
          continue;
        }
        await removeTree(path);
        removed++;
      } catch (err) {
        // Gone before the look at its age: the run removed it itself. An ENOENT of the removal means that `rm` is missing.
        if (errnoCode(err) !== "ENOENT" || (err as NodeJS.ErrnoException).syscall !== "lstat") failed(err);
      }
    }
  } catch (err) {
    failed(err);
  }
  report({ removed, errors, heldStale: held.size, skipped: 0 }, code);
}

let timer: ReturnType<typeof setInterval> | undefined;

/** One pass now and one every 15 minutes. Idempotent. `pass` is a test seam. */
export function startApprovedPushReaper(pass: () => Promise<void> = runApprovedPushReaperOnce): void {
  if (timer) return;
  let running = false;
  let skipped = 0;
  const tick = (): void => {
    if (running) {
      report({ removed: 0, errors: 0, heldStale: 0, skipped: ++skipped });
      return;
    }
    running = true;
    skipped = 0;
    void pass()
      .catch((err: unknown) => report({ removed: 0, errors: 1, heldStale: 0, skipped: 0 }, errnoCode(err)))
      .finally(() => {
        running = false;
      });
  };
  tick();
  timer = setInterval(tick, APPROVED_PUSH_REAPER_INTERVAL_MS);
  timer.unref();
}

export function stopApprovedPushReaper(): void {
  clearInterval(timer);
  timer = undefined;
}

/**
 * Second half of the shutdown, after `beginApprovedPushShutdown()`: waits at most `maxMs` for the runs to settle and then removes the
 * directories that are left. A push that has started may be cut off with the process; its report was already sent. Never rejects.
 */
export async function finishApprovedPushShutdown(maxMs = 2_000): Promise<void> {
  const within = async (work: Promise<unknown>): Promise<void> => {
    let late: ReturnType<typeof setTimeout> | undefined;
    await Promise.race([work, new Promise<void>((r) => (late = setTimeout(r, maxMs)))]);
    clearTimeout(late);
  };
  const runs = liveApprovedPushRuns();
  if (runs.length === 0) return;
  await within(Promise.all(runs.map((r) => r.settled)));
  await within(Promise.allSettled(liveApprovedPushRuns().map((r) => removeApprovedPushRunDir(r))));
}
