/**
 * The pull request tool of web conversations (#14893, flag `merge-tool`). Its own builder: the one in `github-tools.ts`, which the
 * legacy runner uses, takes any base, checks no grant and hands GitHub's text on.
 *
 * What holds here: nothing is sent without a grant the gate wrote for exactly these arguments, against another base than the
 * repository's default branch, after the connected repository changed, or after Stop or another end event (the call is registered in
 * `approved-push-runs.ts` like an approved push; once the request is sent, nothing cuts it). The token names this one repository and
 * the one permission a pull request needs. The request is sent once; an unknown outcome is looked up and otherwise said as one. A
 * failure is a closed class in the reports of this file and in the answer: never GitHub's text, a branch name or a title. A refused
 * token request is also logged by `github-app.ts`, with the start of GitHub's answer to it.
 *
 * Only `cc-github-push.ts` builds it, lazily, after every precondition held.
 */
import { tool } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod/v4";
import { TOOL_INPUT_CAPS } from "./approval/canonical";
import { checkGrant, grantRefusalResponse, REPO_CHANGED_NEXT_STEP, reportGrantRefused, type ExecutionGrants } from "./approval/grants";
import { reportApprovalOp } from "./approval/ops";
import { CREATE_PULL_REQUEST_TOOL } from "./approval/tools";
import { assertRepoStillConnected, ENDED_BECAUSE, NO_ACCESS_TEXT, NOT_COVERED_TEXT, REPO_CHANGED_TEXT, REPO_UNVERIFIED_TEXT } from "./approved-github-call";
import { ApprovedPushEndedError, ApprovedPushRefusal, beginApprovedPushRun, type ApprovedPushEndedBy, type ApprovedPushRun } from "./approved-push-runs";
import { pullRequestBranchProblem } from "./branch-validation";
import type { ConnectedRepoCheck } from "./connected-repo-revalidate";
import { githubApiGet, githubApiPost, type GithubGetOpts } from "./github-api";
import { requestPhase } from "./github-request-phase";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";

const log = createChildLogger("web-pull-request");

type ToolTextResponse = { content: { type: "text"; text: string }[]; isError?: true };

const CAPS = TOOL_INPUT_CAPS[CREATE_PULL_REQUEST_TOOL];
/** The first list and its token, retries included; and, on its own clock, the lookup after a request without a clear answer. */
const LIST_MS = 60_000;
const LOOKUP_MS = 30_000;

export interface WebPullRequestToolOpts {
  installationId: number;
  owner: string;
  repo: string;
  /** The registrar's validated default branch: the only base. */
  defaultBranch: string;
  /** The object the gate writes to. */
  readonly grants: ExecutionGrants;
  /** Whose call it is: an end event matches on these, and the reports name them. */
  userId: string;
  workspaceId: string;
  conversationId: string;
  /** A fresh read of the workspace's repository connection. */
  checkRepo: () => Promise<ConnectedRepoCheck>;
}

type FailureClass =
  | "http_3xx" | "http_401" | "http_403" | "http_404" | "http_408" | "http_422" | "http_429" | "http_4xx" | "http_5xx"
  | "server_key_refused" | "scope_refused" | "rate_limited" | "network" | "timeout" | "bad_shape" | "other";

const CLASS_OF_STATUS: ReadonlyMap<number, FailureClass> = new Map([
  [401, "http_401"], [403, "http_403"], [404, "http_404"], [408, "http_408"], [422, "http_422"], [429, "http_429"],
]);

/** What went wrong, as closed words. `unknown` = the request may have been carried out and has no clear answer. */
interface Failure {
  readonly failure: FailureClass;
  /** What GitHub refused: the token request, or the call itself. */
  readonly refused: "token" | "request";
  readonly unknown: boolean;
}

/** GitHub answered 2xx with something this file cannot read. */
class BadShapeError extends Error {}

function classOf(err: { name?: unknown; message?: unknown } | null | undefined, status: unknown, mintReason: unknown): FailureClass {
  if (mintReason === "readback_refused") return "scope_refused";
  if (typeof status === "number") {
    // Asked for a token: 401 refuses the server's own key, 422 says that the app does not cover this repository or permission.
    if (mintReason !== undefined && status === 401) return "server_key_refused";
    if (mintReason !== undefined && status === 422) return "scope_refused";
    // The phrase is `github-api.ts`'s own, not GitHub's.
    if (status === 403 && typeof err?.message === "string" && /rate limit/i.test(err.message)) return "rate_limited";
    return CLASS_OF_STATUS.get(status) ?? (status >= 500 ? "http_5xx" : status >= 400 ? "http_4xx" : "http_3xx");
  }
  if (err instanceof BadShapeError) return "bad_shape";
  if (err?.name === "TimeoutError" || err?.name === "AbortError") return "timeout";
  return err instanceof TypeError ? "network" : "other";
}

function classify(thrown: unknown): Failure {
  const phase = requestPhase(thrown);
  const err = (phase === undefined ? thrown : (thrown as Error).cause) as
    | { name?: unknown; message?: unknown; statusCode?: unknown; mintStatus?: unknown; mintReason?: unknown }
    | null
    | undefined;
  const mint = err?.mintReason !== undefined;
  const failure = classOf(err, mint ? err?.mintStatus : err?.statusCode, err?.mintReason);
  // A 5xx or a 408 can follow a request that was carried out. Any other status is GitHub's refusal.
  const unclear = failure === "http_5xx" || failure === "http_408" || failure === "bad_shape";
  return { failure, refused: mint ? "token" : "request", unknown: phase === "sent" || phase === "accepted" || (!mint && unclear) };
}

const NOT_OPENED =
  "No pull request was opened. The Owner's approval for it is spent, although the card still says this was released to you. Tell the user both in plain words.";
const AGAIN_ONLY_IF_ASKED = "Another try needs a new approval. Do not call this tool again unless the user asks.";
const LOOK_ON_GITHUB =
  "If you can read pull requests in this conversation, look once whether one from this branch is open and tell the user what you find. Otherwise ask them to look at the repository's pull requests on GitHub.";
const UNKNOWN_OUTCOME = `GitHub gave no clear answer, so the pull request may or may not have been opened. ${LOOK_ON_GITHUB} The Owner's approval for it is spent. Do not call this tool again unless the user says that none was opened.`;
const GRANT_MISSING = `The approval could not be applied to this call, so this call opened nothing. An identical call may have opened the pull request. ${LOOK_ON_GITHUB} Do not call this tool again unless the user asks.`;
const SERVER_PROBLEM =
  "The pull request could not be opened because of a problem on the server. Ask the user whether to try once more. If it fails again, they should contact support.";
const UNREACHABLE = "GitHub could not be reached or did not answer as expected. The user can try again in a few minutes.";
const RATE_LIMITED = "GitHub is limiting requests for this workspace. The user can try again in a few minutes.";
const MOVED =
  "GitHub did not carry out the request. The repository may have been renamed or moved. Tell the user that the workspace Owner can check its name on GitHub and the repository connection in Settings, and that they should then start a new conversation.";
const NOT_ACCEPTED =
  "GitHub did not accept this pull request. The usual reasons are that the branch has no new commits compared with the base branch, that it is not on GitHub yet, that a pull request from it is already open, or that the repository's default branch was renamed. Check the first three, and push the branch first if it is missing. After a rename the user has to start a new conversation.";
const ARCHIVED = `${NO_ACCESS_TEXT} An archived repository accepts no pull requests.`;
const BAD_BRANCHES =
  "The base must be the repository's default branch, and the head must be another valid branch name of the connected repository, without an owner in front.";
const ALREADY_OPEN = "This pull request was already open, so none was opened. The approved title and description were not applied to it.";
const FOUND_AFTER = "GitHub gave no clear answer to the request. This pull request from the branch is open now, so it is probably the one that was requested.";

const FAILURE_TEXT: Readonly<Record<FailureClass, string>> = {
  http_3xx: MOVED,
  http_401: NO_ACCESS_TEXT,
  http_403: ARCHIVED,
  http_404: NO_ACCESS_TEXT,
  http_408: UNREACHABLE,
  http_422: NOT_ACCEPTED,
  http_429: RATE_LIMITED,
  http_4xx: MOVED,
  http_5xx: UNREACHABLE,
  server_key_refused: SERVER_PROBLEM,
  scope_refused: NOT_COVERED_TEXT,
  rate_limited: RATE_LIMITED,
  network: UNREACHABLE,
  timeout: UNREACHABLE,
  bad_shape: UNREACHABLE,
  other: UNREACHABLE,
};

const refused = (text: string): ToolTextResponse => ({ content: [{ type: "text", text }], isError: true });
const notOpened = (text: string): ToolTextResponse => refused(`${text} ${NOT_OPENED} ${AGAIN_ONLY_IF_ASKED}`);
/** Ended before the request was sent. After a disconnect no approval in this conversation can work. */
const endedAnswer = (endedBy: ApprovedPushEndedBy): ToolTextResponse => {
  const stopped = `The call was stopped before anything was sent to GitHub${ENDED_BECAUSE[endedBy]}.`;
  return endedBy === "repo_disconnected" ? refused(`${stopped} ${NOT_OPENED} ${REPO_CHANGED_NEXT_STEP}`) : notOpened(stopped);
};

/** The end of an approved call that did not simply open its pull request. Closed words only. */
interface Finding {
  readonly stage: "arguments" | "repo_check" | "list" | "create";
  readonly class: FailureClass | "base_not_default" | "head_invalid" | "repo_changed" | "repo_unverified" | "shutdown";
  readonly refused?: Failure["refused"];
  readonly outcome: "not_opened" | "found_open" | "unknown";
}

const pullNumber = (pr: unknown): number | undefined => {
  const n = (pr as { number?: unknown } | null | undefined)?.number;
  return typeof n === "number" && Number.isSafeInteger(n) && n > 0 ? n : undefined;
};

/** Needs the `any`-schema return the SDK's own arrays use, as in `github-tools.ts`. */
export function buildWebPullRequestTool(opts: WebPullRequestToolOpts): ReturnType<typeof tool<any>> {
  const { installationId, owner, repo, defaultBranch, grants, userId, workspaceId, conversationId, checkRepo } = opts;
  const who = { userId, workspaceId, conversationId };
  const slug = `${owner}/${repo}`.toLowerCase();
  const pulls = `/repos/${owner}/${repo}/pulls`;
  const call = {
    redirect: "manual",
    scope: { owner, repo, permissions: { pull_requests: "write" } },
  } as const satisfies GithubGetOpts;

  /**
   * The ONE place a failure is reported: closed words and the ids of the call, never the Error (#8629). Each combination has its own
   * Sentry issue. Once per call and after its outcome is known, except when the server stops after the request was sent: then what is
   * known at that moment is reported, and what still arrives is not (a success leaves its log line). What GitHub or the user settled in
   * the normal way is a warning, anything else an error: a 422 is normal for the request itself, and a fault of our query for the list.
   */
  const report = (f: Finding, detail: { cause?: string; lookup?: FailureClass } = {}): void => {
    const op = "open-failed";
    const facts = { stage: f.stage, class: f.class, refused: f.refused ?? "none", outcome: f.outcome };
    const normal = f.outcome === "found_open" || f.class === "repo_changed" || (f.stage === "create" && f.class === "http_422");
    (normal ? warnSilentFallback : reportSilentFallback)(null, {
      feature: "web-pull-request",
      op,
      tags: facts,
      extra: { ...facts, ...detail, ...who },
      fingerprint: ["web-pull-request", op, ...Object.values(facts)],
      message: "web create_pull_request: the approved request failed or had no clear answer",
    });
  };

  const opened = (number: number, how: "opened" | "already_open" | "found_after"): ToolTextResponse => {
    // WARN is the level that reaches the log store, not a severity (as in `trigger-workflow.ts`).
    log.warn({ outcome: how, number, ...who }, "Web pull request");
    const note = how === "already_open" ? ALREADY_OPEN : how === "found_after" ? FOUND_AFTER : undefined;
    // The address is built here: what GitHub's answer says is not passed on.
    const answer = { number, url: `https://github.com/${owner}/${repo}/pull/${number}`, alreadyOpen: how === "already_open", ...(note ? { note } : {}) };
    return { content: [{ type: "text", text: JSON.stringify(answer) }] };
  };

  /** The open pull request from `head` of this repository into the default branch, if there is one. */
  async function findOpen(head: string, signal: AbortSignal): Promise<number | undefined> {
    const query = new URLSearchParams({ state: "open", head: `${owner}:${head}`, base: defaultBranch, per_page: "10" });
    const rows = await githubApiGet<unknown>(installationId, `${pulls}?${query}`, { ...call, signal });
    if (!Array.isArray(rows)) throw new BadShapeError("the list of pull requests is not a list");
    // GitHub ignores a filter it cannot read and then lists every pull request, a fork of the same owner's included: each row is checked.
    const match = rows.find((r: { head?: { ref?: unknown; repo?: { full_name?: unknown } | null }; base?: { ref?: unknown } } | null) => {
      const from = r?.head?.repo?.full_name;
      return r?.head?.ref === head && r?.base?.ref === defaultBranch && typeof from === "string" && from.toLowerCase() === slug;
    });
    return pullNumber(match);
  }

  type Args = { head: string; base: string; title: string; body?: string };

  /** What an open call knows when the server stops under it. */
  interface Progress {
    /** GitHub's clear refusal of the request, while the lookup after it still runs. */
    refusal?: Failure;
    /** The end of the call was reported at the stop. */
    reported: boolean;
  }

  /** With a grant for these arguments. Throws only before the request was sent. */
  async function open(run: ApprovedPushRun, args: Args, progress: Progress): Promise<ToolTextResponse> {
    await assertRepoStillConnected(run, checkRepo);

    let existing: number | undefined;
    try {
      existing = await findOpen(args.head, AbortSignal.any([run.signal, AbortSignal.timeout(LIST_MS)]));
    } catch (err) {
      if (run.ended) throw run.ended;
      // Without the list a second pull request could be the result, so nothing is opened.
      const { failure, refused: what } = classify(err);
      report({ stage: "list", class: failure, refused: what, outcome: "not_opened" });
      // A 422 here is about the query, not about this pull request.
      return notOpened(failure === "http_422" ? UNREACHABLE : FAILURE_TEXT[failure]);
    }
    if (existing !== undefined) return opened(existing, "already_open");

    let failed: Failure;
    try {
      const created = await githubApiPost<unknown>(
        installationId,
        pulls,
        { head: args.head, base: args.base, title: args.title, ...(args.body !== undefined ? { body: args.body } : {}) },
        "POST",
        // The last look at Stop and the other end events, after the token. From there on nothing ends the call: its outcome would be unknown.
        { ...call, retry: false, scrub: true, onSend: () => run.markPushStarted() },
      );
      const number = pullNumber(created);
      if (number !== undefined) return opened(number, "opened");
      failed = { failure: "bad_shape", refused: "request", unknown: true };
    } catch (err) {
      if (run.ended) throw run.ended;
      failed = classify(err);
    }

    if (!failed.unknown) progress.refusal = failed;
    let found: number | undefined;
    let lookup: FailureClass | undefined;
    // Unknown: it may have been opened. 422: another request may have opened it since the list was read.
    if (failed.unknown || failed.failure === "http_422") {
      try {
        found = await findOpen(args.head, AbortSignal.timeout(LOOKUP_MS));
      } catch (err) {
        lookup = classify(err).failure;
      }
    }
    const outcome = found !== undefined ? "found_open" : failed.unknown ? "unknown" : "not_opened";
    if (!progress.reported) report({ stage: "create", class: failed.failure, refused: failed.refused, outcome }, lookup === undefined ? {} : { lookup });
    if (found !== undefined) return opened(found, failed.unknown ? "found_after" : "already_open");
    return failed.unknown ? refused(UNKNOWN_OUTCOME) : notOpened(FAILURE_TEXT[failed.failure]);
  }

  return tool(
    "create_pull_request",
    "Open a pull request on the user's connected GitHub repository, from a branch that is already on GitHub into the default branch. " +
      "If the branch is not on GitHub yet, push it first with `github_push_branch`. If a pull request from that branch is already open, " +
      "this returns it unchanged. Requires the workspace Owner's approval.",
    {
      head: z.string().max(CAPS.head).describe("The branch with the changes (just the name, not owner:branch)"),
      base: z.string().max(CAPS.base).describe(`The branch to merge into: always ${defaultBranch}, the repository's default branch`),
      title: z.string().max(CAPS.title).describe("Title of the pull request (not empty)"),
      body: z.string().max(CAPS.body).optional().describe("Description of the pull request (markdown)"),
    },
    async (args): Promise<ToolTextResponse> => {
      const grant = checkGrant(grants, CREATE_PULL_REQUEST_TOOL, args);
      if (grant.kind !== "granted") {
        // `checkGrant` reported a refusal. `legacy`: the gate never ran in this session, so nobody approved the call.
        if (grant.kind === "legacy") reportGrantRefused(CREATE_PULL_REQUEST_TOOL, "grant_missing", null, { stage: "flow_not_run" }, workspaceId);
        return grantRefusalResponse("grant_missing", GRANT_MISSING);
      }
      // The gate refuses these before a card (`gate.ts`); this keeps the rule with the call.
      const problem = pullRequestBranchProblem(args.head, args.base, defaultBranch);
      if (problem !== null) {
        report({ stage: "arguments", class: problem, outcome: "not_opened" });
        return notOpened(BAD_BRANCHES);
      }

      let run: ApprovedPushRun | undefined;
      const progress: Progress = { reported: false };
      // The same fields as for a push (`github-tools.ts`) without its `phase`, and like there no id (Article 30, PA-38).
      const reportEnded = ({ endedBy, closeReason }: Pick<ApprovedPushEndedError, "endedBy"> & { closeReason?: string }): void =>
        reportApprovalOp("consumedAborted", null, {
          toolName: CREATE_PULL_REQUEST_TOOL,
          extra: { path: "handler", ended_by: endedBy, ...(closeReason ? { close_reason: closeReason } : {}) },
        });
      try {
        const current = (run = beginApprovedPushRun(who));
        current.onShutdown = () => {
          // The process may be gone before the call ends, so its end is reported here, once.
          progress.reported = true;
          const { refusal } = progress;
          if (!current.pushStarted) reportEnded({ endedBy: "shutdown" });
          else if (refusal) report({ stage: "create", class: refusal.failure, refused: refusal.refused, outcome: "not_opened" });
          else report({ stage: "create", class: "shutdown", outcome: "unknown" });
        };
        return await open(current, args, progress);
      } catch (err) {
        if (err instanceof ApprovedPushEndedError) {
          if (!progress.reported) reportEnded(err);
          return endedAnswer(err.endedBy);
        }
        if (err instanceof ApprovedPushRefusal && (err.reason === "repo_changed" || err.reason === "repo_unverified")) {
          report({ stage: "repo_check", class: err.reason, outcome: "not_opened" }, err.detail === undefined ? {} : { cause: err.detail });
          // A changed connection says itself what to do next.
          return err.reason === "repo_changed" ? refused(`${NOT_OPENED} ${REPO_CHANGED_TEXT}`) : notOpened(REPO_UNVERIFIED_TEXT);
        }
        throw err;
      } finally {
        run?.finish();
      }
    },
  );
}
