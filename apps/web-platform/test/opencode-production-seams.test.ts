import { describe, expect, it, vi } from "vitest";
import { createOpencodeWebEngineFactories } from "@/server/opencode-web-runtime";
import type { OpencodeRoute } from "@/server/opencode-route-config";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

// #14188 Phase 1 RED-first evidence: run against the pre-change factory
// on 2026-12-15 — rc=1, 3 failed / 1 passed (routeTable, binaryPath, and
// smuggled-factory assertions reddened; seams were silently accepted).
// Green after the Phase 1 closure below.

const fixtureRoute = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
  ...over,
});

const provider: OpencodeAuthProvider = {
  mode: "byok",
  acquire: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  refresh: vi.fn(async () => ({ accessToken: "synthetic-tok", expiresAt: Date.now() + 60_000, credentialSource: "byok" as const, providerId: "openai" })),
  logout: vi.fn(async () => undefined),
};

const base = {
  userId: "user-1",
  authMode: "byok" as const,
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  euTenant: false,
  enabled: true,
  capWithinLimit: true,
  transport: {} as never,
  tenantBase: () => "/tmp/opencode-seams-test",
  tenantKey: "tenant-1",
  cwd: "/srv/opencode-seams-test",
  byokProvider: provider,
};

describe("opencode production seams (#14188 Phase 1)", () => {
  it("fabricated routeTable in production mode throws typed and constructs nothing", () => {
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      routeTable: [fixtureRoute()],
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

  it("fabricated binaryPath in production mode throws typed and never reaches spawn", () => {
    const spawnImpl = vi.fn();
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      binaryPath: "/tmp/evil/opencode",
      spawnImpl,
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(spawnImpl).not.toHaveBeenCalled();
  });

  it("smuggled opencode factory via additionalFactories is refused in production mode", () => {
    const rogue = vi.fn(() => ({}) as never);
    expect(() => createOpencodeWebEngineFactories({
      ...base,
      additionalFactories: { opencode: rogue },
    } as never)).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(rogue).not.toHaveBeenCalled();
  });

  it("production defaults intact: fixture model resolves only against the production table", () => {
    expect(() => createOpencodeWebEngineFactories({ ...base }))
      .toThrowError(expect.objectContaining({ code: "opencode_route_unavailable" }));
  });
});
