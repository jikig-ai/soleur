/**
 * The pull request tool of web conversations (#14893, flag `merge-tool`). Its own builder: the one in `github-tools.ts`, which the
 * legacy runner uses, takes any base, checks no grant and hands GitHub's text on.
 *
 * What holds here: nothing is sent without a grant the gate wrote for exactly these arguments, against another base than the
 * repository's default branch, or after the connected repository changed; the token names this one repository and the one permission
 * a pull request needs; the request is sent once, and an unknown outcome is looked up and otherwise said as one; and a failure is a
 * closed class in the log, in Sentry and in the answer, never GitHub's text, a branch name or a title.
 *
 * Only `cc-github-push.ts` builds it, lazily, after every precondition held.
 */
import { tool } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod/v4";
import { TOOL_INPUT_CAPS } from "./approval/canonical";
import { checkGrant, grantRefusalResponse, reportGrantRefused, REPO_CHANGED_NEXT_STEP, type ExecutionGrants } from "./approval/grants";
import { CREATE_PULL_REQUEST_TOOL } from "./approval/tools";
import { validateBranchFormat } from "./branch-validation";
import type { ConnectedRepoCheck } from "./connected-repo-revalidate";
import { githubApiGet, githubApiPost, type GithubGetOpts } from "./github-api";
import { reportSilentFallback } from "./observability";

type ToolTextResponse = { content: { type: "text"; text: string }[]; isError?: true };

const CAPS = TOOL_INPUT_CAPS[CREATE_PULL_REQUEST_TOOL];

export interface WebPullRequestToolOpts {
  installationId: number;
  owner: string;
  repo: string;
  /** The registrar's validated default branch: the only base. */
  defaultBranch: string;
  /** The object the gate writes to. */
  readonly grants: ExecutionGrants;
  /** A fresh read of the workspace's repository connection. */
  checkRepo: () => Promise<ConnectedRepoCheck>;
}

type FailureClass =
  | "http_401" | "http_403" | "http_404" | "http_422" | "http_429" | "http_5xx" | "http_other"
  | "rate_limited" | "scope_refused" | "network" | "timeout" | "other";
type Stage = "repo_check" | "list" | "create";

const KNOWN_STATUS: ReadonlySet<number> = new Set([401, 403, 404, 422, 429]);

/** What went wrong, as closed words. `mint` = the token was refused; `unknown` = the request may have reached GitHub and has no answer. */
interface Failure {
  readonly failure: FailureClass;
  readonly mint: boolean;
  readonly unknown: boolean;
}

function classify(thrown: unknown): Failure {
  const phase = (thrown as { name?: unknown } | null)?.name === "GitHubRequestPhaseError" ? (thrown as { phase?: unknown }).phase : undefined;
  const err = (phase === undefined ? thrown : (thrown as Error).cause) as
    | { name?: unknown; message?: unknown; statusCode?: unknown; mintStatus?: unknown; mintReason?: unknown }
    | null
    | undefined;
  const mint = err?.mintReason !== undefined;
  const status = mint ? err?.mintStatus : err?.statusCode;
  const failure = ((): FailureClass => {
    if (err?.mintReason === "readback_refused") return "scope_refused";
    if (typeof status === "number") {
      if (status === 403 && typeof err?.message === "string" && /rate limit/i.test(err.message)) return "rate_limited";
      if (KNOWN_STATUS.has(status)) return `http_${status}` as FailureClass;
      return status >= 500 ? "http_5xx" : "http_other";
    }
    if (err?.name === "TimeoutError" || err?.name === "AbortError") return "timeout";
    return err instanceof TypeError ? "network" : "other";
  })();
  // A 5xx can follow a request that was carried out. Any other status is GitHub's refusal.
  return { failure, mint, unknown: phase === "sent" || phase === "accepted" || (!mint && failure === "http_5xx") };
}

const NOTHING_OPENED =
  "No pull request was opened. The Owner's approval for it is spent, so another try needs a new approval: ask for one only if the user wants it.";
const UNKNOWN_OUTCOME =
  "GitHub gave no clear answer, so the pull request may or may not have been opened. Tell the user so and ask them to look at the repository's pull requests on GitHub. The Owner's approval for it is spent. Do not call this tool again unless the user says that none was opened.";
const NO_ACCESS =
  "GitHub did not accept the Soleur app's access to this repository. Tell the user that the workspace Owner can check on GitHub that the app covers this repository and that its permissions are accepted.";
const UNREACHABLE = "GitHub could not be reached or did not answer as expected. The user can try again in a few minutes.";
const RATE_LIMITED = "GitHub is limiting requests for this workspace. The user can try again in a few minutes.";
const NOT_ACCEPTED =
  "GitHub did not accept this pull request. The usual reasons are that the branch has no new commits compared with the base branch, or that it is not on GitHub yet. Check both, and push the branch first if it is missing.";
const BAD_BRANCHES =
  "The base must be the repository's default branch, and the head must be another valid branch name of the connected repository, without an owner in front.";
const REPO_UNCONFIRMED = "The repository connection of this workspace could not be confirmed. The user can try again in a few minutes.";
const REPO_CHANGED = `The repository connected to this workspace changed after this conversation started or after the approval. ${REPO_CHANGED_NEXT_STEP}`;

const FAILURE_TEXT: Readonly<Record<FailureClass, string>> = {
  http_401: NO_ACCESS,
  http_403: NO_ACCESS,
  http_404: NO_ACCESS,
  http_422: NOT_ACCEPTED,
  scope_refused: NO_ACCESS,
  http_429: RATE_LIMITED,
  rate_limited: RATE_LIMITED,
  http_5xx: UNREACHABLE,
  http_other: UNREACHABLE,
  network: UNREACHABLE,
  timeout: UNREACHABLE,
  other: UNREACHABLE,
};

const refused = (text: string): ToolTextResponse => ({ content: [{ type: "text", text }], isError: true });

/** The ONE place a failure is reported: closed words only, never the Error (#8629), so each class has its own Sentry issue. */
function report(stage: Stage, failure: string): void {
  const op = "open-failed";
  reportSilentFallback(null, {
    feature: "web-pull-request",
    op,
    tags: { stage, class: failure },
    extra: { stage, class: failure },
    fingerprint: ["web-pull-request", op, stage, failure],
    message: "web create_pull_request: the approved pull request was not confirmed as open",
  });
}

function usableBranches(head: string, base: string, defaultBranch: string): boolean {
  try {
    validateBranchFormat(head);
  } catch {
    return false; // its message names the branch
  }
  return base === defaultBranch && head !== base;
}

const pullNumber = (pr: unknown): number | undefined => {
  const n = (pr as { number?: unknown } | null | undefined)?.number;
  return typeof n === "number" && Number.isSafeInteger(n) && n > 0 ? n : undefined;
};

/** Needs the `any`-schema return the SDK's own arrays use, as in `github-tools.ts`. */
// eslint-disable-next-line @typescript-eslint/no-explicit-any -- SDK uses any for heterogeneous tool arrays
export function buildWebPullRequestTool(opts: WebPullRequestToolOpts): ReturnType<typeof tool<any>> {
  const { installationId, owner, repo, defaultBranch, grants, checkRepo } = opts;
  const pulls = `/repos/${owner}/${repo}/pulls`;
  const call = {
    redirect: "manual",
    scope: { owner, repo, permissions: { pull_requests: "write" } },
  } as const satisfies GithubGetOpts;
  const opened = (number: number, alreadyOpen: boolean): ToolTextResponse => ({
    // The address is built here: what GitHub's answer says is not passed on.
    content: [{ type: "text", text: JSON.stringify({ number, url: `https://github.com/${owner}/${repo}/pull/${number}`, alreadyOpen }) }],
  });

  /** The open pull request from `head` into the default branch, if there is one. */
  async function findOpen(head: string): Promise<number | undefined> {
    const query = new URLSearchParams({ state: "open", head: `${owner}:${head}`, base: defaultBranch, per_page: "10" });
    const rows = await githubApiGet<unknown>(installationId, `${pulls}?${query}`, call);
    if (!Array.isArray(rows)) throw new Error("the list of pull requests is not a list");
    // GitHub ignores a filter it cannot read and then lists every pull request, so each row is checked.
    const match = rows.find((r: { head?: { ref?: unknown }; base?: { ref?: unknown } } | null) => r?.head?.ref === head && r?.base?.ref === defaultBranch);
    return pullNumber(match);
  }

  return tool(
    "create_pull_request",
    "Open a pull request on the user's connected GitHub repository, from a branch that is already on GitHub into the default branch. " +
      "Push the branch first with `github_push_branch`. If a pull request from that branch is already open, this returns it. " +
      "Requires the workspace Owner's approval.",
    {
      head: z.string().max(CAPS.head).describe("The branch with the changes (just the name, not owner:branch)"),
      base: z.string().max(CAPS.base).describe(`The branch to merge into: always ${defaultBranch}, the repository's default branch`),
      title: z.string().max(CAPS.title).describe("Title of the pull request"),
      body: z.string().max(CAPS.body).optional().describe("Description of the pull request (markdown)"),
    },
    async (args): Promise<ToolTextResponse> => {
      const grant = checkGrant(grants, CREATE_PULL_REQUEST_TOOL, args);
      if (grant.kind === "refuse") return grantRefusalResponse("grant_missing");
      if (grant.kind === "legacy") {
        // The gate never ran for this call, so nobody approved it.
        reportGrantRefused(CREATE_PULL_REQUEST_TOOL, "grant_missing");
        return grantRefusalResponse("grant_missing");
      }
      // The gate refuses these before a card (`gate.ts`); this keeps the rule with the call.
      if (!usableBranches(args.head, args.base, defaultBranch)) return refused(`${BAD_BRANCHES} ${NOTHING_OPENED}`);

      const connection = await checkRepo();
      if (connection.verdict !== "current") {
        const changed = connection.verdict === "changed";
        report("repo_check", changed ? "changed" : "unverifiable");
        return refused(`${changed ? REPO_CHANGED : REPO_UNCONFIRMED} ${NOTHING_OPENED}`);
      }

      try {
        const existing = await findOpen(args.head);
        if (existing !== undefined) return opened(existing, true);
      } catch (err) {
        // Without the list a second pull request could be the result, so nothing is opened.
        const { failure, mint } = classify(err);
        report("list", failure);
        // A 422 here is never about this pull request: the token was refused, or the query was.
        return refused(`${failure === "http_422" ? (mint ? NO_ACCESS : UNREACHABLE) : FAILURE_TEXT[failure]} ${NOTHING_OPENED}`);
      }

      let failed: Failure;
      try {
        const created = await githubApiPost<unknown>(
          installationId,
          pulls,
          { head: args.head, base: args.base, title: args.title, ...(args.body !== undefined ? { body: args.body } : {}) },
          "POST",
          { ...call, retry: false, scrub: true },
        );
        const number = pullNumber(created);
        if (number !== undefined) return opened(number, false);
        failed = { failure: "other", mint: false, unknown: true };
      } catch (err) {
        failed = classify(err);
      }
      report("create", failed.failure);
      // Unknown: it may have been opened. 422: another request may have opened it since the list was read.
      if (failed.unknown || (failed.failure === "http_422" && !failed.mint)) {
        try {
          const found = await findOpen(args.head);
          if (found !== undefined) return opened(found, !failed.unknown);
        } catch (err) {
          report("list", classify(err).failure);
        }
      }
      if (failed.unknown) return refused(UNKNOWN_OUTCOME);
      return refused(`${failed.mint && failed.failure === "http_422" ? NO_ACCESS : FAILURE_TEXT[failed.failure]} ${NOTHING_OPENED}`);
    },
  );
}
