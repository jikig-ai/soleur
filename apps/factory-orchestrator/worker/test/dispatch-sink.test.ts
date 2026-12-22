import "./no-network.ts";

import { describe, expect, test } from "bun:test";
import { MAX_ORCHESTRATOR_ENVELOPE_BYTES, UTF8_ENCODER } from "../src/contracts.ts";
import { createCanonicalHmacHeader } from "../../contract/canonical-hmac.ts";
import { dispatchStageOverTunnel } from "../src/workflow.ts";
import dispatchSinkDefault, {
  createDispatchSinkHandler,
  type DispatchSinkEnv,
} from "../src/dispatch-sink.ts";
import { FakeClock, InMemoryTelemetrySink, synthSecret } from "./helpers.ts";

const DISPATCH_ORIGIN = "https://dispatch-staging.soleur.ai";
const DISPATCH_URL = `${DISPATCH_ORIGIN}/v1/dispatch`;
const TEST_ACCESS_AUD = "test-staging-access-aud-0001";
const TEST_HMAC_SECRET = "test-dispatch-hmac-secret-synthetic-0001";
const VALID_SIG_PART = "c3ludGhldGljLWFjY2Vzcy1zaWduYXR1cmUtMzJieXRlcw";

function toBase64UrlBytes(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i += 1) {
    binary += String.fromCharCode(bytes[i] ?? 0);
  }
  return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/g, "");
}

function toBase64Url(input: string): string {
  return toBase64UrlBytes(UTF8_ENCODER.encode(input));
}

function makeAccessJwt(
  payload: Record<string, unknown>,
  header: Record<string, unknown> = { alg: "RS256", kid: "test-kid-01" },
  sigPart = VALID_SIG_PART,
): string {
  return `${toBase64Url(JSON.stringify(header))}.${toBase64Url(JSON.stringify(payload))}.${sigPart}`;
}

function makeEnv(
  clock: FakeClock,
  telemetry: InMemoryTelemetrySink,
  overrides: Partial<DispatchSinkEnv> = {},
): DispatchSinkEnv {
  return {
    DISPATCH_ORIGIN: overrides.DISPATCH_ORIGIN ?? DISPATCH_ORIGIN,
    ACCESS_AUD: overrides.ACCESS_AUD ?? TEST_ACCESS_AUD,
    FACTORY_DISPATCH_HMAC_SECRET: overrides.FACTORY_DISPATCH_HMAC_SECRET ?? TEST_HMAC_SECRET,
    telemetry: overrides.telemetry ?? telemetry,
    nowMs: overrides.nowMs ?? (() => clock.nowMs()),
  };
}

async function makeSignedRequest(opts: {
  readonly clock: FakeClock;
  readonly url?: string;
  readonly method?: string;
  readonly bodyText?: string;
  readonly opKey?: string;
  readonly executionEpoch?: string;
  readonly nonce?: string;
  readonly timestampSec?: string;
  readonly direction?: "worker-to-runner" | "runner-to-worker";
  readonly hmacSecret?: string;
  readonly signatureOverride?: string;
  readonly accessJwt?: string | null;
}): Promise<Request> {
  const url = opts.url ?? DISPATCH_URL;
  const method = opts.method ?? "POST";
  const opKey = opts.opKey ?? "smoke-op-1";
  const executionEpoch = opts.executionEpoch ?? "1";
  const nonce = opts.nonce ?? "nonce-dispatch-001";
  const timestampSec = opts.timestampSec ?? String(Math.floor(opts.clock.nowMs() / 1000));
  const bodyText =
    opts.bodyText ??
    JSON.stringify({
      runId: "gate2-staging-smoke-run",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-staging-smoke",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: Number(executionEpoch),
      opKey,
    });

  const parsedUrl = new URL(url);
  const sig =
    opts.signatureOverride ??
    (await createCanonicalHmacHeader({
      secret: opts.hmacSecret ?? TEST_HMAC_SECRET,
      direction: opts.direction ?? "worker-to-runner",
      method,
      path: parsedUrl.pathname,
      timestampSec,
      nonce,
      opKey,
      executionEpoch,
      bodyBytes: UTF8_ENCODER.encode(bodyText),
    }));

  const headers = new Headers({
    "content-type": "application/json",
    "soleur-op-key": opKey,
    "x-soleur-timestamp": timestampSec,
    "x-soleur-nonce": nonce,
    "x-soleur-execution-epoch": executionEpoch,
    "x-soleur-signature": sig,
  });

  if (opts.accessJwt !== null) {
    const jwt =
      opts.accessJwt ??
      makeAccessJwt({
        aud: [TEST_ACCESS_AUD],
        exp: Math.floor(opts.clock.nowMs() / 1000) + 900,
        iat: Math.floor(opts.clock.nowMs() / 1000),
      });
    headers.set("cf-access-jwt-assertion", jwt);
  }

  return new Request(url, {
    method,
    headers,
    ...(method === "GET" || method === "HEAD" ? {} : { body: bodyText }),
  });
}

describe("Gate 2 Staging Dispatch Sink Worker (dispatch-sink.ts)", () => {
  test("T1: accepts valid Access JWT (array or string aud) + directional HMAC + envelope with HTTP 202 and no-store", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));

    const reqArrayAud = await makeSignedRequest({ clock, nonce: "nonce-t1-array" });
    const res1 = await handler.fetch(reqArrayAud);
    expect(res1.status).toBe(202);
    expect(res1.headers.get("cache-control")).toBe("no-store");
    expect(await res1.json()).toEqual({
      status: 202,
      accepted: true,
      surface: "factory-dispatch-sink-staging",
      runId: "gate2-staging-smoke-run",
      opKey: "smoke-op-1",
    });

    const reqStringAud = await makeSignedRequest({
      clock,
      nonce: "nonce-t1-string",
      accessJwt: makeAccessJwt({
        aud: TEST_ACCESS_AUD,
        exp: Math.floor(clock.nowMs() / 1000) + 900,
      }),
    });
    const res2 = await handler.fetch(reqStringAud);
    expect(res2.status).toBe(202);
    expect(res2.headers.get("cache-control")).toBe("no-store");

    // Body omitting optional opKey succeeds when header matches canonical derived opKey
    const derivedOpKey = "gate2-staging-smoke-run:implement:1";
    const reqDerivedOpKey = await makeSignedRequest({
      clock,
      nonce: "nonce-t1-derived-opkey",
      opKey: derivedOpKey,
      bodyText: JSON.stringify({
        runId: "gate2-staging-smoke-run",
        tenantId: "tenant-staging-synthetic",
        projectId: "proj-staging-smoke",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
      }),
    });
    const res3 = await handler.fetch(reqDerivedOpKey);
    expect(res3.status).toBe(202);
    expect(await res3.json()).toEqual({
      status: 202,
      accepted: true,
      surface: "factory-dispatch-sink-staging",
      runId: "gate2-staging-smoke-run",
      opKey: derivedOpKey,
    });
  });

  test("T2: rejects missing, malformed, alg=none, invalid-UTF-8, wrong-aud, overflow-exp, or expired/future-nbf Cf-Access-Jwt-Assertion with HTTP 401 and zero token echo", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));
    const nowSec = Math.floor(clock.nowMs() / 1000);
    const validHeader = toBase64Url(JSON.stringify({ alg: "RS256", kid: "test-kid-01" }));
    const validPayload = toBase64Url(JSON.stringify({ aud: [TEST_ACCESS_AUD], exp: nowSec + 900 }));
    const invalidUtf8Payload = toBase64UrlBytes(
      new Uint8Array([0x7b, 0x22, 0x61, 0x75, 0x64, 0x22, 0x3a, 0x22, 0xff, 0xfe, 0x22, 0x7d]),
    );

    const badJwts: Array<string | null> = [
      null,
      "",
      "not-a-jwt",
      "only.two",
      `${validHeader}.${validPayload}.${VALID_SIG_PART}.extra`,
      `!!!bad-header!!!.${validPayload}.${VALID_SIG_PART}`,
      `${validHeader}.!!!notbase64!!!.${VALID_SIG_PART}`,
      `${validHeader}.${validPayload}.!!!bad-sig-chars-of-sufficient-length!!!`,
      `${validHeader}.a.${VALID_SIG_PART}`,
      `${validHeader}.${validPayload}.short`,
      `${toBase64Url("not-json")}.${validPayload}.${VALID_SIG_PART}`,
      `${validHeader}.${toBase64Url("not-json")}.${VALID_SIG_PART}`,
      `${validHeader}.${toBase64Url("[]")}.${VALID_SIG_PART}`,
      `${validHeader}.${invalidUtf8Payload}.${VALID_SIG_PART}`,
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: nowSec + 900 }, { alg: "none", kid: "test-kid-01" }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: nowSec + 900 }, { alg: "RS256" }),
      makeAccessJwt({ aud: ["wrong-aud"], exp: nowSec + 900 }),
      makeAccessJwt({ aud: "wrong-aud", exp: nowSec + 900 }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD] }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: nowSec }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: nowSec - 10 }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: 1e308 }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: "9999999999" }),
      makeAccessJwt({ aud: [TEST_ACCESS_AUD], exp: nowSec + 900, nbf: nowSec + 300 }),
      `${validHeader}.${"a".repeat(9000)}.${VALID_SIG_PART}`,
    ];

    for (let i = 0; i < badJwts.length; i += 1) {
      const jwt = badJwts[i];
      const req = await makeSignedRequest({
        clock,
        nonce: `nonce-t2-${i}`,
        accessJwt: jwt === undefined ? null : jwt,
      });
      const res = await handler.fetch(req);
      expect(res.status).toBe(401);
      expect(res.headers.get("cache-control")).toBe("no-store");
      const text = await res.text();
      expect(JSON.parse(text)).toEqual({ reason: "access_assertion_invalid" });
      if (typeof jwt === "string" && jwt.length > 0 && jwt.length < 200) {
        expect(text).not.toContain(jwt);
      }
    }

    expect(telemetry.events.length).toBe(badJwts.length);
    for (const ev of telemetry.events) {
      expect(ev.reason).toBe("access_assertion_invalid");
      expect(ev.surface).toBe("dispatch_sink");
      expect(JSON.stringify(ev)).not.toContain(VALID_SIG_PART);
    }

    // NaN clock fails closed (never fails open on expiry check)
    const nanClockHandler = createDispatchSinkHandler(
      makeEnv(clock, telemetry, { nowMs: () => Number.NaN }),
    );
    const nanRes = await nanClockHandler.fetch(
      await makeSignedRequest({ clock, nonce: "nonce-t2-nan" }),
    );
    expect(nanRes.status).toBe(401);
    expect(await nanRes.json()).toEqual({ reason: "access_assertion_invalid" });
  });

  test("T3: fails closed on wrong origin (404), wrong path/query (404), wrong method (405), and empty or undefined runtime env bindings (503)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));

    const wrongOrigin = await handler.fetch(
      new Request("https://evil.invalid/v1/dispatch", { method: "POST" }),
    );
    expect(wrongOrigin.status).toBe(404);
    expect(await wrongOrigin.json()).toEqual({ reason: "origin_not_found" });

    const wrongPath = await handler.fetch(
      new Request(`${DISPATCH_ORIGIN}/v1/other`, { method: "POST" }),
    );
    expect(wrongPath.status).toBe(404);
    expect(await wrongPath.json()).toEqual({ reason: "not_found" });

    const withQuery = await handler.fetch(
      await makeSignedRequest({
        clock,
        url: `${DISPATCH_URL}?unsigned=1`,
        nonce: "nonce-t3-query",
      }),
    );
    expect(withQuery.status).toBe(404);
    expect(await withQuery.json()).toEqual({ reason: "not_found" });

    const healthPath = await handler.fetch(
      new Request(`${DISPATCH_ORIGIN}/health`, { method: "GET" }),
    );
    expect(healthPath.status).toBe(404);
    expect(await healthPath.json()).toEqual({ reason: "not_found" });

    const wrongMethod = await handler.fetch(new Request(DISPATCH_URL, { method: "GET" }));
    expect(wrongMethod.status).toBe(405);
    expect(await wrongMethod.json()).toEqual({ reason: "method_not_allowed" });

    const unconfiguredOrigin = createDispatchSinkHandler(
      makeEnv(clock, telemetry, { DISPATCH_ORIGIN: "" }),
    );
    const res503Origin = await unconfiguredOrigin.fetch(
      await makeSignedRequest({ clock, nonce: "n503o" }),
    );
    expect(res503Origin.status).toBe(503);
    expect(await res503Origin.json()).toEqual({ reason: "sink_not_configured" });

    const unconfiguredHmac = createDispatchSinkHandler(
      makeEnv(clock, telemetry, { FACTORY_DISPATCH_HMAC_SECRET: "" }),
    );
    const res503a = await unconfiguredHmac.fetch(
      await makeSignedRequest({ clock, nonce: "n503a" }),
    );
    expect(res503a.status).toBe(503);
    expect(await res503a.json()).toEqual({ reason: "sink_not_configured" });

    const unconfiguredAud = createDispatchSinkHandler(
      makeEnv(clock, telemetry, { ACCESS_AUD: "" }),
    );
    const res503b = await unconfiguredAud.fetch(
      await makeSignedRequest({ clock, nonce: "n503b" }),
    );
    expect(res503b.status).toBe(503);
    expect(await res503b.json()).toEqual({ reason: "sink_not_configured" });

    // Runtime-missing bindings (workerd passes undefined when a binding is omitted)
    const runtimeUndefinedEnv = {
      DISPATCH_ORIGIN,
      telemetry,
      nowMs: () => clock.nowMs(),
    } as unknown as DispatchSinkEnv;
    const res503Undef = await createDispatchSinkHandler(runtimeUndefinedEnv).fetch(
      await makeSignedRequest({ clock, nonce: "n503undef" }),
    );
    expect(res503Undef.status).toBe(503);
    expect(await res503Undef.json()).toEqual({ reason: "sink_not_configured" });
    expect(telemetry.events.filter((e) => e.reason === "sink_not_configured").length).toBe(4);
  });

  test("T4: enforces streaming 64 KiB body cap via Content-Length (without pulling body) and chunked stream (HTTP 413 + telemetry)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));

    const jwt = makeAccessJwt({
      aud: [TEST_ACCESS_AUD],
      exp: Math.floor(clock.nowMs() / 1000) + 900,
    });

    let streamPulled = false;
    const spyStream = new ReadableStream<Uint8Array>(
      {
        pull(controller) {
          streamPulled = true;
          controller.enqueue(new Uint8Array(5).fill(65));
          controller.close();
        },
      },
      { highWaterMark: 0 },
    );
    const reqWithLength = new Request(DISPATCH_URL, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "content-length": String(MAX_ORCHESTRATOR_ENVELOPE_BYTES + 1),
        "cf-access-jwt-assertion": jwt,
      },
      body: spyStream,
    });
    const res1 = await handler.fetch(reqWithLength);
    expect(res1.status).toBe(413);
    expect(await res1.json()).toEqual({ reason: "payload_too_large" });
    expect(streamPulled).toBe(false);

    const chunkedStream = new ReadableStream<Uint8Array>({
      start(controller) {
        const chunk = new Uint8Array(16 * 1024).fill(65);
        for (let i = 0; i < 5; i += 1) {
          controller.enqueue(chunk);
        }
        controller.close();
      },
    });
    const reqChunked = new Request(DISPATCH_URL, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "cf-access-jwt-assertion": jwt,
      },
      body: chunkedStream,
    });
    const res2 = await handler.fetch(reqChunked);
    expect(res2.status).toBe(413);
    expect(await res2.json()).toEqual({ reason: "payload_too_large" });
    expect(
      telemetry.events.filter(
        (e) => e.event === "dispatch_payload_refusal" && e.reason === "payload_too_large",
      ).length,
    ).toBe(2);
  });

  test("T5: rejects bad signature, wrong direction, skewed timestamp, and cross-call nonce replay on export default.fetch (repeatable)", async () => {
    const runId = crypto.randomUUID();
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const env = makeEnv(clock, telemetry);
    const sharedNonce = `nonce-t5-shared-default-${runId}`;

    // Bad signature MUST NOT pollute nonce store
    const badSigReq = await makeSignedRequest({
      clock,
      nonce: sharedNonce,
      signatureOverride: "0".repeat(64),
    });
    const badSigRes = await dispatchSinkDefault.fetch(badSigReq, env);
    expect(badSigRes.status).toBe(401);
    expect(await badSigRes.json()).toEqual({ reason: "invalid_signature" });

    // Wrong direction ("runner-to-worker") refused
    const wrongDirReq = await makeSignedRequest({
      clock,
      nonce: `nonce-t5-wrong-dir-${runId}`,
      direction: "runner-to-worker",
    });
    const wrongDirRes = await dispatchSinkDefault.fetch(wrongDirReq, env);
    expect(wrongDirRes.status).toBe(401);
    expect(await wrongDirRes.json()).toEqual({ reason: "invalid_signature" });

    // Timestamp outside +/-300s refused
    const skewedReq = await makeSignedRequest({
      clock,
      nonce: `nonce-t5-skewed-${runId}`,
      timestampSec: String(Math.floor(clock.nowMs() / 1000) - 301),
    });
    const skewedRes = await dispatchSinkDefault.fetch(skewedReq, env);
    expect(skewedRes.status).toBe(401);
    expect(await skewedRes.json()).toEqual({ reason: "timestamp_out_of_window" });

    // Same nonce that failed badSig above MUST succeed once valid signature is presented
    const firstValidReq = await makeSignedRequest({
      clock,
      nonce: sharedNonce,
    });
    const firstValidRes = await dispatchSinkDefault.fetch(firstValidReq, env);
    expect(firstValidRes.status).toBe(202);

    // Replaying that exact nonce against export default.fetch MUST fail with 401 nonce_replay
    const replayReq = await makeSignedRequest({
      clock,
      nonce: sharedNonce,
    });
    const replayRes = await dispatchSinkDefault.fetch(replayReq, env);
    expect(replayRes.status).toBe(401);
    expect(await replayRes.json()).toEqual({ reason: "nonce_replay" });

    expect(telemetry.events.map((e) => e.reason)).toEqual([
      "invalid_signature",
      "invalid_signature",
      "timestamp_out_of_window",
      "nonce_replay",
    ]);
    for (const ev of telemetry.events) {
      expect(ev.surface).toBe("dispatch_sink");
      expect(JSON.stringify(ev)).not.toContain(TEST_HMAC_SECRET);
    }
  });

  test("T6: rejects unknown keys, __proto__, malformed JSON, header/body opKey & epoch mismatches (400), synthetic secrets/PII (422), and non-synthetic tenants (403)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));

    // Unknown envelope field -> 400
    const unknownKeyRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-unknown",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-staging-synthetic",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-op-1",
          unexpectedExtra: "blocked",
        }),
      }),
    );
    expect(unknownKeyRes.status).toBe(400);
    expect(await unknownKeyRes.json()).toEqual({ reason: "unknown_envelope_field_refused" });

    // Own __proto__ key -> 400
    const protoRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-proto",
        bodyText:
          '{"runId":"gate2-staging-smoke-run","tenantId":"tenant-staging-synthetic","projectId":"proj-staging-smoke","executionEpoch":1,"opKey":"smoke-op-1","__proto__":{"polluted":true}}',
      }),
    );
    expect(protoRes.status).toBe(400);
    expect(await protoRes.json()).toEqual({ reason: "prototype_pollution_refused" });

    // Malformed JSON -> 400
    const badJsonRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-badjson",
        bodyText: "{not-valid-json",
      }),
    );
    expect(badJsonRes.status).toBe(400);
    expect(await badJsonRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Empty soleur-op-key header WITH valid body omitting opKey (non-vacuous header guard test) -> 400
    const bodyWithoutOpKey = JSON.stringify({
      runId: "gate2-staging-smoke-run",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-staging-smoke",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
    });
    const emptyOpKeyRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-empty-opkey",
        opKey: "",
        bodyText: bodyWithoutOpKey,
      }),
    );
    expect(emptyOpKeyRes.status).toBe(400);
    expect(await emptyOpKeyRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Secret in soleur-op-key header when body omits opKey -> 422
    const secretOpKeyRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-secret-opkey",
        opKey: synthSecret("anthropic"),
        bodyText: bodyWithoutOpKey,
      }),
    );
    expect(secretOpKeyRes.status).toBe(422);
    expect(await secretOpKeyRes.json()).toEqual({ reason: "unredacted_payload_refused" });

    // Non-matching soleur-op-key header when body omits opKey -> 400
    const wrongDerivedOpKeyRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-wrong-derived-opkey",
        opKey: "different-op-key",
        bodyText: bodyWithoutOpKey,
      }),
    );
    expect(wrongDerivedOpKeyRes.status).toBe(400);
    expect(await wrongDerivedOpKeyRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Header/body opKey mismatch -> 400
    const opKeyMismatchRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-opkey-mismatch",
        opKey: "smoke-header-op",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-staging-synthetic",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-body-op",
        }),
      }),
    );
    expect(opKeyMismatchRes.status).toBe(400);
    expect(await opKeyMismatchRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Header/body executionEpoch mismatch -> 400
    const epochMismatchRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-epoch-mismatch",
        executionEpoch: "2",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-staging-synthetic",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-op-1",
        }),
      }),
    );
    expect(epochMismatchRes.status).toBe(400);
    expect(await epochMismatchRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Synthetic Anthropic secret in outcome -> 422 (tagged surface: "dispatch_sink")
    const secretRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-secret",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-staging-synthetic",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-op-1",
          outcome: synthSecret("anthropic"),
        }),
      }),
    );
    expect(secretRes.status).toBe(422);
    expect(await secretRes.json()).toEqual({ reason: "unredacted_payload_refused" });
    expect(telemetry.events.at(-1)?.surface).toBe("dispatch_sink");

    // Synthetic email PII in outcome -> 422
    const emailRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-email",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-staging-synthetic",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-op-1",
          outcome: synthSecret("email"),
        }),
      }),
    );
    expect(emailRes.status).toBe(422);
    expect(await emailRes.json()).toEqual({ reason: "unredacted_payload_refused" });

    // Non-synthetic tenantId refused fail-closed before Gate 3 L1a clearance -> 403
    const realTenantRes = await handler.fetch(
      await makeSignedRequest({
        clock,
        nonce: "nonce-t6-real-tenant",
        bodyText: JSON.stringify({
          runId: "gate2-staging-smoke-run",
          tenantId: "tenant-partner-real",
          projectId: "proj-staging-smoke",
          executionEpoch: 1,
          opKey: "smoke-op-1",
        }),
      }),
    );
    expect(realTenantRes.status).toBe(403);
    expect(await realTenantRes.json()).toEqual({ reason: "synthetic_tenant_required" });
  });

  test("T7: end-to-end dispatchStageOverTunnel() -> createDispatchSinkHandler() returns accepted (202)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const handler = createDispatchSinkHandler(makeEnv(clock, telemetry));

    // Emulate Cloudflare Access edge verifying service token headers and injecting Cf-Access-Jwt-Assertion
    const accessEdgeFetcher = {
      fetch: async (input: Request | string, init?: RequestInit): Promise<Response> => {
        const req = typeof input === "string" ? new Request(input, init) : input;
        const clientId = req.headers.get("cf-access-client-id");
        const clientSecret = req.headers.get("cf-access-client-secret");
        if (clientId !== "test-access-client-id" || clientSecret !== "test-access-client-secret") {
          return new Response("Access denied", { status: 401 });
        }
        const forwardedHeaders = new Headers(req.headers);
        forwardedHeaders.set(
          "cf-access-jwt-assertion",
          makeAccessJwt({
            aud: [TEST_ACCESS_AUD],
            exp: Math.floor(clock.nowMs() / 1000) + 900,
          }),
        );
        const body = await req.arrayBuffer();
        return handler.fetch(
          new Request(req.url, {
            method: req.method,
            headers: forwardedHeaders,
            body,
          }),
        );
      },
    };

    const outcome = await dispatchStageOverTunnel({
      fetcher: accessEdgeFetcher,
      dispatchUrl: DISPATCH_URL,
      accessClientId: "test-access-client-id",
      accessClientSecret: "test-access-client-secret",
      hmacSecret: TEST_HMAC_SECRET,
      nonce: "nonce-t7-smoke",
      nowMs: clock.nowMs(),
      payload: {
        runId: "gate2-staging-smoke-run",
        tenantId: "tenant-staging-synthetic",
        projectId: "proj-staging-smoke",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "smoke-e2e-1",
      },
    });

    expect(outcome).toEqual({ kind: "accepted", status: 202 });
  });
});

describe("dispatch-sink header reads use the shared wire constants (TS-9)", () => {
  test("no WIRE_HEADERS value is read as a string literal in src or the built bundle", async () => {
    const { readFileSync } = await import("node:fs");
    const { WIRE_HEADERS } = await import("../../contract/runner-wire.ts");
    // TD-16: any quote style (' " `), any spacing. src (comments stripped) may hold no literal of a wire
    // header at all; the bundle inlines the WIRE_HEADERS object, so there only a `.get(<literal>)` read is refused.
    const q = "[\"'`]";
    const esc = (s: string): string => s.replace(/[.*+?^${}()|[\]\\-]/g, "\\$&");
    const stripComments = (s: string): string => s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/^\s*\/\/.*$/gm, "");
    for (const rel of ["../src/dispatch-sink.ts", "../dist/dispatch-sink.js"]) {
      const source = readFileSync(new URL(rel, import.meta.url), "utf8");
      for (const name of Object.values(WIRE_HEADERS)) {
        const getRead = new RegExp(`\\.get\\(\\s*${q}${esc(name)}${q}\\s*\\)`, "i");
        expect({ rel, name, read: getRead.test(source) }).toEqual({ rel, name, read: false });
        if (rel.startsWith("../src/")) {
          const literal = new RegExp(`${q}${esc(name)}${q}`, "i");
          expect({ rel, name, literal: literal.test(stripComments(source)) }).toEqual({ rel, name, literal: false });
        }
      }
    }
    // The matcher itself sees every quote style (non-vacuity).
    for (const spelled of [`h.get("soleur-op-key")`, `h.get('soleur-op-key')`, "h.get(`soleur-op-key`)", `h.get( 'soleur-op-key' )`]) {
      expect(new RegExp(`\\.get\\(\\s*${q}${esc(WIRE_HEADERS.opKey)}${q}\\s*\\)`, "i").test(spelled)).toBe(true);
    }
  });
});
