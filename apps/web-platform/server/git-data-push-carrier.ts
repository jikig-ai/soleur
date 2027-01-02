/**
 * The helper commit of a git-data save (#15060, ADR-068 addendum 2027-01-01).
 *
 * The git-data store is shallow on purpose. git takes it that whoever holds a commit holds its whole history, so a push of
 * a merge whose other parent forked below the store's start leaves out objects the store never had, and the store refuses
 * it. Such a save first pushes ONE commit that has every commit of the save as a parent, alone, with a temporary shallow
 * file ("the cut") that tells git where the store's history ends. The pushes that follow then find everything there.
 * One commit, because `receive-pack` stores only the first ref of a push that adds a boundary.
 *
 * This module decides whether a save needs the helper, builds it, and reads why a push failed. It runs no network git and
 * imports nothing from `git-data-replication.ts`, which owns the order of the pushes.
 */
import { HEX40 } from "./approval/workspace-head";
import { readShallow } from "./git-isolated-push-dir";

/** Local git in the workspace: resolves to stdout, rejects on any failure. */
export type CarrierGit = (args: string[]) => Promise<string>;

/** One ref of the save. `commit` is what `sha` peels to; for a tag on a blob or a tree that is no commit. */
export interface CarrierRef {
  sha: string;
  commit?: string;
}

/** Result of {@link planCarrier}: either no helper commit is needed, or the non-empty parents and optional shallow cut to push. */
export type CarrierPlan<R extends CarrierRef> =
  | { kind: "not-needed" }
  | {
      kind: "carry";
      /** The helper's parents; the first one gives its tree. */
      parents: [string, ...string[]];
      /** The cut. Absent when the workspace holds no tip of the store: its own `.git/shallow` then applies. */
      boundaries?: string[];
      /** Old refs over {@link CARRIER_MAX_OLD_COMMITS}: the helper does not bring their commits. */
      leftOut: R[];
    };

/** The one `--boundary` query takes at most this many ids. It cannot be split: a part would answer false new commits. */
export const CARRIER_MAX_QUERY_IDS = 20_000;
/** Each old commit in a repair sends a whole snapshot, so one repair takes at most this many. */
export const CARRIER_MAX_OLD_COMMITS = 100;
const LOOKUP_BATCH = 5_000;
/** An agent-written commit-graph or commit encoding must not change an answer or the helper's bytes. */
const PLAIN_GIT = ["-c", "core.commitGraph=false", "-c", "i18n.commitEncoding=UTF-8"];

const lines = (out: string): string[] => out.split("\n").filter((l) => l !== "");
const commitOf = (r: CarrierRef): string => r.commit ?? r.sha;

/** The store's refs from a full `ls-remote`: what each one peels to, and the raw objects under `ownPrefix`. */
function readListing(listing: string, ownPrefix: string): { tips: Set<string>; ownObjects: Set<string> } {
  const peeled = new Map<string, string>();
  const ownObjects = new Set<string>();
  for (const line of lines(listing)) {
    const m = /^([0-9a-f]{40})\t(refs\/\S+)$/.exec(line);
    if (!m) continue;
    const [, sha, ref] = m;
    if (ref.endsWith("^{}")) {
      peeled.set(ref.slice(0, -3), sha); // git prints this line after the tag's own
      continue;
    }
    peeled.set(ref, sha);
    if (ref.startsWith(ownPrefix)) ownObjects.add(sha);
  }
  return { tips: new Set(peeled.values()), ownObjects };
}

/** Those of `ids` that are commits in the workspace. Missing objects, blobs and trees drop out. Stops early if `maxTotal` is exceeded. */
async function commitsHere(git: CarrierGit, ids: readonly string[], maxTotal?: number): Promise<Set<string>> {
  const here = new Set<string>();
  for (let i = 0; i < ids.length; i += LOOKUP_BATCH) {
    const out = await git([...PLAIN_GIT, "rev-list", "--no-walk", "--ignore-missing", ...ids.slice(i, i + LOOKUP_BATCH)]);
    for (const id of lines(out)) here.add(id);
    if (maxTotal !== undefined && here.size > maxTotal) {
      throw new Error("git-data: too many ids for one boundary query");
    }
  }
  return here;
}

/**
 * Whether the save of `refs` needs the helper, and with which parents and cut.
 *
 * It does when the save has new commits and git would leave out or misplace something: an edge (an old parent of a new
 * commit) is not the object of a ref in the member's OWN namespace (a peer's ref can move before our push), or the new
 * commits hold a boundary of the workspace itself and the save has two or more refs (one such ref alone lands).
 *
 * `withOldRefs` is for the repair after a refusal: the helper then also brings refs that add no new commit (a tag below the
 * store's start), each named in the cut itself so that it costs one snapshot and not its history.
 */
export async function planCarrier<R extends CarrierRef>(
  git: CarrierGit,
  args: { gitDir: string; listing: string; ownPrefix: string; refs: readonly R[]; withOldRefs: boolean },
): Promise<CarrierPlan<R>> {
  const { gitDir, listing, ownPrefix, refs, withOldRefs } = args;
  const { tips, ownObjects } = readListing(listing, ownPrefix);
  const wanted = [...new Set(refs.map(commitOf))];
  const wantedHere = await commitsHere(git, wanted);
  const commits = wanted.filter((id) => wantedHere.has(id));
  const [firstCommit, ...restCommits] = commits;
  if (firstCommit === undefined) return { kind: "not-needed" };
  const remainingTips = [...tips].filter((id) => !wantedHere.has(id));
  const extraHere = await commitsHere(git, remainingTips, CARRIER_MAX_QUERY_IDS - commits.length);
  const held = [...tips].filter((id) => wantedHere.has(id) || extraHere.has(id));
  const own = lines(readShallow(gitDir) ?? "");

  if (held.length === 0) {
    const parents: [string, ...string[]] = [firstCommit, ...restCommits];
    const carry: CarrierPlan<R> = { kind: "carry", parents, leftOut: [] };
    if (withOldRefs) return carry;
    if (own.length === 0 || refs.length < 2) return { kind: "not-needed" };
    // Commits in `.git/shallow` have 0 parents in git's shallow graph, so `--max-parents=0` finds them without streaming full history.
    const roots = new Set(lines(await git([...PLAIN_GIT, "rev-list", "--max-parents=0", ...commits])));
    return own.some((id) => roots.has(id)) ? carry : { kind: "not-needed" };
  }

  if (commits.length + held.length > CARRIER_MAX_QUERY_IDS) throw new Error("git-data: too many ids for one boundary query");
  const fresh = new Set<string>();
  const edges: string[] = [];
  for (const line of lines(await git([...PLAIN_GIT, "rev-list", "--boundary", ...commits, "--not", ...held]))) {
    if (line.startsWith("-")) edges.push(line.slice(1));
    else fresh.add(line);
  }
  if (!withOldRefs) {
    const needed =
      fresh.size > 0 &&
      (edges.some((id) => !ownObjects.has(id)) || (refs.length >= 2 && own.some((id) => fresh.has(id))));
    if (!needed) return { kind: "not-needed" };
  }
  const old = commits.filter((id) => !fresh.has(id));
  const carried = withOldRefs ? old.slice(0, CARRIER_MAX_OLD_COMMITS) : [];
  const over = new Set(withOldRefs ? old.slice(CARRIER_MAX_OLD_COMMITS) : []);
  // An old commit that is not carried must not be a parent: the cut hides that the store has it, so git would send its history.
  const [firstParent, ...restParents] = [...commits.filter((id) => fresh.has(id)), ...carried];
  if (firstParent === undefined) return { kind: "not-needed" };
  return {
    kind: "carry",
    parents: [firstParent, ...restParents],
    boundaries: [...new Set([...held, ...edges, ...own, ...carried])],
    leftOut: refs.filter((r) => over.has(commitOf(r))),
  };
}

/**
 * Writes the helper commit and answers its id. Its tree is the first parent's, so no new tree is written. The identity is
 * fixed and never the user's. No ref of the workspace points to it, so the workspace's own gc removes it later.
 */
export async function makeCarrier(git: CarrierGit, parents: readonly [string, ...string[]]): Promise<string> {
  if (parents.length === 0) throw new Error("git-data: helper commit requires at least one parent");
  const out = await git([
    ...PLAIN_GIT,
    ...["author", "committer"].flatMap((who) => ["-c", `${who}.name=soleur`, "-c", `${who}.email=noreply@localhost`]),
    "commit-tree",
    `${parents[0]}^{tree}`,
    ...parents.flatMap((id) => ["-p", id]),
    "-m",
    "soleur: helper commit of a save",
  ]);
  const id = out.trim();
  if (!HEX40.test(id)) throw new Error("git-data: commit-tree did not answer a commit id");
  return id;
}

/** Why a store push failed, as a closed value for the reports. */
export type PushRefusal = "missing_objects" | "shallow_lock" | "timeout" | "connection" | "other";

const CONNECTION_RE = /^fatal: Could not read from remote repository\b/m;
const FENCE_RE = /^remote: git-data fence: |^ ! \[remote rejected\] \S+ -> \S+ \(pre-receive hook declined\)\s*$/m;
/** The store lacks something, but a helper cannot cure it: its own size limit, or an object the workspace itself lacks. */
const NOT_CURABLE_RE = /pack exceeds maximum allowed size|^(?:error|fatal): unable to read /m;
const LOCK_RE = /^(?:remote:\s+)?(?:fatal|error): (?:shallow file has changed since we read it|Unable to create '[^']*shallow\.lock': File exists)/m;
const MISSING_RE = /^remote:\s+(?:fatal|error): (?:pack has \d+ unresolved deltas?|unresolved delta|Could not read [0-9a-f]{40}\b|[^\n]*missing necessary objects)|^ ! \[remote rejected\] \S+ -> \S+ \((?:missing necessary objects|unpacker error)\)\s*$|^error: remote unpack failed: unpacker error/m;
/**
 * First significant diagnostic line in stderr. A local `fatal:` (other than connection/lock) or local config
 * `error: malformed/invalid value for ` exits local git before talking to the remote, so any later `remote:` line
 * is echoed from a multiline `.git/config` value rather than from the store.
 *
 * Accepted ADR-050 residual: `.git/config` is agent-writable in the user's own workspace, so a non-fatal git
 * `warning:` echoing a multiline value before a subsequent push failure can still inject text into stderr (bounded
 * to that workspace's own telemetry and single Guard-2-confined helper push; store-side `pre-receive` enforces leases).
 */
const FIRST_DIAG_RE =
  /^(?:(?:fatal|error): [^\n\r\u2028\u2029]*|remote:\s[^\n\r\u2028\u2029]*| ! \[remote rejected\] [^\n\r\u2028\u2029]*)/m;
const DISCONNECT_FATAL_RE = /^fatal: (?:the remote end hung up unexpectedly|send-pack: unexpected disconnect\b)/;
const REMOTE_ERROR_RE = /^error: (?:remote unpack failed: |Could not read [0-9a-f]{40}\b)/;

function isLocalAbort(stderr: string): boolean {
  const first = FIRST_DIAG_RE.exec(stderr)?.[0];
  if (first === undefined) return false;
  if (first.startsWith("fatal: ")) {
    return !CONNECTION_RE.test(first) && !LOCK_RE.test(first) && !DISCONNECT_FATAL_RE.test(first);
  }
  if (first.startsWith("error: ")) {
    return !REMOTE_ERROR_RE.test(first) && !LOCK_RE.test(first);
  }
  return false;
}

/** Extracts git's stderr (`string` or `Buffer`), never `err.message` (which embeds argv). */
const stderrText = (err: unknown): string => {
  if (typeof err !== "object" || err === null || !("stderr" in err)) return "";
  if (typeof err.stderr === "string") return err.stderr;
  return Buffer.isBuffer(err.stderr) ? err.stderr.toString("utf8") : "";
};

const isTimeout = (err: unknown): boolean =>
  typeof err === "object" && err !== null && "killed" in err && "code" in err && err.killed === true && err.code === null;

/** Classifies a failed store push error into a closed {@link PushRefusal} value from `err.stderr` and timeout flags only. */
export function pushRefusalOf(err: unknown): PushRefusal {
  if (isTimeout(err)) return "timeout"; // how execFile reports its own timeout
  const stderr = stderrText(err);
  if (isLocalAbort(stderr)) return "other";
  if (CONNECTION_RE.test(stderr)) return "connection";
  if (FENCE_RE.test(stderr) || NOT_CURABLE_RE.test(stderr)) return "other";
  if (LOCK_RE.test(stderr)) return "shallow_lock";
  return MISSING_RE.test(stderr) ? "missing_objects" : "other";
}

/** A failure that stops the whole save: no connection, no sign-in, or the store's fence said no. */
export function stopsTheSave(err: unknown): boolean {
  if (isTimeout(err)) return false;
  const stderr = stderrText(err);
  if (isLocalAbort(stderr)) return false;
  return CONNECTION_RE.test(stderr) || FENCE_RE.test(stderr);
}

/** A refusal that one helper commit can cure. */
export function helperCanCure(err: unknown): boolean {
  const refusal = pushRefusalOf(err);
  return refusal === "missing_objects" || refusal === "shallow_lock";
}

/**
 * The helper push (#15060): one ref, alone, under a lease on what the newest listing shows (`""` = no such ref).
 * It is the only push that may run with a cut.
 */
export function gitDataCarrierPushArgv(
  target: string,
  ref: { sha: string; storeRef: string; expect: string },
  pushOptions: readonly string[] = [],
): string[] {
  return ["push", `--force-with-lease=${ref.storeRef}:${ref.expect}`, target, `${ref.sha}:${ref.storeRef}`, ...pushOptions];
}

/** The helper ref's delete. It runs with an EMPTY shallow file: in a shallow workspace git breaks off a delete otherwise. */
export function gitDataCarrierDeleteArgv(
  target: string,
  ref: { storeRef: string; expect: string },
  pushOptions: readonly string[] = [],
): string[] {
  return ["push", `--force-with-lease=${ref.storeRef}:${ref.expect}`, target, `:${ref.storeRef}`, ...pushOptions];
}

/**
 * Guard 2 chokepoint (#15060): `shallowBoundaries` may ride ONLY a single-ref push or delete of this worktree's
 * `carry` ref with safe lease/push-option flags and the explicit server-derived `pushTarget`.
 */
export function assertCarrierTransportArgs(
  gitArgs: readonly string[],
  shallowBoundaries: readonly string[],
  pushTarget: string,
  carryRef: string,
): void {
  const positionals: string[] = [];
  let afterDashDash = false;
  let badFlag = gitArgs[0] !== "push";
  for (const tok of gitArgs.slice(1)) {
    if (!afterDashDash && tok === "--") {
      afterDashDash = true;
      continue;
    }
    if (!afterDashDash && tok.startsWith("-")) {
      if (tok.includes("\0") || !/^--(?:force-with-lease|push-option)=[^\s]+$/.test(tok)) {
        badFlag = true;
        break;
      }
      continue;
    }
    positionals.push(tok);
  }
  const refspec = positionals[1] ?? "";
  const validRefspec =
    shallowBoundaries.length === 0
      ? refspec === `:${carryRef}`
      : /^[0-9a-f]{40}:/.test(refspec) && refspec.slice(41) === carryRef;
  if (badFlag || positionals.length !== 2 || positionals[0] !== pushTarget || !validRefspec) {
    throw new Error("git-data: shallowBoundaries is permitted on a single-ref helper push or delete only");
  }
}
