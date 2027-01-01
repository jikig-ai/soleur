/**
 * The closed words of a merge approval (#14893 Phase 3), for the server that binds them and the card that shows them. A pure leaf.
 * They are stored with the approval and are part of its hash: renaming one makes saved requests unreadable, so add, never rename.
 */

/** The version of the card's fixed texts that the approval covers. Raise it when a text changes what the Owner agrees to. */
export const MERGE_CARD_TEXT_VERSION = 1;

/** What a pull request touches, guessed from file names and folders. */
export const MERGE_AREAS = ["sign_in", "payments", "data", "dependencies", "deployment"] as const;
export type MergeArea = (typeof MERGE_AREAS)[number];

/** The notices a card can carry (CLO K2), in the order the card shows them. */
export const MERGE_NOTICES = [
  "workflow_files_changed",
  "workflow_files_unknown",
  "no_tests",
  "no_check_passed",
  "workflows_none_ran",
  "skip_marker",
  "other_author",
  "commits_cut_short",
  "files_cut_short",
] as const;
export type MergeNotice = (typeof MERGE_NOTICES)[number];

/** What GitHub said about the checks. `unnamed`: GitHub says that all passed, but shows Soleur no single one (a repository with commit statuses only). */
export const MERGE_CHECK_STATES = ["passed", "unnamed", "none"] as const;
export type MergeCheckState = (typeof MERGE_CHECK_STATES)[number];

export const MERGE_METHODS = ["squash", "merge"] as const;
export type MergeMethod = (typeof MERGE_METHODS)[number];

/**
 * How a released merge ended, for the card of an open conversation. `already_merged`: somebody else merged it first. `stopped`: the
 * session or the server ended before the merge started.
 */
export const MERGE_RESULTS = ["merged", "not_merged_github", "not_merged_soleur", "already_merged", "stopped", "unknown"] as const;
export type MergeResult = (typeof MERGE_RESULTS)[number];

/** The longest a released merge can take to get a result: the second look, the call, and the one re-read. After it an open card stops saying that it waits. */
export const MERGE_RESULT_WAIT_MS = 4 * 60_000;
