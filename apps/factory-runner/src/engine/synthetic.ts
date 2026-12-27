/**
 * The v1 `synthetic` engine (ADR-352 D1, T3). Per opKey it creates
 * `<workspaceDir>/repo/.git`, writes one blob (`README.synthetic` holding the opKey), one tree
 * and one commit with the fixed identity `Soleur Synthetic <synthetic@invalid>` at epoch
 * `0 +0000`, then `refs/heads/main` and `HEAD`. The commit id is the `headSha`, identical across
 * runs for one opKey. No child process, no network call, nothing executed.
 */

import { mkdirSync } from "node:fs";
import { join } from "node:path";

import { UTF8_ENCODER } from "../../../factory-orchestrator/contract/bytes.ts";
import {
  encodeCommit,
  encodeTree,
  initGitDir,
  writeBranchRef,
  writeLooseObject,
  type GitIdentity,
} from "./git-objects.ts";
import { throwIfAborted, type StageEngine, type StageEngineInput, type StageEngineResult } from "./stage-engine.ts";

/** The fixed synthetic author and committer. */
export const SYNTHETIC_IDENTITY: GitIdentity = {
  name: "Soleur Synthetic",
  email: "synthetic@invalid",
  epochSec: 0,
  tz: "+0000",
};

/** The file the synthetic commit carries. */
export const SYNTHETIC_FILE_NAME = "README.synthetic";

/** The synthetic commit message. */
export const SYNTHETIC_COMMIT_MESSAGE = "synthetic stage commit\n";

/**
 * Writes the synthetic repository and returns its commit id.
 *
 * @param workspaceDir - The stage's workspace directory.
 * @param opKey - The stage opKey (the blob's content).
 * @param signal - Checked between writes.
 * @returns The commit id.
 */
export function writeSyntheticRepo(workspaceDir: string, opKey: string, signal?: AbortSignal): string {
  const gitDir = join(workspaceDir, "repo", ".git");
  mkdirSync(join(workspaceDir, "repo"), { recursive: true, mode: 0o700 });
  initGitDir(gitDir);
  if (signal) throwIfAborted(signal);
  const blob = writeLooseObject(gitDir, "blob", UTF8_ENCODER.encode(`${opKey}\n`));
  const tree = writeLooseObject(gitDir, "tree", encodeTree([{ mode: "100644", name: SYNTHETIC_FILE_NAME, id: blob }]));
  if (signal) throwIfAborted(signal);
  const commit = writeLooseObject(
    gitDir,
    "commit",
    encodeCommit({
      tree,
      parents: [],
      author: SYNTHETIC_IDENTITY,
      committer: SYNTHETIC_IDENTITY,
      message: SYNTHETIC_COMMIT_MESSAGE,
    }),
  );
  writeBranchRef(gitDir, "main", commit);
  return commit;
}

/** The synthetic engine. */
export class SyntheticEngine implements StageEngine {
  readonly name = "synthetic";

  async run(input: StageEngineInput): Promise<StageEngineResult> {
    throwIfAborted(input.signal);
    const headSha = writeSyntheticRepo(input.workspaceDir, input.opKey, input.signal);
    throwIfAborted(input.signal);
    return { headSha };
  }
}
