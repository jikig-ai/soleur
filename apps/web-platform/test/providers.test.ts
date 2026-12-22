import { describe, test, expect } from "vitest";
import {
  PROVIDER_CONFIG,
  EXCLUDED_FROM_SERVICES_UI,
  SERVICE_PROVIDERS,
  CONNECTED_SERVICES_UI_PROVIDERS,
} from "../server/providers";

describe("PROVIDER_CONFIG", () => {
  test("has 16 providers (including rollout-hidden openrouter)", () => {
    expect(Object.keys(PROVIDER_CONFIG).length).toBe(16);
    expect(PROVIDER_CONFIG.openrouter).toEqual({
      envVar: "OPENROUTER_API_KEY",
      category: "llm",
      label: "OpenRouter",
      rolloutHidden: true,
    });
  });

  test("every provider has envVar, category, and label", () => {
    for (const [provider, config] of Object.entries(PROVIDER_CONFIG)) {
      expect(config.envVar, `${provider} missing envVar`).toBeTruthy();
      expect(config.category, `${provider} missing category`).toBeTruthy();
      expect(config.label, `${provider} missing label`).toBeTruthy();
    }
  });

  test("env var names are unique", () => {
    const envVars = Object.values(PROVIDER_CONFIG).map((c) => c.envVar);
    expect(new Set(envVars).size).toBe(envVars.length);
  });

  test("categories are valid", () => {
    const validCategories = new Set(["llm", "infrastructure", "social"]);
    for (const config of Object.values(PROVIDER_CONFIG)) {
      expect(validCategories.has(config.category)).toBe(true);
    }
  });
});

describe("EXCLUDED_FROM_SERVICES_UI", () => {
  test("excludes bedrock and vertex only (T1/T46: untouched by openrouter)", () => {
    expect([...EXCLUDED_FROM_SERVICES_UI].sort()).toEqual(["bedrock", "vertex"]);
    expect(EXCLUDED_FROM_SERVICES_UI.has("openrouter")).toBe(false);
  });

  test("does not exclude anthropic", () => {
    expect(EXCLUDED_FROM_SERVICES_UI.has("anthropic")).toBe(false);
  });
});

describe("SERVICE_PROVIDERS", () => {
  test("has 14 providers (16 minus bedrock and vertex)", () => {
    expect(SERVICE_PROVIDERS.length).toBe(14);
  });

  test("does not include bedrock or vertex", () => {
    expect(SERVICE_PROVIDERS).not.toContain("bedrock");
    expect(SERVICE_PROVIDERS).not.toContain("vertex");
  });

  test("includes anthropic, openrouter, and all service providers", () => {
    expect(SERVICE_PROVIDERS).toContain("anthropic");
    expect(SERVICE_PROVIDERS).toContain("openrouter");
    expect(SERVICE_PROVIDERS).toContain("cloudflare");
    expect(SERVICE_PROVIDERS).toContain("stripe");
    expect(SERVICE_PROVIDERS).toContain("bluesky");
  });
});

describe("CONNECTED_SERVICES_UI_PROVIDERS (CTO T46)", () => {
  test("has 13 visible providers (filters out rolloutHidden openrouter fail-closed)", () => {
    expect(CONNECTED_SERVICES_UI_PROVIDERS.length).toBe(13);
    expect(CONNECTED_SERVICES_UI_PROVIDERS).not.toContain("openrouter");
    expect(CONNECTED_SERVICES_UI_PROVIDERS).not.toContain("bedrock");
    expect(CONNECTED_SERVICES_UI_PROVIDERS).not.toContain("vertex");
    expect(CONNECTED_SERVICES_UI_PROVIDERS).toContain("anthropic");
    expect(CONNECTED_SERVICES_UI_PROVIDERS).toContain("openai");
  });
});
