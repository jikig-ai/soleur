/**
 * The one way a directory of an approved push is removed (#14597, ADR-309 9b): `stage.git`, a run's own directory, what the reaper
 * finds and what a shutdown leaves.
 *
 * An `rm` child, not `fs.promises.rm`: that one starts the removal of all 256 object directories at once, and a store at the entry
 * limit then stalls the event loop, and with it every chat of this process, for seconds.
 */
import { execFile } from "node:child_process";
import { rmdir } from "node:fs/promises";

import { errnoCode } from "./errno-code";

const RM_BIN = "/bin/rm";
const RM_TIMEOUT_MS = 60_000;
/** A child that was killed may still be closing its last file. */
const RETRY_AFTER_MS = 200;

/** One `rm -rf`. Never rejects: the caller looks at what is left. */
function rmOnce(path: string, signal: AbortSignal | undefined): Promise<"removed" | "failed" | "killed"> {
  return new Promise((resolve) => {
    const env = {} as NodeJS.ProcessEnv; // `rm` needs none of it; the cast is only for the required NODE_ENV of Next's types
    execFile(RM_BIN, ["-rf", "--", path], { env, killSignal: "SIGKILL", timeout: RM_TIMEOUT_MS, signal }, (err) => {
      if (err === null) resolve("removed");
      else resolve(err.killed ? "killed" : "failed");
    });
  });
}

/**
 * Removes `path` and everything below it; a link is removed as a link. A path that is not there is fine.
 *
 * @param signal - stops the removal; the promise then rejects with the signal's reason
 * @throws the errno of what is left (`ENOTEMPTY`, `EACCES`, ...) when the tree could not be removed
 */
export async function removeTree(path: string, signal?: AbortSignal): Promise<void> {
  signal?.throwIfAborted();
  let result = await rmOnce(path, signal);
  if (result === "failed" && !signal?.aborted) {
    await new Promise<void>((r) => setTimeout(r, RETRY_AFTER_MS));
    result = await rmOnce(path, signal);
  }
  signal?.throwIfAborted();
  if (result === "removed") return;
  try {
    await rmdir(path); // the exit code of `rm` does not say why: this does
  } catch (err) {
    if (errnoCode(err) !== "ENOENT") throw err;
  }
}
