import { beforeEach, describe, expect, test, vi } from "vitest";

const { mockCheckBindingAuthority, mockReportSilentFallback } = vi.hoisted(() => ({
  mockCheckBindingAuthority: vi.fn(),
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: mockCheckBindingAuthority,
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
  feature: "repo-detect" as const,
};

describe("decideInstallationWriteForWorkspace — checkBindingAuthority delegation", () => {
  beforeEach(() => vi.clearAllMocks());

  test("a failed identity read is indeterminate, never a refusal", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "identity-unavailable" });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: false },
    });
    expect(decision).toEqual({ kind: "indeterminate", stage: "identity" });
    expect(mockCheckBindingAuthority).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        userId: "user-synthetic",
        owner: "synthetic-owner",
        repo: "synthetic-repo",
        feature: "repo-detect",
        identity: { ok: false },
      }),
    );
  });

  test("a verified absence of a login is still a refusal", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "identity-required" });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: true, login: null },
    });
    expect(decision).toEqual({ kind: "refuse", outcome: "identity-required" });
  });

  test("a covered-probe fault is refused like not-visible and reported to Sentry", async () => {
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "covered-probe" });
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
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "indeterminate", stage: "lookup" });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/synthetic-owner/synthetic-repo"),
      identity: { ok: true, login: "synthetic-user" },
    });
    expect(decision).toEqual({ kind: "indeterminate", stage: "lookup" });
  });

  test("threads caller-provided signal to checkBindingAuthority and matches owned installId", async () => {
    const ac = new AbortController();
    mockCheckBindingAuthority.mockResolvedValue({ outcome: "owned", installId: 4242 });
    const decision = await decideInstallationWriteForWorkspace({
      ...base,
      service: serviceWithRepoUrl("https://github.com/Synthetic-Owner/Synthetic-Repo"),
      identity: { ok: true, login: "synthetic-user" },
      signal: ac.signal,
    });
    expect(decision).toEqual({
      kind: "write",
      repoUrl: "https://github.com/Synthetic-Owner/Synthetic-Repo",
    });
    expect(mockCheckBindingAuthority).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        signal: ac.signal,
        owner: "Synthetic-Owner",
        repo: "Synthetic-Repo",
      }),
    );
  });
});
