// #11637, CLO A-2: an unreadable flag is off, and any answer that is not exactly { value: true, fellBack: false } is off.
import { describe, expect, it, vi } from "vitest";

const read = vi.hoisted(() => vi.fn());
vi.mock("@/lib/feature-flags/server", () => ({ readCredentialBrokerFlagDetailed: read }));

import { resolveCredentialBrokerFlag } from "@/server/credential-broker/flag";

const WS = "22222222-2222-4222-8222-222222222222";

describe("resolveCredentialBrokerFlag on an unreadable or odd answer", () => {
  it("the identity is the constant broker id and the workspace: no person id reaches the flag service", async () => {
    read.mockResolvedValueOnce({ value: false, fellBack: false });
    await resolveCredentialBrokerFlag({ workspaceId: WS });
    expect(read.mock.calls[0]).toEqual([{ userId: "credential-broker", role: "prd", orgId: WS, email: null, subscriptionStatus: null }]);
  });

  it.each([
    ["sync throw", () => read.mockImplementationOnce(() => { throw new Error("canary"); })],
    ["rejection", () => read.mockRejectedValueOnce(new Error("canary"))],
  ])("%s: read-failed", async (_n, arm) => {
    arm();
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: false, subreason: "read-failed" });
  });

  it.each([
    [{ value: "true", fellBack: false }, "off"],
    [{ value: 1, fellBack: false }, "off"],
    [{ value: true, fellBack: undefined }, "fell-back"],
    [{ value: true, fellBack: true }, "fell-back"],
  ])("%j: %s", async (answer, subreason) => {
    read.mockResolvedValueOnce(answer);
    await expect(resolveCredentialBrokerFlag({ workspaceId: WS })).resolves.toEqual({ on: false, subreason });
  });
});
