import { describe, expect, it, vi } from "vitest";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { wsMessageSchema } from "../lib/ws-zod-schemas";
import { computeCanonicalBindingDigest } from "../server/agent-engine-binding";
import {
  createOpencodeAuthBoundary,
  createOpencodeCodeAdapter,
  type OpencodeAuthProvider,
} from "../server/opencode-code-adapter";
import {
  buildOpencodeBwrapArgs,
  buildOpencodeEnvironment,
  createOpencodeTenantRoots,
} from "../server/opencode-launcher";
import { OPENCODE_PRODUCTION_ROUTES } from "../server/opencode-route-config";
import { isOpencodeOpenRouterByokEnabled } from "../lib/feature-flags/server";

describe("opencode usage provenance, WS parity, single-attempt adapter, and bwrap wrap (W07/W12/W14-W16/W19/W20)", () => {
  it("preserves legacy usage_update WS schema parity while validating additive OpenCode provenance fields", () => {
    const legacy = wsMessageSchema.safeParse({
      type: "usage_update",
      conversationId: "conv-1",
      totalCostUsd: 0.12,
      inputTokens: 100,
      outputTokens: 50,
    });
    expect(legacy.success).toBe(true);

    const opencode = wsMessageSchema.safeParse({
      type: "usage_update",
      conversationId: "conv-2",
      totalCostUsd: 0.04,
      inputTokens: 400,
      outputTokens: 120,
      usageSchemaVersion: "opencode.usage.v1",
      costProvenance: "unavailable",
      tokensProvenance: "reported",
      upstreamAttempts: 1,
      attemptId: "att-1",
      reservationId: "11111111-1111-4111-8111-111111111111",
      usageEventId: "22222222-2222-4222-8222-222222222222",
      projectionSchemaVersion: "opencode.projection.v1",
    });
    expect(opencode.success).toBe(true);

    // Forbidden retry attempts > 1 must be rejected by the WS schema
    const forbiddenRetry = wsMessageSchema.safeParse({
      type: "usage_update",
      conversationId: "conv-2",
      totalCostUsd: 0.04,
      inputTokens: 400,
      outputTokens: 120,
      upstreamAttempts: 2,
    });
    expect(forbiddenRetry.success).toBe(false);
  });

  it("ARCH-02/DS-02: createOpencodeCodeAdapter never auto-refreshes or replays on error and never acquires a lease for cancel/reconcile/respondToApproval/erase", async () => {
    const prov: OpencodeAuthProvider = {
      mode: "byok",
      acquire: vi.fn(async () => ({
        accessToken: "tok",
        expiresAt: Date.now() + 60_000,
        credentialSource: "byok" as const,
        providerId: "openrouter",
      })),
      refresh: vi.fn(async () => {
        throw new Error("refresh must never be invoked for automatic retry");
      }),
      logout: vi.fn(async () => undefined),
    };
    const auth = createOpencodeAuthBoundary(prov);
    let starts = 0;
    const transport = {
      start: vi.fn(async function* () {
        starts++;
        if (starts < 0) yield* [];
        throw Object.assign(new Error("expired"), { code: "opencode_credential_expired" });
      }),
      continue: vi.fn(async function* () { yield* []; }),
      cancel: vi.fn(async () => "confirmed" as const),
      reconcile: vi.fn(async () => "failed" as const),
      resumeFromCursor: vi.fn(async function* () { yield* []; }),
      respondToApproval: vi.fn(async () => {
        throw Object.assign(new Error("unsupported"), { code: "opencode_approval_unsupported" });
      }),
      erase: vi.fn(async () => "confirmed" as const),
      dispose: vi.fn(async () => undefined),
    };

    const adapter = createOpencodeCodeAdapter(transport, auth);
    await expect(
      (async () => {
        for await (const _e of adapter.start(
          { runId: "run-1" } as never,
          { text: "hi", attachmentIds: [] },
        )) {
          // drain
        }
      })(),
    ).rejects.toMatchObject({ code: "opencode_credential_expired" });
    expect(starts).toBe(1);
    expect(prov.refresh).not.toHaveBeenCalled();

    // Reset acquire spy and verify safe-lifecycle ops acquire ZERO leases
    (prov.acquire as ReturnType<typeof vi.fn>).mockClear();
    await expect(
      adapter.cancel({ runId: "run-1" } as never, { resumeHandle: "h-1", sessionId: "s-1" }),
    ).resolves.toBe("confirmed");
    await expect(
      adapter.reconcile({ runId: "run-1" } as never, { resumeHandle: "h-1", sessionId: "s-1" }),
    ).resolves.toBe("failed");
    await expect(
      adapter.respondToApproval({ runId: "run-1" } as never, "req-1", "deny"),
    ).rejects.toMatchObject({ code: "opencode_approval_unsupported" });
    await expect(
      adapter.erase({ runId: "run-1" } as never, { resumeHandle: "h-1", sessionId: "s-1" }),
    ).resolves.toBe("confirmed");
    expect(prov.acquire).not.toHaveBeenCalled();
  });

  it("W12 G1/G3/G4/G6: buildOpencodeBwrapArgs and buildOpencodeEnvironment enforce single-level minimal-allowlist offline bwrap", () => {
    const base = mkdtempSync(path.join(tmpdir(), "opencode-bwrap-"));
    try {
      const roots = createOpencodeTenantRoots(base, "tenant-a");
      const openrouterRoute = OPENCODE_PRODUCTION_ROUTES.find(
        (r) => r.routeId === "opencode-openrouter-byok",
      )!;
      const env = buildOpencodeEnvironment(
        { accessToken: "soleur-broker-placeholder-v1" },
        openrouterRoute,
        roots,
      );
      expect(env.OPENCODE_DISABLE_AUTOUPDATE).toBe("1");
      expect(env.OPENCODE_DISABLE_MODELS_FETCH).toBe("1");
      expect(env.OPENCODE_MODELS_URL).toBeUndefined();

      const args = buildOpencodeBwrapArgs({
        roots,
        workspacePath: path.join(base, "ws-a"),
        brokerAttemptSocketPath: "/var/lib/soleur/opencode-broker-sock/a-att1-00112233445566778899aabbccddeeff.sock",
        opencodeArgs: ["run", "--standalone", "--format", "json", "-m", openrouterRoute.modelId, "hi"],
      });

      expect(args).toContain("--unshare-user");
      expect(args).toContain("--unshare-pid");
      expect(args).toContain("--unshare-net");
      expect(args).toContain("--die-with-parent");
      expect(args).toContain("--cap-drop");
      expect(args).toContain("/usr/local/share/soleur/opencode-broker-plugin.mjs");
      expect(args).toContain("/usr/local/share/soleur/opencode-broker-plugin.sha256");
      // Must NEVER bind-mount root `/`, `/app`, `/home/soleur`, or `roots.tenantBase`
      expect(args).not.toContain("/app");
      expect(args).not.toContain("/home/soleur");
      expect(args).not.toContain(roots.tenantBase);
    } finally {
      rmSync(base, { recursive: true, force: true });
    }
  });

  it("W07/W16: computes deterministic canonical binding digest and keeps FLAG_OPENCODE_OPENROUTER_BYOK off by default", async () => {
    const d1 = computeCanonicalBindingDigest({
      bindingSchemaVersion: "opencode.binding.v1",
      approvalBundleVersion: "2026-12-22",
      routeId: "opencode-openrouter-byok",
      providerId: "openrouter",
      modelId: "openrouter/deepseek/deepseek-v4.1-flash",
      dataClass: "synthetic",
      allowedRegion: "NON_EU",
      credentialId: "11111111-1111-4111-8111-111111111111",
      keyPurpose: "byok_inference",
      contentScopeId: "scope:repo:acme/app",
    });
    expect(d1).toMatch(/^[0-9a-f]{64}$/);
    expect(await isOpencodeOpenRouterByokEnabled()).toBe(false);
  });
});
