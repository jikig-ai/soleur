import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { InstallationNotBoundError } from "@/server/github/installation-errors";

// cron-workspace-sync-health — read-only daily scan that reports workspaces
// which are repo_status='ready' but github_installation_id IS NULL (so the
// webhook reconcile, which filters on github_installation_id, can never reach
// them). Detection only: no DB mutation.
//
// Drives the handler directly with an eager mock `step`.

const ORIGINAL_ENV = {
  INNGEST_SIGNING_KEY: process.env.INNGEST_SIGNING_KEY,
  INNGEST_EVENT_KEY: process.env.INNGEST_EVENT_KEY,
  INNGEST_DEV: process.env.INNGEST_DEV,
};
function restoreEnv(key: keyof typeof ORIGINAL_ENV) {
  if (ORIGINAL_ENV[key] === undefined) delete process.env[key];
  else process.env[key] = ORIGINAL_ENV[key];
}

// Arm-1 scan rows (ready + NULL install) and the captured filter args.
let WORKSPACE_ROWS: { id: string; repo_url: string | null }[] = [];
let WORKSPACE_QUERY_ERROR: { message: string } | null = null;
// PR-2b Shape B: arms 2 (#4712) and 3 (#4717) now read READINESS from the solo
// `workspaces` row (authoritative per mig 108) — NOT the stale `users.repo_status`.
// Step A scans `workspaces` for repo_status='ready' → {id, repo_url}; arm 3's
// repo_url now comes from HERE, not from `users`. These rows are distinct from
// WORKSPACE_ROWS (arm 1 additionally filters `.is(github_installation_id,null)`;
// the Step-A scan does not). The mock returns READY_WORKSPACE_ROWS only when the
// chain did NOT call `.is(...)`.
let READY_WORKSPACE_ROWS: { id: string; repo_url: string | null }[] = [];
let READY_WORKSPACE_QUERY_ERROR: { message: string } | null = null;
// Step B fetches kb_sync_history from `users` by `.in("id", ids)`. kb_sync_history
// is `users`-only (mig 017) and STAYS a users read. repo_url is NO LONGER selected
// from `users` (PR-2b cutover) — it comes from READY_WORKSPACE_ROWS. github_installation_id
// is the backfilled-solo default source for the per-row workspaces install resolver.
let USERS_ROWS: {
  id: string;
  kb_sync_history?: unknown;
  github_installation_id?: number | null;
  // #5675: arm-1's solo classification + entitlement resolution reads
  // github_username via the same users `.in("id", ids)` chain (select cols are
  // ignored by the mock, so an arm-1 owner row just needs this field present).
  github_username?: string | null;
}[] = [];
let USERS_QUERY_ERROR: { message: string } | null = null;
// #14378 Part 2: arm-1 solo verification reads `workspace_members`.
// When null (default), derives solo-owner rows from USERS_ROWS so existing
// arm-1 fixtures keep working; tests can set explicit rows or an error.
let WORKSPACE_MEMBERS_ROWS:
  | { workspace_id: string; user_id: string; role: string }[]
  | null = null;
let WORKSPACE_MEMBERS_QUERY_ERROR: { message: string } | null = null;
// #5470: per-row install is resolved from the user's solo WORKSPACE via
// resolveInstallationIdForWorkspace (from("workspaces").eq("id", id).maybeSingle()).
// Backfilled-solo invariant (mig 080): the solo workspace install mirrors the
// user's install, so by default the workspace lookup returns the matching
// USERS_ROWS row's github_installation_id. WORKSPACE_INSTALL_BY_ID overrides that
// per-id — used by the newly-connected scenarios (NULL users install, populated
// workspaces install) that the old users-predicate would have false-excluded.
let WORKSPACE_INSTALL_BY_ID: Record<string, number | null> = {};
// PER-TABLE eq spies (deepen P1 / AC7): a SINGLE shared eqSpy cannot prove the
// `repo_status='ready'` filter moved to the `workspaces` chain — it stays green
// even if the filter is wrongly applied to `users`. wsEqSpy pins the readiness
// filter to the workspaces chain; usersEqSpy MUST never see ("repo_status","ready").
const wsEqSpy = vi.fn();
const usersEqSpy = vi.fn();
const usersInSpy = vi.fn();
const isSpy = vi.fn();

function resolveWorkspaceInstall(id: string | undefined): number | null {
  if (id !== undefined && id in WORKSPACE_INSTALL_BY_ID) {
    return WORKSPACE_INSTALL_BY_ID[id];
  }
  return USERS_ROWS.find((r) => r.id === id)?.github_installation_id ?? null;
}

const serviceFrom = vi.fn((table: string) => {
  if (table === "workspaces") {
    // THREE consumers share this chain, distinguished by which terminal/filter
    // they call:
    //   (a) arm-1 scan: .eq("repo_status","ready").is("github_installation_id",null) → await
    //   (b) arms 2/3 Step-A scan: .eq("repo_status","ready") → await (NO .is())
    //   (c) per-row resolver: .eq("id", wsId).maybeSingle()
    // `sawIs` separates (a) from (b) at await time; `idEqVal` drives (c).
    let idEqVal: string | undefined;
    let sawIs = false;
    const chain = {
      select: () => chain,
      eq: (col: string, val: unknown) => {
        wsEqSpy(col, val);
        if (col === "id") idEqVal = val as string;
        return chain;
      },
      is: (col: string, val: unknown) => {
        isSpy(col, val);
        sawIs = true;
        return chain;
      },
      maybeSingle: () =>
        Promise.resolve({
          data: { github_installation_id: resolveWorkspaceInstall(idEqVal) },
          error: null,
        }),
      then: (resolve: (v: unknown) => unknown) => {
        // (a) arm-1 (sawIs) → WORKSPACE_ROWS; (b) Step-A scan → READY_WORKSPACE_ROWS.
        const err = sawIs ? WORKSPACE_QUERY_ERROR : READY_WORKSPACE_QUERY_ERROR;
        const rows = sawIs ? WORKSPACE_ROWS : READY_WORKSPACE_ROWS;
        return Promise.resolve({
          data: err ? null : rows,
          error: err,
        }).then(resolve);
      },
    } as Record<string, unknown>;
    return chain;
  }
  if (table === "users") {
    // PR-2b Shape B Step B: .select("id, kb_sync_history").in("id", ids) → await.
    // No `.eq("repo_status",…)` — readiness moved to the workspaces chain.
    const chain = {
      select: () => chain,
      eq: (col: string, val: unknown) => {
        usersEqSpy(col, val);
        return chain;
      },
      in: (col: string, vals: unknown) => {
        usersInSpy(col, vals);
        return chain;
      },
      then: (resolve: (v: unknown) => unknown) =>
        Promise.resolve({
          data: USERS_QUERY_ERROR ? null : USERS_ROWS,
          error: USERS_QUERY_ERROR,
        }).then(resolve),
    } as Record<string, unknown>;
    return chain;
  }
  if (table === "workspace_members") {
    let rangeFrom: number | null = null;
    let rangeTo: number | null = null;
    const chain: Record<string, unknown> = {};
    for (const m of ["select", "in", "order", "eq"]) {
      chain[m] = () => chain;
    }
    chain.range = (from: number, to: number) => {
      rangeFrom = from;
      rangeTo = to;
      return chain;
    };
    chain.then = (resolve: (v: unknown) => unknown) => {
      const err = WORKSPACE_MEMBERS_QUERY_ERROR ?? USERS_QUERY_ERROR;
      const allRows =
        WORKSPACE_MEMBERS_ROWS !== null
          ? WORKSPACE_MEMBERS_ROWS
          : USERS_ROWS.map((u) => ({
              workspace_id: u.id,
              user_id: u.id,
              role: "owner",
            }));
      const sliced =
        rangeFrom !== null && rangeTo !== null
          ? allRows.slice(rangeFrom, rangeTo + 1)
          : allRows;
      return Promise.resolve({
        data: err ? null : sliced,
        error: err,
      }).then(resolve);
    };
    return chain;
  }
  throw new Error(`unexpected service table ${table}`);
});

vi.mock("@/lib/supabase/service", () => ({
  createServiceClient: () => ({ from: serviceFrom }),
}));

const assertCustomerInstallationBoundSpy = vi.fn();
vi.mock("@/server/github/customer-bindings", () => ({
  assertCustomerInstallationBound: (...args: unknown[]) =>
    assertCustomerInstallationBoundSpy(...args),
}));

const notifyInboxItemSpy = vi.fn(async (..._args: unknown[]) => "inbox-item-id");
vi.mock("@/server/notifications", () => ({
  notifyInboxItem: (...args: unknown[]) => notifyInboxItemSpy(...args),
}));

const addBreadcrumbSpy = vi.fn();
vi.mock("@sentry/nextjs", () => ({
  addBreadcrumb: (breadcrumb: unknown) => addBreadcrumbSpy(breadcrumb),
  captureException: vi.fn(),
}));

import { createHash } from "node:crypto";
const { reportSilentFallbackSpy } = vi.hoisted(() => ({
  reportSilentFallbackSpy: vi.fn(),
}));
const hashUserIdValue = (id: string) =>
  `h-${createHash("sha256").update(id).digest("hex").slice(0, 12)}`;
vi.mock("@/server/observability", () => ({
  reportSilentFallback: reportSilentFallbackSpy,
  warnSilentFallback: vi.fn(),
  hashUserId: (id: string) =>
    `h-${createHash("sha256").update(id).digest("hex").slice(0, 12)}`,
}));
vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) =>
    `h-${createHash("sha256").update(id).digest("hex").slice(0, 12)}`,
}));

const postSentryHeartbeatSpy = vi.fn(async () => {});
vi.mock("@/server/inngest/functions/_cron-shared", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/inngest/functions/_cron-shared")>();
  return { ...actual, postSentryHeartbeat: postSentryHeartbeatSpy };
});

// Arm 3 (#4717) probes GitHub via getDefaultBranchHeadCommitAt. Mock the whole
// module so no real network/token IO runs; each arm-3 test sets its own return.
// (Declared before vi.mock per the file's existing spy pattern — the factory is
// lazy, invoked at import time after this const is initialized.)
const getDefaultBranchHeadCommitAtSpy = vi.fn(
  async (_installationId: number, _owner: string, _repo: string): Promise<number | null> => null,
);
vi.mock("@/server/github-app", () => ({
  getDefaultBranchHeadCommitAt: (...args: unknown[]) =>
    getDefaultBranchHeadCommitAtSpy(...(args as [number, string, string])),
}));

// Arm-1 reconcile asks the shared binding authority (checkBindingAuthority,
// mocked here so no real github-app/network IO runs), then backfills via a
// conditional writeRepoColsToWorkspace (spied to assert the args).
type AuthorityOutcome =
  | { outcome: "owned"; installId: number }
  | { outcome: "no-write" }
  | { outcome: "installation-not-bound" }
  | { outcome: "not-visible" }
  | { outcome: "identity-required" }
  | { outcome: "identity-unavailable" }
  | { outcome: "indeterminate"; stage: string };
const checkBindingAuthoritySpy = vi.fn(
  async (
    _kind: string,
    _args: {
      service: unknown;
      userId: string;
      owner: string;
      repo: string;
      feature: string;
    },
  ): Promise<AuthorityOutcome> => ({ outcome: "not-visible" }),
);
vi.mock("@/server/reachable-installations", () => ({
  BINDING_AUTHORITY_DEADLINE_MS: 20_000,
  checkBindingAuthority: (...a: unknown[]) =>
    checkBindingAuthoritySpy(...(a as Parameters<typeof checkBindingAuthoritySpy>)),
}));

const writeRepoColsSpy = vi.fn(
  async (..._a: unknown[]): Promise<{ written: boolean } | void> => ({ written: true }),
);
vi.mock("@/server/workspace-repo-mirror", () => ({
  writeRepoColsToWorkspace: (...a: unknown[]) => writeRepoColsSpy(...a),
}));

// #5689 item 2 — immediate re-sync after backfill. arm-1 calls syncWorkspace
// (live default-branch HEAD pull) + writes a reconcile_backfill audit row.
type SyncResult =
  | { ok: true; recovered?: boolean }
  | { ok: false; error: unknown; errorClass: string; held?: string };
const syncWorkspaceSpy = vi.fn(async (): Promise<SyncResult> => ({ ok: true }));
vi.mock("@/server/workspace-sync", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace-sync")>();
  return { ...actual, syncWorkspace: (...a: unknown[]) => syncWorkspaceSpy(...(a as [])) };
});
vi.mock("@/server/workspace-resolver", async (importOriginal) => {
  const actual = await importOriginal<typeof import("@/server/workspace-resolver")>();
  return {
    ...actual,
    workspacePathForWorkspaceId: (id: string) => `/workspaces/${id}`,
  };
});
const appendKbSyncRowForWorkspaceSpy = vi.fn(async (): Promise<void> => {});
vi.mock("@/server/session-sync", async (importOriginal) => {
  const actual =
    await importOriginal<typeof import("@/server/session-sync")>();
  return {
    ...actual,
    appendKbSyncRowForWorkspace: (...a: unknown[]) =>
      appendKbSyncRowForWorkspaceSpy(...(a as [])),
  };
});
// Keep repeated vi.resetModules() from constructing a pino transport per test.
// Sibling real modules still receive both logger export shapes (#14411).
vi.mock("@/server/logger", () => {
  const makeLogger = () => ({
    info: vi.fn(),
    warn: vi.fn(),
    error: vi.fn(),
    debug: vi.fn(),
  });
  return { default: makeLogger(), createChildLogger: makeLogger };
});
// node:fs — control workspaceDirExists per test (default: dir present).
const fsStatSpy = vi.fn(async () => ({ isDirectory: () => true }));
vi.mock("node:fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("node:fs")>();
  return {
    ...actual,
    promises: { ...actual.promises, stat: (...a: unknown[]) => fsStatSpy(...(a as [])) },
  };
});

const logger = { warn: vi.fn(), info: vi.fn(), error: vi.fn() };

function makeStep() {
  const calls: { name: string }[] = [];
  // sendEvent spy: arm-1 must NEVER emit an Inngest event (ADR-033 I6). Present
  // so a regression that calls step.sendEvent is caught by assertion, not a throw.
  const sendEvent = vi.fn(async () => {});
  return {
    calls,
    sendEvent,
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      const result = await cb();
      calls.push({ name });
      return result;
    },
  };
}

beforeEach(() => {
  WORKSPACE_ROWS = [];
  WORKSPACE_QUERY_ERROR = null;
  READY_WORKSPACE_ROWS = [];
  READY_WORKSPACE_QUERY_ERROR = null;
  USERS_ROWS = [];
  USERS_QUERY_ERROR = null;
  WORKSPACE_MEMBERS_ROWS = null;
  WORKSPACE_MEMBERS_QUERY_ERROR = null;
  WORKSPACE_INSTALL_BY_ID = {};
  serviceFrom.mockClear();
  notifyInboxItemSpy.mockClear();
  notifyInboxItemSpy.mockResolvedValue("inbox-item-id");
  assertCustomerInstallationBoundSpy.mockReset();
  assertCustomerInstallationBoundSpy.mockResolvedValue(undefined);
  addBreadcrumbSpy.mockReset();
  wsEqSpy.mockClear();
  usersEqSpy.mockClear();
  usersInSpy.mockClear();
  isSpy.mockClear();
  reportSilentFallbackSpy.mockReset();
  postSentryHeartbeatSpy.mockClear();
  getDefaultBranchHeadCommitAtSpy.mockReset();
  getDefaultBranchHeadCommitAtSpy.mockResolvedValue(null);
  checkBindingAuthoritySpy.mockReset();
  checkBindingAuthoritySpy.mockResolvedValue({ outcome: "not-visible" });
  writeRepoColsSpy.mockReset();
  writeRepoColsSpy.mockResolvedValue({ written: true });
  syncWorkspaceSpy.mockReset();
  syncWorkspaceSpy.mockResolvedValue({ ok: true });
  appendKbSyncRowForWorkspaceSpy.mockReset();
  appendKbSyncRowForWorkspaceSpy.mockResolvedValue(undefined);
  fsStatSpy.mockReset();
  fsStatSpy.mockResolvedValue({ isDirectory: () => true });
  logger.info.mockClear();
  vi.resetModules();
  process.env.INNGEST_SIGNING_KEY = "signkey-test-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
  process.env.INNGEST_EVENT_KEY = "evtkey-test-bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
  process.env.INNGEST_DEV = "1";
});
afterEach(() => {
  restoreEnv("INNGEST_SIGNING_KEY");
  restoreEnv("INNGEST_EVENT_KEY");
  restoreEnv("INNGEST_DEV");
  vi.useRealTimers(); // the gap==N boundary test fakes time; restore for siblings
});

async function importHandler() {
  const mod = await import("@/server/inngest/functions/cron-workspace-sync-health");
  return mod.cronWorkspaceSyncHealthHandler;
}

describe("cron-workspace-sync-health — filters", () => {
  it("scans for repo_status='ready' AND github_installation_id IS NULL", async () => {
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(wsEqSpy).toHaveBeenCalledWith("repo_status", "ready");
    expect(isSpy).toHaveBeenCalledWith("github_installation_id", null);
  });
});

describe("cron-workspace-sync-health — reporting", () => {
  it("reports each ready+NULL-install workspace to Sentry via reportSilentFallback", async () => {
    WORKSPACE_ROWS = [
      { id: "ws-A", repo_url: "https://github.com/synthetic-org/synthetic-repo" },
      { id: "ws-B", repo_url: "https://github.com/synthetic-org/widget" },
    ];
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(result).toEqual({
      ok: true,
      findings: [
        { workspaceId: "ws-A", repoUrl: "https://github.com/synthetic-org/synthetic-repo" },
        { workspaceId: "ws-B", repoUrl: "https://github.com/synthetic-org/widget" },
      ],
      error: null,
    });
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(2);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "ready-null-installation",
        extra: expect.objectContaining({ workspaceId: "ws-A" }),
      }),
    );
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
      expect.objectContaining({ ok: true }),
    );
  });

  it("reports nothing when no workspace is in the unreachable state", async () => {
    WORKSPACE_ROWS = [];
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(result).toEqual({ ok: true, findings: [], error: null });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
      expect.objectContaining({ ok: true }),
    );
  });
});

describe("cron-workspace-sync-health — DB error", () => {
  it("reports the scan failure once and returns ok:false with no findings", async () => {
    WORKSPACE_QUERY_ERROR = { message: "connection refused" };
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(result).toEqual({ ok: false, findings: [], error: "connection refused" });
    // One report for the scan failure; none for findings.
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ feature: "workspace-sync-health", op: "scan" }),
    );
    // Heartbeat reflects the probe failure.
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
      expect.objectContaining({ ok: false }),
    );
  });

  it("does NOT mutate workspaces (read-only: no update/upsert/delete on the chain)", async () => {
    WORKSPACE_ROWS = [{ id: "ws-A", repo_url: "https://github.com/synthetic-org/y" }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // The mock chain only exposes select/eq/is/then; any update/upsert/delete
    // call would throw "is not a function". Reaching here proves read-only.
    expect(serviceFrom).toHaveBeenCalledWith("workspaces");
  });
});

// Item 2 (#4712): ready + INSTALLED users whose LATEST kb_sync_history row is
// ok:false. Scans `users` (where kb_sync_history lives), reports op:"stale-sync-failed".
describe("cron-workspace-sync-health — stale-sync-failed (item 2)", () => {
  const okFalse = { at: "2026-05-30T00:00:00Z", trigger: "webhook_push", ok: false, error_class: "sync_failed", sync_completed_at: 1 };
  const okTrue = { at: "2026-05-31T00:00:00Z", trigger: "webhook_push", ok: true, sync_completed_at: 2 };
  const legacy = { date: "2026-05-29", count: 3 };

  it("reads readiness from workspaces (Shape B), then fetches users by .in(id) — NEVER eq(repo_status) on users", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-X", repo_url: null }];
    USERS_ROWS = [{ id: "user-X", kb_sync_history: [okTrue, okFalse] }];
    WORKSPACE_INSTALL_BY_ID = { "user-X": 42 };
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // Readiness filter is PINNED to the workspaces chain (deepen P1 / AC7) — a
    // shared eqSpy could not prove this. The users chain must NEVER see it.
    expect(wsEqSpy).toHaveBeenCalledWith("repo_status", "ready");
    expect(usersEqSpy).not.toHaveBeenCalledWith("repo_status", "ready");
    // Step B fetches kb_sync_history from users by the ready workspace ids.
    expect(serviceFrom).toHaveBeenCalledWith("users");
    expect(usersInSpy).toHaveBeenCalledWith("id", ["user-X"]);
    // Per-row workspaces install resolve (eq("id", user.id) on the workspaces chain).
    expect(wsEqSpy).toHaveBeenCalledWith("id", "user-X");
  });

  it("reports a user whose LATEST row is ok:false exactly once (op:stale-sync-failed, hashed userId)", async () => {
    // Installed user (backfilled-solo: the workspace install mirrors the user's).
    READY_WORKSPACE_ROWS = [{ id: "user-X", repo_url: null }];
    USERS_ROWS = [{ id: "user-X", kb_sync_history: [okTrue, okFalse], github_installation_id: 99 }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "stale-sync-failed",
        extra: expect.objectContaining({ userId: "user-X" }),
      }),
    );
    // Prove the install came through the workspaces resolver (eq("id", user.id)),
    // not a residual users-column read — the mock's backfilled-solo fallback
    // sources both from the same value, so without this assertion the test would
    // pass even if the code reverted to reading users.github_installation_id.
    expect(wsEqSpy).toHaveBeenCalledWith("id", "user-X");
  });

  it("does NOT report when the latest row is ok:true (even if an older row failed)", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-recovered", repo_url: null }];
    USERS_ROWS = [{ id: "user-recovered", kb_sync_history: [okFalse, okTrue] }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("does NOT report when the latest row is a legacy {date,count} row", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-legacy", repo_url: null }];
    USERS_ROWS = [{ id: "user-legacy", kb_sync_history: [okFalse, legacy] }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("does NOT report when history is empty (went-quiet / NULL-install class, deferred #4717)", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-empty", repo_url: null }];
    USERS_ROWS = [{ id: "user-empty", kb_sync_history: [] }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("Direction A (latent-bug fix): reports a newly-connected user (NO users.repo_status write, workspaces.repo_status='ready')", async () => {
    // Pre-PR-2b the arm filtered on STALE users.repo_status, which was never
    // written for newly-connected users → false-EXCLUDED. Shape B scans the
    // authoritative workspaces.repo_status, so this row is now CAUGHT. The
    // backfilled-solo install resolves the per-row workspaces install.
    READY_WORKSPACE_ROWS = [{ id: "user-new", repo_url: null }];
    USERS_ROWS = [{ id: "user-new", kb_sync_history: [okTrue, okFalse] }];
    WORKSPACE_INSTALL_BY_ID = { "user-new": 777 };
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "stale-sync-failed",
        extra: expect.objectContaining({ userId: "user-new" }),
      }),
    );
  });

  it("Direction B (symmetric drop): does NOT report a stale-users-ready user whose live workspaces.repo_status != 'ready'", async () => {
    // Pre-PR-2b the STALE users.repo_status='ready' kept this user in the scan
    // even though the LIVE workspaces.repo_status flipped to 'error'. workspaces
    // is the source of truth (mig 108): the Step-A scan returns no ready row for
    // this user, so it is never fetched in Step B → not reported. The drop is
    // intentional (deepen P1) — exactly the rows whose users column froze.
    READY_WORKSPACE_ROWS = []; // workspaces.repo_status='error' → excluded from Step A
    USERS_ROWS = [{ id: "user-stale", kb_sync_history: [okTrue, okFalse] }];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // Step A returned no ready workspaces → users is never fetched at all.
    expect(usersInSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("zero ready workspaces → step-scoped early return, heartbeat STILL posts (no bubble to handler)", async () => {
    // Step A returns no ready rows → the `ids.length===0` early return fires
    // INSIDE the step.run callback (returns {reported:0}), it does NOT bubble to
    // the handler — so the separate sentry-heartbeat step.run still runs (deepen P2).
    READY_WORKSPACE_ROWS = [];
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(usersInSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(
      expect.objectContaining({ ok: true }),
    );
    // Arm-1 top-level return unaffected.
    expect(result).toEqual({ ok: true, findings: [], error: null });
  });

  it("#5470: skips a row whose solo workspace has no install (per-row equivalent of the dropped predicate)", async () => {
    // Latest ok:false but the workspace install is NULL → genuinely not connected
    // → skipped (not reported), exactly as the old predicate filtered it out.
    READY_WORKSPACE_ROWS = [{ id: "user-noinstall", repo_url: null }];
    USERS_ROWS = [
      { id: "user-noinstall", kb_sync_history: [okTrue, okFalse], github_installation_id: null },
    ];
    WORKSPACE_INSTALL_BY_ID = { "user-noinstall": null };
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("reports the users-fetch DB error once (op:scan-stale) and does not crash the function", async () => {
    // Step A returns ready workspaces so Step B (the users .in() fetch) runs and
    // errors. Both arms reuse their existing slugs (no new op minted — plan).
    READY_WORKSPACE_ROWS = [{ id: "user-X", repo_url: "https://github.com/acme/widget" }];
    USERS_QUERY_ERROR = { message: "users scan failed" };
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    // Top-level return is unchanged (item-1 ScanResult); item-2 reports in-place.
    expect(result).toEqual({ ok: true, findings: [], error: null });
    // Arm 2 (op:scan-stale) AND arm 3 (op:scan-went-quiet) both scan `users`, so
    // a shared users-table outage blinds both and each reports once. Assert BOTH
    // ops explicitly rather than a bare count(2) — the count silently encodes
    // "two arms read users" and would mask an arm-3 regression that double-reports
    // scan-stale; per-op assertions point a future failure at the right arm.
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ feature: "workspace-sync-health", op: "scan-stale" }),
    );
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ feature: "workspace-sync-health", op: "scan-went-quiet" }),
    );
  });

  it("typed-skips an unbound installation instead of reporting stale-sync-failed", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-unbound", repo_url: null }];
    USERS_ROWS = [
      { id: "user-unbound", kb_sync_history: [okFalse], github_installation_id: 99 },
    ];
    assertCustomerInstallationBoundSpy.mockRejectedValueOnce(
      new InstallationNotBoundError(99),
    );
    const handler = await importHandler();

    await handler({ step: makeStep(), logger });

    expect(assertCustomerInstallationBoundSpy).toHaveBeenCalledWith(99);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(addBreadcrumbSpy).toHaveBeenCalledTimes(1);
    expect(addBreadcrumbSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        level: "info",
        data: expect.objectContaining({ workspaceIdHash: hashUserIdValue("user-unbound") }),
      }),
    );
    expect(JSON.stringify(addBreadcrumbSpy.mock.calls)).not.toContain("user-unbound");
  });

  it("propagates credential and unknown arm-2 binding-check failures", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-binding-error", repo_url: null }];
    USERS_ROWS = [
      {
        id: "user-binding-error",
        kb_sync_history: [okFalse],
        github_installation_id: 99,
      },
    ];
    assertCustomerInstallationBoundSpy.mockRejectedValueOnce(
      new Error("synthetic credential unavailable"),
    );
    const handler = await importHandler();

    await expect(handler({ step: makeStep(), logger })).rejects.toThrow(
      "synthetic credential unavailable",
    );
    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "stale-sync-failed" }),
    );
  });
});

// Item 3 (#4717): the WENT-QUIET class — ready + installed users whose LATEST
// kb_sync_history row is ok:true but whose repo's default branch has commits the
// workspace never synced. Scans `users` (mirrors arm 2 → mutually exclusive by
// latest-row ok-polarity); probes GitHub for the default-branch HEAD commit;
// reports op:"went-quiet" (hashed userId). Read-only; never throws past its step.
describe("cron-workspace-sync-health — went-quiet (item 3, #4717)", () => {
  const DAY = 24 * 60 * 60 * 1000;
  // PR-2b Shape B: repo_url now comes from the `workspaces` Step-A row, NOT users.
  // This helper pushes the workspaces side into READY_WORKSPACE_ROWS and returns
  // the users-side row ({id, kb_sync_history, github_installation_id}) for USERS_ROWS.
  function userRow(
    overrides: Partial<{
      id: string;
      repo_url: string | null;
      github_installation_id: number | null;
      lastOkDaysAgo: number;
      extraHistory: unknown[];
    }> = {},
  ) {
    const {
      id = "user-Q",
      repo_url = "https://github.com/acme/widget",
      github_installation_id = 123,
      lastOkDaysAgo = 10,
      extraHistory = [],
    } = overrides;
    const okAt = Date.now() - lastOkDaysAgo * DAY;
    const okTrue = {
      at: new Date(okAt).toISOString(),
      trigger: "webhook_push",
      ok: true,
      sync_completed_at: okAt,
    };
    // The ready workspace carries the repo_url (Step A); the user carries history.
    READY_WORKSPACE_ROWS.push({ id, repo_url });
    return { id, github_installation_id, kb_sync_history: [...extraHistory, okTrue] };
  }

  it("fires once when the default-branch HEAD commit is newer than lastOk and gap > N days", async () => {
    USERS_ROWS = [userRow({ lastOkDaysAgo: 10 })];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now() - 1 * DAY);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).toHaveBeenCalledWith("customer", 123, "acme", "widget");
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "went-quiet",
        extra: expect.objectContaining({ userId: "user-Q" }),
      }),
    );
  });

  it("does NOT fire when the repo is idle (HEAD commit older than lastOk)", async () => {
    USERS_ROWS = [userRow({ lastOkDaysAgo: 10 })];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now() - 30 * DAY);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("Direction B (symmetric drop): drops a stale-users-ready, would-be-quiet user whose live workspaces.repo_status != 'ready' — at the workspaces gate, NOT a stale users path", async () => {
    // Mirror of arm 2's Direction B. The user looks went-quiet (latest row
    // ok:true, 10d stale, with a default-branch commit since) but workspaces is
    // the source of truth (mig 108): Step A returns NO ready row for this user,
    // so it is never fetched in Step B → never probed → never reported. This
    // proves the drop happens at the workspaces readiness gate, not via any
    // residual stale `users.repo_status` read.
    READY_WORKSPACE_ROWS = []; // workspaces.repo_status='error' → excluded from Step A
    USERS_ROWS = [
      {
        id: "user-quietstale",
        github_installation_id: 123,
        kb_sync_history: [
          { at: new Date(Date.now() - 10 * DAY).toISOString(), trigger: "webhook_push", ok: true, sync_completed_at: 1 },
        ],
      },
    ];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now()); // brand-new commit
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // Step A returned no ready workspaces → users is never fetched, the GitHub
    // probe is never called, and nothing is reported.
    expect(usersInSpy).not.toHaveBeenCalled();
    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("does NOT fire (or probe) when the last sync is fresh (gap <= N days)", async () => {
    USERS_ROWS = [userRow({ lastOkDaysAgo: 1 })];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("does NOT fire at the gap == N boundary (fire requires strictly > N days)", async () => {
    vi.useFakeTimers();
    const fixed = new Date("2026-06-01T00:00:00Z").getTime();
    vi.setSystemTime(fixed);
    READY_WORKSPACE_ROWS = [{ id: "user-B", repo_url: "https://github.com/acme/widget" }];
    USERS_ROWS = [
      {
        id: "user-B",
        github_installation_id: 123,
        kb_sync_history: [
          { at: new Date(fixed - 3 * DAY).toISOString(), trigger: "webhook_push", ok: true, sync_completed_at: fixed - 3 * DAY },
        ],
      },
    ];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(fixed); // brand-new push
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // gap == maxGap ⇒ `<= maxGap` ⇒ fresh ⇒ skipped before the probe.
    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("respects the cross-clock FRESHNESS_SLACK_MS boundary (commit within slack → no fire; beyond → fire)", async () => {
    // Fake time so the HEAD-vs-lastOk gap is exact (slack = 5min). lastOk is 10d
    // stale (clause b holds), so only clause (a) — the cross-clock slack — decides.
    vi.useFakeTimers();
    const fixed = new Date("2026-06-01T00:00:00Z").getTime();
    vi.setSystemTime(fixed);
    const lastOk = fixed - 10 * DAY;
    const baseWs = { id: "user-slack", repo_url: "https://github.com/acme/widget" };
    const baseRow = {
      id: "user-slack",
      github_installation_id: 123,
      kb_sync_history: [
        { at: new Date(lastOk).toISOString(), trigger: "webhook_push", ok: true, sync_completed_at: lastOk },
      ],
    };

    // (i) commit 2min after lastOk — inside the 5min slack → must NOT fire.
    READY_WORKSPACE_ROWS = [baseWs];
    USERS_ROWS = [baseRow];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(lastOk + 2 * 60 * 1000);
    let handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();

    // (ii) commit 6min after lastOk — beyond the slack → fires.
    reportSilentFallbackSpy.mockReset();
    READY_WORKSPACE_ROWS = [baseWs];
    USERS_ROWS = [baseRow];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(lastOk + 6 * 60 * 1000);
    handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "went-quiet", extra: expect.objectContaining({ userId: "user-slack" }) }),
    );
  });

  it("does NOT fire for a latest ok:false row (arm 2 owns it; arm 3 skips)", async () => {
    READY_WORKSPACE_ROWS = [{ id: "user-F", repo_url: "https://github.com/acme/widget" }];
    USERS_ROWS = [
      {
        id: "user-F",
        github_installation_id: 123,
        kb_sync_history: [
          { at: new Date(Date.now() - 10 * DAY).toISOString(), trigger: "webhook_push", ok: false, error_class: "sync_failed", sync_completed_at: 1 },
        ],
      },
    ];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    // Only arm 2 fires for this row.
    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "stale-sync-failed" }),
    );
  });

  it("does NOT fire or probe a user missing github_installation_id or repo_url", async () => {
    const oldOk = (id: string) => ({ at: new Date(Date.now() - 10 * DAY).toISOString(), trigger: "webhook_push", ok: true, sync_completed_at: 1, _id: id });
    // repo_url now comes from the workspaces Step-A row: user-norepo's workspace
    // carries a null repo_url; user-noinstall has a repo but no install.
    READY_WORKSPACE_ROWS = [
      { id: "user-noinstall", repo_url: "https://github.com/acme/widget" },
      { id: "user-norepo", repo_url: null },
    ];
    USERS_ROWS = [
      { id: "user-noinstall", github_installation_id: null, kb_sync_history: [oldOk("a")] },
      { id: "user-norepo", github_installation_id: 123, kb_sync_history: [oldOk("b")] },
    ];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("does NOT fire when the repo has no commits (helper returns null)", async () => {
    USERS_ROWS = [userRow({ lastOkDaysAgo: 10 })];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(null);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("#5470 Test Scenario 7: fires for a newly-connected user (NULL legacy users install, workspaces install resolves the probe)", async () => {
    // users.github_installation_id NULL, but the solo workspace install IS set →
    // the resolver supplies the install for the GitHub probe (keyed id=user.id).
    USERS_ROWS = [userRow({ id: "user-newq", github_installation_id: null, lastOkDaysAgo: 10 })];
    WORKSPACE_INSTALL_BY_ID = { "user-newq": 555 };
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now() - 1 * DAY);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // Probe runs with the WORKSPACE-resolved install (555), not the NULL users col.
    expect(getDefaultBranchHeadCommitAtSpy).toHaveBeenCalledWith("customer", 555, "acme", "widget");
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        op: "went-quiet",
        extra: expect.objectContaining({ userId: "user-newq" }),
      }),
    );
  });

  it("does NOT fire for empty or legacy {date,count} history", async () => {
    READY_WORKSPACE_ROWS = [
      { id: "user-empty", repo_url: "https://github.com/acme/a" },
      { id: "user-legacy", repo_url: "https://github.com/acme/b" },
    ];
    USERS_ROWS = [
      { id: "user-empty", github_installation_id: 123, kb_sync_history: [] },
      { id: "user-legacy", github_installation_id: 123, kb_sync_history: [{ date: "2026-05-29", count: 3 }] },
    ];
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("reports op:went-quiet-probe and continues when the GitHub probe throws", async () => {
    USERS_ROWS = [userRow({ id: "user-probe", lastOkDaysAgo: 10 })];
    getDefaultBranchHeadCommitAtSpy.mockRejectedValue(new Error("404 repo gone"));
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        op: "went-quiet-probe",
        extra: expect.objectContaining({ userId: "user-probe" }),
      }),
    );
    // Arm-1 return + heartbeat unaffected by an arm-3 probe failure.
    expect(result).toEqual({ ok: true, findings: [], error: null });
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(expect.objectContaining({ ok: true }));
  });

  it("reports op:scan-went-quiet on a users-fetch DB error and still posts the heartbeat", async () => {
    // Step A returns a ready workspace so Step B (users .in() fetch) runs and errors.
    READY_WORKSPACE_ROWS = [{ id: "user-X", repo_url: "https://github.com/acme/widget" }];
    USERS_QUERY_ERROR = { message: "users scan failed" };
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ feature: "workspace-sync-health", op: "scan-went-quiet" }),
    );
    expect(result).toEqual({ ok: true, findings: [], error: null });
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(expect.objectContaining({ ok: true }));
  });

  it("typed-skips an unbound installation before the GitHub probe, without went-quiet reports", async () => {
    USERS_ROWS = [userRow({ id: "user-unbound-q", lastOkDaysAgo: 10 })];
    assertCustomerInstallationBoundSpy.mockRejectedValueOnce(
      new InstallationNotBoundError(123),
    );
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();

    const result = await handler({ step: makeStep(), logger });

    expect(result).toEqual({ ok: true, findings: [], error: null });
    expect(assertCustomerInstallationBoundSpy).toHaveBeenCalledWith(123);
    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(addBreadcrumbSpy).toHaveBeenCalledTimes(1);
    expect(addBreadcrumbSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        level: "info",
        data: expect.objectContaining({ workspaceIdHash: hashUserIdValue("user-unbound-q") }),
      }),
    );
    expect(postSentryHeartbeatSpy).toHaveBeenCalledWith(expect.objectContaining({ ok: true }));
  });

  it("typed-skips a refusal raised by the probe after the entry re-check, without a probe error report", async () => {
    USERS_ROWS = [userRow({ id: "user-unbound-race-q", lastOkDaysAgo: 10 })];
    getDefaultBranchHeadCommitAtSpy.mockRejectedValue(
      new InstallationNotBoundError(123),
    );
    const handler = await importHandler();

    await handler({ step: makeStep(), logger });

    expect(assertCustomerInstallationBoundSpy).toHaveBeenCalledWith(123);
    expect(getDefaultBranchHeadCommitAtSpy).toHaveBeenCalledTimes(1);
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(addBreadcrumbSpy).toHaveBeenCalledTimes(1);
    expect(addBreadcrumbSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        level: "info",
        data: expect.objectContaining({ workspaceIdHash: hashUserIdValue("user-unbound-race-q") }),
      }),
    );
  });

  it("propagates credential and unknown arm-3 binding-check failures", async () => {
    USERS_ROWS = [userRow({ id: "user-binding-error-q", lastOkDaysAgo: 10 })];
    assertCustomerInstallationBoundSpy.mockRejectedValueOnce(
      new Error("synthetic credential unavailable"),
    );
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();

    await expect(handler({ step: makeStep(), logger })).rejects.toThrow(
      "synthetic credential unavailable",
    );
    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "went-quiet-probe" }),
    );
  });
});

// #5675: arm-1 is no longer a pure reporter — for a ready+NULL-install SOLO
// workspace it backfills github_installation_id, resolving the install via the
// entitlement-scoped connect-path resolvers (solo only; team installs are never
// auto-detected). Unresolvable / team findings keep the visible folded signal;
// a degraded probe no-ops as transient.
describe("cron-workspace-sync-health — arm-1 reconcile (#5675)", () => {
  const SOLO_URL = "https://github.com/synthetic-owner/synthetic-repo";

  function skipReport(workspaceId: string) {
    return reportSilentFallbackSpy.mock.calls.find(
      (c) =>
        (c[1] as { op?: string }).op === "ready-null-installation" &&
        (c[1] as { extra?: { workspaceId?: string } }).extra?.workspaceId === workspaceId,
    );
  }

  it("solo owner with write on the repository: conditional backfill of the owned id, no signal", async () => {
    WORKSPACE_ROWS = [{ id: "solo-1", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    const handler = await importHandler();
    const step = makeStep();
    await handler({ step, logger });

    expect(checkBindingAuthoritySpy).toHaveBeenCalledWith(
      "customer",
      expect.objectContaining({
        userId: "solo-1",
        owner: "synthetic-owner",
        repo: "synthetic-repo",
        feature: "workspace-sync-health",
      }),
    );
    // Conditional write: only while the installation is still null and the
    // repository URL is unchanged.
    expect(writeRepoColsSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      { github_installation_id: 501 },
      { match: { github_installation_id: null, repo_url: SOLO_URL } },
    );
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(step.calls).toContainEqual({ name: "reconcile-solo-1" });
  });

  it("a conditional write that matched 0 rows: no re-sync and no Sentry event", async () => {
    WORKSPACE_ROWS = [{ id: "solo-1", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    writeRepoColsSpy.mockResolvedValue({ written: false });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(syncWorkspaceSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it.each([
    ["no-write", { outcome: "no-write" }, "owner-lacks-repo-write"],
    ["not-visible", { outcome: "not-visible" }, "needs-reauth"],
  ] as const)("%s: skip with its reason, no write, the signal kept", async (_label, result, reason) => {
    WORKSPACE_ROWS = [{ id: "solo-2", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-2", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue(result);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    expect(skipReport("solo-2")?.[1]).toMatchObject({ tags: { reason } });
  });

  it("installation-not-bound: one info breadcrumb with hashed workspaceId, no per-tick report, no write or sync", async () => {
    WORKSPACE_ROWS = [{ id: "solo-unbound", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-unbound", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "installation-not-bound" });
    const handler = await importHandler();

    await handler({ step: makeStep(), logger });

    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    expect(syncWorkspaceSpy).not.toHaveBeenCalled();
    expect(skipReport("solo-unbound")).toBeUndefined();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(addBreadcrumbSpy).toHaveBeenCalledTimes(1);
    expect(addBreadcrumbSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        level: "info",
        data: expect.objectContaining({
          workspaceIdHash: hashUserIdValue("solo-unbound"),
          reason: "installation-not-bound",
        }),
      }),
    );
    expect(JSON.stringify(addBreadcrumbSpy.mock.calls)).not.toContain("solo-unbound");
  });

  it("the skip arm reports through the message path with the reason tag and a per-reason fingerprint", async () => {
    WORKSPACE_ROWS = [{ id: "solo-2", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-2", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "no-write" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    const report = skipReport("solo-2");
    expect(report?.[0]).toBeNull();
    expect(report?.[1]).toMatchObject({
      feature: "workspace-sync-health",
      op: "ready-null-installation",
      tags: { reason: "owner-lacks-repo-write" },
      fingerprint: ["workspace-sync-health", "ready-null-installation", "owner-lacks-repo-write"],
      message: "workspace has a repository but no installation binding",
    });
    // No repository URL rides on the event.
    expect(JSON.stringify(report)).not.toContain("synthetic-repo");
  });

  it("team workspace (finding id is not a users.id): skip(team-workspace-never-auto-detect), no authority call", async () => {
    WORKSPACE_ROWS = [{ id: "team-uuid", repo_url: "https://github.com/synthetic-org/repo" }];
    USERS_ROWS = []; // no users row for this id → not solo
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(checkBindingAuthoritySpy).not.toHaveBeenCalled();
    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    expect(skipReport("team-uuid")?.[1]).toMatchObject({
      tags: { reason: "team-workspace-never-auto-detect" },
    });
  });

  it("an owner with no GitHub login: skip(owner-login-unresolved)", async () => {
    WORKSPACE_ROWS = [{ id: "solo-3", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-3", github_username: null }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "identity-required" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    expect(skipReport("solo-3")?.[1]).toMatchObject({ tags: { reason: "owner-login-unresolved" } });
  });

  it("a degraded login read is transient: no write, no skip signal", async () => {
    WORKSPACE_ROWS = [{ id: "solo-4", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-4", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValueOnce({ outcome: "identity-unavailable" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    expect(skipReport("solo-4")).toBeUndefined();
  });

  it("an inconclusive answer (including covered-probe) is transient: no write, one folded arm1-indeterminate signal", async () => {
    WORKSPACE_ROWS = [
      { id: "solo-4", repo_url: SOLO_URL },
      { id: "solo-5", repo_url: SOLO_URL },
    ];
    USERS_ROWS = [
      { id: "solo-4", github_username: "synthetic-owner" },
      { id: "solo-5", github_username: "synthetic-owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "indeterminate", stage: "covered-probe" });
    const handler = await importHandler();
    const step = makeStep();
    await handler({ step, logger });

    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    const folded = reportSilentFallbackSpy.mock.calls.filter(
      (c) => (c[1] as { op?: string }).op === "arm1-indeterminate",
    );
    expect(folded).toHaveLength(1);
    expect(folded[0][0]).toBeNull();
    expect(folded[0][1]).toMatchObject({
      feature: "workspace-sync-health",
      tags: { stage: "covered-probe" },
      extra: { count: 2 },
    });
    expect(step.calls).toContainEqual({ name: "report-arm1-indeterminate" });
    expect(reportSilentFallbackSpy.mock.calls.some(
      (c) => (c[1] as { op?: string }).op === "ready-null-installation",
    )).toBe(false);
  });

  it("arm1-indeterminate is emitted exactly once even when the steps replay", async () => {
    WORKSPACE_ROWS = [{ id: "solo-4", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-4", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "indeterminate", stage: "write-check" });
    // Inngest-style memoization: a step that already completed returns its
    // stored result on replay without running its callback again.
    const memo = new Map<string, unknown>();
    const replayStep = {
      calls: [] as { name: string }[],
      sendEvent: vi.fn(async () => {}),
      async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
        if (memo.has(name)) return memo.get(name) as T;
        const result = await cb();
        memo.set(name, result);
        return result;
      },
    };
    const handler = await importHandler();
    await handler({ step: replayStep, logger });
    await handler({ step: replayStep, logger });

    const folded = reportSilentFallbackSpy.mock.calls.filter(
      (c) => (c[1] as { op?: string }).op === "arm1-indeterminate",
    );
    expect(folded).toHaveLength(1);
  });

  it("a repository URL that does not parse strictly: skip(malformed-repo-url), no authority call, the signal kept", async () => {
    WORKSPACE_ROWS = [
      { id: "solo-mal", repo_url: null },
      { id: "solo-mal-2", repo_url: "https://example.com/synthetic-owner/synthetic-repo" },
      { id: "solo-mal-3", repo_url: "https://github.com/synthetic-owner/.." },
    ];
    USERS_ROWS = [
      { id: "solo-mal", github_username: "synthetic-owner" },
      { id: "solo-mal-2", github_username: "synthetic-owner" },
      { id: "solo-mal-3", github_username: "synthetic-owner" },
    ];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(checkBindingAuthoritySpy).not.toHaveBeenCalled();
    expect(writeRepoColsSpy).not.toHaveBeenCalled();
    for (const id of ["solo-mal", "solo-mal-2", "solo-mal-3"]) {
      expect(skipReport(id)?.[1]).toMatchObject({ tags: { reason: "malformed-repo-url" } });
    }
  });

  it("arm-1 top-level return is unchanged ScanResult; logs deterministic {reconciled,skipped,transient}", async () => {
    WORKSPACE_ROWS = [
      { id: "solo-1", repo_url: SOLO_URL }, // reconciled
      { id: "team-uuid", repo_url: "https://github.com/synthetic-org/repo" }, // skip (team)
    ];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    const handler = await importHandler();
    const result = await handler({ step: makeStep(), logger });

    expect(result).toEqual({
      ok: true,
      findings: [
        { workspaceId: "solo-1", repoUrl: SOLO_URL },
        { workspaceId: "team-uuid", repoUrl: "https://github.com/synthetic-org/repo" },
      ],
      error: null,
    });
    expect(logger.info).toHaveBeenCalledWith(
      expect.objectContaining({
        fn: "cron-workspace-sync-health",
        reconciled: 1,
        skipped: 1,
        transient: 0,
      }),
      expect.any(String),
    );
  });

  it("a workspace backfilled by arm-1 does not spuriously fire arm-2 (stale) or arm-3 (went-quiet) in the same invocation", async () => {
    WORKSPACE_ROWS = [{ id: "solo-1", repo_url: SOLO_URL }];
    READY_WORKSPACE_ROWS = [{ id: "solo-1", repo_url: SOLO_URL }];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner", kb_sync_history: [] }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    getDefaultBranchHeadCommitAtSpy.mockResolvedValue(Date.now());
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(writeRepoColsSpy).toHaveBeenCalledTimes(1);
    expect(getDefaultBranchHeadCommitAtSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "stale-sync-failed" }),
    );
    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "went-quiet" }),
    );
  });
});

describe("cron-workspace-sync-health — arm-1 immediate re-sync after backfill (#5689 item 2)", () => {
  const SOLO = { id: "solo-1", repo_url: "https://github.com/synthetic-owner/repo" };
  function reconcilable() {
    WORKSPACE_ROWS = [SOLO];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
  }

  it("3.1: reconciled solo → backfills, then syncs live HEAD and writes a reconcile_backfill ok:true audit row; emits NO Inngest event (I6)", async () => {
    reconcilable();
    const handler = await importHandler();
    const step = makeStep();
    await handler({ step, logger });

    // backfill first, then sync (op:"manual" — system-resync convention, no op-union widening).
    expect(writeRepoColsSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      { github_installation_id: 501 },
      { match: { github_installation_id: null, repo_url: SOLO.repo_url } },
    );
    expect(syncWorkspaceSpy).toHaveBeenCalledWith(
      501,
      "/workspaces/solo-1",
      expect.anything(),
      // #12718 D27 + review D43: a system job, so the self-heal merge reads the repo by workspace id through the service
      // client (no tenant mint for a non-user), and no userId is passed at all
      { system: true, op: "manual", workspaceId: "solo-1" },
    );
    expect(syncWorkspaceSpy.mock.calls[0]).toHaveLength(4);
    expect((syncWorkspaceSpy.mock.calls[0] as unknown[])[3]).not.toHaveProperty("userId");
    // truthful, workspace-keyed audit row (solo: workspaceId === users.id, ADR-038 N2).
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      expect.objectContaining({
        trigger: "reconcile_backfill",
        ok: true,
        workspace_id: "solo-1",
      }),
    );
    // I6: arm-1 emits no Inngest event.
    expect(step.sendEvent).not.toHaveBeenCalled();
    // Reconciled + synced → no standing failure signal.
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
  });

  it("a write-sentinel InstallationNotBoundError becomes a deterministic skip with no sync or audit", async () => {
    reconcilable();
    writeRepoColsSpy.mockRejectedValue(new InstallationNotBoundError(501));
    const handler = await importHandler();

    await expect(handler({ step: makeStep(), logger })).resolves.toEqual({
      ok: true,
      findings: [{ workspaceId: "solo-1", repoUrl: SOLO.repo_url }],
      error: null,
    });

    expect(syncWorkspaceSpy).not.toHaveBeenCalled();
    expect(appendKbSyncRowForWorkspaceSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).not.toHaveBeenCalled();
    expect(addBreadcrumbSpy).toHaveBeenCalledTimes(1);
    expect(addBreadcrumbSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        level: "info",
        data: expect.objectContaining({
          workspaceIdHash: hashUserIdValue("solo-1"),
          reason: "installation-not-bound",
        }),
      }),
    );
    expect(logger.info).toHaveBeenCalledWith(
      expect.objectContaining({ reconciled: 0, skipped: 1, synced: 0 }),
      "Arm-1 reconcile complete",
    );
  });

  it("a write-sentinel unrelated error is rethrown and never reaches syncWorkspace", async () => {
    reconcilable();
    writeRepoColsSpy.mockRejectedValue(new Error("synthetic write failed"));
    const handler = await importHandler();

    await expect(handler({ step: makeStep(), logger })).rejects.toThrow(
      "synthetic write failed",
    );
    expect(syncWorkspaceSpy).not.toHaveBeenCalled();
    expect(appendKbSyncRowForWorkspaceSpy).not.toHaveBeenCalled();
  });

  it("3.2: reconciled solo with a missing workspace dir → workspace_not_ready audit row, does NOT sync, does not throw", async () => {
    reconcilable();
    fsStatSpy.mockRejectedValueOnce(new Error("ENOENT")); // dir absent
    const handler = await importHandler();
    await expect(handler({ step: makeStep(), logger })).resolves.toBeDefined();

    expect(writeRepoColsSpy).toHaveBeenCalled(); // backfill still commits
    expect(syncWorkspaceSpy).not.toHaveBeenCalled(); // guard short-circuits the sync
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      expect.objectContaining({
        trigger: "reconcile_backfill",
        ok: false,
        error_class: "workspace_not_ready",
      }),
    );
  });

  it("3.3 (re-entrancy): a workspace already backfilled (no longer in the ready+NULL-install scan) is NOT re-synced on a later fire", async () => {
    // The backfill commits BEFORE the sync, so the row leaves arm-1's
    // `repo_status='ready' AND github_installation_id IS NULL` scan predicate.
    // A later fire sees no findings → no re-sync (and no re-backfill).
    WORKSPACE_ROWS = []; // post-backfill state: row no longer matches the scan
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(syncWorkspaceSpy).not.toHaveBeenCalled();
    expect(writeRepoColsSpy).not.toHaveBeenCalled();
  });

  it("AC4: a failed in-arm sync mirrors to Sentry (op:reconcile-backfill-sync) + ok:false audit row, and the cron continues to the next finding", async () => {
    WORKSPACE_ROWS = [
      { id: "solo-1", repo_url: "https://github.com/synthetic-owner/repo" },
      { id: "solo-2", repo_url: "https://github.com/synthetic-owner/other" },
    ];
    USERS_ROWS = [
      { id: "solo-1", github_username: "synthetic-owner" },
      { id: "solo-2", github_username: "synthetic-owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    syncWorkspaceSpy.mockResolvedValueOnce({
      ok: false,
      error: new Error("non-fast-forward"),
      errorClass: "sync_failed",
    });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    // first finding failed → mirrored + ok:false audit row.
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "reconcile-backfill-sync",
        extra: expect.objectContaining({ workspaceId: "solo-1" }),
      }),
    );
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      expect.objectContaining({
        trigger: "reconcile_backfill",
        ok: false,
        error_class: "sync_failed",
      }),
    );
    // cron continued: the second finding still synced (default ok:true).
    expect(syncWorkspaceSpy).toHaveBeenCalledTimes(2);
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-2",
      expect.objectContaining({ trigger: "reconcile_backfill", ok: true }),
    );
  });

  it("D23: a designed hold (`held` set) keeps the ok:false audit row but skips the op:reconcile-backfill-sync capture", async () => {
    WORKSPACE_ROWS = [{ id: "solo-1", repo_url: "https://github.com/synthetic-owner/repo" }];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    syncWorkspaceSpy.mockResolvedValueOnce({
      ok: false,
      error: new Error("non-fast-forward with tracked changes in the working tree"),
      errorClass: "non_fast_forward",
      held: "dirty_tracked",
    });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "reconcile-backfill-sync" }),
    );
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      expect.objectContaining({
        trigger: "reconcile_backfill",
        ok: false,
        error_class: "non_fast_forward",
      }),
    );
  });

  it("installation_not_bound keeps the ok:false audit row but skips duplicate op:reconcile-backfill-sync capture", async () => {
    WORKSPACE_ROWS = [{ id: "solo-1", repo_url: "https://github.com/synthetic-owner/repo" }];
    USERS_ROWS = [{ id: "solo-1", github_username: "synthetic-owner" }];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    syncWorkspaceSpy.mockResolvedValueOnce({
      ok: false,
      error: new Error("not bound"),
      errorClass: "installation_not_bound",
    });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(reportSilentFallbackSpy).not.toHaveBeenCalledWith(
      expect.anything(),
      expect.objectContaining({ op: "reconcile-backfill-sync" }),
    );
    expect(appendKbSyncRowForWorkspaceSpy).toHaveBeenCalledWith(
      expect.anything(),
      "solo-1",
      expect.objectContaining({
        trigger: "reconcile_backfill",
        ok: false,
        error_class: "installation_not_bound",
      }),
    );
  });
});

describe("cron-workspace-sync-health — arm-1 solo-owner reconnect notification (#14378 Part 2)", () => {
  const SOLO_URL = "https://github.com/synthetic-owner/synthetic-repo";

  it.each([
    ["owner-login-unresolved", { outcome: "identity-required" as const }, SOLO_URL],
    ["owner-lacks-repo-write", { outcome: "no-write" as const }, SOLO_URL],
    ["needs-reauth", { outcome: "not-visible" as const }, SOLO_URL],
    ["malformed-repo-url", { outcome: "not-visible" as const }, "https://example.invalid/not/github"],
  ])(
    "verified solo owner skipped for %s: emits action_required inbox notification with static title, #project deep link, and frozen UTC monthly dedup key",
    async (reason, authorityOutcome, repoUrl) => {
      vi.useFakeTimers();
      vi.setSystemTime(new Date("2026-12-25T12:00:00Z"));
      try {
        WORKSPACE_ROWS = [{ id: "solo-notify-1", repo_url: repoUrl }];
        WORKSPACE_MEMBERS_ROWS = [
          { workspace_id: "solo-notify-1", user_id: "solo-notify-1", role: "owner" },
        ];
        checkBindingAuthoritySpy.mockResolvedValue(authorityOutcome);
        const mod = await import(
          "@/server/inngest/functions/cron-workspace-sync-health"
        );
        await mod.cronWorkspaceSyncHealthHandler({ step: makeStep(), logger });

        expect(notifyInboxItemSpy).toHaveBeenCalledTimes(1);
        expect(notifyInboxItemSpy).toHaveBeenCalledWith({
          workspaceId: "solo-notify-1",
          userId: "solo-notify-1",
          severity: "action_required",
          source: "system",
          title: "Reconnect GitHub in Settings so Soleur can keep your project up to date.",
          sourceRef: { path: "/dashboard/settings#project" },
          deepLinkPath: "/dashboard/settings#project",
          dedupKey: "repo-reconnect:2026-12",
        });
        expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
          null,
          expect.objectContaining({
            feature: "workspace-sync-health",
            op: "ready-null-installation",
            tags: { reason },
          }),
        );
      } finally {
        vi.useRealTimers();
      }
    },
  );

  it("does NOT notify on installation-not-bound authority refusal", async () => {
    WORKSPACE_ROWS = [{ id: "solo-hold", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "solo-hold", user_id: "solo-hold", role: "owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "installation-not-bound" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it("does NOT notify on InstallationNotBoundError thrown from writeRepoColsToWorkspace", async () => {
    WORKSPACE_ROWS = [{ id: "solo-hold-write", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "solo-hold-write", user_id: "solo-hold-write", role: "owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    writeRepoColsSpy.mockRejectedValueOnce(new InstallationNotBoundError(501));
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(writeRepoColsSpy).toHaveBeenCalledTimes(1);
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it("does NOT notify when an N2 workspace gained a second member or demoted the founder (not solo)", async () => {
    WORKSPACE_ROWS = [
      { id: "n2-team", repo_url: SOLO_URL },
      { id: "n2-demoted", repo_url: SOLO_URL },
    ];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "n2-team", user_id: "n2-team", role: "owner" },
      { workspace_id: "n2-team", user_id: "other-user", role: "member" },
      { workspace_id: "n2-demoted", user_id: "n2-demoted", role: "member" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "no-write" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(checkBindingAuthoritySpy).not.toHaveBeenCalled();
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it("does NOT notify for team workspaces", async () => {
    WORKSPACE_ROWS = [{ id: "team-ws", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "team-ws", user_id: "owner-u1", role: "owner" },
    ];
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it.each([
    ["indeterminate lookup", { outcome: "indeterminate" as const, stage: "lookup" }],
    ["identity-unavailable", { outcome: "identity-unavailable" as const }],
  ])("does NOT notify on transient outcome (%s)", async (_label, outcome) => {
    WORKSPACE_ROWS = [{ id: "solo-trans", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "solo-trans", user_id: "solo-trans", role: "owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue(outcome);
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it("does NOT notify on reconciled outcome", async () => {
    WORKSPACE_ROWS = [{ id: "solo-ok", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_ROWS = [
      { workspace_id: "solo-ok", user_id: "solo-ok", role: "owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "owned", installId: 501 });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
  });

  it("fails closed on workspace_members query error (op=scan-arm1-owners, zero notifications)", async () => {
    WORKSPACE_ROWS = [{ id: "solo-err", repo_url: SOLO_URL }];
    WORKSPACE_MEMBERS_QUERY_ERROR = { message: "db down" };
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "no-write" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });
    expect(notifyInboxItemSpy).not.toHaveBeenCalled();
    expect(reportSilentFallbackSpy).toHaveBeenCalledWith(
      { message: "db down" },
      expect.objectContaining({
        feature: "workspace-sync-health",
        op: "scan-arm1-owners",
      }),
    );
  });

  it("scan-arm1-owners paginates workspace_members past 1000 rows and deduplicates cross-page rows", async () => {
    WORKSPACE_ROWS = [{ id: "solo-page2", repo_url: SOLO_URL }];
    // 999 filler rows place the two copies of solo-page2 at indices 999 (end of
    // page 1) and 1000 (start of page 2), exercising cross-page deduplication.
    const extraMembers = Array.from({ length: 999 }, (_, i) => ({
      workspace_id: "other-ws",
      user_id: `other-u-${i}`,
      role: "member",
    }));
    WORKSPACE_MEMBERS_ROWS = [
      ...extraMembers,
      { workspace_id: "solo-page2", user_id: "solo-page2", role: "owner" },
      // Duplicate row simulating cross-page shift must not disqualify solo ownership.
      { workspace_id: "solo-page2", user_id: "solo-page2", role: "owner" },
    ];
    checkBindingAuthoritySpy.mockResolvedValue({ outcome: "no-write" });
    const handler = await importHandler();
    await handler({ step: makeStep(), logger });

    expect(notifyInboxItemSpy).toHaveBeenCalledTimes(1);
    expect(notifyInboxItemSpy).toHaveBeenCalledWith(
      expect.objectContaining({
        workspaceId: "solo-page2",
        userId: "solo-page2",
      }),
    );
  });
});
