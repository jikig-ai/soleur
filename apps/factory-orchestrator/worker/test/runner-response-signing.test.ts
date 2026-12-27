import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import { dispatchStageOverTunnel, type DispatchOutcome } from "../src/workflow.ts";
import { createDispatchSinkHandler } from "../src/dispatch-sink.ts";
import { createRunnerPurgeClient } from "../src/runner-tunnel-bridge.ts";
import { tenantIdHash } from "../../contract/canonical-hmac.ts";
import { purgeOpKey } from "../../contract/runner-wire.ts";
import {
  FakeClock,
  InMemoryTelemetrySink,
  requestHeaderMap,
  signedRunnerResponse,
  type SignableRequest,
} from "./helpers.ts";

/**
 * ADR-352 D5 / T5: every runner answer the wire table marks signed is verified over its raw
 * bytes against the Worker's own request (method, path, nonce, opKey, epoch) before any field
 * is trusted. A missing or invalid signature on a signed status is `response_signature_invalid`
 * (dispatch), `reconcile_response_signature_invalid` (reconcile, see runner-tunnel-bridge.test.ts)
 * or an unacknowledged purge; unsigned 400 and 401 never raise the signature alert.
 */

const SECRET = ["synthetic", "runner-dispatch-hmac", "0801", "c".repeat(12)].join("-");
const OTHER_SECRET = ["synthetic", "other-hmac", "0802", "d".repeat(12)].join("-");
const DISPATCH_URL = "https://factory-runner-staging.soleur.ai/v1/dispatch";
const OP_KEY = "run-sig-001:implement:1:2";
const PAYLOAD = {
  runId: "run-sig-001",
  tenantId: "tenant-sig",
  projectId: "proj-sig",
  stage: "implement",
  stageAttempt: 1,
  executionEpoch: 2,
  opKey: OP_KEY,
  timeoutMs: 600_000,
};

type Answer = (req: SignableRequest) => Response | Promise<Response>;

async function dispatchWith(answer: Answer, clock = new FakeClock()): Promise<{ outcome: DispatchOutcome; telemetry: InMemoryTelemetrySink }> {
  const telemetry = new InMemoryTelemetrySink();
  const outcome = await dispatchStageOverTunnel({
    fetcher: {
      async fetch(input, init) {
        const req = typeof input === "string" ? new Request(input, init) : input;
        return answer({ url: req.url, headers: requestHeaderMap(req) });
      },
    },
    dispatchUrl: DISPATCH_URL,
    accessClientId: "id",
    accessClientSecret: "secret",
    hmacSecret: SECRET,
    nonce: "nonce-sig-001",
    nowMs: clock.nowMs(),
    payload: PAYLOAD,
    telemetry,
    mode: "hetzner_tunnel",
  });
  return { outcome, telemetry };
}

const signed = (status: number, fields: Record<string, unknown> = {}, secret = SECRET, extra: { timestampSec?: string } = {}): Answer =>
  (req) => signedRunnerResponse({ request: req, secret, status, fields, ...extra });

describe("T5 dispatch: signed statuses are verified against the request", () => {
  test("a signed 202 bound to this request is accepted", async () => {
    expect((await dispatchWith(signed(202))).outcome).toEqual({ kind: "accepted", status: 202 });
  });

  for (const [label, answer] of [
    ["unsigned 202", (() => new Response(JSON.stringify({ status: 202, opKey: OP_KEY }), { status: 202 })) as Answer],
    ["202 signed with another secret", signed(202, {}, OTHER_SECRET)],
    ["signed 202 whose body status is 200", signed(202, { status: 200 })],
    ["signed 202 whose body opKey is another attempt's", signed(202, { opKey: "run-sig-001:implement:2:2" })],
    ["signed 202 with a timestamp 301 s old", signed(202, {}, SECRET, { timestampSec: String(Math.floor(new FakeClock().nowMs() / 1000) - 301) })],
    ["signed 202 carrying a code", signed(202, { code: "tenant_erased" })],
  ] as const) {
    test(`${label} -> response_signature_invalid or unexpected, never accepted`, async () => {
      const { outcome, telemetry } = await dispatchWith(answer);
      expect(outcome.kind).not.toBe("accepted");
      if (label !== "signed 202 carrying a code") {
        expect(outcome.kind).toBe("response_signature_invalid");
        const evt = telemetry.events.find((e) => e.event === "dispatch_response_signature_invalid");
        expect(evt?.level).toBe("error");
        expect(evt?.extra).toEqual({ status: 202 });
      }
    });
  }

  for (const [status, code, kind] of [
    [409, "duplicate_in_flight", "duplicate_in_flight"],
    [409, "stale_execution_epoch", "stale_epoch_rejected"],
    [409, "attempt_in_flight", "attempt_in_flight"],
    [410, "tenant_erased", "runner_claimed_tenant_erased"],
    [422, "tenant_not_admitted", "tenant_not_admitted"],
    [400, "stage_timeout_exceeds_runner_cap", "stage_timeout_exceeds_runner_cap"],
  ] as const) {
    test(`signed ${status} ${code} -> ${kind}; the same body unsigned -> response_signature_invalid`, async () => {
      expect((await dispatchWith(signed(status, { code }))).outcome.kind).toBe(kind);
      const unsigned = await dispatchWith(() => new Response(JSON.stringify({ status, opKey: OP_KEY, code }), { status }));
      expect(unsigned.outcome.kind).toBe(status === 400 ? "unexpected_status" : "response_signature_invalid");
    });
  }

  test("unsigned 400 invalid_envelope -> unexpected_status, unsigned 401 -> auth_rejected; no signature alert", async () => {
    const bad400 = await dispatchWith(() => new Response(JSON.stringify({ code: "invalid_envelope" }), { status: 400 }));
    expect(bad400.outcome).toEqual({ kind: "unexpected_status", status: 400 });
    const bad401 = await dispatchWith(() => new Response(JSON.stringify({ code: "invalid_signature" }), { status: 401 }));
    expect(bad401.outcome).toEqual({ kind: "auth_rejected", status: 401 });
    for (const run of [bad400, bad401]) {
      expect(run.telemetry.events.some((e) => e.event === "dispatch_response_signature_invalid")).toBe(false);
    }
  });

  test("a signed 400 whose code is the unsigned invalid_envelope is not trusted as a runner cap refusal", async () => {
    expect((await dispatchWith(signed(400, { code: "invalid_envelope" }))).outcome).toEqual({ kind: "unexpected_status", status: 400 });
  });
});

describe("T5 staging sink: the sink signs its 202 with the dispatch secret", () => {
  test("dispatchStageOverTunnel -> createDispatchSinkHandler verifies the signed 202 and refuses a tampered one", async () => {
    const clock = new FakeClock("2026-12-20T12:00:00.000Z");
    const header = Buffer.from(JSON.stringify({ alg: "RS256", kid: "kid-synthetic-0001", typ: "JWT" })).toString("base64url");
    const claims = Buffer.from(
      JSON.stringify({ aud: ["aud-synthetic"], exp: Math.floor(clock.nowMs() / 1000) + 600 }),
    ).toString("base64url");
    const jwt = `${header}.${claims}.${"s".repeat(64)}`;
    const sink = createDispatchSinkHandler({
      DISPATCH_ORIGIN: "https://dispatch-staging.soleur.ai",
      ACCESS_AUD: "aud-synthetic",
      FACTORY_DISPATCH_HMAC_SECRET: SECRET,
      telemetry: new InMemoryTelemetrySink(),
      nowMs: () => clock.nowMs(),
    });
    const payload = { ...PAYLOAD, tenantId: "tenant-staging-synthetic" };
    const run = (tamper: boolean) =>
      dispatchStageOverTunnel({
        fetcher: {
          async fetch(input, init) {
            const req = new Request(input, init);
            req.headers.set("cf-access-jwt-assertion", jwt);
            const res = await sink.fetch(req);
            if (!tamper) return res;
            const body = (await res.json()) as Record<string, unknown>;
            return new Response(JSON.stringify({ ...body, runId: "run-other" }), { status: res.status, headers: res.headers });
          },
        },
        dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
        accessClientId: "id",
        accessClientSecret: "secret",
        hmacSecret: SECRET,
        nonce: tamper ? "nonce-sink-2" : "nonce-sink-1",
        nowMs: clock.nowMs(),
        payload,
      });
    expect(await run(false)).toEqual({ kind: "accepted", status: 202 });
    expect((await run(true)).kind).toBe("response_signature_invalid");
  });
});

describe("T5 purge: only a verified signed 200 acknowledges", () => {
  async function purgeWith(answer: Answer) {
    const hash = await tenantIdHash("tenant-purge-sig");
    const seen: SignableRequest[] = [];
    const client = createRunnerPurgeClient({
      config: {
        purgeUrl: "https://factory-runner-staging.soleur.ai/v1/purge",
        credentials: { accessClientId: "id", accessClientSecret: "secret", hmacSecret: SECRET },
      },
      fetcher: {
        async fetch(input, init) {
          const req = typeof input === "string" ? new Request(input, init) : input;
          const signable = { url: req.url, headers: requestHeaderMap(req) };
          seen.push(signable);
          return answer(signable);
        },
      },
      nowMs: () => new FakeClock().nowMs(),
    });
    return { result: await client.purge(hash), hash, seen };
  }

  test("signed 200 echoing the hash -> acknowledged; the request carries opKey purge:<hash> and epoch 0, no raw id", async () => {
    const hash = await tenantIdHash("tenant-purge-sig");
    const { result, seen } = await purgeWith(signed(200, { tenantIdHash: hash, erasedOps: 3, workspacesDeleted: 1 }));
    expect(result).toEqual({ kind: "acknowledged", erasedOps: 3, workspacesDeleted: 1 });
    expect(seen[0]?.headers["soleur-op-key"]).toBe(purgeOpKey(hash));
    expect(seen[0]?.headers["x-soleur-execution-epoch"]).toBe("0");
  });

  test("unsigned 200, another secret, a wrong hash echo, or a 503 -> unacknowledged", async () => {
    const hash = await tenantIdHash("tenant-purge-sig");
    const body = { tenantIdHash: hash, erasedOps: 0, workspacesDeleted: 0 };
    expect(
      (await purgeWith(() => new Response(JSON.stringify({ status: 200, opKey: purgeOpKey(hash), ...body }), { status: 200 }))).result,
    ).toEqual({ kind: "unacknowledged", reason: "purge_response_signature_invalid" });
    expect((await purgeWith(signed(200, body, OTHER_SECRET))).result).toEqual({
      kind: "unacknowledged",
      reason: "purge_response_signature_invalid",
    });
    expect((await purgeWith(signed(200, { ...body, tenantIdHash: "b".repeat(64) }))).result).toEqual({
      kind: "unacknowledged",
      reason: "purge_echo_mismatch",
    });
    expect((await purgeWith(() => new Response("{}", { status: 503 }))).result).toEqual({
      kind: "unacknowledged",
      reason: "purge_http_503",
    });
  });
});
