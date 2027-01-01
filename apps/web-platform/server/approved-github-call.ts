/**
 * What an approved push (`push-branch.ts`, #14597) and an approved pull request (`web-pull-request-tool.ts`, #14893) share: the
 * repository check just before GitHub is asked, and the texts for a refusal that is not about the call itself.
 */
import { REPO_CHANGED_NEXT_STEP } from "./approval/grants";
import { ApprovedPushRefusal, type ApprovedPushEndedBy, type ApprovedPushRun } from "./approved-push-runs";
import type { ConnectedRepoCheck } from "./connected-repo-revalidate";
import { errorClass } from "./errno-code";

/**
 * GitHub answers so for an installation that was removed or suspended, and a 403 also when it throttles: the status does not tell them
 * apart. An app that was connected again has a new installation, and this conversation stays with the former one.
 */
export const NO_ACCESS_TEXT =
  "GitHub refused the server access to this repository. Tell the user that the workspace Owner can check the repository's name, and the Soleur app's access to it, on GitHub. If something had to be changed there, they should start a new conversation. If everything looks right there, they can try again in a few minutes.";
/** GitHub's answer when a token for this one repository was asked for and the app does not cover it, or lacks a permission. */
export const NOT_COVERED_TEXT =
  "GitHub would not give the server access to this repository alone. Tell the user that the workspace Owner can check on GitHub that the repository still has the same name, that the Soleur app covers it and that the app's permissions are accepted. If something had to be changed there, they should start a new conversation.";
export const REPO_CHANGED_TEXT = `The repository connected to this workspace changed after this conversation started or after the approval. ${REPO_CHANGED_NEXT_STEP}`;
export const REPO_UNVERIFIED_TEXT = "The repository connection of this workspace could not be confirmed. The user can try again in a few minutes.";

/** What the user can recognise as the reason. The empty ones say nothing: the user would not see the text, or cannot act on it. */
export const ENDED_BECAUSE: Readonly<Record<ApprovedPushEndedBy, string>> = {
  stop: ", because the user pressed Stop",
  repo_disconnected: ", because the repository was disconnected from this workspace",
  member_change: ", because the user's access to this workspace changed",
  lease_lost: ", because this session lost its hold on the workspace",
  session_end: "",
  account_erased: "",
  workspace_erased: "",
  shutdown: "",
};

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

/** The repository the Owner approved the call for must still be the connected one. A read that does not answer is tried once more. */
export async function assertRepoStillConnected(run: ApprovedPushRun, checkRepo: () => Promise<ConnectedRepoCheck>): Promise<void> {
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

