// The git-data availability classifier, paging function, card variant and agent directive (#13891).
//
//  - `classifyGitDataUnavailable(err, via)` (CTO V6) names WHY the store could not be reached, for the Sentry `reason`
//    tag only. It never decides whether to page: every marker write pages (V4), so the card's "We've been alerted" is
//    true by construction. It reads stderr only, line-anchored on the wrapper / provision `reject()` prefix or on ssh's
//    own connect line for the configured git-data host, so text git echoes from the tenant's repo cannot forge it.
//  - The phrase tables below are the ONLY matcher inputs; `test/git-data-availability.test.ts` (Guard 1) iterates them
//    against the REAL `infra/git-data-transport-wrapper.sh` and `infra/git-data-provision.sh`, so a new or reworded
//    refusal turns CI red instead of going untagged.
//  - `reportGitDataUnavailable` / `reportGitDataStoreTipRescued` (V4, U6) emit on the MESSAGE path inside a forked
//    isolation scope with breadcrumbs cleared, mirroring `reportGitDataPinFault` (#8629): tags `{reason, phase,
//    user_id_hash}`, never a raw id, stderr or `err.message`. `sentry_alert.git_data_unavailable` matches the two ops.

import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { hashUserIdForSentryTag, reportSilentFallback } from "@/server/observability";
import { classifyGitDataPinFault } from "@/server/git-data-pin-fault";
import { isFirstSessionStoreMiss } from "@/server/git-data-rescue";
import { hasGitDataMarker } from "@/server/git-data-markers";
import type { WorkspaceStorageNoticeVariant } from "@/lib/types";

export const GIT_DATA_UNAVAILABLE_FEATURE = "git-data-availability";
/** The rule's `op in` list, in this order (`sentry-git-data-unavailable-alert-op-contract.test.ts`). */
export const GIT_DATA_PAGING_OPS = ["git-data-unavailable", "git-data-store-tip-rescued"] as const;

export const GIT_DATA_UNAVAILABLE_REASONS = ["store_offline", "store_frozen", "host_unreachable"] as const;
export type GitDataUnavailableReason = (typeof GIT_DATA_UNAVAILABLE_REASONS)[number];
/** The paging `reason` tag: a classified reason, or `other` when the classifier returned null. */
export type GitDataUnavailableTagReason = GitDataUnavailableReason | "other";
export type GitDataAvailabilityPhase = "session_start" | "session_end";

/**
 * A `reject "…"` message template: `*` stands for an interpolated shell value (`$MOUNT_ROOT`, `'$path'`, …). The
 * census normalizes every `$VAR` / `${…}` in the script to `*` and compares templates; at runtime `*` matches the
 * concrete value and the whole remainder of the line must match.
 */
export interface RejectMapping {
  readonly template: string;
  readonly reason: Exclude<GitDataUnavailableReason, "host_unreachable">;
}

const STORE_FAULT_TEMPLATES: readonly RejectMapping[] = [
  { template: "store at * is not served by * (fail-closed)", reason: "store_offline" },
  { template: "store not verified: * absent or not bound to this volume (fail-closed)", reason: "store_offline" },
  { template: "cannot verify the store is mounted: mountpoint(1) not on PATH (fail-closed)", reason: "store_offline" },
  { template: "cannot verify the store device: findmnt unavailable (fail-closed)", reason: "store_offline" },
  { template: "store is frozen for cutover (* present) — retry after the cutover (fail-closed)", reason: "store_frozen" },
];

/** `infra/git-data-transport-wrapper.sh` refusals, read from a `git` fetch / push / ls-remote (exit 128). */
export const GIT_DATA_TRANSPORT_REJECT_REASONS: readonly RejectMapping[] = [
  {
    template: "git-data store is not mounted at * — refusing transport on an unmounted store (fail-closed)",
    reason: "store_offline",
  },
  ...STORE_FAULT_TEMPLATES,
];

/** `infra/git-data-provision.sh` refusals, read from the provision `ssh` dial (exit 1). */
export const GIT_DATA_PROVISION_REJECT_REASONS: readonly RejectMapping[] = [
  {
    template: "git-data store is not mounted at * — refusing to act on an unmounted store (fail-closed)",
    reason: "store_offline",
  },
  ...STORE_FAULT_TEMPLATES,
];

/**
 * Refusals deliberately left unclassified (`reason=other` when they reach a marker write): input validation and
 * path-safety refusals (a bug or an attack, not an outage), the first-session miss (an excluded class, not a fault),
 * and the repo-root checks (a host misconfiguration the provisioning alerts own).
 */
export const GIT_DATA_UNCLASSIFIED_REJECTS: readonly string[] = [
  // transport wrapper
  "interactive shell / empty command denied (transport is git-upload-pack/git-receive-pack only)",
  "command not allowed: only git-upload-pack / git-receive-pack permitted, got '*'",
  "empty repo path",
  "repo path contains dot-dot traversal: '*'",
  "repo path contains a stray quote (multi-arg / injection): '*'",
  "repo path contains shell metacharacters: '*'",
  "repo path does not resolve: '*'",
  "repo does not exist (provision it first): '*'",
  "resolved path escapes the bare-repo root or is not a <id>.git repo: '*'",
  "repo path is not a direct child of the root (nested): '*'",
  // provision
  "missing workspace_id (fail-closed)",
  "workspace_id is a dot path: '*'",
  "workspace_id contains a slash: '*'",
  "workspace_id has unsafe characters: '*'",
  "resolved path escapes the repo root",
  "lock path is a symlink: '*' (fail-closed)",
  "could not acquire init lock for '*'",
  "git init --bare failed for '*'",
  // both
  "repo root * is not present",
  "repo root * is not on the store mounted at * (fail-closed)",
];

function templateRegExp(template: string): RegExp {
  const body = template
    .split("*")
    .map((part) => part.replace(/[.*+?^${}()|[\]\\]/g, "\\$&"))
    .join(".*");
  return new RegExp(`^${body}$`);
}

/**
 * True when `message` is an instance of `template`. A census message (already normalized to `*`) and a concrete
 * stderr remainder both match, since `*` in the template matches any run of characters, `*` included.
 */
export function rejectTemplateMatches(template: string, message: string): boolean {
  return templateRegExp(template).test(message);
}

const TRANSPORT_PREFIX = "remote: git-data transport: ";
const PROVISION_PREFIX = "remote: git-data provision: ";
const CONNECT_TAILS = ["Connection timed out", "Connection refused", "No route to host"] as const;
/** Excluded classes, matched by name as well (a module loaded twice defeats `instanceof`). */
const EXCLUDED_ERROR_NAMES = new Set(["GitDataAuthorizationError", "GitDataUrlRewriteError", "HostGitRefusedError"]);

function stderrLines(stderr: unknown): string[] | null {
  let text: string;
  if (typeof stderr === "string") text = stderr;
  else if (Buffer.isBuffer(stderr)) text = stderr.toString("utf8");
  else return null;
  return text.split("\n").map((l) => l.replace(/\s+$/, ""));
}

function matchRejectLines(lines: string[], prefix: string, table: readonly RejectMapping[]): GitDataUnavailableReason | null {
  for (const line of lines) {
    if (!line.startsWith(prefix)) continue;
    const rest = line.slice(prefix.length);
    const hit = table.find((m) => rejectTemplateMatches(m.template, rest));
    if (hit) return hit.reason;
  }
  return null;
}

function isHostUnreachableLine(line: string, host: string): boolean {
  const head = `ssh: connect to host ${host} port `;
  if (!line.startsWith(head)) return false;
  const rest = line.slice(head.length);
  const m = /^\d+: (.*)$/.exec(rest);
  return m !== null && (CONNECT_TAILS as readonly string[]).includes(m[1]);
}

/**
 * Why the git-data store could not be reached, or `null` (an excluded class, or not recognisably an outage). Reads
 * stderr ONLY: a string or a Buffer decoded as utf8; never `message`.
 *
 * | via | exit | line starts with | reasons |
 * |---|---|---|---|
 * | git | 128 | `remote: git-data transport: ` | store_offline, store_frozen |
 * | ssh | 1 | `remote: git-data provision: ` | store_offline, store_frozen |
 * | git / ssh | 128 / 255 | `ssh: connect to host <GIT_DATA_SSH_HOST> port N: ` + a connect failure | host_unreachable |
 */
export function classifyGitDataUnavailable(err: unknown, via: "git" | "ssh"): GitDataUnavailableReason | null {
  try {
    if (err === null || typeof err !== "object") return null;
    const e = err as { name?: unknown; code?: unknown; stderr?: unknown };
    // Excluded classes first: none of these is a store outage.
    if (typeof e.name === "string" && EXCLUDED_ERROR_NAMES.has(e.name)) return null;
    if (classifyGitDataPinFault(err, via) !== null) return null;
    if (isFirstSessionStoreMiss(err)) return null;

    const lines = stderrLines(e.stderr);
    if (lines === null) return null;

    if (via === "git" && e.code === 128) {
      const r = matchRejectLines(lines, TRANSPORT_PREFIX, GIT_DATA_TRANSPORT_REJECT_REASONS);
      if (r) return r;
    }
    if (via === "ssh" && e.code === 1) {
      const r = matchRejectLines(lines, PROVISION_PREFIX, GIT_DATA_PROVISION_REJECT_REASONS);
      if (r) return r;
    }
    const host = process.env.GIT_DATA_SSH_HOST?.trim();
    if (host && ((via === "git" && e.code === 128) || (via === "ssh" && e.code === 255))) {
      if (lines.some((l) => isHostUnreachableLine(l, host))) return "host_unreachable";
    }
    return null;
  } catch {
    // review: swallowed — null only loses the reason tag (`other`); the page itself is sent by the caller.
    return null;
  }
}

/**
 * One paging event on the MESSAGE path. The message is static per op, so one outage is one Sentry issue per op (the
 * runbook's `--tag-values` and all-clear reads see every user on it); `reason` and `phase` travel as tags. The tags are
 * mirrored into `extra` because `reportSilentFallback`'s pino line carries `extra`, never `tags` (the pin-fault
 * precedent), so Better Stack sees them too. Never throws.
 */
function emitOnMessagePath(
  op: (typeof GIT_DATA_PAGING_OPS)[number],
  message: string,
  userId: string,
  fields: Record<string, string>,
  extraOnly: Record<string, number> = {},
): void {
  let reported = false;
  let extra: Record<string, string | number> = { ...fields, ...extraOnly };
  try {
    const tags = { ...fields, user_id_hash: hashUserIdForSentryTag(userId) };
    extra = { ...tags, ...extraOnly };
    Sentry.withIsolationScope((scope) => {
      scope.clearBreadcrumbs();
      reported = true;
      reportSilentFallback(null, { feature: GIT_DATA_UNAVAILABLE_FEATURE, op, message, tags, extra });
    });
  } catch {
    // review: swallowed — no scope (an uninitialized Sentry namespace): the line still reaches pino / Better Stack.
    // Never captured in the ambient scope, whose breadcrumbs belong to other sessions.
    if (reported) return;
    try {
      logger.error({ feature: GIT_DATA_UNAVAILABLE_FEATURE, op, ...extra }, message);
    } catch {
      // review: swallowed — nothing left to report through.
    }
  }
}

/**
 * Page: the git-data store was unavailable and a marker was written (V4). Called on EVERY marker write except a pin
 * fault (`git_data_host_key_pin_fault` already pages). Never throws.
 */
export function reportGitDataUnavailable(args: {
  reason: GitDataUnavailableTagReason;
  phase: GitDataAvailabilityPhase;
  userId: string;
}): void {
  emitOnMessagePath(
    "git-data-unavailable",
    "git-data store unavailable: the user's project history is not current",
    args.userId,
    { reason: args.reason, phase: args.phase },
  );
}

/** Page: the pre-push check kept `count` store tips on rescue branches (U6). The count only, never a sha. */
export function reportGitDataStoreTipRescued(args: { phase: GitDataAvailabilityPhase; userId: string; count: number }): void {
  emitOnMessagePath(
    "git-data-store-tip-rescued",
    "git-data pre-push check kept newer store history on rescue branches",
    args.userId,
    { phase: args.phase },
    { count: args.count },
  );
}

/** The card for this user's worktree: the strongest marker present (V7), else null. Never throws. */
export function resolveWorkspaceStorageNoticeVariant(
  workspaceId: string,
  worktreeId: string,
): WorkspaceStorageNoticeVariant | null {
  try {
    if (hasGitDataMarker("overlay-pending", workspaceId, worktreeId)) return "stale_workspace";
    if (hasGitDataMarker("backup-pending", workspaceId, worktreeId)) return "backup_failed";
    return null;
  } catch {
    // review: swallowed — an unreadable marker root shows no card; data safety rests on the pre-push check (V2).
    return null;
  }
}

const DIRECTIVE_HEADING = "## Project history notice\n";
const DIRECTIVE_COMMON =
  "Do not tell the user that their work is saved or backed up. If you mention the cause, describe it only as " +
  "project history storage being temporarily unavailable on our side; do not speculate about it or suggest fixes.";

/**
 * Appended to the system prompt on every prompt built while the variant's marker holds, in both runners (U4, V5, V8).
 * Fixed text: no reason code, id or dynamic value.
 */
export const WORKSPACE_STORAGE_PROMPT_DIRECTIVES: Readonly<Record<WorkspaceStorageNoticeVariant, string>> = {
  stale_workspace:
    DIRECTIVE_HEADING +
    "This session started without the user's latest saved project history. Files the user saved recently may be " +
    "missing from the workspace; do not recreate or restore them without asking the user first. Branches named " +
    "`soleur-store-tip-*` hold work saved earlier: if the user asks about missing work, show the difference between " +
    "that branch and the current one, and merge only after the user agrees. " +
    DIRECTIVE_COMMON,
  backup_failed:
    DIRECTIVE_HEADING +
    "The last save of this workspace to the user's project history did not complete; the files on disk are intact " +
    "and the save is retried when the session ends. " +
    DIRECTIVE_COMMON,
};
