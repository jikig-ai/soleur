/**
 * The merge tool of web conversations (#14893 Phase 3, flag `merge-tool`): merges one pull request after the workspace Owner approved
 * exactly that merge.
 *
 * What holds here:
 *  - Nothing is sent without a grant the gate wrote for these arguments. The grant names the repository's id, the head, the base
 *    commit and what the card said about the checks.
 *  - GitHub is asked again just before the call (`recheckMerge`): what it compares, and the short time it cannot cover, are in the
 *    ADR-309 addendum of 2027-01-01, point 4. When something no longer fits, the approval is spent and nothing is merged.
 *  - The merge is asked for once, with the approved head (`sha`), so GitHub refuses another version. Without a clear answer the pull
 *    request is read once more after a short wait, and never merged a second time.
 *  - Title and message of the commit are written here: fixed words, the number and the approval's id. No text of the agent, of the pull
 *    request or of a person (CLO K4).
 *  - The token names this one repository and the two permissions a merge needs. A report holds closed words and the ids of the call.
 *
 * Only `cc-github-push.ts` builds it, lazily, after every precondition held.
 */
import { tool } from "@anthropic-ai/claude-agent-sdk";
import { z } from "zod/v4";
import { MERGE_CARD_COPY } from "@/lib/approval-copy";
import { MERGE_METHODS, type MergeMethod, type MergeResult } from "@/lib/approval-merge";
import { checkGrant, grantRefusalResponse, reportGrantRefused, type ExecutionBinding, type ExecutionGrants } from "./approval/grants";
import {
  mergeChangedText,
  mergeOutcomeText,
  mergeRefusalAfterApprovalText,
  MergeStateError,
  type MergeChangedCode,
  type MergeFinding,
  type MergeSubject,
} from "./approval/merge-refusal";
import { reportApprovalOp } from "./approval/ops";
import { MERGE_PULL_REQUEST_TOOL } from "./approval/tools";
import { assertRepoStillConnected } from "./approved-github-call";
import { ApprovedPushEndedError, ApprovedPushRefusal, beginApprovedPushRun, type ApprovedPushRun } from "./approved-push-runs";
import type { ConnectedRepoCheck } from "./connected-repo-revalidate";
import { COMMIT_SHA_RE } from "./approval/canonical";
import { errorClass } from "./errno-code";
import { githubApiPost } from "./github-api";
import { MergeChangedError, readMerged, recheckMerge, requestFinding } from "./github-merge-state";
import { requestPhase } from "./github-request-phase";
import { delay } from "./github-retry";
import { createChildLogger } from "./logger";
import { reportSilentFallback, warnSilentFallback } from "./observability";

const log = createChildLogger("web-merge");

type ToolTextResponse = { content: { type: "text"; text: string }[]; isError?: true };
type ApprovedMergeGrant = NonNullable<ExecutionBinding["merge"]>;

/** How long after a call without a clear answer the pull request is read again, and how long that read may take. */
export const MERGE_REREAD_MS = 10_000;
const REREAD_DEADLINE_MS = 30_000;

export interface WebMergeToolOpts {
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
  /** How many members the workspace has now. */
  countMembers: () => Promise<number>;
  /** Tells the open card how the merge ended. */
  onResult: (approvalId: string, result: MergeResult) => void;
}

/** What the merge commit says. Nothing else may be filled in. */
export const mergeCommitText = (number: number, approvalId: string): { commit_title: string; commit_message: string } => ({
  commit_title: MERGE_CARD_COPY.commitTitle(number),
  commit_message: `An Owner of the Soleur workspace approved this merge.\n\nSoleur-Approval: ${approvalId}`,
});

const GRANT_MISSING =
  "The approval could not be applied to this call, so this call merged nothing. An identical call may have merged the pull request. Say both to the user in plain words, and that they should look at it on GitHub. Do not call this tool again unless the user asks.";

const answer = (text: string): ToolTextResponse => ({ content: [{ type: "text", text }] });
const refused = (text: string): ToolTextResponse => ({ ...answer(text), isError: true });

/** What GitHub did with the one call. `commit`: the new commit, when GitHub named it. `finding`: why the call was never sent. */
type Sent =
  | { readonly outcome: "merged"; readonly commit?: string }
  | { readonly outcome: "refused" | "unclear"; readonly cause: string }
  | { readonly outcome: "not_sent"; readonly finding: MergeFinding };

/** GitHub's normal ways to say no: not mergeable, and another head than the approved one. */
const NORMAL_REFUSALS: ReadonlySet<string> = new Set(["http_405", "http_409"]);

/** Needs the `any`-schema return the SDK's own arrays use, as in `github-tools.ts`. */
export function buildWebMergeTool(opts: WebMergeToolOpts): ReturnType<typeof tool<any>> {
  const { installationId, owner, repo, defaultBranch, grants, userId, workspaceId, conversationId } = opts;
  const who = { userId, workspaceId, conversationId };
  const pull = { installationId, owner, repo };

  /**
   * One report per approved call that did not simply merge: closed words and the ids of the call, never an Error (#8629) or GitHub's
   * text. A pull request that changed or is not ready any more is normal and only logged. A warning: GitHub's normal refusals, and an
   * unclear answer that turned out to be a merge. The rest is an error.
   */
  const report = (stage: "recheck" | "repo_check" | "merge", cause: string, outcome: "not_merged" | "unknown" | "merged", warn = false): void => {
    const op = "merge-failed";
    const facts = { stage, cause, outcome };
    (warn ? warnSilentFallback : reportSilentFallback)(null, {
      feature: "web-merge",
      op,
      tags: facts,
      extra: { ...facts, ...who },
      fingerprint: ["web-merge", op, ...Object.values(facts)],
      message: "web github_merge_pull_request: the approved merge failed or had no clear answer",
    });
  };

  /** The one merge call. */
  async function send(run: ApprovedPushRun, number: number, method: MergeMethod, approved: ApprovedMergeGrant): Promise<Sent> {
    try {
      const done = await githubApiPost<{ merged?: unknown; sha?: unknown }>(
        installationId,
        `/repos/${owner}/${repo}/pulls/${number}/merge`,
        { sha: approved.headSha, merge_method: method, ...mergeCommitText(number, approved.approvalId) },
        "PUT",
        {
          retry: false,
          scrub: true,
          redirect: "manual",
          scope: { owner, repo, permissions: { contents: "write", pull_requests: "write" } },
          // The last look at Stop and the other end events, after the token. From there on nothing ends the call: its outcome would be unknown.
          onSend: () => run.markPushStarted(),
        },
      );
      if (done?.merged !== true) return { outcome: "unclear", cause: "bad_shape" };
      return { outcome: "merged", ...(typeof done.sha === "string" && COMMIT_SHA_RE.test(done.sha) ? { commit: done.sha } : {}) };
    } catch (err) {
      if (run.ended) throw run.ended;
      const phase = requestPhase(err);
      if (phase === "not_sent") return { outcome: "not_sent", finding: requestFinding((err as Error).cause, "github_unreachable") };
      if (phase !== undefined) return { outcome: "unclear", cause: phase };
      const { statusCode } = (err ?? {}) as { statusCode?: unknown };
      if (typeof statusCode !== "number") return { outcome: "unclear", cause: errorClass(err) };
      // A 5xx or a 408 can follow a merge that was carried out. Any other status is GitHub's refusal, and final.
      return { outcome: statusCode >= 500 || statusCode === 408 ? "unclear" : "refused", cause: `http_${statusCode}` };
    }
  }

  /** With a grant for these arguments. Throws only before the call was sent. */
  async function merge(run: ApprovedPushRun, number: number, method: MergeMethod, approved: ApprovedMergeGrant, cutOff: () => boolean): Promise<ToolTextResponse> {
    const subject: MergeSubject = { repo: `${owner}/${repo}`, number, main: defaultBranch, method };
    const notStarted = (text: string, result: MergeResult = "not_merged_soleur"): ToolTextResponse => {
      opts.onResult(approved.approvalId, result);
      return refused(text);
    };
    const notReady = (err: MergeStateError, stage: "recheck" | "merge" = "recheck"): ToolTextResponse => {
      if (err.fault) report(stage, `${err.fault}:${err.cause ?? "none"}`, "not_merged");
      else log.warn({ outcome: "not_ready", stage, codes: err.codes, cause: err.cause, number, ...who }, "Web merge");
      return notStarted(mergeRefusalAfterApprovalText(err), err.codes.includes("already_merged") ? "already_merged" : undefined);
    };
    const changed = (code: MergeChangedCode): ToolTextResponse => notStarted(mergeChangedText(subject, code, approved.headSha));

    try {
      await assertRepoStillConnected(run, opts.checkRepo);
    } catch (err) {
      if (!(err instanceof ApprovedPushRefusal)) throw err;
      if (err.reason === "repo_changed") return notReady(new MergeStateError([{ code: "repository_changed" }], subject));
      report("repo_check", err.detail ?? err.reason, "not_merged");
      return changed("repo_unverified");
    }
    try {
      await recheckMerge({ ...pull, defaultBranch, number, method, countMembers: opts.countMembers, signal: run.signal }, approved);
    } catch (err) {
      if (run.ended) throw run.ended;
      if (err instanceof MergeStateError) return notReady(err);
      if (err instanceof MergeChangedError) {
        log.warn({ outcome: err.code, number, ...who }, "Web merge");
        return changed(err.code);
      }
      return notReady(new MergeStateError([{ code: "github_unreachable", cause: errorClass(err) }], subject));
    }

    const sent = await send(run, number, method, approved);
    if (sent.outcome === "not_sent") return notReady(new MergeStateError([sent.finding], subject), "merge");
    let merged = sent.outcome === "merged";
    let cause = sent.outcome === "merged" ? "none" : sent.cause;
    if (sent.outcome === "unclear") {
      await delay(MERGE_REREAD_MS);
      try {
        // `false` is not "was not merged": the call can still be on its way at GitHub, or somebody merged another version.
        merged = await readMerged({ ...pull, number, headSha: approved.headSha }, AbortSignal.timeout(REREAD_DEADLINE_MS));
      } catch (err) {
        cause += `:reread_${errorClass(err)}`;
      }
    }
    const outcome = merged ? "merged" : sent.outcome === "refused" ? "not_merged" : "unknown";
    // At shutdown the outcome was already reported as unknown.
    if (sent.outcome !== "merged" && !cutOff()) report("merge", cause, outcome, merged || NORMAL_REFUSALS.has(cause));
    // WARN is the level that reaches the log store, not a severity (as in `trigger-workflow.ts`).
    log.warn({ outcome, number, ...who }, "Web merge");
    opts.onResult(approved.approvalId, outcome === "not_merged" ? "not_merged_github" : outcome);
    const text = mergeOutcomeText(subject, outcome, sent.outcome === "merged" ? sent.commit : undefined);
    return merged ? answer(text) : refused(text);
  }

  return tool(
    "github_merge_pull_request",
    `Merge a pull request of the user's connected GitHub repository into ${defaultBranch}, its default branch. Call it only when the user ` +
      "asks for the merge. The workspace Owner approves the exact version on a card first. Soleur reads the state of the pull request from " +
      "GitHub before the card and again just before the merge, and refuses when something is not ready: the result then says what to do. " +
      "The card shows the repository, the number, the version and the one it goes into, the method, how many checks passed, how many files " +
      "and lines change, the areas Soleur guesses from file names, and fixed warnings. It does not show the title, the description, or the " +
      "names of files or checks. Soleur writes the text of the merge commit.",
    {
      pull_number: z.number().int().positive().describe("The number of the pull request"),
      method: z.enum(MERGE_METHODS).describe("squash: all the work becomes one commit. merge: every commit is kept and a merge commit joins them. Use squash unless the user wants the commits kept."),
    },
    async (args): Promise<ToolTextResponse> => {
      const { pull_number: number, method } = args;
      const grant = checkGrant(grants, MERGE_PULL_REQUEST_TOOL, args);
      const approved = grant.kind === "granted" ? grant.binding.merge : undefined;
      if (approved === undefined) {
        // `checkGrant` reported a refusal. Otherwise the gate never ran in this session, or wrote a grant without what a merge needs.
        if (grant.kind !== "refuse") reportGrantRefused(MERGE_PULL_REQUEST_TOOL, "grant_missing", null, { stage: "flow_not_run" }, workspaceId);
        return grantRefusalResponse("grant_missing", GRANT_MISSING);
      }

      let run: ApprovedPushRun | undefined;
      let cutOff = false;
      const reportEnded = ({ endedBy, closeReason }: Pick<ApprovedPushEndedError, "endedBy"> & { closeReason?: string }): void => {
        reportApprovalOp("consumedAborted", null, {
          toolName: MERGE_PULL_REQUEST_TOOL,
          extra: { path: "handler", ended_by: endedBy, ...(closeReason ? { close_reason: closeReason } : {}) },
        });
        opts.onResult(approved.approvalId, "stopped");
      };
      try {
        const current = (run = beginApprovedPushRun(who));
        current.onShutdown = () => {
          // The process may be gone before the call ends, so its end is reported here, once.
          cutOff = true;
          if (!current.pushStarted) return reportEnded({ endedBy: "shutdown" });
          report("merge", "shutdown", "unknown");
          opts.onResult(approved.approvalId, "unknown");
        };
        return await merge(current, number, method, approved, () => cutOff);
      } catch (err) {
        if (!(err instanceof ApprovedPushEndedError)) throw err;
        if (!cutOff) reportEnded(err);
        const subject: MergeSubject = { repo: `${owner}/${repo}`, number, main: defaultBranch, method };
        // After a disconnect no approval of this conversation can work, so "try again" would be wrong.
        if (err.endedBy === "repo_disconnected") return refused(mergeRefusalAfterApprovalText(new MergeStateError([{ code: "repository_changed" }], subject)));
        return refused(mergeChangedText(subject, "ended", approved.headSha));
      } finally {
        run?.finish();
      }
    },
  );
}
