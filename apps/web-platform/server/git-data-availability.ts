// The git-data availability classifier and paging functions (#13891). The card variant and the agent directive live in
// workspace-storage-notice.ts, their only consumer.
//
//  - `classifyGitDataUnavailable(err, via)` (CTO V6) names WHY the store could not be reached, for the Sentry `reason`
//    tag only. It never decides whether to page: every marker write pages (V4), so the card's "We've been alerted" is
//    true by construction. It reads stderr only, line-anchored on the wrapper / provision `reject()` prefix or on ssh's
//    own connect line for the configured git-data host, so text git echoes from the tenant's repo cannot forge it.
//  - The phrase tables below are the ONLY matcher inputs; `test/git-data-availability.test.ts` (Guard 1) iterates them
//    against the REAL `infra/git-data-transport-wrapper.sh` and `infra/git-data-provision.sh`, so a new or reworded
//    refusal turns CI red instead of going untagged. The refusals deliberately left unclassified are listed there.
//  - `reportGitDataUnavailable` / `reportGitDataStoreTipRescued` (V4, U6) emit on the MESSAGE path inside a forked
//    isolation scope with breadcrumbs cleared, mirroring `reportGitDataPinFault` (#8629): tags `{reason, phase,
//    user_id_hash}`, never a raw id, stderr or `err.message`. `sentry_alert.git_data_unavailable` matches the two ops.
//  - `reportCopyNotCurrent` (#15006) is the same alert for a copy that could not be brought up to the saved work although the
//    store answered. `reportCopyForwarded` is the info event for one that was; no alert rule matches it.

import * as Sentry from "@sentry/nextjs";
import logger from "@/server/logger";
import { hashUserIdForSentryTag, infoSilentFallback, reportSilentFallback } from "@/server/observability";
import { classifyGitDataPinFault } from "@/server/git-data-pin-fault";
import { isFirstSessionStoreMiss } from "@/server/git-data-rescue";
import { resolveHostId } from "@/server/host-identity";
import type { CopyBehindCause } from "@/server/store-catch-up-state";

export const GIT_DATA_UNAVAILABLE_FEATURE = "git-data-availability";
/** The rule's `op in` list, in this order (`sentry-git-data-unavailable-alert-op-contract.test.ts`). */
export const GIT_DATA_PAGING_OPS = ["git-data-unavailable", "git-data-store-tip-rescued"] as const;

export type GitDataUnavailableReason = "store_offline" | "store_frozen" | "host_unreachable";
/** The paging `reason` tag: a classified reason, or `other` when the classifier returned null. */
type GitDataUnavailableTagReason = GitDataUnavailableReason | "other";
type GitDataAvailabilityPhase = "session_start" | "session_end";

/**
 * A `reject "…"` message template: `*` stands for an interpolated shell value (`$MOUNT_ROOT`, `'$path'`, …). The
 * census normalizes every `$VAR` / `${…}` in the script to `*` and compares templates; at runtime `*` matches the
 * concrete value and the whole remainder of the line must match.
 */
interface RejectMapping {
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
  fingerprint?: string[],
): void {
  let reported = false;
  let extra: Record<string, string | number> = { ...fields, ...extraOnly };
  try {
    const tags = { ...fields, user_id_hash: hashUserIdForSentryTag(userId) };
    extra = { ...tags, ...extraOnly };
    Sentry.withIsolationScope((scope) => {
      scope.clearBreadcrumbs();
      reported = true;
      reportSilentFallback(null, { feature: GIT_DATA_UNAVAILABLE_FEATURE, op, message, tags, extra, ...(fingerprint ? { fingerprint } : {}) });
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

/**
 * Page: the store answered, but this copy does not hold the user's saved work, and the marker was written (#15006). Grouped by
 * reason and cause, so that a copy with a local change does not hide a store outage in the same Sentry issue. Never throws.
 */
export function reportCopyNotCurrent(
  args: { userId: string } & (
    | { reason: "copy_behind"; cause: CopyBehindCause }
    | { reason: "copy_diverged" | "copy_update_failed"; cause?: never }
  ),
): void {
  const { reason, cause } = args;
  emitOnMessagePath(
    "git-data-unavailable",
    "a working copy was not brought up to the user's saved work",
    args.userId,
    { reason, phase: "session_start", ...(cause === undefined ? {} : { cause }) },
    {},
    ["git-data-unavailable", reason, ...(cause === undefined ? [] : [cause])],
  );
}

/**
 * A copy was brought up to the saved work (#15006, Q7): the proof, per host, that the step works, and how long a session waited.
 * Names no user, workspace, branch or commit, so the scope is emptied too. An info event, because the log shipper drops info
 * lines. Never throws.
 */
export function reportCopyForwarded(durationMs: number): void {
  try {
    let host = "unresolved";
    try {
      host = resolveHostId();
    } catch {
      // review: swallowed: the tag says so.
    }
    Sentry.withIsolationScope((isolation) => {
      isolation.clear();
      Sentry.getCurrentScope().clear();
      infoSilentFallback(null, {
        feature: "store-catch-up",
        op: "forwarded",
        message: "a working copy was brought up to the user's saved work",
        tags: { host },
        extra: { duration_ms: Math.round(durationMs) },
      });
    });
  } catch {
    // review: swallowed: a lost count must not change what the session start reports.
  }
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
