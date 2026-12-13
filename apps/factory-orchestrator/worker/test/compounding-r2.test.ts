import "./no-network.ts";

import { describe, expect, test } from "bun:test";

import {
  GuardRefusalError,
  assertMinimalOrchestratorPayload,
} from "../src/contracts.ts";
import {
  CloudflareCompoundingQueue,
  CloudflareR2ArtifactStore,
  buildArtifactKey,
  processCompoundingBatch,
  redactAndAssertArtifactPayload,
} from "../src/compounding-pipeline.ts";
import { MAIN_GUARD_HMAC_DOMAIN, MainGuardDO } from "../src/main-guard-do.ts";
import { CloudflareOrchestratorFactory, createCanonicalHmacHeader } from "../src/workflow.ts";
import {
  FakeClock,
  FakeMainGuardNamespace,
  FakeQueue,
  FakeR2Bucket,
  FakeWorkflowRuntime,
  InMemoryTelemetrySink,
  synthSecret,
} from "./helpers.ts";

describe("Ask #3: Queues (EU) + R2 (EU) Async Compounding, Retention-Class TTL, Art. 17 Purge & Tombstones", () => {
  test("writes retention-class-first R2 keys (30d forensic-transcripts, 90d structured-evidence) and enforces lifecycle TTL", async () => {
    const clock = new FakeClock("2026-12-12T00:00:00.000Z");
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());

    const m30 = await store.writeArtifact({
      tenantId: "tenant-1",
      projectId: "proj-a",
      runId: "run-1",
      artifactId: "transcript-1",
      retentionClass: "forensic-transcripts",
      rawContent: "Stage completed cleanly with zero errors.",
    });
    const m90 = await store.writeArtifact({
      tenantId: "tenant-1",
      projectId: "proj-a",
      runId: "run-1",
      artifactId: "evidence-1",
      retentionClass: "structured-evidence",
      rawContent: JSON.stringify({ summary: "ci_passed", tests: 42 }),
    });

    expect(m30.key).toBe("v1/forensic-transcripts/tenant-1/proj-a/run-1/transcript-1.json");
    expect(m90.key).toBe("v1/structured-evidence/tenant-1/proj-a/run-1/evidence-1.json");

    // Advance 31 days -> forensic-transcripts expires, structured-evidence survives
    clock.advanceMs(31 * 24 * 60 * 60 * 1000);
    const expiredAt31 = bucket.applyLifecycleRules();
    expect(expiredAt31).toEqual([m30.key]);
    expect(await store.readArtifact("tenant-1", m30.key)).toBeNull();
    expect(await store.readArtifact("tenant-1", m90.key)).not.toBeNull();

    // Advance +60 days (91 days total) -> structured-evidence expires
    clock.advanceMs(60 * 24 * 60 * 60 * 1000);
    const expiredAt91 = bucket.applyLifecycleRules();
    expect(expiredAt91).toEqual([m90.key]);
    expect(await store.readArtifact("tenant-1", m90.key)).toBeNull();
  });

  test("Art. 17 purgeTenantArtifacts paginates (pageSize=2), prevents tenant-1 -> tenant-10 prefix collision, and blocks queue resurrection via tombstone", async () => {
    const clock = new FakeClock();
    const bucket = new FakeR2Bucket(clock, { pageSize: 2 });
    const queue = new FakeQueue("factory-compounding-eu", clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    const cq = new CloudflareCompoundingQueue(queue, telemetry);

    // Seed 5 objects for tenant-1 across multiple pages + 2 objects for tenant-10
    for (let i = 1; i <= 5; i += 1) {
      await store.writeArtifact({
        tenantId: "tenant-1",
        projectId: "proj-a",
        runId: `run-${i}`,
        artifactId: `art-${i}`,
        retentionClass: i % 2 === 0 ? "forensic-transcripts" : "structured-evidence",
        rawContent: `Safe evidence record ${i}`,
      });
    }
    for (let i = 1; i <= 2; i += 1) {
      await store.writeArtifact({
        tenantId: "tenant-10",
        projectId: "proj-b",
        runId: `run-${i}`,
        artifactId: `art-${i}`,
        retentionClass: "structured-evidence",
        rawContent: `Tenant 10 safe evidence ${i}`,
      });
    }

    // Cross-tenant read guard
    const t10Key = buildArtifactKey("structured-evidence", "tenant-10", "proj-b", "run-1", "art-1");
    await expect(store.readArtifact("tenant-1", t10Key)).rejects.toThrow(GuardRefusalError);

    // Enqueue a message for tenant-1 BEFORE purge to simulate in-flight queue resurrection
    await cq.enqueue({
      kind: "compound_event",
      envelope: {
        runId: "run-inflight",
        tenantId: "tenant-1",
        projectId: "proj-a",
        novel: true,
      },
    });

    const purge = await store.purgeTenantArtifacts("tenant-1");
    expect(purge.deletedCount).toBe(5);
    expect(purge.pagesScanned).toBeGreaterThanOrEqual(3);
    expect(purge.verifiedEmpty).toBe(true);
    expect(await store.isTenantErased("tenant-1")).toBe(true);

    // tenant-10 objects MUST remain 100% intact
    expect(await store.readArtifact("tenant-10", t10Key)).not.toBeNull();

    // Direct post-erasure write for tenant-1 is refused
    await expect(
      store.writeArtifact({
        tenantId: "tenant-1",
        projectId: "proj-a",
        runId: "run-after",
        artifactId: "art-after",
        retentionClass: "structured-evidence",
        rawContent: "Should not resurrect",
      }),
    ).rejects.toThrow(GuardRefusalError);

    // In-flight queue message for erased tenant-1 is dropped & acked (zero writes, zero LLM calls)
    let llmCalls = 0;
    const putsBefore = bucket.putCount;
    await queue.deliverBatch(async (batch) => {
      await processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry,
        monthlyBudgetRemainingUsd: 10,
        synthesize: async () => {
          llmCalls += 1;
          return "synthesized";
        },
      });
    });
    expect(llmCalls).toBe(0);
    expect(bucket.putCount).toBe(putsBefore);
    expect(queue.acked.length).toBe(1);
  });

  test("$0 novelty gate skips low-risk runs, monthly cap degrades to batch, and per-message retry routes failures to DLQ", async () => {
    const clock = new FakeClock();
    const bucket = new FakeR2Bucket(clock);
    const queue = new FakeQueue("factory-compounding-eu", clock, { maxRetries: 2 });
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());
    const cq = new CloudflareCompoundingQueue(queue, telemetry);

    // 1. Non-novel, non-escalated run -> $0 novelty gate skips LLM
    await cq.enqueue({
      kind: "compound_event",
      envelope: {
        runId: "run-boring",
        tenantId: "tenant-beta",
        projectId: "proj-1",
        novel: false,
        escalated: false,
      },
    });
    // 2. Novel run -> triggers synthesis
    await cq.enqueue({
      kind: "compound_event",
      envelope: {
        runId: "run-novel",
        tenantId: "tenant-beta",
        projectId: "proj-1",
        novel: true,
        escalated: false,
      },
    });
    // 3. Forensics batch -> processed without LLM synthesis
    await cq.enqueue({
      kind: "forensics_batch",
      envelope: {
        runId: "run-forensics",
        tenantId: "tenant-beta",
        projectId: "proj-1",
        retryCount: 3,
      },
    });

    let llmCalls = 0;
    await queue.deliverBatch(async (batch) => {
      await processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry,
        monthlyBudgetRemainingUsd: 5,
        synthesize: async () => {
          llmCalls += 1;
          return "Novel architectural learning summary";
        },
      });
    });
    expect(llmCalls).toBe(1);
    expect(queue.acked.length).toBe(3);

    // Monthly budget exhausted -> degrades gracefully without LLM call
    await cq.enqueue({
      kind: "compound_event",
      envelope: {
        runId: "run-over-budget",
        tenantId: "tenant-beta",
        projectId: "proj-1",
        novel: true,
      },
    });
    await queue.deliverBatch(async (batch) => {
      await processCompoundingBatch(batch, {
        artifactStore: store,
        telemetry,
        monthlyBudgetRemainingUsd: 0,
        synthesize: async () => {
          llmCalls += 1;
          return "should not run";
        },
      });
    });
    expect(llmCalls).toBe(1);
    expect(queue.acked.length).toBe(4);

    // Transient synthesizer failure retries per-message and lands in DLQ after maxRetries=2
    await cq.enqueue({
      kind: "compound_event",
      envelope: {
        runId: "run-flaky",
        tenantId: "tenant-beta",
        projectId: "proj-1",
        escalated: true,
      },
    });
    for (let attempt = 0; attempt < 2; attempt += 1) {
      await queue.deliverBatch(async (batch) => {
        await processCompoundingBatch(batch, {
          artifactStore: store,
          telemetry,
          monthlyBudgetRemainingUsd: 5,
          synthesize: async () => {
            throw new Error("transient_llm_error");
          },
        });
      });
    }
    expect(queue.deadLetterQueue.length).toBe(1);
  });

  test("linear-time pre-LLM redaction scrubs credentials/PII without ReDoS and never echoes secret text in telemetry", () => {
    const telemetry = new InMemoryTelemetrySink();
    const secrets = [
      synthSecret("anthropic"),
      synthSecret("github_ghs"),
      synthSecret("aws_akia"),
      synthSecret("aws_asia"),
      synthSecret("doppler"),
      synthSecret("age"),
      synthSecret("pem"),
      synthSecret("jwt"),
      synthSecret("email"),
      synthSecret("ipv6"),
      synthSecret("ipv4"),
    ];

    const input = `Log line with ${secrets.join(" and ")} end.`;
    const result = redactAndAssertArtifactPayload(input, { telemetry });
    expect(result.redacted).toBe(true);
    expect(result.redactionCount).toBeGreaterThanOrEqual(secrets.length);
    for (const s of secrets) {
      expect(result.sanitized).not.toContain(s);
    }

    // Crafted adversarial ReDoS-like email input completes linearly (<250ms even on loaded CI runners)
    const adversarial = `${"a.".repeat(10_000)}@invalid`;
    const t0 = performance.now();
    redactAndAssertArtifactPayload(adversarial, { telemetry });
    expect(performance.now() - t0).toBeLessThan(250);

    // Crafted 200 KB adversarial PEM storm (no END markers) completes linearly (<250ms)
    const pemStorm = "-----BEGIN PRIVATE KEY----- ".repeat(6_000);
    const tPem0 = performance.now();
    const pemRes = redactAndAssertArtifactPayload(pemStorm, { telemetry });
    expect(performance.now() - tPem0).toBeLessThan(250);
    expect(pemRes.redactionCount).toBe(6_000);

    // Crafted 250 KB non-matching PEM prefix storm completes strictly O(N) (<250ms; O(N^2) was >700ms idle)
    const nonMatchingPemStorm = "-----BEGIN PRIVATE ".repeat(13_000);
    const tNonMatch0 = performance.now();
    const nonMatchRes = redactAndAssertArtifactPayload(nonMatchingPemStorm, { telemetry });
    expect(performance.now() - tNonMatch0).toBeLessThan(250);
    expect(nonMatchRes.redactionCount).toBe(0);

    // Sentence-final email, Authorization: Basic/Digest, and multi-token Cookie are all redacted cleanly
    const sentencePii = [
      `Contact ${synthSecret("email")}.`,
      "Header Authorization: Basic dXNlcjpwYXNz",
      'Header Authorization: Digest username="svc", realm="api", nonce="abc12345", response="deadbeef99"',
      "Cookie: sid=abc123; csrf=xyz987",
    ].join("\n");
    const piiRes = redactAndAssertArtifactPayload(sentencePii, { telemetry });
    expect(piiRes.sanitized).not.toContain(synthSecret("email"));
    expect(piiRes.sanitized).not.toContain("dXNlcjpwYXNz");
    expect(piiRes.sanitized).not.toContain("abc12345");
    expect(piiRes.sanitized).not.toContain("deadbeef99");
    expect(piiRes.sanitized).not.toContain("xyz987");
    expect(piiRes.sanitized).toContain("[REDACTED:email_address].");
  });

  test("Dekker post-put tombstone race deletes resurrected R2 object and fails closed with tenant_erased", async () => {
    const clock = new FakeClock();
    const baseBucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    let triggerRace = false;

    const racingBucket = {
      jurisdiction: baseBucket.jurisdiction,
      get: (key: string) => baseBucket.get(key),
      delete: (keys: string | ReadonlyArray<string>) => baseBucket.delete(keys),
      list: (opts?: { readonly prefix?: string; readonly cursor?: string; readonly limit?: number }) =>
        baseBucket.list(opts),
      put: async (key: string, value: string) => {
        const res = await baseBucket.put(key, value);
        if (triggerRace && key.startsWith("v1/structured-evidence/tenant-race/")) {
          triggerRace = false;
          // Simulate concurrent Art. 17 erasure installing tombstone right after put()
          await baseBucket.put(
            "v1/erased-tenants/tenant-race.tombstone",
            JSON.stringify({ tenantId: "tenant-race", erasedAtIso: clock.nowIso() }),
          );
        }
        return res;
      },
    };

    const store = new CloudflareR2ArtifactStore(racingBucket, telemetry, () => clock.nowMs());
    triggerRace = true;
    await expect(
      store.writeArtifact({
        tenantId: "tenant-race",
        projectId: "proj-1",
        runId: "run-1",
        artifactId: "art-race",
        retentionClass: "structured-evidence",
        rawContent: "Concurrent write during Art. 17 purge",
      }),
    ).rejects.toThrow(GuardRefusalError);

    // Object must have been deleted immediately by Dekker post-put cleanup
    expect(baseBucket.keys().filter((k) => k.startsWith("v1/structured-evidence/tenant-race/"))).toEqual([]);
  });
});

describe("Guard G1 — Orchestrator Zero-Secret/PII Payload & Pre-Redaction Gate Mutations", () => {
  test("G1-M1: injected secrets, emails, unknown keys, and __proto__ fail closed without echoing secret chars", () => {
    const telemetry = new InMemoryTelemetrySink();
    const secretValues = [
      synthSecret("anthropic"),
      synthSecret("github_ghs"),
      synthSecret("aws_akia"),
      synthSecret("aws_asia"),
      synthSecret("doppler"),
      synthSecret("age"),
      synthSecret("pem"),
      synthSecret("email"),
    ];

    for (const sec of secretValues) {
      let caught: unknown = null;
      try {
        assertMinimalOrchestratorPayload(
          {
            runId: "run-1",
            tenantId: "tenant-1",
            projectId: "proj-1",
            opKey: sec,
          },
          "workflow",
          telemetry,
        );
      } catch (err) {
        caught = err;
      }
      expect(caught).toBeInstanceOf(GuardRefusalError);
      if (caught instanceof GuardRefusalError) {
        expect(["unredacted_payload_refused", "invalid_envelope_value"]).toContain(caught.reason);
        expect(caught.message).not.toContain(sec);
      }
    }

    // Unknown field rawOutput refused and raw unknown key name is NOT echoed in telemetry
    expect(() =>
      assertMinimalOrchestratorPayload(
        {
          runId: "run-1",
          tenantId: "tenant-1",
          projectId: "proj-1",
          [`raw_${synthSecret("email")}`]: "full llm dump",
        },
        "queue",
        telemetry,
      ),
    ).toThrow(GuardRefusalError);

    // __proto__ via JSON.parse refused
    const parsedProto: unknown = JSON.parse('{"runId":"run-1","tenantId":"tenant-1","projectId":"proj-1","__proto__":{"polluted":true}}');
    expect(() => assertMinimalOrchestratorPayload(parsedProto, "workflow", telemetry)).toThrow(
      GuardRefusalError,
    );

    // Verify telemetry never echoed any secret substring
    const serializedEvents = JSON.stringify(telemetry.events);
    for (const sec of secretValues) {
      expect(serializedEvents).not.toContain(sec);
    }
  });

  test("G1-M2: guard quantifies across all three real orchestrator surfaces (workflow, durable_object, queue)", async () => {
    const clock = new FakeClock();
    const telemetry = new InMemoryTelemetrySink();

    // 1. Workflow surface (CloudflareOrchestratorAdapter.deliverEvent) rejects unknown field
    const runtime = new FakeWorkflowRuntime(clock);
    const provider = new CloudflareOrchestratorFactory(runtime, telemetry).createProvider("eu");
    await provider.startRun({
      runId: "r1",
      tenantId: "t1",
      projectId: "p1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "r1:implement:1:1",
      timeoutMs: 10_000,
    });
    await expect(
      provider.deliverEvent({
        runId: "r1",
        domainEventType: "stage.completed",
        payload: JSON.parse('{"runId":"r1","tenantId":"t1","projectId":"p1","rawDiff":"secret"}'),
      }),
    ).rejects.toThrow(GuardRefusalError);

    // 2. Durable Object surface (MainGuardDO.fetch) rejects unknown body field with 400
    const doKey = "test-do-surface-key";
    const ns = new FakeMainGuardNamespace(
      (storage) =>
        new MainGuardDO({
          storage,
          internalSecret: doKey,
          repairAttestationSecret: "test-repair-key",
          telemetry,
          nowMs: () => clock.nowMs(),
        }),
    );
    const stub = ns.jurisdiction("eu").get(ns.jurisdiction("eu").idFromName("repo-1"));
    const badDoBody = JSON.stringify({ repoId: "repo-1", reason: "main_red", rawDiff: "secret" });
    const tsSec = String(Math.floor(clock.nowMs() / 1000));
    const sig = await createCanonicalHmacHeader({
      domain: MAIN_GUARD_HMAC_DOMAIN,
      secret: doKey,
      direction: "worker-to-do",
      method: "POST",
      path: "/v1/main-guard/repo-1/trip-andon",
      timestampSec: tsSec,
      nonce: "nonce-do-surface-1",
      opKey: "repo-1:trip-andon",
      executionEpoch: "0",
      bodyBytes: new TextEncoder().encode(badDoBody),
    });
    const doRes = await stub.fetch("https://do.internal/v1/main-guard/repo-1/trip-andon", {
      method: "POST",
      headers: {
        "content-type": "application/json",
        "x-soleur-repo-id": "repo-1",
        "x-soleur-timestamp": tsSec,
        "x-soleur-nonce": "nonce-do-surface-1",
        "soleur-op-key": "repo-1:trip-andon",
        "x-soleur-execution-epoch": "0",
        "x-soleur-signature": sig,
      },
      body: badDoBody,
    });
    expect(doRes.status).toBe(400);

    // 3. Queue surface (CloudflareCompoundingQueue.enqueue) rejects unknown field
    const queue = new FakeQueue("factory-compounding-eu", clock);
    const cq = new CloudflareCompoundingQueue(queue, telemetry);
    await expect(
      cq.enqueue({
        kind: "forensics_batch",
        envelope: JSON.parse('{"runId":"r1","tenantId":"t1","projectId":"p1","rawDiff":"secret"}'),
      }),
    ).rejects.toThrow(GuardRefusalError);
    expect(queue.pending.length).toBe(0);
  });

  test("G1-M3: direct writeArtifact with redacted:false or >256 KB refuses with R2.putCount === 0", async () => {
    const clock = new FakeClock();
    const bucket = new FakeR2Bucket(clock);
    const telemetry = new InMemoryTelemetrySink();
    const store = new CloudflareR2ArtifactStore(bucket, telemetry, () => clock.nowMs());

    await expect(
      store.writeArtifact({
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        artifactId: "art-unredacted",
        retentionClass: "forensic-transcripts",
        rawContent: `leaked ${synthSecret("anthropic")}`,
        redacted: false,
      }),
    ).rejects.toThrow(GuardRefusalError);

    await expect(
      store.writeArtifact({
        tenantId: "tenant-1",
        projectId: "proj-1",
        runId: "run-1",
        artifactId: "art-oversize",
        retentionClass: "forensic-transcripts",
        rawContent: "x".repeat(260 * 1024),
      }),
    ).rejects.toThrow(GuardRefusalError);

    expect(bucket.putCount).toBe(0);
  });

  test("G1-M4 & G1-M5: meta-mutation proves guard catches secret payload that a no-op guard passes; non-canonical compliant payload passes", () => {
    const poisonedEnvelope = {
      runId: "run-1",
      tenantId: "tenant-1",
      projectId: "proj-1",
      opKey: synthSecret("anthropic"),
    };
    const runEnvelopeCheck = (guard: (payload: unknown) => unknown): boolean => {
      try {
        guard(poisonedEnvelope);
        return false; // Disabled guard let secret through!
      } catch (err) {
        return err instanceof GuardRefusalError;
      }
    };
    expect(runEnvelopeCheck((p) => assertMinimalOrchestratorPayload(p, "workflow"))).toBe(true);
    expect(runEnvelopeCheck((p) => p)).toBe(false);

    const compliant = assertMinimalOrchestratorPayload(
      {
        runId: "run-noncanon-99",
        tenantId: "tenant-uuid-42",
        projectId: "proj-77",
        retryCount: 3,
        spendMicroUsd: 125_000,
        artifactKey: "v1/structured-evidence/tenant-uuid-42/proj-77/run-noncanon-99/art-1.json",
        retentionClass: "structured-evidence",
      },
      "queue",
    );
    expect(compliant.runId).toBe("run-noncanon-99");
    expect(compliant.retryCount).toBe(3);
  });
});
