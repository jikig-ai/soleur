/**
 * Workflow requests saved before the approval covered a commit (#14595). No gate can use one: the hash of a new request
 * always contains the commit. A leaf, so `reattach.ts` can ask without importing the view model.
 *
 * SOLEUR-DEBT: requests saved without a commit are still read; delete this file and its callers' arms in view-model.ts, reattach.ts, render.ts and approvals/[id]/page.tsx once no unscrubbed workflow row without headSha is left (a pending or approved one lives at most 24 h after the release of #14595)
 */
import { COMMIT_SHA_RE, type CanonicalAction, type VendCanonicalAction } from "./canonical";
import { GITHUB_TRIGGER_WORKFLOW_TOOL } from "./tools";

export function isSupersededWorkflowAction(action: CanonicalAction | VendCanonicalAction): boolean {
  const { headSha } = action.fields as { headSha?: unknown };
  return action.tool === GITHUB_TRIGGER_WORKFLOW_TOOL && !(typeof headSha === "string" && COMMIT_SHA_RE.test(headSha));
}
