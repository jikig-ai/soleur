/**
 * What GitHub says about a pull request just before its merge is approved, and again just before it is merged (#14893 Phase 3, Guard 3).
 * Measured answers: phase-0-measurements.md of feat-merge-only-approval. The rules that hold here:
 *
 *  - Only the merge state `CLEAN` is mergeable. Every other word, an unknown one included, is a refusal with its own text.
 *  - `CLEAN` says nothing about a merge queue, the branch rules, "Allow auto-merge" or a rule the App may skip: each is read on its own.
 *  - A read that fails is never read as "none": an error in a GraphQL answer, a 403 on the branch protection, a missing field.
 *  - The pull request and the members are read first and read again last. The questions between them name the pull request, not its
 *    version, so a pull request that changed meanwhile is refused.
 *  - The tokens name this one repository and can only read.
 *
 * It throws `MergeStateError` (the pull request cannot be merged, or a read failed), `MergeChangedError` (the approval no longer fits)
 * or `MergeReadAborted`. Names of checks, commits and files come from the repository: only check names leave this file, inside a
 * `MergeStateError` for the answer to the agent. Nothing of them is logged or reported.
 */
import { z } from "zod/v4";
import { MERGE_AREAS, MERGE_NOTICES, type MergeArea, type MergeCheckState, type MergeMethod, type MergeNotice } from "@/lib/approval-merge";
import { AGENT_AUTHOR_NAME } from "./agent-git-identity";
import { COMMIT_SHA_RE } from "./approval/canonical";
import { MergeReadAborted, MergeStateError, type MergeChangedCode, type MergeFinding, type MergeFindingCode, type MergeSubject } from "./approval/merge-refusal";
import { errorClass } from "./errno-code";
import { GITHUB_PLAN_403, githubApiGet, githubApiPost } from "./github-api";
import { customerAppId } from "./github-app";
import { delay, underDeadline } from "./github-retry";
import { areasOf, isWorkflowFile } from "./merge-file-areas";

/**
 * All reads before the card together, the wait for an undecided merge state included. The runner ends a conversation that is silent for
 * `DEFAULT_WALL_CLOCK_TRIGGER_MS`, and that time starts before these reads: they must end well before it, or nobody reads the refusal.
 */
export const CARD_READ_DEADLINE_MS = 60_000;
/** All reads of the second look together. */
const RECHECK_DEADLINE_MS = 90_000;
/** GitHub works out the merge state after the first question; one more question is asked after this. */
export const STATE_RETRY_MS = 10_000;
/** A new version without any check run is "no tests" only this long after the last change: the runs can still be on their way. */
export const CHECKS_SETTLE_MS = 120_000;
/** GitHub lists at most this many files and commits of a pull request. */
const MAX_FILES = 3_000;
const MAX_COMMITS = 250;
const PAGE = 100;
const REQUESTS_AT_ONCE = 5;
const MAX_CHECK_PAGES = 10;

/** The approval does not fit what GitHub says now. */
export class MergeChangedError extends Error {
  readonly name = "MergeChangedError";
  constructor(readonly code: Exclude<MergeChangedCode, "ended" | "repo_unverified">) {
    super(`merge approval no longer fits: ${code}`);
  }
}

export interface MergeChecks {
  readonly state: MergeCheckState;
  /** Check runs, and how many of them passed. Both 0 when GitHub shows no single one. */
  readonly total: number;
  readonly passed: number;
}

/** What the card shows and the approval binds, apart from the number and the method the agent named. */
export interface MergeFacts {
  readonly repo: string;
  readonly repoId: number;
  readonly headSha: string;
  readonly base: string;
  readonly baseSha: string;
  readonly checks: MergeChecks;
  readonly files: { readonly count: number; readonly added: number; readonly removed: number };
  readonly areas: Readonly<Record<MergeArea, number>>;
  readonly notices: readonly MergeNotice[];
}

/** What an approval fixed, for the second look. */
export interface ApprovedMerge {
  readonly repoId: number;
  readonly headSha: string;
  readonly baseSha: string;
  readonly checks: MergeChecks;
}

export interface MergeReadArgs {
  installationId: number | null;
  owner: string;
  repo: string;
  /** The session's validated default branch: the only base. */
  defaultBranch: string;
  number: number;
  method: MergeMethod;
  /** How many members the workspace has now. */
  countMembers: () => Promise<number>;
  signal?: AbortSignal;
}

const oid = z.string().regex(COMMIT_SHA_RE);
const count = z.number().int().nonnegative();

const QUERY = `query MergeState($owner: String!, $repo: String!, $number: Int!, $branch: String!) {
  repository(owner: $owner, name: $repo, followRenames: false) {
    databaseId nameWithOwner autoMergeAllowed squashMergeAllowed mergeCommitAllowed
    defaultBranchRef { name }
    mergeQueue(branch: $branch) { id }
    pullRequest(number: $number) {
      state isDraft isCrossRepository updatedAt changedFiles additions deletions
      mergeable mergeStateStatus reviewDecision headRefOid baseRefName
      baseRef { target { oid } }
      autoMergeRequest { enabledAt }
      commits(last: 1) { totalCount nodes { commit { oid message statusCheckRollup { state } } } }
    }
  }
}`;
const WORKFLOWS_QUERY = `query MergeWorkflows($owner: String!, $repo: String!, $head: String!, $base: String!) {
  repository(owner: $owner, name: $repo, followRenames: false) {
    head: object(expression: $head) { ... on Tree { entries { type } } }
    base: object(expression: $base) { ... on Tree { entries { type } } }
  }
}`;

const REPOSITORY = z.object({
  databaseId: z.number().int().positive(),
  nameWithOwner: z.string(),
  autoMergeAllowed: z.boolean(),
  squashMergeAllowed: z.boolean(),
  mergeCommitAllowed: z.boolean(),
  defaultBranchRef: z.object({ name: z.string() }),
  mergeQueue: z.object({}).nullable(),
  pullRequest: z.object({
    state: z.string(),
    isDraft: z.boolean(),
    isCrossRepository: z.boolean(),
    updatedAt: z.string().refine((s) => Number.isFinite(Date.parse(s))),
    changedFiles: count,
    additions: count,
    deletions: count,
    mergeable: z.string(),
    mergeStateStatus: z.string(),
    reviewDecision: z.string().nullable(),
    headRefOid: oid,
    baseRefName: z.string(),
    // The branch as it is now. The pull request's own base commit can be older.
    baseRef: z.object({ target: z.object({ oid }) }).nullable(),
    autoMergeRequest: z.object({}).nullable(),
    commits: z.object({
      totalCount: count,
      nodes: z
        .array(z.object({ commit: z.object({ oid, message: z.string(), statusCheckRollup: z.object({ state: z.string() }).nullable() }) }))
        .length(1),
    }),
  }),
});
type Repository = z.infer<typeof REPOSITORY>;

const CHECK_RUN = z.object({ name: z.string(), status: z.string(), conclusion: z.string().nullable() });
type CheckRun = z.infer<typeof CHECK_RUN>;

const TOGGLE = z.object({ enabled: z.boolean() });
const CLASSIC = z.object({
  required_pull_request_reviews: z
    .object({ bypass_pull_request_allowances: z.object({ apps: z.array(z.object({ id: z.number() })).optional() }).optional() })
    .optional(),
  allow_force_pushes: TOGGLE,
  allow_deletions: TOGGLE,
  required_linear_history: TOGGLE.optional(),
});
const RULES = z
  .array(
    z.object({
      type: z.string(),
      ruleset_id: z.number().int(),
      parameters: z.object({ allowed_merge_methods: z.array(z.string()).optional() }).optional(),
    }),
  )
  // A full page can hide more rules, so it counts as unread.
  .max(PAGE - 1);

interface GraphqlAnswer {
  data?: { repository?: { pullRequest?: unknown } | null } | null;
  errors?: unknown;
}

/** A failed request as a finding: `code`, unless GitHub would not give the token. Closed words and a status, never GitHub's text. */
export function requestFinding(err: unknown, code: MergeFindingCode): MergeFinding {
  const { mintReason, mintStatus, statusCode, message } = (err ?? {}) as Record<"mintReason" | "mintStatus" | "statusCode" | "message", unknown>;
  // A token with less than was asked for, or none because of what was asked for: a permission is missing.
  if (mintReason === "readback_refused") return { code: "permission_missing", cause: "mint_readback" };
  if (mintReason === "http_error" && mintStatus === 422) return { code: "permission_missing", cause: "mint_422" };
  if (message === GITHUB_PLAN_403) return { code: code === "rules_unreadable" ? "rules_plan" : code, cause: "http_403_plan" };
  // A refused token request says nothing about the question itself: its status is not this answer's.
  if (mintReason !== undefined) return { code, cause: typeof mintStatus === "number" ? `mint_${mintStatus}` : "mint" };
  return { code, cause: typeof statusCode === "number" ? `http_${statusCode}` : errorClass(err) };
}

/** Ask for every item, a few at a time. */
async function inGroups<T, R>(items: readonly T[], ask: (item: T) => Promise<R>): Promise<R[]> {
  const out: R[] = [];
  for (let i = 0; i < items.length; i += REQUESTS_AT_ONCE) out.push(...(await Promise.all(items.slice(i, i + REQUESTS_AT_ONCE).map(ask))));
  return out;
}
const pagesOf = (total: number): number[] => Array.from({ length: Math.ceil(total / PAGE) }, (_, i) => i + 1);

const subjectOf = (a: MergeReadArgs): MergeSubject => ({ repo: `${a.owner}/${a.repo}`, number: a.number, main: a.defaultBranch, method: a.method });

/** The questions to GitHub about one pull request. */
class Reader {
  readonly subject: MergeSubject;
  private readonly base: string;

  constructor(
    private readonly a: MergeReadArgs,
    private readonly installationId: number,
    private readonly signal: AbortSignal,
  ) {
    this.subject = subjectOf(a);
    this.base = `/repos/${a.owner}/${a.repo}`;
  }

  fail(code: MergeFindingCode, cause?: string): MergeStateError {
    return new MergeStateError([{ code, ...(cause === undefined ? {} : { cause }) }], this.subject);
  }

  private scope(rules = false) {
    const permissions = { contents: "read", pull_requests: "read", checks: "read", ...(rules ? { administration: "read" } : {}) };
    return { owner: this.a.owner, repo: this.a.repo, permissions };
  }

  private failed(err: unknown, code: MergeFindingCode): MergeStateError {
    return new MergeStateError([requestFinding(err, code)], this.subject);
  }

  /** `classic`: the question about the classic protection, which needs one more permission and where a 404 is a normal answer. */
  private async get<S extends z.ZodType>(path: string, shape: S, code: MergeFindingCode, classic = false): Promise<z.infer<S>> {
    let value: unknown;
    try {
      const options = { signal: this.signal, redirect: "manual", scope: this.scope(classic), ...(classic ? { normalStatus: 404 } : {}) } as const;
      value = await githubApiGet<unknown>(this.installationId, `${this.base}${path}`, options);
    } catch (err) {
      throw this.failed(err, code);
    }
    const parsed = shape.safeParse(value);
    if (!parsed.success) throw this.fail(code, "shape");
    return parsed.data;
  }

  private async graphql(query: string, variables: Record<string, unknown>): Promise<GraphqlAnswer> {
    try {
      const options = { signal: this.signal, scrub: true, redirect: "manual", scope: this.scope() } as const;
      return (await githubApiPost<GraphqlAnswer>(this.installationId, "/graphql", { query, variables }, "POST", options)) ?? {};
    } catch (err) {
      throw this.failed(err, "github_unreachable");
    }
  }

  async repository(): Promise<Repository> {
    const { owner, repo, number, defaultBranch: branch } = this.a;
    const answer = await this.graphql(QUERY, { owner, repo, number, branch });
    if (answer.errors !== undefined) throw this.graphqlError(answer.errors);
    if (answer.data?.repository === null || answer.data?.repository?.pullRequest === null) throw this.fail("pull_request_not_found");
    const parsed = REPOSITORY.safeParse(answer.data?.repository);
    if (!parsed.success) throw this.fail("github_unreachable", "shape");
    return parsed.data;
  }

  /** An answer with errors is a failed read, also when it holds data: a field that is null beside an error is not "none". */
  private graphqlError(errors: unknown): MergeStateError {
    const all = (Array.isArray(errors) ? errors : []).map((e) => (e ?? {}) as { type?: unknown; path?: unknown });
    if (all.some((e) => Array.isArray(e.path) && e.path.includes("mergeQueue"))) return this.fail("merge_queue_unknown", "graphql");
    if (all.length > 0 && all.every((e) => e.type === "NOT_FOUND")) return this.fail("pull_request_not_found");
    if (all.some((e) => e.type === "FORBIDDEN")) return this.fail("permission_missing", "graphql_forbidden");
    return this.fail("github_unreachable", all.some((e) => e.type === "RATE_LIMITED") ? "rate_limit" : "graphql");
  }

  /** What is wrong with the pull request itself and makes every other question pointless. */
  refuseUnusable(r: Repository): void {
    const p = r.pullRequest;
    if (r.nameWithOwner.toLowerCase() !== this.subject.repo.toLowerCase()) throw this.fail("repository_changed");
    if (p.state === "MERGED") throw this.fail("already_merged");
    if (p.state === "CLOSED") throw this.fail("pull_request_closed");
    if (p.state !== "OPEN") throw this.fail("state_not_recognised", "pull_state");
    // The queue and the rules are read for the session's default branch: a renamed one needs a new conversation.
    if (r.defaultBranchRef.name !== this.a.defaultBranch) throw this.fail("repository_changed");
    if (p.baseRefName !== this.a.defaultBranch || p.baseRef === null) throw this.fail("base_not_default");
    if (p.isCrossRepository) throw this.fail("from_fork");
  }

  async checkRuns(headSha: string): Promise<CheckRun[]> {
    const shape = z.object({ total_count: count, check_runs: z.array(CHECK_RUN) });
    const runs: CheckRun[] = [];
    for (let page = 1; page <= MAX_CHECK_PAGES; page++) {
      const r = await this.get(`/commits/${headSha}/check-runs?filter=latest&per_page=${PAGE}&page=${page}`, shape, "github_unreachable");
      runs.push(...r.check_runs);
      if (runs.length >= r.total_count) return runs;
      if (r.check_runs.length === 0) break;
    }
    // Some runs were not listed, so what they say is not known.
    throw this.fail("github_unreachable", "check_runs_cut");
  }

  /** What the branch rules and the repository's merge settings lack. */
  async rules(r: Repository): Promise<MergeFinding[]> {
    const branch = encodeURIComponent(this.a.defaultBranch);
    const [rules, classic] = await Promise.all([
      this.get(`/rules/branches/${branch}?per_page=${PAGE}`, RULES, "rules_unreadable"),
      this.get(`/branches/${branch}/protection`, CLASSIC, "rules_unreadable", true).catch((err: unknown) => {
        // 404 is GitHub's "Branch not protected"; the repository itself was read a moment ago. A 403 is a rule that was not read.
        if (err instanceof MergeStateError && err.cause === "http_404") return null;
        throw err;
      }),
    ]);
    const types = new Set(rules.map((x) => x.type));
    // GraphQL named this queue too when it was measured (0.2). Both are asked, since a missed queue would merge outside it.
    if (types.has("merge_queue")) throw this.fail("merge_queue");
    const bypasses = await inGroups([...new Set(rules.map((x) => x.ruleset_id))], async (id) => {
      const set = await this.get(`/rulesets/${id}?includes_parents=true`, z.object({ current_user_can_bypass: z.string() }), "rules_unreadable");
      return set.current_user_can_bypass;
    });
    const reviews = classic?.required_pull_request_reviews;
    const exempted = reviews?.bypass_pull_request_allowances?.apps ?? [];
    const appMayBypass = bypasses.some((b) => b !== "never") || exempted.some((app) => String(app.id) === String(customerAppId()));

    const methodAllowed = (m: MergeMethod): boolean =>
      (m === "squash" ? r.squashMergeAllowed : r.mergeCommitAllowed) &&
      rules.every((x) => x.parameters?.allowed_merge_methods?.includes(m) ?? true) &&
      !(m === "merge" && (types.has("required_linear_history") || classic?.required_linear_history?.enabled === true));
    const onlyRebase = !methodAllowed("squash") && !methodAllowed("merge");
    if (!onlyRebase && !methodAllowed(this.a.method)) throw this.fail("method_not_allowed");

    const missing: [boolean, MergeFindingCode][] = [
      [!types.has("pull_request") && reviews === undefined, "rules_no_pull_request"],
      [!types.has("non_fast_forward") && classic?.allow_force_pushes.enabled !== false, "rules_force_push"],
      [!types.has("deletion") && classic?.allow_deletions.enabled !== false, "rules_deletion"],
      [appMayBypass, "rules_bypass"],
      [r.autoMergeAllowed, "auto_merge_allowed"],
      [onlyRebase, "method_only_rebase"],
    ];
    return missing.filter(([is]) => is).map(([, code]) => ({ code }));
  }

  /** The paths of every listed file: its name, and its old name when it was moved. */
  async files(total: number): Promise<string[][]> {
    const shape = z.array(z.object({ filename: z.string(), previous_filename: z.string().optional() }));
    const read = await inGroups(pagesOf(Math.min(total, MAX_FILES)), (page) =>
      this.get(`/pulls/${this.a.number}/files?per_page=${PAGE}&page=${page}`, shape, "files_unreadable"),
    );
    return read.flat().map((f) => (f.previous_filename === undefined ? [f.filename] : [f.filename, f.previous_filename]));
  }

  /** Whether a listed commit carries another name than the agent's, and how many were listed. Anyone can write the agent's name: no proof of who wrote it. */
  async commits(total: number): Promise<{ other: boolean; listed: number }> {
    const shape = z.array(z.object({ commit: z.object({ author: z.object({ name: z.string().nullish() }).nullable() }) }));
    const read = await inGroups(pagesOf(Math.min(total, MAX_COMMITS)), (page) =>
      this.get(`/pulls/${this.a.number}/commits?per_page=${PAGE}&page=${page}`, shape, "github_unreachable"),
    );
    const all = read.flat();
    return { other: all.some((c) => c.commit.author?.name !== AGENT_AUTHOR_NAME), listed: all.length };
  }

  /** Whether the version or its base holds a workflow file. */
  async hasWorkflows(headSha: string, baseSha: string): Promise<boolean> {
    const at = (sha: string) => `${sha}:.github/workflows`;
    const answer = await this.graphql(WORKFLOWS_QUERY, { owner: this.a.owner, repo: this.a.repo, head: at(headSha), base: at(baseSha) });
    const tree = z.object({ entries: z.array(z.object({ type: z.string() })) }).nullable();
    const parsed = z.object({ head: tree, base: tree }).safeParse(answer.data?.repository);
    if (answer.errors !== undefined || !parsed.success) throw this.fail("github_unreachable", "workflows");
    return [parsed.data.head, parsed.data.base].some((t) => t?.entries.some((e) => e.type === "blob"));
  }
}

const NOT_FAILED = new Set(["success", "neutral", "skipped"]);
/** The merge states this file knows, `UNKNOWN` apart. Any other word is refused as such. */
const KNOWN_STATES = new Set(["CLEAN", "UNSTABLE", "BLOCKED", "BEHIND", "DIRTY", "DRAFT"]);
const SKIP_MARKER_RE = /\[(?:skip ci|ci skip|no ci|skip actions|actions skip)\]|^skip-checks:\s*true\s*$/im;

/** The sum GitHub makes of all checks, commit statuses included. */
const checkSum = (r: Repository): string | undefined => r.pullRequest.commits.nodes[0].commit.statusCheckRollup?.state;

/** What the card says about the checks, once nothing fails or runs. */
function checksOf(r: Repository, runs: readonly CheckRun[]): MergeChecks {
  const state = runs.length > 0 ? "passed" : checkSum(r) === "SUCCESS" ? "unnamed" : "none";
  return { state, total: runs.length, passed: runs.filter((x) => x.conclusion === "success").length };
}

/** Whether the checks are still as good as the card said. One more that passed is no reason to ask again. */
const asGoodAs = (now: MergeChecks, then: MergeChecks): boolean =>
  now.state === then.state && now.passed >= then.passed && now.total - now.passed <= then.total - then.passed;

/** What the pull request's own state lacks. Empty = GitHub would merge it now. */
function stateFindings(r: Repository, runs: readonly CheckRun[], mayBeEarly: boolean): MergeFinding[] {
  const p = r.pullRequest;
  const state = p.mergeStateStatus;
  const out: MergeFinding[] = [];
  const add = (is: boolean, code: MergeFindingCode, names?: string[]): void => {
    if (is) out.push({ code, ...(names ? { names } : {}) });
  };
  const running = runs.filter((x) => x.status !== "completed").map((x) => x.name);
  const failing = runs.filter((x) => x.status === "completed" && !NOT_FAILED.has(x.conclusion ?? "")).map((x) => x.name);
  add(running.length > 0, "checks_running_named", running);
  add(failing.length > 0, "checks_failing_named", failing);
  if (out.length === 0) {
    // A commit status has no name for Soleur: only the sum of all checks can be read.
    const sum = checkSum(r);
    if (sum === "FAILURE" || sum === "ERROR") add(true, "checks_failing_unnamed");
    else if (sum === "PENDING" || sum === "EXPECTED") add(true, "checks_running_unnamed");
    else add(state === "UNSTABLE", "checks_unclear");
  }
  add(p.reviewDecision === "REVIEW_REQUIRED", "review_required");
  add(p.reviewDecision === "CHANGES_REQUESTED", "changes_requested");
  add(state === "DIRTY" || p.mergeable === "CONFLICTING", "conflict");
  add(state === "BEHIND", "behind");
  add(p.isDraft || state === "DRAFT", "draft");
  // Only when nothing above explains it.
  add(state === "BLOCKED" && out.length === 0, "blocked_other");
  add(p.autoMergeRequest !== null, "auto_merge_armed");
  const early = Date.now() - Date.parse(p.updatedAt) < CHECKS_SETTLE_MS;
  add(out.length === 0 && mayBeEarly && checksOf(r, runs).state === "none" && early, "checks_too_early");
  return out;
}

async function look(a: MergeReadArgs, installationId: number, signal: AbortSignal, approved: ApprovedMerge | undefined): Promise<MergeFacts> {
  const reader = new Reader(a, installationId, signal);
  const oneMember = async (): Promise<void> => {
    let members: number;
    try {
      members = await a.countMembers();
    } catch (err) {
      throw reader.fail("members_unreadable", errorClass(err));
    }
    if (!Number.isInteger(members) || members < 1) throw reader.fail("members_unreadable", "count");
    if (members > 1) throw new MergeStateError([{ code: "members_more_than_one", members }], reader.subject);
  };
  /** The pull request, when it can be talked about at all and is still the approved version. */
  const readPull = async (): Promise<Repository> => {
    const r = await reader.repository();
    reader.refuseUnusable(r);
    if (approved !== undefined) {
      if (r.databaseId !== approved.repoId) throw reader.fail("repository_changed");
      if (r.pullRequest.headRefOid !== approved.headSha) throw new MergeChangedError("head_moved");
      // `refuseUnusable` refused a missing base
      if (r.pullRequest.baseRef!.target.oid !== approved.baseSha) throw new MergeChangedError("base_moved");
    }
    return r;
  };

  await oneMember();
  let first = await readPull();
  if (first.pullRequest.mergeStateStatus === "UNKNOWN") {
    await delay(STATE_RETRY_MS);
    signal.throwIfAborted();
    first = await readPull();
  }
  const headSha = first.pullRequest.headRefOid;
  const baseSha = first.pullRequest.baseRef!.target.oid;

  // Every question is asked, then one refusal names all that was found: the person goes to GitHub once.
  const found: MergeFinding[] = [];
  const collect = async <T>(read: Promise<T>): Promise<T | undefined> => {
    try {
      return await read;
    } catch (err) {
      if (!(err instanceof MergeStateError)) throw err;
      found.push(...err.findings);
      return undefined;
    }
  };
  // On the second look the version and its base are the approved ones, so the files and commits are too.
  const details = approved === undefined;
  const [runs, missing, files, commits] = await Promise.all([
    collect(reader.checkRuns(headSha)),
    collect(reader.rules(first)),
    details ? collect(reader.files(first.pullRequest.changedFiles)) : [],
    details ? collect(reader.commits(first.pullRequest.commits.totalCount)) : { other: false, listed: 0 },
  ]);

  // Last, so that nothing but the token request lies between these answers and the card or the merge call.
  const [r] = await Promise.all([readPull(), oneMember()]);
  const p = r.pullRequest;
  const last = p.commits.nodes[0].commit;
  // `updatedAt` also tells of a version or a target that was changed and changed back while the lists were read.
  const same = p.headRefOid === headSha && p.baseRef!.target.oid === baseSha && p.updatedAt === first.pullRequest.updatedAt;
  if (details && !same) throw reader.fail("changed_while_read");
  if (r.mergeQueue !== null) found.push({ code: "merge_queue" });
  // The commit whose checks were summed up must be the version that is merged.
  if (p.mergeStateStatus === "UNKNOWN" || last.oid !== headSha) found.push({ code: "state_unknown" });
  else if (!KNOWN_STATES.has(p.mergeStateStatus)) found.push({ code: "state_not_recognised" });
  if (missing !== undefined) found.push(...missing);
  if (runs !== undefined) found.push(...stateFindings(r, runs, details));
  if (found.length > 0 || !runs || !files || !commits) throw new MergeStateError(found, reader.subject);
  const checks = checksOf(r, runs);
  if (approved !== undefined && !asGoodAs(checks, approved.checks)) throw new MergeChangedError("checks_changed");

  const notices = new Set<MergeNotice>();
  const areas = Object.fromEntries(MERGE_AREAS.map((x) => [x, 0])) as Record<MergeArea, number>;
  if (details) {
    for (const paths of files) for (const area of new Set(paths.flatMap(areasOf))) areas[area]++;
    const filesCut = files.length < p.changedFiles;
    if (filesCut) notices.add("files_cut_short");
    if (files.some((paths) => paths.some(isWorkflowFile))) notices.add("workflow_files_changed");
    else if (filesCut) notices.add("workflow_files_unknown");
    if (commits.other) notices.add("other_author");
    if (commits.listed < p.commits.totalCount) notices.add("commits_cut_short");
    if (runs.length > 0 && checks.passed === 0) notices.add("no_check_passed");
    if (checks.state === "none") {
      notices.add((await reader.hasWorkflows(headSha, baseSha)) ? "workflows_none_ran" : "no_tests");
      if (SKIP_MARKER_RE.test(last.message)) notices.add("skip_marker");
    }
  }
  return {
    repo: reader.subject.repo,
    repoId: r.databaseId,
    headSha,
    base: p.baseRefName,
    baseSha,
    checks,
    files: { count: p.changedFiles, added: p.additions, removed: p.deletions },
    areas,
    notices: MERGE_NOTICES.filter((n) => notices.has(n)),
  };
}

async function bounded(a: MergeReadArgs, approved?: ApprovedMerge): Promise<MergeFacts> {
  const { installationId } = a;
  const unreachable = (cause: string) => new MergeStateError([{ code: "github_unreachable", cause }], subjectOf(a));
  if (installationId === null) throw unreachable("no_installation");
  const read = await underDeadline((signal) => look(a, installationId, signal, approved), approved ? RECHECK_DEADLINE_MS : CARD_READ_DEADLINE_MS, a.signal);
  if (read.kind === "done") return read.value;
  if (read.kind === "aborted") throw new MergeReadAborted("the session ended while GitHub was asked");
  throw read.kind === "timeout" ? unreachable("timeout") : read.error;
}

/** Before the card: everything it shows, or a refusal. */
export const readMergeFacts = (a: MergeReadArgs): Promise<MergeFacts> => bounded(a);

/** Just before the merge call: the same questions, and whether the approval still fits. Resolves only when it does. */
export async function recheckMerge(a: MergeReadArgs, approved: ApprovedMerge): Promise<void> {
  await bounded(a, approved);
}

/** After a merge call without a clear answer: is the pull request merged, at the approved version? Throws when that cannot be read. */
export async function readMerged(
  a: { installationId: number; owner: string; repo: string; number: number; headSha: string },
  signal: AbortSignal,
): Promise<boolean> {
  const { owner, repo } = a;
  const pull = await githubApiGet<{ merged?: unknown; head?: { sha?: unknown } } | null>(a.installationId, `/repos/${owner}/${repo}/pulls/${a.number}`, {
    signal,
    redirect: "manual",
    scope: { owner, repo, permissions: { contents: "read", pull_requests: "read", checks: "read" } },
  });
  if (typeof pull?.merged !== "boolean") throw new Error("the pull request has no merged field");
  return pull.merged && pull.head?.sha === a.headSha;
}
