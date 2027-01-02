// #5340 / #5240 design item #2 — deterministic workspace re-provision on
// reconnect, LEADER half. The Concierge (cc) path already calls the session-
// start self-heal `ensureWorkspaceRepoCloned`; the leader path
// (`startAgentSession` in agent-runner.ts) NEVER did. After a sandbox/host
// reclaim the resolved active-workspace path can be a fresh filesystem with no
// repo, and the leader had no recovery — every turn dead-ended.
//
// This adds the missing recovery: when the resolved workspace has NO `.git`,
// lazily resolve the membership-scoped installation + repo and clone, BEFORE
// `patchWorkspacePermissions` / `syncPull` (both of which need a real repo).
//
// Placement (LOAD-BEARING, learning 2026-06-14-short-circuit-guard-must-sit-
// after-the-recovery-it-gates.md): the leader gains the RECOVERY only — NO
// bespoke honest "it's gone" message (the leader has no `worktree_enter_failed`
// guardrail; a failed recovery rides the existing `startAgentSession` catch).
// The honest message is a Concierge-path post-recovery-failure concept.
//
// RED on origin/main: the leader never imports/calls `ensureWorkspaceRepoCloned`
// → the recovery assertion fails.

import { vi, describe, test, expect, beforeEach, afterEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";
process.env.NEXT_PUBLIC_APP_URL ??= "https://app.soleur.ai";
// Real folders are made and removed below: one root per run, so that two checkouts never share it.
const ROOT = vi.hoisted(() => {
  const { mkdtempSync } = require("node:fs") as typeof import("node:fs");
  const { tmpdir } = require("node:os") as typeof import("node:os");
  return (process.env.WORKSPACES_ROOT = mkdtempSync(`${tmpdir()}/soleur-leader-reprovision-`));
});

const {
  mockFrom,
  mockRpc,
  mockQuery,
  mockReadFileSync,
  mockExistsSync,
  mockEnsureWorkspaceRepoCloned,
  mockEnsureWorkspaceDirExists,
  mockResolveInstallationId,
  mockGetCurrentRepoUrl,
  mockResolveEffectiveInstallationId,
  mockSyncPull,
} = vi.hoisted(() => ({
  mockFrom: vi.fn(),
  mockRpc: vi.fn(),
  mockQuery: vi.fn(),
  mockReadFileSync: vi.fn(),
  mockExistsSync: vi.fn(),
  mockEnsureWorkspaceRepoCloned: vi.fn(),
  mockEnsureWorkspaceDirExists: vi.fn(),
  mockResolveInstallationId: vi.fn(),
  mockGetCurrentRepoUrl: vi.fn(),
  mockResolveEffectiveInstallationId: vi.fn(),
  mockSyncPull: vi.fn(async () => ({ heldFiles: 0, onRecovered: 0, pullReason: null, checkedAt: null })),
}));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  query: mockQuery,
  tool: vi.fn(
    (name: string, _desc: string, _schema: unknown, handler: Function) => ({
      name,
      handler,
    }),
  ),
  createSdkMcpServer: vi.fn((opts: { name: string; tools: unknown[] }) => ({
    type: "sdk",
    name: opts.name,
    instance: { tools: opts.tools },
  })),
}));

vi.mock("fs", async (importOriginal) => {
  const actual = await importOriginal<typeof import("fs")>();
  return { ...actual, readFileSync: mockReadFileSync, existsSync: mockExistsSync };
});

vi.mock("@supabase/supabase-js", () => ({
  createClient: vi.fn(() => ({ from: mockFrom, rpc: mockRpc })),
}));

vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: vi.fn(async () => ({ from: mockFrom, rpc: mockRpc })),
  mintFounderJwt: vi.fn(),
  RuntimeAuthError: class RuntimeAuthError extends Error {
    cause: string;
    constructor(cause: string, msg: string) {
      super(msg);
      this.name = "RuntimeAuthError";
      this.cause = cause;
    }
  },
}));

vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
vi.mock("../server/ws-handler", () => ({ sendToClient: vi.fn() }));
vi.mock("../server/logger", () => ({
  default: { info: vi.fn(), error: vi.fn(), warn: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }),
}));
vi.mock("../server/byok", () => ({
  decryptKey: vi.fn(() => Buffer.from("sk-test-key", "utf8")),
  decryptKeyLegacy: vi.fn(() => Buffer.from("sk-test-key", "utf8")),
  zeroize: vi.fn(),
  encryptKey: vi.fn(),
}));
vi.mock("../server/error-sanitizer", () => ({
  sanitizeErrorForClient: vi.fn(() => "error"),
}));
vi.mock("../server/sandbox", () => ({ isPathInWorkspace: vi.fn(() => true) }));
vi.mock("../server/tool-path-checker", () => ({
  UNVERIFIED_PARAM_TOOLS: [],
  extractToolPath: vi.fn(),
  isFileTool: vi.fn(() => false),
  isSafeTool: vi.fn(() => false),
}));
vi.mock("../server/agent-env", async () => {
  // feat-open-web-egress (#9534): keep the REAL exports —
  // agent-runner-sandbox-config derives the web-egress deny census
  // from ALLOWED_SERVICE_ENV_VARS at module init; a bare stub drops
  // it and crashes every transitive importer.
  const actual =
    await vi.importActual<typeof import("../server/agent-env")>("../server/agent-env");
  return { ...actual, buildAgentEnv: vi.fn(() => ({})) };
});
vi.mock("../server/sandbox-hook", () => ({
  createSandboxHook: vi.fn(() => vi.fn()),
}));
vi.mock("../server/review-gate", () => ({
  abortableReviewGate: vi.fn().mockResolvedValue("Approve"),
  validateSelection: vi.fn(),
  extractReviewGateInput: vi.fn(),
  buildReviewGateResponse: vi.fn(),
  MAX_SELECTION_LENGTH: 200,
  REVIEW_GATE_TIMEOUT_MS: 300_000,
}));
vi.mock("../server/domain-leaders", () => {
  const leaders = [
    { id: "cpo", name: "CPO", title: "Chief Product Officer", description: "Product" },
    { id: "cto", name: "CTO", title: "Chief Technology Officer", description: "Technology" },
  ];
  return { DOMAIN_LEADERS: leaders, ROUTABLE_DOMAIN_LEADERS: leaders };
});
vi.mock("../server/domain-router", () => ({ routeMessage: vi.fn() }));
const catchUp = vi.hoisted(() => ({ step: vi.fn<typeof import("../server/store-catch-up").bringCopyUpToSavedWork>(), skipPull: vi.fn() }));
vi.mock("../server/store-catch-up", () => ({ bringCopyUpToSavedWork: catchUp.step }));
vi.mock("../server/session-sync", () => ({ syncPull: mockSyncPull, skipPull: catchUp.skipPull, syncPush: vi.fn() }));
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertActiveWorkspaceBound: vi.fn(async () => {}),
}));
vi.mock("../server/github-api", () => ({
  githubApiGet: vi.fn().mockResolvedValue({ default_branch: "main" }),
  githubApiGetText: vi.fn().mockResolvedValue(""),
  githubApiPost: vi.fn().mockResolvedValue(null),
}));
vi.mock("../server/service-tools", () => ({
  plausibleCreateSite: vi.fn(),
  plausibleAddGoal: vi.fn(),
  plausibleGetStats: vi.fn(),
}));
vi.mock("../server/observability", () => ({
  reportSilentFallback: vi.fn(),
  reportSilentFallbackWarning: vi.fn(),
  warnSilentFallback: vi.fn(),
  mirrorWarnWithDebounce: vi.fn(),
  hashUserId: (s: string) => `hash-${s}`,
}));
vi.mock("../server/vision-helpers", () => ({
  tryCreateVision: vi.fn().mockResolvedValue(undefined),
  buildVisionEnhancementPrompt: vi.fn().mockResolvedValue(""),
}));
// The recovery under test + its lazily-resolved inputs.
vi.mock("../server/ensure-workspace-repo", () => ({
  ensureWorkspaceRepoCloned: mockEnsureWorkspaceRepoCloned,
  ensureWorkspaceDirExists: mockEnsureWorkspaceDirExists,
}));
vi.mock("../server/resolve-installation-id", () => ({
  resolveInstallationId: mockResolveInstallationId,
}));
vi.mock("../server/current-repo-url", () => ({
  getCurrentRepoUrl: mockGetCurrentRepoUrl,
}));
vi.mock("../server/cc-effective-installation", () => ({
  resolveEffectiveInstallationId: mockResolveEffectiveInstallationId,
}));

const viewed = vi.hoisted(() => vi.fn());
vi.mock("../server/session-registry", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/session-registry")>()),
  isConversationViewed: viewed,
}));
const mockAttachments = vi.hoisted(() => vi.fn());
vi.mock("../server/attachment-pipeline", () => ({ persistAndDownloadAttachments: mockAttachments }));
const store = vi.hoisted(() => ({ enabled: vi.fn(), save: vi.fn() }));
vi.mock("../server/workspace-resolver", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/workspace-resolver")>()),
  isGitDataStoreEnabled: store.enabled,
}));
vi.mock("../server/worktree-write-lease", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/worktree-write-lease")>()),
  acquireAndHoldWorktreeLease: vi.fn(async () => ({ leaseGeneration: 1, release: async () => {}, detach: () => {} })),
}));
const lastSession = vi.hoisted(() => vi.fn());
vi.mock("../server/git-data-markers", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/git-data-markers")>()),
  touchLastSession: lastSession,
}));
vi.mock("../server/git-data-replication", async (importOriginal) => ({
  ...(await importOriginal<typeof import("../server/git-data-replication")>()),
  replicateToGitData: store.save,
}));
const del = vi.hoisted(() => ({ fail: false }));
vi.mock("../server/workspace", async (importOriginal) => {
  const actual = await importOriginal<typeof import("../server/workspace")>();
  return {
    ...actual,
    deleteWorkspace: async (id: string) => {
      if (del.fail) throw new Error("rm failed");
      return actual.deleteWorkspace(id);
    },
  };
});
const mockReadDisconnectedAt = vi.hoisted(() => vi.fn());
vi.mock("../server/workspace-disconnect-record", () => ({ readRepoDisconnectedAt: mockReadDisconnectedAt }));

import { lstatSync, mkdirSync, rmSync, writeFileSync } from "node:fs";
import * as Sentry from "@sentry/nextjs";
import { sendUserMessage, startAgentSession } from "../server/agent-runner";
import {
  abortAllSessionsForWorkspace,
  abortAllUserSessions,
  abortAllWorkspaceMemberSessions,
  abortSession,
  clearUserWorkspace,
  getSession,
  setUserWorkspace,
  waitForWorkspaceSessionsToDeregister,
} from "../server/agent-session-registry";
import { routeMessage } from "../server/domain-router";
import { syncPush } from "../server/session-sync";
import type { CatchUpResult } from "../server/store-catch-up-state";
import { tryCreateVision } from "../server/vision-helpers";
import { WORKSPACE_FILES_NOTICE } from "../server/workspace-files-notice";
import { WORKSPACE_CHANGED_STOP_COPY, WORKSPACE_CHANGED_STOP_REASON, WORKSPACE_OLD_COPY_MSG } from "../server/workspace-not-ready";
import { sendToClient } from "../server/ws-handler";
import { REPO_CLONING_MSG } from "../server/repo-readiness";
import { beginWorkspaceProvision } from "../server/workspace-reap-guard";
import { __resetWorkspaceTreeSessionsForTests, enterWorkspaceTree, workspaceTreeSessions } from "../server/workspace-tree-sessions";
import { __resetStaleCopyMemoryForTests } from "../server/stale-workspace-copy";
import { createApiKeysMock, createQueryMock } from "./helpers/agent-runner-mocks";

const MEMBER_ID = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
const ACTIVE_WS_ID = "44444444-4444-4444-8444-444444444444";
const ACTIVE_DIR = `${ROOT}/${ACTIVE_WS_ID}`;
const GIT_PATH = `${ACTIVE_DIR}/.git`;
const OTHER_WS = "99999999-9999-4999-8999-999999999999";
const REPO = "https://github.com/acme/widget";
const INSTALL = 4242;

const inserted: Record<string, unknown>[] = [];
const statuses: unknown[] = [];
let conversationCreatedAt = "2020-01-01T00:00:00Z";
let domainLeader: string | null = "cpo";
/** Holds up a write of `failed`. */
let whileFailing: () => Promise<unknown> = async () => {};

function singleRowChain(row: unknown) {
  const chain: Record<string, unknown> = {};
  chain.select = () => chain;
  chain.eq = () => chain;
  chain.single = () => ({ data: row, error: null });
  chain.maybeSingle = () => ({ data: row, error: null });
  return chain;
}

function setupSupabaseMock() {
  mockRpc.mockImplementation(() => Promise.resolve({ data: null, error: null }));
  mockFrom.mockImplementation((table: string) => {
    if (table === "api_keys") return createApiKeysMock();
    if (table === "users") {
      return singleRowChain({ workspace_path: ACTIVE_DIR, repo_status: null, email: "member@example.com" });
    }
    if (table === "user_session_state") {
      return singleRowChain({ current_workspace_id: ACTIVE_WS_ID });
    }
    if (table === "workspace_members") {
      return singleRowChain({ user_id: MEMBER_ID });
    }
    if (table === "workspaces") {
      return singleRowChain({ repo_url: REPO });
    }
    if (table === "conversations") {
      const sel: Record<string, unknown> = {
        eq: vi.fn(),
        single: vi.fn(() => ({
          data: { domain_leader: domainLeader, session_id: null, workspace_id: ACTIVE_WS_ID },
          error: null,
        })),
        maybeSingle: vi.fn(async () => ({ data: { created_at: conversationCreatedAt }, error: null })),
      };
      (sel.eq as ReturnType<typeof vi.fn>).mockReturnValue(sel);
      let failing = false;
      const upd: Record<string, unknown> = {
        error: null,
        eq: vi.fn(),
        select: vi.fn(() => Promise.resolve({ data: [{ id: "mock" }], error: null })),
        // The write that is limited to some statuses ends here.
        in: vi.fn(async () => {
          if (failing) await whileFailing();
          return { error: null };
        }),
      };
      (upd.eq as ReturnType<typeof vi.fn>).mockReturnValue(upd);
      const update = vi.fn((patch: { status?: string }) => {
        statuses.push(patch.status);
        failing = patch.status === "failed";
        return upd;
      });
      return { update, select: vi.fn(() => sel) };
    }
    if (table === "messages") {
      return {
        insert: (row: Record<string, unknown>) => (inserted.push(row), { error: null }),
        select: () => {
          const chain: Record<string, unknown> = {
            eq: () => chain,
            neq: () => chain,
            is: () => chain,
            in: () => chain,
            order: () => chain,
            limit: () => Promise.resolve({ data: [], error: null }),
            then: (resolve: (v: unknown) => void) => resolve({ data: [], error: null }),
          };
          return chain;
        },
      };
    }
    return singleRowChain(null);
  });
}

beforeEach(() => {
  vi.clearAllMocks();
  mockReadFileSync.mockImplementation((filePath: string) => {
    if (String(filePath).includes("plugin.json")) return JSON.stringify({ mcpServers: {} });
    throw new Error(`ENOENT: no such file ${filePath}`);
  });
  // Default: every other existsSync probe delegates to "present" so unrelated
  // call sites are unaffected; the per-test override decides the `.git` probe.
  mockExistsSync.mockReturnValue(true);
  mockEnsureWorkspaceRepoCloned.mockResolvedValue("ok");
  mockEnsureWorkspaceDirExists.mockResolvedValue(undefined);
  mockReadDisconnectedAt.mockResolvedValue({ ok: true, atMs: null });
  inserted.length = 0;
  del.fail = false;
  domainLeader = "cpo";
  whileFailing = async () => {};
  statuses.length = 0;
  conversationCreatedAt = "2020-01-01T00:00:00Z";
  viewed.mockReturnValue(true);
  store.enabled.mockReturnValue(false);
  store.save.mockResolvedValue({ status: "replicated" });
  catchUp.step.mockResolvedValue({ outcome: "skipped" });
  catchUp.skipPull.mockResolvedValue({ heldFiles: null, onRecovered: null, pullReason: null, checkedAt: null });
  mockAttachments.mockResolvedValue({ attachmentContext: "CTX" });
  mockResolveInstallationId.mockResolvedValue(INSTALL);
  mockGetCurrentRepoUrl.mockResolvedValue(REPO);
  // Effective-install promotion pass-through by default (stored === owner).
  mockResolveEffectiveInstallationId.mockImplementation(
    async ({ installationId }: { installationId: number | null }) => installationId,
  );
});

describe("agent-runner leader — deterministic workspace re-provision on reconnect", () => {
  test("workspace has NO .git → clones the connected repo BEFORE syncPull", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    // The leader's active-workspace `.git` is absent (host reclaim symptom).
    mockExistsSync.mockImplementation((p: unknown) => String(p) !== GIT_PATH);

    await startAgentSession(MEMBER_ID, "conv-1", "cpo");

    // Recovery ran with the lazily-resolved, membership-scoped inputs.
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledWith({
      userId: MEMBER_ID,
      workspacePath: ACTIVE_DIR,
      installationId: INSTALL,
      repoUrl: REPO,
    });

    // Ordering: the recovery must precede syncPull (which needs a real repo).
    // Guard non-vacuity — both mocks MUST have fired or the comparison is
    // meaningless (a NaN/undefined `toBeLessThan` would not read as "syncPull
    // never ran"). See test-design review.
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalled();
    expect(mockSyncPull).toHaveBeenCalled();
    const reprovOrder = mockEnsureWorkspaceRepoCloned.mock.invocationCallOrder[0];
    const syncOrder = mockSyncPull.mock.invocationCallOrder[0];
    expect(reprovOrder).toBeLessThan(syncOrder);
  });

  test("workspace HAS .git → recovery no-ops (never touches an existing repo)", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    // `.git` present → the recovery gate must not fire. (Default beforeEach
    // already returns true for every probe; this test pins that the gate
    // specifically probed the workspace `.git` path and then no-op'd.)
    mockExistsSync.mockReturnValue(true);

    await startAgentSession(MEMBER_ID, "conv-1", "cpo");

    expect(mockExistsSync).toHaveBeenCalledWith(GIT_PATH);
    expect(mockEnsureWorkspaceRepoCloned).not.toHaveBeenCalled();
  });

  // #15006 (R3): the pull commits changed knowledge-base files, which may be the ones that are in the way.
  // AN4: `vision.md` can be a file that the user deleted, or that the saved work has.
  test.each<[CatchUpResult, "done" | "skipped"]>([
    [{ outcome: "copy_behind", cause: "local_change" }, "skipped"],
    [{ outcome: "copy_behind", cause: "filter_config" }, "skipped"],
    [{ outcome: "copy_behind", cause: "undo_unknown" }, "skipped"],
    [{ outcome: "copy_diverged" }, "skipped"],
    [{ outcome: "copy_update_failed" }, "skipped"],
    [{ outcome: "store_unavailable" }, "done"],
    [{ outcome: "not_compared" }, "done"],
    [{ outcome: "current" }, "done"],
    [{ outcome: "forwarded" }, "done"],
    [{ outcome: "undone" }, "done"],
    [{ outcome: "skipped" }, "done"],
  ])("the copy is brought up to the saved work first; after %o the pull and the vision file are %s, and the turn is pushed either way", async (result, pull) => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    catchUp.step.mockResolvedValue(result);
    vi.mocked(tryCreateVision).mockClear();
    mkdirSync(GIT_PATH, { recursive: true });
    try {
      await startAgentSession(MEMBER_ID, "conv-1", "cpo", undefined, "hello");
      expect(tryCreateVision).toHaveBeenCalledTimes(pull === "done" ? 1 : 0);
      expect(catchUp.step).toHaveBeenCalledExactlyOnceWith({
        userId: MEMBER_ID,
        workspaceId: ACTIVE_WS_ID,
        workspacePath: ACTIVE_DIR,
        installationId: expect.any(Function),
      });
      const [ran, idle] = pull === "done" ? [mockSyncPull, catchUp.skipPull] : [catchUp.skipPull, mockSyncPull];
      expect(ran).toHaveBeenCalledOnce();
      expect(idle).not.toHaveBeenCalled();
      expect(catchUp.step.mock.invocationCallOrder[0]).toBeLessThan(ran.mock.invocationCallOrder[0]);
      if (pull === "skipped") expect(catchUp.skipPull).toHaveBeenCalledWith(ACTIVE_DIR, ACTIVE_WS_ID);
      expect(vi.mocked(syncPush)).toHaveBeenCalledOnce();
    } finally {
      rmSync(ACTIVE_DIR, { recursive: true, force: true });
    }
  });

  test("the step gets the installation that may read the repository, looked up only when it asks (#15006)", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    mockResolveEffectiveInstallationId.mockResolvedValue(777);
    let answer: number | null = null;
    catchUp.step.mockImplementation(async ({ installationId }) => {
      expect(mockResolveEffectiveInstallationId).not.toHaveBeenCalled();
      answer = await installationId();
      expect(mockResolveEffectiveInstallationId).toHaveBeenCalledExactlyOnceWith({ userId: MEMBER_ID, installationId: INSTALL, repoUrl: REPO });
      return { outcome: "current" };
    });
    mkdirSync(GIT_PATH, { recursive: true });
    try {
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      expect(answer).toBe(777);
      expect(catchUp.step.mock.settledResults[0].type).toBe("fulfilled");
    } finally {
      rmSync(ACTIVE_DIR, { recursive: true, force: true });
    }
  });

  test("records the session in a copy that exists, before a clone, and in no other (#14806)", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    mkdirSync(GIT_PATH, { recursive: true });
    try {
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      expect(lastSession).toHaveBeenCalledExactlyOnceWith(ACTIVE_WS_ID, ACTIVE_DIR);
    } finally {
      rmSync(ACTIVE_DIR, { recursive: true, force: true });
    }
    // The clone makes the copy only after the look, so the session that creates it is not recorded.
    mockExistsSync.mockImplementation((p: unknown) => String(p) !== GIT_PATH);
    mockEnsureWorkspaceRepoCloned.mockImplementation(async () => (mkdirSync(GIT_PATH, { recursive: true }), "ok"));
    try {
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
      expect(lastSession).toHaveBeenCalledTimes(1);
    } finally {
      rmSync(ACTIVE_DIR, { recursive: true, force: true });
    }
  });

  // AC8 (feat-one-shot-warm-reprovision-ensure-dir-presandbox) — the leader
  // shares the Concierge conditional-mkdir gap: a reclaimed NOT-CONNECTED
  // workspace skips `ensureWorkspaceRepoCloned`'s clone-mkdir, so the leader must
  // ensure the dir UNCONDITIONALLY before its bwrap sandbox is built. RED on
  // origin/main: the leader never calls `ensureWorkspaceDirExists`.
  test("AC8: ensures the workspace dir BEFORE the sandbox build (unconditional, not-connected reclaimed fixture)", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    // Not-connected + `.git`-absent reclaimed workspace: the clone is skipped,
    // so only the unconditional dir-ensure protects the sandbox CWD.
    mockExistsSync.mockImplementation((p: unknown) => String(p) !== GIT_PATH);
    mockResolveInstallationId.mockResolvedValue(null);
    mockGetCurrentRepoUrl.mockResolvedValue(null);

    await startAgentSession(MEMBER_ID, "conv-1", "cpo");

    // `objectContaining` on the ctx so adding a future breadcrumb field (e.g.
    // conversationId) does not break a test that is really about ordering.
    expect(mockEnsureWorkspaceDirExists).toHaveBeenCalledTimes(1);
    expect(mockEnsureWorkspaceDirExists).toHaveBeenCalledWith(
      ACTIVE_DIR,
      expect.objectContaining({ feature: "agent-runner", userId: MEMBER_ID }),
    );
    // Ordering: the dir guarantee must precede the SDK query() / sandbox build.
    // `toHaveBeenCalledTimes(1)` above already guards non-vacuity for the helper;
    // pin the query() side too so the invocationCallOrder comparison is real.
    expect(mockQuery).toHaveBeenCalled();
    const ensureOrder = mockEnsureWorkspaceDirExists.mock.invocationCallOrder[0];
    const queryOrder = mockQuery.mock.invocationCallOrder[0];
    expect(ensureOrder).toBeLessThan(queryOrder);
  });

  test("NO bespoke leader honest-message path — a failed recovery does NOT emit a reclaim message (rides the existing catch)", async () => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    mockExistsSync.mockImplementation((p: unknown) => String(p) !== GIT_PATH);
    mockEnsureWorkspaceRepoCloned.mockResolvedValue("failed");

    // The leader does not build a second detection path: a failed recovery is
    // not converted into a bespoke reclaim message here. (The honest message is
    // Concierge-only — asserted in cc-workflow-end-messages.test.ts.) The turn
    // proceeds; a downstream failure rides the existing startAgentSession catch.
    await expect(
      startAgentSession(MEMBER_ID, "conv-1", "cpo"),
    ).resolves.not.toThrow();
    expect(mockEnsureWorkspaceRepoCloned).toHaveBeenCalledTimes(1);
  });
});

// #14806 (PR 1b-1) — a copy older than the workspace's last repository disconnect is deleted at session start, never opened.
describe("agent-runner leader — a leftover copy", () => {
  const present = (): boolean => {
    try {
      return lstatSync(ACTIVE_DIR).isDirectory();
    } catch {
      return false;
    }
  };
  const fileExists = (name: string): boolean => {
    try {
      return lstatSync(`${ACTIVE_DIR}/${name}`).isFile();
    } catch {
      return false;
    }
  };
  const makeLeftover = (): void => {
    mkdirSync(ACTIVE_DIR, { recursive: true });
    writeFileSync(`${ACTIVE_DIR}/old-repo.txt`, "unsaved");
    mockReadDisconnectedAt.mockResolvedValue({ ok: true, atMs: lstatSync(ACTIVE_DIR).birthtimeMs + 11 * 60_000 });
  };
  /** A query that runs until its session is aborted. */
  const untilAborted = () =>
    mockQuery.mockImplementationOnce(({ options }: { options: { abortController: AbortController } }) => ({
      async *[Symbol.asyncIterator]() {
        yield { type: "system", subtype: "init", session_id: "sess-old" };
        const { signal } = options.abortController;
        await new Promise<void>((r) => (signal.aborted ? r() : signal.addEventListener("abort", () => r())));
        throw signal.reason;
      },
      next: vi.fn(),
      return: vi.fn(),
      throw: vi.fn(),
    }));

  beforeEach(() => {
    setupSupabaseMock();
    createQueryMock(mockQuery);
    __resetWorkspaceTreeSessionsForTests();
    __resetStaleCopyMemoryForTests();
  });
  afterEach(() => rmSync(ROOT, { recursive: true, force: true }));

  test.each([
    ["the connected repository", REPO, INSTALL],
    ["another repository", "https://github.com/acme/other", INSTALL],
    ["no repository", null, null],
  ])("is gone before the folder is ensured, with %s connected", async (_n, repo, install) => {
    makeLeftover();
    mockGetCurrentRepoUrl.mockResolvedValue(repo);
    mockResolveInstallationId.mockResolvedValue(install);
    let atEnsure: boolean | undefined;
    mockEnsureWorkspaceDirExists.mockImplementation(async () => void (atEnsure = present()));

    await startAgentSession(MEMBER_ID, "conv-1", "cpo");

    expect(mockReadDisconnectedAt).toHaveBeenCalledWith(ACTIVE_WS_ID);
    expect(atEnsure).toBe(false);
    expect(mockQuery).toHaveBeenCalledTimes(1);
    // The session has ended, so it is no longer registered in the copy.
    expect(workspaceTreeSessions(ACTIVE_WS_ID)).toEqual([]);
  });

  test("the session that works in it is stopped first; the one that starts is not", async () => {
    mkdirSync(ACTIVE_DIR, { recursive: true });
    untilAborted();
    const older = startAgentSession(MEMBER_ID, "conv-old", "cpo");
    await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
    expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(1);
    const oldSignal = mockQuery.mock.calls[0][0].options.abortController.signal as AbortSignal;

    makeLeftover();
    await startAgentSession(MEMBER_ID, "conv-new", "cpo");
    await older;

    expect(oldSignal.aborted).toBe(true);
    expect((oldSignal.reason as { kind?: string }).kind).toBe("workspace_stale");
    expect(mockQuery).toHaveBeenCalledTimes(2);
    expect((mockQuery.mock.calls[1][0].options.abortController.signal as AbortSignal).aborted).toBe(false);
    expect(workspaceTreeSessions(ACTIVE_WS_ID)).toEqual([]);
  });

  test("stays while a repository setup runs: the session stops with that message and nothing is reported", async () => {
    makeLeftover();
    const release = beginWorkspaceProvision(ACTIVE_WS_ID);
    await startAgentSession(MEMBER_ID, "conv-1", "cpo");
    release();

    expect(present()).toBe(true);
    expect(mockQuery).not.toHaveBeenCalled();
    expect(vi.mocked(sendToClient)).toHaveBeenCalledWith(MEMBER_ID, { type: "error", message: REPO_CLONING_MSG });
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
    expect(workspaceTreeSessions(ACTIVE_WS_ID)).toEqual([]);
  });

  test("cannot be deleted: the session never opens it, and the user reads why", async () => {
    makeLeftover();
    del.fail = true;
    await startAgentSession(MEMBER_ID, "conv-1", "cpo");
    expect(present()).toBe(true);
    expect(mockQuery).not.toHaveBeenCalled();
    expect(vi.mocked(sendToClient)).toHaveBeenCalledWith(MEMBER_ID, { type: "error", message: WORKSPACE_OLD_COPY_MSG });
    expect(statuses).toContain("failed");
    expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
  });

  const frames = () => vi.mocked(sendToClient).mock.calls.map((c) => c[1]);
  const answers = () => inserted.filter((r) => r.role === "assistant");

  // cto-ruling-pr-1b-1-review.md D3
  describe("an answer that is stopped", () => {
    /** Streams a text, then waits for the stop. The SDK can end with an error or without one. */
    const answering = (ends: "throws" | "returns") =>
      mockQuery.mockImplementationOnce(({ options }: { options: { abortController: AbortController } }) => ({
        async *[Symbol.asyncIterator]() {
          yield { type: "system", subtype: "init", session_id: "sess-old" };
          yield { type: "assistant", message: { role: "assistant", content: [{ type: "text", text: "Half an answer" }] } };
          const { signal } = options.abortController;
          await new Promise<void>((r) => (signal.aborted ? r() : signal.addEventListener("abort", () => r())));
          if (ends === "throws") throw signal.reason;
          yield { type: "system", subtype: "status" };
        },
      }));

    test.each([
      ["throws", true],
      ["returns", true],
      ["throws", false],
    ] as const)("the SDK %s, conversation on screen: %s", async (ends, onScreen) => {
      viewed.mockReturnValue(onScreen);
      mkdirSync(ACTIVE_DIR, { recursive: true });
      answering(ends);
      const older = startAgentSession(MEMBER_ID, "conv-old", "cpo");
      await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(1));
      await vi.waitFor(() => expect(frames().some((f) => f.type === "stream")).toBe(true));
      makeLeftover();
      await startAgentSession(MEMBER_ID, "conv-new", "cpo");
      await older;

      const content = `Half an answer\n\n${WORKSPACE_CHANGED_STOP_COPY}`;
      expect(answers()).toEqual([expect.objectContaining({ conversation_id: "conv-old", status: "aborted", content })]);
      const shown = frames().filter((f) => f.type === "stream" && String(f.content).includes(WORKSPACE_CHANGED_STOP_COPY));
      expect(shown).toHaveLength(onScreen ? 1 : 0);
      expect(viewed.mock.calls).toEqual([[MEMBER_ID, "conv-old"]]);
      expect(statuses).toContain("failed");
    });

    test.each([["with a file", true], ["without one", false]])(
      "the conversation's own next message, %s: the stopped answers do not ask for it again",
      async (_n, withFile) => {
        mkdirSync(ACTIVE_DIR, { recursive: true });
        answering("throws");
        answering("throws");
        const cpo = startAgentSession(MEMBER_ID, "conv-1", "cpo");
        const cto = startAgentSession(MEMBER_ID, "conv-1", "cto");
        await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(2));
        await vi.waitFor(() => expect(frames().filter((f) => f.type === "stream")).toHaveLength(2));
        makeLeftover();
        if (withFile) {
          await sendUserMessage(MEMBER_ID, "conv-1", "read it", undefined, [
            { storagePath: "p/a.md", filename: "a.md", contentType: "text/markdown", sizeBytes: 1 },
          ]);
        } else {
          await startAgentSession(MEMBER_ID, "conv-1", "cpo");
        }
        await Promise.all([cpo, cto]);
        // Without a file the same leader's older answer is superseded, which saves no partial text (as before).
        const content = `Half an answer\n\n${WORKSPACE_CHANGED_STOP_REASON}`;
        const stopped = answers().filter((r) => r.status === "aborted");
        expect(stopped.map((r) => [r.leader_id, r.content])).toEqual(
          withFile ? expect.arrayContaining([["cpo", content], ["cto", content]]) : [["cto", content]],
        );
        expect(stopped).toHaveLength(withFile ? 2 : 1);
        await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toEqual([]));
      },
    );

    test.each([["ends", false], ["throws", true]])("a finished answer stopped afterwards gets no stop text (the SDK %s)", async (_n, throws) => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      mockQuery.mockImplementationOnce(({ options }: { options: { abortController: AbortController } }) => ({
        async *[Symbol.asyncIterator]() {
          yield { type: "assistant", message: { role: "assistant", content: [{ type: "text", text: "All done" }] } };
          yield { type: "result", session_id: "s" };
          workspaceTreeSessions(ACTIVE_WS_ID).forEach((x) => x.stop(false));
          if (throws) throw options.abortController.signal.reason;
        },
      }));
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      expect(answers().map((r) => r.content)).toEqual(["All done"]);
      expect(JSON.stringify(frames())).not.toContain(WORKSPACE_CHANGED_STOP_REASON);
    });

    test("the bubble on screen keeps only its own text; the saved answer has all of it", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      const say = (text: string) => ({ type: "assistant", message: { role: "assistant", content: [{ type: "text", text }] } });
      mockQuery.mockImplementationOnce(({ options }: { options: { abortController: AbortController } }) => ({
        async *[Symbol.asyncIterator]() {
          yield say("First part.");
          yield { type: "user", message: { role: "user", content: [{ type: "tool_result", tool_use_id: "t", content: "ok" }] } };
          yield say("Second part.");
          workspaceTreeSessions(ACTIVE_WS_ID).forEach((x) => x.stop(false));
          throw options.abortController.signal.reason;
        },
      }));
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      const streams = frames().filter((f) => f.type === "stream").map((f) => String(f.content));
      const shownBefore = streams.at(-2);
      expect(streams.at(-1)).toBe(`${shownBefore}\n\n${WORKSPACE_CHANGED_STOP_COPY}`);
      const row = String(answers()[0].content);
      expect(row).toContain("First part.");
      expect(row.endsWith(`Second part.\n\n${WORKSPACE_CHANGED_STOP_COPY}`)).toBe(true);
    });

    test("any other stop keeps its own text", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      answering("throws");
      const p = startAgentSession(MEMBER_ID, "conv-old", "cpo");
      await vi.waitFor(() => expect(frames().some((f) => f.type === "stream")).toBe(true));
      abortSession(MEMBER_ID, "conv-old", "user_requested_stop");
      await p;
      expect(answers().map((r) => r.content)).toEqual(["Half an answer"]);
    });
  });

  // D7
  describe("a session stopped just after its result", () => {
    const stale = () => workspaceTreeSessions(ACTIVE_WS_ID).forEach((x) => x.stop(false));
    const abort = (kind: "superseded" | "disconnected") => abortSession(MEMBER_ID, "conv-1", kind);
    afterEach(() => {
      clearUserWorkspace(MEMBER_ID);
      vi.mocked(syncPush).mockReset(); // or a later session's push would run this test's step
    });

    const run = async (before: () => void, during: () => void | Promise<void>) => {
      store.enabled.mockReturnValue(true);
      setUserWorkspace(MEMBER_ID, ACTIVE_WS_ID);
      mockQuery.mockImplementationOnce(() => ({
        async *[Symbol.asyncIterator]() {
          yield {
            type: "result",
            session_id: "s",
            // Read while the result is handled, before the first save.
            get usage() {
              before();
              return undefined;
            },
          };
        },
      }));
      vi.mocked(syncPush).mockImplementation(async () => during());
      await startAgentSession(MEMBER_ID, "conv-1", "cpo");
      expect(vi.mocked(Sentry.captureException)).not.toHaveBeenCalled();
      return [vi.mocked(syncPush).mock.calls.length, store.save.mock.calls.length];
    };
    const nothing = () => {};
    const disconnect = () => abortAllSessionsForWorkspace(ACTIVE_WS_ID, "repo_disconnected");
    test.each([
      ["the copy goes before the push", stale, nothing, [0, 0]],
      ["the copy goes during the push", nothing, stale, [1, 0]],
      ["a closed tab", () => abort("disconnected"), nothing, [1, 1]],
      // An abort keeps its first reason, so the second one must count all the same.
      ["a closed tab, then the copy goes during the push", () => abort("disconnected"), stale, [1, 0]],
      ["a newer message, then the copy goes during the push", () => abort("superseded"), stale, [1, 0]],
      ["a newer message, then a disconnect", () => (abort("superseded"), disconnect()), nothing, [0, 0]],
      // The user is connected to another workspace by now, so only the place in the copy tells where the session works.
      ["another workspace is disconnected", () => (setUserWorkspace(MEMBER_ID, OTHER_WS), abortAllSessionsForWorkspace(OTHER_WS, "repo_disconnected")), nothing, [1, 1]],
      ["this one is disconnected after the user switched away", () => (setUserWorkspace(MEMBER_ID, OTHER_WS), disconnect()), nothing, [0, 0]],
      [
        "the user's account is deleted",
        () => (abortAllUserSessions(MEMBER_ID), abortAllSessionsForWorkspace(ACTIVE_WS_ID, "workspace_erased")),
        nothing,
        [0, 0],
      ],
      ["a member is removed", () => abortAllWorkspaceMemberSessions(ACTIVE_WS_ID, MEMBER_ID), nothing, [1, 1]],
    ])("%s: push and store save run as ruled", async (_n, before, during, calls) => {
      expect(await run(before, during)).toEqual(calls);
      expect(JSON.stringify([inserted, frames()])).not.toContain(WORKSPACE_CHANGED_STOP_REASON);
    });

    test("a session that a follow-up replaced is still pushing when the workspace is disconnected: its save does not run", async () => {
      let second: Promise<unknown> = Promise.resolve();
      const calls = await run(nothing, async () => {
        const first = getSession(MEMBER_ID, "conv-1", "cpo");
        untilAborted();
        second = startAgentSession(MEMBER_ID, "conv-1", "cpo");
        await vi.waitFor(() => expect(getSession(MEMBER_ID, "conv-1", "cpo")).not.toBe(first));
        disconnect();
      });
      await second;
      expect(calls[1]).toBe(0);
    });

    test("a session of a user who is connected to the disconnected workspace keeps the reason of that stop", async () => {
      let reason: unknown;
      const calls = await run(() => {
        const session = getSession(MEMBER_ID, "conv-1", "cpo");
        disconnect();
        reason = session?.abort.signal.reason;
      }, nothing);
      expect(reason).toMatchObject({ kind: "workspace_membership_revoked" });
      expect(calls).toEqual([0, 0]);
    });

    test("a disconnect waits for a leader in the copy whose user has switched away, and leaves Concierge alone", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      const concierge = vi.fn();
      const leaveConcierge = enterWorkspaceTree(ACTIVE_WS_ID, { key: "cc:u:c", stop: concierge });
      let end: () => void = () => {};
      mockQuery.mockImplementationOnce(() => ({
        async *[Symbol.asyncIterator]() {
          yield { type: "system", subtype: "init", session_id: "s" };
          await new Promise<void>((r) => (end = r));
        },
      }));
      const leader = startAgentSession(MEMBER_ID, "conv-1", "cpo");
      await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(2));
      setUserWorkspace(MEMBER_ID, OTHER_WS);
      disconnect();
      const wait = () => waitForWorkspaceSessionsToDeregister(ACTIVE_WS_ID, { maxMs: 30, stepMs: 5 });
      expect((await wait()).drained).toBe(false);
      end();
      await leader;
      expect((await wait()).drained).toBe(true);
      expect(concierge).not.toHaveBeenCalled();
      leaveConcierge();
    });
  });

  // D4
  test.each([
    ["older", "2020-01-01T00:00:00Z", 1],
    ["newer", "2999-01-01T00:00:00Z", 0],
  ])("a conversation %s than the disconnect: the agent is told %s", async (_n, createdAt, times) => {
    makeLeftover();
    conversationCreatedAt = createdAt;
    await startAgentSession(MEMBER_ID, "conv-1", "cpo");
    const prompt = mockQuery.mock.calls[0][0].options.systemPrompt as string;
    expect(prompt.split(WORKSPACE_FILES_NOTICE)).toHaveLength(times + 1);
  });

  // D2
  describe("a message with attachments", () => {
    const FILE = `${ACTIVE_DIR}/attachments/conv-1/notes.md`;
    const refs = [{ storagePath: "p/notes.md", filename: "notes.md", contentType: "text/markdown", sizeBytes: 1 }];
    beforeEach(() => {
      mockAttachments.mockImplementation(async () => {
        mkdirSync(`${ACTIVE_DIR}/attachments/conv-1`, { recursive: true });
        writeFileSync(FILE, "x");
        return { attachmentContext: FILE };
      });
    });
    const send = () => sendUserMessage(MEMBER_ID, "conv-1", "read it", undefined, refs);

    test("the leftover goes first, so the downloaded file is there when the agent starts", async () => {
      makeLeftover();
      let atQuery: [boolean, boolean] | undefined;
      createQueryMock(mockQuery);
      const query = mockQuery.getMockImplementation()!;
      mockQuery.mockImplementation((args: unknown) => {
        atQuery = [lstatSync(FILE).isFile(), !lstatSync(ACTIVE_DIR).isDirectory() || fileExists("old-repo.txt")];
        return query(args);
      });
      await send();
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      expect(atQuery).toEqual([true, false]);
    });

    test("two leaders answer: one download, after the leftover is gone, and both find the file", async () => {
      makeLeftover();
      domainLeader = null;
      vi.mocked(routeMessage).mockResolvedValue({ leaders: ["cpo", "cto"], source: "mention" });
      createQueryMock(mockQuery);
      const query = mockQuery.getMockImplementation()!;
      const found: boolean[] = [];
      mockQuery.mockImplementation((args: unknown) => (found.push(fileExists("attachments/conv-1/notes.md")), query(args)));
      await send();
      await vi.waitFor(() => expect(found).toEqual([true, true]));
      expect(mockAttachments).toHaveBeenCalledTimes(1);
      expect(fileExists("old-repo.txt")).toBe(false);
    });

    const released = () => mockRpc.mock.calls.filter((c) => c[0] === "release_conversation_slot");

    test.each([["a setup runs", REPO_CLONING_MSG], ["it cannot be deleted", WORKSPACE_OLD_COPY_MSG]])(
      "refused (%s): the user reads the reason, nothing is downloaded or started, and the row and slot are freed",
      async (_n, message) => {
        makeLeftover();
        del.fail = message === WORKSPACE_OLD_COPY_MSG;
        const release = del.fail ? () => {} : beginWorkspaceProvision(ACTIVE_WS_ID);
        await send();
        release();
        expect(frames().filter((f) => f.type === "error")).toEqual([{ type: "error", message }]);
        expect(mockAttachments).not.toHaveBeenCalled();
        expect(mockQuery).not.toHaveBeenCalled();
        expect(statuses).toEqual(["failed"]);
        expect(released()).toHaveLength(1);
      },
    );

    test("refused while the only other session of the conversation is already ending: the row and the slot are freed", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      let end: () => void = () => {};
      mockQuery.mockImplementationOnce(() => ({
        async *[Symbol.asyncIterator]() {
          yield { type: "system", subtype: "init", session_id: "sess-old" };
          await new Promise<void>((r) => (end = r));
        },
      }));
      const other = startAgentSession(MEMBER_ID, "conv-1", "cto");
      await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(1));
      abortSession(MEMBER_ID, "conv-1", "superseded");
      makeLeftover();
      const release = beginWorkspaceProvision(ACTIVE_WS_ID);
      statuses.length = 0;
      await send();
      release();
      expect([statuses, released().length]).toEqual([["failed"], 1]);
      end();
      await other;
    });

    test("an unexpected error of the step reaches the caller, which reports it and tells the user; nothing is downloaded", async () => {
      mockReadDisconnectedAt.mockRejectedValue(new Error("unexpected"));
      await expect(send()).rejects.toThrow("unexpected");
      expect(mockAttachments).not.toHaveBeenCalled();
    });

    /** A message with a file while a setup runs: refused. */
    const refused = async () => {
      makeLeftover();
      const release = beginWorkspaceProvision(ACTIVE_WS_ID);
      statuses.length = 0;
      await send();
      release();
      expect(frames()).toContainEqual({ type: "error", message: REPO_CLONING_MSG });
    };

    test("refused while a follow-up to the same leader answers: the first session's end has not hidden it", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      untilAborted();
      untilAborted();
      const first = startAgentSession(MEMBER_ID, "conv-1", "cpo");
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      const second = startAgentSession(MEMBER_ID, "conv-1", "cpo");
      await first;
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(2));
      await refused();
      expect([statuses, released()]).toEqual([[], []]);
      expect(abortSession(MEMBER_ID, "conv-1", "superseded")).toBe(1);
      await second;
    });

    test.each([["alone", false], ["and a stopped leader has not left yet", true]])(
      "refused while an earlier message is still being routed (%s): the row and the slot stay that message's",
      async (_n, withStopped) => {
        mkdirSync(ACTIVE_DIR, { recursive: true });
        let end: () => void = () => {};
        let stopped: Promise<unknown> = Promise.resolve();
        if (withStopped) {
          mockQuery.mockImplementationOnce(() => ({
            async *[Symbol.asyncIterator]() {
              yield { type: "system", subtype: "init", session_id: "s" };
              await new Promise<void>((r) => (end = r));
            },
          }));
          stopped = startAgentSession(MEMBER_ID, "conv-1", "cto");
          await vi.waitFor(() => expect(workspaceTreeSessions(ACTIVE_WS_ID)).toHaveLength(1));
          abortSession(MEMBER_ID, "conv-1", "superseded");
        }
        domainLeader = null;
        let route: (r: Awaited<ReturnType<typeof routeMessage>>) => void = () => {};
        vi.mocked(routeMessage).mockReturnValueOnce(new Promise((r) => (route = r)));
        const earlier = sendUserMessage(MEMBER_ID, "conv-1", "hello");
        await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(1));
        await refused();
        expect([statuses, released()]).toEqual([[], []]);
        end();
        await stopped;
        const before = mockQuery.mock.calls.length;
        route({ leaders: ["cpo"], source: "auto" });
        await earlier;
        await vi.waitFor(() => expect(mockQuery.mock.calls.length).toBe(before + 1));
      },
    );

    test("a message that begins while the refused one writes its status keeps the slot", async () => {
      domainLeader = null;
      let route: (r: Awaited<ReturnType<typeof routeMessage>>) => void = () => {};
      vi.mocked(routeMessage).mockReturnValueOnce(new Promise((r) => (route = r)));
      let next: Promise<unknown> = Promise.resolve();
      whileFailing = async () => {
        whileFailing = async () => {};
        next = sendUserMessage(MEMBER_ID, "conv-1", "hello");
        await vi.waitFor(() => expect(routeMessage).toHaveBeenCalledTimes(1));
      };
      await refused();
      expect(statuses[0]).toBe("failed");
      expect(released()).toEqual([]);
      route({ leaders: ["cpo"], source: "auto" });
      await next;
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
    });

    test("refused while another leader of the conversation answers: the row and the slot stay its own", async () => {
      mkdirSync(ACTIVE_DIR, { recursive: true });
      untilAborted();
      const other = startAgentSession(MEMBER_ID, "conv-1", "cto");
      await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
      makeLeftover();
      const release = beginWorkspaceProvision(ACTIVE_WS_ID);
      statuses.length = 0;
      await send();
      release();
      expect(frames()).toContainEqual({ type: "error", message: REPO_CLONING_MSG });
      expect([statuses, released()]).toEqual([[], []]);
      abortSession(MEMBER_ID, "conv-1", "superseded");
      await other;
    });
  });

  test("no attachments: the extra step does not run before the message is routed", async () => {
    makeLeftover();
    await sendUserMessage(MEMBER_ID, "conv-1", "hello");
    await vi.waitFor(() => expect(mockQuery).toHaveBeenCalledTimes(1));
    expect(mockReadDisconnectedAt).toHaveBeenCalledTimes(1); // the session's own start
  });
});
