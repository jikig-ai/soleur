import { describe, expect, it, vi } from "vitest";
import { composeReviewedEngineFactories } from "@/server/agent-engine-adapter-composition";
import { resolveOpencodeRouteForTest, type OpencodeRoute } from "@/server/opencode-route-config";

// #14182: composition consumes a resolver-minted BRANDED verdict, not a boolean.
const fixtureRoute: OpencodeRoute = {
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
};
const mintedVerdict = () => {
  const res = resolveOpencodeRouteForTest([fixtureRoute], {
    providerId: "openai", modelId: "openai/gpt-synthetic#default", billingModel: "byok",
    euTenant: false, capWithinLimit: true,
  });
  if (!res.ok) throw new Error("fixture verdict denied");
  return res;
};

describe("reviewed adapter composition", () => {
  it("composes Claude and Codex factories without selecting an engine", () => {
    const claude = {} as never;
    const codex = {} as never;
    const factories = composeReviewedEngineFactories({
      claudeTransport: {} as never,
      codexTransport: {} as never,
      codexAuth: {} as never,
      createClaude: () => claude,
      createCodex: () => codex,
    });
    expect(factories["claude-code"]!()).toBe(claude);
    expect(factories.codex!()).toBe(codex);
  });

  it("omits Codex when its auth/transport dependencies are unavailable", () => {
    const factories = composeReviewedEngineFactories({ claudeTransport: {} as never, createClaude: vi.fn(() => ({} as never)) });
    expect(factories.codex).toBeUndefined();
  });

  it("#14225 refuses any additionalFactories opencode key and constructs nothing", () => {
    const rogue = vi.fn(() => ({}) as never);
    expect(() => composeReviewedEngineFactories({
      additionalFactories: { opencode: rogue },
    })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(rogue).not.toHaveBeenCalled();
    // Second-member row: a compliant non-opencode key first then opencode second.
    const grok = vi.fn(() => ({}) as never);
    expect(() => composeReviewedEngineFactories({
      additionalFactories: { "grok-build": grok, opencode: rogue },
    })).toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
    expect(grok).not.toHaveBeenCalled();
    expect(rogue).not.toHaveBeenCalled();
  });

  it("#14225 no OpenCode construction branch remains in shared composition", () => {
    const oc = {} as never;
    // Old branch fields are not accepted/constructed: sourcing them alone yields no opencode factory.
    const factories = composeReviewedEngineFactories({
      opencodeTransport: {} as never,
      opencodeAuth: {} as never,
      opencodeVerdict: mintedVerdict(),
      createOpencode: () => oc,
    } as never);
    expect(factories.opencode).toBeUndefined();
  });

  it("registers a future engine through an additive factory map", () => {
    const grok = {} as never;
    const factories = composeReviewedEngineFactories({
      additionalFactories: { "grok-build": () => grok },
    });
    expect(factories["grok-build"]!()).toBe(grok);
  });
});
