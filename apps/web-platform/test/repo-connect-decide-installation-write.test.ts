import { beforeEach, describe, expect, test, vi } from "vitest";

const { mockResolveOwning, mockResolveReachable, mockReportSilentFallback } = vi.hoisted(() => ({
  mockResolveOwning: vi.fn(),
  mockResolveReachable: vi.fn(),
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/server/reachable-installations", () => ({
  resolveOwningInstallationForRepoDetailed: mockResolveOwning,
  resolveReachableInstallationIdsDetailed: mockResolveReachable,
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

import { decideInstallationWriteForWorkspace } from "@/server/repo-connect-responses";

function serviceWithRepoUrl(repoUrl: string | null) {
  return {
    from: () => ({
      select: () => ({
        eq: () => ({
          maybeSingle: async () => ({ data: { repo_url: repoUrl }, error: null }),
        }),
      }),
    }),
  } as never;
}

const base = {
  workspaceId: "ws-synthetic",
  userId: "user-synthetic",
  candidateInstallationId: 4242,
  feature: "repo-detect",
};

describe("decideInstallationWriteForWorkspace — identity read", () => {
  beforeEach(() => vi.clearAllMocks());

  test("a failed identity read is indeterminate, never a refusal, and runs no GitHub check", async () => {
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: false },
    });
    expect(decision).toEqual({ kind: "indeterminate", stage: "identity" });
    expect(mockResolveReachable).not.toHaveBeenCalled();
    expect(mockResolveOwning).not.toHaveBeenCalled();
  });

  test("a verified absence of a login is still a refusal", async () => {
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: true, login: null },
    });
    expect(decision).toEqual({ kind: "refuse", outcome: "identity-required" });
  });

  test("a covered-probe fault is refused like not-visible and reported to Sentry", async () => {
    mockResolveReachable.mockResolvedValue({ ids: [1], membershipIds: [1], membershipDegraded: false });
    mockResolveOwning.mockResolvedValue({ outcome: "indeterminate", stage: "covered-probe" });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: true, login: "synthetic-user" },
    });
    expect(decision).toEqual({ kind: "refuse", outcome: "not-visible" });
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ tags: { stage: "covered-probe" } }),
    );
  });

  test("another indeterminate stage stays indeterminate", async () => {
    mockResolveReachable.mockResolvedValue({ ids: [1], membershipIds: [1], membershipDegraded: false });
    mockResolveOwning.mockResolvedValue({ outcome: "indeterminate", stage: "lookup" });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: true, login: "synthetic-user" },
    });
    expect(decision).toEqual({ kind: "indeterminate", stage: "lookup" });
  });
});
