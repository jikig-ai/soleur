// #5340 / #5240 design item #2 — warm-query reconnect coverage for the
// Concierge (cc) path.
//
// LOAD-BEARING (deepen finding): the cc `realSdkQueryFactory` (which holds the
// existing `ensureWorkspaceRepoCloned` self-heal at cc-dispatcher.ts:1469) runs
// ONLY on a COLD conversation — on warm-query reuse it is NOT re-invoked. The
// reconnect scenario the epic targets is frequently a *warm* resume, so the
// re-provision + result publish must run per-dispatch (not only inside the cold
// factory). This module is the per-dispatch resolve, mirroring the
// fire-and-forget `resolveBashAutonomous` warm-query resolve at
// cc-dispatcher.ts:2348. It publishes the `ReprovisionOutcome` the
// honest-message branch reads on BOTH cold and warm turns.

import { describe, it, expect, vi, beforeEach } from "vitest";

const {
  mockFetchUserWorkspacePath,
  mockResolveInstallationId,
  mockGetCurrentRepoUrl,
  mockResolveEffectiveInstallationId,
  mockEnsureWorkspaceRepoCloned,
  mockReportSilentFallback,
  mockGetFreshTenantClient,
  mockResolveActiveWorkspace,
  mockIsReadyGitWorkTree,
  mockEvaluateAgentReadiness,
} = vi.hoisted(() => ({
  mockFetchUserWorkspacePath: vi.fn(),
  mockResolveInstallationId: vi.fn(),
  mockGetCurrentRepoUrl: vi.fn(),
  mockResolveEffectiveInstallationId: vi.fn(),
  mockEnsureWorkspaceRepoCloned: vi.fn(),
  mockReportSilentFallback: vi.fn(),
  mockGetFreshTenantClient: vi.fn(),
  mockResolveActiveWorkspace: vi.fn(),
  mockIsReadyGitWorkTree: vi.fn(),
  // #5733 — the shared host-confirm gate. Default "ready" so the lstat-ready
  // branch still short-circuits "ok" (existing behavior); a focused test overrides
  // it to "block" to exercise the warm honest-"failed" path.
  mockEvaluateAgentReadiness: vi.fn(async () => "ready"),
}));

vi.mock("@/server/kb-document-resolver", () => ({
  fetchUserWorkspacePath: mockFetchUserWorkspacePath,
}));
vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: mockResolveInstallationId,
}));
vi.mock("@/server/current-repo-url", () => ({
  getCurrentRepoUrl: mockGetCurrentRepoUrl,
}));
vi.mock("@/server/cc-effective-installation", () => ({
  resolveEffectiveInstallationId: mockResolveEffectiveInstallationId,
}));
vi.mock("@/server/ensure-workspace-repo", () => ({
  ensureWorkspaceRepoCloned: mockEnsureWorkspaceRepoCloned,
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: mockReportSilentFallback,
}));
// ADR-044 PR-3: the membership-verified single-resolve seam. `getFreshTenantClient`
// is the tenant client `resolveActiveWorkspace` reads through; both are mocked at
// the module boundary so the reprovision path's resolve-once-and-thread is testable
// without a live DB.
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: mockGetFreshTenantClient,
}));
vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspace: mockResolveActiveWorkspace,
}));
// #5715 / ADR-044 2026-06-19 — the `.git` VALIDITY short-circuit hoisted INTO
// reprovisionWorkspaceOnDispatch probes the resolved workspace path before the
// install/repo resolves + clone. Mock `isValidGitWorkTree` so the early-return
// discriminator is deterministic (default false → `.git` ABSENT-or-CORRUPT →
// proceed to the validity-aware clone, preserving the pre-#5715 tests).
vi.mock("@/server/git-worktree-validity", () => ({
  isReadyGitWorkTree: mockIsReadyGitWorkTree,
  evaluateAgentReadiness: mockEvaluateAgentReadiness,
}));

const { mockReplaceStale, mockRefused } = vi.hoisted(() => ({ mockReplaceStale: vi.fn(), mockRefused: vi.fn() }));
vi.mock("@/server/stale-workspace-copy", () => ({ replaceStaleWorkspaceCopy: mockReplaceStale }));
vi.mock("@/server/quiet-window", () => ({ newAgentSessionsRefused: mockRefused }));

import { RepoNotReadyError } from "@/server/repo-readiness";
import { WorkspaceNotReadyError } from "@/server/workspace-not-ready";
import { reprovisionWorkspaceOnDispatch, type ReprovisionObserver } from "@/server/cc-reprovision";
import { withWorkspacePermissionLock } from "@/server/workspace-permission-lock";
// The breadcrumb module is NOT mocked — it runs for real and emits through the
// mocked `reportSilentFallback`, so AC4 asserts the breadcrumb's security-safe
// shape end-to-end. Its module-level dedupe set must be reset between cases.
import { _resetResolverDivergenceDedupeForTests } from "@/server/repo-resolver-divergence";

const USER = "user-1";
const ACTIVE = "ws-active-id"; // membership-verified active workspace id (solo owner: === USER)
const TEAM = "team-ws-id"; // a team-workspace claim id
const WS = "/workspaces/ws-uuid";
const REPO = "https://github.com/acme/widget";
const INSTALL = 4242;

beforeEach(() => {
  vi.clearAllMocks();
  _resetResolverDivergenceDedupeForTests();
  mockGetFreshTenantClient.mockResolvedValue({});
  // Default: solo owner — the membership-verified resolve returns the caller's
  // own workspace, no reset.
  mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: ACTIVE });
  mockFetchUserWorkspacePath.mockResolvedValue(WS);
  mockResolveInstallationId.mockResolvedValue(INSTALL);
  mockGetCurrentRepoUrl.mockResolvedValue(REPO);
  // Default: effective-install promotion is a pass-through (stored === owner).
  mockResolveEffectiveInstallationId.mockImplementation(
    async ({ installationId }: { installationId: number | null }) => installationId,
  );
  mockEnsureWorkspaceRepoCloned.mockResolvedValue("ok");
  // Default: `.git` ABSENT-or-INVALID (reclaimed/corrupt workspace) so the
  // recovery proceeds to the clone — the pre-#5715 behavior these suites assert.
  mockIsReadyGitWorkTree.mockReturnValue(false);
});

describe("reprovisionWorkspaceOnDispatch (warm-query reconnect coverage)", () => {
  it("resolves the membership-scoped inputs and calls the recovery once", async () => {
    await reprovisionWorkspaceOnDispatch(USER);
    // ADR-044 PR-3: the active workspace is resolved ONCE (membership-verified)
    // and the single id is threaded into all three consumers — no bare-userId
    // (raw-claim) re-derivation.
    expect(mockResolveActiveWorkspace).toHaveBeenCalledTimes(1);
    expect(mockGetFreshTenantClient).toHaveBeenCalledTimes(1);
    expect(mockFetchUserWorkspacePath).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledWith({
      userId: USER,
      workspacePath: WS,
      installationId: INSTALL,
      repoUrl: REPO,
    });
  });

  it("clones with the PROMOTED (effective) install, not the raw stored one — parity with the cold factory (review finding)", async () => {
    const OWNER_INSTALL = 9999;
    // Stored personal install does not own the org repo → promoted to owner.
    mockResolveEffectiveInstallationId.mockResolvedValue(OWNER_INSTALL);
    await reprovisionWorkspaceOnDispatch(USER);
    expect(mockResolveEffectiveInstallationId).toHaveBeenCalledWith({
      userId: USER,
      installationId: INSTALL,
      repoUrl: REPO,
    });
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledWith(
      expect.objectContaining({ installationId: OWNER_INSTALL }),
    );
  });

  it("propagates the recovery outcome — 'ok' when the repo is present/cloned", async () => {
    mockEnsureWorkspaceRepoCloned.mockResolvedValue("ok");
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");
  });

  it("propagates 'failed' when the re-clone genuinely fails (the honest-message signal)", async () => {
    mockEnsureWorkspaceRepoCloned.mockResolvedValue("failed");
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("failed");
  });

  // #5715 AC11 — forced-slow-path observability: a resolver outage that yields
  // no path cannot probe `.git` validity, so it fails soft to "ok" (no false
  // reclaim message) BUT emits a distinct breadcrumb so the slow-path forcing is
  // queryable in Sentry, not silent.
  it("AC11: workspace path unresolved → fail-soft 'ok' + distinct 'workspace-path-unresolved' breadcrumb, NO clone", async () => {
    mockFetchUserWorkspacePath.mockResolvedValue("");

    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");

    expect(mockIsReadyGitWorkTree).not.toHaveBeenCalled();
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({
      feature: "cc-dispatcher",
      op: "reprovision-on-dispatch-path-unresolved",
      extra: { reason: "workspace-path-unresolved" },
    });
  });

  // #5715 / ADR-044 AC2/AC4 — a VALID `.git` work tree short-circuits before the
  // heavy install/repo resolves + clone. One membership-verified resolve feeds the
  // validity probe; a VALID `.git` is NEVER re-cloned (safety invariant).
  it("AC2/AC4: `.git` VALID + host confirm ready → 'ok', NO install resolve, NO clone", async () => {
    mockIsReadyGitWorkTree.mockReturnValue(true);
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");
    // The workspace path WAS resolved (it is what we probe) ...
    expect(mockFetchUserWorkspacePath).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockIsReadyGitWorkTree).toHaveBeenCalledTimes(1);
    expect(mockIsReadyGitWorkTree).toHaveBeenCalledWith(WS);
    // #5733 — the lstat-READY branch now runs the shared host `rev-parse` confirm
    // (a `dir-valid` `.git` can still fail the agent's in-bwrap rev-parse). The
    // `repoUrl` read scopes the confirm to connected workspaces, so getCurrentRepoUrl
    // IS now called here; the confirm returned "ready" so the turn short-circuits "ok".
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledTimes(1);
    expect(mockEvaluateAgentReadiness).toHaveBeenCalledTimes(1);
    // ... but the install resolve + the clone are still skipped entirely.
    expect(mockResolveInstallationId).not.toHaveBeenCalled();
    expect(mockResolveEffectiveInstallationId).not.toHaveBeenCalled();
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
  });

  // #5733 — the WARM gate honest-block: a lstat-READY `dir-valid` `.git` whose host
  // `git rev-parse` confirms NOT-a-work-tree returns "failed" (no spawn), not "ok".
  it("#5733: `.git` lstat-READY but host confirm BLOCKS → 'failed' (no spawn, no clone)", async () => {
    mockIsReadyGitWorkTree.mockReturnValue(true);
    mockEvaluateAgentReadiness.mockResolvedValueOnce("block");
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("failed");
    expect(mockEvaluateAgentReadiness).toHaveBeenCalledTimes(1);
    // Honest-block: never re-cloned/destroyed a populated `.git`.
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
  });

  // ADR-044 2026-06-19 — validity-not-presence: a CORRUPT `.git` (present on disk
  // but not a valid work tree) must NOT short-circuit "ok"; it falls through to
  // the validity-aware clone instead of stranding the agent in a corrupt repo.
  it("corrupt `.git` (present but invalid) → does NOT short-circuit → install/repo resolve + clone attempted", async () => {
    mockIsReadyGitWorkTree.mockReturnValue(false);
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");
    expect(mockIsReadyGitWorkTree).toHaveBeenCalledTimes(1);
    expect(mockIsReadyGitWorkTree).toHaveBeenCalledWith(WS);
    // Invalid → the recovery proceeds to resolve inputs and clone.
    expect(mockResolveInstallationId).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledWith(USER, ACTIVE);
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledWith({
      userId: USER,
      workspacePath: WS,
      installationId: INSTALL,
      repoUrl: REPO,
    });
  });

  it("fail-soft: a resolver error returns 'ok' (NOT 'failed') and mirrors to Sentry", async () => {
    // A transient resolve failure is NOT a clone failure — returning "failed"
    // would surface a false honest "workspace reclaimed" message. Fail closed to
    // the generic route and mirror so it is queryable.
    mockFetchUserWorkspacePath.mockRejectedValue(new Error("resolve boom"));
    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    expect(mockReportSilentFallback.mock.calls[0][1]).toMatchObject({
      feature: "cc-dispatcher",
      op: "reprovision-on-dispatch",
    });
  });
});

describe("reprovisionWorkspaceOnDispatch — membership-verified single resolve (ADR-044 PR-3)", () => {
  it("(a) solo owner: claim === userId → path/install/repo all key to userId, no breadcrumb", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: USER });

    await reprovisionWorkspaceOnDispatch(USER);

    expect(mockResolveActiveWorkspace).toHaveBeenCalledTimes(1);
    expect(mockFetchUserWorkspacePath).toHaveBeenCalledWith(USER, USER);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(USER, USER);
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledWith(USER, USER);
    // No reset → no divergence breadcrumb (the only reportSilentFallback consumer
    // here would be the breadcrumb; the success path mirrors nothing).
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("(b) member of team: confirmed team claim → path/install/repo all key to the TEAM id (no solo/team split)", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: true, workspaceId: TEAM });
    // Make the resolved path team-derived so the clone-target assertion below
    // genuinely distinguishes team-vs-solo (not just the threading args).
    const TEAM_WS = `/workspaces/${TEAM}`;
    mockFetchUserWorkspacePath.mockResolvedValue(TEAM_WS);

    await reprovisionWorkspaceOnDispatch(USER);

    expect(mockFetchUserWorkspacePath).toHaveBeenCalledWith(USER, TEAM);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(USER, TEAM);
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledWith(USER, TEAM);
    // The clone targets the membership-verified team workspace path, not solo.
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledWith(
      expect.objectContaining({ userId: USER, workspacePath: TEAM_WS }),
    );
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("(c) non-member/stale claim reset: probe resets to solo → all consumers key userId, AND the divergence breadcrumb fires (op=reprovision-non-member-claim-reset)", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({
      ok: true,
      workspaceId: USER,
      resetFromClaim: TEAM,
    });

    await reprovisionWorkspaceOnDispatch(USER);

    // Reset → all three consumers key the caller's OWN solo workspace, never the team.
    expect(mockFetchUserWorkspacePath).toHaveBeenCalledWith(USER, USER);
    expect(mockResolveInstallationId).toHaveBeenCalledWith(USER, USER);
    expect(mockGetCurrentRepoUrl).toHaveBeenCalledWith(USER, USER);

    // AC4 — the breadcrumb fires through reportSilentFallback with the new op and
    // the security-safe two-workspace-id extra shape (no repoUrl/installationId).
    expect(mockReportSilentFallback).toHaveBeenCalledTimes(1);
    const [err, ctx] = mockReportSilentFallback.mock.calls[0];
    expect((err as Error).message).toBe("repo_resolver_divergence");
    expect(ctx.feature).toBe("repo-resolver-divergence");
    expect(ctx.op).toBe("reprovision-non-member-claim-reset");
    expect(ctx.extra).toMatchObject({
      activeClaimWorkspaceId: TEAM,
      resolvedWorkspaceId: USER,
    });
    expect(ctx.extra).not.toHaveProperty("repoUrl");
    expect(ctx.extra).not.toHaveProperty("installationId");
  });

  it("(d) membership-probe db-error: resolve {ok:false} → reprovision SKIPPED (returns 'ok', no clone into an unverified location), no breadcrumb", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false, reason: "db-error" });

    await expect(reprovisionWorkspaceOnDispatch(USER)).resolves.toBe("ok");

    // Skip is fail-closed: never resolve consumers / clone into an unverified
    // location, never throw, never emit a false divergence breadcrumb. (The
    // db-error itself is mirrored inside resolveActiveWorkspace, mocked here.)
    expect(mockFetchUserWorkspacePath).not.toHaveBeenCalled();
    expect(mockResolveInstallationId).not.toHaveBeenCalled();
    expect(mockGetCurrentRepoUrl).not.toHaveBeenCalled();
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
    expect(mockReportSilentFallback).not.toHaveBeenCalled();
  });

  it("waits on withWorkspacePermissionLock before reading isReadyGitWorkTree and releases before ensureWorkspaceRepoCloned (#14085)", async () => {
    const order: string[] = [];
    let enteredLock!: () => void;
    let releaseLock!: () => void;
    const inLock = new Promise<void>((r) => {
      enteredLock = r;
    });
    const gate = new Promise<void>((r) => {
      releaseLock = r;
    });

    mockIsReadyGitWorkTree.mockImplementation(() => {
      order.push("isReady");
      return false;
    });
    mockEnsureWorkspaceRepoCloned.mockImplementation(async () => {
      order.push("clone-start");
      // Prove the readiness barrier already released the non-re-entrant lock:
      // re-acquiring it inside ensureWorkspaceRepoCloned must NOT deadlock.
      await withWorkspacePermissionLock(WS, async () => {
        order.push("clone-lock-acquired");
      });
      return "ok";
    });

    const holder = withWorkspacePermissionLock(WS, async () => {
      order.push("holder-start");
      enteredLock();
      await gate;
      order.push("holder-end");
    });

    await inLock;
    let dispatchPromise!: Promise<string>;
    try {
      dispatchPromise = reprovisionWorkspaceOnDispatch(USER);
      // Drain the full microtask queue via setImmediate so an unlocked isReadyGitWorkTree would have fired.
      await new Promise<void>((r) => setImmediate(r));
      expect(order).toEqual(["holder-start"]);
      expect(mockIsReadyGitWorkTree).not.toHaveBeenCalled();
    } finally {
      releaseLock();
    }

    const [, outcome] = await Promise.all([holder, dispatchPromise]);
    expect(outcome).toBe("ok");
    expect(order).toEqual(["holder-start", "holder-end", "isReady", "clone-start", "clone-lock-acquired"]);
  });
});

// #13891 (CTO D7) — the warm dispatch gate reads `observe.recloned` to decide whether a storage-marker check is due.
// It must be set exactly when this call reached the re-clone, carrying the membership-verified workspace id.
describe("reprovisionWorkspaceOnDispatch — ReprovisionObserver.recloned (#13891 D7)", () => {
  it("not-ready tree that re-clones → recloned = { workspaceId } (the membership-verified id)", async () => {
    const observe: ReprovisionObserver = {};
    await expect(reprovisionWorkspaceOnDispatch(USER, observe)).resolves.toBe("ok");
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
    expect(observe.recloned).toEqual({ workspaceId: ACTIVE });
  });

  it("ready tree (short-circuit, no clone) → recloned stays unset", async () => {
    mockIsReadyGitWorkTree.mockReturnValue(true);
    const observe: ReprovisionObserver = {};
    await expect(reprovisionWorkspaceOnDispatch(USER, observe)).resolves.toBe("ok");
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
    expect(observe.recloned).toBeUndefined();
  });

  it("membership-probe skip → recloned stays unset", async () => {
    mockResolveActiveWorkspace.mockResolvedValue({ ok: false, reason: "db-error" });
    const observe: ReprovisionObserver = {};
    await expect(reprovisionWorkspaceOnDispatch(USER, observe)).resolves.toBe("ok");
    expect(observe.recloned).toBeUndefined();
  });

  it("workspace path unresolved skip → recloned stays unset", async () => {
    mockFetchUserWorkspacePath.mockResolvedValue(null);
    const observe: ReprovisionObserver = {};
    await expect(reprovisionWorkspaceOnDispatch(USER, observe)).resolves.toBe("ok");
    expect(observe.recloned).toBeUndefined();
  });
});

// #14806 (cto-ruling-pr-1b-1.md Q5): the stale-copy step of a warm turn.
describe("reprovisionWorkspaceOnDispatch — a leftover copy on a warm turn", () => {
  const warm = { warmTurnOf: "conv-1" };
  // Braces: vitest runs a function returned from beforeEach as a cleanup, and a mock is a function.
  beforeEach(() => {
    mockReplaceStale.mockResolvedValue({ outcome: "kept", leave: () => {} });
  });

  it("never runs without the flag (the unawaited cold call)", async () => {
    await reprovisionWorkspaceOnDispatch(USER, {});
    expect(mockReplaceStale).not.toHaveBeenCalled();
  });

  it("runs before the ready check, on the membership-verified id, as this conversation's own session", async () => {
    mockIsReadyGitWorkTree.mockReturnValue(true);
    await reprovisionWorkspaceOnDispatch(USER, {}, warm);
    expect(mockReplaceStale).toHaveBeenCalledTimes(1);
    const step = mockReplaceStale.mock.calls[0][0];
    expect(step).toMatchObject({ workspaceId: ACTIVE, workspacePath: WS, warm: { ownKey: "cc:user-1:conv-1" } });
    expect(step.enter).toBeUndefined();
    expect(mockReplaceStale.mock.invocationCallOrder[0]).toBeLessThan(mockIsReadyGitWorkTree.mock.invocationCallOrder[0]);
    mockRefused.mockResolvedValue(true);
    await expect(step.warm.refuse()).resolves.toBe(true);
    expect(mockRefused).toHaveBeenCalledWith({ userId: USER });
  });

  it.each(["replaced", "refused"] as const)("%s: published, and nothing is cloned here", async (outcome) => {
    mockReplaceStale.mockResolvedValue({ outcome, leave: () => {} });
    const observe: ReprovisionObserver = {};
    expect(await reprovisionWorkspaceOnDispatch(USER, observe, warm)).toBe("ok");
    expect(observe).toEqual({ staleCopy: outcome });
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
  });

  it.each([
    ["old copy", () => new WorkspaceNotReadyError({ kind: "old-copy" })],
    ["setup running", () => new RepoNotReadyError("cloning", "m")],
  ])(
    "%s: the error reaches the caller unreported, so the turn cannot run in the old copy",
    async (_n, make) => {
      const err = make();
      mockReplaceStale.mockRejectedValue(err);
      await expect(reprovisionWorkspaceOnDispatch(USER, {}, warm)).rejects.toBe(err);
      expect(mockReportSilentFallback).not.toHaveBeenCalled();
    },
  );
});
