/**
 * Branch push handler for platform MCP tools (#1929).
 *
 * Pushes commits from the agent workspace to a feature branch.
 * Uses the credential helper pattern from workspace.ts for auth.
 *
 * Safety guards:
 * - Protected branch rejection (main, master, stored default)
 * - Force-push blocking
 * - Credential helper cleanup in finally block
 * - Git author set to Soleur Agent identity (legacy path only)
 * - Approved (cc) path: the approved commit is pushed from a private, complete copy that the server owns (#14597, ADR-309 flip
 *   item 9b). Its steps, limits and end events are in `approved-push-runs.ts` and `approved-push-store.ts`; this file runs them in
 *   order, turns every failure into a static text, and prints the one log line of the push.
 */

import { COMMIT_SHA_RE } from "./approval/canonical";
import { REPO_CHANGED_NEXT_STEP } from "./approval/grants";
import { HEX40, WorkspaceHeadUnreadable, readWorkspaceBranchSha } from "./approval/workspace-head";
import {
  APPROVED_PUSH_LIMITS,
  ApprovedPushEndedError,
  ApprovedPushRefusal,
  beginApprovedPushRun,
  type ApprovedPushPhase,
  type ApprovedPushRefusalReason,
  type ApprovedPushRun,
} from "./approved-push-runs";
import { prepareApprovedPushStore, removeApprovedPushRunDir } from "./approved-push-store";
import { rejectProtectedBranch, validateBranchFormat } from "./branch-validation";
import type { ConnectedRepoCheck } from "./connected-repo-revalidate";
import { errnoCode, errorClass } from "./errno-code";
import { PushMintError, gitWithInstallationAuth, type PushMintFailure } from "./git-auth";
import { HostGitRefusedError } from "./host-git";
import { AGENT_AUTHOR_EMAIL, AGENT_AUTHOR_NAME } from "./agent-git-identity";
import { reportDisposeFailed } from "./git-isolated-dispose";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";
import { runWorkspaceLocalGit } from "./workspace-local-git";

const log = createChildLogger("push-branch");

// ---------------------------------------------------------------------------
// Types
// ---------------------------------------------------------------------------

export interface PushBranchOptions {
  installationId: number;
  owner: string;
  repo: string;
  workspacePath: string;
  branch: string;
  force: boolean;
  defaultBranch?: string;
  /**
   * The exact commit the workspace Owner approved (#4672 execution grant). When set, that commit (not whatever the branch is
   * at execution time) is pushed: a commit sha content-addresses its whole history, so a branch that moved during the
   * approval wait cannot change what lands on the remote. Absent (the approval queue never ran) = the tip of the local branch
   * `branch`, the one the approval card named; never HEAD.
   */
  commitSha?: string;
  /**
   * The cc push (#14597): the approved commit is pushed from a private copy of the workspace's objects, so no config, hook, ref or
   * object of the workspace is read by the git child that carries the installation token. Requires `commitSha` (exactly 40
   * lowercase hex). Absent = the legacy path, unchanged; a present key with the value `undefined` is refused.
   */
  approved?: ApprovedPushContext;
}

/** Whose push it is (an end event matches on these), and how to read the repository connection again. */
export interface ApprovedPushContext {
  readonly userId: string;
  readonly conversationId: string;
  readonly workspaceId: string;
  /** Starts a fresh read. A rejection counts as `unverifiable`. */
  readonly checkRepo: () => Promise<ConnectedRepoCheck>;
}

/**
 * The commit the Owner approved cannot be pushed (not a full sha, or not in the workspace repository). Typed so the tool
 * handler reports it as an `approval-grant-refused` (reason `commit_unavailable`) and returns the terminal refusal.
 */
export class ApprovedCommitUnavailableError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "ApprovedCommitUnavailableError";
  }
}

/**
 * An approved push that failed before its git child started: nothing was pushed. The message is static text for the chat. The tool
 * handler matches it by name. `ApprovedCommitUnavailableError` and `ApprovedPushEndedError` also mean that nothing was pushed; after
 * any other error of an approved push the outcome is unknown.
 */
export class ApprovedPushNotStartedError extends Error {
  /** @param ownNextStep - the message itself says what to do about another approval, so the handler adds no general sentence about it */
  constructor(
    message: string,
    readonly ownNextStep = false,
  ) {
    super(message);
    this.name = "ApprovedPushNotStartedError";
  }
}

export interface PushResult {
  branch: string;
  pushed: boolean;
  /** The commit the remote branch now points to. */
  commit: string;
}

// ---------------------------------------------------------------------------
// Approved push: texts and reports
// ---------------------------------------------------------------------------

const PUSH_FEATURE = "cc-push";

/** Static, per-op Sentry messages: a Sentry group is one condition, never the shared `cc-push silent fallback` default. */
const REFUSED_MESSAGE = "cc-push: the approved push was refused before it ran; nothing was pushed";
const PUSH_FAILED_MESSAGE = "cc-push: the approved push failed after the Owner's approval was consumed";
const PUSH_CUT_OFF_MESSAGE = "cc-push: the server stopped during the approved push; its outcome is unknown";

const count = (n: number): string => n.toLocaleString("en-US");
const SERVER_PROBLEM_TEXT =
  "The push could not be prepared because of a problem on the server. Ask the user whether to try once more. If it fails again, they should contact support.";
const QUEUE_TIMEOUT_TEXT = "The server is busy with other pushes. The user can try again in a few minutes.";
const PREPARE_TIMEOUT_TEXT =
  "Preparing the push took too long. Ask the user whether to try once more. If it fails again, they should contact support.";
const TOO_LARGE_FOR_TIME_TEXT =
  "Preparing the push took too long because the workspace repository is too large for it. Trying again will not help. Tell the user to contact support.";
const UNUSABLE_GIT_DIR_TEXT =
  "The git directory of this workspace is in a form that the server cannot push from. Trying again will not help. Tell the user to contact support.";
const PUSH_TIMED_OUT_TEXT =
  "Git push failed: the push timed out and the branch MAY HAVE been pushed to the remote. Ask the user to check the remote branch before asking for a new approval.";

/**
 * Refusals whose text itself says what to do about another approval. The general sentence ("another push needs a new approval") would
 * contradict it and could cost the Owner one more. One text of `prepare_timeout` does so too, see `refusalText`.
 */
const OWN_NEXT_STEP: ReadonlySet<ApprovedPushRefusalReason> = new Set<ApprovedPushRefusalReason>([
  "git_dir_not_plain",
  "object_store_redirect",
  "shallow_invalid",
  "object_closure_incomplete",
  "repo_changed",
]);

/** What the chat says for a refusal. `undefined`: the approved commit is not available in the workspace (the terminal refusal). */
const REFUSAL_TEXTS: Readonly<Record<Exclude<ApprovedPushRefusalReason, "prepare_timeout">, string | undefined>> = {
  sha_invalid: undefined,
  commit_absent: undefined,
  git_dir_not_plain: UNUSABLE_GIT_DIR_TEXT,
  object_store_redirect: UNUSABLE_GIT_DIR_TEXT,
  shallow_invalid: UNUSABLE_GIT_DIR_TEXT,
  object_closure_incomplete:
    "The workspace repository does not hold everything the approved commit refers to, so this commit cannot be pushed. To fix it, run git fetch --refetch --no-filter origin <branch>. Use the branch you are pushing to if it is already on GitHub, otherwise the branch the work is based on. Then run git fsck --no-dangling. If both succeed, leave the commits as they are and ask the user whether to request a new approval. If one of them fails, or if the push is refused again for this reason, do not ask for another approval, and do not commit, switch branches, rebase or reset: a file in the workspace may be the only copy of the missing content. Tell the user what failed, and to contact support.",
  object_store_too_large: `The workspace repository is over the limits for a push from here (${APPROVED_PUSH_LIMITS.maxBytes / 1024 ** 3} GB, ${count(APPROVED_PUSH_LIMITS.maxEntries)} files or ${count(APPROVED_PUSH_LIMITS.maxObjects)} objects in its git store). If it has very many small files, running git gc in the workspace can help. If the repository itself is larger than this, trying again will not help.`,
  disk_reserve: "The server is short of disk space right now. The user can try again later.",
  object_import_failed:
    "The server could not read or store everything the approved commit needs. This can be a problem on the server or a damaged file in the workspace repository. Ask the user whether to try once more. If it fails again, they should contact support.",
  setup_failed: SERVER_PROBLEM_TEXT,
  env_path_unsafe: SERVER_PROBLEM_TEXT,
  repo_changed: `The repository connected to this workspace changed after this conversation started or after the approval. ${REPO_CHANGED_NEXT_STEP}`,
  repo_unverified: "The repository connection of this workspace could not be confirmed. The user can try again in a few minutes.",
};

/** `ownNextStep`: see `ApprovedPushNotStartedError`. A timeout has three texts, so its reason alone cannot say it. */
interface RefusalText {
  readonly text: string | undefined;
  readonly ownNextStep: boolean;
}

function refusalText({ reason, stage }: ApprovedPushRefusal, overHalf: boolean): RefusalText {
  if (reason !== "prepare_timeout") return { text: REFUSAL_TEXTS[reason], ownNextStep: OWN_NEXT_STEP.has(reason) };
  if (stage === "queue") return { text: QUEUE_TIMEOUT_TEXT, ownNextStep: false };
  if (overHalf && stage !== "repo_check") return { text: TOO_LARGE_FOR_TIME_TEXT, ownNextStep: true };
  return { text: PREPARE_TIMEOUT_TEXT, ownNextStep: false };
}

/**
 * GitHub answers so for an installation that was removed or suspended, and a 403 also when it throttles: the status does not tell them
 * apart. An app that was connected again has a new installation, and this conversation stays with the former one.
 */
const NO_ACCESS_TEXT =
  "GitHub refused the server access to this repository. Tell the user that the workspace Owner can check the repository's name, and the Soleur app's access to it, on GitHub. If something had to be changed there, they should start a new conversation. If everything looks right there, they can try again in a few minutes.";
/** GitHub's answer when a token for this one repository was asked for and the app does not cover it, or lacks a permission. */
const NOT_COVERED_TEXT =
  "GitHub would not give the server access to this repository alone. Tell the user that the workspace Owner can check on GitHub that the Soleur app covers this repository and that its permissions are accepted. If something had to be changed there, they should start a new conversation.";
const GITHUB_UNREACHABLE_TEXT = "The server could not get access to GitHub for this push. The user can try again in a few minutes.";

/** What the chat says when the token request failed. */
const MINT_FAILED_TEXTS: Readonly<Record<PushMintFailure, string>> = {
  http_401: SERVER_PROBLEM_TEXT, // the server's own key was refused
  http_403: NO_ACCESS_TEXT,
  http_404: NO_ACCESS_TEXT,
  http_422: NOT_COVERED_TEXT,
  http_5xx: GITHUB_UNREACHABLE_TEXT,
  network: GITHUB_UNREACHABLE_TEXT,
  timeout: GITHUB_UNREACHABLE_TEXT,
  other: GITHUB_UNREACHABLE_TEXT,
};

/** `input_invalid`: a branch name or a force flag that is never pushed. It has its own text and no run. */
type RefusalReason = ApprovedPushRefusalReason | "input_invalid";

/** Only closed words travel: anything else (a path, a message) becomes `other`. */
const closedWord = (s: string): string => (/^[A-Za-z0-9_:-]{1,40}$/.test(s) ? s : "other");

/**
 * The ONE place a refusal is reported: a closed `reason` (tag, extra and fingerprint, so each has its own Sentry issue), never the
 * Error (#8629 class), no path, no sha.
 */
function reportRefusal(reason: RefusalReason, stage?: ApprovedPushPhase, detail?: string): void {
  const op = "isolated-dir-refused";
  const facts = { reason, ...(stage ? { stage } : {}) };
  reportSilentFallback(null, {
    feature: PUSH_FEATURE,
    op,
    message: REFUSED_MESSAGE,
    tags: facts,
    extra: { ...facts, ...(detail ? { detail: closedWord(detail) } : {}) },
    fingerprint: [PUSH_FEATURE, op, reason, stage ?? "none"],
  });
}

/** The approval was consumed before this ran: a closed class for diagnosis, never the Error or stderr. */
function reportPushFailed(failureClass: PushFailureClass, cause?: string): void {
  const op = "push-failed-after-consume";
  reportSilentFallback(null, {
    feature: PUSH_FEATURE,
    op,
    message: failureClass === "shutdown" ? PUSH_CUT_OFF_MESSAGE : PUSH_FAILED_MESSAGE,
    tags: { class: failureClass },
    extra: { class: failureClass, ...(cause ? { cause } : {}) },
    fingerprint: [PUSH_FEATURE, op, failureClass],
  });
}

type PushFailureClass = "unpack" | "auth" | "non_fast_forward" | "timeout" | "mint_failed" | "shutdown" | "other";

/** The agent-chosen names that must not steer the classifier. */
interface PushFailureNames {
  readonly branch: string;
  readonly slug: string;
}

const escapeRegExp = (s: string): string => s.replace(/[.*+?^${}()|[\]\\/-]/g, "\\$&");

/**
 * Replaces the agent-chosen names with a placeholder that cannot join its neighbours into a class word. The branch is removed only
 * as a whole ref token (optionally spelled `refs/heads/<branch>`), bounded by characters that cannot be part of a ref name, so a
 * one-letter branch never eats letters out of "Authentication"; the `owner/repo` slug contains a slash and is removed as a whole.
 */
function redactAgentNames(text: string, names: PushFailureNames): string {
  let out = text;
  if (names.branch) {
    const token = `(?<![A-Za-z0-9_./-])(?:refs/heads/)?${escapeRegExp(names.branch)}(?![A-Za-z0-9_/-])(?!\\.[A-Za-z0-9])`;
    out = out.replace(new RegExp(token, "g"), " ");
  }
  if (names.slug) out = out.split(names.slug).join(" ");
  return out;
}

/** The git-authored text of a push failure: ref-status lines contribute only their status word and trailing reason. */
function gitAuthoredText(stderr: string, names: PushFailureNames): string {
  const out: string[] = [];
  for (const line of redactAgentNames(stderr, names).split(/\r?\n/)) {
    const status = /^\s*! \[(rejected|remote rejected)\]/.exec(line);
    if (status) {
      // ` ! [remote rejected] <sha> -> <name> (<reason>)`: the name is agent-chosen, the parenthetical at the end is git's or the host's.
      const reason = /\s\(([^()]*)\)\s*$/.exec(line);
      out.push(`${status[1]} ${reason ? reason[1] : ""}`);
    } else if (/^(fatal|error|remote): /.test(line)) {
      out.push(line);
    }
  }
  return out.join("\n");
}

/**
 * A closed enum derived from the child's failure; stderr is only pattern-matched here and never emitted. `timeout` comes from the
 * child's own kill signal or error code, never from text: Node's execFile error `message` is `Command failed: <cmd>\n<stderr>`, so a
 * marker searched in it would be stderr by another route (a real timeout carries none). Agent-chosen names (the branch, the
 * repository) are removed, and ref-status lines contribute only their status word and trailing reason, before matching; text a remote
 * echoes from the pushed content (for example a file name in a `remote:` line) can still influence the class, which is diagnostic only.
 */
function classifyPushFailure(err: unknown, stderr: string, names: PushFailureNames): PushFailureClass {
  const e = err as { killed?: boolean; signal?: string; code?: unknown } | null;
  if (e?.killed === true || e?.signal === "SIGTERM" || e?.code === "ETIMEDOUT") return "timeout";
  const text = gitAuthoredText(stderr, names);
  if (/unpack|unpacker error|eof before pack header/i.test(text)) return "unpack";
  if (
    /Authentication failed|could not read (Username|Password)|terminal prompts disabled|HTTP 40[13]|returned error: 40[13]|Invalid username or token|Permission to .+ denied/i.test(
      text,
    )
  ) {
    return "auth";
  }
  if (/non-fast-forward|fetch first|^rejected\b/im.test(text)) return "non_fast_forward";
  return "other";
}

// ---------------------------------------------------------------------------
// Approved push: the log line
// ---------------------------------------------------------------------------

/** The upper bound of the bucket a number falls in: enough to see how close a repository is to a limit, not its exact size. */
function bucket(n: number, bounds: readonly (readonly [number, string])[]): string {
  return bounds.find(([limit]) => n < limit)?.[1] ?? "max";
}
const MIB = 1024 * 1024;
const SIZE_BUCKETS = [[MIB, "lt_1mb"], [10 * MIB, "lt_10mb"], [100 * MIB, "lt_100mb"], [500 * MIB, "lt_500mb"], [1024 * MIB, "lt_1gb"], [2048 * MIB, "lt_2gb"]] as const;
const OBJECT_BUCKETS = [[1_000, "lt_1k"], [10_000, "lt_10k"], [100_000, "lt_100k"], [250_000, "lt_250k"], [500_000, "lt_500k"], [750_000, "lt_750k"]] as const;

interface PushOutcome {
  readonly outcome: "pushed" | "refused" | "ended" | "shutdown" | "push_failed";
  readonly reason?: RefusalReason;
  readonly class?: PushFailureClass;
  readonly detail?: string;
  readonly stage?: string;
  readonly ended_by?: string;
  readonly close_reason?: string;
}

/**
 * Plain text on stdout, never through the logger: Vector drops JSON lines below warning level and keeps lines that are not JSON. The
 * closing ` {}` makes Vector end the row there. No id, path, branch, repository or commit.
 */
function writeOutcome(outcome: PushOutcome, run: ApprovedPushRun | undefined): void {
  const fields: Record<string, string | undefined> = { ...outcome };
  if (run) {
    fields.size = bucket(run.copiedBytes, SIZE_BUCKETS);
    fields.objects = bucket(run.copiedObjects, OBJECT_BUCKETS);
    for (const [phase, ms] of Object.entries(run.stageTimes())) fields[`${phase}_ms`] = String(ms);
  }
  const text = Object.entries(fields).flatMap(([k, v]) => (v === undefined ? [] : [`${k}=${closedWord(v)}`]));
  process.stdout.write(`approved_push ${text.join(" ")} {}\n`);
}

// ---------------------------------------------------------------------------
// Approved push: the steps
// ---------------------------------------------------------------------------

/** How long to wait before the connection is read a second time. */
const REPO_CHECK_RETRY_MS = 2_000;

/** Settles like `p`, or rejects as soon as the run is ended or out of time. */
async function untilEnded<T>(run: ApprovedPushRun, p: Promise<T>): Promise<T> {
  let onAbort: (() => void) | undefined;
  try {
    const aborted = new Promise<never>((_resolve, reject) => {
      onAbort = () => reject(run.failure(undefined));
      if (run.signal.aborted) onAbort();
      else run.signal.addEventListener("abort", onAbort, { once: true });
    });
    return await Promise.race([p, aborted]);
  } finally {
    if (onAbort) run.signal.removeEventListener("abort", onAbort);
  }
}

/** The repository the Owner approved the push for must still be the connected one. A read that does not answer is tried once more. */
async function assertRepoStillConnected(run: ApprovedPushRun, checkRepo: ApprovedPushContext["checkRepo"]): Promise<void> {
  const read = (): Promise<ConnectedRepoCheck> =>
    untilEnded(run, Promise.resolve().then(checkRepo).catch((err: unknown): ConnectedRepoCheck => ({ verdict: "unverifiable", cause: `threw:${errorClass(err)}` })));
  run.phase = "repo_check";
  let check = await read();
  if (check.verdict === "unverifiable") {
    let timer: ReturnType<typeof setTimeout> | undefined;
    try {
      await untilEnded(run, new Promise<void>((resolve) => (timer = setTimeout(resolve, REPO_CHECK_RETRY_MS))));
    } finally {
      clearTimeout(timer);
    }
    check = await read();
  }
  if (check.verdict === "current") return;
  throw check.verdict === "changed"
    ? new ApprovedPushRefusal("repo_changed")
    : new ApprovedPushRefusal("repo_unverified", check.cause);
}

const endedOutcome = ({ endedBy, closeReason, phase }: ApprovedPushEndedError): PushOutcome => ({
  outcome: endedBy === "shutdown" ? "shutdown" : "ended",
  ended_by: endedBy,
  close_reason: closeReason,
  stage: phase,
});

/** A failure before the git child started: reported once, and turned into the static error for the chat. */
function settleNotStarted(err: unknown, run: ApprovedPushRun | undefined): { readonly outcome: PushOutcome; readonly error: Error } {
  const failure = run ? run.failure(err) : err;
  const at = run?.phase;
  if (failure instanceof ApprovedPushEndedError) return { outcome: endedOutcome(failure), error: failure };
  if (failure instanceof PushMintError) {
    reportPushFailed("mint_failed", failure.reason);
    return {
      outcome: { outcome: "push_failed", class: "mint_failed", detail: failure.reason, stage: at },
      error: new ApprovedPushNotStartedError(MINT_FAILED_TEXTS[failure.reason]),
    };
  }
  const refusal = failure instanceof ApprovedPushRefusal ? failure : new ApprovedPushRefusal("setup_failed", errnoCode(failure) ?? "unknown");
  // Only a timeout has a stage: every other reason already says where it comes from.
  reportRefusal(refusal.reason, refusal.stage, refusal.detail);
  const { text, ownNextStep } = refusalText(refusal, run?.overHalf ?? false);
  return {
    outcome: { outcome: "refused", reason: refusal.reason, detail: refusal.detail, stage: refusal.stage ?? at },
    error:
      text === undefined
        ? new ApprovedCommitUnavailableError("The approved commit is not available")
        : new ApprovedPushNotStartedError(text, ownNextStep),
  };
}

/** A failure of the git child itself: the remote may have accepted the branch. */
function settleStarted(err: unknown, names: PushFailureNames, reported: boolean): { readonly outcome: PushOutcome; readonly error: Error } {
  const rawStderr = (err as { stderr?: Buffer })?.stderr?.toString() ?? "";
  const failureClass = classifyPushFailure(err, rawStderr, names);
  // `other` includes a child that could not start or was killed: its errno, exit code or signal is then the only clue.
  const { code, signal } = (err ?? {}) as { code?: unknown; signal?: unknown };
  const ending = code ?? signal;
  const cause = failureClass === "other" && (typeof ending === "string" || typeof ending === "number") ? closedWord(String(ending)) : undefined;
  if (!reported) reportPushFailed(failureClass, cause);
  const text = (rawStderr || (err as Error).message).replace(/\/[^\s:]+/g, "<path>");
  return {
    outcome: { outcome: "push_failed", class: failureClass, detail: cause, stage: "push" },
    error: new Error(failureClass === "timeout" ? PUSH_TIMED_OUT_TEXT : `Git push failed: ${text}`),
  };
}

/**
 * Pushes the approved commit from a private copy. In order: check the sha, wait for a place, copy and check (`prepareApprovedPushStore`),
 * ask whether the repository is still connected, then request the token and push. An end event stops it at once until the push child
 * starts, and never afterwards. Prints one start line and one outcome line, whatever happens, and always removes the run's directory.
 */
async function pushApproved(options: PushBranchOptions, approved: ApprovedPushContext): Promise<PushResult> {
  const { installationId, owner, repo, workspacePath, branch, commitSha } = options;
  process.stdout.write("approved_push_started {}\n");
  let run: ApprovedPushRun | undefined;
  let outcome: PushOutcome | undefined;
  let printed = false;
  try {
    try {
      validatePushTarget(options);
    } catch (err) {
      reportRefusal("input_invalid");
      outcome = { outcome: "refused", reason: "input_invalid" };
      throw new ApprovedPushNotStartedError((err as Error).message); // our own text; it names at most the branch the caller asked for
    }
    try {
      if (commitSha === undefined || !HEX40.test(commitSha)) throw new ApprovedPushRefusal("sha_invalid");
      const current = (run = beginApprovedPushRun(approved));
      current.onShutdown = () => {
        if (printed) return;
        printed = true;
        if (current.pushStarted) reportPushFailed("shutdown");
        // A run that something else ended just before keeps that cause; a started push has none.
        writeOutcome(current.ended ? endedOutcome(current.ended) : { outcome: "shutdown", ended_by: "shutdown", stage: current.phase }, current);
      };
      await current.waitForPlace();
      current.startPreparation();
      const store = await prepareApprovedPushStore(current, { workspacePath, commitSha });
      await assertRepoStillConnected(current, approved.checkRepo);
      current.stopPreparation();
      current.phase = "mint";
      await gitWithInstallationAuth(
        ["push", `https://github.com/${owner}/${repo}.git`, `${store.commitSha}:refs/heads/${branch}`],
        installationId,
        { timeout: APPROVED_PUSH_LIMITS.pushMs, sealed: { store, signal: current.signal, onStart: () => current.markPushStarted() } },
      );
      outcome = { outcome: "pushed" };
      return { branch, pushed: true, commit: store.commitSha };
    } catch (err) {
      const settled = run?.pushStarted
        ? settleStarted(err, { branch, slug: `${owner}/${repo}` }, printed)
        : settleNotStarted(err, run);
      outcome = settled.outcome;
      throw settled.error;
    }
  } finally {
    if (!printed && outcome) {
      printed = true;
      writeOutcome(outcome, run);
    }
    if (run) {
      try {
        await removeApprovedPushRunDir(run);
      } catch (err) {
        reportDisposeFailed(err, PUSH_FEATURE);
      } finally {
        run.finish();
      }
    }
  }
}

// ---------------------------------------------------------------------------
// Validation
// ---------------------------------------------------------------------------

/** The checks both forms share: no force-push, a well-formed branch name, never a protected branch. */
function validatePushTarget({ force, branch, defaultBranch }: PushBranchOptions): void {
  if (force) {
    throw new Error(
      "Force-push is not allowed from cloud agents. " +
      "Use a regular push or create a new branch.",
    );
  }
  validateBranchFormat(branch);
  rejectProtectedBranch(branch, defaultBranch);
}

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------

const LOCAL_GIT_TIMEOUT_MS = 30_000;

/** Why a workspace read failed, as a closed word: never a path or git's words. */
export function unreadableReason(err: unknown): string {
  if (err instanceof WorkspaceHeadUnreadable) return err.reason;
  if (err instanceof HostGitRefusedError) return err.detail ?? err.reason;
  const errno = errnoCode(err);
  if (errno !== null) return errno;
  // An output overflow also kills git, but then the error has a code.
  const { killed, code } = (err ?? {}) as { killed?: unknown; code?: unknown };
  return killed === true && (code === null || code === undefined) ? "timeout" : errorClass(err);
}

/** One event of a closed reason (never a path, a name or git's words), and the error with the text for the agent. */
function workspaceUnreadable(op: "local-branch-unreadable" | "approved-commit-unreadable", what: string, text: string, err: unknown): Error {
  warnSilentFallback(null, {
    feature: "push-branch",
    op,
    tags: { reason: unreadableReason(err) },
    message: `${what} could not be read; nothing was pushed`,
  });
  return new Error(text, { cause: err });
}

/** The commit of the local branch the call names, read as data (no git child). The same commit the approval gate would bind. */
function localBranchTip(workspacePath: string, branch: string): string {
  let sha: string | undefined;
  try {
    sha = readWorkspaceBranchSha(workspacePath, branch);
  } catch (err) {
    throw workspaceUnreadable("local-branch-unreadable", "the local branch to push", "The local branch could not be read, so nothing was pushed. Tell the user.", err);
  }
  if (sha === undefined) {
    throw new Error(
      "There is no local branch with that name, so nothing was pushed. Create it at the commit you want with " +
        "`git branch <name> <commit>`, then call this tool once more.",
    );
  }
  return sha;
}

/**
 * Push the approved commit (`commitSha`) or, without one, the tip of the local branch `branch`, to that branch on the remote.
 *
 * The workspace's `.git/config` is agent-written, and reading an absent object can start a program it names (a promisor remote
 * with an `ext::` URL, measured on git 2.56.1): the local git runs through `runWorkspaceLocalGit`, without the server's environment.
 *
 * The gating (review gate) is handled by canUseTool — this function
 * only executes after the founder has approved.
 */
export async function pushBranch(options: PushBranchOptions): Promise<PushResult> {
  const { installationId, owner, repo, workspacePath, branch, commitSha, approved } = options;
  if (approved !== undefined) return pushApproved(options, approved);
  // A present key without a value is a caller's wiring fault, never the legacy push.
  if ("approved" in options) throw new Error("approved push: the context is undefined");
  validatePushTarget(options);
  const sha = commitSha ?? localBranchTip(workspacePath, branch);
  const inWorkspace = { cwd: workspacePath, timeout: LOCAL_GIT_TIMEOUT_MS };

  // A pinned commit must be a full sha that exists in the workspace repository.
  if (commitSha !== undefined) {
    if (!COMMIT_SHA_RE.test(commitSha)) {
      throw new ApprovedCommitUnavailableError("Approved commit is not a valid full commit sha");
    }
    try {
      await runWorkspaceLocalGit(["cat-file", "-e", `${commitSha}^{commit}`], inWorkspace);
    } catch (err) {
      // A numeric code is git's own exit status. 128 is an absent commit, but also a repository git cannot open; the two are not told
      // apart here. Any other error means that git never answered.
      if (typeof (err as { code?: unknown } | null)?.code === "number") {
        throw new ApprovedCommitUnavailableError("Approved commit is not present in the workspace repository");
      }
      throw workspaceUnreadable(
        "approved-commit-unreadable",
        "the workspace repository",
        "The workspace repository could not be read, so nothing was pushed. Tell the user.",
        err,
      );
    }
  }

  // Set git author to Soleur Agent identity
  try {
    await runWorkspaceLocalGit(["config", "user.name", AGENT_AUTHOR_NAME], inWorkspace);
    await runWorkspaceLocalGit(["config", "user.email", AGENT_AUTHOR_EMAIL], inWorkspace);
  } catch (err) {
    log.warn({ err }, "Failed to set git author — push may use existing config");
  }

  // Push to remote via authenticated git invocation
  try {
    const repoUrl = `https://github.com/${owner}/${repo}.git`;
    await gitWithInstallationAuth(["push", repoUrl, `${sha}:refs/heads/${branch}`], installationId, {
      cwd: workspacePath,
      timeout: 120_000,
    });

    log.info({ branch, owner, repo, commit: sha }, "Branch pushed successfully");

    return { branch, pushed: true, commit: sha };
  } catch (err) {
    const stderr = (err as { stderr?: Buffer })?.stderr?.toString() ?? "";
    // Strip internal paths to avoid leaking server filesystem layout
    const sanitized = stderr.replace(/\/[^\s:]+/g, "<path>");
    throw new Error(`Git push failed: ${sanitized || (err as Error).message}`);
  }
}
