// #11637, CLO A-2: the credential-broker flag is ON only when Flagsmith itself answered `true` for this workspace.
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const mockGetIdentityFlags = vi.fn();
vi.mock("flagsmith-nodejs", () => ({
  Flagsmith: vi.fn().mockImplementation(function (this: Record<string, unknown>) {
    this.getIdentityFlags = mockGetIdentityFlags;
  }),
}));
const mirrored = vi.hoisted(() => ({ reportSilentFallback: vi.fn(), mirrorWarnWithDebounce: vi.fn() }));
vi.mock("@/server/observability", () => mirrored);

import * as featureFlags from "@/lib/feature-flags/server";
import { resolveCredentialBrokerFlag } from "@/server/credential-broker/flag";

const WS = "22222222-2222-4222-8222-222222222222";
const ORIGINAL_ENV = process.env;

/** Flagsmith answers: the named features are on, every other one is off (an absent feature reads off). */
const answers = (...on: string[]) => mockGetIdentityFlags.mockResolvedValue({ isFeatureEnabled: (n: string) => on.includes(n) });

beforeEach(() => {
  process.env = { ...ORIGINAL_ENV, FLAGSMITH_ENVIRONMENT_KEY: "ser.test-key" };
  delete process.env.FLAG_CREDENTIAL_BROKER;
  mockGetIdentityFlags.mockReset();
  featureFlags.__resetFeatureFlagsForTests();
});
afterEach(() => {
  process.env = ORIGINAL_ENV;
});

describe("resolveCredentialBrokerFlag", () => {
  it("a live Flagsmith true for the workspace is ON", async () => {
    answers("credential-broker");
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: true });
    expect(mockGetIdentityFlags).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(mockGetIdentityFlags.mock.calls[0])).toContain(WS);
  });

  it("the feature is absent from the Flagsmith answer: off, even with the mirror at 1", async () => {
    process.env.FLAG_CREDENTIAL_BROKER = "1";
    answers("approval-queue");
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: false, subreason: "off" });
  });

  it("a feature the Flagsmith answer does not know (isFeatureEnabled throws): never on, even with the mirror at 1", async () => {
    process.env.FLAG_CREDENTIAL_BROKER = "1";
    mockGetIdentityFlags.mockResolvedValue({
      isFeatureEnabled: (n: string) => {
        if (n === "credential-broker") throw new Error("feature does not exist");
        return false;
      },
    });
    const r = await resolveCredentialBrokerFlag({ workspaceId: WS });
    expect(r.on).toBe(false);
  });

  it.each(["0", "1"])("Flagsmith failed and the mirror says %s: fell-back", async (mirror) => {
    process.env.FLAG_CREDENTIAL_BROKER = mirror;
    mockGetIdentityFlags.mockRejectedValue(new Error("timeout"));
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: false, subreason: "fell-back" });
  });

  it("no Flagsmith client configured and the mirror says 1: fell-back", async () => {
    delete process.env.FLAGSMITH_ENVIRONMENT_KEY;
    featureFlags.__resetFeatureFlagsForTests();
    process.env.FLAG_CREDENTIAL_BROKER = "1";
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: false, subreason: "fell-back" });
  });

  it.each([null, ""])("no workspace (%j): off without a read", async (workspaceId) => {
    answers("credential-broker");
    await expect(resolveCredentialBrokerFlag({ workspaceId })).resolves.toEqual({ on: false, subreason: "no-workspace" });
    expect(mockGetIdentityFlags).not.toHaveBeenCalled();
  });
});
