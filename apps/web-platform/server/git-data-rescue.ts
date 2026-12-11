// Rescue helpers for the git-data store tip (#11704, #13891 CTO V2 (9)).
//
// A LEAF module: no imports from the replication or overlay modules, so both the session-start overlay
// (ensure-workspace-repo.ts) and the session-end pre-push check (git-data-replication.ts) use the same
// helpers without an import cycle. Every helper takes the git runner it uses as a parameter: the overlay
// passes its injectable local runner, the replication passes its host-git runner.

/** A local, network-free git runner: resolves with stdout, rejects on a non-zero exit. */
export type RescueGitRunner = (args: string[], cwd: string) => Promise<{ stdout: string }>;

/** A full commit id, SHA-1 or SHA-256. */
export const FULL_SHA_RE = /^[0-9a-f]{40,64}$/;

/** The reserved rescue-branch prefix. Flat on purpose (see {@link preserveStoreTip}). */
export const RESCUE_BRANCH_PREFIX = "soleur-store-tip-";

/** `soleur-store-tip-<first 12 hex of the sha>`. */
export function rescueBranchName(fullSha: string): string {
  return `${RESCUE_BRANCH_PREFIX}${fullSha.slice(0, 12)}`;
}

/** The hex part of a rescue name: 12 to 64 lowercase hex digits, nothing else. */
const RESCUE_HEX_RE = /^[0-9a-f]{12,64}$/;

/**
 * True when `branch` is a rescue name whose hex is a prefix of `fullSha`: the name and the tip agree, so the branch
 * still holds the commit it was created for. Only such a branch is pushed as a rescue head (review D2); one that was
 * moved to another commit stays local.
 */
export function rescueNameHolds(branch: string, fullSha: string): boolean {
  if (!branch.startsWith(RESCUE_BRANCH_PREFIX)) return false;
  const hex = branch.slice(RESCUE_BRANCH_PREFIX.length);
  return RESCUE_HEX_RE.test(hex) && FULL_SHA_RE.test(fullSha) && fullSha.startsWith(hex);
}

/**
 * Every name a rescue of `fullSha` may take, shortest first: `soleur-store-tip-<12 hex>`, then 16, 20, ... hex, up to
 * the full id. A longer name is used only when every shorter one is held by another commit
 * (see {@link createFreshRescueBranch}).
 */
export function rescueBranchNames(fullSha: string): string[] {
  const names: string[] = [];
  for (let n = 12; n < fullSha.length; n += 4) names.push(`${RESCUE_BRANCH_PREFIX}${fullSha.slice(0, n)}`);
  names.push(`${RESCUE_BRANCH_PREFIX}${fullSha}`);
  return names;
}

const FIRST_SESSION_MISS_RE = /does not exist \(provision it first\)/;

/**
 * #11704 (CTO F5) — the EXPECTED first-session store miss. The bound transport wrapper
 * refuses a fetch of a never-provisioned store repository with
 * `reject "repo does not exist (provision it first): '<path>'"`, relayed through ssh as
 * `remote: git-data transport: ...`, after which git exits 128. The store repository is
 * created by the session-end provision that precedes the replication push, so this miss
 * self-heals at the first session end and is not a fault. Info ONLY when BOTH the numeric
 * exit code is 128 AND the phrase is on `err.stderr` (falling back to `err.message` only
 * when stderr is absent or empty); anything else stays a level-50 silent fallback.
 * The phrase is owned by git-data-transport-wrapper.sh; a test greps that source for it.
 * Only a string `err.stderr` is read. The phrase comes from the store fetch, not from the local
 * overlay verbs; those run through the shared runner, which reads git as a Buffer (#12600 D21),
 * and a Buffer stderr falls back to `err.message` (which embeds the same stderr text).
 */
export function isFirstSessionStoreMiss(err: unknown): boolean {
  if (typeof err !== "object" || err === null) return false;
  const e = err as { code?: unknown; stderr?: unknown; message?: unknown };
  if (e.code !== 128) return false;
  const stderr = typeof e.stderr === "string" ? e.stderr : "";
  const text = stderr.length > 0 ? stderr : typeof e.message === "string" ? e.message : "";
  return FIRST_SESSION_MISS_RE.test(text);
}

/**
 * #11704 (CTO F7/F11/F12) — `git branch` on a name that already exists exits 128. An existing
 * rescue branch at the SAME full sha is the idempotent retry of an earlier skip: success.
 * The branch is created FROM the full sha that names it (not from the ref name), so the name
 * and the commit cannot disagree if the remote-tracking ref moves in between.
 */
export async function createRescueBranch(
  git: RescueGitRunner,
  workspacePath: string,
  fullSha: string,
  branch: string,
): Promise<void> {
  try {
    await git(["branch", branch, fullSha], workspacePath);
  } catch (err) {
    let existing = "";
    try {
      const { stdout } = await git(["rev-parse", "--verify", `refs/heads/${branch}`], workspacePath);
      existing = stdout.trim();
    } catch {
      // not resolvable → the original failure stands
    }
    if (existing !== fullSha) throw err;
  }
}

/**
 * Create (or find) a local rescue branch at `fullSha` and return its name (review A6). The first name of
 * {@link rescueBranchNames} that is free, or already at `fullSha`, wins. So a `soleur-store-tip-<12 hex>` branch that
 * was moved to another commit (the stale-workspace directive invites working with it) does not wedge every later
 * replication: the tip takes the next, longer name instead. `takenElsewhere(name)` lets the caller skip a name the
 * STORE holds at another commit, since a non-force push of it would be rejected. Plain `git branch`, never -f. Throws
 * when no name is usable or `git branch` fails for any other reason.
 */
export async function createFreshRescueBranch(
  git: RescueGitRunner,
  workspacePath: string,
  fullSha: string,
  takenElsewhere: (name: string) => boolean = () => false,
): Promise<string> {
  for (const name of rescueBranchNames(fullSha)) {
    if (takenElsewhere(name)) continue;
    try {
      await git(["branch", name, fullSha], workspacePath);
      return name;
    } catch (err) {
      let existing: string;
      try {
        existing = (await git(["rev-parse", "--verify", `refs/heads/${name}`], workspacePath)).stdout.trim();
      } catch {
        throw err; // the name does not resolve, so `git branch` failed for another reason: that failure stands
      }
      if (existing === fullSha) return name; // the idempotent retry of an earlier rescue
      // the name is held by another commit: try the next, longer one
    }
  }
  throw new Error("git-data rescue: every rescue branch name for this tip is held by another commit");
}

/**
 * #11704 (CTO F12/F14) — keep the store tip reachable from a LOCAL branch. The session-end push
 * replaces the user's own store namespace refs from the local ones, so a store tip that exists
 * only in the store would become unreferenced at the next push. The branch is FLAT
 * (`soleur-store-tip-<12 hex>`): a `soleur/` prefix would let a store head named `soleur` make
 * every later atomic push for that user fail on a refname conflict. Plain `git branch`, never -f.
 * Throws when the tip does not resolve to a full commit id or the branch cannot be created.
 */
export async function preserveStoreTip(
  git: RescueGitRunner,
  workspacePath: string,
  dataRef: string,
): Promise<void> {
  const { stdout } = await git(["rev-parse", dataRef], workspacePath);
  const fullSha = stdout.trim();
  if (!FULL_SHA_RE.test(fullSha)) {
    throw new Error("git-data overlay: store tip did not resolve to a commit id");
  }
  await createRescueBranch(git, workspacePath, fullSha, rescueBranchName(fullSha));
}
