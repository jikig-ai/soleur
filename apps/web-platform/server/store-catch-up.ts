// #15006: a session starts in a working copy that already exists, and the user's saved work may be newer, because two hosts serve
// users. Bring the copy up to it, or leave everything as it is, show the user the stale-work card and alert us. The rulings behind
// each check are summed up in ADR-358, which also lists their files: where two differ, the later one wins. What to do about an
// alert is in the runbook unsaved-copies-at-a-redeploy.md.
//
// Two phases. First the network, without a workspace lock, so that a store that hangs blocks nobody's turn. Then, only for a copy
// that is behind, the checks and the fast-forward, under the permission lock and the git lock, without the network.

import { lstatSync } from "node:fs";
import { opendir } from "node:fs/promises";
import { join } from "node:path";
import { HEX40 } from "./approval/workspace-head";
import { validateBranchFormat } from "./branch-validation";
import {
  MERGE_CONFIG_PINS,
  pinInterruptedAutostash,
  runQueued,
  withWorkspaceGitLock,
  WORKSPACE_GIT_LOCK_TIMEOUT,
} from "./connected-repo-git";
import { GIT_READ_TOKEN_PERMISSIONS, gitWithInstallationAuth } from "./git-auth";
import {
  classifyGitDataUnavailable,
  reportCopyForwarded,
  reportCopyNotCurrent,
  reportGitDataUnavailable,
} from "./git-data-availability";
import { fetchStoreHeads } from "./git-data-client";
import { clearGitDataMarker, hasGitDataMarker, hasWorkspaceErasureTombstone, writeGitDataMarker } from "./git-data-markers";
import { classifyGitDataPinFault } from "./git-data-pin-fault";
import { isConfirmedNonMember, isFirstSessionStoreMiss, isRescueBranchName } from "./git-data-rescue";
import { assertNoUrlRewriteAsync, matchingConfigKeys } from "./git-data-url-guard";
import { gitErrorFacts, gitErrorName } from "./git-error-facts";
import { hasLocalStoreTipBranch } from "./kb-sync-held";
import { cappedTimeout, resolveRepoUrl } from "./kb-sync-remote";
import { createChildLogger } from "./logger";
import { CATCH_UP_OUTCOMES, type CatchUpResult, catchUpState, copyIdOf, type CopyBehindCause, memberState } from "./store-catch-up-state";
import { runWorkspaceLocalGit } from "./workspace-local-git";
import { withWorkspacePermissionLock } from "./workspace-permission-lock";
import { isWorkspaceBeingProvisioned, isWorkspaceBeingReaped } from "./workspace-reap-guard";
import { isGitDataStoreEnabled } from "./workspace-resolver";
import { resolveWorktreeId } from "./worktree-write-lease";

const log = createChildLogger("store-catch-up");

const LIMITS = {
  /** A start within this time takes over the last result, if it is one of those that `CATCH_UP_OUTCOMES` allows. */
  reuseMs: 60_000,
  /** The network phase, counted from arrival in the copy's queue. */
  networkMs: 45_000,
  gitLockWaitMs: 15_000,
  /** The checks under the locks, once both are held. */
  checksMs: 20_000,
  /** How long another git process may hold one of git's own lock files. */
  lockFileMs: 2_000,
  /** Long, because a merge that is killed can leave half-written files. */
  mergeMs: 120_000,
  mergeKillAfterMs: 5_000,
};
let limits = LIMITS;

/** @internal test seam; `null` restores production's. */
export function __setCatchUpLimitsForTests(changed: Partial<typeof LIMITS> | null): void {
  limits = { ...LIMITS, ...changed };
}

const LOCAL_GIT_MS = 30_000;
const DEEPEN_COMMITS = 200;
const DEEPEN_MAX_BRANCHES = 20;
/** How long a look at many files may keep the process from its other work (Y1). */
const WITHOUT_PAUSE_MS = 10;
const HEADS = "refs/heads/";
const STORED = "refs/remotes/git-data/";
const ORIGIN = "refs/remotes/origin/";

export interface ExistingCopy {
  userId: string;
  workspaceId: string;
  workspacePath: string;
  /** Asked only when the histories cannot be compared without fetching more of them from GitHub. */
  installationId: () => Promise<number | null>;
}

/**
 * Bring this copy up to the user's saved work, if nothing of the user's is in the way. Call it for a valid copy, before the clone
 * step, the card and the agent text, and wait for it. Starts that overlap share one run. Never throws.
 */
export async function bringCopyUpToSavedWork(copy: ExistingCopy): Promise<CatchUpResult> {
  if (!isGitDataStoreEnabled()) return { outcome: "skipped" };
  const copyId = copyIdOf(copy.workspacePath);
  if (copyId === null) return { outcome: "skipped" };
  const member = memberState(copy.workspaceId, copy.userId);
  if (member.running) return member.running;
  const { last } = member;
  if (last?.copyId === copyId && performance.now() - last.endedAt < limits.reuseMs && canBeReused(last.result)) return last.result;
  member.running = new CatchUp(copy, copyId).run().finally(() => {
    delete member.running;
  });
  return member.running;
}

const canBeReused = (r: CatchUpResult): boolean =>
  CATCH_UP_OUTCOMES[r.outcome].reuse && !(r.outcome === "copy_behind" && r.cause === "local_change");

/** A step that failed or ran out of time. The copy was not changed, except at the step `verify`: then the merge has run. */
class StepFailed extends Error {
  constructor(readonly step: string) {
    super(`store catch-up: ${step} failed`);
    this.name = "StepFailed";
  }
}

class StoreFetchFailed extends Error {
  constructor(readonly reason: unknown) {
    super("store catch-up: the saved work could not be fetched");
    this.name = "StoreFetchFailed";
  }
}

const result = (outcome: Exclude<CatchUpResult["outcome"], "copy_behind">): CatchUpResult => ({ outcome });
const behind = (cause: CopyBehindCause): CatchUpResult => ({ outcome: "copy_behind", cause });

/** The copy is behind: what the second phase works with. Commit ids, because a ref can move between the phases. */
interface Behind {
  readonly branch: string;
  readonly tip: string;
}

const exitCode = (err: unknown): unknown => (err as { code?: unknown } | null)?.code;
const stderrOf = (err: unknown): string => String((err as { stderr?: unknown } | null)?.stderr ?? "");
const sleep = (ms: number) => new Promise<void>((resolve) => setTimeout(resolve, ms));

class CatchUp {
  private readonly startedAt = performance.now();
  private readonly erasedAtStart: boolean;
  /** For the log line of a failure. */
  private step = "start";
  private deadline = Infinity;
  private lastPause = 0;
  /** The user's saved branches, read before another member of the workspace can fetch theirs over them. */
  private stored = new Map<string, string>();
  private branch: string | null = null;
  /** The copy diverged and we already know: the saved work is on a local rescue branch, and setting it aside alerted. */
  private setAside = false;
  /** The store answered, and it has no saved version of this branch. */
  private nothingSaved = false;

  constructor(private readonly copy: ExistingCopy, private readonly copyId: string) {
    this.erasedAtStart = hasWorkspaceErasureTombstone(copy.workspaceId) !== false;
  }

  async run(): Promise<CatchUpResult> {
    const member = memberState(this.copy.workspaceId, this.copy.userId);
    let outcome: CatchUpResult;
    let failure: unknown;
    try {
      outcome = await this.compareAndForward();
    } catch (err) {
      failure = err;
      const store = err instanceof StoreFetchFailed || (err instanceof StepFailed && err.step === "fetch");
      outcome = result(store ? "store_unavailable" : "copy_update_failed");
    }
    try {
      outcome = await this.finish(outcome, failure);
    } catch (err) {
      this.warn(err);
    }
    // `not_compared` says nothing about the earlier result, so the agent still knows its cause.
    if (outcome.outcome !== "skipped" && outcome.outcome !== "not_compared") {
      member.last = { result: outcome, endedAt: performance.now(), copyId: this.copyId };
    }
    return outcome;
  }

  private async compareAndForward(): Promise<CatchUpResult> {
    const { workspacePath } = this.copy;
    this.step = "network_queue";
    this.deadline = this.startedAt + limits.networkMs;
    const compared = await runQueued(
      catchUpState().networkQueues,
      workspacePath,
      () => this.withinDeadline((signal) => this.fetchAndCompare(signal)),
      this.remaining(),
    );
    if (compared === WORKSPACE_GIT_LOCK_TIMEOUT) throw new StepFailed(this.step);
    if ("outcome" in compared) return compared;

    this.step = "locks";
    this.deadline = Infinity;
    const done = await withWorkspacePermissionLock(workspacePath, () =>
      withWorkspaceGitLock(workspacePath, () => this.forward(compared), { waitMs: limits.gitLockWaitMs }),
    );
    if (done === WORKSPACE_GIT_LOCK_TIMEOUT) throw new StepFailed("git_lock");
    return done;
  }

  // ---- The network phase -----------------------------------------------------------------------------------------------------

  private async fetchAndCompare(signal: AbortSignal): Promise<CatchUpResult | Behind> {
    const { workspacePath } = this.copy;
    if (!this.stillThisCopy()) return result("skipped");
    this.step = "read_branch";
    const at = await this.checkedOut();
    if (at === null) return this.notCompared("no_branch");
    const { branch, head } = at;
    this.branch = branch;
    this.step = "config";
    try {
      // `fetchStoreHeads` and `deepen` ask again directly before each request. First here, so that it is the copy's fault.
      await assertNoUrlRewriteAsync(workspacePath);
    } catch (err) {
      if (signal.aborted) throw err;
      this.warn(err);
      return behind("filter_config");
    }
    this.step = "read_branch";
    // Our own namespace. A fetch onto a symbolic ref changes nothing and exits 0, so the copy would count as current (R8).
    if ((await this.ask(["symbolic-ref", "-q", STORED + branch])) !== null) await this.git(["symbolic-ref", "--delete", STORED + branch]);

    this.step = "fetch";
    const nothing = await this.fetchSavedWork(signal);
    if (nothing !== null) return nothing;
    this.step = "compare";
    for (const [ref, id] of await this.refs(STORED)) this.stored.set(ref, id);
    const tip = this.stored.get(branch);
    if (tip === undefined) {
      this.nothingSaved = true;
      return this.notCompared("no_saved_version");
    }
    await this.git(["cat-file", "-e", `${tip}^{commit}`]);

    let position = await this.compare(head, tip);
    if (position === "neither") {
      if ((await this.reflog(HEADS + branch)).some((entry) => entry.id === tip)) return result("undone");
      if ((await this.refs(HEADS)).some(([name, id]) => isRescueBranchName(name) && id === tip)) {
        this.setAside = true;
        return result("copy_diverged");
      }
      const member = memberState(this.copy.workspaceId, this.copy.userId);
      const pair = `${this.copyId} ${head} ${tip}`;
      if (member.uncomparable === pair) return result("copy_diverged");
      // The clones are shallow, so the commit that joins the two histories can be missing here.
      this.step = "deepen";
      try {
        await this.deepen(branch, signal);
      } catch (err) {
        if (signal.aborted) throw err;
        this.warn(err);
        return result("copy_diverged"); // The pair is not kept, so a later start tries again (R20).
      }
      this.step = "compare";
      position = await this.compare(head, tip);
      if (position === "neither") member.uncomparable = pair;
    }
    if (position === "neither") return result("copy_diverged");
    return position === "ahead" ? result("current") : { branch, tip };
  }

  /** Null when the saved branches are here; a result when there is nothing to fetch. */
  private async fetchSavedWork(signal: AbortSignal): Promise<CatchUpResult | null> {
    const { userId, workspaceId, workspacePath } = this.copy;
    const attempt = () => fetchStoreHeads({ userId, workspaceId, workspacePath, worktreeId: resolveWorktreeId(userId) }, signal);
    const lockHeld = (err: unknown) => /shallow file has changed|shallow\.lock|cannot lock ref/.test(stderrOf(err));
    try {
      try {
        await attempt();
      } catch (err) {
        // The user's own git held a lock for a moment (S13).
        if (!lockHeld(err)) throw err;
        await sleep(1_000);
        await attempt();
      }
      return null;
    } catch (err) {
      if (isFirstSessionStoreMiss(err)) return this.notCompared("no_saved_version");
      if (isConfirmedNonMember(err)) return result("not_compared"); // The check has reported it.
      // A fault of this copy: a lock that stays, a config that changed since the check, or a `.git` that we refuse.
      if (lockHeld(err) || ["GitDataUrlRewriteError", "HostGitRefusedError"].includes(gitErrorName(err))) throw err;
      throw new StoreFetchFailed(err);
    }
  }

  /**
   * Fetch older commits of the branches this copy knows, from the address on the workspace's row (C2, Q4). The copy's config could
   * send the request elsewhere, so it is checked before each call, and the token reads this one repository only (S1).
   */
  private async deepen(branch: string, signal: AbortSignal): Promise<void> {
    if ((await this.git(["rev-parse", "--is-shallow-repository"])) !== "true") return;
    const { userId, workspaceId, workspacePath } = this.copy;
    const installationId = await this.copy.installationId();
    if (installationId === null) throw new Error("no GitHub installation");
    const { url, owner, repo } = await resolveRepoUrl(userId, workspaceId);
    const github = async (args: string[]) => {
      await assertNoUrlRewriteAsync(workspacePath);
      if ((await matchingConfigKeys(workspacePath, "^http\\.")).length > 0) throw new Error("the copy's config has an http key");
      signal.throwIfAborted();
      const out = await gitWithInstallationAuth(args, installationId, {
        cwd: workspacePath,
        timeout: cappedTimeout(LOCAL_GIT_MS, this.remaining()),
        signal,
        noLazyFetch: true,
        scope: { owner, repo, permissions: GIT_READ_TOKEN_PERMISSIONS },
      });
      return out.toString();
    };

    const names = await this.branchesOnGitHub(branch);
    // One name that is gone fails a whole fetch, so ask first. `main` would also match `feature/main`, hence the full names.
    const listed = new Map<string, string>();
    for (const line of (await github(["ls-remote", "--heads", url, ...names.map((n) => HEADS + n)])).split("\n")) {
      const [id, ref] = line.split("\t");
      const name = ref?.slice(HEADS.length);
      if (name !== undefined && names.includes(name)) listed.set(name, id);
    }
    if (listed.size === 0) throw new Error("GitHub has none of the copy's branches");
    await github([
      "fetch",
      `--deepen=${DEEPEN_COMMITS}`,
      "--no-tags",
      "--no-recurse-submodules",
      "--no-auto-maintenance",
      "--no-write-fetch-head",
      url,
      ...[...listed.keys()].map((n) => `+${HEADS}${n}:${ORIGIN}${n}`),
    ]);
    // A shallow fetch that git refuses can still exit 0.
    const landed = new Map(await this.refs(ORIGIN));
    if ([...listed].some(([name, id]) => landed.get(name) !== id)) throw new Error("a branch did not land");
  }

  /** The current branch, the default branch, then the others. Never a symbolic ref: a fetch would write to its target (R8). */
  private async branchesOnGitHub(branch: string): Promise<string[]> {
    const defaultRef = await this.ask(["symbolic-ref", "-q", `${ORIGIN}HEAD`]);
    const known = (await this.refs(ORIGIN)).map(([name]) => name);
    const first = defaultRef?.startsWith(ORIGIN) ? [branch, defaultRef.slice(ORIGIN.length)] : [branch];
    const names: string[] = [];
    for (const name of new Set([...first, ...known])) {
      if (names.length === DEEPEN_MAX_BRANCHES) break;
      try {
        validateBranchFormat(name);
      } catch {
        continue;
      }
      if (name !== "HEAD" && (await this.ask(["symbolic-ref", "-q", ORIGIN + name])) === null) names.push(name);
    }
    return names;
  }

  // ---- Under both locks ------------------------------------------------------------------------------------------------------

  private async forward({ branch, tip }: Behind): Promise<CatchUpResult> {
    const { workspacePath } = this.copy;
    const { brokenMerges } = catchUpState();
    this.deadline = performance.now() + limits.checksMs;
    this.step = "compare_again";
    if (!this.stillThisCopy()) return result("skipped");
    const at = await this.checkedOut();
    if (at?.branch !== branch) return result("not_compared");
    const { head } = at;
    const position = await this.compare(head, tip);
    if (position === "ahead") return result("current");
    this.step = "reflog";
    const undo = await this.undone(branch, head, tip);
    if (undo === "undone") return result("undone");
    if (position === "neither") return result("copy_diverged");
    if (undo === "unknown") return behind("undo_unknown");
    // The files of a merge that did not finish would look like the user's changes, until the copy has that version (R13, S5c, V2).
    const broken = brokenMerges.get(this.copyId);
    if (broken !== undefined) {
      if ((await this.compare(head, broken)) !== "ahead") throw new StepFailed("broken_merge_before");
      brokenMerges.delete(this.copyId);
    }

    this.step = "local_changes";
    if (await this.operationUnfinished()) {
      await pinInterruptedAutostash(workspacePath);
      return behind("local_change");
    }
    // Before the look at the files: who holds such a lock may be staging something.
    this.step = "git_lock_file";
    await this.waitForLockFiles(branch);
    this.step = "config";
    if (await this.isSparse()) return behind("filter_config");
    this.step = "local_changes";
    if (await this.deletionInTheWay(head, tip)) return behind("local_change");

    // Last, because every wait widens the gap to the merge.
    this.step = "config";
    if (!this.stillThisCopy()) return result("skipped");
    if (await this.configIsUnsafe(branch)) return behind("filter_config");

    this.step = "checks_timeout";
    this.remaining();
    this.step = "merge";
    this.deadline = Infinity;
    try {
      await this.merge(branch, tip);
    } catch (err) {
      const stderr = stderrOf(err);
      if (exitCode(err) === 1 && /would be (?:overwritten|removed) by merge|would lose untracked files in them/.test(stderr)) {
        return behind("local_change");
      }
      // git writes the files first and the branch last. Without its lock file it has written nothing, or the next merge finishes what
      // it began, unless the saved work changed the same file again or made a file of a folder: that reads as a local change. After
      // every other end some files can be of the saved version.
      const { killed, signal } = err as { killed?: unknown; signal?: unknown };
      // git refuses a saved path with a `.git` in it before it writes anything, so a name that looks like this does no harm.
      if (/Unable to create '.*\/\.git\/.*\.lock'/.test(stderr)) this.step = "git_lock_file";
      else if (killed || signal || typeof exitCode(err) === "number") brokenMerges.set(this.copyId, tip);
      throw err;
    }
    this.step = "verify";
    const now = await this.checkedOut();
    if (now?.branch !== branch || now.head !== tip) throw new StepFailed(this.step);
    return result("forwarded");
  }

  /**
   * Whether the user took saved work back in this copy (C1, Q6b): `undone`, the saved tip itself; `unknown`, a commit on the way to
   * it, or the branch's log cannot show it. git deletes old entries, so an undo of long ago can read as `no` (#15102).
   */
  private async undone(branch: string, head: string, tip: string): Promise<"undone" | "unknown" | "no"> {
    const ref = HEADS + branch;
    const entries = await this.reflog(ref);
    if (entries.some((entry) => entry.id === tip)) return "undone";
    const incoming = new Set((await this.git(["rev-list", `${head}..${tip}`])).split("\n"));
    if (entries.length === 0 || entries.some((entry) => incoming.has(entry.id))) return "unknown";
    // git answers for the entry before the oldest one only when older entries were cut off.
    try {
      await this.git(["rev-parse", "-q", "--verify", `${ref}@{${entries.length}}`]);
      return "unknown";
    } catch (err) {
      if (exitCode(err) !== 128 && exitCode(err) !== 1) throw err;
    }
    // A branch that was deleted and made again has a new log; HEAD's log still shows the old one's commits.
    if (entries.at(-1)?.subject.startsWith("clone:")) return "no";
    return (await this.reflog("HEAD")).some((entry) => entry.id === tip || incoming.has(entry.id)) ? "unknown" : "no";
  }

  /** A merge, cherry-pick, revert or patch series that the user (or a killed process) has not finished (R5). */
  private async operationUnfinished(): Promise<boolean> {
    const files = ["MERGE_HEAD", "MERGE_AUTOSTASH", "CHERRY_PICK_HEAD", "REVERT_HEAD", "rebase-apply", "rebase-merge"];
    if (files.some((name) => this.gitFileExists(name))) return true;
    return (await this.git(["ls-files", "-u", "-z"])) !== "";
  }

  /**
   * Whether the merge would undo something of the user's while git exits 0. git changes only the paths that differ between the two
   * commits, and what lies above or below them. What stands exactly there it compares; around it, not always. So (V1, W1, X1):
   * - Index: above and below such a path nothing may be staged that the saved work does not have. git would drop it.
   * - Disk, because the index can be told to hide a change (R6): a file that the merge would write is not deleted here; no file or
   *   link stands in the place of a recorded repository or of a folder above it; and a folder in the place of a file, a link or a
   *   new submodule holds only files that the saved work deletes, and empty folders. No `.git`, except a repository where a new
   *   submodule comes: git still shows it, and the agent's sandbox cannot move it (Y3).
   * Every loop over paths pauses, and ends with the time for the checks. So it needs no limit of its own (Y1).
   */
  private async deletionInTheWay(head: string, tip: string): Promise<boolean> {
    // latin1 keeps every byte of a path. Without `--ignore-submodules=none` the copy's `.gitmodules` can leave a repository out.
    const list = async (...args: string[]) =>
      (await this.gitRaw([...args, "-z", "--no-renames", "--ignore-submodules=none"])).toString("latin1").split("\0");
    // `:<old mode> <new mode> <ids and a letter>`, then the path. Nobody reads the ids; short ones let a longer list fit.
    const fields = await list("diff-tree", "-r", "--raw", "--abbrev=4", head, tip);
    const changed: { path: string; oldMode: string; newMode: string }[] = [];
    for (let i = 0; i + 1 < fields.length; i += 2) {
      changed.push({ path: fields[i + 1], oldMode: fields[i].slice(1, 7), newMode: fields[i].slice(8, 14) });
    }

    const entriesNotIn = (commit: string) => list("diff-index", "--cached", "--name-only", commit);
    const notSaved = new Set(await entriesNotIn(tip));
    const staged = new Set((await entriesNotIn(head)).filter((path) => notSaved.has(path)));
    const foldersAbove = (path: string): string[] => {
      const dirs: string[] = [];
      for (let at = path.lastIndexOf("/"); at > 0; at = path.lastIndexOf("/", at - 1)) dirs.push(path.slice(0, at));
      return dirs;
    };
    const aboveStaged = new Set<string>();
    for (const path of staged) {
      await this.pause();
      for (const dir of foldersAbove(path)) aboveStaged.add(dir);
    }
    for (const { path } of staged.size > 0 ? changed : []) {
      await this.pause();
      if (aboveStaged.has(path) || foldersAbove(path).some((dir) => staged.has(dir))) return true;
    }

    const root = this.copy.workspacePath;
    const realDirs = new Map<string, boolean>([["", true]]);
    const onDisk = (path: string) => Buffer.concat([Buffer.from(`${root}/`), Buffer.from(path, "latin1")]);
    const stat = async (path: string) => {
      await this.pause();
      try {
        return lstatSync(onDisk(path));
      } catch (err) {
        if (exitCode(err) === "ENOENT" || exitCode(err) === "ENOTDIR") return null;
        throw err;
      }
    };
    const inRealDir = async (path: string): Promise<boolean> => {
      const dir = path.slice(0, Math.max(0, path.lastIndexOf("/")));
      let real = realDirs.get(dir);
      if (real === undefined) realDirs.set(dir, (real = (await inRealDir(dir)) && (await stat(dir))?.isDirectory() === true));
      return real;
    };
    const [none, submodule] = ["000000", "160000"];
    /** What the last commit has and the saved work does not. git compares a file of these itself before it deletes it. */
    const committed = new Set(changed.filter((c) => c.newMode === none).map((c) => c.path));
    const holdsMore = async (top: string): Promise<boolean> => {
      const dirs = [top];
      for (const dir of dirs) {
        for await (const { name } of await opendir(onDisk(dir), { encoding: "latin1" })) {
          const path = `${dir}/${name}`;
          if (name === ".git") return true;
          if ((await stat(path))?.isDirectory()) dirs.push(path);
          else if (!committed.has(path)) return true;
        }
      }
      return false;
    };
    /**
     * git itself can read its config, its index, and the commit and the folder list of its `HEAD`, if it has a commit. If not,
     * `git status` would fail in the whole copy (X9, AN15).
     */
    const isRepository = async (dir: string): Promise<boolean> => {
      const cwd = onDisk(dir).toString();
      const timeout = cappedTimeout(LOCAL_GIT_MS, this.remaining());
      try {
        await runWorkspaceLocalGit(["ls-files", "-z", "--", ".git"], { cwd, timeout });
        const hasCommit = await runWorkspaceLocalGit(["rev-parse", "--verify", "--quiet", "HEAD"], { cwd, timeout }).then(
          () => true,
          (err) => {
            if (exitCode(err) === 1) return false;
            throw err;
          },
        );
        if (hasCommit) await runWorkspaceLocalGit(["cat-file", "-e", "HEAD^{tree}"], { cwd, timeout });
        return true;
      } catch {
        this.remaining();
        return false;
      }
    };
    for (const { path, oldMode, newMode } of changed) {
      // Also for a file that the saved work deletes: a folder that we cannot read has to stop here, not in the middle of a merge.
      const there = await stat(path);
      const found = (await inRealDir(path)) ? there : null;
      if (oldMode === submodule && there !== null && !found?.isDirectory()) return true;
      if (newMode === none) continue;
      if (oldMode !== none && (found === null || found.isDirectory() !== (oldMode === submodule))) return true;
      if (!found?.isDirectory() || (newMode === submodule && (oldMode === submodule || (await isRepository(path))))) continue;
      if (await holdsMore(path)) return true;
    }
    return false;
  }

  /** In a sparse copy git overwrites an untracked file, and a file that the user deleted looks like one that git left out (X2). */
  private async isSparse(): Promise<boolean> {
    return (await this.ask(["config", "--type=bool", "--get", "core.sparseCheckout"])) === "true";
  }

  /** Another git process may hold a lock file for a moment. One that stays is never removed. */
  private async waitForLockFiles(branch: string): Promise<void> {
    const until = performance.now() + limits.lockFileMs;
    while (["index.lock", "HEAD.lock", `${HEADS}${branch}.lock`].some((name) => this.gitFileExists(name))) {
      if (performance.now() >= until) throw new StepFailed(this.step);
      await sleep(50);
    }
  }

  /**
   * `filter.*` or a hook in the copy's config, merge options that `merge` cannot pin (Y2), or a config that could not be read in
   * time (C3, S4, S6).
   */
  private async configIsUnsafe(branch: string): Promise<boolean> {
    try {
      // Only the prefix is git's to match: its regular expression stops at a byte that is not valid text (SEC1).
      const keys = await matchingConfigKeys(this.copy.workspacePath, "^(filter|hook|branch)\\.");
      const options = branch.includes("=") ? `branch.${branch}.mergeoptions` : null;
      return keys.some((key) => key === options || key.startsWith("hook.") || /^filter\..*\.(clean|smudge|process)$/s.test(key));
    } catch (err) {
      this.warn(err);
      return true;
    }
  }

  /**
   * The only merge of this file. Every flag stops git from changing a file of the user's while it exits 0 (C3, Q3, S7), except
   * above and below the paths that the saved work changes, where `deletionInTheWay` looks.
   */
  private async merge(branch: string, tip: string): Promise<void> {
    const pins = ["core.trustctime=true", "core.checkStat=default", "core.fileMode=true", "submodule.recurse=false", "pull.twohead=ort"];
    // git splits `-c` at the first `=`, so such a branch name has no pin: `configIsUnsafe` refuses its options.
    if (!branch.includes("=")) pins.push(`branch.${branch}.mergeoptions=`);
    await runWorkspaceLocalGit(
      [
        ...MERGE_CONFIG_PINS,
        ...pins.flatMap((pin) => ["-c", pin]),
        "merge",
        "--ff-only",
        "--no-squash",
        "--commit",
        "--no-overwrite-ignore",
        "--no-autostash",
        tip,
      ],
      { cwd: this.copy.workspacePath, timeout: limits.mergeMs, killAfterTermMs: limits.mergeKillAfterMs },
    );
  }

  // ---- The marker and the event ----------------------------------------------------------------------------------------------

  private async finish(outcome: CatchUpResult, failure: unknown): Promise<CatchUpResult> {
    const { userId, workspaceId } = this.copy;
    switch (outcome.outcome) {
      case "skipped":
        return outcome;
      case "not_compared":
        if (this.nothingSaved) await this.clearCard();
        return outcome;
      case "current":
      case "undone":
      case "forwarded":
        if (outcome.outcome === "forwarded") reportCopyForwarded(performance.now() - this.startedAt);
        await this.clearCard();
        return outcome;
    }
    // Nothing between this check and the marker may wait: an erasure must not find a marker written after it (R10).
    if (!this.stillThisCopy()) return result("skipped");
    writeGitDataMarker("overlay-pending", workspaceId, resolveWorktreeId(userId));
    if (outcome.outcome === "copy_behind") {
      reportCopyNotCurrent({ reason: "copy_behind", cause: outcome.cause, userId });
    } else if (outcome.outcome === "store_unavailable") {
      const reason = failure instanceof StoreFetchFailed ? failure.reason : failure;
      this.warn(reason);
      // A fault of the host key has its own alert already.
      if (!classifyGitDataPinFault(reason, "git")) {
        reportGitDataUnavailable({ reason: classifyGitDataUnavailable(reason, "git") ?? "other", phase: "session_start", userId });
      }
    } else {
      if (failure !== undefined) this.warn(failure);
      if (!this.setAside) reportCopyNotCurrent({ reason: outcome.outcome, userId });
    }
    return outcome;
  }

  /** The copy is current, or its branch was never saved. So an earlier card can go, unless another branch of it is behind (C5, R2, R16, W5). */
  private async clearCard(): Promise<void> {
    const { userId, workspaceId, workspacePath } = this.copy;
    const worktreeId = resolveWorktreeId(userId);
    if (!hasGitDataMarker("overlay-pending", workspaceId, worktreeId)) return;
    this.deadline = performance.now() + limits.checksMs;
    this.step = "other_branches";
    const reason = hasLocalStoreTipBranch(workspacePath)
      ? "rescue_branch"
      : (await this.anotherBranchIsBehind())
        ? "other_branch_behind"
        : null;
    if (reason !== null) {
      log.warn({ op: "store-catch-up-card-stays", reason }, "a card stays, because other saved work of the user is not loaded");
    } else if (this.stillThisCopy()) {
      clearGitDataMarker("overlay-pending", workspaceId, worktreeId);
    }
  }

  /** Or has diverged: the next save keeps both versions, on a rescue branch (V6). */
  private async anotherBranchIsBehind(): Promise<boolean> {
    for (const [name, id] of await this.refs(HEADS)) {
      const tip = this.stored.get(name);
      if (name === this.branch || tip === undefined || tip === id) continue;
      if ((await this.compare(id, tip)) === "ahead") continue;
      if (!(await this.reflog(HEADS + name)).some((entry) => entry.id === tip)) return true;
    }
    return false;
  }

  // ---- Helpers ---------------------------------------------------------------------------------------------------------------

  /** One WARN line for a copy that this step can never help, or that had a card (OB6). */
  private notCompared(reason: "no_branch" | "no_saved_version"): CatchUpResult {
    const { userId, workspaceId } = this.copy;
    if (reason === "no_branch" || hasGitDataMarker("overlay-pending", workspaceId, resolveWorktreeId(userId))) {
      log.warn({ op: "store-catch-up-not-compared", reason }, "a working copy was not compared with the user's saved work");
    }
    return result("not_compared");
  }

  /** Not erased, being erased, set up or replaced by another clone since the start (R10). */
  private stillThisCopy(): boolean {
    const { workspaceId, workspacePath } = this.copy;
    if (isWorkspaceBeingReaped(workspaceId) || isWorkspaceBeingProvisioned(workspaceId)) return false;
    if (copyIdOf(workspacePath) !== this.copyId) return false;
    return this.erasedAtStart || hasWorkspaceErasureTombstone(workspaceId) !== true;
  }

  /** The branch and its commit, or null when the copy is detached or has no commit. Never git's short name: a tag can share it. */
  private async checkedOut(): Promise<{ branch: string; head: string } | null> {
    const ref = await this.ask(["symbolic-ref", "-q", "HEAD"]);
    if (!ref?.startsWith(HEADS)) return null;
    const head = await this.ask(["rev-parse", "-q", "--verify", ref]);
    return head === null ? null : { branch: ref.slice(HEADS.length), head };
  }

  /** Where `head` stands, seen from `tip`. */
  private async compare(head: string, tip: string): Promise<"ahead" | "behind" | "neither"> {
    if ((await this.ask(["merge-base", "--is-ancestor", tip, head])) !== null) return "ahead";
    return (await this.ask(["merge-base", "--is-ancestor", head, tip])) !== null ? "behind" : "neither";
  }

  /** The commits a ref pointed at, newest first. Without `--no-show-signature` the copy's config could run its own gpg (R7). */
  private async reflog(ref: string): Promise<{ id: string; subject: string }[]> {
    // Without `--encoding` the copy's config could make the ids unreadable, and an undo would not be seen (V3).
    const out = await this.git(["log", "-g", "--no-show-signature", "--encoding=UTF-8", "--format=%H %gs", ref, "--"]);
    const entries = out === "" ? [] : out.split("\n").map((line) => ({ id: line.slice(0, 40), subject: line.slice(41) }));
    if (entries.some((entry) => !HEX40.test(entry.id))) throw new Error("the log of a ref could not be read");
    return entries;
  }

  /** The refs below `prefix`, without it, and their ids. */
  private async refs(prefix: string): Promise<[name: string, id: string][]> {
    const out = await this.git(["for-each-ref", "--format=%(objectname) %(refname)", prefix]);
    return out === "" ? [] : out.split("\n").map((line) => [line.slice(41 + prefix.length), line.slice(0, 40)]);
  }

  private gitFileExists(name: string): boolean {
    try {
      lstatSync(join(this.copy.workspacePath, ".git", name));
      return true;
    } catch (err) {
      if (exitCode(err) === "ENOENT" || exitCode(err) === "ENOTDIR") return false;
      throw err;
    }
  }

  /** Call it in each loop over files: the process does its other work in between, and the deadline ends the loop (Y1). */
  private async pause(): Promise<void> {
    if (performance.now() - this.lastPause < WITHOUT_PAUSE_MS) return;
    this.remaining();
    await new Promise((resolve) => setImmediate(resolve));
    this.lastPause = performance.now();
  }

  /** Milliseconds until the deadline. Throws when there are none. */
  private remaining(): number {
    const left = this.deadline - performance.now();
    if (left <= 0) throw new StepFailed(this.step);
    return left;
  }

  /** `fn`, given up at the deadline. What still runs then ends at its next command. */
  private async withinDeadline<T>(fn: (signal: AbortSignal) => Promise<T>): Promise<T> {
    const signal = AbortSignal.timeout(Math.ceil(this.remaining()));
    const expired = new Promise<never>((_, reject) => {
      signal.addEventListener("abort", () => reject(new StepFailed(this.step)), { once: true });
    });
    return Promise.race([fn(signal), expired]);
  }

  private gitRaw(args: string[]): Promise<Buffer> {
    return runWorkspaceLocalGit(args, { cwd: this.copy.workspacePath, timeout: cappedTimeout(LOCAL_GIT_MS, this.remaining()) });
  }

  private async git(args: string[]): Promise<string> {
    return (await this.gitRaw(args)).toString().replace(/\n$/, "");
  }

  /** Null when git answers "no" (exit 1). Every other failure is thrown: it is not an answer. */
  private async ask(args: string[]): Promise<string | null> {
    try {
      return await this.git(args);
    } catch (err) {
      if (exitCode(err) === 1) return null;
      throw err;
    }
  }

  /** The step and git's exit code or signal; git's message would name the workspace. */
  private warn(err: unknown): void {
    log.warn(
      { op: "store-catch-up", step: err instanceof StepFailed ? err.step : this.step, errName: gitErrorName(err), ...gitErrorFacts(err) },
      "a step of bringing a working copy up to the user's saved work failed",
    );
  }
}
