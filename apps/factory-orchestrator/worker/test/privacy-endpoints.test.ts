import "./no-network.ts";

import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { describe, expect, test } from "bun:test";

import {
  CALLBACK_INBOX_HMAC_DOMAIN,
  CallbackInboxDO,
  CloudflareDurableCallbackInboxClient,
  DoStorageCallbackInbox,
  adaptCfR2Bucket,
  isDurableNonceScope,
  type CallbackInboxDONamespace,
  type CfNativeR2BucketLike,
} from "../src/cf-adapters.ts";
import {
  ALL_RETENTION_CLASSES,
  CloudflareR2ArtifactStore,
  ERASED_TENANT_TOMBSTONE_TTL_MS,
  TOMBSTONE_PREFIX,
  buildErasedTenantTombstoneKey,
  type R2BucketPort,
} from "../src/compounding-pipeline.ts";
import {
  GuardRefusalError,
  UTF8_ENCODER,
  type HmacDirection,
} from "../src/contracts.ts";
import workerDefault, {
  PRIVACY_HMAC_DOMAIN,
  createWorkerFetchHandler,
  type FactoryWorkerEnv,
} from "../src/index.ts";
import { MAIN_GUARD_HMAC_DOMAIN } from "../src/main-guard-do.ts";
import { buildSentryCompatibleEvent } from "../src/telemetry.ts";
import {
  BoundedNonceStore,
  createCanonicalHmacHeader,
  verifyCanonicalHmacHeader,
} from "../../contract/canonical-hmac.ts";
import {
  CloudflareOrchestratorAdapter,
  FactoryRunWorkflow,
  type WorkflowStepPort,
} from "../src/workflow.ts";
import {
  FakeClock,
  FakeR2Bucket,
  FakeWorkflowRuntime,
  InMemoryRunStateRepository,
  InMemoryTelemetrySink,
  MemStorage,
  signedRunnerFetcher,
} from "./helpers.ts";

const WORKER_ORIGIN = "https://factory.internal";
const INTERNAL_SECRET = "test-main-guard-internal-secret";
const PRIVACY_SECRET = "test-dedicated-privacy-hmac-secret";
const CALLBACK_SECRET = "test-callback-hmac-secret";

function createDurableInboxFixture(
  internalSecret: string,
  telemetry?: InMemoryTelemetrySink,
  clientSecretOverride?: string,
): {
  readonly inbox: CloudflareDurableCallbackInboxClient;
  readonly storage: MemStorage;
  readonly doInstance: CallbackInboxDO;
} {
  const storage = new MemStorage();
  const doInstance = new CallbackInboxDO({ storage, internalSecret });
  const namespace: CallbackInboxDONamespace = {
    jurisdiction(location: string) {
      if (location !== "eu") {
        throw new Error(`Unexpected non-eu jurisdiction: ${location}`);
      }
      return {
        idFromName(name: string) {
          return name;
        },
        get() {
          return {
            fetch(input: Request | string, init?: RequestInit): Promise<Response> {
              const req = typeof input === "string" ? new Request(input, init) : input;
              return doInstance.fetch(req);
            },
          };
        },
      };
    },
  };
  return {
    inbox: new CloudflareDurableCallbackInboxClient({
      namespace,
      shardKey: "privacy-global",
      internalSecret: clientSecretOverride ?? internalSecret,
      ...(telemetry !== undefined ? { telemetry } : {}),
    }),
    storage,
    doInstance,
  };
}

function createInlineWorkflowStep(): WorkflowStepPort {
  return {
    do: <T>(_name: string, fn: () => Promise<T>): Promise<T> => fn(),
    sleep: async () => undefined,
    waitForEvent: async () => {
      throw new Error("unexpected waitForEvent on erased tenant");
    },
  };
}

function createSpyBucket(inner: FakeR2Bucket): {
  readonly bucket: R2BucketPort;
  getCallCount: () => number;
  resetCallCount: () => void;
} {
  let calls = 0;
  return {
    bucket: {
      jurisdiction: inner.jurisdiction,
      put(key, value) {
        calls += 1;
        return inner.put(key, value);
      },
      get(key) {
        calls += 1;
        return inner.get(key);
      },
      delete(keys) {
        calls += 1;
        return inner.delete(keys);
      },
      list(options) {
        calls += 1;
        return inner.list(options);
      },
    },
    getCallCount: () => calls,
    resetCallCount: () => {
      calls = 0;
    },
  };
}

async function buildSignedPrivacyRequest(opts: {
  readonly url?: string;
  readonly path: string;
  readonly method?: string;
  readonly body?: string | ReadableStream<Uint8Array>;
  readonly bodyBytesForSig?: Uint8Array;
  readonly clock: FakeClock;
  readonly nonce: string;
  readonly opKey?: string;
  readonly executionEpoch?: string;
  readonly secret?: string;
  readonly domain?: string;
  readonly direction?: HmacDirection;
  readonly timestampOffsetSec?: number;
  readonly signatureOverride?: string;
}): Promise<Request> {
  const method = opts.method ?? "POST";
  const bodyStr = typeof opts.body === "string" ? opts.body : "";
  const bodyBytes = opts.bodyBytesForSig ?? UTF8_ENCODER.encode(bodyStr);
  const tsSec = String(Math.floor(opts.clock.nowMs() / 1000) + (opts.timestampOffsetSec ?? 0));
  const opKey = opts.opKey ?? `privacy:${opts.nonce}`;
  const executionEpoch = opts.executionEpoch ?? "0";
  const sig =
    opts.signatureOverride ??
    (await createCanonicalHmacHeader({
      domain: opts.domain ?? PRIVACY_HMAC_DOMAIN,
      secret: opts.secret ?? PRIVACY_SECRET,
      direction: opts.direction ?? "control-plane-to-worker",
      method,
      path: opts.path,
      timestampSec: tsSec,
      nonce: opts.nonce,
      opKey,
      executionEpoch,
      bodyBytes,
    }));

  const headers: Record<string, string> = {
    "content-type": "application/json",
    "x-soleur-timestamp": tsSec,
    "x-soleur-nonce": opts.nonce,
    "soleur-op-key": opKey,
    "x-soleur-execution-epoch": executionEpoch,
    "x-soleur-signature": sig,
  };
  const init: RequestInit = {
    method,
    headers,
    ...(opts.body !== undefined ? { body: opts.body } : {}),
  };
  return new Request(opts.url ?? `${WORKER_ORIGIN}${opts.path}`, init);
}

describe("EC-4 Worker Privacy Endpoints (/v1/privacy/tenants/:tenantId/{erase,export-manifest})", () => {
  test("GET /health reports Gate 2 staging-qualified surface/mode with cache-control: no-store", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      nowMs: () => clock.nowMs(),
    };
    const res = await workerDefault.fetch(new Request(`${WORKER_ORIGIN}/health`, { method: "GET" }), env);
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("no-store");
    const body = (await res.json()) as Record<string, unknown>;
    expect(body).toEqual({
      status: "ok",
      surface: "factory-orchestrator-gate2",
      mode: "staging-qualified",
      dispatchMode: "staging_sink",
    });
  });

  test("telemetry buildSentryCompatibleEvent strips C0/C1 controls + Unicode separators across tags, ids, and extra keys while preserving clean text", () => {
    const rawExtra: Record<string, string | number | boolean> = JSON.parse(
      '{"route":"privacy_erase\\u2028injected\\u2029line\\u0085c1\\u009b","bad\\nkey":"val","__proto__":"evil","count":3}',
    );
    const evt = buildSentryCompatibleEvent(
      {
        event: "privacy_auth_refusal\nforged",
        level: "error",
        reason: "invalid_signature\r\u2028\u2029",
        surface: "privacy_api\x00\x1f\x7f\u0085",
        runId: "run-1\nforged",
        repoId: "repo-1\r\u2028forged",
        tenantId: "tenant-1\u2029forged",
        extra: rawExtra,
      },
      Date.parse("2026-12-15T12:00:00.000Z"),
      "factory\ncomponent\u2028",
    );
    expect(evt.logger).toBe("factory component ");
    expect(evt.tags["component"]).toBe("factory component ");
    expect(evt.tags["event"]).toBe("privacy_auth_refusal forged");
    expect(evt.tags["reason"]).toBe("invalid_signature   ");
    expect(evt.tags["surface"]).toBe("privacy_api    ");
    expect(evt.extra["runId"]).toBe("run-1 forged");
    expect(evt.extra["repoId"]).toBe("repo-1  forged");
    expect(evt.extra["tenantId"]).toBe("tenant-1 forged");
    expect(evt.extra["route"]).toBe("privacy_erase injected line c1 ");
    expect(evt.extra["bad key"]).toBe("val");
    expect(Object.prototype.hasOwnProperty.call(evt.extra, "__proto__")).toBe(false);
    expect(evt.extra["count"]).toBe(3);
  });

  test("verifyCanonicalHmacHeader rejects C0/C1 control characters and Unicode separators in opKey and executionEpoch even with valid HMAC", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const nonceStore = new BoundedNonceStore(100);
    const bodyBytes = new Uint8Array();
    for (const [idx, [opKey, executionEpoch]] of (
      [
        ["op\ninjected", "0"],
        ["op\u2028injected", "0"],
        ["op\u0085injected", "0"],
        ["op-ok", "1\ninjected"],
        ["op-ok", "1\u2029injected"],
      ] as const
    ).entries()) {
      const nonce = `ctrl-test-nonce-${idx}`;
      const validSig = await createCanonicalHmacHeader({
        domain: PRIVACY_HMAC_DOMAIN,
        secret: PRIVACY_SECRET,
        direction: "control-plane-to-worker",
        method: "POST",
        path: "/v1/privacy/tenants/tenant-1/erase",
        timestampSec: tsSec,
        nonce,
        opKey,
        executionEpoch,
        bodyBytes,
      });
      const res = await verifyCanonicalHmacHeader({
        domain: PRIVACY_HMAC_DOMAIN,
        secret: PRIVACY_SECRET,
        direction: "control-plane-to-worker",
        method: "POST",
        path: "/v1/privacy/tenants/tenant-1/erase",
        timestampSec: tsSec,
        nonce,
        opKey,
        executionEpoch,
        bodyBytes,
        signatureHex: validSig,
        nowMs: clock.nowMs(),
        nonceStore,
      });
      expect(res).toEqual({ ok: false, reason: "invalid_signature" });
    }
  });

  test("T5: cross-isolate durable 'privacy' nonce replay blocks isolate 2 (0 R2 calls) and repeat fresh /erase preserves original tombstone TTL", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawBucket = new FakeR2Bucket(clock);
    const spy = createSpyBucket(rawBucket);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(rawBucket, telemetry, () => clock.nowMs());
    const { inbox } = createDurableInboxFixture(INTERNAL_SECRET, telemetry);

    await store.writeArtifact({
      tenantId: "tenant-1",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-1",
      retentionClass: "structured-evidence",
      rawContent: "Tenant 1 evidence",
    });
    await store.writeArtifact({
      tenantId: "tenant-10",
      projectId: "proj-2",
      runId: "run-2",
      artifactId: "art-2",
      retentionClass: "structured-evidence",
      rawContent: "Tenant 10 evidence",
    });

    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      durableInbox: inbox,
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const isolate1 = createWorkerFetchHandler(env);
    const isolate2 = createWorkerFetchHandler(env);

    const expectedExpiryIso = new Date(clock.nowMs() + ERASED_TENANT_TOMBSTONE_TTL_MS).toISOString();
    const path = "/v1/privacy/tenants/tenant-1/erase";
    const req1 = await buildSignedPrivacyRequest({ path, clock, nonce: "priv-nonce-1", body: "{}" });
    const res1 = await isolate1.fetch(req1);
    expect(res1.status).toBe(200);
    expect(res1.headers.get("cache-control")).toBe("no-store");
    expect(await res1.json()).toEqual({
      status: "erased",
      tenantId: "tenant-1",
      deletedCount: 1,
      pagesScanned: 3,
      verifiedEmpty: true,
      tombstoneInstalled: true,
      tombstoneExpiresAtIso: expectedExpiryIso,
    });

    // Audit telemetry emitted with tenantIdHash only (never raw tenant-1)
    const auditEvt = telemetry.events.find((e) => e.event === "privacy_erase_completed");
    expect(auditEvt).toBeDefined();
    expect(JSON.stringify(auditEvt)).not.toContain("tenant-1");

    // Tenant-10 remains intact
    expect(rawBucket.keys().some((k) => k.includes("/tenant-10/"))).toBe(true);

    // Replay identical nonce against isolate 2 -> 401 nonce_replay with 0 R2 calls
    spy.resetCallCount();
    const replayReq = await buildSignedPrivacyRequest({ path, clock, nonce: "priv-nonce-1", body: "{}" });
    const replayRes = await isolate2.fetch(replayReq);
    expect(replayRes.status).toBe(401);
    expect(replayRes.headers.get("cache-control")).toBe("no-store");
    expect(await replayRes.json()).toEqual({ reason: "nonce_replay" });
    expect(spy.getCallCount()).toBe(0);

    // Advance 1 day and send a fresh signed repeat /erase -> idempotent 200 PRESERVING original expiresAtIso (no 30d TTL reset)
    clock.advanceMs(24 * 60 * 60 * 1000);
    const repeatReq = await buildSignedPrivacyRequest({ path, clock, nonce: "priv-nonce-2" });
    const repeatRes = await isolate2.fetch(repeatReq);
    expect(repeatRes.status).toBe(200);
    expect(repeatRes.headers.get("cache-control")).toBe("no-store");
    expect(await repeatRes.json()).toEqual({
      status: "erased",
      tenantId: "tenant-1",
      deletedCount: 0,
      pagesScanned: 3,
      verifiedEmpty: true,
      tombstoneInstalled: true,
      tombstoneExpiresAtIso: expectedExpiryIso,
    });
    const tombKey = await buildErasedTenantTombstoneKey("tenant-1");
    const secondTomb = JSON.parse(await (await rawBucket.get(tombKey))!.text()) as {
      readonly expiresAtIso: string;
    };
    expect(secondTomb.expiresAtIso).toBe(expectedExpiryIso);
  });

  test("T5 CTO Ruling: dedicated PRIVACY_HMAC_SECRET required (MAIN_GUARD_INTERNAL_SECRET alone returns 503 with telemetry and cannot sign)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const spy = createSpyBucket(new FakeR2Bucket(clock));
    const telemetry = new InMemoryTelemetrySink();
    const erasePath = "/v1/privacy/tenants/tenant-1/erase";

    // Missing PRIVACY_HMAC_SECRET -> 503 privacy_not_configured even when MAIN_GUARD_INTERNAL_SECRET is populated
    const noPrivacySecretHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      artifactBucket: spy.bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const signedWithInternal = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "internal-attempt-1",
      secret: INTERNAL_SECRET,
    });
    const res503 = await noPrivacySecretHandler.fetch(signedWithInternal);
    expect(res503.status).toBe(503);
    expect(res503.headers.get("cache-control")).toBe("no-store");
    expect(await res503.json()).toEqual({ reason: "privacy_not_configured" });
    expect(telemetry.events.some((e) => e.event === "privacy_not_configured")).toBe(true);

    // When PRIVACY_HMAC_SECRET IS configured, signing with MAIN_GUARD_INTERNAL_SECRET still fails 401 invalid_signature
    const configuredHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const wrongSecretReq = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "internal-attempt-2",
      secret: INTERNAL_SECRET,
    });
    const res401 = await configuredHandler.fetch(wrongSecretReq);
    expect(res401.status).toBe(401);
    expect(await res401.json()).toEqual({ reason: "invalid_signature" });
    expect(spy.getCallCount()).toBe(0);
  });

  test("T6a: single-field HMAC perturbations (domain, direction, secret, timestamp skew, missing sig) all fail 401 with 0 R2 calls", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const spy = createSpyBucket(new FakeR2Bucket(clock));
    const telemetry = new InMemoryTelemetrySink();
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });

    const erasePath = "/v1/privacy/tenants/tenant-1/erase";
    const exportPath = "/v1/privacy/tenants/tenant-1/export-manifest";

    // Missing signature -> 401 invalid_signature + closed-vocabulary telemetry (never raw tenantId or pathname)
    for (const [p, expectedRoute] of [
      [erasePath, "privacy_erase"],
      [exportPath, "privacy_export_manifest"],
    ] as const) {
      const evBefore = telemetry.events.length;
      const res = await handler.fetch(new Request(`${WORKER_ORIGIN}${p}`, { method: "POST" }));
      expect(res.status).toBe(401);
      expect(res.headers.get("cache-control")).toBe("no-store");
      expect(await res.json()).toEqual({ reason: "invalid_signature" });
      const added = telemetry.events.slice(evBefore);
      expect(added.length).toBe(1);
      expect(added[0]?.event).toBe("privacy_auth_refusal");
      expect(added[0]?.surface).toBe("privacy_api");
      expect(added[0]?.extra?.["route"]).toBe(expectedRoute);
      expect(JSON.stringify(added[0])).not.toContain("tenant-1");
      expect(JSON.stringify(added[0])).not.toContain(p);
    }

    // Single-field perturbation #1: ONLY domain changed (secret & direction remain valid)
    const domainOnlyBad = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "single-domain-1",
      domain: MAIN_GUARD_HMAC_DOMAIN,
    });
    const domainRes = await handler.fetch(domainOnlyBad);
    expect(domainRes.status).toBe(401);
    expect(await domainRes.json()).toEqual({ reason: "invalid_signature" });

    // Single-field perturbation #2: ONLY direction changed (secret & domain remain valid)
    const dirOnlyBad = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "single-dir-1",
      direction: "worker-to-do",
    });
    const dirRes = await handler.fetch(dirOnlyBad);
    expect(dirRes.status).toBe(401);
    expect(await dirRes.json()).toEqual({ reason: "invalid_signature" });

    // Single-field perturbation #3: ONLY secret changed (domain & direction remain valid)
    const secretOnlyBad = await buildSignedPrivacyRequest({
      path: exportPath,
      clock,
      nonce: "single-secret-1",
      secret: CALLBACK_SECRET,
    });
    const secRes = await handler.fetch(secretOnlyBad);
    expect(secRes.status).toBe(401);
    expect(await secRes.json()).toEqual({ reason: "invalid_signature" });

    // Single-field perturbation #4: timestamp skew > 300s -> 401 timestamp_out_of_window
    const skewed = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "single-skew-1",
      timestampOffsetSec: -301,
    });
    const skewedRes = await handler.fetch(skewed);
    expect(skewedRes.status).toBe(401);
    expect(await skewedRes.json()).toEqual({ reason: "timestamp_out_of_window" });

    expect(spy.getCallCount()).toBe(0);
  });

  test("T6b: route/method/query/fragment/traversal/16 KiB cap/missing-bucket/closed-JSON refusals preserve closed-vocabulary reasons + field metadata with 0 R2 calls", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const spy = createSpyBucket(new FakeR2Bucket(clock));
    const telemetry = new InMemoryTelemetrySink();
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const erasePath = "/v1/privacy/tenants/tenant-1/erase";
    const exportPath = "/v1/privacy/tenants/tenant-1/export-manifest";

    // Query string, bare ?, fragment #, raw dot-segment (/../, /%2e%2e/, backslash) -> 404 not_found
    for (const badUrl of [
      `${WORKER_ORIGIN}${erasePath}?foo=1`,
      `${WORKER_ORIGIN}${erasePath}?`,
      `${WORKER_ORIGIN}${exportPath}#frag`,
    ]) {
      const res = await handler.fetch(new Request(badUrl, { method: "POST" }));
      expect(res.status).toBe(404);
      expect(res.headers.get("cache-control")).toBe("no-store");
      expect(await res.json()).toEqual({ reason: "not_found" });
    }
    for (const rawDotUrl of [
      `${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/../tenant-2/erase`,
      `${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/%2e%2e/tenant-2/erase`,
      `${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1\\..\\tenant-2/erase`,
    ]) {
      const rawDotReq = {
        url: rawDotUrl,
        method: "POST",
        headers: new Headers(),
        body: null,
      } as unknown as Request;
      const res = await handler.fetch(rawDotReq);
      expect(res.status).toBe(404);
      expect(await res.json()).toEqual({ reason: "not_found" });
    }

    // Percent-encoded slash traversal inside tenantId segment: 401 unauth -> 400 invalid_segment_id when signed
    const encodedPath = "/v1/privacy/tenants/tenant-1%2F..%2Ftenant-2/erase";
    expect((await handler.fetch(new Request(`${WORKER_ORIGIN}${encodedPath}`, { method: "POST" }))).status).toBe(401);
    const encodedSigned = await buildSignedPrivacyRequest({ path: encodedPath, clock, nonce: "enc-1" });
    const encodedRes = await handler.fetch(encodedSigned);
    expect(encodedRes.status).toBe(400);
    expect(await encodedRes.json()).toEqual({ reason: "invalid_segment_id", field: "tenantId" });

    // GET -> 405 method_not_allowed
    const getRes = await handler.fetch(new Request(`${WORKER_ORIGIN}${erasePath}`, { method: "GET" }));
    expect(getRes.status).toBe(405);
    expect(await getRes.json()).toEqual({ reason: "method_not_allowed" });

    // Chunked stream > 16 KiB -> 413 payload_too_large
    const oversizeStream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(new Uint8Array(10 * 1024));
        controller.enqueue(new Uint8Array(10 * 1024));
        controller.close();
      },
    });
    const bigRes = await handler.fetch(
      new Request(`${WORKER_ORIGIN}${erasePath}`, { method: "POST", body: oversizeStream }),
    );
    expect(bigRes.status).toBe(413);
    expect(await bigRes.json()).toEqual({ reason: "payload_too_large" });

    // Missing artifactBucket: 401 unauth (auth-before-lookup), 503 artifact_bucket_not_configured + telemetry when auth passes
    const noBucketHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    expect((await noBucketHandler.fetch(new Request(`${WORKER_ORIGIN}${exportPath}`, { method: "POST" }))).status).toBe(
      401,
    );
    const authNoBucketRes = await noBucketHandler.fetch(
      await buildSignedPrivacyRequest({ path: exportPath, clock, nonce: "nobucket-1" }),
    );
    expect(authNoBucketRes.status).toBe(503);
    expect(await authNoBucketRes.json()).toEqual({ reason: "artifact_bucket_not_configured" });
    expect(telemetry.events.some((e) => e.event === "artifact_bucket_not_configured")).toBe(true);

    // Closed-allowlist JSON body checks preserve distinct GuardRefusalReason & field metadata
    const bodyCases: ReadonlyArray<readonly [string, string, string, Record<string, unknown>]> = [
      [erasePath, '{"dryRun":true}', "body-1", { reason: "unknown_envelope_field_refused" }],
      [erasePath, '{"__proto__":{"polluted":true}}', "body-2", { reason: "prototype_pollution_refused" }],
      [erasePath, "not-json", "body-3", { reason: "invalid_envelope_value" }],
      [exportPath, '{"unknownKey":1}', "body-4", { reason: "unknown_envelope_field_refused" }],
      [exportPath, '{"__proto__":{"polluted":true}}', "body-5", { reason: "prototype_pollution_refused" }],
      [exportPath, '{"maxItems":0}', "body-6", { reason: "invalid_envelope_value", field: "maxItems" }],
      [exportPath, '{"maxItems":5001}', "body-7", { reason: "invalid_envelope_value", field: "maxItems" }],
      [exportPath, '{"cursor":"v2:0"}', "body-8", { reason: "invalid_envelope_value", field: "cursor" }],
    ];
    for (const [p, bodyText, nonce, expectedJson] of bodyCases) {
      const req = await buildSignedPrivacyRequest({ path: p, clock, nonce, body: bodyText });
      const res = await handler.fetch(req);
      expect(res.status).toBe(400);
      expect(res.headers.get("cache-control")).toBe("no-store");
      expect(await res.json()).toEqual(expectedJson);
    }

    expect(spy.getCallCount()).toBe(0);
  });

  test("uncaught R2 / DO I/O errors on /v1/privacy/* return structured 500 internal_error JSON with no-store and zero raw tenantId in telemetry", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const telemetry = new InMemoryTelemetrySink();
    const brokenBucket: R2BucketPort = {
      jurisdiction: "eu",
      put: async () => {
        throw new Error("simulated R2 outage for tenant-secret-xyz");
      },
      putIfUnchanged: async () => {
        throw new Error("simulated R2 outage for tenant-secret-xyz");
      },
      get: async () => {
        throw new Error("simulated R2 outage for tenant-secret-xyz");
      },
      delete: async () => undefined,
      list: async () => {
        throw new Error("simulated R2 outage for tenant-secret-xyz");
      },
    };
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: brokenBucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const path = "/v1/privacy/tenants/tenant-secret-xyz/export-manifest";
    const res = await handler.fetch(await buildSignedPrivacyRequest({ path, clock, nonce: "boom-1" }));
    expect(res.status).toBe(500);
    expect(res.headers.get("cache-control")).toBe("no-store");
    expect(await res.json()).toEqual({ reason: "internal_error" });
    const errEvt = telemetry.events.find((e) => e.event === "privacy_internal_error");
    expect(errEvt).toBeDefined();
    expect(JSON.stringify(errEvt)).not.toContain("tenant-secret-xyz");
  });

  test("POST /v1/privacy/tenants/:tenantId/export-manifest paginates via adaptCfR2Bucket seam and emits audit telemetry", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawObjects = new Map<string, string>();
    const nativeR2: CfNativeR2BucketLike = {
      put: async (k, v, options) => {
        if (options?.onlyIf !== undefined) throw new Error("this stub does not model onlyIf");
        rawObjects.set(k, typeof v === "string" ? v : new TextDecoder().decode(v));
        return {};
      },
      get: async (k) => {
        const val = rawObjects.get(k);
        if (val === undefined) return null;
        return { key: k, etag: "e", size: val.length, uploaded: new Date(clock.nowMs()), text: async () => val };
      },
      delete: async (keys) => {
        for (const k of Array.isArray(keys) ? keys : [keys]) rawObjects.delete(k);
      },
      list: async (opts) => {
        const prefix = opts?.prefix ?? "";
        const limit = opts?.limit ?? 1000;
        const offset = opts?.cursor !== undefined ? Number.parseInt(opts.cursor.replace(/^cf:/, ""), 10) : 0;
        const matched = [...rawObjects.entries()]
          .filter(([k]) => k.startsWith(prefix))
          .sort(([a], [b]) => (a < b ? -1 : a > b ? 1 : 0));
        const slice = matched.slice(offset, offset + limit);
        const hasMore = offset + limit < matched.length;
        return {
          objects: slice.map(([key, val]) => ({
            key,
            size: val.length,
            uploaded: new Date(clock.nowMs()),
          })),
          truncated: hasMore,
          ...(hasMore ? { cursor: `cf:${offset + limit}` } : {}),
        };
      },
    };
    const adaptedBucket = adaptCfR2Bucket(nativeR2, "eu");
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(adaptedBucket, telemetry, () => clock.nowMs());

    for (const id of ["f1", "f2", "f3"]) {
      await store.writeArtifact({
        tenantId: "tenant-alt-99",
        projectId: "proj-1",
        runId: "run-1",
        artifactId: id,
        retentionClass: "forensic-transcripts",
        rawContent: `content-${id}`,
      });
    }

    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: adaptedBucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const path = "/v1/privacy/tenants/tenant-alt-99/export-manifest";

    const res1 = await handler.fetch(
      await buildSignedPrivacyRequest({ path, clock, nonce: "seam-1", body: JSON.stringify({ maxItems: 2 }) }),
    );
    expect(res1.status).toBe(200);
    const p1 = (await res1.json()) as {
      readonly truncated: boolean;
      readonly nextCursor?: string;
      readonly artifacts: ReadonlyArray<{ readonly artifactId: string }>;
    };
    expect(p1.artifacts.map((a) => a.artifactId)).toEqual(["f1", "f2"]);
    expect(p1.truncated).toBe(true);
    expect(p1.nextCursor).toBe("v1:0:cf:2");

    const res2 = await handler.fetch(
      await buildSignedPrivacyRequest({
        path,
        clock,
        nonce: "seam-2",
        body: JSON.stringify({ maxItems: 2, cursor: p1.nextCursor }),
      }),
    );
    expect(res2.status).toBe(200);
    const p2 = (await res2.json()) as {
      readonly truncated: boolean;
      readonly nextCursor?: string;
      readonly artifacts: ReadonlyArray<{ readonly artifactId: string }>;
    };
    expect(p2.artifacts.map((a) => a.artifactId)).toEqual(["f3"]);
    expect(p2.truncated).toBe(false);
    expect(p2.nextCursor).toBeUndefined();

    const auditEvt = telemetry.events.find((e) => e.event === "privacy_export_manifest_completed");
    expect(auditEvt).toBeDefined();
    expect(JSON.stringify(auditEvt)).not.toContain("tenant-alt-99");
  });

  test("T7: /erase returns 503 art17_purge_incomplete when residual keys persist and /export-manifest truthfully surfaces them with erased: true", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawBucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(rawBucket, telemetry, () => clock.nowMs());
    await store.writeArtifact({
      tenantId: "tenant-stuck-7",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-1",
      retentionClass: "structured-evidence",
      rawContent: "Stuck artifact",
    });

    const stickyBucket: R2BucketPort = {
      jurisdiction: "eu",
      put: (k, v) => rawBucket.put(k, v),
      putIfUnchanged: (k, v, etag) => rawBucket.putIfUnchanged(k, v, etag),
      get: (k) => rawBucket.get(k),
      delete: async () => undefined,
      list: (opts) => rawBucket.list(opts),
    };

    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      artifactBucket: stickyBucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const erasePath = "/v1/privacy/tenants/tenant-stuck-7/erase";
    const res = await handler.fetch(await buildSignedPrivacyRequest({ path: erasePath, clock, nonce: "stuck-1" }));
    expect(res.status).toBe(503);
    expect(res.headers.get("cache-control")).toBe("no-store");
    const body = (await res.json()) as Record<string, unknown>;
    expect(body["status"]).toBe("incomplete");
    expect(body["reason"]).toBe("art17_purge_incomplete");
    expect(body["tenantId"]).toBe("tenant-stuck-7");
    expect(body["verifiedEmpty"]).toBe(false);
    expect(body["tombstoneInstalled"]).toBe(true);
    expect(typeof body["tombstoneExpiresAtIso"]).toBe("string");

    const incompleteEvt = telemetry.events.find((e) => e.event === "art17_purge_incomplete");
    expect(incompleteEvt).toBeDefined();
    expect(incompleteEvt?.tenantId).toBeUndefined();
    expect(typeof incompleteEvt?.extra?.["tenantIdHash"]).toBe("string");
    expect(JSON.stringify(incompleteEvt)).not.toContain("tenant-stuck-7");

    // DSAR /export-manifest MUST report erased: true AND list the surviving stuck object (never lie with artifacts: [])
    const exportRes = await handler.fetch(
      await buildSignedPrivacyRequest({
        path: "/v1/privacy/tenants/tenant-stuck-7/export-manifest",
        clock,
        nonce: "stuck-export-1",
      }),
    );
    expect(exportRes.status).toBe(200);
    const manifest = (await exportRes.json()) as {
      readonly erased: boolean;
      readonly artifacts: ReadonlyArray<{ readonly artifactId: string }>;
    };
    expect(manifest.erased).toBe(true);
    expect(manifest.artifacts.map((a) => a.artifactId)).toEqual(["art-1"]);
  });

  test("T6 CTO Ruling: erased tenant is blocked fail-closed at /v1/callbacks/stage (410, 0 inbox/workflow writes) and inside FactoryRunWorkflow (initial + redispatch)", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    await store.purgeTenantArtifacts("tenant-erased-live");

    // 1. /v1/callbacks/stage returns 410 tenant_erased BEFORE touching CallbackInboxDO or orchestrator.deliverEvent
    const runtime = new FakeWorkflowRuntime(clock);
    const runRepo = new InMemoryRunStateRepository();
    await runRepo.createRun({
      runId: "run-erased-1",
      tenantId: "tenant-erased-live",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      status: "running",
      shipSubstate: "none",
      stageAttempt: 1,
      retryCount: 0,
      executionEpoch: 1,
      version: 1,
      updatedAtIso: clock.nowIso(),
    });
    const orchestrator = new CloudflareOrchestratorAdapter(runtime, "eu", telemetry, runRepo);
    await orchestrator.startRun({
      runId: "run-erased-1",
      tenantId: "tenant-erased-live",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-erased-1",
      timeoutMs: 60_000,
    });

    let claimCalls = 0;
    let deliverCalls = 0;
    const spiedOrchestrator = Object.assign(Object.create(orchestrator) as typeof orchestrator, {
      deliverEvent: async (input: Parameters<typeof orchestrator.deliverEvent>[0]) => {
        deliverCalls += 1;
        return orchestrator.deliverEvent(input);
      },
    });
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      orchestrator: spiedOrchestrator,
      runRepo,
      artifactBucket: bucket,
      durableInbox: {
        checkAndRecordNonce: async () => true,
        claimCallback: async () => {
          claimCalls += 1;
          return "claimed";
        },
        completeCallback: async () => undefined,
        releaseCallbackClaim: async () => undefined,
      },
      telemetry,
      nowMs: () => clock.nowMs(),
    });

    const cbBody = JSON.stringify({
      runId: "run-erased-1",
      tenantId: "tenant-erased-live",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "op-erased-1",
      outcome: "succeeded",
    });
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const cbSig = await createCanonicalHmacHeader({
      secret: CALLBACK_SECRET,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: tsSec,
      nonce: "cb-erased-1",
      opKey: "op-erased-1",
      executionEpoch: "1",
      bodyBytes: UTF8_ENCODER.encode(cbBody),
    });
    const cbRes = await handler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "soleur-op-key": "op-erased-1",
          "x-soleur-timestamp": tsSec,
          "x-soleur-nonce": "cb-erased-1",
          "x-soleur-execution-epoch": "1",
          "x-soleur-signature": cbSig,
        },
        body: cbBody,
      }),
    );
    expect(cbRes.status).toBe(410);
    expect(await cbRes.json()).toEqual({ reason: "tenant_erased" });
    expect(claimCalls).toBe(0);
    expect(deliverCalls).toBe(0);

    // 2. FactoryRunWorkflow initial dispatch cancels cleanly with 0 tunnel fetches (even if Postgres run row is already deleted!)
    let fetchCalls = 0;
    const wfEmptyRepo = new InMemoryRunStateRepository();
    const wf1 = new FactoryRunWorkflow({
      dispatchUrl: "https://dispatch-staging.soleur.ai/dispatch",
      accessClientId: "cid",
      accessClientSecret: "csec",
      hmacSecret: "hmac",
      runRepo: wfEmptyRepo,
      telemetry,
      isTenantErased: (tid) => store.isTenantErased(tid),
      tunnelFetcher: {
        fetch: async () => {
          fetchCalls += 1;
          return new Response("{}", { status: 202 });
        },
      },
      nowMs: () => clock.nowMs(),
    });
    const wfRes1 = await wf1.run(
      {
        runId: "run-erased-missing-row",
        tenantId: "tenant-erased-live",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-erased-wf-1",
        timeoutMs: 60_000,
      },
      createInlineWorkflowStep(),
    );
    expect(wfRes1.status).toBe("cancelled");
    expect(wfRes1.dispatchOutcome).toEqual({ kind: "tenant_erased", status: 410 });
    expect(fetchCalls).toBe(0);

    // 3. FactoryRunWorkflow post-reconcile redispatch also checks isTenantErased and cancels cleanly
    let eraseAfterFirstDispatch = false;
    let wf2FetchCalls = 0;
    const wf2 = new FactoryRunWorkflow({
      dispatchUrl: "https://dispatch-staging.soleur.ai/dispatch",
      accessClientId: "cid",
      accessClientSecret: "csec",
      hmacSecret: "hmac",
      runRepo,
      telemetry,
      isTenantErased: async () => eraseAfterFirstDispatch,
      reconciler: {
        reconcileByOpKey: async () => {
          eraseAfterFirstDispatch = true;
          return { kind: "not_found", opKey: "op-erased-1" };
        },
      },
      tunnelFetcher: {
        fetch: async () => {
          wf2FetchCalls += 1;
          return new Response("timeout", { status: 524 });
        },
      },
      nowMs: () => clock.nowMs(),
    });
    const wfRes2 = await wf2.run(
      {
        runId: "run-erased-1",
        tenantId: "tenant-erased-live",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "op-erased-1",
        timeoutMs: 60_000,
      },
      createInlineWorkflowStep(),
    );
    expect(wfRes2.status).toBe("cancelled");
    expect(wfRes2.dispatchOutcome).toEqual({ kind: "tenant_erased", status: 410 });
    expect(wf2FetchCalls).toBe(1);
    expect((await runRepo.getRun("run-erased-1"))?.status).toBe("cancelled");
  });

  test("CallbackInboxDO rejects invalid nonce scope with HTTP 400 and attributes durable_inbox_rpc_error surface per scope", async () => {
    expect(isDurableNonceScope("privacy")).toBe(true);
    expect(isDurableNonceScope("bogus_scope")).toBe(false);

    const telemetry = new InMemoryTelemetrySink();
    const { inbox, doInstance } = createDurableInboxFixture(INTERNAL_SECRET, telemetry, "wrong-client-secret");
    await expect(inbox.checkAndRecordNonce("privacy", "n-err-1", 1_765_000_000_000, 60_000)).rejects.toThrow(
      GuardRefusalError,
    );
    const rpcErr = telemetry.events.find((e) => e.event === "durable_inbox_rpc_error");
    expect(rpcErr?.surface).toBe("privacy_api");

    // Exercise CallbackInboxDO.fetch() directly with valid HMAC + invalid scope -> HTTP 400 invalid_envelope_value
    const badScopeBody = JSON.stringify({
      op: "check_nonce",
      scope: "invalid_scope",
      nonce: "n-bad",
      nowMs: 1_765_000_000_000,
      ttlMs: 60_000,
    });
    const keyBytes = UTF8_ENCODER.encode(INTERNAL_SECRET);
    const keyBuf = new Uint8Array(new ArrayBuffer(keyBytes.byteLength));
    keyBuf.set(keyBytes);
    const hmacKey = await crypto.subtle.importKey(
      "raw",
      keyBuf,
      { name: "HMAC", hash: "SHA-256" },
      false,
      ["sign"],
    );
    const payload = UTF8_ENCODER.encode(`${CALLBACK_INBOX_HMAC_DOMAIN}\n${badScopeBody}`);
    const payloadBuf = new Uint8Array(new ArrayBuffer(payload.byteLength));
    payloadBuf.set(payload);
    const sigBuf = new Uint8Array(await crypto.subtle.sign("HMAC", hmacKey, payloadBuf));
    const sigHex = [...sigBuf].map((b) => b.toString(16).padStart(2, "0")).join("");
    const doRes = await doInstance.fetch(
      new Request("https://do.internal/v1/inbox", {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "x-soleur-inbox-signature": sigHex,
        },
        body: badScopeBody,
      }),
    );
    expect(doRes.status).toBe(400);
    expect(await doRes.json()).toEqual({ reason: "invalid_envelope_value" });

    // Direct DoStorageCallbackInbox also fails closed with GuardRefusalError(invalid_envelope_value, 400)
    const directInbox = new DoStorageCallbackInbox(new MemStorage());
    let caught: unknown = null;
    try {
      await directInbox.checkAndRecordNonce(
        "invalid_scope" as unknown as "privacy",
        "n-bad",
        1_765_000_000_000,
        60_000,
      );
    } catch (err) {
      caught = err;
    }
    expect(caught).toBeInstanceOf(GuardRefusalError);
    if (caught instanceof GuardRefusalError) {
      expect(caught.reason).toBe("invalid_envelope_value");
      expect(caught.statusCode).toBe(400);
    }
  });

  test("TS <-> Terraform parity: tombstone prefix, 30-day TTL, and retention classes match apps/factory-orchestrator/infra/storage.tf", () => {
    const storageTfPath = resolve(import.meta.dir, "../../infra/storage.tf");
    const tfText = readFileSync(storageTfPath, "utf8");
    const expectedSeconds = ERASED_TENANT_TOMBSTONE_TTL_MS / 1000;
    expect(expectedSeconds).toBe(2_592_000);
    // Anchor prefix & max_age strictly within the single erased-tenants-30d rule block (never crossing `\bid\s*=`)
    const escapedPrefix = TOMBSTONE_PREFIX.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
    const erasedRuleRe = new RegExp(
      `\\{\\s*id\\s*=\\s*"erased-tenants-30d"(?:(?!\\bid\\s*=)[\\s\\S])*?prefix\\s*=\\s*"${escapedPrefix}"(?:(?!\\bid\\s*=)[\\s\\S])*?max_age\\s*=\\s*${expectedSeconds}\\b`,
    );
    expect(tfText).toMatch(erasedRuleRe);
    // Negative control: widening ONLY erased-tenants-30d max_age MUST fail the anchored regex (never cross into forensic-transcripts-30d)
    const mutatedTf = tfText.replace("max_age = 2592000", "max_age = 7776000");
    expect(mutatedTf).not.toMatch(erasedRuleRe);
    for (const cls of ALL_RETENTION_CLASSES) {
      expect(tfText).toMatch(new RegExp(`prefix\\s*=\\s*"v1/${cls}/"`));
    }
  });

  test("Gate 3 atomic /erase installs tombstone first, cancels active runs, erases Postgres, purges R2, and fails closed when requireRunRepoForErase is set and runRepo is absent", async () => {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    await store.writeArtifact({
      tenantId: "tenant-g3",
      projectId: "proj-1",
      runId: "run-a",
      artifactId: "art-1",
      retentionClass: "structured-evidence",
      rawContent: "Gate 3 evidence",
    });

    // Fail-closed 503 when requireRunRepoForErase=true and runRepo is absent (after valid HMAC)
    const missingRepoHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      requireRunRepoForErase: true,
      artifactBucket: bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    });
    const reqMissing = await buildSignedPrivacyRequest({
      path: "/v1/privacy/tenants/tenant-g3/erase",
      clock,
      nonce: "g3-missing-repo",
    });
    const resMissing = await missingRepoHandler.fetch(reqMissing);
    expect(resMissing.status).toBe(503);
    expect(await resMissing.json()).toEqual({ reason: "run_repo_not_configured" });

    // Full atomic erase ordering: tombstone -> cancel active runs -> erase Postgres -> purge R2
    const order: string[] = [];
    const activeRuns: Array<{ runId: string }> = [{ runId: "run-a" }, { runId: "run-b" }];
    const handler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      requireRunRepoForErase: true,
      artifactBucket: bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
      orchestrator: {
        providerId: "test",
        startRun: async () => ({ instanceId: "x" }),
        deliverEvent: async () => ({}),
        cancelRun: async (runId) => {
          const erasedNow = await store.isTenantErased("tenant-g3");
          expect(erasedNow).toBe(true);
          order.push(`cancel:${runId}`);
          const idx = activeRuns.findIndex((r) => r.runId === runId);
          if (idx >= 0) activeRuns.splice(idx, 1);
        },
      },
      runRepo: {
        getRun: async () => null,
        createRun: async () => {},
        transitionRun: async () => ({ ok: false, reason: "run_not_found" }),
        canEraseTenant: async () => true,
        listActiveRunsByTenant: async () =>
          activeRuns.map((r) => ({
            runId: r.runId,
            tenantId: "tenant-g3",
            projectId: "proj-1",
            repoId: "repo-1",
            status: "running",
            stage: "implement",
            stageAttempt: 1,
            executionEpoch: 1,
            shipSubstate: "none",
            retryCount: 0,
            version: 1,
            updatedAtIso: "2026-12-16T00:00:00.000Z",
          })),
        eraseTenantState: async () => {
          order.push("pg_erase");
          return { deletedRuns: 2, deletedApprovals: 1, deletedIntents: 1 };
        },
      },
    });

    const reqOk = await buildSignedPrivacyRequest({
      path: "/v1/privacy/tenants/tenant-g3/erase",
      clock,
      nonce: "g3-atomic-ok",
    });
    const resOk = await handler.fetch(reqOk);
    expect(resOk.status).toBe(200);
    const body = (await resOk.json()) as Record<string, unknown>;
    expect(body["status"]).toBe("erased");
    expect(body["cancelledRunCount"]).toBe(2);
    expect(body["postgresRowsDeleted"]).toBe(4);
    expect(body["deletedCount"]).toBe(1);
    expect(body["verifiedEmpty"]).toBe(true);
    expect(order).toEqual(["cancel:run-a", "cancel:run-b", "pg_erase"]);
  });

  test("Gate 3 /erase refuses membered workspace via canEraseTenant before tombstoning, maps cancel/erase throws to 503 with phase, and /v1/callbacks/stage returns 410 for erased tenant even after Postgres row deletion", async () => {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    await store.writeArtifact({
      tenantId: "tenant-membered",
      projectId: "proj-1",
      runId: "run-m",
      artifactId: "art-1",
      retentionClass: "structured-evidence",
      rawContent: "Co-member artifact",
    });

    // 1. canEraseTenant=false refuses 409 with zero tombstone and zero R2 deletion.
    const refusedHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      requireRunRepoForErase: true,
      artifactBucket: bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
      runRepo: {
        getRun: async () => null,
        createRun: async () => {},
        transitionRun: async () => ({ ok: false, reason: "run_not_found" }),
        listActiveRunsByTenant: async () => [],
        canEraseTenant: async () => false,
        eraseTenantState: async () => ({ deletedRuns: 0, deletedApprovals: 0, deletedIntents: 0 }),
      },
    });
    const reqRefused = await buildSignedPrivacyRequest({
      path: "/v1/privacy/tenants/tenant-membered/erase",
      clock,
      nonce: "g3-refused-membered",
    });
    const resRefused = await refusedHandler.fetch(reqRefused);
    expect(resRefused.status).toBe(409);
    expect(await resRefused.json()).toEqual({ reason: "tenant_erase_refused" });
    expect(await store.isTenantErased("tenant-membered")).toBe(false);

    // 2. eraseTenantState throw -> 503 art17_purge_incomplete with phase="postgres_erase".
    const pgErrHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      PRIVACY_HMAC_SECRET: PRIVACY_SECRET,
      requireRunRepoForErase: true,
      artifactBucket: bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
      runRepo: {
        getRun: async () => null,
        createRun: async () => {},
        transitionRun: async () => ({ ok: false, reason: "run_not_found" }),
        listActiveRunsByTenant: async () => [],
        canEraseTenant: async () => true,
        eraseTenantState: async () => {
          throw new Error("factory_erase_tenant_state refused tenant erasure");
        },
      },
    });
    const reqPgErr = await buildSignedPrivacyRequest({
      path: "/v1/privacy/tenants/tenant-pg-err/erase",
      clock,
      nonce: "g3-pg-err",
    });
    const resPgErr = await pgErrHandler.fetch(reqPgErr);
    expect(resPgErr.status).toBe(503);
    const pgErrBody = (await resPgErr.json()) as Record<string, unknown>;
    expect(pgErrBody["reason"]).toBe("art17_purge_incomplete");
    expect(pgErrBody["phase"]).toBe("postgres_erase");

    // 3. Late callback for erased tenant whose Postgres run row was deleted returns 410 tenant_erased (not 404).
    const cbBody = JSON.stringify({
      runId: "run-deleted",
      tenantId: "tenant-pg-err",
      projectId: "proj-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "run-deleted:implement:1",
      outcome: "succeeded",
    });
    const cbTs = String(Math.floor(clock.nowMs() / 1000));
    const cbNonce = "cb-after-pg-delete";
    const cbSig = await createCanonicalHmacHeader({
      secret: CALLBACK_SECRET,
      direction: "runner-to-worker",
      method: "POST",
      path: "/v1/callbacks/stage",
      timestampSec: cbTs,
      nonce: cbNonce,
      opKey: "run-deleted:implement:1",
      executionEpoch: "1",
      bodyBytes: UTF8_ENCODER.encode(cbBody),
    });
    const cbHandler = createWorkerFetchHandler({
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: INTERNAL_SECRET,
      artifactBucket: bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
      orchestrator: {
        providerId: "test",
        startRun: async () => ({ instanceId: "x" }),
        deliverEvent: async () => ({}),
        cancelRun: async () => {},
      },
      runRepo: {
        getRun: async () => null,
        createRun: async () => {},
        transitionRun: async () => ({ ok: false, reason: "run_not_found" }),
      },
    });
    const cbRes = await cbHandler.fetch(
      new Request(`${WORKER_ORIGIN}/v1/callbacks/stage`, {
        method: "POST",
        headers: {
          "content-type": "application/json",
          "soleur-op-key": "run-deleted:implement:1",
          "x-soleur-timestamp": cbTs,
          "x-soleur-nonce": cbNonce,
          "x-soleur-execution-epoch": "1",
          "x-soleur-signature": cbSig,
        },
        body: cbBody,
      }),
    );
    expect(cbRes.status).toBe(410);
    expect(await cbRes.json()).toEqual({ reason: "tenant_erased" });
  });

  test("Gate 3 commitTerminalOutcome cancels waking workflow when tenant tombstone exists even if runRepo row still exists", async () => {
    const clock = new FakeClock("2026-12-16T00:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    let committedStatus: string | undefined;
    let committedReason: string | undefined;

    const wf = new FactoryRunWorkflow({
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
      accessClientId: "id",
      accessClientSecret: "secret",
      hmacSecret: "dispatch-secret-32-chars-minimum",
      telemetry,
      isTenantErased: (t) => store.isTenantErased(t),
      nowMs: () => clock.nowMs(),
      tunnelFetcher: signedRunnerFetcher("dispatch-secret-32-chars-minimum"),
      runRepo: {
        createRun: async () => {},
        getRun: async () => ({
          runId: "run-wake",
          tenantId: "tenant-wake",
          projectId: "proj-1",
          repoId: "repo-1",
          status: "waiting_stage",
          stage: "implement",
          stageAttempt: 1,
          executionEpoch: 1,
          shipSubstate: "none",
          retryCount: 0,
          version: 1,
          updatedAtIso: "2026-12-16T00:00:00.000Z",
        }),
        transitionRun: async (_id, expectedVersion, patch) => {
          committedStatus = patch.status;
          committedReason = patch.terminationReason;
          return {
            ok: true,
            state: {
              runId: "run-wake",
              tenantId: "tenant-wake",
              projectId: "proj-1",
              repoId: "repo-1",
              status: patch.status ?? "cancelled",
              stage: "implement",
              stageAttempt: 1,
              executionEpoch: 1,
              shipSubstate: "none",
              retryCount: 0,
              version: expectedVersion + 1,
              ...(patch.terminationReason !== undefined ? { terminationReason: patch.terminationReason } : {}),
              updatedAtIso: "2026-12-16T00:00:00.000Z",
            },
          };
        },
      },
    });

    const result = await wf.run(
      {
        runId: "run-wake",
        tenantId: "tenant-wake",
        projectId: "proj-1",
        repoId: "repo-1",
        stage: "implement",
        stageAttempt: 1,
        executionEpoch: 1,
        opKey: "run-wake:implement:1",
        timeoutMs: 60_000,
      },
      {
        do: async (_name, fn) => fn(),
        sleep: async () => undefined,
        waitForEvent: async () => {
          // Simulate Art. 17 tombstone installed while workflow was parked in waitForEvent
          await store.installTenantTombstone("tenant-wake");
          return {
            type: "stage-completed",
            timestamp: new Date(clock.nowMs()),
            payload: {
              runId: "run-wake",
              tenantId: "tenant-wake",
              projectId: "proj-1",
              stage: "implement",
              stageAttempt: 1,
              executionEpoch: 1,
              opKey: "run-wake:implement:1",
              outcome: "succeeded",
            },
          };
        },
      },
    );

    expect(result.status).toBe("cancelled");
    expect(committedStatus).toBe("cancelled");
    expect(committedReason).toBe("tenant_erased");
  });
});
