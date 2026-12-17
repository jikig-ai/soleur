import { describe, test, expect, vi, beforeEach } from "vitest";

// The GitHub helpers are mocked by module; their own fetch-level contracts are
// covered in test/github-app-repo-authz.test.ts.
const {
  mockFindInstallationForLoginDetailed,
  mockFindRepoInstallation,
  mockCheckCallerRepoWriteAccess,
  mockGenerateInstallationToken,
  mockProbeOrgMembership,
  mockCheckRepoAccess,
  mockReportSilentFallback,
} = vi.hoisted(() => ({
  mockFindInstallationForLoginDetailed: vi.fn(),
  mockFindRepoInstallation: vi.fn(),
  mockCheckCallerRepoWriteAccess: vi.fn(),
  mockGenerateInstallationToken: vi.fn(),
  mockProbeOrgMembership: vi.fn(),
  mockCheckRepoAccess: vi.fn(),
  mockReportSilentFallback: vi.fn(),
}));

vi.mock("@/server/github-app", () => ({
  findInstallationForLoginDetailed: mockFindInstallationForLoginDetailed,
  findRepoInstallation: mockFindRepoInstallation,
  checkCallerRepoWriteAccess: mockCheckCallerRepoWriteAccess,
  generateInstallationToken: mockGenerateInstallationToken,
  probeOrgMembership: mockProbeOrgMembership,
  checkRepoAccess: mockCheckRepoAccess,
}));

vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));

import {
  resolveReachableInstallationIds,
  resolveReachableInstallationIdsDetailed,
  resolveOwningInstallationForRepoDetailed,
  resolveOwningInstallationForRepo,
  resolveOwningInstallationForRepoSweepLegacy,
  type ReachableSet,
} from "@/server/reachable-installations";

type MembershipRow = {
  workspaces:
    | { github_installation_id: number | null }
    | { github_installation_id: number | null }[]
    | null;
};

// Service-client mock. The workspace_members chain records the
// `.eq("user_id", <id>)` call so the scoping test can assert it.
function makeService(opts: {
  memberships?: MembershipRow[];
  membershipError?: unknown;
  membershipThrows?: boolean;
  eqSpy?: ReturnType<typeof vi.fn<(col: string, val: string) => void>>;
}) {
  return {
    from: (table: string) => {
      if (table !== "workspace_members") {
        throw new Error(`unexpected table: ${table}`);
      }
      return {
        select: () => ({
          eq: (col: string, val: string) => {
            opts.eqSpy?.(col, val);
            if (opts.membershipThrows) return Promise.reject(new Error("socket closed"));
            return Promise.resolve({
              data: opts.membershipError ? null : (opts.memberships ?? []),
              error: opts.membershipError ?? null,
            });
          },
        }),
      };
    },
  } as never;
}

const USER_ID = "00000000-0000-4000-8000-000000000001";

function reachable(over: Partial<ReachableSet> = {}): ReachableSet {
  return {
    ids: [],
    membershipIds: [],
    membershipDegraded: false,
    loginLookupDegraded: false,
    ...over,
  };
}

function found(installationId: number, account: { login: string; type: string }, suspended = false) {
  return { status: "found" as const, installationId, suspended, account };
}

beforeEach(() => {
  vi.clearAllMocks();
  mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: null, degraded: false });
  mockGenerateInstallationToken.mockResolvedValue("ghs_<<synthetic>>");
});

// ---------------------------------------------------------------------------
// Reachable set
// ---------------------------------------------------------------------------

describe("resolveReachableInstallationIdsDetailed", () => {
  test("unions the login-matched install with workspace-membership installs, deduped", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 901, degraded: false });
    const service = makeService({
      memberships: [
        { workspaces: { github_installation_id: 901 } },
        { workspaces: [{ github_installation_id: 902 }] },
        { workspaces: { github_installation_id: null } },
        { workspaces: null },
      ],
    });
    const set = await resolveReachableInstallationIdsDetailed(service, USER_ID, "synthetic-user");
    expect([...set.ids].sort()).toEqual([901, 902]);
    expect([...set.membershipIds].sort()).toEqual([901, 902]);
    expect(set.membershipDegraded).toBe(false);
    expect(set.loginLookupDegraded).toBe(false);
  });

  test("the membership read is scoped by .eq('user_id', userId)", async () => {
    const eqSpy = vi.fn();
    await resolveReachableInstallationIdsDetailed(makeService({ memberships: [], eqSpy }), USER_ID, "synthetic-user");
    expect(eqSpy).toHaveBeenCalledWith("user_id", USER_ID);
  });

  test("a membership read error sets membershipDegraded and reports through the message path", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 903, degraded: false });
    const set = await resolveReachableInstallationIdsDetailed(
      makeService({ membershipError: { message: "boom" } }),
      USER_ID,
      "synthetic-user",
    );
    expect(set.membershipDegraded).toBe(true);
    expect(set.ids).toEqual([903]);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "reachable-installations", op: "membership-installs" }),
    );
  });

  test("a thrown membership read sets membershipDegraded", async () => {
    const set = await resolveReachableInstallationIdsDetailed(
      makeService({ membershipThrows: true }),
      USER_ID,
      "synthetic-user",
    );
    expect(set.membershipDegraded).toBe(true);
  });

  test("a degraded login lookup sets loginLookupDegraded", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: null, degraded: true });
    const set = await resolveReachableInstallationIdsDetailed(makeService({ memberships: [] }), USER_ID, "synthetic-user");
    expect(set.loginLookupDegraded).toBe(true);
    expect(set.membershipDegraded).toBe(false);
  });

  test("a thrown login lookup sets loginLookupDegraded", async () => {
    mockFindInstallationForLoginDetailed.mockRejectedValue(new Error("network"));
    const set = await resolveReachableInstallationIdsDetailed(makeService({ memberships: [] }), USER_ID, "synthetic-user");
    expect(set.loginLookupDegraded).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "reachable-installations", op: "login-install" }),
    );
  });

  test("passes the caller signal to the login lookup", async () => {
    const ac = new AbortController();
    await resolveReachableInstallationIdsDetailed(makeService({ memberships: [] }), USER_ID, "synthetic-user", ac.signal);
    expect(mockFindInstallationForLoginDetailed).toHaveBeenCalledWith("synthetic-user", ac.signal);
  });

  test("no login: the login lookup is not called", async () => {
    const set = await resolveReachableInstallationIdsDetailed(makeService({ memberships: [] }), USER_ID, null);
    expect(set.ids).toEqual([]);
    expect(mockFindInstallationForLoginDetailed).not.toHaveBeenCalled();
  });
});

describe("resolveReachableInstallationIds (number[] form for the listing routes)", () => {
  test("returns the ids of the detailed set", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 904, degraded: false });
    const ids = await resolveReachableInstallationIds(
      makeService({ memberships: [{ workspaces: { github_installation_id: 905 } }] }),
      USER_ID,
      "synthetic-user",
    );
    expect([...ids].sort()).toEqual([904, 905]);
  });

  test("a membership read error degrades to the login-matched install", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 906, degraded: false });
    const ids = await resolveReachableInstallationIds(
      makeService({ membershipError: { message: "boom" } }),
      USER_ID,
      "synthetic-user",
    );
    expect(ids).toEqual([906]);
  });
});

// ---------------------------------------------------------------------------
// Resolver (AC-P5)
// ---------------------------------------------------------------------------

describe("resolveOwningInstallationForRepoDetailed", () => {
  const base = { owner: "synthetic-org", repo: "synthetic-repo", callerLogin: "synthetic-user" };

  test("object args with callerLogin are required", async () => {
    mockFindRepoInstallation.mockResolvedValue({ status: "not-found" });
    // @ts-expect-error callerLogin is required
    await resolveOwningInstallationForRepoDetailed({ reachable: reachable(), owner: "o", repo: "r" });
  });

  test("membershipDegraded is indeterminate/membership-degraded with zero GitHub calls", async () => {
    const r = await resolveOwningInstallationForRepoDetailed({
      ...base,
      reachable: reachable({ membershipDegraded: true, ids: [911], membershipIds: [911] }),
    });
    expect(r).toEqual({ outcome: "indeterminate", stage: "membership-degraded" });
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
    expect(mockGenerateInstallationToken).not.toHaveBeenCalled();
  });

  test("a found installation in membershipIds with write is owned", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(912, { login: "synthetic-org", type: "Organization" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed({
      ...base,
      reachable: reachable({ ids: [912], membershipIds: [912] }),
    });
    expect(r).toEqual({ outcome: "owned", installId: 912 });
    expect(mockProbeOrgMembership).not.toHaveBeenCalled();
    expect(mockCheckCallerRepoWriteAccess).toHaveBeenCalledWith(
      expect.objectContaining({ installationId: 912, owner: "synthetic-org", repo: "synthetic-repo", login: "synthetic-user" }),
    );
  });

  test("a personal account whose login matches case-insensitively is reachable; the write check uses the found id", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(913, { login: "Synthetic-User", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [999] }) });
    expect(r).toEqual({ outcome: "owned", installId: 913 });
    expect(mockCheckCallerRepoWriteAccess.mock.calls[0][0].installationId).toBe(913);
  });

  test("a personal account of another login is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(914, { login: "synthetic-other", type: "User" }));
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [914] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a member is reachable (token minted for the found id, probe gets the caller login)", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(915, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "owned", installId: 915 });
    expect(mockGenerateInstallationToken).toHaveBeenCalledWith(915);
    expect(mockProbeOrgMembership.mock.calls[0].slice(0, 2)).toEqual(["synthetic-org", "synthetic-user"]);
  });

  test("org: not-member is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(916, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("not-member");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a probe fault is indeterminate/reachability", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(917, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("indeterminate");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "reachability" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a mint fault is indeterminate/reachability", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(918, { login: "synthetic-org", type: "Organization" }));
    mockGenerateInstallationToken.mockRejectedValue(new Error("mint failed"));
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "reachability" });
  });

  test("another account type is not-visible", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(919, { login: "synthetic-ent", type: "Enterprise" }));
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
  });

  test("a degraded login lookup never turns a directly reachable installation into not-visible", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(920, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed({
      ...base,
      reachable: reachable({ ids: [], loginLookupDegraded: true }),
    });
    expect(r).toEqual({ outcome: "owned", installId: 920 });
  });

  test("reachable [42, 77] with the lookup returning 77 uses 77, never 42", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(77, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [42, 77] }) });
    expect(r).toEqual({ outcome: "owned", installId: 77 });
    expect(mockGenerateInstallationToken.mock.calls.map((c) => c[0])).toEqual([77]);
    expect(mockCheckCallerRepoWriteAccess.mock.calls.map((c) => c[0].installationId)).toEqual([77]);
  });

  test("lookup not-found is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue({ status: "not-found" });
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("a suspended installation is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(921, { login: "synthetic-user", type: "User" }, true));
    const r = await resolveOwningInstallationForRepoDetailed({
      ...base,
      reachable: reachable({ ids: [921], membershipIds: [921] }),
    });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
    expect(mockGenerateInstallationToken).not.toHaveBeenCalled();
  });

  test("lookup indeterminate is indeterminate/lookup", async () => {
    mockFindRepoInstallation.mockResolvedValue({ status: "indeterminate" });
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "lookup" });
  });

  test("no-write is no-write", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(922, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("no-write");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [922] }) });
    expect(r).toEqual({ outcome: "no-write" });
  });

  test("a write-check fault is indeterminate/write-check", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(923, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("indeterminate");
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [923] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "write-check" });
  });

  test("an already-aborted signal is indeterminate/deadline before any lookup", async () => {
    const ac = new AbortController();
    ac.abort();
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
  });

  test("an abort during the lookup is indeterminate/deadline, never not-visible", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockImplementation(async () => {
      ac.abort();
      return { status: "not-found" };
    });
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
  });

  test("an abort during the write check is indeterminate/deadline, never no-write", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(924, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockImplementation(async () => {
      ac.abort();
      return "indeterminate";
    });
    const r = await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [924] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
  });

  test("the caller signal is passed to every GitHub helper", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(925, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(mockFindRepoInstallation.mock.calls[0][0].signal).toBe(ac.signal);
    expect(mockProbeOrgMembership.mock.calls[0][3]).toBe(ac.signal);
    expect(mockCheckCallerRepoWriteAccess.mock.calls[0][0].signal).toBe(ac.signal);
  });

  test("checkRepoAccess is never called", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(926, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    await resolveOwningInstallationForRepoDetailed({ ...base, reachable: reachable({ ids: [926] }) });
    expect(mockCheckRepoAccess).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------
// Transitional exports kept for callers that later phases move to the
// resolver above. Behaviour unchanged.
// ---------------------------------------------------------------------------

describe("transitional sweep exports", () => {
  test("the sweep returns the first install whose read probe is ok", async () => {
    mockCheckRepoAccess.mockImplementation(async (id: number) => (id === 932 ? "ok" : "degraded"));
    expect(await resolveOwningInstallationForRepoSweepLegacy([931, 932], "o", "r")).toEqual({
      installId: 932,
      allDegraded: false,
    });
  });

  test("every probe degraded is allDegraded", async () => {
    mockCheckRepoAccess.mockResolvedValue("degraded");
    expect(await resolveOwningInstallationForRepoSweepLegacy([931, 932], "o", "r")).toEqual({
      installId: null,
      allDegraded: true,
    });
  });

  test("a conclusive not_found is not allDegraded", async () => {
    mockCheckRepoAccess.mockResolvedValue("not_found");
    expect(await resolveOwningInstallationForRepoSweepLegacy([931], "o", "r")).toEqual({
      installId: null,
      allDegraded: false,
    });
  });

  test("an empty set makes no probe", async () => {
    expect(await resolveOwningInstallationForRepoSweepLegacy([], "o", "r")).toEqual({
      installId: null,
      allDegraded: false,
    });
    expect(mockCheckRepoAccess).not.toHaveBeenCalled();
  });

  test("the id-only wrapper returns the swept id or null", async () => {
    mockCheckRepoAccess.mockImplementation(async (id: number) => (id === 933 ? "ok" : "not_found"));
    expect(await resolveOwningInstallationForRepo([933], "o", "r")).toBe(933);
    expect(await resolveOwningInstallationForRepo([934], "o", "r")).toBeNull();
  });
});
