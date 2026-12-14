import { describe, expect, it, vi } from "vitest";
import {
  createOpencodeWebEngineFactories,
  createOpencodeWebEngineFactoriesForBinding,
} from "@/server/opencode-web-runtime";
import type { OpencodeRoute } from "@/server/opencode-route-config";
import type { OpencodeAuthProvider } from "@/server/opencode-code-adapter";

const route = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-fixture#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "env", egressHosts: ["api.openai.com"],
  ...over,
});

const providerFor = (mode: "byok" | "model1"): OpencodeAuthProvider => ({
  mode,
  acquire: vi.fn(async () => ({ accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: mode, providerId: "openai" })),
  refresh: vi.fn(async () => ({ accessToken: "tok", expiresAt: Date.now() + 60_000, credentialSource: mode, providerId: "openai" })),
  logout: vi.fn(async () => undefined),
});

const base = {
  userId: "user-1",
  route: route(),
  transport: {} as never,
  tenantBase: () => "/tmp/opencode-test",
  tenantKey: "tenant-1",
};

describe("OpenCode Web runtime composition (Guard 1)", () => {
  it("selects the BYOK provider for byok mode and registers the opencode factory", () => {
    const factories = createOpencodeWebEngineFactories({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
    });
    expect(factories.opencode).toBeTypeOf("function");
  });

  it("never falls back between credential modes (mode-lock both directions)", () => {
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "model1", byokProvider: providerFor("byok"),
    })).toThrowError(expect.objectContaining({ code: "opencode_model1_unconfigured" }));
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "byok", byokProvider: providerFor("model1"),
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_mismatch" }));
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "model1", model1Provider: providerFor("byok"),
      route: route({ billingModel: "model1" }),
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_mismatch" }));
  });

  it("row 2: removing the qualification check is caught — customer data class is refused synthetic-only", () => {
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "byok", byokProvider: providerFor("byok"), dataClass: "customer",
    })).toThrowError(expect.objectContaining({ code: "opencode_qualification_customer_unavailable" }));
  });

  it("refuses a route whose register cell is not CONFIRMED and subscription providers outright", () => {
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      route: route({ registerCellState: "UNVERIFIED" }),
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable" }));
    expect(() => createOpencodeWebEngineFactories({
      ...base, authMode: "byok", byokProvider: providerFor("byok"),
      route: route({ providerId: "opencode", modelId: "opencode/big-pickle" }),
    })).toThrowError(expect.objectContaining({ code: "opencode_route_unavailable" }));
  });

  it("derives auth mode from the persisted binding and rejects mismatches", () => {
    const factories = createOpencodeWebEngineFactoriesForBinding({
      ...base, byokProvider: providerFor("byok"),
      binding: { engineId: "opencode", authMode: "byok" },
    });
    expect(factories.opencode).toBeTypeOf("function");
    expect(() => createOpencodeWebEngineFactoriesForBinding({
      ...base, byokProvider: providerFor("byok"),
      binding: { engineId: "codex", authMode: "byok" },
    })).toThrowError(expect.objectContaining({ code: "opencode_binding_mismatch" }));
    expect(() => createOpencodeWebEngineFactoriesForBinding({
      ...base, transport: {} as never,
      binding: { engineId: "opencode", authMode: "managed" },
    })).toThrowError(expect.objectContaining({ code: "opencode_auth_mode_invalid" }));
  });
});
