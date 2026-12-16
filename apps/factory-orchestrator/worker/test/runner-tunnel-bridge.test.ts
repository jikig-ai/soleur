import "./no-network.ts";
import { describe, expect, test } from "bun:test";
import { GuardRefusalError } from "../src/contracts.ts";
import {
  createRunnerTunnelBridge,
  resolveRunnerBridgeConfig,
} from "../src/runner-tunnel-bridge.ts";
import { InMemoryTelemetrySink } from "./helpers.ts";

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

  test("hetzner_tunnel mode accepts factory-runner(-staging).soleur.ai and wires ExternalReconcilePort (/v1/reconcile)", async () => {
    const cfg = resolveRunnerBridgeConfig({
      FACTORY_DISPATCH_MODE: "hetzner_tunnel",
      FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
      FACTORY_RUNNER_RECONCILE_URL: "https://factory-runner-staging.soleur.ai/v1/reconcile",
    });
    expect(cfg.mode).toBe("hetzner_tunnel");

    let seenInit: RequestInit | undefined;
    let seenUrl = "";
    const telemetry = new InMemoryTelemetrySink();
    const bridge = createRunnerTunnelBridge({
      config: cfg,
      accessClientId: "cf-id",
      accessClientSecret: "cf-secret",
      hmacSecret: "hmac-secret-32-chars-minimum-value",
      telemetry,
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
    expect(hdrs.get("x-soleur-signature")).toMatch(/^[0-9a-f]{64}$/);
  });

  test("Guard 3 mutation matrix: refuses trailing-dot prod host, metadata IP in reconcileUrl, http://, RFC1918, loopback, and unknown mode", () => {
    // M1: trailing-dot bypass on prod host
    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://deploy.soleur.ai./v1/dispatch",
      }),
    ).toThrow(GuardRefusalError);

    // M2: metadata IP in reconcileUrl paired with valid dispatchUrl
    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "hetzner_tunnel",
        FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
        FACTORY_RUNNER_RECONCILE_URL: "https://169.254.169.254/v1/reconcile",
      }),
    ).toThrow(GuardRefusalError);

    // Non-https, loopback, RFC1918, embedded creds, non-443 port, dot-segments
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

    // M4: unknown mode or empty URLs fail closed
    expect(() =>
      resolveRunnerBridgeConfig({
        FACTORY_DISPATCH_MODE: "unknown_mode",
        FACTORY_STAGING_DISPATCH_URL: "https://dispatch-staging.soleur.ai/v1/dispatch",
      }),
    ).toThrow(GuardRefusalError);

    expect(() => resolveRunnerBridgeConfig({})).toThrow(GuardRefusalError);
  });

  test("reconcileByOpKey fails closed on opKey mismatch or malformed response", async () => {
    const cfg = resolveRunnerBridgeConfig({
      FACTORY_DISPATCH_MODE: "hetzner_tunnel",
      FACTORY_RUNNER_TUNNEL_URL: "https://factory-runner-staging.soleur.ai/v1/dispatch",
    });
    const bridge = createRunnerTunnelBridge({
      config: cfg,
      accessClientId: "cf-id",
      accessClientSecret: "cf-secret",
      hmacSecret: "hmac-secret-32-chars-minimum-value",
      fetcher: {
        fetch: async () =>
          new Response(JSON.stringify({ kind: "found_running", opKey: "wrong-op" }), {
            status: 200,
          }),
      },
    });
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
    expect(res).toEqual({ kind: "probe_error", reason: "reconcile_op_key_mismatch" });
  });
});
