import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { GuardRefusalError, UTF8_ENCODER } from "../src/contracts.ts";
import {
  createRunnerTunnelBridge,
  resolveRunnerBridgeConfig,
} from "../src/runner-tunnel-bridge.ts";
import { BoundedNonceStore, verifyCanonicalHmacHeader } from "../src/workflow.ts";

describe("runner-tunnel-bridge positive hostname allowlist & ExternalReconcilePort", () => {
  test("defaults to staging_sink mode accepting dispatch-staging.soleur.ai with undefined reconciler", () => {
    const cfg = resolveRunnerBridgeConfig({
      FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
    });
    expect(cfg).toEqual({
      mode: "staging_sink",
      dispatchUrl: "https://dispatch-staging.soleur.ai/v1/dispatch",
    });

    const bridge = createRunnerTunnelBridge({
      config: cfg,
      accessClientId: "id",
      accessClientSecret: "secret",
      hmacSecret: "hmac-secret-32-chars-minimum-value",
      fetcher: { fetch: async () => new Response(null, { status: 202 }) },
    });
    expect(bridge.reconciler).toBeUndefined();
  });

  test("hetzner_tunnel mode accepts both factory-runner-staging.soleur.ai and factory-runner.soleur.ai and verifies canonical HMAC on /v1/reconcile", async () => {
    const prodCfg = resolveRunnerBridgeConfig({
      FACTORY_DISPATCH_MODE: "hetzner_tunnel",
      FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner.soleur.ai/v1/dispatch",
    });
    expect(prodCfg).toEqual({
      mode: "hetzner_tunnel",
      dispatchUrl: "https://factory-runner.soleur.ai/v1/dispatch",
      reconcileUrl: "https://factory-runner.soleur.ai/v1/reconcile",
    });

    const cfg = resolveRunnerBridgeConfig({
      FACTORY_DISPATCH_MODE: "hetzner_tunnel",
      FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
      FACTORY_RUNNER_RECONCILE_URL: "https://factory-runner-staging.soleur.ai/v1/reconcile",
    });
    expect(cfg.mode).toBe("hetzner_tunnel");

    const hmacSecret = "hmac-secret-32-chars-minimum-value";
    let seenInit: RequestInit | undefined;
    let seenUrl = "";
    const bridge = createRunnerTunnelBridge({
      config: cfg,
      accessClientId: "cf-id",
      accessClientSecret: "cf-secret",
      hmacSecret,
      nowMs: () => Date.parse("2026-12-16T00:00:00.000Z"),
      fetcher: {
        fetch: async (input, init) => {
          seenUrl = String(input);
          seenInit = init;
          return new Response(
            JSON.stringify({ kind: "found_running", opKey: "run-1:implement:1" }),
            { status: 200, headers: { "content-type": "application/json" } },
          );
        },
      },
    });
    expect(bridge.reconciler).toBeDefined();

    const res = await bridge.reconciler!.reconcileByOpKey({
      runId: "run-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement",
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "run-1:implement:1",
    });
    expect(res).toEqual({ kind: "found_running", opKey: "run-1:implement:1" });
    expect(seenUrl).toBe("https://factory-runner-staging.soleur.ai/v1/reconcile");
    expect(seenInit?.redirect).toBe("error");
    const hdrs = new Headers(seenInit?.headers);
    expect(hdrs.get("cf-access-client-id")).toBe("cf-id");
    expect(hdrs.get("cf-access-client-secret")).toBe("cf-secret");
    expect(hdrs.get("soleur-op-key")).toBe("run-1:implement:1");
    const validHmac = await verifyCanonicalHmacHeader({
      secret: hmacSecret,
      direction: "worker-to-runner",
      method: "POST",
      path: "/v1/reconcile",
      timestampSec: hdrs.get("x-soleur-timestamp") ?? "",
      nonce: hdrs.get("x-soleur-nonce") ?? "",
      opKey: hdrs.get("soleur-op-key") ?? "",
      executionEpoch: hdrs.get("x-soleur-execution-epoch") ?? "",
      bodyBytes: UTF8_ENCODER.encode(String(seenInit?.body ?? "")),
      signatureHex: hdrs.get("x-soleur-signature") ?? "",
      nowMs: Date.parse("2026-12-16T00:00:00.000Z"),
      nonceStore: new BoundedNonceStore(),
    });
    expect(validHmac.ok).toBe(true);
  });

  test("Guard 3 mutation matrix: refuses trailing-dot prod host, metadata IP, cross-origin reconcileUrl, http://, RFC1918, loopback, and unknown mode", () => {
    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://deploy.soleur.ai./v1/dispatch",
      }),
    ).toThrow(GuardRefusalError);

    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
        FACTORY_RUNNER_RECONCILE_URL: "https://169.254.169.254/v1/reconcile",
      }),
    ).toThrow(GuardRefusalError);

    // Cross-origin dispatch/reconcile split-brain refused.
    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
        FACTORY_RUNNER_RECONCILE_URL: "https://factory-runner.soleur.ai/v1/reconcile",
      }),
    ).toThrow(GuardRefusalError);

    for (const badUrl of [
      "http://factory-runner-staging.soleur.ai/v1/dispatch",
      "https://127.0.0.1/v1/dispatch",
      "https://10.0.0.5/v1/dispatch",
      "https://user:pass@factory-runner-staging.soleur.ai/v1/dispatch",
      "https://factory-runner-staging.soleur.ai:8443/v1/dispatch",
      "https://factory-runner-staging.soleur.ai/v1/../dispatch",
      "https://app.soleur.ai/v1/dispatch",
      "https://ssh.soleur.ai/v1/dispatch",
      "https://registry.soleur.ai/v1/dispatch",
      "https://deploy-bridge.soleur.ai/v1/dispatch",
    ]) {
      expect(() =>
        resolveRunnerBridgeConfig({
          FACTORY_DISPATCH_MODE: "hetzner_tunnel",
          FACTORY_RUNNER_TUNNEL_URL: badUrl,
        }),
      ).toThrow(GuardRefusalError);
    }

    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "unknown_mode",
        FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
      }),
    ).toThrow(GuardRefusalError);

    expect(() => resolveRunnerBridgeConfig({})).toThrow(GuardRefusalError);
  });

  test("reconcileByOpKey handles found_completed, not_found, opKey mismatch, HTTP 500, and transport throw", async () => {
    const cfg = resolveRunnerBridgeConfig({
      FACTORY_DISPATCH_MODE: "hetzner_tunnel",
      FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
    });
    const probeInput = {
      runId: "run-1",
      tenantId: "tenant-staging-synthetic",
      projectId: "proj-1",
      repoId: "repo-1",
      stage: "implement" as const,
      stageAttempt: 1,
      executionEpoch: 1,
      opKey: "run-1:implement:1",
    };

    const makeBridge = (fetchImpl: (input: string, init?: RequestInit) => Promise<Response>) =>
      createRunnerTunnelBridge({
        config: cfg,
        accessClientId: "cf-id",
        accessClientSecret: "cf-secret",
        hmacSecret: "hmac-secret-32-chars-minimum-value",
        fetcher: { fetch: fetchImpl },
      });

    expect(
      await makeBridge(async () =>
        new Response(JSON.stringify({ kind: "found_completed", opKey: "run-1:implement:1", outcome: "succeeded", headSha: "a".repeat(40) }), { status: 200 }),
      ).reconciler!.reconcileByOpKey(probeInput),
    ).toEqual({ kind: "found_completed", opKey: "run-1:implement:1", outcome: "succeeded", headSha: "a".repeat(40) });

    expect(
      await makeBridge(async () =>
        new Response(JSON.stringify({ kind: "not_found", opKey: "run-1:implement:1" }), { status: 200 }),
      ).reconciler!.reconcileByOpKey(probeInput),
    ).toEqual({ kind: "not_found", opKey: "run-1:implement:1" });

    expect(
      await makeBridge(async () =>
        new Response(JSON.stringify({ kind: "found_running", opKey: "wrong-op" }), { status: 200 }),
      ).reconciler!.reconcileByOpKey(probeInput),
    ).toEqual({ kind: "probe_error", reason: "reconcile_op_key_mismatch" });

    expect(
      await makeBridge(async () => new Response("err", { status: 500 })).reconciler!.reconcileByOpKey(probeInput),
    ).toEqual({ kind: "probe_error", reason: "reconcile_http_500" });

    expect(
      await makeBridge(async () => {
        throw new TypeError("network down");
      }).reconciler!.reconcileByOpKey(probeInput),
    ).toEqual({ kind: "probe_error", reason: "TypeError" });
  });
});
