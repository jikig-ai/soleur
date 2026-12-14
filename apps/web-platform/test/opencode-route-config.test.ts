import { describe, expect, it } from "vitest";
import {
  OPENCODE_ENGINE_ID,
  OPENCODE_PRODUCTION_ROUTES,
  OPENCODE_SUBSCRIPTION_PROVIDER_IDS,
  buildOpencodeRouteDecisionEvent,
  enumerateResolvableOpencodeRoutes,
  resolveOpencodeRoute,
  type OpencodeRoute,
} from "@/server/opencode-route-config";

const confirmed = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture-openai-byok",
  engineId: "opencode",
  providerId: "openai",
  modelId: "openai/gpt-fixture#default",
  billingModel: "byok",
  registerCellState: "CONFIRMED",
  registerCellRef: "fixture-cell-3",
  euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY",
  credentialShape: "env",
  egressHosts: ["api.openai.com"],
  ...over,
});

describe("opencode route config — default-deny chokepoint (Guard 1)", () => {
  it("registers no customer route in production: every production route resolves disabled", () => {
    expect(OPENCODE_ENGINE_ID).toBe("opencode");
    expect(OPENCODE_PRODUCTION_ROUTES.length).toBeGreaterThan(0);
    for (const route of OPENCODE_PRODUCTION_ROUTES) {
      expect(route.registerCellState, route.routeId).not.toBe("CONFIRMED");
    }
    expect(enumerateResolvableOpencodeRoutes(OPENCODE_PRODUCTION_ROUTES)).toEqual([]);
  });

  it("row 1: flipping a fixture cell to UNVERIFIED disables the route", () => {
    const routes = [confirmed(), confirmed({ routeId: "fixture-b", registerCellState: "UNVERIFIED" })];
    const r = resolveOpencodeRoute(routes, {
      providerId: "openai", modelId: "openai/gpt-fixture#default", billingModel: "byok",
    });
    // exact model match still resolves the CONFIRMED route; the unverified twin is a different routeId
    expect(r.ok).toBe(true);
    const onlyUnverified = resolveOpencodeRoute(
      [confirmed({ registerCellState: "UNVERIFIED" })],
      { providerId: "openai", modelId: "openai/gpt-fixture#default", billingModel: "byok" },
    );
    expect(onlyUnverified).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "register_unverified" });
  });

  it("row 3: a second subscription-billed route after a compliant first route is refused", () => {
    const routes = [
      confirmed(),
      confirmed({ routeId: "fixture-sub", providerId: "opencode", modelId: "opencode/big-pickle", credentialEnvVar: "OPENCODE_ZEN_KEY" }),
      confirmed({ routeId: "fixture-go", providerId: "opencode-go", modelId: "opencode-go/some-model", credentialEnvVar: "OPENCODE_GO_KEY" }),
    ];
    for (const providerId of OPENCODE_SUBSCRIPTION_PROVIDER_IDS) {
      const bad = routes.find((r) => r.providerId === providerId)!;
      expect(
        resolveOpencodeRoute(routes, { providerId, modelId: bad.modelId, billingModel: "byok" }),
        providerId,
      ).toMatchObject({ ok: false, reason: "subscription_provider" });
    }
    // enumeration over the fixture table never yields a subscription provider
    const resolvable = enumerateResolvableOpencodeRoutes(routes);
    expect(resolvable.map((r) => r.providerId)).toEqual(["openai"]);
  });

  it("row 4: EU tenant data to a residency-ineligible route is refused despite enablement", () => {
    const routes = [confirmed({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", credentialEnvVar: "DEEPSEEK_API_KEY", euEligible: false, egressHosts: ["api.deepseek.com"] })];
    expect(
      resolveOpencodeRoute(routes, { providerId: "deepseek", modelId: "deepseek/deepseek-chat", billingModel: "byok", euTenant: true }),
    ).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "residency" });
    expect(
      resolveOpencodeRoute(routes, { providerId: "deepseek", modelId: "deepseek/deepseek-chat", billingModel: "byok", euTenant: false }).ok,
    ).toBe(true);
    // deepseek production route is EXCLUDED + EU-ineligible
    const prod = OPENCODE_PRODUCTION_ROUTES.find((r) => r.providerId === "deepseek")!;
    expect(prod.registerCellState).toBe("EXCLUDED");
    expect(prod.euEligible).toBe(false);
  });

  it("billing model is part of route identity: BYOK never resolves a Model-1 route", () => {
    const routes = [confirmed({ billingModel: "model1" })];
    expect(
      resolveOpencodeRoute(routes, { providerId: "openai", modelId: "openai/gpt-fixture#default", billingModel: "byok" }),
    ).toMatchObject({ ok: false, reason: "route_missing" });
  });

  it("founder cap pre-check hook failing closed disables dispatch", () => {
    expect(
      resolveOpencodeRoute([confirmed()], {
        providerId: "openai", modelId: "openai/gpt-fixture#default", billingModel: "byok", capWithinLimit: false,
      }),
    ).toMatchObject({ ok: false, reason: "cap_exceeded" });
  });

  it("FR3 any-model: two different fake providers both resolve with their own model strings", () => {
    const a = confirmed();
    const b = confirmed({
      routeId: "fixture-b", providerId: "provider-b", modelId: "provider-b/model-b#variant-x",
      credentialEnvVar: "PROVIDER_B_API_KEY", egressHosts: ["api.provider-b.example"],
    });
    expect(resolveOpencodeRoute([a, b], { providerId: "openai", modelId: "openai/gpt-fixture#default", billingModel: "byok" }))
      .toMatchObject({ ok: true, route: { modelId: "openai/gpt-fixture#default" } });
    expect(resolveOpencodeRoute([a, b], { providerId: "provider-b", modelId: "provider-b/model-b#variant-x", billingModel: "byok" }))
      .toMatchObject({ ok: true, route: { modelId: "provider-b/model-b#variant-x" } });
  });

  it("FR7: route-decision audit event carries the full field set and no credential material", () => {
    const route = confirmed();
    const ev = buildOpencodeRouteDecisionEvent({
      route, dataClass: "synthetic", credentialSource: "byok", enabled: true,
    });
    expect(ev).toEqual({
      feature: "opencode-harness",
      op: "route-decision",
      routeId: "fixture-openai-byok",
      engineId: "opencode",
      providerId: "openai",
      modelId: "openai/gpt-fixture#default",
      billingModel: "byok",
      registerCellState: "CONFIRMED",
      credentialSource: "byok",
      dataClass: "synthetic",
    });
    expect(JSON.stringify(ev)).not.toContain("OPENAI_API_KEY");
  });
});
