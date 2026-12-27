import { readFileSync } from "fs";
import { join } from "path";
import { describe, expect, it } from "vitest";
import { withProductionEnv } from "./helpers/opencode-test-env";
import {
  OPENCODE_BINARY_VERSION,
  OPENCODE_ENGINE_ID,
  OPENCODE_PRODUCTION_ROUTES,
  OPENCODE_SUBSCRIPTION_PROVIDER_IDS,
  buildOpencodeRouteDecisionEvent,
  enumerateOpencodeEligibility,
  isOpencodeRouteVerdict,
  resolveOpencodeRoute,
  resolveOpencodeRouteForTest,
  type OpencodeRoute,
} from "@/server/opencode-route-config";

// Updated for #14176/#14177/#14180: ENABLED fixtures must be proxy-shape
// (env shape fails closed until a per-provider gauntlet record exists),
// carry non-fixture modelIds (fixture ids are refused on enabled routes),
// and pass capWithinLimit:true (absent cap hook denies for ALL billing
// models). The old fixtures encoded the defective permissive behavior.
const confirmed = (over: Partial<OpencodeRoute> = {}): OpencodeRoute => ({
  routeId: "fixture-openai-byok",
  engineId: "opencode",
  providerId: "openai",
  modelId: "openai/gpt-synthetic#default",
  billingModel: "byok",
  registerCellState: "CONFIRMED",
  registerCellRef: "fixture-cell-3",
  euEligible: true,
  credentialEnvVar: "OPENAI_API_KEY",
  credentialShape: "proxy",
  proxyBaseUrl: "http://127.0.0.1:4010/v1",
  egressHosts: ["127.0.0.1"],
  ...over,
});

const byokRequest = (over: Partial<Parameters<typeof resolveOpencodeRouteForTest>[1]> = {}) => ({
  providerId: "openai", modelId: "openai/gpt-synthetic#default", billingModel: "byok" as const,
  // #14182: euTenant is REQUIRED — explicit false = non-EU baseline here.
  euTenant: false, capWithinLimit: true, ...over,
});

describe("opencode route config — default-deny chokepoint (Guard 1)", () => {
  it("fix2: reserved credential env var and cross-provider model prefix deny route_shape_invalid", () => {
    const clobber = resolveOpencodeRouteForTest(
      [confirmed({ credentialEnvVar: "PATH" })],
      byokRequest(),
    );
    expect(clobber).toEqual({ ok: false, code: "opencode_route_unavailable", reason: "route_shape_invalid" });
    const ld = resolveOpencodeRouteForTest(
      [confirmed({ credentialEnvVar: "LD_PRELOAD" })],
      byokRequest(),
    );
    expect(ld).toEqual({ ok: false, code: "opencode_route_unavailable", reason: "route_shape_invalid" });
    const crossProvider = resolveOpencodeRouteForTest(
      [confirmed({ modelId: "anthropic/claude-synthetic#default" })],
      byokRequest({ modelId: "anthropic/claude-synthetic#default" }),
    );
    expect(crossProvider).toEqual({ ok: false, code: "opencode_route_unavailable", reason: "route_shape_invalid" });
  });


  it("registers no customer route in production: every production route resolves disabled", () => {
    expect(OPENCODE_ENGINE_ID).toBe("opencode");
    expect(OPENCODE_PRODUCTION_ROUTES.length).toBeGreaterThan(0);
    for (const route of OPENCODE_PRODUCTION_ROUTES) {
      expect(route.registerCellState, route.routeId).not.toBe("CONFIRMED");
    }
    const rows = enumerateOpencodeEligibility(OPENCODE_PRODUCTION_ROUTES, { euTenant: false, capWithinLimit: true });
    expect(rows).toHaveLength(OPENCODE_PRODUCTION_ROUTES.length);
    expect(rows.every((r) => !r.eligible)).toBe(true);
    expect(rows.every((r) => typeof r.reason === "string" && r.reason.length > 0)).toBe(true);
    // #14222: no summary helper — the enumeration rows ARE the summary.
    expect(rows[0]).toEqual(expect.objectContaining({ eligible: false, reason: "register_unverified", registerCellState: "UNVERIFIED" }));
  });

  it("#14222 enumeration under settings facts (eu true / cap false) pins exact per-route reasons + blockers + registerCellState", () => {
    const rows = enumerateOpencodeEligibility(OPENCODE_PRODUCTION_ROUTES, { euTenant: true, capWithinLimit: false });
    expect(rows.map((r) => [r.routeId, r.reason, r.registerCellState, r.blockers])).toEqual([
      ["opencode-anthropic-model1", "register_unverified", "UNVERIFIED", ["register_unverified", "fixture_model", "cap_exceeded"]],
      ["opencode-anthropic-byok", "register_unverified", "UNVERIFIED", ["register_unverified", "fixture_model", "cap_exceeded", "credential_shape_env"]],
      ["opencode-openai-model1", "register_unverified", "UNVERIFIED", ["register_unverified", "fixture_model", "cap_exceeded"]],
      ["opencode-openai-byok", "register_unverified", "UNVERIFIED", ["register_unverified", "fixture_model", "cap_exceeded", "credential_shape_env"]],
      ["opencode-gemini-vertex-backstop", "register_unverified", "UNKNOWN", ["register_unverified", "fixture_model", "cap_exceeded"]],
      ["opencode-xai-model1", "register_unverified", "UNVERIFIED", ["register_unverified", "fixture_model", "residency", "cap_exceeded"]],
      ["opencode-deepseek-model1", "register_unverified", "EXCLUDED", ["register_unverified", "fixture_model", "residency", "cap_exceeded", "credential_shape_env"]],
      ["opencode-openrouter-byok", "register_unverified", "UNVERIFIED", ["register_unverified", "residency", "cap_exceeded", "credential_shape_env"]],
    ]);
  });

  it("#14225 production resolver accepts only a request and has no caller-table path", () => {
    // Production resolver is one-argument: a fixture route (non-production identity) cannot mint.
    expect(resolveOpencodeRoute.length).toBe(1);
    const fixture = resolveOpencodeRoute({
      providerId: "openai", modelId: "openai/gpt-synthetic#default", billingModel: "byok",
      euTenant: false, capWithinLimit: true,
    });
    expect(fixture).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "route_missing" });
    expect(isOpencodeRouteVerdict(fixture)).toBe(false);
    // A production identity still resolves deny against the frozen production table.
    const production = resolveOpencodeRoute({
      providerId: "openai", modelId: "openai/gpt-fixture", billingModel: "byok",
      euTenant: false, capWithinLimit: true,
    });
    expect(production).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "register_unverified" });
  });

  it("#14225 resolveOpencodeRouteForTest refuses outside a test environment", () => {
    expect(() => withProductionEnv(() => resolveOpencodeRouteForTest([confirmed()], byokRequest())))
      .toThrowError(expect.objectContaining({ code: "opencode_test_seam_forbidden" }));
  });

  it("#14225 production route rows are deep-frozen (array, row, egressHosts)", () => {
    expect(Object.isFrozen(OPENCODE_PRODUCTION_ROUTES)).toBe(true);
    // #14228 TD-F02: every row + egressHosts, not a row-0 sample.
    for (const row of OPENCODE_PRODUCTION_ROUTES) {
      expect(Object.isFrozen(row), row.routeId).toBe(true);
      expect(Object.isFrozen(row.egressHosts), row.routeId).toBe(true);
      expect(() => { (row as { registerCellState: string }).registerCellState = "CONFIRMED"; }).toThrow();
    }
    expect(OPENCODE_PRODUCTION_ROUTES[0]!.registerCellState).toBe("UNVERIFIED");
  });

  it("row 1: flipping a fixture cell to UNVERIFIED disables the route", () => {
    const routes = [confirmed(), confirmed({ routeId: "fixture-b", registerCellState: "UNVERIFIED" })];
    const r = resolveOpencodeRouteForTest(routes, byokRequest());
    expect(r.ok).toBe(true);
    const onlyUnverified = resolveOpencodeRouteForTest(
      [confirmed({ registerCellState: "UNVERIFIED" })],
      byokRequest(),
    );
    expect(onlyUnverified).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "register_unverified" });
  });

  it("row 3: a second subscription-billed route after a compliant first route is refused (independent expected set)", () => {
    // Expected denial set defined INDEPENDENTLY of the SUT (#14176): deleting
    // an id from the production list cannot shrink this loop.
    const EXPECTED_SUBSCRIPTION_DENIALS = ["opencode", "opencode-go"];
    expect([...OPENCODE_SUBSCRIPTION_PROVIDER_IDS].sort()).toEqual(EXPECTED_SUBSCRIPTION_DENIALS);
    const routes = [
      confirmed(),
      confirmed({ routeId: "fixture-sub", providerId: "opencode", modelId: "opencode/big-pickle", credentialEnvVar: "OPENCODE_ZEN_KEY" }),
      confirmed({ routeId: "fixture-go", providerId: "opencode-go", modelId: "opencode-go/some-model", credentialEnvVar: "OPENCODE_GO_KEY" }),
    ];
    for (const providerId of EXPECTED_SUBSCRIPTION_DENIALS) {
      const bad = routes.find((r) => r.providerId === providerId)!;
      expect(
        resolveOpencodeRouteForTest(routes, byokRequest({ providerId, modelId: bad.modelId })),
        providerId,
      ).toMatchObject({ ok: false, reason: "subscription_provider" });
      // Case/whitespace normalised before membership (#14180).
      expect(
        resolveOpencodeRouteForTest(routes, byokRequest({ providerId: ` ${providerId.toUpperCase()} `, modelId: bad.modelId })),
        providerId,
      ).toMatchObject({ ok: false, reason: "subscription_provider" });
    }
    const resolvable = enumerateOpencodeEligibility(routes, { euTenant: false, capWithinLimit: true });
    expect(resolvable.filter((r) => r.eligible).map((r) => r.providerId)).toEqual(["openai"]);
  });

  it("row 4: EU tenant data to a residency-ineligible route is refused despite enablement", () => {
    const routes = [confirmed({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", credentialEnvVar: "DEEPSEEK_API_KEY", euEligible: false, egressHosts: ["api.deepseek.com"] })];
    expect(
      resolveOpencodeRouteForTest(routes, byokRequest({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", euTenant: true })),
    ).toMatchObject({ ok: false, code: "opencode_route_unavailable", reason: "residency" });
    expect(
      resolveOpencodeRouteForTest(routes, byokRequest({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", euTenant: false })).ok,
    ).toBe(true);
    const prod = OPENCODE_PRODUCTION_ROUTES.find((r) => r.providerId === "deepseek")!;
    expect(prod.registerCellState).toBe("EXCLUDED");
    expect(prod.euEligible).toBe(false);
  });

  it("#14182 euTenant fail-closed: omission denies residency (CONFIRMED euEligible:false repro + euEligible:true); explicit true denies ineligible, explicit false allows", () => {
    const ineligible = [confirmed({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", credentialEnvVar: "DEEPSEEK_API_KEY", euEligible: false })];
    const omitted = byokRequest({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", euTenant: undefined as never });
    expect(resolveOpencodeRouteForTest(ineligible, omitted)).toMatchObject({ ok: false, reason: "residency" });
    // Omission denies even an EU-eligible route: unknown residency ≠ non-EU.
    expect(resolveOpencodeRouteForTest([confirmed()], byokRequest({ euTenant: undefined as never })))
      .toMatchObject({ ok: false, reason: "residency" });
    expect(resolveOpencodeRouteForTest(ineligible, byokRequest({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", euTenant: true })))
      .toMatchObject({ ok: false, reason: "residency" });
    expect(resolveOpencodeRouteForTest(ineligible, byokRequest({ providerId: "deepseek", modelId: "deepseek/deepseek-chat", euTenant: false })).ok).toBe(true);
  });

  it("#14182 branded verdict: resolver-minted passes, fabricated/spread look-alikes fail", () => {
    const ok = resolveOpencodeRouteForTest([confirmed()], byokRequest());
    expect(ok.ok).toBe(true);
    expect(isOpencodeRouteVerdict(ok)).toBe(true);
    expect(isOpencodeRouteVerdict({ ok: true, route: confirmed() })).toBe(false);
    if (ok.ok) expect(isOpencodeRouteVerdict({ ...ok })).toBe(false);
    expect(isOpencodeRouteVerdict(true)).toBe(false);
    expect(isOpencodeRouteVerdict(undefined)).toBe(false);
  });

  it("billing model is part of route identity: BYOK never resolves a Model-1 route", () => {
    const routes = [confirmed({ billingModel: "model1" })];
    expect(
      resolveOpencodeRouteForTest(routes, byokRequest()),
    ).toMatchObject({ ok: false, reason: "route_missing" });
  });

  it("founder cap: absent hook denies for ALL billing models; explicit false denies (#14180)", () => {
    expect(
      resolveOpencodeRouteForTest([confirmed()], byokRequest({ capWithinLimit: undefined })),
    ).toMatchObject({ ok: false, reason: "cap_exceeded" });
    expect(
      resolveOpencodeRouteForTest([confirmed({ billingModel: "model1" })], byokRequest({ billingModel: "model1", capWithinLimit: undefined })),
    ).toMatchObject({ ok: false, reason: "cap_exceeded" });
    expect(
      resolveOpencodeRouteForTest([confirmed()], byokRequest({ capWithinLimit: false })),
    ).toMatchObject({ ok: false, reason: "cap_exceeded" });
  });

  it("env-shape delivery fails closed until a per-provider gauntlet record exists (#14177)", () => {
    expect(
      resolveOpencodeRouteForTest([confirmed({ credentialShape: "env", proxyBaseUrl: undefined })], byokRequest()),
    ).toMatchObject({ ok: false, reason: "credential_shape_env" });
  });

  it("fixture-suffixed and empty modelIds are refused on enabled routes (#14180)", () => {
    expect(
      resolveOpencodeRouteForTest([confirmed({ modelId: "openai/gpt-fixture" })], byokRequest({ modelId: "openai/gpt-fixture" })),
    ).toMatchObject({ ok: false, reason: "fixture_model" });
    expect(
      resolveOpencodeRouteForTest([confirmed({ modelId: "openai/gpt-fixture#default" })], byokRequest({ modelId: "openai/gpt-fixture#default" })),
    ).toMatchObject({ ok: false, reason: "fixture_model" });
    expect(
      resolveOpencodeRouteForTest([confirmed()], byokRequest({ modelId: "" })),
    ).toMatchObject({ ok: false, reason: "fixture_model" });
  });

  it("customer dataClass is refused by the resolver itself (synthetic-only qualification)", () => {
    expect(
      resolveOpencodeRouteForTest([confirmed()], byokRequest({ dataClass: "customer" })),
    ).toMatchObject({ ok: false, reason: "qualification_unavailable" });
  });

  it("provider ids are normalised (trim+lowercase) before route matching", () => {
    expect(resolveOpencodeRouteForTest([confirmed()], byokRequest({ providerId: " OpenAI " })).ok).toBe(true);
  });

  it("FR3 any-model: two different fake providers both resolve with their own model strings", () => {
    const a = confirmed();
    const b = confirmed({
      routeId: "fixture-b", providerId: "provider-b", modelId: "provider-b/model-b#variant-x",
      credentialEnvVar: "PROVIDER_B_API_KEY", egressHosts: ["api.provider-b.example"],
    });
    expect(resolveOpencodeRouteForTest([a, b], byokRequest()))
      .toMatchObject({ ok: true, route: { modelId: "openai/gpt-synthetic#default" } });
    expect(resolveOpencodeRouteForTest([a, b], byokRequest({ providerId: "provider-b", modelId: "provider-b/model-b#variant-x" })))
      .toMatchObject({ ok: true, route: { modelId: "provider-b/model-b#variant-x" } });
  });

  it("FR7: route-decision audit event carries the full field set, enabled recorded, no credential material", () => {
    const route = confirmed();
    const ev = buildOpencodeRouteDecisionEvent({
      route, dataClass: "synthetic", credentialSource: "byok", enabled: true,
      tenantId: "ws-1", runId: "run-1",
    });
    expect(ev).toEqual({
      feature: "opencode-harness",
      op: "route-decision",
      routeId: "fixture-openai-byok",
      engineId: "opencode",
      providerId: "openai",
      modelId: "openai/gpt-synthetic#default",
      billingModel: "byok",
      registerCellState: "CONFIRMED",
      credentialSource: "byok",
      dataClass: "synthetic",
      enabled: true,
      tenantId: "ws-1",
      runId: "run-1",
    });
    expect(JSON.stringify(ev)).not.toContain("OPENAI_API_KEY");
    const denied = buildOpencodeRouteDecisionEvent({
      route, dataClass: "synthetic", credentialSource: "byok", enabled: false, reason: "register_unverified",
    });
    expect(denied.enabled).toBe(false);
    expect(denied.reason).toBe("register_unverified");
  });
});

describe("register.md ↔ route-config parity (#14180)", () => {
  const registerPath = join(
    __dirname, "..", "..", "..",
    "knowledge-base/project/specs/archive/20261214-182458-feat-cloud-harness-sandbox-eligibility/vendor-confirmations/register.md",
  );
  const openrouterRegisterPath = join(
    __dirname, "..", "..", "..",
    "knowledge-base/project/specs/archive/20261223-121353-feat-openrouter-hosted-opencode/vendor-confirmations/register.md",
  );

  /** Outcome-cell leading token per register row #, parsed by column —
   *  never the Effect cell (which contains literal "CONFIRMED →" text). */
  function outcomeTokenByRow(path: string): Map<number, string> {
    const md = readFileSync(path, "utf8");
    const rows = new Map<number, string>();
    for (const line of md.split("\n")) {
      const m = line.match(/^\|\s*(\d+)\s*\|/);
      if (!m) continue;
      const cells = line.split("|").map((c) => c.trim());
      // cells: ["", #, Cell, Question, Letter, Sent, Gate, Outcome, Effect, ""]
      const outcome = cells[7] ?? "";
      const token = outcome.replace(/^[*`\s]+/, "").match(/^[A-Z]+/)?.[0] ?? "";
      rows.set(Number(m[1]), token);
    }
    return rows;
  }

  it("every register#N-ref'd production route mirrors its register Outcome cell", () => {
    const outcomes = outcomeTokenByRow(registerPath);
    const openrouterOutcomes = outcomeTokenByRow(openrouterRegisterPath);
    expect(outcomes.size).toBeGreaterThanOrEqual(7);
    expect(openrouterOutcomes.size).toBeGreaterThanOrEqual(1);
    const tokenToState: Record<string, string> = {
      CONFIRMED: "CONFIRMED",
      EXCLUDED: "EXCLUDED",
      UNVERIFIED: "UNVERIFIED",
      // SENT/REPLIED = awaiting substantive answer ⇒ still UNVERIFIED.
      SENT: "UNVERIFIED",
      REPLIED: "UNVERIFIED",
    };
    let checked = 0;
    for (const route of OPENCODE_PRODUCTION_ROUTES) {
      const orMatch = route.registerCellRef.match(/^openrouter-register#(\d+)$/);
      if (orMatch) {
        const row = Number(orMatch[1]);
        const token = openrouterOutcomes.get(row);
        expect(token, `openrouter register row #${row} outcome token`).toBeTruthy();
        expect(route.registerCellState, `${route.routeId} vs openrouter-register#${row} (${token})`).toBe(tokenToState[token!] ?? token);
        checked += 1;
        continue;
      }
      const m = route.registerCellRef.match(/^register#(\d+)$/);
      if (!m) {
        // Documented-surface backstop: explicitly no register cell.
        expect(route.registerCellRef).toBe("documented-surface");
        continue;
      }
      const row = Number(m[1]);
      const token = outcomes.get(row);
      expect(token, `register row #${row} outcome token`).toBeTruthy();
      expect(route.registerCellState, `${route.routeId} vs register#${row} (${token})`).toBe(tokenToState[token!] ?? token);
      checked += 1;
    }
    expect(checked).toBeGreaterThanOrEqual(7);
    // OpenRouter BYOK row stays UNVERIFIED and non-EU in PR B.
    const openrouterRoute = OPENCODE_PRODUCTION_ROUTES.find((r) => r.routeId === "opencode-openrouter-byok");
    expect(openrouterRoute).toMatchObject({
      providerId: "openrouter",
      modelId: "openrouter/deepseek/deepseek-v4.1-flash",
      billingModel: "byok",
      registerCellState: "UNVERIFIED",
      registerCellRef: "openrouter-register#1",
      euEligible: false,
      credentialEnvVar: "OPENROUTER_API_KEY",
      credentialShape: "env",
      egressHosts: ["openrouter.ai"],
    });
    // OpenAI counter-order pinned: BYOK is #3, Model-1 is #4.
    expect(OPENCODE_PRODUCTION_ROUTES.find((r) => r.providerId === "openai" && r.billingModel === "byok")?.registerCellRef).toBe("register#3");
    expect(OPENCODE_PRODUCTION_ROUTES.find((r) => r.providerId === "openai" && r.billingModel === "model1")?.registerCellRef).toBe("register#4");
    // xAI BYOK row removed (#14181): register#6 has no production route.
    expect(OPENCODE_PRODUCTION_ROUTES.some((r) => r.registerCellRef === "register#6")).toBe(false);
    expect(outcomes.has(6)).toBe(true);
  });
});

describe("synthetic qualification binding (#14180)", () => {
  it("expiry is finite and bound to the pinned binary version; capabilities use the registry-required token", async () => {
    const { listReviewedEngineDefinitions, OPENCODE_ADAPTER_VERSION, OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT } =
      await import("@/server/agent-engine-reviewed-definitions");
    const def = listReviewedEngineDefinitions().find((d) => d.id === OPENCODE_ENGINE_ID)!;
    expect(def).toBeTruthy();
    expect(OPENCODE_ADAPTER_VERSION).toBe(`opencode-v${OPENCODE_BINARY_VERSION}`);
    expect(def.version).toBe(OPENCODE_ADAPTER_VERSION);
    const q = def.qualifications[0]!;
    expect(q.adapterVersion).toBe(OPENCODE_ADAPTER_VERSION);
    expect(Number.isFinite(q.expiresAt)).toBe(true);
    expect(q.expiresAt).toBe(OPENCODE_SYNTHETIC_QUALIFICATION_EXPIRES_AT);
    expect(q.expiresAt).toBeLessThan(Number.MAX_SAFE_INTEGER);
    expect(q.capabilities.streaming).toBe("verified");
    expect(q.capabilities.cancellation).toBe("verified");
    expect(q.capabilities.continuation).toBe("verified");
  });
});

describe("dead-export census (#14188 Phase 6, #14222)", () => {
  it("retired enumeration helpers have zero references in server/ and app/", async () => {
    const { readdirSync, readFileSync } = await import("fs");
    const retired = ["enumerateResolvableOpencodeRoutes", "describeOpencodeEligibility"];
    const hits: string[] = [];
    const walk = (dir: string): void => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) walk(p);
        else if (e.isFile() && (e.name.endsWith(".ts") || e.name.endsWith(".tsx"))
          && retired.some((n) => readFileSync(p, "utf8").includes(n))) hits.push(p);
      }
    };
    walk(join(__dirname, "..", "server"));
    walk(join(__dirname, "..", "app"));
    expect(hits).toEqual([]);
  });
});

describe("Stage-1 PR B W03 — synthetic OpenRouter route & egress evidence fixtures", () => {
  it("production OpenRouter route fails closed (UNVERIFIED + non-EU + env shape) and egress evidence fails closed", async () => {
    const { resolveReviewedOpencodeEgressEvidence, resolveReviewedOpencodeEgressEvidenceForTest } =
      await import("@/server/opencode-egress-evidence");

    expect(
      resolveOpencodeRoute({
        providerId: "openrouter",
        modelId: "openrouter/deepseek/deepseek-v4.1-flash",
        billingModel: "byok",
        euTenant: false,
        capWithinLimit: true,
      }),
    ).toEqual({
      ok: false,
      code: "opencode_route_unavailable",
      reason: "register_unverified",
    });

    expect(() =>
      resolveReviewedOpencodeEgressEvidence({
        providerId: "openrouter",
        modelId: "openrouter/deepseek/deepseek-v4.1-flash",
        authMode: "byok",
        dataClass: "synthetic",
      }),
    ).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));

    // Synthetic fixture lookup succeeds only for matching exact host + synthetic class
    const syntheticRecords = [
      {
        routeId: "opencode-openrouter-byok",
        dataClass: "synthetic" as const,
        endpoint: "https://openrouter.ai/api/v1",
        vendorDpaStatus: "verified" as const,
        transferGeography: "scc" as const,
        deletionSupport: "verified" as const,
        approvalRequired: false,
      },
    ];
    const syntheticEvidence = resolveReviewedOpencodeEgressEvidenceForTest(
      {
        providerId: "openrouter",
        modelId: "openrouter/deepseek/deepseek-v4.1-flash",
        authMode: "byok",
        dataClass: "synthetic",
      },
      syntheticRecords,
    );
    expect(syntheticEvidence.allowedHosts).toEqual(["openrouter.ai"]);
    expect(syntheticEvidence.acceptedDataClasses).toEqual(["synthetic"]);

    // Negative controls: customer dataClass and unapproved host both fail closed
    expect(() =>
      resolveReviewedOpencodeEgressEvidenceForTest(
        {
          providerId: "openrouter",
          modelId: "openrouter/deepseek/deepseek-v4.1-flash",
          authMode: "byok",
          dataClass: "customer",
        },
        syntheticRecords,
      ),
    ).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
    expect(() =>
      resolveReviewedOpencodeEgressEvidenceForTest(
        {
          providerId: "openrouter",
          modelId: "openrouter/deepseek/deepseek-v4.1-flash",
          authMode: "byok",
          dataClass: "synthetic",
        },
        [{ ...syntheticRecords[0]!, endpoint: "https://evil.openrouter.ai.example/api/v1" }],
      ),
    ).toThrowError(expect.objectContaining({ code: "opencode_egress_evidence_unavailable" }));
  });
});
