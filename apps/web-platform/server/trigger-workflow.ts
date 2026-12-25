/**
 * The workflow start behind `github_trigger_workflow` (#1928, #14595): one `workflow_dispatch` request, what its answer
 * means, and the read of the run GitHub named. Limited to 10 starts per session to prevent runaway loops.
 *
 * The approval checks (grant, second read of the branch or tag, session) are the handler's, in github-tools.ts.
 */

import { reportApprovalOp } from "./approval/ops";
import { COMMIT_SHA_RE } from "./approval/canonical";
import { GITHUB_TRIGGER_WORKFLOW_TOOL } from "./approval/tools";
import { githubApiGet, githubApiPost } from "./github-api";
import { delay, underDeadline } from "./github-retry";
import { createChildLogger } from "./logger";

const log = createChildLogger("trigger-workflow");

const MAX_TRIGGERS_PER_SESSION = 10;
/** The whole read of the started run: tries and waits together. */
const RUN_READ_DEADLINE_MS = 10_000;
const RUN_READ_TRIES = 3;
const RUN_READ_WAIT_MS = 1_500;
/** The `status` values GitHub publishes for a run. */
const RUN_STATUSES: ReadonlySet<unknown> = new Set(["queued", "in_progress", "completed", "waiting", "requested", "pending"]);

// ---------------------------------------------------------------------------
// Session limit
// ---------------------------------------------------------------------------

export interface RateLimiter {
  /**
   * Takes a slot in the same step as the limit check, so parallel calls cannot share the last one. Returns the function that
   * gives it back (once, for a start that did not happen), or null when no slot is left.
   */
  reserve(): (() => void) | null;
  remaining(): number;
}

/** A session-scoped limiter for workflow starts. */
export function createRateLimiter(max: number = MAX_TRIGGERS_PER_SESSION): RateLimiter {
  let count = 0;
  return {
    reserve() {
      if (count >= max) return null;
      count += 1;
      let held = true;
      return () => {
        if (held) count -= 1;
        held = false;
      };
    },
    remaining: () => max - count,
  };
}

// ---------------------------------------------------------------------------
// The start
// ---------------------------------------------------------------------------

export interface TriggerWorkflowArgs {
  installationId: number;
  owner: string;
  repo: string;
  workflowId: number;
  /** Sent exactly as it was approved. */
  ref: string;
  inputs?: Record<string, string>;
  /** The commit in the consumed grant. Absent = the approval flow did not run in this turn: no run read, no commit check. */
  approvedCommit?: string;
}

export interface StartedRun {
  runId: number | null;
  status: string;
  url: string | null;
}
/** With an approved commit the result also says which commit GitHub reports for the run. */
export interface ComparedRun extends StartedRun {
  runCommit: string | null;
  note: string;
}

export type TriggerOutcome =
  | { kind: "not_started"; cause: "not_sent" | "refused"; status?: number }
  /** The request left and no usable answer came: the run may exist. */
  | { kind: "unknown" }
  | { kind: "started"; result: StartedRun | ComparedRun };

const NOTE = {
  same: "GitHub reports that this run used the approved commit. Tell the user.",
  different:
    "GitHub reports that this run used a different commit than the approved one. Tell the user now and give them the run link. Do not start another run unless the user asks.",
  unconfirmed:
    "The run was started, but the commit it used could not be confirmed. Give the user the run link if there is one; otherwise point to the workflow's runs on GitHub. They can compare the run's commit with COMMIT on the card.",
} as const;

/** Sends one start request and reports every outcome but a plain success. It does not throw. */
export async function triggerWorkflow(a: TriggerWorkflowArgs): Promise<TriggerOutcome> {
  const path = a.approvedCommit === undefined ? "legacy" : "grant";
  const report = (op: "workflowNotStarted" | "workflowRunUnconfirmed", extra: Record<string, unknown>) =>
    reportApprovalOp(op, null, { toolName: GITHUB_TRIGGER_WORKFLOW_TOOL, extra: { ...extra, path } });

  let answer: StartAnswer | null = null;
  try {
    answer = await githubApiPost<StartAnswer>(
      a.installationId,
      `/repos/${a.owner}/${a.repo}/actions/workflows/${a.workflowId}/dispatches`,
      { ref: a.ref, ...(a.inputs && Object.keys(a.inputs).length > 0 ? { inputs: a.inputs } : {}), return_run_details: true },
      "POST",
      // Once: a second request after a lost answer could start a second run.
      { retry: false, scrub: true, redirect: "manual" },
    );
  } catch (err) {
    const { phase } = (err ?? {}) as { phase?: unknown };
    const status = httpStatus(err);
    if (phase === "not_sent") {
      report("workflowNotStarted", { cause: "not_sent" });
      return { kind: "not_started", cause: "not_sent" };
    }
    if (status !== undefined && status < 500 && status !== 408) {
      report("workflowNotStarted", { cause: "refused", status });
      return { kind: "not_started", cause: "refused", status };
    }
    if (phase !== "accepted") {
      report("workflowRunUnconfirmed", { stage: "start", ...(status === undefined ? { cause: "no_answer" } : { cause: "http", status }) });
      return { kind: "unknown" };
    }
  }

  const runId = isRunId(answer?.workflow_run_id) ? answer.workflow_run_id : null;
  if (runId === null) report("workflowRunUnconfirmed", { cause: "bad_shape", stage: "start" });
  const started: StartedRun = { runId, status: "dispatched", url: runId === null ? null : runUrl(answer?.html_url, a) };
  const logStart = (outcome: string) =>
    // WARN is the level that reaches the log store (infra/vector.toml), not a severity. Ids and closed values only.
    log.warn({ workflowId: a.workflowId, runId, outcome, path }, "Workflow dispatched");

  if (a.approvedCommit === undefined) {
    logStart("not_checked");
    return { kind: "started", result: started };
  }

  const run = runId === null ? null : await readRun(a, runId, (extra) => report("workflowRunUnconfirmed", { ...extra, stage: "read" }));
  const outcome = run === null ? "unconfirmed" : run.commit === a.approvedCommit ? "same" : "different";
  if (outcome === "different") reportApprovalOp("workflowCommitDiffers", null, { toolName: GITHUB_TRIGGER_WORKFLOW_TOOL });
  logStart(outcome);
  return {
    kind: "started",
    result: { ...started, status: run?.status ?? started.status, runCommit: run?.commit ?? null, note: NOTE[outcome] },
  };
}

interface StartAnswer {
  workflow_run_id?: unknown;
  html_url?: unknown;
}
interface RunAnswer {
  id?: unknown;
  workflow_id?: unknown;
  head_sha?: unknown;
  status?: unknown;
}

/** The commit GitHub reports for the run it named, or null (reported). A run can answer 404 for a moment after its start. */
async function readRun(
  a: TriggerWorkflowArgs,
  runId: number,
  unconfirmed: (extra: Record<string, unknown>) => void,
): Promise<{ commit: string; status: string } | null> {
  let tries = 0;
  const read = await underDeadline(async (signal) => {
    for (;;) {
      tries += 1;
      try {
        return await githubApiGet<RunAnswer | null>(a.installationId, `/repos/${a.owner}/${a.repo}/actions/runs/${runId}`, {
          signal,
          redirect: "manual",
        });
      } catch (err) {
        if (httpStatus(err) !== 404 || tries >= RUN_READ_TRIES) throw err;
        await delay(RUN_READ_WAIT_MS);
        // The deadline has already answered; do not send another read after it.
        if (signal.aborted) throw err;
      }
    }
  }, RUN_READ_DEADLINE_MS);

  if (read.kind !== "done") {
    const status = read.kind === "failed" ? httpStatus(read.error) : undefined;
    unconfirmed({ cause: read.kind !== "failed" ? "timeout" : status === undefined ? "transport" : "http", ...(status === undefined ? {} : { status }), tries });
    return null;
  }
  const { id, workflow_id, head_sha, status } = read.value ?? {};
  if (id !== runId || workflow_id !== a.workflowId || typeof head_sha !== "string" || !COMMIT_SHA_RE.test(head_sha) || !RUN_STATUSES.has(status)) {
    unconfirmed({ cause: "bad_shape", tries });
    return null;
  }
  return { commit: head_sha, status: status as string };
}

/** The status of an HTTP answer, by name and number (a module double of the class must not change the outcome). */
function httpStatus(err: unknown): number | undefined {
  const { name, statusCode } = (err ?? {}) as { name?: unknown; statusCode?: unknown };
  return name === "GitHubApiError" && typeof statusCode === "number" ? statusCode : undefined;
}

const isRunId = (v: unknown): v is number => Number.isSafeInteger(v) && (v as number) > 0;

/** GitHub's link to the run, only when it points into the approved repository. */
function runUrl(url: unknown, a: TriggerWorkflowArgs): string | null {
  const prefix = `https://github.com/${a.owner}/${a.repo}/`.toLowerCase();
  return typeof url === "string" && url.toLowerCase().startsWith(prefix) ? url : null;
}
