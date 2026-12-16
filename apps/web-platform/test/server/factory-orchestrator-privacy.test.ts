import { afterEach, describe, expect, test, vi } from "vitest";
import { createHmac, createHash } from "node:crypto";
import {
  buildFactoryOrchestratorDsarArtifact,
  eraseFactoryTenant,
  exportFactoryTenantManifest,
  resolveFactoryPrivacyConfig,
} from "../../server/factory-orchestrator-privacy";

const WORKER_ORIGIN = "https://soleur-factory-orchestrator-staging.soleur.workers.dev";
const PRIVACY_SECRET = "privacy-hmac-secret-test-32-chars-minimum";

describe("factory-orchestrator-privacy 3-state config gating", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("returns disabled when both FACTORY_ORCHESTRATOR_URL and PRIVACY_HMAC_SECRET are unset", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "");
    vi.stubEnv("PRIVACY_HMAC_SECRET", "");
    expect(resolveFactoryPrivacyConfig()).toEqual({ state: "disabled" });

    const fetcher = vi.fn();
    expect(await eraseFactoryTenant("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(await exportFactoryTenantManifest("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(await buildFactoryOrchestratorDsarArtifact("tenant-1", { fetcher })).toEqual({ status: "skipped" });
    expect(fetcher).not.toHaveBeenCalled();
  });

  test("fails closed when half-configured or using non-https / invalid URL", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", "");
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_half_configured",
    });
    expect(await eraseFactoryTenant("tenant-1")).toEqual({
      status: "error",
      reason: "factory_privacy_half_configured",
    });
    await expect(exportFactoryTenantManifest("tenant-1")).rejects.toThrow(/factory_privacy_half_configured/);

    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "");
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_half_configured",
    });

    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", "http://insecure.example.com");
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);
    expect(resolveFactoryPrivacyConfig()).toEqual({
      state: "misconfigured",
      reason: "factory_privacy_invalid_url",
    });
  });
});

describe("eraseFactoryTenant", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("signs 9-field canonical HMAC, retries 503 art17_purge_incomplete up to 3 times, and succeeds on 200 verifiedEmpty", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", `${WORKER_ORIGIN}/`);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    let attempts = 0;
    const fetcher = vi.fn(async (url: string, init?: RequestInit) => {
      attempts += 1;
      expect(url).toBe(`${WORKER_ORIGIN}/v1/privacy/tenants/tenant-1/erase`);
      expect(init?.redirect).toBe("error");
      const headers = new Headers(init?.headers);
      const ts = headers.get("x-soleur-timestamp") ?? "";
      const nonce = headers.get("x-soleur-nonce") ?? "";
      const opKey = headers.get("soleur-op-key") ?? "";
      const epoch = headers.get("x-soleur-execution-epoch") ?? "";
      const sig = headers.get("x-soleur-signature") ?? "";
      const bodyStr = String(init?.body ?? "");
      const bodySha = createHash("sha256").update(bodyStr).digest("hex");
      const canonical = [
        "soleur-factory/v1/privacy",
        "control-plane-to-worker",
        "POST",
        "/v1/privacy/tenants/tenant-1/erase",
        ts,
        nonce,
        opKey,
        epoch,
        bodySha,
      ].join("\n");
      const expectedSig = createHmac("sha256", PRIVACY_SECRET).update(canonical).digest("hex");
      expect(sig).toBe(expectedSig);

      if (attempts < 3) {
        return new Response(
          JSON.stringify({
            status: "incomplete",
            reason: "art17_purge_incomplete",
            tenantId: "tenant-1",
            deletedCount: 100,
            pagesScanned: 20,
            verifiedEmpty: false,
            tombstoneInstalled: true,
            tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          }),
          { status: 503, headers: { "content-type": "application/json" } },
        );
      }
      return new Response(
        JSON.stringify({
          status: "erased",
          tenantId: "tenant-1",
          deletedCount: 10,
          pagesScanned: 3,
          verifiedEmpty: true,
          tombstoneInstalled: true,
          tombstoneExpiresAtIso: "2027-01-15T00:00:00.000Z",
          cancelledRunCount: 2,
          postgresRowsDeleted: 5,
        }),
        { status: 200, headers: { "content-type": "application/json" } },
      );
    });

    const res = await eraseFactoryTenant("tenant-1", { fetcher, retryDelayMs: 0 });
    expect(res.status).toBe("erased");
    expect(attempts).toBe(3);
  });

  test("fails closed if 503 art17_purge_incomplete persists past retry budget", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    const fetcher = vi.fn(async () =>
      new Response(
        JSON.stringify({ status: "incomplete", reason: "art17_purge_incomplete", verifiedEmpty: false }),
        { status: 503, headers: { "content-type": "application/json" } },
      ),
    );
    const res = await eraseFactoryTenant("tenant-1", { fetcher, retryDelayMs: 0 });
    expect(res).toEqual({ status: "error", reason: "art17_purge_incomplete" });
    expect(fetcher).toHaveBeenCalledTimes(4); // initial + 3 retries
  });
});

describe("exportFactoryTenantManifest & buildFactoryOrchestratorDsarArtifact", () => {
  afterEach(() => {
    vi.unstubAllEnvs();
  });

  test("paginates across 3 pages until truncated:false and returns factory-orchestrator/manifest.json artifact", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    const cursorsSeen: Array<string | undefined> = [];
    const fetcher = vi.fn(async (_url: string, init?: RequestInit) => {
      const body = JSON.parse(String(init?.body ?? "{}")) as { cursor?: string };
      cursorsSeen.push(body.cursor);
      if (body.cursor === undefined) {
        return new Response(
          JSON.stringify({
            schemaVersion: "1.0",
            tenantId: "tenant-1",
            erased: false,
            truncated: true,
            nextCursor: "v1:0:cur1",
            artifacts: [
              {
                key: "v1/stage-manifests/tenant-1/proj-1/run-1/art-1.json",
                retentionClass: "stage-manifests",
                projectId: "proj-1",
                runId: "run-1",
                artifactId: "art-1",
                sizeBytes: 120,
                uploadedAtIso: "2026-12-16T00:00:00.000Z",
              },
            ],
          }),
          { status: 200 },
        );
      }
      if (body.cursor === "v1:0:cur1") {
        return new Response(
          JSON.stringify({
            schemaVersion: "1.0",
            tenantId: "tenant-1",
            erased: false,
            truncated: true,
            nextCursor: "v1:1:cur2",
            artifacts: [
              {
                key: "v1/structured-evidence/tenant-1/proj-1/run-1/art-2.json",
                retentionClass: "structured-evidence",
                projectId: "proj-1",
                runId: "run-1",
                artifactId: "art-2",
                sizeBytes: 240,
                uploadedAtIso: "2026-12-16T00:01:00.000Z",
              },
            ],
          }),
          { status: 200 },
        );
      }
      return new Response(
        JSON.stringify({
          schemaVersion: "1.0",
          tenantId: "tenant-1",
          erased: false,
          truncated: false,
          artifacts: [
            {
              key: "v1/forensic-transcripts/tenant-1/proj-1/run-1/art-3.json",
              retentionClass: "forensic-transcripts",
              projectId: "proj-1",
              runId: "run-1",
              artifactId: "art-3",
              sizeBytes: 360,
              uploadedAtIso: "2026-12-16T00:02:00.000Z",
            },
          ],
        }),
        { status: 200 },
      );
    });

    const artifact = await buildFactoryOrchestratorDsarArtifact("tenant-1", { fetcher });
    expect(artifact.status).toBe("ready");
    if (artifact.status === "ready") {
      expect(artifact.archivePath).toBe("factory-orchestrator/manifest.json");
      expect(artifact.payload.artifacts).toHaveLength(3);
      expect(cursorsSeen).toEqual([undefined, "v1:0:cur1", "v1:1:cur2"]);
    }
  });

  test("fails closed on stalled cursor or cross-tenant key/tenantId mismatch", async () => {
    vi.stubEnv("FACTORY_ORCHESTRATOR_URL", WORKER_ORIGIN);
    vi.stubEnv("PRIVACY_HMAC_SECRET", PRIVACY_SECRET);

    // Stalled cursor
    await expect(
      exportFactoryTenantManifest("tenant-1", {
        fetcher: async () =>
          new Response(
            JSON.stringify({
              schemaVersion: "1.0",
              tenantId: "tenant-1",
              erased: false,
              truncated: true,
              nextCursor: "v1:0:same",
              artifacts: [],
            }),
            { status: 200 },
          ),
      }),
    ).rejects.toThrow(/stalled_cursor|cursor/i);

    // Cross-tenant artifact key
    await expect(
      exportFactoryTenantManifest("tenant-1", {
        fetcher: async () =>
          new Response(
            JSON.stringify({
              schemaVersion: "1.0",
              tenantId: "tenant-1",
              erased: false,
              truncated: false,
              artifacts: [
                {
                  key: "v1/stage-manifests/tenant-other/proj-1/run-1/art-1.json",
                  retentionClass: "stage-manifests",
                  projectId: "proj-1",
                  runId: "run-1",
                  artifactId: "art-1",
                  sizeBytes: 50,
                  uploadedAtIso: "2026-12-16T00:00:00.000Z",
                },
              ],
            }),
            { status: 200 },
          ),
      }),
    ).rejects.toThrow(/cross_tenant/i);
  });
});
