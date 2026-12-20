/**
 * The runner wire contract shared by the factory-orchestrator Worker and the factory runner
 * (ADR-352 D5-D13, plan Phase 1). Everything both sides must agree on lives here exactly
 * once: header names, routes, closed code and reason sets, the wire tables that say which
 * responses are signed, the identifier and origin rules (F21, F22), the runner's bounds, the
 * log allowlist (D12) and the boundary parsers.
 *
 * Conventions:
 * - Closed sets are `as const` arrays with a derived union type, never `enum` (Node type
 *   stripping and `erasableSyntaxOnly`).
 * - Parsers take `unknown` (or raw bytes) and return `{ ok: true; value } | { ok: false; code }`
 *   with a {@link WireParseError} code. They never throw on hostile input and use no `as`
 *   casts on parse results.
 * - This module imports only `./bytes.ts`, so it never reaches into Worker or runner code.
 */

import { CONTROL_OR_SEP_RE, UTF8_ENCODER, isRecord } from "./bytes.ts";

// ---------------------------------------------------------------------------------------------
// Identifier rules and the envelope key set (shared with worker/src/contracts.ts)
// ---------------------------------------------------------------------------------------------

/** Strict identifier segment regex for tenant/project/run/artifact/repo path segments (max 64). */
export const SEGMENT_ID_RE = /^[a-z0-9][a-z0-9_-]{0,63}$/;

/** opKey grammar: 1-128 characters of `[a-zA-Z0-9._:-]` (the Worker's `runId:stage:attempt` shape). */
export const OP_KEY_RE = /^[a-zA-Z0-9._:-]{1,128}$/;

/** Lowercase hex SHA-256 (a `tenantIdHash` or `projectIdHash`). */
export const SHA256_HEX_RE = /^[0-9a-f]{64}$/;

/** Full 40-character lowercase hex git commit id (`headSha`). */
export const HEAD_SHA_RE = /^[0-9a-f]{40}$/;

/** Keys that are refused anywhere in a parsed body, so no parser can touch a prototype. */
export const FORBIDDEN_PROTO_KEYS: ReadonlySet<string> = new Set(["__proto__", "constructor", "prototype"]);

/**
 * The closed orchestrator envelope key set (`ALLOWED_ENVELOPE_KEYS` in `worker/src/contracts.ts`
 * is built from this list). The runner's dispatch parser refuses any other key, so both sides
 * share one copy and cannot drift.
 *
 * `reason` is the closed {@link CALLBACK_REASONS} failure reason (T6). `tenantIdHash` and
 * `projectIdHash` are 64-lowercase-hex SHA-256 values: in `hetzner_tunnel` mode a runner
 * callback carries them instead of the raw `tenantId` and `projectId` (F1, F21), because the
 * runner stores hashes only (ADR-352 D9).
 */
export const ENVELOPE_KEYS = [
  "runId",
  "tenantId",
  "projectId",
  "repoId",
  "stage",
  "stageAttempt",
  "executionEpoch",
  "opKey",
  "timeoutMs",
  "eventType",
  "status",
  "outcome",
  "headSha",
  "fencingToken",
  "guardEpoch",
  "retryCount",
  "spendMicroUsd",
  "artifactKey",
  "artifactSha256",
  "retentionClass",
  "novel",
  "escalated",
  "tsIso",
  "reason",
  "tenantIdHash",
  "projectIdHash",
] as const;

/** One member of {@link ENVELOPE_KEYS}. */
export type EnvelopeKey = (typeof ENVELOPE_KEYS)[number];

// ---------------------------------------------------------------------------------------------
// Headers, routes and the Worker origin (F22)
// ---------------------------------------------------------------------------------------------

/** Wire header names (lowercase, as `Headers` normalises them). */
export const WIRE_HEADERS = {
  signature: "x-soleur-signature",
  timestamp: "x-soleur-timestamp",
  nonce: "x-soleur-nonce",
  executionEpoch: "x-soleur-execution-epoch",
  opKey: "soleur-op-key",
  retryAfter: "retry-after",
} as const;

/** The three runner routes. */
export const RUNNER_ROUTES = ["dispatch", "reconcile", "purge"] as const;

/** One member of {@link RUNNER_ROUTES}. */
export type RunnerRoute = (typeof RUNNER_ROUTES)[number];

/** URL path of each runner route; every route accepts `POST` only. */
export const RUNNER_PATHS: Readonly<Record<RunnerRoute, string>> = {
  dispatch: "/v1/dispatch",
  reconcile: "/v1/reconcile",
  purge: "/v1/purge",
};

/** The Worker's callback path, signed with direction `runner-to-worker`. */
export const CALLBACK_PATH = "/v1/callbacks/stage";

/**
 * F22: the one Worker host the runner may send callbacks to. `WORKER_ORIGIN` is templated into
 * cloud-init (inside the keyless-render hash); the runner's config refuses any other host.
 */
export const ALLOWED_WORKER_ORIGIN_HOSTS = ["soleur-factory-orchestrator-staging.soleur.workers.dev"] as const;

/**
 * F22 origin check: `https:`, an exact allowlisted host, no credentials, no explicit port, no
 * path beyond `/`, no query and no fragment.
 *
 * @param origin - The configured `WORKER_ORIGIN` value.
 * @returns `true` only for an origin on {@link ALLOWED_WORKER_ORIGIN_HOSTS}.
 */
export function isAllowedWorkerOrigin(origin: string): boolean {
  let url: URL;
  try {
    url = new URL(origin);
  } catch {
    return false;
  }
  const hosts: ReadonlyArray<string> = ALLOWED_WORKER_ORIGIN_HOSTS;
  return (
    url.protocol === "https:" &&
    url.username === "" &&
    url.password === "" &&
    url.port === "" &&
    (url.pathname === "/" || url.pathname === "") &&
    url.search === "" &&
    url.hash === "" &&
    !origin.includes("?") &&
    !origin.includes("#") &&
    hosts.includes(url.hostname)
  );
}

// ---------------------------------------------------------------------------------------------
// Codes, reasons and the wire tables (ADR-352 D5)
// ---------------------------------------------------------------------------------------------

/**
 * Every runner error `code` (body `{"status", "opKey", "code"}` when signed, `{"code"}` when
 * unsigned). The route codes come from the ADR-352 wire tables; the pipeline codes
 * (`route_not_found`, `method_not_allowed`, `payload_too_large`, `unsupported_media_type`,
 * `invalid_signature`, `nonce_replay`, `invalid_envelope`) come from the request pipeline and
 * are always unsigned.
 */
export const RUNNER_ERROR_CODES = [
  "stale_execution_epoch",
  "duplicate_in_flight",
  "attempt_in_flight",
  "tenant_erased",
  "tenant_not_admitted",
  "runner_busy",
  "nonce_store_fresh",
  "state_store_unavailable",
  "stage_timeout_exceeds_runner_cap",
  "invalid_envelope",
  "invalid_signature",
  "nonce_replay",
  "route_not_found",
  "method_not_allowed",
  "payload_too_large",
  "unsupported_media_type",
] as const;

/** One member of {@link RUNNER_ERROR_CODES}. */
export type RunnerErrorCode = (typeof RUNNER_ERROR_CODES)[number];

/**
 * Closed failure reasons a callback or a reconcile `found_completed` may carry with
 * `outcome: "failed"` (T6). `timeout` maps to `timed_out` / `stage_timeout`; the others map to
 * `failed` / `stage_failed_<reason>`. A reason with `outcome: "succeeded"` is refused.
 */
export const CALLBACK_REASONS = ["timeout", "runner_restart_aborted", "stage_error"] as const;

/** One member of {@link CALLBACK_REASONS}. */
export type CallbackReason = (typeof CALLBACK_REASONS)[number];

/** Stage outcomes on the wire. */
export const STAGE_OUTCOMES = ["succeeded", "failed"] as const;

/** One member of {@link STAGE_OUTCOMES}. */
export type StageOutcome = (typeof STAGE_OUTCOMES)[number];

/**
 * Type guard for {@link CALLBACK_REASONS}: an exact, case-sensitive member, no trimming.
 *
 * @param value - Any parsed value.
 * @returns `true` when `value` is one of the closed failure reasons.
 */
export function isCallbackReason(value: unknown): value is CallbackReason {
  return typeof value === "string" && CALLBACK_REASONS.some((member) => member === value);
}

/**
 * Type guard for {@link STAGE_OUTCOMES}: `succeeded` or `failed`, exactly.
 *
 * @param value - Any parsed value.
 * @returns `true` when `value` is a wire stage outcome.
 */
export function isStageOutcome(value: unknown): value is StageOutcome {
  return typeof value === "string" && STAGE_OUTCOMES.some((member) => member === value);
}

/**
 * Type guard for a 64-character lowercase hex SHA-256 (`tenantIdHash`, `projectIdHash`).
 *
 * @param value - Any parsed value.
 * @returns `true` when `value` matches {@link SHA256_HEX_RE}.
 */
export function isSha256Hex(value: unknown): value is string {
  return typeof value === "string" && SHA256_HEX_RE.test(value);
}

/** Reconcile reply kinds. */
export const RECONCILE_KINDS = ["found_running", "not_found", "found_completed"] as const;

/** One member of {@link RECONCILE_KINDS}. */
export type ReconcileKind = (typeof RECONCILE_KINDS)[number];

/** Reconcile `workspace` values (runbook tooling precondition (iii)). */
export const WORKSPACE_STATES = ["present", "absent"] as const;

/** One member of {@link WORKSPACE_STATES}. */
export type WorkspaceState = (typeof WORKSPACE_STATES)[number];

/** One row of a wire table: an HTTP status, its body `code` (`null` for success) and whether it is signed. */
export interface WireTableRow {
  readonly status: number;
  readonly code: RunnerErrorCode | null;
  readonly signed: boolean;
}

/**
 * The ADR-352 D5 wire tables, plus the unsigned pipeline refusals each route can answer
 * (400 `invalid_envelope`, 401 `invalid_signature` / `nonce_replay`). Every response that moves
 * a run to a terminal state is signed; the unsigned ones only cause a retry or a terminal
 * failure that cannot be forged into success. Purge has no `nonce_store_fresh` row (exempt, D6).
 */
export const RUNNER_WIRE_TABLE: Readonly<Record<RunnerRoute, ReadonlyArray<WireTableRow>>> = {
  dispatch: [
    { status: 202, code: null, signed: true },
    { status: 409, code: "stale_execution_epoch", signed: true },
    { status: 409, code: "duplicate_in_flight", signed: true },
    { status: 409, code: "attempt_in_flight", signed: true },
    { status: 410, code: "tenant_erased", signed: true },
    { status: 422, code: "tenant_not_admitted", signed: true },
    { status: 400, code: "stage_timeout_exceeds_runner_cap", signed: true },
    { status: 429, code: "runner_busy", signed: false },
    { status: 503, code: "nonce_store_fresh", signed: false },
    { status: 503, code: "state_store_unavailable", signed: false },
    { status: 400, code: "invalid_envelope", signed: false },
    { status: 401, code: "invalid_signature", signed: false },
    { status: 401, code: "nonce_replay", signed: false },
  ],
  reconcile: [
    { status: 200, code: null, signed: true },
    { status: 410, code: "tenant_erased", signed: true },
    { status: 503, code: "nonce_store_fresh", signed: false },
    { status: 503, code: "state_store_unavailable", signed: false },
    { status: 400, code: "invalid_envelope", signed: false },
    { status: 401, code: "invalid_signature", signed: false },
    { status: 401, code: "nonce_replay", signed: false },
  ],
  purge: [
    { status: 200, code: null, signed: true },
    { status: 503, code: "state_store_unavailable", signed: false },
    { status: 400, code: "invalid_envelope", signed: false },
    { status: 401, code: "invalid_signature", signed: false },
    { status: 401, code: "nonce_replay", signed: false },
  ],
};


/**
 * Statuses with at least one signed row, per route. A status listed here can still have an
 * unsigned row (dispatch 400 `invalid_envelope` beside the signed 400
 * `stage_timeout_exceeds_runner_cap`), so use {@link isSignedResponse} to decide per code.
 */
export const SIGNED_STATUSES: Readonly<Record<RunnerRoute, ReadonlyArray<number>>> = {
  dispatch: [202, 400, 409, 410, 422],
  reconcile: [200, 410],
  purge: [200],
};

/**
 * Whether the wire table marks `(route, status, code)` as signed. The runner signs exactly
 * these responses and the Worker requires a valid signature on exactly these.
 *
 * @param route - The runner route.
 * @param status - The HTTP status.
 * @param code - The body `code`, or `null` for a success body.
 * @returns `true` when the row exists and is signed.
 */
export function isSignedResponse(route: RunnerRoute, status: number, code: string | null): boolean {
  return RUNNER_WIRE_TABLE[route].some((row) => row.status === status && row.code === code && row.signed);
}

// ---------------------------------------------------------------------------------------------
// Bounds
// ---------------------------------------------------------------------------------------------

/** Minimum length in bytes of every runner HMAC secret (T17(c)); shorter material is refused. */
export const MIN_RUNNER_SECRET_BYTES = 32;

/**
 * Maximum concurrent stages admitted (`429 runner_busy` beyond it). A cx23 has 2 vCPU, and the
 * 2 GiB workspace tmpfs divided by a worst-case synthetic workspace leaves margin.
 */
export const ADMISSION_CAP = 4;

/** D11: the runner refuses a `timeoutMs` above 23 h with the signed `400 stage_timeout_exceeds_runner_cap`. */
export const RUNNER_MAX_TIMEOUT_MS = 82_800_000;

/** `timeoutMs` floor at both the Worker ingress and the runner, so `timeoutMs - 60 s` stays positive. */
export const RUNNER_MIN_TIMEOUT_MS = 120_000;

/** D11: the runner kills a stage at `timeoutMs` minus this margin and sends `reason: timeout`. */
export const STAGE_KILL_MARGIN_MS = 60_000;

/** D11: hard bound on a workspace's age (23 h 30 min). */
export const WORKSPACE_MAX_AGE_MS = 84_600_000;

/** D6: a fresh store refuses requests timestamped before `created_at` plus this (purge exempt). */
export const FRESH_STORE_WINDOW_MS = 300_000;

/** D6/D11: nonce rows are pruned once `max(seen_ms, ts_ms) + NONCE_RETENTION_MS < now`. */
export const NONCE_RETENTION_MS = 600_000;

/** D11: completed `ops` rows are deleted after 30 days. */
export const OPS_RETENTION_MS = 2_592_000_000;

/** D11: the sweeper runs at startup and every 15 minutes. */
export const SWEEPER_INTERVAL_MS = 900_000;

/** D5: callback delivery stops at the stage deadline plus 15 minutes, then the row is `abandoned`. */
export const CALLBACK_DEADLINE_GRACE_MS = 900_000;

/** D5: jittered callback retry backoff lower bound. */
export const CALLBACK_BACKOFF_MIN_MS = 2_000;

/** D5: jittered callback retry backoff upper bound. */
export const CALLBACK_BACKOFF_MAX_MS = 60_000;

/**
 * Once a callback has failed for this long at the D5 2-60 s cadence (a persistent fault such as a
 * credential drift, not a blip), the backoff keeps doubling past 60 s up to
 * `CALLBACK_BACKOFF_PERSISTENT_MAX_MS`. The D5 deadline is unchanged.
 */
export const CALLBACK_BACKOFF_ESCALATE_AFTER_MS = 900_000;

/** Backoff ceiling for a callback that has failed past `CALLBACK_BACKOFF_ESCALATE_AFTER_MS`. */
export const CALLBACK_BACKOFF_PERSISTENT_MAX_MS = 900_000;

/** A run of same-reason `callback_retry` lines is logged on its first retry and every Nth one. */
export const CALLBACK_RETRY_LOG_EVERY = 20;

/** Per-attempt callback send timeout. */
export const CALLBACK_SEND_TIMEOUT_MS = 30_000;

/** Cap on the Worker's answer body the runner reads before discarding it. */
export const CALLBACK_ANSWER_CAP_BYTES = 4_096;

/** Purge waits about this long for aborted engines to settle before deleting workspaces. */
export const PURGE_ENGINE_SETTLE_MS = 10_000;

/**
 * The Worker purge client's per-call timeout. Strictly above {@link PURGE_ENGINE_SETTLE_MS} plus
 * workspace removal and tunnel time, so a full-length settle is not counted `unacknowledged`
 * (which would re-run the purge and record attempt 2's zero counts).
 */
export const PURGE_CLIENT_TIMEOUT_MS = PURGE_ENGINE_SETTLE_MS + 10_000;

/** Request body cap on every runner route (64 KiB). */
export const REQUEST_BODY_CAP_BYTES = 65_536;

/** Cap on a runner response body the Worker reads and verifies (64 KiB). */
export const RUNNER_RESPONSE_BODY_CAP_BYTES = 65_536;

/** Nonce length bounds (the runner's `nonces` table CHECK; the Worker sends a 36-character UUID). */
export const NONCE_MIN_LENGTH = 16;

/** Upper nonce length bound; the canonical verifier refuses a longer nonce with this constant. */
export const NONCE_MAX_LENGTH = 128;

/** D6: backoff in seconds of the at-most-five 503 retries (345 s total, covering the 300 s fresh window). */
export const DISPATCH_503_BACKOFF_SEC = [15, 30, 60, 120, 120] as const;

/** Floor in seconds on the 429 and `attempt_in_flight` retry backoff. */
export const RETRY_BACKOFF_FLOOR_SEC = 15;

/** `Retry-After` is clamped to at most this many seconds. */
export const RETRY_AFTER_MAX_SEC = 300;

/** Shared `step.do` attempt budget per `dispatchWithRetries` call (429, `attempt_in_flight` and 503 retries). */
export const DISPATCH_RETRY_ATTEMPT_BUDGET = 120;

/**
 * Cloudflare Workflows maximum steps per Workflow instance, from
 * https://developers.cloudflare.com/workflows/reference/limits/ (read 2026-12-20): 1,024 on
 * Workers Free, 10,000 by default (configurable to 25,000) on Workers Paid; `step.sleep` does
 * not count. The smaller figure is used so the retry budget holds on either plan.
 */
export const WORKFLOW_STEP_BUDGET = 1_024;

/** T7: `RunnerPurgeWorkflow` deadline from the erase request (23 h 30 min). */
export const PURGE_WORKFLOW_DEADLINE_MS = 84_600_000;

/** T7: first purge retry delay (doubling). */
export const PURGE_RETRY_INITIAL_MS = 30_000;

/** T7: purge retry delay cap. */
export const PURGE_RETRY_MAX_MS = 1_800_000;

/** F6: re-scheduled purge instances `purge-<hash>-r1` .. `-r5`. */
export const PURGE_RESCHEDULE_CAP = 5;

/** D13: the only tenants the runner admits (a valid segment id: 15-character prefix plus up to 49). */
export const SYNTHETIC_TENANT_RE = /^tenant-staging-[a-z0-9][a-z0-9_-]{0,48}$/;

/** Execution epoch used in the canonical input of a purge request and its response. */
export const PURGE_EXECUTION_EPOCH = "0";

/**
 * The canonical-input opKey of a purge request and its response.
 *
 * @param tenantIdHash - 64 lowercase hex characters.
 * @returns `purge:<tenantIdHash>`.
 * @throws {RangeError} When `tenantIdHash` is not 64 lowercase hex characters.
 */
export function purgeOpKey(tenantIdHash: string): string {
  if (!SHA256_HEX_RE.test(tenantIdHash)) {
    throw new RangeError("purgeOpKey requires a 64-character lowercase hex tenantIdHash");
  }
  return `purge:${tenantIdHash}`;
}

// ---------------------------------------------------------------------------------------------
// Log allowlist (D12)
// ---------------------------------------------------------------------------------------------

/** D12: the only keys a runner log line may carry. */
export const LOG_KEYS = ["level", "event", "reason", "opKey", "runId", "tenantIdHash", "route"] as const;

/** One member of {@link LOG_KEYS}. */
export type LogKey = (typeof LOG_KEYS)[number];

/** Runner log levels. */
export const LOG_LEVELS = ["info", "warn", "error"] as const;

/** One member of {@link LOG_LEVELS}. */
export type LogLevel = (typeof LOG_LEVELS)[number];

/**
 * D12: the closed runner log event set. `callback_rejected` is the ADR-352 D5 callback table's
 * line for a Worker 400/413 answer.
 */
export const LOG_EVENTS = [
  "request_refused",
  "stage_completed",
  "callback_retry",
  "callback_abandoned",
  "callback_rejected",
  "callback_tls_negotiated",
  "sweeper_run",
  "invariant_violation",
  "log_field_dropped",
  "fatal",
] as const;

/** One member of {@link LOG_EVENTS}. */
export type LogEvent = (typeof LOG_EVENTS)[number];

// ---------------------------------------------------------------------------------------------
// Parsing primitives
// ---------------------------------------------------------------------------------------------

/** Every code a boundary parser can return. */
export const WIRE_PARSE_ERRORS = [
  "body_too_large",
  "body_not_utf8",
  "body_not_json",
  "body_not_record",
  "forbidden_key",
  "unknown_key",
  "missing_field",
  "invalid_field",
  "status_mismatch",
  "op_key_mismatch",
  "run_id_mismatch",
  "echo_mismatch",
  "header_mismatch",
  "unknown_code",
  "identifier_embeds_tenant",
] as const;

/** One member of {@link WIRE_PARSE_ERRORS}. */
export type WireParseError = (typeof WIRE_PARSE_ERRORS)[number];

/** Result of every boundary parser. */
export type ParseResult<T> = { readonly ok: true; readonly value: T } | { readonly ok: false; readonly code: WireParseError };

const STRICT_INT_RE = /^(0|[1-9]\d{0,15})$/;

/**
 * Strict non-negative integer from header text: canonical decimal (`/^(0|[1-9]\d{0,15})$/`)
 * that is also a safe integer. No sign, no leading zero, no whitespace, no exponent.
 *
 * @param text - Header or field text.
 * @returns The integer, or `null` when `text` is not canonical.
 */
export function parseStrictNonNegativeInt(text: string): number | null {
  if (!STRICT_INT_RE.test(text)) return null;
  const n = Number(text);
  return Number.isSafeInteger(n) ? n : null;
}

/**
 * The wait in seconds the Worker uses after a `429 runner_busy`: the `Retry-After` delta
 * seconds clamped to `[RETRY_BACKOFF_FLOOR_SEC, RETRY_AFTER_MAX_SEC]`. A missing, HTTP-date or
 * otherwise non-numeric value is treated as the 15 s floor.
 *
 * @param value - The raw `Retry-After` header, or `null`.
 * @returns Seconds in `[15, 300]`.
 */
export function parseRetryAfterSec(value: string | null): number {
  const n = value === null ? null : parseStrictNonNegativeInt(value.trim());
  if (n === null) return RETRY_BACKOFF_FLOOR_SEC;
  return Math.min(RETRY_AFTER_MAX_SEC, Math.max(RETRY_BACKOFF_FLOOR_SEC, n));
}

function isNonNegativeSafeInt(value: unknown): value is number {
  return typeof value === "number" && Number.isSafeInteger(value) && value >= 0;
}

function isMember<T extends string>(set: ReadonlyArray<T>, value: unknown): value is T {
  return typeof value === "string" && set.some((member) => member === value);
}

/** Refuses a non-record, a non-plain prototype, a forbidden key or a key outside `allowed`. */
function checkRecordKeys(
  json: unknown,
  allowed: ReadonlyArray<string>,
): { readonly ok: true; readonly record: Record<string, unknown> } | { readonly ok: false; readonly code: WireParseError } {
  if (!isRecord(json)) return { ok: false, code: "body_not_record" };
  const proto: unknown = Object.getPrototypeOf(json);
  if (proto !== Object.prototype && proto !== null) return { ok: false, code: "body_not_record" };
  const keys = Object.getOwnPropertyNames(json);
  if (keys.some((key) => FORBIDDEN_PROTO_KEYS.has(key))) return { ok: false, code: "forbidden_key" };
  if (keys.some((key) => !allowed.includes(key))) return { ok: false, code: "unknown_key" };
  return { ok: true, record: json };
}

function decodeJson(bytes: Uint8Array, cap: number): ParseResult<unknown> {
  if (bytes.byteLength > cap) return { ok: false, code: "body_too_large" };
  let text: string;
  try {
    text = new TextDecoder("utf-8", { fatal: true }).decode(bytes);
  } catch {
    return { ok: false, code: "body_not_utf8" };
  }
  try {
    const value: unknown = JSON.parse(text);
    return { ok: true, value };
  } catch {
    return { ok: false, code: "body_not_json" };
  }
}

/** A present field: `undefined` (absent) is reported separately from a present wrong-typed value. */
function present(record: Record<string, unknown>, key: string): boolean {
  return Object.hasOwn(record, key) && record[key] !== undefined;
}

// ---------------------------------------------------------------------------------------------
// F21: caller-chosen identifiers
// ---------------------------------------------------------------------------------------------

/** The caller-chosen identifiers F21 checks. */
export interface WireIdentifiers {
  readonly opKey: string;
  readonly runId: string;
  readonly projectId: string;
  readonly stage: string;
}

/** Result of {@link validateWireIdentifiers}. */
export type WireIdentifierResult =
  | { readonly ok: true }
  | {
      readonly ok: false;
      readonly code: "invalid_field" | "identifier_embeds_tenant";
      readonly field: keyof WireIdentifiers | "tenantId";
    };

/**
 * F21 shared identifier validator, enforced by the Worker at `hetzner_tunnel` ingress and by the
 * runner (unsigned `400 invalid_envelope`). `runId`, `projectId` and `stage` must match
 * {@link SEGMENT_ID_RE} (64-character cap); `opKey` must match {@link OP_KEY_RE} (128-character
 * cap, which admits the Worker's `runId:stage:attempt` shape). None may contain the raw tenant
 * id as a substring, compared case-insensitively, so no raw tenant id reaches the runner's disk
 * or logs through an identifier.
 *
 * @param ids - The identifiers to check.
 * @param tenantId - The raw tenant id; must itself be a segment id, so the substring check is never vacuous.
 * @returns `{ ok: true }`, or the first failing field and why.
 */
export function validateWireIdentifiers(ids: WireIdentifiers, tenantId: string): WireIdentifierResult {
  if (!SEGMENT_ID_RE.test(tenantId)) return { ok: false, code: "invalid_field", field: "tenantId" };
  const checks: ReadonlyArray<readonly [keyof WireIdentifiers, RegExp]> = [
    ["opKey", OP_KEY_RE],
    ["runId", SEGMENT_ID_RE],
    ["projectId", SEGMENT_ID_RE],
    ["stage", SEGMENT_ID_RE],
  ];
  const needle = tenantId.toLowerCase();
  for (const [field, re] of checks) {
    const value = ids[field];
    if (CONTROL_OR_SEP_RE.test(value) || !re.test(value)) return { ok: false, code: "invalid_field", field };
    if (value.toLowerCase().includes(needle)) return { ok: false, code: "identifier_embeds_tenant", field };
  }
  return { ok: true };
}

// ---------------------------------------------------------------------------------------------
// Signed bodies
// ---------------------------------------------------------------------------------------------

/** A JSON scalar allowed in a signed body. */
export type WireScalar = string | number | boolean | null;

/** The serialized body: the exact text and the exact bytes that are signed and sent. */
export interface SignedBody {
  readonly text: string;
  readonly bytes: Uint8Array<ArrayBuffer>;
}

const BODY_KEY_RE = /^[a-zA-Z][a-zA-Z0-9]{0,63}$/;

/**
 * Serializes a flat record of scalars into the exact bytes that get signed. Keys keep their
 * insertion order. Used for signed responses and, by the runner, for callback bodies built
 * from a row's columns at send time (so no stored free-form blob reaches disk).
 *
 * @param fields - A flat record; values must be strings without control characters, safe
 *   integers, booleans or `null`.
 * @returns The JSON text and its UTF-8 bytes.
 * @throws {TypeError} On a forbidden or malformed key, a nested or `undefined` value, a
 *   non-safe-integer number, or a string containing a control character.
 */
export function buildSignedBody(fields: Readonly<Record<string, WireScalar>>): SignedBody {
  const out: Record<string, WireScalar> = {};
  for (const key of Object.getOwnPropertyNames(fields)) {
    if (FORBIDDEN_PROTO_KEYS.has(key) || !BODY_KEY_RE.test(key)) {
      throw new TypeError("buildSignedBody: forbidden or malformed key");
    }
    const value: unknown = fields[key];
    if (value === null || typeof value === "boolean") {
      out[key] = value;
    } else if (typeof value === "number") {
      if (!Number.isSafeInteger(value)) throw new TypeError("buildSignedBody: numbers must be safe integers");
      out[key] = value;
    } else if (typeof value === "string") {
      if (CONTROL_OR_SEP_RE.test(value)) throw new TypeError("buildSignedBody: control character in a string value");
      out[key] = value;
    } else {
      throw new TypeError("buildSignedBody: values must be scalars");
    }
  }
  const text = JSON.stringify(out);
  const encoded = UTF8_ENCODER.encode(text);
  const bytes = new Uint8Array(new ArrayBuffer(encoded.byteLength));
  bytes.set(encoded);
  return { text, bytes };
}

/**
 * Builds a signed response body (T5): numeric `status` first, then the request's `opKey`, then
 * `extra` (an error adds `code`).
 *
 * @param status - The HTTP status the body is bound to.
 * @param opKey - The request's opKey (`purge:<tenantIdHash>` on the purge route).
 * @param extra - Further fields; may not repeat `status` or `opKey`.
 * @returns The JSON text and its UTF-8 bytes.
 * @throws {TypeError} When `extra` holds `status` or `opKey`, or on any {@link buildSignedBody} refusal.
 */
export function buildSignedResponseBody(
  status: number,
  opKey: string,
  extra: Readonly<Record<string, WireScalar>> = {},
): SignedBody {
  if (Object.hasOwn(extra, "status") || Object.hasOwn(extra, "opKey")) {
    throw new TypeError("buildSignedResponseBody: extra may not override status or opKey");
  }
  return buildSignedBody({ status, opKey, ...extra });
}

// ---------------------------------------------------------------------------------------------
// Worker side: runner responses
// ---------------------------------------------------------------------------------------------

/** A runner response body bound to its HTTP status and request opKey. */
export interface RunnerResponse {
  readonly status: number;
  readonly opKey: string;
  /** The closed-set error code; `null` on a 2xx. */
  readonly code: RunnerErrorCode | null;
  /** The whole parsed body, for the route parser ({@link parseReconcileReply}, {@link parsePurgeReply}). */
  readonly body: Readonly<Record<string, unknown>>;
}

/**
 * Parses a signed runner response body after its signature was verified over these same raw
 * bytes (`verifyCanonicalHmacResponse` in `./canonical-hmac.ts`). Binds `body.status` to the
 * HTTP status and `body.opKey` to the request's opKey. A 2xx carries no `code`; any other
 * status needs a `code` from {@link RUNNER_ERROR_CODES}.
 *
 * @param bytes - The raw response body, at most {@link RUNNER_RESPONSE_BODY_CAP_BYTES}.
 * @param expected - The HTTP status received and the opKey the Worker sent.
 * @returns The bound response, or a parse error code.
 */
export function parseRunnerResponse(
  bytes: Uint8Array,
  expected: { readonly status: number; readonly opKey: string },
): ParseResult<RunnerResponse> {
  const decoded = decodeJson(bytes, RUNNER_RESPONSE_BODY_CAP_BYTES);
  if (!decoded.ok) return decoded;
  const json = decoded.value;
  if (!isRecord(json)) return { ok: false, code: "body_not_record" };
  if (Object.getOwnPropertyNames(json).some((key) => FORBIDDEN_PROTO_KEYS.has(key))) {
    return { ok: false, code: "forbidden_key" };
  }
  if (json["status"] !== expected.status) return { ok: false, code: "status_mismatch" };
  if (typeof json["opKey"] !== "string" || json["opKey"] !== expected.opKey) {
    return { ok: false, code: "op_key_mismatch" };
  }
  const isSuccess = expected.status >= 200 && expected.status < 300;
  let code: RunnerErrorCode | null = null;
  if (isSuccess) {
    if (present(json, "code")) return { ok: false, code: "invalid_field" };
  } else {
    const rawCode = json["code"];
    if (!present(json, "code")) return { ok: false, code: "missing_field" };
    if (!isMember(RUNNER_ERROR_CODES, rawCode)) return { ok: false, code: "unknown_code" };
    code = rawCode;
  }
  return { ok: true, value: { status: expected.status, opKey: expected.opKey, code, body: json } };
}

/** How a reconcile reply's `(executionEpoch, stageAttempt)` compares with the request's (F2). */
export type AttemptOrder = "same" | "earlier" | "later";

/** Fields every reconcile reply echoes. */
interface ReconcileEcho {
  readonly opKey: string;
  readonly runId: string;
  readonly executionEpoch: number;
  readonly stageAttempt: number;
  readonly workspace: WorkspaceState;
}

/**
 * A parsed reconcile reply. `attempt` classifies the reply's tuple against the request (F2):
 * `earlier` routes to the `attempt_in_flight` retry loop and is never committed, `later` is the
 * terminal `stale_epoch_rejected`. `not_found` always echoes the request exactly.
 */
export type ReconcileReply =
  | ({ readonly kind: "not_found" } & ReconcileEcho)
  | ({ readonly kind: "found_running"; readonly attempt: AttemptOrder } & ReconcileEcho)
  | ({
      readonly kind: "found_completed";
      readonly attempt: AttemptOrder;
      readonly outcome: "succeeded";
      readonly headSha: string;
      readonly reason: null;
    } & ReconcileEcho)
  | ({
      readonly kind: "found_completed";
      readonly attempt: AttemptOrder;
      readonly outcome: "failed";
      readonly headSha: null;
      readonly reason: CallbackReason | null;
    } & ReconcileEcho);

/** The request fields a reconcile reply is bound to. */
export interface ReconcileRequestRef {
  readonly opKey: string;
  readonly runId: string;
  readonly executionEpoch: number;
  readonly stageAttempt: number;
}

/** The closed key set of a reconcile `200` body. */
export const RECONCILE_REPLY_KEYS = [
  "status",
  "opKey",
  "kind",
  "runId",
  "executionEpoch",
  "stageAttempt",
  "outcome",
  "headSha",
  "reason",
  "workspace",
] as const;

/**
 * Parses a verified reconcile `200` body (ADR-352 reconcile wire table, F2). Requires
 * `status: 200`, a closed key set, `opKey` and `runId` equal to the request's, non-negative
 * integer `executionEpoch` and `stageAttempt`, and a `workspace` of `present`/`absent`.
 * `found_completed` with `succeeded` needs a 40-hex `headSha` and no `reason`; with `failed` it
 * takes an optional {@link CALLBACK_REASONS} member and no `headSha`. `found_running` and
 * `not_found` carry neither.
 *
 * @param json - The parsed body (`RunnerResponse.body`).
 * @param request - The reconcile request's opKey, runId, executionEpoch and stageAttempt.
 * @returns The typed reply, or a parse error code.
 */
export function parseReconcileReply(json: unknown, request: ReconcileRequestRef): ParseResult<ReconcileReply> {
  const checked = checkRecordKeys(json, RECONCILE_REPLY_KEYS);
  if (!checked.ok) return checked;
  const r = checked.record;
  if (r["status"] !== 200) return { ok: false, code: "status_mismatch" };
  if (r["opKey"] !== request.opKey) return { ok: false, code: "op_key_mismatch" };
  if (r["runId"] !== request.runId) return { ok: false, code: "run_id_mismatch" };
  for (const key of ["kind", "executionEpoch", "stageAttempt", "workspace"]) {
    if (!present(r, key)) return { ok: false, code: "missing_field" };
  }
  const kind = r["kind"];
  const executionEpoch = r["executionEpoch"];
  const stageAttempt = r["stageAttempt"];
  const workspace = r["workspace"];
  if (!isMember(RECONCILE_KINDS, kind)) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(executionEpoch) || !isNonNegativeSafeInt(stageAttempt)) {
    return { ok: false, code: "invalid_field" };
  }
  if (!isMember(WORKSPACE_STATES, workspace)) return { ok: false, code: "invalid_field" };
  const echo: ReconcileEcho = { opKey: request.opKey, runId: request.runId, executionEpoch, stageAttempt, workspace };

  const hasOutcome = present(r, "outcome");
  const hasHeadSha = present(r, "headSha");
  const hasReason = present(r, "reason");

  if (kind !== "found_completed" && (hasOutcome || hasHeadSha || hasReason)) {
    return { ok: false, code: "invalid_field" };
  }
  if (kind === "not_found") {
    if (executionEpoch !== request.executionEpoch || stageAttempt !== request.stageAttempt) {
      return { ok: false, code: "echo_mismatch" };
    }
    return { ok: true, value: { kind, ...echo } };
  }

  const attempt: AttemptOrder =
    executionEpoch === request.executionEpoch && stageAttempt === request.stageAttempt
      ? "same"
      : executionEpoch < request.executionEpoch ||
          (executionEpoch === request.executionEpoch && stageAttempt < request.stageAttempt)
        ? "earlier"
        : "later";

  if (kind === "found_running") {
    return { ok: true, value: { kind, attempt, ...echo } };
  }

  if (!hasOutcome) return { ok: false, code: "missing_field" };
  const outcome = r["outcome"];
  if (outcome === "succeeded") {
    if (hasReason) return { ok: false, code: "invalid_field" };
    if (!hasHeadSha) return { ok: false, code: "missing_field" };
    const headSha = r["headSha"];
    if (typeof headSha !== "string" || !HEAD_SHA_RE.test(headSha)) return { ok: false, code: "invalid_field" };
    return { ok: true, value: { kind, attempt, ...echo, outcome, headSha, reason: null } };
  }
  if (outcome === "failed") {
    if (hasHeadSha) return { ok: false, code: "invalid_field" };
    let reason: CallbackReason | null = null;
    if (hasReason) {
      const rawReason = r["reason"];
      if (!isMember(CALLBACK_REASONS, rawReason)) return { ok: false, code: "invalid_field" };
      reason = rawReason;
    }
    return { ok: true, value: { kind, attempt, ...echo, outcome, headSha: null, reason } };
  }
  return { ok: false, code: "invalid_field" };
}

/** A parsed, verified purge `200` body. */
export interface PurgeReply {
  readonly tenantIdHash: string;
  readonly erasedOps: number;
  readonly workspacesDeleted: number;
}

/** The closed key set of a purge `200` body. */
export const PURGE_REPLY_KEYS = ["status", "opKey", "tenantIdHash", "erasedOps", "workspacesDeleted"] as const;

/**
 * Parses a verified purge `200` body (ADR-352 purge wire table): `status: 200`, `opKey`
 * `purge:<tenantIdHash>`, the echoed hash and non-negative integer counts. Only a verified,
 * parsed `200` counts as the runner's acknowledgement.
 *
 * @param json - The parsed body (`RunnerResponse.body`).
 * @param request - The hash the Worker asked the runner to purge.
 * @returns The counts, or a parse error code.
 */
export function parsePurgeReply(json: unknown, request: { readonly tenantIdHash: string }): ParseResult<PurgeReply> {
  const checked = checkRecordKeys(json, PURGE_REPLY_KEYS);
  if (!checked.ok) return checked;
  const r = checked.record;
  for (const key of PURGE_REPLY_KEYS) {
    if (!present(r, key)) return { ok: false, code: "missing_field" };
  }
  if (r["status"] !== 200) return { ok: false, code: "status_mismatch" };
  if (!SHA256_HEX_RE.test(request.tenantIdHash) || r["opKey"] !== `purge:${request.tenantIdHash}`) {
    return { ok: false, code: "op_key_mismatch" };
  }
  if (r["tenantIdHash"] !== request.tenantIdHash) return { ok: false, code: "echo_mismatch" };
  const erasedOps = r["erasedOps"];
  const workspacesDeleted = r["workspacesDeleted"];
  if (!isNonNegativeSafeInt(erasedOps) || !isNonNegativeSafeInt(workspacesDeleted)) {
    return { ok: false, code: "invalid_field" };
  }
  return { ok: true, value: { tenantIdHash: request.tenantIdHash, erasedOps, workspacesDeleted } };
}

// ---------------------------------------------------------------------------------------------
// Runner side: requests
// ---------------------------------------------------------------------------------------------

/** The header values a request body is bound to (`soleur-op-key`, `x-soleur-execution-epoch`). */
export interface BoundRequestHeaders {
  readonly opKey: string | null;
  readonly executionEpoch: string | null;
}

/** The dispatch fields the runner uses; other envelope keys are accepted and ignored (`repoId` is never stored). */
export interface DispatchRequest {
  readonly runId: string;
  readonly tenantId: string;
  readonly projectId: string;
  readonly stage: string;
  readonly stageAttempt: number;
  readonly executionEpoch: number;
  readonly opKey: string;
  readonly timeoutMs: number;
}

function bindHeaders(headers: BoundRequestHeaders, opKey: string, executionEpoch: number): boolean {
  if (headers.opKey === null || headers.opKey !== opKey) return false;
  if (headers.executionEpoch === null) return false;
  return parseStrictNonNegativeInt(headers.executionEpoch) === executionEpoch;
}

/**
 * Parses a `/v1/dispatch` envelope on the runner (decision-order step 1; any failure is the
 * unsigned `400 invalid_envelope`, decided before any write). Checks the closed
 * {@link ENVELOPE_KEYS} set, the required fields, `stageAttempt >= 1`, `executionEpoch >= 0`,
 * `timeoutMs >= RUNNER_MIN_TIMEOUT_MS`, the F21 identifier rules, and binds the
 * `soleur-op-key` and `x-soleur-execution-epoch` headers to the body. A `timeoutMs` above
 * {@link RUNNER_MAX_TIMEOUT_MS} still parses: the handler answers the signed
 * `400 stage_timeout_exceeds_runner_cap` after the `410` and `422` checks.
 *
 * @param json - The parsed body (`JSON.parse` of the verified raw bytes).
 * @param headers - The request's `soleur-op-key` and `x-soleur-execution-epoch` values.
 * @returns The dispatch fields, or a parse error code.
 */
export function parseDispatchRequest(json: unknown, headers: BoundRequestHeaders): ParseResult<DispatchRequest> {
  const checked = checkRecordKeys(json, ENVELOPE_KEYS);
  if (!checked.ok) return checked;
  const r = checked.record;
  for (const key of ["runId", "tenantId", "projectId", "stage", "stageAttempt", "executionEpoch", "opKey", "timeoutMs"]) {
    if (!present(r, key)) return { ok: false, code: "missing_field" };
  }
  const { runId, tenantId, projectId, stage, stageAttempt, executionEpoch, opKey, timeoutMs } = r;
  if (
    typeof runId !== "string" ||
    typeof tenantId !== "string" ||
    typeof projectId !== "string" ||
    typeof stage !== "string" ||
    typeof opKey !== "string"
  ) {
    return { ok: false, code: "invalid_field" };
  }
  if (!SEGMENT_ID_RE.test(tenantId)) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(stageAttempt) || stageAttempt < 1) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(executionEpoch)) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(timeoutMs) || timeoutMs < RUNNER_MIN_TIMEOUT_MS) return { ok: false, code: "invalid_field" };
  if (present(r, "repoId") && (typeof r["repoId"] !== "string" || !SEGMENT_ID_RE.test(r["repoId"]))) {
    return { ok: false, code: "invalid_field" };
  }
  // Callback-only keys share the closed set; on a dispatch they must still be well formed.
  if (present(r, "reason") && !isCallbackReason(r["reason"])) return { ok: false, code: "invalid_field" };
  for (const hashKey of ["tenantIdHash", "projectIdHash"]) {
    if (present(r, hashKey) && !isSha256Hex(r[hashKey])) return { ok: false, code: "invalid_field" };
  }
  const ids = validateWireIdentifiers({ opKey, runId, projectId, stage }, tenantId);
  if (!ids.ok) return { ok: false, code: ids.code };
  if (!bindHeaders(headers, opKey, executionEpoch)) return { ok: false, code: "header_mismatch" };
  return { ok: true, value: { runId, tenantId, projectId, stage, stageAttempt, executionEpoch, opKey, timeoutMs } };
}

/** The closed key set of a `/v1/reconcile` request body (`projectId` and `repoId` are accepted and ignored). */
export const RECONCILE_REQUEST_KEYS = [
  "runId",
  "tenantIdHash",
  "projectId",
  "repoId",
  "stage",
  "stageAttempt",
  "executionEpoch",
  "opKey",
] as const;

/** The reconcile fields the runner uses. */
export interface ReconcileRequest {
  readonly runId: string;
  readonly tenantIdHash: string;
  readonly stage: string;
  readonly stageAttempt: number;
  readonly executionEpoch: number;
  readonly opKey: string;
}

/**
 * Parses a `/v1/reconcile` body on the runner (T8: the tenant travels as `tenantIdHash`, never
 * raw). Checks {@link RECONCILE_REQUEST_KEYS}, the required fields, a 64-hex `tenantIdHash`,
 * the identifier grammars, and binds the `soleur-op-key` and `x-soleur-execution-epoch` headers.
 *
 * @param json - The parsed body.
 * @param headers - The request's `soleur-op-key` and `x-soleur-execution-epoch` values.
 * @returns The reconcile fields, or a parse error code.
 */
export function parseReconcileRequest(json: unknown, headers: BoundRequestHeaders): ParseResult<ReconcileRequest> {
  const checked = checkRecordKeys(json, RECONCILE_REQUEST_KEYS);
  if (!checked.ok) return checked;
  const r = checked.record;
  for (const key of ["runId", "tenantIdHash", "stage", "stageAttempt", "executionEpoch", "opKey"]) {
    if (!present(r, key)) return { ok: false, code: "missing_field" };
  }
  const { runId, tenantIdHash, stage, stageAttempt, executionEpoch, opKey } = r;
  if (typeof runId !== "string" || !SEGMENT_ID_RE.test(runId)) return { ok: false, code: "invalid_field" };
  if (typeof stage !== "string" || !SEGMENT_ID_RE.test(stage)) return { ok: false, code: "invalid_field" };
  if (typeof opKey !== "string" || !OP_KEY_RE.test(opKey)) return { ok: false, code: "invalid_field" };
  if (typeof tenantIdHash !== "string" || !SHA256_HEX_RE.test(tenantIdHash)) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(stageAttempt) || stageAttempt < 1) return { ok: false, code: "invalid_field" };
  if (!isNonNegativeSafeInt(executionEpoch)) return { ok: false, code: "invalid_field" };
  for (const optional of ["projectId", "repoId"]) {
    if (present(r, optional)) {
      const value = r[optional];
      if (typeof value !== "string" || !SEGMENT_ID_RE.test(value)) return { ok: false, code: "invalid_field" };
    }
  }
  if (!bindHeaders(headers, opKey, executionEpoch)) return { ok: false, code: "header_mismatch" };
  return { ok: true, value: { runId, tenantIdHash, stage, stageAttempt, executionEpoch, opKey } };
}

/**
 * Parses a `/v1/purge` body on the runner: exactly `{ tenantIdHash }` with 64 lowercase hex
 * characters. The purge canonical input uses opKey {@link purgeOpKey} and epoch
 * {@link PURGE_EXECUTION_EPOCH}.
 *
 * @param json - The parsed body.
 * @returns The hash, or a parse error code.
 */
export function parsePurgeRequest(json: unknown): ParseResult<{ readonly tenantIdHash: string }> {
  const checked = checkRecordKeys(json, ["tenantIdHash"]);
  if (!checked.ok) return checked;
  if (!present(checked.record, "tenantIdHash")) return { ok: false, code: "missing_field" };
  const tenantIdHash = checked.record["tenantIdHash"];
  if (typeof tenantIdHash !== "string" || !SHA256_HEX_RE.test(tenantIdHash)) return { ok: false, code: "invalid_field" };
  return { ok: true, value: { tenantIdHash } };
}
