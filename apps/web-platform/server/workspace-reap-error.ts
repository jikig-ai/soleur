// Dependency-light home of the reap failure shape (#8211), so callers that mock or avoid
// `server/workspace.ts` (account-delete, repo/disconnect) can still `instanceof` it and
// share the Sentry op literal.
import type { ReapRootLabel } from "./workspace-resolver";

/**
 * The `op` tag of the Art. 17 local working-tree erasure failure. Emitted by account-delete
 * (`feature: account-delete`), repo/disconnect (`feature: repo-disconnect`) and, for a leftover copy
 * that a session start could not delete, stale-workspace-copy (`feature: stale-copy-after-disconnect`;
 * there the session can be refused); `sentry_alert.art17_workspace_tree_erasure_incomplete`
 * pages on this op regardless of feature.
 */
export const WORKSPACE_TREE_ERASURE_OP = "workspace-tree-erasure";

/** Which leg of the reap failed. `resolver` = a tenant root could not be resolved.
 *  `transcripts` / `dsar-export` = the session-transcript and export-temp legs of
 *  `reapWorkspaceTenantArtifacts` (#13364), `approved-push` = the private copies of approved pushes (#14597);
 *  `deleteWorkspace` never emits them. */
export type ReapFailureRoot = ReapRootLabel | "resolver" | "transcripts" | "dsar-export" | "approved-push";

/**
 * Why. `moved-aside`: the tree was only RENAMED to `<id>.orphaned-<ts>` (still on
 * disk; nothing sweeps a WORKTREE_ROOT orphan before the next deploy). `survived`: the path is still
 * there after the removal. `recreated`: it was gone, then reappeared (a straggling
 * writer). `timeout`: a removal child process was killed at its time limit. `error`:
 * a removal/stat call threw.
 */
export type ReapFailureKind = "moved-aside" | "survived" | "recreated" | "timeout" | "error";

export interface ReapFailure {
  root: ReapFailureRoot;
  kind: ReapFailureKind;
  code?: string;
  /** For `root: "resolver"`: which tenant root could not be resolved. */
  label?: ReapRootLabel;
}

/**
 * Thrown by `deleteWorkspace` after EVERY target was attempted. Carries path-free,
 * id-free summaries only (root LABEL, kind, errno code): the raw errors from
 * rm/unlink/lstat embed `<root>/<uuid>`, and this object is handed to Sentry by callers.
 */
export class WorkspaceReapError extends AggregateError {
  readonly failures: ReadonlyArray<ReapFailure>;
  constructor(failures: ReapFailure[], errors: Error[], total: number) {
    super(
      errors,
      `deleteWorkspace: ${failures.length} of ${total} reap targets could not be reaped`,
    );
    this.name = "WorkspaceReapError";
    this.failures = failures;
  }
}

/**
 * Thrown by a path that would CREATE `<root>/<id>` (provision, clone, ensure) while
 * `deleteWorkspace` is still reaping that id: the reap's `rm -rf` can run up to a minute with
 * the event loop free, and would delete the new tree. Retryable; carries no id.
 */
export class WorkspaceReapInProgressError extends Error {
  readonly code = "WORKSPACE_REAP_IN_PROGRESS";
  constructor() {
    super("Workspace is being deleted; retry shortly");
    this.name = "WorkspaceReapInProgressError";
  }
}
