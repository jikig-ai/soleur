import { describe, expect, it, vi } from "vitest";
import { composeReviewedEngineFactories } from "@/server/agent-engine-adapter-composition";
import { resolveOpencodeRoute, type OpencodeRoute } from "@/server/opencode-route-config";

// #14182: composition consumes a resolver-minted BRANDED verdict, not a boolean.
const fixtureRoute: OpencodeRoute = {
  routeId: "fixture", engineId: "opencode", providerId: "openai",
  modelId: "openai/gpt-synthetic#default", billingModel: "byok",
  registerCellState: "CONFIRMED", registerCellRef: "fixture", euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY", credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1", egressHosts: ["127.0.0.1"],
};
const mintedVerdict = () => {
  const res = resolveOpencodeRoute([fixtureRoute], {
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

  it("registers opencode ONLY with a resolver-minted branded verdict (#14176/#14182)", () => {
    const oc = {} as never;
    const withDeps = {
      opencodeTransport: {} as never,
      opencodeAuth: {} as never,
      createOpencode: () => oc,
    };
    // transport+auth possession alone never suffices
    expect(composeReviewedEngineFactories(withDeps).opencode).toBeUndefined();
    // the old plain-boolean gate is gone: `true` (cast) is not a verdict
    expect(composeReviewedEngineFactories({ ...withDeps, opencodeVerdict: true as never }).opencode).toBeUndefined();
    // a forged look-alike verdict is rejected typed (brand, not shape)
    expect(composeReviewedEngineFactories({ ...withDeps, opencodeVerdict: { ok: true, route: fixtureRoute } as never }).opencode).toBeUndefined();
    expect(composeReviewedEngineFactories({ ...withDeps, opencodeVerdict: mintedVerdict() }).opencode!()).toBe(oc);
    // verdict but missing a dependency ⇒ still omitted
    expect(composeReviewedEngineFactories({ opencodeVerdict: mintedVerdict(), opencodeTransport: {} as never }).opencode).toBeUndefined();
    expect(composeReviewedEngineFactories({ opencodeVerdict: mintedVerdict(), opencodeAuth: {} as never }).opencode).toBeUndefined();
  });

  // #14228 FIX-2: composition is engine-agnostic — an additionalFactories
  // opencode key registers like any other; the smuggled-opencode refusal
  // lives solely in the OpenCode runtime guard (pinned through the public
  // factory in opencode-production-seams.test.ts).
  it("#14228 composition registers an additionalFactories opencode key (runtime guard owns refusal)", () => {
    const supplied = {} as never;
    const factories = composeReviewedEngineFactories({
      additionalFactories: { opencode: () => supplied },
    });
    expect(factories.opencode!()).toBe(supplied);
  });

  it("registers a future engine through an additive factory map", () => {
    const grok = {} as never;
    const factories = composeReviewedEngineFactories({
      additionalFactories: { "grok-build": () => grok },
    });
    expect(factories["grok-build"]!()).toBe(grok);
  });
});
