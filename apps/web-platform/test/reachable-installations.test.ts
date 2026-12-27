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
  mockAssertCustomerInstallationBound,
  mockAssertOpsInstallationAllowed,
  mockResolveGithubLoginForUser,
} = vi.hoisted(() => ({
  mockFindInstallationForLoginDetailed: vi.fn(),
  mockFindRepoInstallation: vi.fn(),
  mockCheckCallerRepoWriteAccess: vi.fn(),
  mockGenerateInstallationToken: vi.fn(),
  mockProbeOrgMembership: vi.fn(),
  mockCheckRepoAccess: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockAssertCustomerInstallationBound: vi.fn(),
  mockAssertOpsInstallationAllowed: vi.fn(),
  mockResolveGithubLoginForUser: vi.fn(),
}));

vi.mock("@/server/github-app", () => ({
  awaitWithSignal: async <T,>(promise: Promise<T>, signal?: AbortSignal): Promise<T> => {
    const safePromise = Promise.resolve(promise);
    if (!signal) {
      return await safePromise;
    }
    if (signal.aborted) {
      void safePromise.catch(() => {});
      throw new DOMException("Aborted", "AbortError");
    }
    void safePromise.catch(() => {});
    let onAbort: (() => void) | undefined;
    try {
      return await Promise.race([
        safePromise,
        new Promise<never>((_, reject) => {
          onAbort = () => reject(new DOMException("Aborted", "AbortError"));
          signal.addEventListener("abort", onAbort, { once: true });
        }),
      ]);
    } finally {
      if (onAbort) signal.removeEventListener("abort", onAbort);
    }
  },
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
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: mockAssertCustomerInstallationBound,
}));
vi.mock("@/server/github/ops-bindings", () => ({
  assertOpsInstallationAllowed: mockAssertOpsInstallationAllowed,
}));
vi.mock("@/server/github-login", () => ({
  resolveGithubLoginForUser: mockResolveGithubLoginForUser,
}));


import {
  BINDING_AUTHORITY_DEADLINE_MS,
  checkBindingAuthority,
  resolveMembershipInstallationIdsDetailed,
  resolveReachableInstallationIds,
  resolveReachableInstallationIdsDetailed,
  resolveOwningInstallationForRepoDetailed,
  type ReachableSet,
} from "@/server/reachable-installations";
import { isCoveredProbeFault } from "@/server/covered-probe";
import {
  InstallationNotBoundError,
  OpsInstallationNotAllowedError,
} from "@/server/github/installation-errors";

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
  mockAssertCustomerInstallationBound.mockReset();
  mockAssertOpsInstallationAllowed.mockReset();
  mockCheckRepoAccess.mockReset();
  mockResolveGithubLoginForUser.mockReset();
  mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: "synthetic-user" });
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
    const set = await resolveReachableInstallationIdsDetailed("customer", service, USER_ID, "synthetic-user");
    expect([...set.ids].sort()).toEqual([901, 902]);
    expect([...set.membershipIds].sort()).toEqual([901, 902]);
    expect(set.membershipDegraded).toBe(false);
    expect(set.loginLookupDegraded).toBe(false);
  });

  test("the membership read is scoped by .eq('user_id', userId)", async () => {
    const eqSpy = vi.fn();
    await resolveReachableInstallationIdsDetailed("customer", makeService({ memberships: [], eqSpy }), USER_ID, "synthetic-user");
    expect(eqSpy).toHaveBeenCalledWith("user_id", USER_ID);
  });

  test("a membership read error sets membershipDegraded and reports through the message path", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 903, degraded: false });
    const set = await resolveReachableInstallationIdsDetailed("customer",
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
    const set = await resolveReachableInstallationIdsDetailed("customer",
      makeService({ membershipThrows: true }),
      USER_ID,
      "synthetic-user",
    );
    expect(set.membershipDegraded).toBe(true);
  });

  test("a degraded login lookup sets loginLookupDegraded", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: null, degraded: true });
    const set = await resolveReachableInstallationIdsDetailed("customer", makeService({ memberships: [] }), USER_ID, "synthetic-user");
    expect(set.loginLookupDegraded).toBe(true);
    expect(set.membershipDegraded).toBe(false);
  });

  test("a thrown login lookup sets loginLookupDegraded", async () => {
    mockFindInstallationForLoginDetailed.mockRejectedValue(new Error("network"));
    const set = await resolveReachableInstallationIdsDetailed("customer", makeService({ memberships: [] }), USER_ID, "synthetic-user");
    expect(set.loginLookupDegraded).toBe(true);
    expect(mockReportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({ feature: "reachable-installations", op: "login-install" }),
    );
  });

  test("passes the caller signal to the login lookup", async () => {
    const ac = new AbortController();
    await resolveReachableInstallationIdsDetailed("customer", makeService({ memberships: [] }), USER_ID, "synthetic-user", ac.signal);
    expect(mockFindInstallationForLoginDetailed).toHaveBeenCalledWith("customer", "synthetic-user", ac.signal);
  });

  test("no login: the login lookup is not called", async () => {
    const set = await resolveReachableInstallationIdsDetailed("customer", makeService({ memberships: [] }), USER_ID, null);
    expect(set.ids).toEqual([]);
    expect(mockFindInstallationForLoginDetailed).not.toHaveBeenCalled();
  });
});

describe("resolveReachableInstallationIds (number[] form for the listing routes)", () => {
  test("returns the ids of the detailed set", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 904, degraded: false });
    const ids = await resolveReachableInstallationIds("customer",
      makeService({ memberships: [{ workspaces: { github_installation_id: 905 } }] }),
      USER_ID,
      "synthetic-user",
    );
    expect([...ids].sort()).toEqual([904, 905]);
  });

  test("a membership read error degrades to the login-matched install", async () => {
    mockFindInstallationForLoginDetailed.mockResolvedValue({ installationId: 906, degraded: false });
    const ids = await resolveReachableInstallationIds("customer",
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
    await resolveOwningInstallationForRepoDetailed("customer", { reachable: reachable(), owner: "o", repo: "r" });
  });

  test("membershipDegraded is indeterminate/membership-degraded with zero GitHub calls", async () => {
    const r = await resolveOwningInstallationForRepoDetailed("customer", {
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
    const r = await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [912], membershipIds: [912] }),
    });
    expect(r).toEqual({ outcome: "owned", installId: 912 });
    expect(mockProbeOrgMembership).not.toHaveBeenCalled();
    expect(mockCheckCallerRepoWriteAccess).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({ installationId: 912, owner: "synthetic-org", repo: "synthetic-repo", login: "synthetic-user" }),
    );
  });

  test("a personal account whose login matches case-insensitively is reachable; the write check uses the found id", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(913, { login: "Synthetic-User", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [999] }) });
    expect(r).toEqual({ outcome: "owned", installId: 913 });
    expect(mockCheckCallerRepoWriteAccess.mock.calls[0][1].installationId).toBe(913);
  });

  test("a personal account of another login is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(914, { login: "synthetic-other", type: "User" }));
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [914] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a member is reachable (token minted for the found id, probe gets the caller login)", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(915, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "owned", installId: 915 });
    expect(mockGenerateInstallationToken.mock.calls[0][1]).toBe(915);
    expect(mockProbeOrgMembership.mock.calls[0].slice(0, 2)).toEqual(["synthetic-org", "synthetic-user"]);
  });

  test("org: not-member is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(916, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("not-member");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a probe fault is indeterminate/covered-probe, never deadline", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(917, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("indeterminate");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "covered-probe" });
    expect(isCoveredProbeFault(r)).toBe(true);
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("org: a mint fault is indeterminate/covered-probe", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(918, { login: "synthetic-org", type: "Organization" }));
    mockGenerateInstallationToken.mockRejectedValue(new Error("mint failed"));
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "covered-probe" });
  });

  test("org: a deadline abort during the probe is covered-probe, not deadline", async () => {
    const ctl = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(921, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockImplementation(async () => {
      ctl.abort();
      return "indeterminate";
    });
    const r = await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [1] }),
      signal: ctl.signal,
    });
    expect(r).toEqual({ outcome: "indeterminate", stage: "covered-probe" });
  });

  test("org: the probe's mint carries the caller deadline", async () => {
    const ctl = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(922, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("not-member");
    await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [1] }),
      signal: ctl.signal,
    });
    expect(mockGenerateInstallationToken).toHaveBeenCalledWith("customer", 922, { signal: ctl.signal });
  });

  test("other indeterminate stages are not covered-probe", () => {
    expect(isCoveredProbeFault({ outcome: "indeterminate", stage: "lookup" })).toBe(false);
    expect(isCoveredProbeFault({ outcome: "not-visible" })).toBe(false);
  });

  test("another account type is not-visible", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(919, { login: "synthetic-ent", type: "Enterprise" }));
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
  });

  test("a degraded login lookup never turns a directly reachable installation into not-visible", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(920, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [], loginLookupDegraded: true }),
    });
    expect(r).toEqual({ outcome: "owned", installId: 920 });
  });

  test("reachable [42, 77] with the lookup returning 77 uses 77, never 42", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(77, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [42, 77] }) });
    expect(r).toEqual({ outcome: "owned", installId: 77 });
    expect(mockGenerateInstallationToken.mock.calls.map((c) => c[1])).toEqual([77]);
    expect(mockCheckCallerRepoWriteAccess.mock.calls.map((c) => c[1].installationId)).toEqual([77]);
  });

  test("lookup not-found is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue({ status: "not-found" });
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("a suspended installation is not-visible with zero permission calls", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(921, { login: "synthetic-user", type: "User" }, true));
    const r = await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [921], membershipIds: [921] }),
    });
    expect(r).toEqual({ outcome: "not-visible" });
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
    expect(mockGenerateInstallationToken).not.toHaveBeenCalled();
  });

  test("lookup indeterminate is indeterminate/lookup", async () => {
    mockFindRepoInstallation.mockResolvedValue({ status: "indeterminate" });
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "lookup" });
  });

  test("no-write is no-write", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(922, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("no-write");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [922] }) });
    expect(r).toEqual({ outcome: "no-write" });
  });

  test("a write-check fault is indeterminate/write-check", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(923, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("indeterminate");
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [923] }) });
    expect(r).toEqual({ outcome: "indeterminate", stage: "write-check" });
  });

  test("an already-aborted signal is indeterminate/deadline before any lookup", async () => {
    const ac = new AbortController();
    ac.abort();
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
  });

  test("an abort during the lookup is indeterminate/deadline, never not-visible", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockImplementation(async () => {
      ac.abort();
      return { status: "not-found" };
    });
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
  });

  test("an abort during the write check is indeterminate/deadline, never no-write", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(924, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockImplementation(async () => {
      ac.abort();
      return "indeterminate";
    });
    const r = await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [924] }), signal: ac.signal });
    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
  });

  test("the caller signal is passed to every GitHub helper", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(found(925, { login: "synthetic-org", type: "Organization" }));
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [1] }), signal: ac.signal });
    expect(mockFindRepoInstallation.mock.calls[0][1].signal).toBe(ac.signal);
    expect(mockProbeOrgMembership.mock.calls[0][3]).toBe(ac.signal);
    expect(mockCheckCallerRepoWriteAccess.mock.calls[0][1].signal).toBe(ac.signal);
  });

  test("an unbound installation stops before reachability and write checks", async () => {
    mockFindRepoInstallation.mockResolvedValue(
      found(930, { login: "synthetic-org", type: "Organization" }),
    );
    mockAssertCustomerInstallationBound.mockRejectedValue(
      new InstallationNotBoundError(930),
    );
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");

    const r = await resolveOwningInstallationForRepoDetailed("customer", {
      ...base,
      reachable: reachable({ ids: [930] }),
    });

    expect(r).toEqual({ outcome: "installation-not-bound" });
    expect(mockAssertCustomerInstallationBound).toHaveBeenCalledWith(930);
    expect(mockProbeOrgMembership).not.toHaveBeenCalled();
    expect(mockCheckCallerRepoWriteAccess).not.toHaveBeenCalled();
  });

  test("ops kind skips workspace_members DB bindings and enforces assertOpsInstallationAllowed + signal abort", async () => {
    const eqSpy = vi.fn();
    const service = makeService({
      memberships: [{ workspaces: { github_installation_id: 777777 } }],
      eqSpy,
    });
    const opsReachable = await resolveReachableInstallationIdsDetailed(
      "ops",
      service,
      USER_ID,
      "founder",
    );
    expect(eqSpy).not.toHaveBeenCalled();
    expect(opsReachable.membershipIds).toEqual([]);

    mockFindRepoInstallation.mockResolvedValue(
      found(931, { login: "external-org", type: "Organization" }),
    );
    mockAssertOpsInstallationAllowed.mockRejectedValueOnce(
      new OpsInstallationNotAllowedError(),
    );
    const refused = await resolveOwningInstallationForRepoDetailed("ops", {
      ...base,
      reachable: reachable(),
    });
    expect(refused).toEqual({ outcome: "installation-not-bound" });
    expect(mockAssertOpsInstallationAllowed).toHaveBeenCalledWith(931);

    const ac = new AbortController();
    mockAssertOpsInstallationAllowed.mockImplementationOnce(
      () => new Promise<void>(() => {}),
    );
    const pending = resolveOwningInstallationForRepoDetailed("ops", {
      ...base,
      reachable: reachable(),
      signal: ac.signal,
    });
    ac.abort();
    await expect(pending).resolves.toEqual({
      outcome: "indeterminate",
      stage: "deadline",
    });
  });

  test("checkRepoAccess is never called", async () => {
    mockFindRepoInstallation.mockResolvedValue(found(926, { login: "synthetic-user", type: "User" }));
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");
    await resolveOwningInstallationForRepoDetailed("customer", { ...base, reachable: reachable({ ids: [926] }) });
    expect(mockCheckRepoAccess).not.toHaveBeenCalled();
  });
});

// ---------------------------------------------------------------------------
// Membership-only helper & checkBindingAuthority (#14374)
// ---------------------------------------------------------------------------

describe("resolveMembershipInstallationIdsDetailed", () => {
  test("customer reads workspace_members scoped by user_id and never calls findInstallationForLoginDetailed", async () => {
    const eqSpy = vi.fn();
    const set = await resolveMembershipInstallationIdsDetailed(
      "customer",
      makeService({
        memberships: [
          { workspaces: { github_installation_id: 940 } },
          { workspaces: [{ github_installation_id: 941 }, { github_installation_id: 940 }] },
        ],
        eqSpy,
      }),
      USER_ID,
    );
    expect(eqSpy).toHaveBeenCalledWith("user_id", USER_ID);
    expect([...set.membershipIds].sort()).toEqual([940, 941]);
    expect(set.membershipDegraded).toBe(false);
    expect(mockFindInstallationForLoginDetailed).not.toHaveBeenCalled();
  });

  test("ops returns empty clean membership set with zero DB queries", async () => {
    const eqSpy = vi.fn();
    const set = await resolveMembershipInstallationIdsDetailed(
      "ops",
      makeService({ memberships: [{ workspaces: { github_installation_id: 942 } }], eqSpy }),
      USER_ID,
    );
    expect(set).toEqual({ membershipIds: [], membershipDegraded: false });
    expect(eqSpy).not.toHaveBeenCalled();
  });
});

describe("checkBindingAuthority", () => {
  test("exports the shared 20s deadline constant", () => {
    expect(BINDING_AUTHORITY_DEADLINE_MS).toBe(20_000);
  });

  test("returns owned using membership-only lookup (never calls findInstallationForLoginDetailed) and lowercases owner/repo", async () => {
    const eqSpy = vi.fn();
    mockFindRepoInstallation.mockResolvedValue(
      found(950, { login: "Synthetic-Org", type: "Organization" }),
    );
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");

    const r = await checkBindingAuthority("customer", {
      service: makeService({
        memberships: [{ workspaces: { github_installation_id: 950 } }],
        eqSpy,
      }),
      userId: USER_ID,
      owner: "Synthetic-Org",
      repo: "Synthetic-Repo",
      feature: "repo-setup",
    });

    expect(r).toEqual({ outcome: "owned", installId: 950 });
    expect(eqSpy).toHaveBeenCalledWith("user_id", USER_ID);
    expect(mockFindInstallationForLoginDetailed).not.toHaveBeenCalled();
    expect(mockFindRepoInstallation).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({ owner: "synthetic-org", repo: "synthetic-repo" }),
    );
    expect(mockCheckCallerRepoWriteAccess).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        installationId: 950,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        login: "synthetic-user",
      }),
    );
  });

  test("returns identity-unavailable when resolveGithubLoginForUser returns ok:false with zero membership or GitHub calls", async () => {
    const eqSpy = vi.fn();
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: false });

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [], eqSpy }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-setup",
    });

    expect(r).toEqual({ outcome: "identity-unavailable" });
    expect(eqSpy).not.toHaveBeenCalled();
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
  });

  test("returns identity-required when resolveGithubLoginForUser returns login:null with zero membership or GitHub calls", async () => {
    const eqSpy = vi.fn();
    mockResolveGithubLoginForUser.mockResolvedValue({ ok: true, login: null });

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [], eqSpy }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-setup",
    });

    expect(r).toEqual({ outcome: "identity-required" });
    expect(eqSpy).not.toHaveBeenCalled();
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
  });

  test("reuses pre-resolved identity without calling resolveGithubLoginForUser again", async () => {
    mockFindRepoInstallation.mockResolvedValue(
      found(951, { login: "pre-resolved-user", type: "User" }),
    );
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [] }),
      userId: USER_ID,
      owner: "pre-resolved-user",
      repo: "app",
      feature: "repo-install",
      identity: { ok: true, login: "pre-resolved-user" },
    });

    expect(r).toEqual({ outcome: "owned", installId: 951 });
    expect(mockResolveGithubLoginForUser).not.toHaveBeenCalled();
  });

  test("preserves indeterminate/covered-probe inside checkBindingAuthority", async () => {
    mockFindRepoInstallation.mockResolvedValue(
      found(952, { login: "synthetic-org", type: "Organization" }),
    );
    mockProbeOrgMembership.mockResolvedValue("indeterminate");

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [] }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-setup",
    });

    expect(r).toEqual({ outcome: "indeterminate", stage: "covered-probe" });
    expect(isCoveredProbeFault(r)).toBe(true);
  });

  test("returns indeterminate/deadline before membership or GitHub calls when caller signal is already aborted", async () => {
    const ac = new AbortController();
    ac.abort();
    const eqSpy = vi.fn();

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [], eqSpy }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-install",
      signal: ac.signal,
    });

    expect(r).toEqual({ outcome: "indeterminate", stage: "deadline" });
    expect(eqSpy).not.toHaveBeenCalled();
    expect(mockFindRepoInstallation).not.toHaveBeenCalled();
  });

  test("threads caller-provided signal to GitHub helpers", async () => {
    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValue(
      found(953, { login: "synthetic-org", type: "Organization" }),
    );
    mockProbeOrgMembership.mockResolvedValue("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValue("write");

    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [] }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-install",
      signal: ac.signal,
    });

    expect(r).toEqual({ outcome: "owned", installId: 953 });
    expect(mockFindRepoInstallation.mock.calls[0][1].signal).toBe(ac.signal);
    expect(mockGenerateInstallationToken).toHaveBeenCalledWith("customer", 953, { signal: ac.signal });
    expect(mockProbeOrgMembership.mock.calls[0][3]).toBe(ac.signal);
    expect(mockCheckCallerRepoWriteAccess.mock.calls[0][1].signal).toBe(ac.signal);
  });

  test("surfaces installation-not-bound, no-write, and not-visible outcomes cleanly", async () => {
    mockFindRepoInstallation.mockResolvedValueOnce(
      found(954, { login: "synthetic-org", type: "Organization" }),
    );
    mockAssertCustomerInstallationBound.mockRejectedValueOnce(
      new InstallationNotBoundError(954),
    );
    await expect(
      checkBindingAuthority("customer", {
        service: makeService({ memberships: [] }),
        userId: USER_ID,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-setup",
      }),
    ).resolves.toEqual({ outcome: "installation-not-bound" });

    mockFindRepoInstallation.mockResolvedValueOnce(
      found(955, { login: "synthetic-user", type: "User" }),
    );
    mockCheckCallerRepoWriteAccess.mockResolvedValueOnce("no-write");
    await expect(
      checkBindingAuthority("customer", {
        service: makeService({ memberships: [] }),
        userId: USER_ID,
        owner: "synthetic-user",
        repo: "synthetic-repo",
        feature: "repo-setup",
      }),
    ).resolves.toEqual({ outcome: "no-write" });

    mockFindRepoInstallation.mockResolvedValueOnce({ status: "not-found" });
    await expect(
      checkBindingAuthority("customer", {
        service: makeService({ memberships: [] }),
        userId: USER_ID,
        owner: "synthetic-user",
        repo: "missing",
        feature: "repo-setup",
      }),
    ).resolves.toEqual({ outcome: "not-visible" });
  });

  test("returns indeterminate/deadline when signal aborts while resolveGithubLoginForUser or membership lookup is pending", async () => {
    const ac1 = new AbortController();
    mockResolveGithubLoginForUser.mockImplementationOnce(
      () =>
        new Promise(() => {
          queueMicrotask(() => ac1.abort());
        }),
    );
    await expect(
      checkBindingAuthority("customer", {
        service: makeService({ memberships: [] }),
        userId: USER_ID,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-binding-recheck",
        signal: ac1.signal,
      }),
    ).resolves.toEqual({ outcome: "indeterminate", stage: "deadline" });

    const ac2 = new AbortController();
    const hangingService = {
      from: () => ({
        select: () => ({
          eq: () =>
            new Promise(() => {
              queueMicrotask(() => ac2.abort());
            }),
        }),
      }),
    };
    await expect(
      checkBindingAuthority("customer", {
        service: hangingService as unknown as Parameters<typeof checkBindingAuthority>[1]["service"],
        userId: USER_ID,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-binding-recheck",
        identity: { ok: true, login: "synthetic-user" },
        signal: ac2.signal,
      }),
    ).resolves.toEqual({ outcome: "indeterminate", stage: "deadline" });
  });

  test("rethrows non-deadline errors from resolveGithubLoginForUser and forwards quiet:true to generateInstallationToken", async () => {
    mockResolveGithubLoginForUser.mockRejectedValueOnce(new Error("unexpected login throw"));
    await expect(
      checkBindingAuthority("customer", {
        service: makeService({ memberships: [] }),
        userId: USER_ID,
        owner: "synthetic-org",
        repo: "synthetic-repo",
        feature: "repo-binding-recheck",
      }),
    ).rejects.toThrow("unexpected login throw");

    const ac = new AbortController();
    mockFindRepoInstallation.mockResolvedValueOnce(
      found(956, { login: "synthetic-org", type: "Organization" }),
    );
    mockProbeOrgMembership.mockResolvedValueOnce("member");
    mockCheckCallerRepoWriteAccess.mockResolvedValueOnce("write");
    const r = await checkBindingAuthority("customer", {
      service: makeService({ memberships: [] }),
      userId: USER_ID,
      owner: "synthetic-org",
      repo: "synthetic-repo",
      feature: "repo-binding-recheck",
      signal: ac.signal,
      quiet: true,
    });
    expect(r).toEqual({ outcome: "owned", installId: 956 });
    expect(mockGenerateInstallationToken).toHaveBeenCalledWith("customer", 956, {
      signal: ac.signal,
      quiet: true,
    });
  });
});
