import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  CallbackInboxDO,
  CloudflareDurableCallbackInboxClient,
  type CallbackInboxDONamespace,
} from "../src/cf-adapters.ts";
import {
  CloudflareR2ArtifactStore,
  PRIVACY_HMAC_DOMAIN,
  buildErasedTenantTombstoneKey,
  type R2BucketPort,
} from "../src/compounding-pipeline.ts";
import workerDefault, { createWorkerFetchHandler, type FactoryWorkerEnv } from "../src/index.ts";
import { MAIN_GUARD_HMAC_DOMAIN } from "../src/main-guard-do.ts";
import { buildSentryCompatibleEvent } from "../src/telemetry.ts";
import { createCanonicalHmacHeader } from "../src/workflow.ts";
import { FakeClock, FakeR2Bucket, InMemoryTelemetrySink, MemStorage } from "./helpers.ts";

const WORKER_ORIGIN = "https://factory.internal";
const PRIVACY_SECRET = "test-main-guard-internal-secret-privacy";
const CALLBACK_SECRET = "test-callback-hmac-secret";

function createDurableInboxFixture(internalSecret: string): {
  readonly inbox: CloudflareDurableCallbackInboxClient;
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
      internalSecret,
    }),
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
  readonly direction?: "control-plane-to-worker" | "worker-to-do" | "runner-to-worker";
  readonly timestampOffsetSec?: number;
  readonly signatureOverride?: string;
}): Promise<Request> {
  const method = opts.method ?? "POST";
  const bodyStr = typeof opts.body === "string" ? opts.body : "";
  const bodyBytes = opts.bodyBytesForSig ?? new TextEncoder().encode(bodyStr);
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
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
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
    });
  });

  test("telemetry buildSentryCompatibleEvent strips control characters and Unicode line/paragraph separators", () => {
    const evt = buildSentryCompatibleEvent(
      {
        event: "privacy_auth_refusal\nforged",
        level: "error",
        reason: "invalid_signature\r\u2028\u2029",
        surface: "privacy_api\x00\x1f\x7f",
        extra: {
          route: "privacy_erase\u2028injected\u2029line",
          count: 3,
        },
      },
      Date.parse("2026-12-15T12:00:00.000Z"),
    );
    expect(evt.tags["event"]).not.toMatch(/[\x00-\x1f\x7f\u2028\u2029]/);
    expect(evt.tags["reason"]).not.toMatch(/[\x00-\x1f\x7f\u2028\u2029]/);
    expect(evt.tags["surface"]).not.toMatch(/[\x00-\x1f\x7f\u2028\u2029]/);
    expect(String(evt.extra["route"])).not.toMatch(/[\x00-\x1f\x7f\u2028\u2029]/);
    expect(evt.extra["count"]).toBe(3);
  });

  test("T5: cross-isolate durable 'privacy' nonce replay blocks isolate 2 (0 R2 calls) and repeat fresh /erase is idempotent 200", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawBucket = new FakeR2Bucket(clock);
    const spy = createSpyBucket(rawBucket);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(rawBucket, telemetry, () => clock.nowMs());
    const { inbox } = createDurableInboxFixture(PRIVACY_SECRET);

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
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      durableInbox: inbox,
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const isolate1 = createWorkerFetchHandler(env);
    const isolate2 = createWorkerFetchHandler(env);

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
    });

    // Tenant-10 remains intact
    expect(rawBucket.keys().some((k) => k.includes("/tenant-10/"))).toBe(true);

    // Capture original tombstone expiry
    const tombKey = await buildErasedTenantTombstoneKey("tenant-1");
    const firstTomb = JSON.parse(await (await rawBucket.get(tombKey))!.text()) as {
      readonly expiresAtIso: string;
    };

    // Replay identical nonce against isolate 2 -> 401 nonce_replay with 0 R2 calls
    spy.resetCallCount();
    const replayReq = await buildSignedPrivacyRequest({ path, clock, nonce: "priv-nonce-1", body: "{}" });
    const replayRes = await isolate2.fetch(replayReq);
    expect(replayRes.status).toBe(401);
    expect(replayRes.headers.get("cache-control")).toBe("no-store");
    expect(await replayRes.json()).toEqual({ reason: "nonce_replay" });
    expect(spy.getCallCount()).toBe(0);

    // Advance 1 day and send a fresh signed repeat /erase -> idempotent 200 refreshing expiresAtIso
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
    });
    const secondTomb = JSON.parse(await (await rawBucket.get(tombKey))!.text()) as {
      readonly expiresAtIso: string;
    };
    expect(Date.parse(secondTomb.expiresAtIso)).toBeGreaterThan(Date.parse(firstTomb.expiresAtIso));
  });

  test("T6 & Guard 2: fails closed BEFORE any R2 lookup on auth, cross-domain HMAC, query, traversal, method, 16 KiB cap, empty secret, and closed JSON schema", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawBucket = new FakeR2Bucket(clock);
    const spy = createSpyBucket(rawBucket);
    const telemetry = new InMemoryTelemetrySink();
    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
      artifactBucket: spy.bucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    };

    const erasePath = "/v1/privacy/tenants/tenant-1/erase";
    const exportPath = "/v1/privacy/tenants/tenant-1/export-manifest";

    // 1. Missing signature on both routes -> 401, 0 R2 calls, closed-vocabulary telemetry (never tenant-1 or url.pathname)
    for (const [p, expectedRoute] of [
      [erasePath, "privacy_erase"],
      [exportPath, "privacy_export_manifest"],
    ] as const) {
      const evBefore = telemetry.events.length;
      const res = await workerDefault.fetch(new Request(`${WORKER_ORIGIN}${p}`, { method: "POST" }), env);
      expect(res.status).toBe(401);
      expect(res.headers.get("cache-control")).toBe("no-store");
      const added = telemetry.events.slice(evBefore);
      expect(added.length).toBe(1);
      expect(added[0]?.event).toBe("privacy_auth_refusal");
      expect(added[0]?.surface).toBe("privacy_api");
      expect(added[0]?.extra?.["route"]).toBe(expectedRoute);
      expect(JSON.stringify(added[0])).not.toContain("tenant-1");
      expect(JSON.stringify(added[0])).not.toContain(p);
    }

    // 2. Cross-domain MAIN_GUARD_HMAC_DOMAIN (worker-to-do) & callback domain (runner-to-worker) rejected 401
    const crossMainGuard = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "cross-mg-1",
      domain: MAIN_GUARD_HMAC_DOMAIN,
      direction: "worker-to-do",
    });
    expect((await workerDefault.fetch(crossMainGuard, env)).status).toBe(401);

    const crossCallback = await buildSignedPrivacyRequest({
      path: exportPath,
      clock,
      nonce: "cross-cb-1",
      secret: CALLBACK_SECRET,
      domain: "soleur-factory/v1",
      direction: "runner-to-worker",
    });
    expect((await workerDefault.fetch(crossCallback, env)).status).toBe(401);

    // 3. Skewed timestamp (>300s) -> 401 timestamp_out_of_window
    const skewed = await buildSignedPrivacyRequest({
      path: erasePath,
      clock,
      nonce: "skew-1",
      timestampOffsetSec: -301,
    });
    const skewedRes = await workerDefault.fetch(skewed, env);
    expect(skewedRes.status).toBe(401);
    expect(await skewedRes.json()).toEqual({ reason: "timestamp_out_of_window" });

    // 4. Query string (?foo=1) and bare trailing ? -> 404 not_found
    for (const badUrl of [
      `${WORKER_ORIGIN}${erasePath}?foo=1`,
      `${WORKER_ORIGIN}${erasePath}?`,
      `${WORKER_ORIGIN}${exportPath}?tenant=tenant-2`,
    ]) {
      const res = await workerDefault.fetch(new Request(badUrl, { method: "POST" }), env);
      expect(res.status).toBe(404);
      expect(res.headers.get("cache-control")).toBe("no-store");
    }

    // 5. Raw dot-segment (/../) -> 404 not_found; percent-encoded traversal (tenant-1%2F..%2Ftenant-2) -> 401 unauth / 400 auth
    const dotSegReq = new Request(`${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/../tenant-2/erase`, {
      method: "POST",
    });
    // NOTE: WHATWG Request normalizes `..` in some runtimes; also test direct unnormalized URL wrapper + percent-encoded segment
    const encodedPath = "/v1/privacy/tenants/tenant-1%2F..%2Ftenant-2/erase";
    const encodedUnauth = await workerDefault.fetch(
      new Request(`${WORKER_ORIGIN}${encodedPath}`, { method: "POST" }),
      env,
    );
    expect(encodedUnauth.status).toBe(401);
    const encodedSigned = await buildSignedPrivacyRequest({
      path: encodedPath,
      clock,
      nonce: "enc-trav-1",
    });
    const encodedAuthRes = await workerDefault.fetch(encodedSigned, env);
    expect(encodedAuthRes.status).toBe(400);
    expect(await encodedAuthRes.json()).toEqual({ reason: "invalid_segment_id" });
    expect((await workerDefault.fetch(dotSegReq, env)).status).toBe(401);
    const rawDotReq = {
      url: `${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/../tenant-2/erase`,
      method: "POST",
      headers: new Headers(),
      body: null,
    } as unknown as Request;
    const rawDotRes = await workerDefault.fetch(rawDotReq, env);
    expect(rawDotRes.status).toBe(404);
    expect(await rawDotRes.json()).toEqual({ reason: "not_found" });

    // 6. GET method -> 405 method_not_allowed
    const getRes = await workerDefault.fetch(
      new Request(`${WORKER_ORIGIN}${erasePath}`, { method: "GET" }),
      env,
    );
    expect(getRes.status).toBe(405);
    expect(getRes.headers.get("cache-control")).toBe("no-store");

    // 7. Chunked stream >16 KiB without Content-Length -> 413 payload_too_large
    const oversizeStream = new ReadableStream<Uint8Array>({
      start(controller) {
        controller.enqueue(new Uint8Array(10 * 1024));
        controller.enqueue(new Uint8Array(10 * 1024));
        controller.close();
      },
    });
    const bigRes = await workerDefault.fetch(
      new Request(`${WORKER_ORIGIN}${erasePath}`, { method: "POST", body: oversizeStream }),
      env,
    );
    expect(bigRes.status).toBe(413);
    expect(bigRes.headers.get("cache-control")).toBe("no-store");

    // 8. Empty MAIN_GUARD_INTERNAL_SECRET -> 503 privacy_not_configured (before Web Crypto importKey)
    const emptySecretEnv: FactoryWorkerEnv = {
      ...env,
      MAIN_GUARD_INTERNAL_SECRET: "",
    };
    const emptySecRes = await workerDefault.fetch(
      new Request(`${WORKER_ORIGIN}${erasePath}`, { method: "POST" }),
      emptySecretEnv,
    );
    expect(emptySecRes.status).toBe(503);
    expect(await emptySecRes.json()).toEqual({ reason: "privacy_not_configured" });

    // 9. Unauthenticated request with missing artifactBucket STILL returns 401 (auth-before-lookup),
    //    whereas authenticated request with missing artifactBucket returns 503 artifact_bucket_not_configured.
    const noBucketEnv: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const unauthNoBucket = await workerDefault.fetch(
      new Request(`${WORKER_ORIGIN}${exportPath}`, { method: "POST" }),
      noBucketEnv,
    );
    expect(unauthNoBucket.status).toBe(401);
    const authNoBucket = await buildSignedPrivacyRequest({
      path: exportPath,
      clock,
      nonce: "nobucket-1",
    });
    const authNoBucketRes = await workerDefault.fetch(authNoBucket, noBucketEnv);
    expect(authNoBucketRes.status).toBe(503);
    expect(await authNoBucketRes.json()).toEqual({ reason: "artifact_bucket_not_configured" });

    // 10. Closed-allowlist JSON body checks: unknown keys, __proto__, invalid maxItems, malformed cursor -> 400
    const badBodies: ReadonlyArray<readonly [string, string, string]> = [
      [erasePath, '{"dryRun":true}', "bad-body-1"],
      [erasePath, '{"__proto__":{"polluted":true}}', "bad-body-2"],
      [erasePath, "not-json", "bad-body-3"],
      [exportPath, '{"unknownKey":1}', "bad-body-4"],
      [exportPath, '{"__proto__":{"polluted":true}}', "bad-body-5"],
      [exportPath, '{"maxItems":0}', "bad-body-6"],
      [exportPath, '{"maxItems":5001}', "bad-body-7"],
      [exportPath, '{"cursor":"v2:0"}', "bad-body-8"],
    ];
    for (const [p, bodyText, nonce] of badBodies) {
      const req = await buildSignedPrivacyRequest({ path: p, clock, nonce, body: bodyText });
      const res = await workerDefault.fetch(req, env);
      expect(res.status).toBe(400);
      expect(res.headers.get("cache-control")).toBe("no-store");
    }

    // Zero R2 operations occurred across ALL refusals above (strict auth-before-lookup)
    expect(spy.getCallCount()).toBe(0);
  });

  test("POST /v1/privacy/tenants/:tenantId/export-manifest supports multi-page cursor pagination and erased 200 short-circuit", async () => {
    const clock = new FakeClock("2026-12-15T12:00:00.000Z");
    const rawBucket = new FakeR2Bucket(clock, { pageSize: 2 });
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(rawBucket, telemetry, () => clock.nowMs());

    await store.writeArtifact({
      tenantId: "tenant-alt-99",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-1",
      retentionClass: "forensic-transcripts",
      rawContent: "f1",
    });
    await store.writeArtifact({
      tenantId: "tenant-alt-99",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-2",
      retentionClass: "stage-manifests",
      rawContent: "m1",
    });
    await store.writeArtifact({
      tenantId: "tenant-alt-99",
      projectId: "proj-1",
      runId: "run-1",
      artifactId: "art-3",
      retentionClass: "structured-evidence",
      rawContent: "s1",
    });

    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
      artifactBucket: rawBucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const handler = createWorkerFetchHandler(env);
    const path = "/v1/privacy/tenants/tenant-alt-99/export-manifest";

    const req1 = await buildSignedPrivacyRequest({
      path,
      clock,
      nonce: "exp-page-1",
      body: JSON.stringify({ maxItems: 2 }),
    });
    const res1 = await handler.fetch(req1);
    expect(res1.status).toBe(200);
    expect(res1.headers.get("cache-control")).toBe("no-store");
    const p1 = (await res1.json()) as {
      readonly erased: boolean;
      readonly artifacts: ReadonlyArray<{ readonly key: string }>;
      readonly truncated: boolean;
      readonly nextCursor?: string;
    };
    expect(p1.erased).toBe(false);
    expect(p1.artifacts.length).toBe(2);
    expect(p1.truncated).toBe(true);
    expect(typeof p1.nextCursor).toBe("string");

    const req2 = await buildSignedPrivacyRequest({
      path,
      clock,
      nonce: "exp-page-2",
      body: JSON.stringify({ maxItems: 2, cursor: p1.nextCursor }),
    });
    const res2 = await handler.fetch(req2);
    expect(res2.status).toBe(200);
    const p2 = (await res2.json()) as {
      readonly erased: boolean;
      readonly artifacts: ReadonlyArray<{ readonly key: string }>;
      readonly truncated: boolean;
      readonly nextCursor?: string;
    };
    expect(p2.artifacts.length).toBe(1);
    expect(p2.truncated).toBe(false);
    expect(p2.nextCursor).toBeUndefined();

    // Erase then export-manifest -> 200 erased: true
    await store.purgeTenantArtifacts("tenant-alt-99");
    const req3 = await buildSignedPrivacyRequest({
      path,
      clock,
      nonce: "exp-page-3",
      body: "{}",
    });
    const res3 = await handler.fetch(req3);
    expect(res3.status).toBe(200);
    expect(await res3.json()).toEqual({
      schemaVersion: "1.0",
      tenantId: "tenant-alt-99",
      erased: true,
      artifacts: [],
      truncated: false,
    });
  });

  test("T7: /erase returns 503 art17_purge_incomplete and emits tenantIdHash-only telemetry when residual keys persist", async () => {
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
      get: (k) => rawBucket.get(k),
      // Deliberately drop delete calls so post-purge verification observes residual object
      delete: async () => undefined,
      list: (opts) => rawBucket.list(opts),
    };

    const env: FactoryWorkerEnv = {
      WORKER_ORIGIN,
      CALLBACK_HMAC_SECRET: CALLBACK_SECRET,
      MAIN_GUARD_INTERNAL_SECRET: PRIVACY_SECRET,
      artifactBucket: stickyBucket,
      telemetry,
      nowMs: () => clock.nowMs(),
    };
    const handler = createWorkerFetchHandler(env);
    const path = "/v1/privacy/tenants/tenant-stuck-7/erase";
    const req = await buildSignedPrivacyRequest({ path, clock, nonce: "stuck-1" });
    const res = await handler.fetch(req);
    expect(res.status).toBe(503);
    expect(res.headers.get("cache-control")).toBe("no-store");
    const body = (await res.json()) as Record<string, unknown>;
    expect(body["status"]).toBe("incomplete");
    expect(body["reason"]).toBe("art17_purge_incomplete");
    expect(body["tenantId"]).toBe("tenant-stuck-7");
    expect(body["verifiedEmpty"]).toBe(false);
    expect(body["tombstoneInstalled"]).toBe(true);

    const incompleteEvt = telemetry.events.find((e) => e.event === "art17_purge_incomplete");
    expect(incompleteEvt).toBeDefined();
    expect(incompleteEvt?.tenantId).toBeUndefined();
    expect(typeof incompleteEvt?.extra?.["tenantIdHash"]).toBe("string");
    expect(JSON.stringify(incompleteEvt)).not.toContain("tenant-stuck-7");
  });
});
