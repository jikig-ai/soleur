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

/**
 * THE one ref cap of the git-data store paths (review D3/D6, CTO R1), N = 256: the most refs the session-end check
 * compares per ref (checked refs plus rescue refs), the most leases one step-2 push carries (a larger backlog goes in
 * several pushes), the most store-only heads the D5 fetch brings in, and the most rescue heads the fresh-clone fetch
 * brings in (git-data-client.ts). Here, in the leaf module both sides import, so the four cannot drift apart.
 */
export const GIT_DATA_MAX_DIFFERING_REFS = 256;

/** The reserved rescue-branch prefix. Flat on purpose (see {@link preserveStoreTip}). */
export const RESCUE_BRANCH_PREFIX = "soleur-store-tip-";

/** The hex part of a rescue name: 12 to 64 lowercase hex digits, nothing else. */
const RESCUE_HEX_RE = /^[0-9a-f]{12,64}$/;

/**
 * THE rescue-name rule: {@link RESCUE_BRANCH_PREFIX} then 12 to 64 lowercase hex digits, which covers every name
 * {@link rescueBranchNames} gives (SHA-1 and SHA-256). The kb-sync-held reader counts exactly these branches, so a rescue
 * that took a longer name still counts (#13891 review).
 */
export function isRescueBranchName(branch: string): boolean {
  return branch.startsWith(RESCUE_BRANCH_PREFIX) && RESCUE_HEX_RE.test(branch.slice(RESCUE_BRANCH_PREFIX.length));
}

/**
 * True when `branch` is a rescue name whose hex is a prefix of `fullSha`: the name and the tip agree, so the branch
 * still holds the commit it was created for. Only such a branch is pushed as a rescue head (review D2); one that was
 * moved to another commit stays local.
 */
export function rescueNameHolds(branch: string, fullSha: string): boolean {
  return (
    isRescueBranchName(branch) && FULL_SHA_RE.test(fullSha) && fullSha.startsWith(branch.slice(RESCUE_BRANCH_PREFIX.length))
  );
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
 * The membership check said no, as opposed to not answering (`GitDataAuthorizationError.reason`, #15006 V8): there is no saved work
 * that this user may load. By name, because a module that is loaded twice defeats `instanceof`.
 */
export function isConfirmedNonMember(err: unknown): boolean {
  const { name, reason } = (err ?? {}) as { name?: unknown; reason?: unknown };
  return name === "GitDataAuthorizationError" && reason === "not-member";
}

/**
 * Create (or find) a local rescue branch at `fullSha` and return its name (review A6). The first name of
 * {@link rescueBranchNames} that is free, or already at `fullSha` (#11704 CTO F7/F11: the idempotent retry of an
 * earlier rescue, where `git branch` exits 128 on the existing name), wins. The branch is created FROM the full sha
 * that names it (not from a ref name), so the name and the commit cannot disagree if a ref moves in between. So a `soleur-store-tip-<12 hex>` branch that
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
 * #11704 (CTO F12/F14) — keep the store tip reachable from a LOCAL branch, so the session-end push carries it back to
 * the store as a rescue head and the user and the agent can still reach it. The branch is FLAT
 * (`soleur-store-tip-<hex>`, through {@link createFreshRescueBranch}: a longer name when the 12-hex one is held by
 * another commit): a `soleur/` prefix would let a store head named `soleur` make every later atomic push for that user
 * fail on a refname conflict. Plain `git branch`, never -f. Throws when the tip does not resolve to a full commit id
 * or no rescue branch can be created.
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
  await createFreshRescueBranch(git, workspacePath, fullSha);
}
