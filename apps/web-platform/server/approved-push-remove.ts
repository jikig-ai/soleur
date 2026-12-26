/**
 * How a run, the reaper and a shutdown remove a directory of an approved push (#14597, ADR-309 9b). Erasure has its own `rm` child
 * (`workspace.ts`), and so has the host (`infra/ci-deploy.sh`).
 *
 * An `rm` child, not `fs.promises.rm`: that one starts the removal of all 256 object directories at once, and a store at the entry
 * limit then stalls the event loop, and with it every chat of this process, for seconds. `spawn`, not `execFile`: that one kills the
 * child when it has much to say.
 */
import { spawn, type ChildProcess } from "node:child_process";
import { rmdir } from "node:fs/promises";

import { errnoCode } from "./errno-code";

const RM_BIN = "/bin/rm";
const RM_TIMEOUT_MS = 60_000;
/** A killed child that is stuck in the kernel must not hold the place of a run. */
const KILL_WAIT_MS = 2_000;
/** A child that was killed may still be closing its last file. */
const RETRY_AFTER_MS = 200;
const STDERR_MAX_CHARS = 4_096;

/** What `rm` says at the end of a line, in the C locale. Only the code leaves this module: the line has a path. */
const REASONS: ReadonlyArray<readonly [RegExp, string]> = [
  [/: Permission denied$/m, "EACCES"],
  [/: Operation not permitted$/m, "EPERM"],
  [/: Read-only file system$/m, "EROFS"],
  [/: Input\/output error$/m, "EIO"],
  [/: Device or resource busy$/m, "EBUSY"],
];

type RmResult =
  | { readonly kind: "removed" }
  | { readonly kind: "killed" }
  | { readonly kind: "failed"; readonly code: string | undefined };

/** One `rm -rf`. Never rejects. An abort settles it at once; without a signal it is killed after `RM_TIMEOUT_MS`. */
function rmOnce(path: string, signal: AbortSignal | undefined): Promise<RmResult> {
  return new Promise((resolve) => {
    let limit: ReturnType<typeof setTimeout> | undefined;
    let timedOut = false;
    const settle = (result: RmResult): void => {
      clearTimeout(limit);
      resolve(result);
    };
    const failedToStart = (err: unknown): void => settle({ kind: "failed", code: errnoCode(err) ?? undefined });
    let child: ChildProcess;
    try {
      const env = { LC_ALL: "C" } as unknown as NodeJS.ProcessEnv; // the cast is only for the required NODE_ENV of Next's types
      child = spawn(RM_BIN, ["-rf", "--", path], { env, stdio: ["ignore", "ignore", "pipe"], killSignal: "SIGKILL", signal });
    } catch (err) {
      failedToStart(err); // Node throws some launch errors (ENOMEM, E2BIG) instead of emitting them
      return;
    }
    let stderr = "";
    child.stderr?.setEncoding("utf8").on("data", (chunk: string) => {
      if (stderr.length < STDERR_MAX_CHARS) stderr += chunk.slice(0, STDERR_MAX_CHARS - stderr.length);
    });
    child.on("error", failedToStart); // also the abort: `removeTree` then throws the signal's reason
    child.on("close", (code) => {
      if (timedOut) settle({ kind: "killed" });
      else if (code === 0) settle({ kind: "removed" });
      else settle({ kind: "failed", code: REASONS.find(([said]) => said.test(stderr))?.[1] });
    });
    if (signal === undefined) {
      limit = setTimeout(() => {
        timedOut = true;
        child.kill("SIGKILL");
        limit = setTimeout(() => settle({ kind: "killed" }), KILL_WAIT_MS);
      }, RM_TIMEOUT_MS);
    }
  });
}

const removalError = (code: string): Error => Object.assign(new Error("The directory could not be removed"), { code });

/**
 * Removes `path` and everything below it; a link is removed as a link. A path that is not there is fine.
 *
 * @param signal - stops the removal; the promise then rejects at once with the signal's reason. It must carry a deadline: with a signal
 *   the removal has no time limit of its own
 * @throws an error whose `code` names the cause: `ETIMEDOUT`, the errno with which `rm` could not be started, what `rm` said about the
 *   tree (`EACCES`, `EPERM`, `EROFS`, `EIO`, `EBUSY`), or else what is left (`ENOTEMPTY`)
 */
export async function removeTree(path: string, signal?: AbortSignal): Promise<void> {
  signal?.throwIfAborted();
  let result = await rmOnce(path, signal);
  if (result.kind === "failed" && !signal?.aborted) {
    await new Promise<void>((r) => setTimeout(r, RETRY_AFTER_MS));
    signal?.throwIfAborted();
    result = await rmOnce(path, signal);
  }
  signal?.throwIfAborted();
  if (result.kind === "removed") return;
  if (result.kind === "killed") throw removalError("ETIMEDOUT"); // no look at the disk: it may be what hangs
  try {
    await rmdir(path);
  } catch (err) {
    if (errnoCode(err) === "ENOENT") return;
    throw result.code === undefined ? err : removalError(result.code);
  }
}
