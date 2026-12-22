// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// fail-closed quiet-window control and counts-only live-session reporter.
//
// Two halves, one module:
//
//  1. A fail-closed kill-switch that refuses NEW agent sessions and workspace-mutating
//     repo requests with a maintenance message (`newAgentSessionsRefused`, backed by
//     `readNewAgentSessionsPausedDetailed` for runtime flag `new-sessions-paused`).
//     Consulted ONLY where NEW work starts on a host: cc-dispatcher `dispatchSoleurGo`
//     on a conversation with no live Query, agent-runner `startAgentSession` /
//     `sendUserMessage`, `POST /api/repo/setup` (including its background clone),
//     `POST /api/repo/create`, `triggerHeadlessSync`, and `ws-handler` first-message /
//     supersede-abort checks. It never drops a live session.
//     Only an authoritative Flagsmith `paused: false` allows new work; `unknown`
//     (`no-client` | `fallback` | `stale` | `error`) or a thrown read fails CLOSED.
//     Synthetic account exemptions (`QUIET_WINDOW_EXEMPT_USER_ID`) are disabled
//     completely (CTO conflict ruling item 2 & Fork T1): `exemptConfigured` is always
//     `false` and nobody bypasses the freeze.
//
//  2. A counts-only read of live agent sessions per web host (`startQuietWindowReporter`):
//     one fixed-grammar pino `warn` (`level >= 40`) line shipped to Better Stack by
//     Vector (`app_container_warn_filter`), keyed on `host_name`. Invalid/NaN/negative/
//     non-finite/non-integer counts, thrown `readCounts()`, and `status: "unknown"` flag
//     reads emit literal `unknown` tokens (never coerced to 0 and never skipped) so
//     downstream readers classify the host as `READ_UNCLEAN` (CTO Fork T2).

import {
  readNewAgentSessionsPausedDetailed,
  type NewAgentSessionsPausedRead,
} from "@/lib/feature-flags/server";
import { warnSilentFallback } from "@/server/observability";
import { createChildLogger } from "@/server/logger";
import {
  formatWorktreeLeaseCensusLine,
  type WorktreeLeaseCensusResult,
} from "@/server/worktree-write-lease";
import type { HostIdentityBootReport } from "@/server/host-identity";

const FEATURE = "quiet-window";

/** Shown to the user whose NEW session was refused. No ids, no internals. */
export const QUIET_WINDOW_MESSAGE =
  "Soleur is in a short maintenance window and is not starting new sessions right now. Your existing work is safe, but this message was not sent. Please try again in a few minutes.";

// Synthetic exemption is disabled (Vehicle #3, CTO conflict ruling item 2).
// If QUIET_WINDOW_EXEMPT_USER_ID is still set in the environment, warn once per
// process with its length only (never log the value).
const EXEMPT_USER_ENV = "QUIET_WINDOW_EXEMPT_USER_ID";
let warnedDisabledExemptConfig = false;

/**
 * Always `false` — synthetic quiet-window exemptions are disabled so no account
 * can bypass the freeze. If `QUIET_WINDOW_EXEMPT_USER_ID` is non-empty, warns
 * once per process (length only, never the value) via pino WARN and Sentry.
 */
export function exemptionConfigured(): boolean {
  const raw = process.env[EXEMPT_USER_ENV];
  if (typeof raw === "string" && raw !== "" && !warnedDisabledExemptConfig) {
    warnedDisabledExemptConfig = true;
    createChildLogger("quiet-window").warn(
      {
        feature: FEATURE,
        op: "exempt-config-disabled",
        length: raw.length,
      },
      "quiet-window: QUIET_WINDOW_EXEMPT_USER_ID is set but synthetic exemption is disabled; nobody is exempt",
    );
    warnSilentFallback(null, {
      feature: FEATURE,
      op: "exempt-config-disabled",
      message:
        "QUIET_WINDOW_EXEMPT_USER_ID is set but synthetic exemption is disabled; nobody is exempt",
      extra: { length: raw.length },
    });
  }
  return false;
}

/**
 * True when a NEW agent session (or workspace-mutating repo request) must be refused.
 *
 * Fail-closed: ONLY `{ status: "authoritative", paused: false }` allows the start.
 * Any `paused: true`, `{ status: "unknown", reason }`, or thrown read refuses (`true`),
 * mirrors to Sentry via `warnSilentFallback`, and logs at pino `warn` (`level >= 40`).
 * `opts.userId` is accepted for call-site parity and is never exempted or logged raw.
 * When `opts.observe !== true`, real refusals increment `refused_since_last`.
 */
export async function newAgentSessionsRefused(
  opts: { observe?: boolean; userId?: string } = {},
): Promise<boolean> {
  // Emit the one-time disabled warning if the legacy exemption env var is still set.
  exemptionConfigured();
  let refused: boolean;
  try {
    const read = await readNewAgentSessionsPausedDetailed();
    switch (read.status) {
      case "authoritative":
        refused = read.paused === true;
        break;
      case "unknown":
        refused = true;
        createChildLogger("quiet-window").warn(
          {
            feature: FEATURE,
            op: "flag-read-unknown",
            flagStatus: "unknown",
            flagReason: read.reason,
          },
          "quiet-window: flag state unknown; refusing new session (fail-closed)",
        );
        warnSilentFallback(null, {
          feature: FEATURE,
          op: "flag-read-unknown",
          message: "new-sessions-paused flag is unknown; refusing new session (fail-closed)",
          extra: { reason: read.reason },
        });
        break;
      default: {
        const _exhaustive: never = read;
        return _exhaustive;
      }
    }
  } catch (err) {
    refused = true;
    createChildLogger("quiet-window").warn(
      {
        feature: FEATURE,
        op: "flag-read",
        flagStatus: "unknown",
        flagReason: "error",
      },
      "quiet-window: flag read threw; refusing new session (fail-closed)",
    );
    warnSilentFallback(err, {
      feature: FEATURE,
      op: "flag-read",
      message: "new-sessions-paused read threw; refusing new session (fail-closed)",
    });
  }
  if (refused && opts.observe !== true) refusedSinceLastEmit += 1;
  return refused;
}

let refusedSinceLastEmit = 0;
let inFlightStarts = 0;

/**
 * Mark a session-start or workspace-mutating repo entry call as in flight until
 * the returned release function runs. Held from strictly BEFORE the quiet-window
 * gate through completion (including background clone + sync handoff on
 * `POST /api/repo/setup`), so `agent_sessions_live` is an upper bound on live
 * work and never under-counts a start that raced a freeze flip. Idempotent release.
 */
export function trackSessionStart(): () => void {
  inFlightStarts += 1;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    inFlightStarts = Math.max(0, inFlightStarts - 1);
  };
}

/** Current count of in-flight tracked starts (entry routes before completion). */
export function inFlightStartCount(): number {
  return inFlightStarts;
}

/** Test seam: module-level counters would otherwise leak between cases. */
export function __resetQuietWindowCountersForTests(): void {
  inFlightStarts = 0;
  refusedSinceLastEmit = 0;
  warnedDisabledExemptConfig = false;
}

export interface LiveAgentSessionCounts {
  /** Live cc-soleur-go Queries (the Concierge / Command Center path). */
  ccQueries: number | null;
  /** In-flight legacy-leader sessions (agent-session-registry). */
  legacySessions: number | null;
  /** Entry calls in flight (passed or about to pass the gate, not yet finished). Optional: 0 if absent. */
  startingSessions?: number | null;
  /** Real refusals since the previous emit. Optional: 0 if absent. */
  refusedSinceLast?: number | null;
}

// Capped so no reading can ever render in exponent form ("1e+21"), which would break the closed grammar.
const MAX_REPORTED_COUNT = 1_000_000_000;

function validCount(n: unknown): number | null {
  if (typeof n !== "number" || !Number.isInteger(n) || n < 0) return null;
  return n === 0 ? 0 : Math.min(n, MAX_REPORTED_COUNT);
}

function formatCountToken(n: number | null): string {
  return n === null ? "unknown" : String(n);
}

function normalizeFlagRead(
  flagRead: NewAgentSessionsPausedRead | boolean,
): NewAgentSessionsPausedRead {
  if (typeof flagRead === "boolean") {
    return { status: "authoritative", paused: flagRead };
  }
  return flagRead;
}

function resolveCounts(counts: LiveAgentSessionCounts | null): {
  live: number | null;
  cc: number | null;
  legacy: number | null;
  starting: number | null;
  refused: number | null;
} {
  if (counts === null) {
    return { live: null, cc: null, legacy: null, starting: null, refused: null };
  }
  const cc = validCount(counts.ccQueries);
  const legacy = validCount(counts.legacySessions);
  const starting =
    counts.startingSessions === undefined ? 0 : validCount(counts.startingSessions);
  const refused =
    counts.refusedSinceLast === undefined ? 0 : validCount(counts.refusedSinceLast);
  const live =
    cc !== null && legacy !== null && starting !== null
      ? Math.min(cc + legacy + starting, MAX_REPORTED_COUNT * 3)
      : null;
  return { live, cc, legacy, starting, refused };
}

/**
 * The closed-grammar line the owner (and the evidence collector) reads:
 * `agent_sessions_live=<n|unknown> cc_queries=<n|unknown> legacy_sessions=<n|unknown>
 * starting=<n|unknown> new_sessions_paused=<0|1|unknown> refused_since_last=<n|unknown>`.
 *
 * Valid non-negative integers + authoritative flag match `REPORTER_RE` in
 * `scripts/followthroughs/git-data-replication-signal.sh`. Any invalid/thrown count
 * or `status: "unknown"` flag emits literal `unknown` tokens, which intentionally fail
 * `REPORTER_RE` so downstream readers classify the host as `READ_UNCLEAN` (CTO Fork T2).
 */
export function formatLiveSessionsLine(
  counts: LiveAgentSessionCounts | null,
  flagRead: NewAgentSessionsPausedRead | boolean,
): string {
  const { live, cc, legacy, starting, refused } = resolveCounts(counts);
  const resolvedFlag = normalizeFlagRead(flagRead);
  let pausedToken: string;
  switch (resolvedFlag.status) {
    case "authoritative":
      pausedToken = resolvedFlag.paused ? "1" : "0";
      break;
    case "unknown":
      pausedToken = "unknown";
      break;
    default: {
      const _exhaustive: never = resolvedFlag;
      return _exhaustive;
    }
  }
  return (
    `agent_sessions_live=${formatCountToken(live)} ` +
    `cc_queries=${formatCountToken(cc)} ` +
    `legacy_sessions=${formatCountToken(legacy)} ` +
    `starting=${formatCountToken(starting)} ` +
    `new_sessions_paused=${pausedToken} ` +
    `refused_since_last=${formatCountToken(refused)}`
  );
}

export const DEFAULT_REPORT_INTERVAL_MS = 60_000;

export interface QuietWindowReporterDeps {
  readCounts: () => LiveAgentSessionCounts;
  readLeaseCensus?: () => Promise<WorktreeLeaseCensusResult>;
  hostBootReport?: HostIdentityBootReport;
  intervalMs?: number;
}

async function emitOnce(deps: QuietWindowReporterDeps): Promise<void> {
  const { readCounts } = deps;
  let rawCounts: LiveAgentSessionCounts | null = null;
  let countsStatus: "ok" | "invalid" | "error" = "ok";
  try {
    rawCounts = readCounts();
  } catch (err) {
    countsStatus = "error";
    warnSilentFallback(err, {
      feature: FEATURE,
      op: "read-counts",
      message: "live agent-session count read failed; emitting unknown line",
    });
  }

  let flagRead: NewAgentSessionsPausedRead;
  try {
    flagRead = await readNewAgentSessionsPausedDetailed();
  } catch (err) {
    warnSilentFallback(err, {
      feature: FEATURE,
      op: "reporter-flag-read",
      message: "reporter flag read threw; emitting new_sessions_paused=unknown",
    });
    flagRead = { status: "unknown", reason: "error" };
  }

  const refused = refusedSinceLastEmit;
  refusedSinceLastEmit = 0;

  const withTotals: LiveAgentSessionCounts =
    rawCounts === null
      ? {
          ccQueries: null,
          legacySessions: null,
          startingSessions: inFlightStarts,
          refusedSinceLast: refused,
        }
      : {
          ...rawCounts,
          startingSessions: inFlightStarts,
          refusedSinceLast: refused,
        };

  const resolved = resolveCounts(withTotals);
  if (
    countsStatus === "ok" &&
    (resolved.live === null ||
      resolved.cc === null ||
      resolved.legacy === null ||
      resolved.starting === null ||
      resolved.refused === null)
  ) {
    countsStatus = "invalid";
  }

  const pausedVal: boolean | null =
    flagRead.status === "authoritative" ? flagRead.paused : null;

  // warn level (`level >= 40`) on purpose: clears Vector's app_container_warn_filter
  // and Vector's host_name field keys the per-host read. Child logger is created
  // lazily so importing this module for the gate alone stays light.
  const log = createChildLogger("quiet-window");
  log.warn(
    {
      agentSessionsLive: resolved.live,
      ccQueries: resolved.cc,
      legacySessions: resolved.legacy,
      startingSessions: resolved.starting,
      newSessionsPaused: pausedVal,
      refusedSinceLast: resolved.refused,
      exemptConfigured: exemptionConfigured(),
      countsStatus,
      flagStatus: flagRead.status,
      ...(flagRead.status === "unknown" ? { flagReason: flagRead.reason } : {}),
    },
    formatLiveSessionsLine(withTotals, flagRead),
  );

  if (deps.readLeaseCensus && deps.hostBootReport) {
    let census: WorktreeLeaseCensusResult;
    try {
      census = await deps.readLeaseCensus();
    } catch (err) {
      warnSilentFallback(err, {
        feature: FEATURE,
        op: "lease-census",
        message: "worktree lease census read threw; emitting status=unknown",
      });
      census = { status: "unknown", reason: "db-error" };
    }
    const bootReport = deps.hostBootReport;
    const censusPayload: Record<string, unknown> =
      census.status === "ok"
        ? {
            feature: FEATURE,
            op: "lease-census",
            status: "ok",
            ...census.counts,
            hostSource: bootReport.source,
            bootId: bootReport.bootId,
            serverId: bootReport.numericServerId,
          }
        : {
            feature: FEATURE,
            op: "lease-census",
            status: "unknown",
            reason: census.reason,
            hostSource: bootReport.source,
            bootId: bootReport.bootId,
            serverId: bootReport.numericServerId,
          };
    log.warn(censusPayload, formatWorktreeLeaseCensusLine(census, bootReport));
  }
}

/**
 * Emit the live-session line once now and then on an interval. The timer is
 * unref'd and every tick is fenced: observability must never take the process
 * down or block shutdown. Returns the timer so SIGTERM can clear it.
 */
export function startQuietWindowReporter(
  deps: QuietWindowReporterDeps,
): NodeJS.Timeout {
  const tick = () => {
    void emitOnce(deps).catch((err) => {
      warnSilentFallback(err, {
        feature: FEATURE,
        op: "emit",
        message: "live agent-session line emit failed",
      });
    });
  };
  tick();
  const timer = setInterval(tick, deps.intervalMs ?? DEFAULT_REPORT_INTERVAL_MS);
  timer.unref();
  return timer;
}
