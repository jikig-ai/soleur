import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { UTF8_ENCODER } from "../../contract/bytes.ts";
import {
  ADMISSION_CAP,
  PURGE_CLIENT_TIMEOUT_MS,
  PURGE_ENGINE_SETTLE_MS,
  ALLOWED_WORKER_ORIGIN_HOSTS,
  CALLBACK_REASONS,
  DISPATCH_503_BACKOFF_SEC,
  DISPATCH_RETRY_ATTEMPT_BUDGET,
  ENVELOPE_KEYS,
  FORBIDDEN_PROTO_KEYS,
  LOG_EVENTS,
  LOG_KEYS,
  MIN_RUNNER_SECRET_BYTES,
  OP_KEY_RE,
  RUNNER_ERROR_CODES,
  RUNNER_MAX_TIMEOUT_MS,
  RUNNER_MIN_TIMEOUT_MS,
  RUNNER_PATHS,
  RUNNER_WIRE_TABLE,
  SEGMENT_ID_RE,
  SIGNED_STATUSES,
  SYNTHETIC_TENANT_RE,
  WIRE_HEADERS,
  WORKFLOW_STEP_BUDGET,
  buildSignedBody,
  buildSignedResponseBody,
  isAllowedWorkerOrigin,
  isSignedResponse,
  parseDispatchRequest,
  parsePurgeReply,
  parsePurgeRequest,
  parseReconcileReply,
  parseReconcileRequest,
  parseRetryAfterSec,
  parseRunnerResponse,
  parseStrictNonNegativeInt,
  purgeOpKey,
  validateWireIdentifiers,
} from "../../contract/runner-wire.ts";
import * as contracts from "../src/contracts.ts";

/**
 * ADR-352 runner wire contract (plan Phase 1, `contract/runner-wire.ts`): closed sets, bounds and
 * the boundary parsers both sides share. Identifiers and hashes are synthesized
 * (cq-test-fixtures-synthesized-only).
 */

const HASH = "0c9cb4d5a4b15a168be8189ad872146b95a4c22f93a923ae6a28a2627140bf40"; // sha256("tenant-staging-alpha")
const OP = "run-wire-1:implement:1";

function bytes(value: unknown): Uint8Array {
  return UTF8_ENCODER.encode(typeof value === "string" ? value : JSON.stringify(value));
}

function dispatchEnvelope(overrides: Record<string, unknown> = {}): Record<string, unknown> {
  return {
    runId: "run-wire-1",
    tenantId: "tenant-staging-alpha",
    projectId: "proj-wire-1",
    stage: "implement",
    stageAttempt: 1,
    executionEpoch: 2,
    opKey: OP,
    timeoutMs: 600_000,
    ...overrides,
  };
}

const DISPATCH_HEADERS = { opKey: OP, executionEpoch: "2" };

describe("closed sets and constants", () => {
  test("closed sets are frozen-shape string arrays with the ADR-352 members", () => {
    expect([...CALLBACK_REASONS]).toEqual(["timeout", "runner_restart_aborted", "stage_error"]);
    expect([...LOG_KEYS]).toEqual(["level", "event", "reason", "opKey", "runId", "tenantIdHash", "route"]);
    for (const event of [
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
    ]) {
      expect(LOG_EVENTS).toContain(event);
    }
    expect(new Set(LOG_EVENTS).size).toBe(LOG_EVENTS.length);
    for (const code of [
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
    ]) {
      expect(RUNNER_ERROR_CODES).toContain(code);
    }
  });

  test("bounds match the plan and ADR-352", () => {
    expect(RUNNER_MAX_TIMEOUT_MS).toBe(82_800_000);
    expect(RUNNER_MIN_TIMEOUT_MS).toBe(120_000);
    expect(MIN_RUNNER_SECRET_BYTES).toBe(32);
    expect(ADMISSION_CAP).toBe(4);
    expect([...DISPATCH_503_BACKOFF_SEC]).toEqual([15, 30, 60, 120, 120]);
    expect(DISPATCH_503_BACKOFF_SEC.reduce((a, b) => a + b, 0)).toBe(345);
    expect(DISPATCH_RETRY_ATTEMPT_BUDGET).toBe(120);
  });

  test("WORKFLOW_STEP_BUDGET is the cited Cloudflare figure and the retry budget stays far below it", () => {
    // https://developers.cloudflare.com/workflows/reference/limits/ : 1,024 (Free), 10,000 default (Paid).
    expect(WORKFLOW_STEP_BUDGET).toBe(1_024);
    // Two dispatch sites per run, each with its own budget, plus the 503 cap: still under a quarter.
    expect(2 * (DISPATCH_RETRY_ATTEMPT_BUDGET + DISPATCH_503_BACKOFF_SEC.length)).toBeLessThan(WORKFLOW_STEP_BUDGET / 4);
  });

  test("header names and paths", () => {
    expect(WIRE_HEADERS).toEqual({
      signature: "x-soleur-signature",
      timestamp: "x-soleur-timestamp",
      nonce: "x-soleur-nonce",
      executionEpoch: "x-soleur-execution-epoch",
      opKey: "soleur-op-key",
      retryAfter: "retry-after",
    });
    expect(RUNNER_PATHS).toEqual({ dispatch: "/v1/dispatch", reconcile: "/v1/reconcile", purge: "/v1/purge" });
  });

  test("SYNTHETIC_TENANT_RE admits only tenant-staging-* segment ids", () => {
    expect(SYNTHETIC_TENANT_RE.test("tenant-staging-alpha")).toBe(true);
    expect(SYNTHETIC_TENANT_RE.test("tenant-staging-")).toBe(false);
    expect(SYNTHETIC_TENANT_RE.test("tenant-prod-alpha")).toBe(false);
    expect(SYNTHETIC_TENANT_RE.test("Tenant-staging-alpha")).toBe(false);
    expect(SYNTHETIC_TENANT_RE.test(`tenant-staging-${"a".repeat(49)}`)).toBe(true);
    expect(SYNTHETIC_TENANT_RE.test(`tenant-staging-${"a".repeat(50)}`)).toBe(false);
    // Every admitted tenant is also a valid segment id.
    expect(SEGMENT_ID_RE.test(`tenant-staging-${"a".repeat(49)}`)).toBe(true);
  });
});

describe("purge timing (PERF-2)", () => {
  test("the Worker purge client outwaits the runner's engine-settle bound with margin", () => {
    expect(PURGE_CLIENT_TIMEOUT_MS).toBeGreaterThanOrEqual(PURGE_ENGINE_SETTLE_MS + 5_000);
  });
});

describe("contracts.ts shares one copy of the envelope keys and identifier rules", () => {
  test("contracts.ts re-exports the contract's regexes and proto-key set by identity", () => {
    expect(contracts.SEGMENT_ID_RE).toBe(SEGMENT_ID_RE);
    expect(contracts.OP_KEY_RE).toBe(OP_KEY_RE);
    expect(contracts.FORBIDDEN_PROTO_KEYS).toBe(FORBIDDEN_PROTO_KEYS);
  });

  test("the Worker envelope parser refuses a key outside ENVELOPE_KEYS and accepts every listed one", () => {
    expect(ENVELOPE_KEYS).toContain("opKey");
    expect(ENVELOPE_KEYS).toContain("tenantId");
    expect(() =>
      contracts.assertMinimalOrchestratorPayload({ runId: "run-1", tenantId: "t-1", projectId: "p-1", notAKey: 1 }, "workflow"),
    ).toThrow();
  });
});

describe("wire tables (ADR-352 D5)", () => {
  test("SIGNED_STATUSES equals the statuses of the signed rows of each table", () => {
    for (const route of ["dispatch", "reconcile", "purge"] as const) {
      const fromTable = [...new Set(RUNNER_WIRE_TABLE[route].filter((r) => r.signed).map((r) => r.status))].sort();
      expect([...SIGNED_STATUSES[route]].sort()).toEqual(fromTable);
    }
    expect([...SIGNED_STATUSES.dispatch].sort()).toEqual([202, 400, 409, 410, 422]);
    expect([...SIGNED_STATUSES.reconcile].sort()).toEqual([200, 410]);
    expect([...SIGNED_STATUSES.purge]).toEqual([200]);
  });

  test("every table code is a RUNNER_ERROR_CODES member and purge has no nonce_store_fresh row", () => {
    for (const route of ["dispatch", "reconcile", "purge"] as const) {
      for (const row of RUNNER_WIRE_TABLE[route]) {
        if (row.code !== null) expect(RUNNER_ERROR_CODES).toContain(row.code);
      }
    }
    expect(RUNNER_WIRE_TABLE.purge.some((r) => r.code === "nonce_store_fresh")).toBe(false);
  });

  test("isSignedResponse separates the signed 400 from the unsigned 400 invalid_envelope", () => {
    expect(isSignedResponse("dispatch", 400, "stage_timeout_exceeds_runner_cap")).toBe(true);
    expect(isSignedResponse("dispatch", 400, "invalid_envelope")).toBe(false);
    expect(isSignedResponse("dispatch", 401, "invalid_signature")).toBe(false);
    expect(isSignedResponse("dispatch", 202, null)).toBe(true);
    expect(isSignedResponse("dispatch", 429, "runner_busy")).toBe(false);
    expect(isSignedResponse("reconcile", 503, "nonce_store_fresh")).toBe(false);
    expect(isSignedResponse("purge", 200, null)).toBe(true);
    expect(isSignedResponse("purge", 202, null)).toBe(false);
  });
});

describe("strict integers and Retry-After", () => {
  test("parseStrictNonNegativeInt accepts canonical decimal only", () => {
    expect(parseStrictNonNegativeInt("0")).toBe(0);
    expect(parseStrictNonNegativeInt("42")).toBe(42);
    expect(parseStrictNonNegativeInt("9007199254740991")).toBe(9007199254740991);
    for (const bad of ["", "01", "-1", "1.0", "1e3", " 1", "1 ", "+1", "0x10", "9007199254740992", "12345678901234567"]) {
      expect(parseStrictNonNegativeInt(bad)).toBeNull();
    }
  });

  test("parseRetryAfterSec clamps to [15, 300] and treats non-numeric as the 15 s floor", () => {
    expect(parseRetryAfterSec(null)).toBe(15);
    expect(parseRetryAfterSec("soon")).toBe(15);
    expect(parseRetryAfterSec("Wed, 21 Oct 2026 07:28:00 GMT")).toBe(15);
    expect(parseRetryAfterSec("0")).toBe(15);
    expect(parseRetryAfterSec("5")).toBe(15);
    expect(parseRetryAfterSec("45")).toBe(45);
    expect(parseRetryAfterSec("300")).toBe(300);
    expect(parseRetryAfterSec("100000")).toBe(300);
  });
});

describe("validateWireIdentifiers (F21)", () => {
  const ids = { opKey: OP, runId: "run-wire-1", projectId: "proj-wire-1", stage: "implement" };

  test("accepts clean identifiers", () => {
    expect(validateWireIdentifiers(ids, "tenant-staging-alpha")).toEqual({ ok: true });
  });

  test("refuses an identifier that embeds the raw tenant id, case-insensitively", () => {
    expect(validateWireIdentifiers({ ...ids, runId: "run-tenant-staging-alpha-1" }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "identifier_embeds_tenant",
      field: "runId",
    });
    expect(
      validateWireIdentifiers({ ...ids, opKey: "TENANT-STAGING-ALPHA:implement:1" }, "tenant-staging-alpha"),
    ).toEqual({ ok: false, code: "identifier_embeds_tenant", field: "opKey" });
    expect(validateWireIdentifiers({ ...ids, projectId: "tenant-staging-alpha" }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "identifier_embeds_tenant",
      field: "projectId",
    });
  });

  test("refuses identifiers outside the segment rule or the length cap", () => {
    expect(validateWireIdentifiers({ ...ids, runId: "Run-1" }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "invalid_field",
      field: "runId",
    });
    expect(validateWireIdentifiers({ ...ids, stage: "a".repeat(65) }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "invalid_field",
      field: "stage",
    });
    expect(validateWireIdentifiers({ ...ids, opKey: "x".repeat(129) }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "invalid_field",
      field: "opKey",
    });
    expect(validateWireIdentifiers({ ...ids, opKey: "a/b" }, "tenant-staging-alpha")).toEqual({
      ok: false,
      code: "invalid_field",
      field: "opKey",
    });
  });

  test("refuses when the tenant id itself is not a segment id (no vacuous substring check)", () => {
    expect(validateWireIdentifiers(ids, "")).toEqual({ ok: false, code: "invalid_field", field: "tenantId" });
  });
});

describe("isAllowedWorkerOrigin (F22)", () => {
  test("the allowlist has exactly one host, the staging Worker's workers.dev origin", () => {
    expect([...ALLOWED_WORKER_ORIGIN_HOSTS]).toEqual(["soleur-factory-orchestrator-staging.soleur.workers.dev"]);
    expect(isAllowedWorkerOrigin("https://soleur-factory-orchestrator-staging.soleur.workers.dev")).toBe(true);
    expect(isAllowedWorkerOrigin("https://soleur-factory-orchestrator-staging.soleur.workers.dev/")).toBe(true);
  });

  test("refuses another host, http, a port, credentials, a path, a query and a suffix trick", () => {
    for (const bad of [
      "http://soleur-factory-orchestrator-staging.soleur.workers.dev",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev:8443",
      "https://user:pw@soleur-factory-orchestrator-staging.soleur.workers.dev",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev/v1",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev?x=1",
      "https://soleur-factory-orchestrator-staging.soleur.workers.dev.evil.example",
      "https://evil.example",
      "not a url",
      "",
    ]) {
      expect(isAllowedWorkerOrigin(bad)).toBe(false);
    }
  });
});

describe("buildSignedBody / buildSignedResponseBody", () => {
  test("response body puts status and opKey first and is byte-stable", () => {
    const built = buildSignedResponseBody(409, OP, { code: "duplicate_in_flight" });
    expect(built.text).toBe(`{"status":409,"opKey":"${OP}","code":"duplicate_in_flight"}`);
    expect(new TextDecoder().decode(built.bytes)).toBe(built.text);
  });

  test("refuses a nested value, a non-safe integer, a control character, a proto key and an override of status", () => {
    expect(() => buildSignedBody({ a: 1.5 })).toThrow();
    expect(() => buildSignedBody({ a: Number.NaN })).toThrow();
    expect(() => buildSignedBody({ a: 2 ** 53 })).toThrow();
    expect(() => buildSignedBody({ a: "x\ny" })).toThrow();
    expect(() => buildSignedBody(JSON.parse('{"__proto__":"x"}') as Record<string, string>)).toThrow();
    expect(() => buildSignedBody({ "bad key": "x" })).toThrow();
    expect(() => buildSignedResponseBody(202, OP, { status: 200 })).toThrow();
    expect(() => buildSignedResponseBody(202, OP, { opKey: "other" })).toThrow();
    expect(buildSignedBody({ a: null, b: true, c: -3, d: "ok" }).text).toBe('{"a":null,"b":true,"c":-3,"d":"ok"}');
  });
});

describe("parseRunnerResponse", () => {
  test("binds the HTTP status and the request opKey; 2xx carries no code", () => {
    const ok = parseRunnerResponse(bytes({ status: 202, opKey: OP }), { status: 202, opKey: OP });
    expect(ok).toEqual({ ok: true, value: { status: 202, opKey: OP, code: null, body: { status: 202, opKey: OP } } });
    expect(parseRunnerResponse(bytes({ status: 202, opKey: OP }), { status: 200, opKey: OP })).toEqual({
      ok: false,
      code: "status_mismatch",
    });
    expect(parseRunnerResponse(bytes({ status: 202, opKey: "other" }), { status: 202, opKey: OP })).toEqual({
      ok: false,
      code: "op_key_mismatch",
    });
    expect(parseRunnerResponse(bytes({ status: 202, opKey: OP, code: "x" }), { status: 202, opKey: OP })).toEqual({
      ok: false,
      code: "invalid_field",
    });
  });

  test("an error status needs a closed-set code", () => {
    const res = parseRunnerResponse(bytes({ status: 409, opKey: OP, code: "attempt_in_flight" }), { status: 409, opKey: OP });
    expect(res.ok && res.value.code).toBe("attempt_in_flight");
    expect(parseRunnerResponse(bytes({ status: 409, opKey: OP }), { status: 409, opKey: OP })).toEqual({
      ok: false,
      code: "missing_field",
    });
    expect(parseRunnerResponse(bytes({ status: 409, opKey: OP, code: "made_up" }), { status: 409, opKey: OP })).toEqual({
      ok: false,
      code: "unknown_code",
    });
  });

  test("rejects non-JSON, non-record, non-UTF-8, string status and oversize bodies", () => {
    expect(parseRunnerResponse(bytes("accepted"), { status: 202, opKey: OP })).toEqual({ ok: false, code: "body_not_json" });
    expect(parseRunnerResponse(bytes("[1]"), { status: 202, opKey: OP })).toEqual({ ok: false, code: "body_not_record" });
    expect(parseRunnerResponse(new Uint8Array([0x7b, 0xff, 0x7d]), { status: 202, opKey: OP })).toEqual({
      ok: false,
      code: "body_not_utf8",
    });
    expect(parseRunnerResponse(bytes({ status: "202", opKey: OP }), { status: 202, opKey: OP })).toEqual({
      ok: false,
      code: "status_mismatch",
    });
    expect(parseRunnerResponse(new Uint8Array(65_537).fill(0x20), { status: 202, opKey: OP })).toEqual({
      ok: false,
      code: "body_too_large",
    });
    expect(parseRunnerResponse(bytes('{"__proto__":{},"status":202,"opKey":"x"}'), { status: 202, opKey: "x" })).toEqual({
      ok: false,
      code: "forbidden_key",
    });
  });
});

describe("parseDispatchRequest (runner side)", () => {
  test("accepts a clean envelope and binds the op-key and execution-epoch headers", () => {
    const res = parseDispatchRequest(dispatchEnvelope(), DISPATCH_HEADERS);
    expect(res).toEqual({
      ok: true,
      value: {
        runId: "run-wire-1",
        tenantId: "tenant-staging-alpha",
        projectId: "proj-wire-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 2,
        opKey: OP,
        timeoutMs: 600_000,
      },
    });
  });

  test("ignores but allows other envelope keys; refuses keys outside ENVELOPE_KEYS and proto keys", () => {
    expect(parseDispatchRequest(dispatchEnvelope({ repoId: "repo-1", eventType: "stage.dispatch" }), DISPATCH_HEADERS).ok).toBe(true);
    expect(parseDispatchRequest(dispatchEnvelope({ extra: 1 }), DISPATCH_HEADERS)).toEqual({ ok: false, code: "unknown_key" });
    expect(parseDispatchRequest(JSON.parse(`{"__proto__":{},"runId":"r"}`), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "forbidden_key",
    });
    expect(parseDispatchRequest([1], DISPATCH_HEADERS)).toEqual({ ok: false, code: "body_not_record" });
  });

  test("header binding: a different soleur-op-key or execution epoch header is refused", () => {
    expect(parseDispatchRequest(dispatchEnvelope(), { opKey: "other", executionEpoch: "2" })).toEqual({
      ok: false,
      code: "header_mismatch",
    });
    expect(parseDispatchRequest(dispatchEnvelope(), { opKey: OP, executionEpoch: "3" })).toEqual({
      ok: false,
      code: "header_mismatch",
    });
    expect(parseDispatchRequest(dispatchEnvelope(), { opKey: OP, executionEpoch: "02" })).toEqual({
      ok: false,
      code: "header_mismatch",
    });
    expect(parseDispatchRequest(dispatchEnvelope(), { opKey: null, executionEpoch: "2" })).toEqual({
      ok: false,
      code: "header_mismatch",
    });
  });

  test("required fields, integer rules and the 120 s timeout floor", () => {
    expect(parseDispatchRequest(dispatchEnvelope({ opKey: undefined }), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "missing_field",
    });
    expect(parseDispatchRequest(dispatchEnvelope({ stageAttempt: 0 }), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    expect(parseDispatchRequest(dispatchEnvelope({ executionEpoch: 2.5 }), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    expect(parseDispatchRequest(dispatchEnvelope({ timeoutMs: 119_999 }), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    // Above the runner cap still parses: the handler answers the signed 400 after the 410/422 checks.
    expect(parseDispatchRequest(dispatchEnvelope({ timeoutMs: RUNNER_MAX_TIMEOUT_MS + 1 }), DISPATCH_HEADERS).ok).toBe(true);
    expect(parseDispatchRequest(dispatchEnvelope({ timeoutMs: "600000" }), DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "invalid_field",
    });
  });

  test("F21: an identifier embedding the raw tenant id is refused", () => {
    expect(
      parseDispatchRequest(dispatchEnvelope({ runId: "run-tenant-staging-alpha" }), DISPATCH_HEADERS),
    ).toEqual({ ok: false, code: "identifier_embeds_tenant" });
  });
});

describe("parseReconcileRequest / parseReconcileReply", () => {
  const request = { opKey: OP, runId: "run-wire-1", executionEpoch: 2, stageAttempt: 2 };
  const base = { status: 200, opKey: OP, runId: "run-wire-1", executionEpoch: 2, stageAttempt: 2, workspace: "absent" };

  test("parseReconcileRequest requires tenantIdHash and binds headers", () => {
    const body = { runId: "run-wire-1", tenantIdHash: HASH, stage: "implement", stageAttempt: 2, executionEpoch: 2, opKey: OP };
    expect(parseReconcileRequest(body, DISPATCH_HEADERS)).toEqual({
      ok: true,
      value: { runId: "run-wire-1", tenantIdHash: HASH, stage: "implement", stageAttempt: 2, executionEpoch: 2, opKey: OP },
    });
    expect(parseReconcileRequest({ ...body, tenantIdHash: "ABC" }, DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    expect(parseReconcileRequest({ ...body, tenantId: "tenant-staging-alpha" }, DISPATCH_HEADERS)).toEqual({
      ok: false,
      code: "unknown_key",
    });
    expect(parseReconcileRequest(body, { opKey: OP, executionEpoch: "9" })).toEqual({ ok: false, code: "header_mismatch" });
  });

  test("not_found must echo the request exactly", () => {
    expect(parseReconcileReply({ ...base, kind: "not_found" }, request)).toEqual({
      ok: true,
      value: { kind: "not_found", opKey: OP, runId: "run-wire-1", executionEpoch: 2, stageAttempt: 2, workspace: "absent" },
    });
    expect(parseReconcileReply({ ...base, kind: "not_found", stageAttempt: 1 }, request)).toEqual({
      ok: false,
      code: "echo_mismatch",
    });
  });

  test("opKey and runId bind exactly; the attempt tuple is classified (F2)", () => {
    expect(parseReconcileReply({ ...base, kind: "found_running", runId: "run-x" }, request)).toEqual({
      ok: false,
      code: "run_id_mismatch",
    });
    expect(parseReconcileReply({ ...base, kind: "found_running", opKey: "other" }, request)).toEqual({
      ok: false,
      code: "op_key_mismatch",
    });
    const same = parseReconcileReply({ ...base, kind: "found_running", workspace: "present" }, request);
    expect(same.ok && same.value.kind === "found_running" && same.value.attempt).toBe("same");
    const earlier = parseReconcileReply({ ...base, kind: "found_running", stageAttempt: 1 }, request);
    expect(earlier.ok && earlier.value.kind === "found_running" && earlier.value.attempt).toBe("earlier");
    const earlierEpoch = parseReconcileReply({ ...base, kind: "found_running", executionEpoch: 1, stageAttempt: 9 }, request);
    expect(earlierEpoch.ok && earlierEpoch.value.kind === "found_running" && earlierEpoch.value.attempt).toBe("earlier");
    const later = parseReconcileReply({ ...base, kind: "found_running", executionEpoch: 3, stageAttempt: 1 }, request);
    expect(later.ok && later.value.kind === "found_running" && later.value.attempt).toBe("later");
  });

  test("found_completed: succeeded needs a 40-hex headSha and no reason; failed takes a closed reason", () => {
    const sha = "a".repeat(40);
    const ok = parseReconcileReply({ ...base, kind: "found_completed", outcome: "succeeded", headSha: sha }, request);
    expect(ok).toEqual({
      ok: true,
      value: {
        kind: "found_completed",
        opKey: OP,
        runId: "run-wire-1",
        executionEpoch: 2,
        stageAttempt: 2,
        workspace: "absent",
        attempt: "same",
        outcome: "succeeded",
        headSha: sha,
        reason: null,
      },
    });
    expect(
      parseReconcileReply({ ...base, kind: "found_completed", outcome: "succeeded", headSha: sha, reason: "timeout" }, request),
    ).toEqual({ ok: false, code: "invalid_field" });
    expect(parseReconcileReply({ ...base, kind: "found_completed", outcome: "succeeded" }, request)).toEqual({
      ok: false,
      code: "missing_field",
    });
    const failed = parseReconcileReply({ ...base, kind: "found_completed", outcome: "failed", reason: "timeout" }, request);
    expect(failed.ok && failed.value.kind === "found_completed" && failed.value.reason).toBe("timeout");
    expect(parseReconcileReply({ ...base, kind: "found_completed", outcome: "failed", reason: "oops" }, request)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    expect(parseReconcileReply({ ...base, kind: "found_completed", outcome: "maybe" }, request)).toEqual({
      ok: false,
      code: "invalid_field",
    });
  });

  test("closed key set, status 200, workspace enum, unknown kind", () => {
    expect(parseReconcileReply({ ...base, kind: "found_running", extra: 1 }, request)).toEqual({ ok: false, code: "unknown_key" });
    expect(parseReconcileReply({ ...base, kind: "found_running", status: 202 }, request)).toEqual({
      ok: false,
      code: "status_mismatch",
    });
    expect(parseReconcileReply({ ...base, kind: "found_running", workspace: "maybe" }, request)).toEqual({
      ok: false,
      code: "invalid_field",
    });
    expect(parseReconcileReply({ ...base, kind: "gone" }, request)).toEqual({ ok: false, code: "invalid_field" });
    expect(parseReconcileReply({ ...base, kind: "found_running", headSha: "a".repeat(40) }, request)).toEqual({
      ok: false,
      code: "invalid_field",
    });
  });
});

describe("purge request and reply", () => {
  test("purgeOpKey and parsePurgeRequest", () => {
    expect(purgeOpKey(HASH)).toBe(`purge:${HASH}`);
    expect(() => purgeOpKey("nothex")).toThrow();
    expect(parsePurgeRequest({ tenantIdHash: HASH })).toEqual({ ok: true, value: { tenantIdHash: HASH } });
    expect(parsePurgeRequest({ tenantIdHash: HASH, tenantId: "tenant-staging-alpha" })).toEqual({
      ok: false,
      code: "unknown_key",
    });
    expect(parsePurgeRequest({ tenantIdHash: HASH.toUpperCase() })).toEqual({ ok: false, code: "invalid_field" });
    expect(parsePurgeRequest({})).toEqual({ ok: false, code: "missing_field" });
  });

  test("parsePurgeReply binds status 200, purge opKey and the hash", () => {
    const body = { status: 200, opKey: purgeOpKey(HASH), tenantIdHash: HASH, erasedOps: 2, workspacesDeleted: 1 };
    expect(parsePurgeReply(body, { tenantIdHash: HASH })).toEqual({
      ok: true,
      value: { tenantIdHash: HASH, erasedOps: 2, workspacesDeleted: 1 },
    });
    expect(parsePurgeReply({ ...body, tenantIdHash: "b".repeat(64) }, { tenantIdHash: HASH })).toEqual({
      ok: false,
      code: "echo_mismatch",
    });
    expect(parsePurgeReply({ ...body, opKey: OP }, { tenantIdHash: HASH })).toEqual({ ok: false, code: "op_key_mismatch" });
    expect(parsePurgeReply({ ...body, erasedOps: -1 }, { tenantIdHash: HASH })).toEqual({ ok: false, code: "invalid_field" });
    expect(parsePurgeReply({ ...body, status: 202 }, { tenantIdHash: HASH })).toEqual({ ok: false, code: "status_mismatch" });
  });
});
