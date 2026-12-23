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
import { mirrorWarnWithDebounce, warnSilentFallback } from "@/server/observability";
import { createChildLogger } from "@/server/logger";
import type {
  formatWorktreeLeaseCensusLine,
  WorktreeLeaseCensusResult,
} from "@/server/worktree-write-lease";
import type { HostIdentityBootReport } from "@/server/host-identity";

const FEATURE = "quiet-window";

// Anchor process-local counters on globalThis via Symbol.for so the custom server
// bundle (`dist/server/index.cjs` running `startQuietWindowReporter`) and Next.js
// App Router bundle (`.next/server/**` running `/api/repo/{setup,create}` and
// `auto-sync-trigger`) share one counter inside the same Node.js process
// (Vehicle #3, Ref #14081 — mirrors `workspace-reap-guard.ts`).
const QUIET_WINDOW_STATE_KEY = Symbol.for("soleur.quietWindowState");
interface QuietWindowSharedState {
  refusedSinceLastEmit: number;
  inFlightStarts: number;
  warnedDisabledExemptConfig: boolean;
}
const quietWindowGlobals = globalThis as typeof globalThis & {
  [QUIET_WINDOW_STATE_KEY]?: QuietWindowSharedState;
};
const sharedState = (quietWindowGlobals[QUIET_WINDOW_STATE_KEY] ??= {
  refusedSinceLastEmit: 0,
  inFlightStarts: 0,
  warnedDisabledExemptConfig: false,
});

/** Shown to the user whose NEW session was refused. No ids, no internals. */
export const QUIET_WINDOW_MESSAGE =
  "Soleur is in a short maintenance window and is not starting new sessions right now. Your existing work is safe, but this message was not sent. Please try again in a few minutes.";

// Synthetic exemption is disabled (Vehicle #3, CTO conflict ruling item 2).
// If QUIET_WINDOW_EXEMPT_USER_ID is still set in the environment, warn once per
// process with its length only (never log the value).
const EXEMPT_USER_ENV = "QUIET_WINDOW_EXEMPT_USER_ID";

/**
 * Always `false` — synthetic quiet-window exemptions are disabled so no account
 * can bypass the freeze. If `QUIET_WINDOW_EXEMPT_USER_ID` is non-empty, warns
 * once per process (length only, never the value) via pino WARN and Sentry.
 */
export function exemptionConfigured(): boolean {
  const raw = process.env[EXEMPT_USER_ENV];
  if (typeof raw === "string" && raw !== "" && !sharedState.warnedDisabledExemptConfig) {
    sharedState.warnedDisabledExemptConfig = true;
    createChildLogger("quiet-window").warn(
      {
        feature: FEATURE,
        op: "exempt-config-disabled",
        length: raw.length,
      },
      "quiet-window: QUIET_WINDOW_EXEMPT_USER_ID is set but synthetic exemption is disabled; nobody is exempt",
    );
    mirrorWarnWithDebounce(
      null,
      {
        feature: FEATURE,
        op: "exempt-config-disabled",
        message:
          "QUIET_WINDOW_EXEMPT_USER_ID is set but synthetic exemption is disabled; nobody is exempt",
        extra: { length: raw.length },
      },
      FEATURE,
      "quiet-window:exempt-config-disabled",
    );
  }
  return false;
}

/**
 * True when a NEW agent session (or workspace-mutating repo request) must be refused.
 *
 * Fail-closed: ONLY `{ status: "authoritative", paused: false }` allows the start.
 * An authoritative `paused: true` returns `true` silently (callers log the refusal
 * at pino `warn`). Any `{ status: "unknown", reason }` or thrown read refuses (`true`),
 * logs at pino `warn` (`level >= 40`), and mirrors to Sentry via `mirrorWarnWithDebounce`
 * so Flagsmith outages cannot storm Sentry.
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
        mirrorWarnWithDebounce(
          null,
          {
            feature: FEATURE,
            op: "flag-read-unknown",
            message: "new-sessions-paused flag is unknown; refusing new session (fail-closed)",
            extra: { reason: read.reason },
          },
          FEATURE,
          `quiet-window:flag-read-${read.reason}`,
        );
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
    mirrorWarnWithDebounce(
      err,
      {
        feature: FEATURE,
        op: "flag-read",
        message: "new-sessions-paused read threw; refusing new session (fail-closed)",
      },
      FEATURE,
      "quiet-window:flag-read-error",
    );
  }
  if (refused && opts.observe !== true) sharedState.refusedSinceLastEmit += 1;
  return refused;
}

/**
 * Mark a session-start or workspace-mutating repo entry call as in flight until
 * the returned release function runs. Held from strictly BEFORE the quiet-window
 * gate through completion (including background clone + sync handoff on
 * `POST /api/repo/setup`), so `agent_sessions_live` is an upper bound on live
 * work and never under-counts a start that raced a freeze flip. Idempotent release.
 */
export function trackSessionStart(): () => void {
  sharedState.inFlightStarts += 1;
  let released = false;
  return () => {
    if (released) return;
    released = true;
    sharedState.inFlightStarts = Math.max(0, sharedState.inFlightStarts - 1);
  };
}

/** Current count of in-flight tracked starts (entry routes before completion). */
export function inFlightStartCount(): number {
  return sharedState.inFlightStarts;
}

/** Test seam: process-shared counters would otherwise leak between cases. */
export function __resetQuietWindowCountersForTests(): void {
  sharedState.inFlightStarts = 0;
  sharedState.refusedSinceLastEmit = 0;
  sharedState.warnedDisabledExemptConfig = false;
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

interface ResolvedCounts {
  live: number | null;
  cc: number | null;
  legacy: number | null;
  starting: number | null;
  refused: number | null;
}

function resolveCounts(counts: LiveAgentSessionCounts | null): ResolvedCounts {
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

function formatResolvedLine(
  resolved: ResolvedCounts,
  flagRead: NewAgentSessionsPausedRead,
): string {
  let pausedToken: string;
  switch (flagRead.status) {
    case "authoritative":
      pausedToken = flagRead.paused ? "1" : "0";
      break;
    case "unknown":
      pausedToken = "unknown";
      break;
    default: {
      const _exhaustive: never = flagRead;
      return _exhaustive;
    }
  }
  return (
    `agent_sessions_live=${formatCountToken(resolved.live)} ` +
    `cc_queries=${formatCountToken(resolved.cc)} ` +
    `legacy_sessions=${formatCountToken(resolved.legacy)} ` +
    `starting=${formatCountToken(resolved.starting)} ` +
    `new_sessions_paused=${pausedToken} ` +
    `refused_since_last=${formatCountToken(resolved.refused)}`
  );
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
  flagRead: NewAgentSessionsPausedRead,
): string {
  return formatResolvedLine(resolveCounts(counts), flagRead);
}

export const DEFAULT_REPORT_INTERVAL_MS = 60_000;

/**
 * Dependencies for {@link startQuietWindowReporter}.
 *
 * `readLeaseCensus` and `hostBootReport` must both be supplied to emit the
 * companion `worktree_lease_census` WARN line; if either is omitted (e.g. deploy
 * canary / non-prod host), lease census emission is skipped. `formatLeaseCensusLine`
 * is optional (injected by `server/index.ts` to keep `worktree-write-lease.ts` out
 * of App Router static imports, defaulting to the built-in formatter).
 */
export interface QuietWindowReporterDeps {
  /** Snapshot reader for live Concierge and legacy session counts. */
  readCounts: () => LiveAgentSessionCounts;
  /** Optional prod-only `worktree_write_lease` census reader. */
  readLeaseCensus?: () => Promise<WorktreeLeaseCensusResult>;
  /** Optional formatter for `worktree_lease_census` lines (injected to decouple HTTP routes). */
  formatLeaseCensusLine?: typeof formatWorktreeLeaseCensusLine;
  /** Optional host boot identity report joined to each `worktree_lease_census` line. */
  hostBootReport?: HostIdentityBootReport;
  /** Optional tick interval override in ms (defaults to {@link DEFAULT_REPORT_INTERVAL_MS}). */
  intervalMs?: number;
}

interface ReporterRuntimeState {
  leaseCensusInFlight: boolean;
}

function defaultFormatLeaseCensusLine(
  census: WorktreeLeaseCensusResult,
  bootReport: HostIdentityBootReport,
): string {
  const bootSuffix =
    `host_source=${bootReport.source} ` +
    `boot_id=${bootReport.bootId ?? "unknown"} ` +
    `server_id=${bootReport.numericServerId ?? "unknown"}`;
  switch (census.status) {
    case "ok": {
      const c = census.counts;
      const rosterEntries = Object.keys(c.rosterHosts)
        .filter((k) => /^[a-z0-9][a-z0-9-]{0,31}$/.test(k))
        .sort()
        .map((k) => `${k}:${c.rosterHosts[k]}`);
      const rosterSummary = rosterEntries.length > 0 ? rosterEntries.join(",") : "none";
      return (
        `worktree_lease_census status=ok ` +
        `roster_hosts=${rosterSummary} roster_total=${c.rosterTotal} ` +
        `fallback_hetzner=${c.fallbackHetzner} fallback_machine=${c.fallbackMachine} ` +
        `unrecognized=${c.unrecognized} live_total=${c.liveTotal} ${bootSuffix}`
      );
    }
    case "unknown":
      return (
        `worktree_lease_census status=unknown reason=${census.reason} ` +
        `roster_hosts=unknown roster_total=unknown ` +
        `fallback_hetzner=unknown fallback_machine=unknown ` +
        `unrecognized=unknown live_total=unknown ${bootSuffix}`
      );
    default: {
      const _exhaustive: never = census;
      return _exhaustive;
    }
  }
}

async function emitOnce(
  deps: QuietWindowReporterDeps,
  runtimeState: ReporterRuntimeState,
): Promise<void> {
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
  if (flagRead.status === "unknown" && flagRead.reason === "no-client") {
    mirrorWarnWithDebounce(
      null,
      {
        feature: FEATURE,
        op: "reporter-flag-read",
        message: "reporter flag read has no Flagsmith client; emitting new_sessions_paused=unknown",
        extra: { reason: "no-client" },
      },
      `${FEATURE}:reporter`,
      "quiet-window:reporter-no-client",
    );
  }

  const refused = sharedState.refusedSinceLastEmit;
  sharedState.refusedSinceLastEmit = 0;

  const withTotals: LiveAgentSessionCounts = {
    ...(rawCounts ?? { ccQueries: null, legacySessions: null }),
    startingSessions: sharedState.inFlightStarts,
    refusedSinceLast: refused,
  };

  const resolved = resolveCounts(withTotals);
  if (countsStatus === "ok" && (resolved.live === null || resolved.refused === null)) {
    countsStatus = "invalid";
    warnSilentFallback(null, {
      feature: FEATURE,
      op: "read-counts",
      message: "live agent-session count read returned invalid values; emitting unknown line",
      extra: { countsStatus: "invalid" },
    });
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
    formatResolvedLine(resolved, flagRead),
  );

  if (deps.readLeaseCensus && deps.hostBootReport) {
    const bootReport = deps.hostBootReport;
    const formatLine = deps.formatLeaseCensusLine ?? defaultFormatLeaseCensusLine;
    let census: WorktreeLeaseCensusResult;
    if (runtimeState.leaseCensusInFlight) {
      census = { status: "unknown", reason: "db-error" };
    } else {
      runtimeState.leaseCensusInFlight = true;
      try {
        census = await deps.readLeaseCensus();
      } catch (err) {
        warnSilentFallback(err, {
          feature: FEATURE,
          op: "lease-census",
          message: "worktree lease census read threw; emitting status=unknown",
        });
        census = { status: "unknown", reason: "db-error" };
      } finally {
        runtimeState.leaseCensusInFlight = false;
      }
    }
    let variantFields: Record<string, unknown>;
    switch (census.status) {
      case "ok":
        variantFields = { status: "ok", ...census.counts };
        break;
      case "unknown":
        variantFields = { status: "unknown", reason: census.reason };
        break;
      default: {
        const _exhaustive: never = census;
        return _exhaustive;
      }
    }
    log.warn(
      {
        feature: FEATURE,
        op: "lease-census",
        ...variantFields,
        hostSource: bootReport.source,
        bootId: bootReport.bootId,
        serverId: bootReport.numericServerId,
      },
      formatLine(census, bootReport),
    );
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
  const runtimeState: ReporterRuntimeState = { leaseCensusInFlight: false };
  const tick = () => {
    void emitOnce(deps, runtimeState).catch((err) => {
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
