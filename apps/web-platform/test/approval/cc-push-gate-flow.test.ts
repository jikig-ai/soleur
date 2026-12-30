/**
 * #11636 (ADR-309): the cc shape of the approval flow for the one tool the cc dispatcher now registers,
 * `github_push_branch`. The REAL `createCanUseTool` (cc-shaped deps: `approvalFailClosed: true`, `platformToolNames` naming
 * the push FQN) runs against a hand-built `ApprovalGateDeps` over the shared fixtures, and the REAL builder
 * (`buildGithubPushBranchTool`, `requireGrant: true`) shares the SAME grants object, with `pushBranch` mocked.
 *
 * Only what is new for cc is asserted here: the approved push runs exactly the approved commit; a denied or undecided push
 * runs nothing and its deny text carries no tool input; the durable surfaces (the `approval_request` frame, the
 * `onRequested` push/email dispatch) are exercised, including for a non-Owner requester; a handler called after a deny
 * finds no grant. The gate's own texts for expired, consume-rejected and aborted verdicts are covered by gate-flow*.test.ts
 * and flag-off / unreadable-flag denies for this tool by cc-approval-fail-closed.test.ts (cited, not repeated).
 *
 * The last block (#12668, AC8) runs the REAL `resolveServerDerived` over a real repository: the commit of a branch made in a
 * linked worktree goes through card, grant and push, and a branch that gives no commit never reaches a card.
 *
 * Synthesized data only.
 */
import { execFileSync } from "node:child_process";
import { mkdtempSync, rmSync, symlinkSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, beforeEach, describe, expect, test, vi } from "vitest";
import { gitFixtureEnv } from "../../../../plugins/soleur/test/lib/git-fixture-env";

const h = vi.hoisted(() => ({
  log: { info: vi.fn(), warn: vi.fn(), error: vi.fn(), debug: vi.fn() },
  pushBranch: vi.fn(),
  warn: vi.fn(),
  report: vi.fn(),
}));
vi.mock("@/server/logger", () => ({ createChildLogger: () => h.log, default: h.log }));
vi.mock("@/server/permission-log", () => ({ logPermissionDecision: vi.fn() }));
vi.mock("@/server/observability", () => ({ warnSilentFallback: h.warn, reportSilentFallback: h.report }));
vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: vi.fn((name: string, description: string, schema: unknown, handler: Function) => ({ name, description, schema, handler })),
}));
vi.mock("@/server/github-read-tools", () => ({}));
vi.mock("@/server/ci-tools", () => ({}));
vi.mock("@/server/github-app", () => ({}));
vi.mock("@/server/trigger-workflow", () => ({ triggerWorkflow: vi.fn() }));
// Everything else in this module stays real: the tool uses its error classes.
vi.mock("@/server/push-branch", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/push-branch")>()),
  pushBranch: h.pushBranch,
}));

import { createCanUseTool, type CanUseToolContext } from "@/server/permission-callback";
import { APPROVAL_PENDING_DENY, APPROVAL_REJECTED_DENY, APPROVAL_UNAVAILABLE_DENY } from "@/server/approval/gate-flow";
import { createApprovalGateDeps } from "@/server/approval/gate";
import type { ApprovalGateDeps } from "@/server/approval/gate-types";
import { ExecutionGrants, GRANT_MISSING_MESSAGE } from "@/server/approval/grants";
import type { SubmitResult } from "@/server/approval/service";
import type { WaitStatus } from "@/server/approval/waiters";
import { clearAllWaiters } from "@/server/approval/waiters";
import { buildGithubPushBranchTool } from "@/server/github-tools";
import { CONVERSATION_ID, SAMPLES, TOOLS, USER_ID, WORKSPACE_ID } from "./fixtures";

const PUSH = TOOLS.pushBranch;
const INPUT = SAMPLES[PUSH].input as { branch: string; force: boolean };
const SHA = (SAMPLES[PUSH].server as { headSha: string }).headSha;
const APPROVAL_ID = "00000000-0000-4000-8000-000000000006";

const row = (status: string) => ({
  id: APPROVAL_ID,
  workspace_id: WORKSPACE_ID,
  conversation_id: CONVERSATION_ID,
  requested_by_user_id: USER_ID,
  tool_name: PUSH,
  action_sha256: "a".repeat(64),
  status: status as never,
  expires_at: new Date(Date.now() + 3600_000).toISOString(),
  decided_at: null,
  decided_by: null,
  consumed_at: null,
  expired_at: null,
  revoked_at: null,
  revoked_by: null,
  unanswered_flagged_at: null,
  created_at: new Date().toISOString(),
  canonical_action: null,
});

const waitRequest = (): SubmitResult => ({
  kind: "wait",
  approval: row("pending"),
  created: true,
  requestCount: 1,
  notify: true,
  expiresAt: row("pending").expires_at,
});

type Handler = (a: Record<string, unknown>) => Promise<{ content: Array<{ text: string }>; isError?: true }>;

function setup(opts: { read: WaitStatus | null; role?: "owner" | "member"; workspacePath?: string }) {
  const grants = new ExecutionGrants();
  const workspacePath = opts.workspacePath ?? "/tmp/ws";
  // With a workspace path the REAL factory binds the commit; otherwise the sample's.
  const real = opts.workspacePath
    ? createApprovalGateDeps({
        userId: USER_ID,
        workspaceId: WORKSPACE_ID,
        repoSlug: "example-org/example-repo",
        workspacePath,
        installationId: 1,
        grants,
      })
    : null;
  const submit = vi.fn(async (_p: { canonicalAction: { fields: Record<string, unknown> } }) => waitRequest());
  const sendToClient = vi.fn(() => true);
  const onRequested = vi.fn(async () => {});
  const consume = vi.fn(async () => ({ consumed: true as const }));
  const approval = {
    isEnabled: async () => true,
    workspaceId: WORKSPACE_ID,
    grants,
    resolveServerDerived: real ? real.resolveServerDerived : async (t: string) => SAMPLES[t].server as Record<string, string>,
    submit,
    readStatus: async () => opts.read,
    consume,
    viewerRole: async () => opts.role ?? "owner",
    onRequested,
    waitOptions: { deadlineMs: 30, sleep: (ms: number) => new Promise<void>((r) => setTimeout(r, Math.min(ms, 5))) },
  } as unknown as ApprovalGateDeps;
  const ctx = {
    userId: USER_ID,
    conversationId: CONVERSATION_ID,
    leaderId: "cto",
    workspacePath,
    platformToolNames: [PUSH],
    pluginMcpServerNames: [],
    repoOwner: "",
    repoName: "",
    session: { abort: new AbortController(), reviewGateResolvers: new Map(), sessionId: null },
    controllerSignal: new AbortController().signal,
    deps: {
      abortableReviewGate: vi.fn(() => Promise.resolve("Approve")),
      sendToClient,
      notifyOfflineUser: vi.fn().mockResolvedValue(true),
      updateConversationStatus: vi.fn(async () => {}),
      approval,
      approvalFailClosed: true,
    },
  } as unknown as CanUseToolContext;
  const canUseTool = createCanUseTool(ctx);
  const call = (input: Record<string, unknown>) =>
    canUseTool(PUSH, input, { signal: new AbortController().signal, toolUseID: "t", requestId: "r" } as never) as Promise<{
      behavior: string;
      message?: string;
      updatedInput?: Record<string, unknown>;
    }>;
  // The real builder over the SAME grants object (what cc-dispatcher does through the registrar).
  const pushTool = buildGithubPushBranchTool({
    installationId: 1,
    owner: "example-org",
    repo: "example-repo",
    defaultBranch: "main",
    workspacePath,
    grants,
    requireGrant: true,
    userId: "user-1",
    conversationId: "conv-1",
    workspaceId: "ws-1",
    checkRepo: async () => ({ verdict: "current" }),
  }) as unknown as { handler: Handler };
  return { call, grants, sendToClient, onRequested, submit, consume, handler: pushTool.handler };
}

beforeEach(() => {
  clearAllWaiters();
  vi.clearAllMocks();
  h.pushBranch.mockReset().mockResolvedValue({ branch: INPUT.branch, pushed: true });
  process.env.SENTRY_USERID_PEPPER = "cc-push-gate-flow-test-pepper";
});

const frames = (s: { sendToClient: ReturnType<typeof vi.fn> }, type: string) =>
  s.sendToClient.mock.calls.filter((c) => (c[1] as { type?: string } | undefined)?.type === type).map((c) => c[1] as Record<string, unknown>);

describe("approved: the gate allows, writes a grant carrying the commit, and the handler pushes exactly that commit", () => {
  test("allow -> grant with headSha -> pushBranch(commitSha = approved sha) for the closed-over repo", async () => {
    const s = setup({ read: "approved" });
    const verdict = await s.call({ ...INPUT });
    expect(verdict.behavior).toBe("allow");
    expect(s.consume).toHaveBeenCalledTimes(1);
    expect(s.grants.enforcing).toBe(true);
    expect(s.grants.size()).toBe(1);

    // The SDK would now run the handler with the (possibly updated) input the gate allowed.
    const res = await s.handler({ ...(verdict.updatedInput ?? INPUT) });
    expect(res.isError).toBeUndefined();
    expect(h.pushBranch).toHaveBeenCalledTimes(1);
    expect(h.pushBranch.mock.calls[0][0]).toMatchObject({
      owner: "example-org",
      repo: "example-repo",
      workspacePath: "/tmp/ws",
      branch: INPUT.branch,
      force: false,
      commitSha: SHA,
    });
    // The grant is one-shot.
    expect(s.grants.size()).toBe(0);
    const again = await s.handler({ ...INPUT });
    expect(again.isError).toBe(true);
    expect(h.pushBranch).toHaveBeenCalledTimes(1);
  });

  test("the durable surfaces run for an Owner requester: the approval_request frame names the tool and onRequested fires", async () => {
    const s = setup({ read: "approved", role: "owner" });
    await s.call({ ...INPUT });
    const requests = frames(s, "approval_request");
    expect(requests).toHaveLength(1);
    expect(requests[0]).toMatchObject({ approvalId: APPROVAL_ID, toolName: PUSH, status: "pending", viewerRole: "owner", agentWaiting: true });
    expect(s.onRequested).toHaveBeenCalledTimes(1);
    expect(s.onRequested.mock.calls[0]).toEqual([expect.objectContaining({ approvalId: APPROVAL_ID, created: true, notify: true })]);
  });

  test("a non-Owner requester (viewerRole member) is shown the read-only card, and the push still waits for the Owner", async () => {
    const s = setup({ read: null, role: "member" });
    const verdict = await s.call({ ...INPUT });
    const requests = frames(s, "approval_request");
    expect(requests).toHaveLength(1);
    expect(requests[0]).toMatchObject({ viewerRole: "member", toolName: PUSH });
    expect(verdict).toEqual({ behavior: "deny", message: APPROVAL_PENDING_DENY });
    expect(s.onRequested).toHaveBeenCalledTimes(1);
    expect(h.pushBranch).not.toHaveBeenCalled();
  });
});

describe("denied or undecided: nothing is pushed, the text is static, and no grant is left behind", () => {
  test("the Owner denies -> the static rejected text, no push, no grant", async () => {
    const s = setup({ read: "rejected" });
    const verdict = await s.call({ ...INPUT });
    expect(verdict).toEqual({ behavior: "deny", message: APPROVAL_REJECTED_DENY });
    expect(h.pushBranch).not.toHaveBeenCalled();
    expect(s.grants.size()).toBe(0);
    expect(s.consume).not.toHaveBeenCalled();
  });

  test("the wait ends undecided -> the static pending text, no push, no grant", async () => {
    const s = setup({ read: null });
    const verdict = await s.call({ ...INPUT });
    expect(verdict).toEqual({ behavior: "deny", message: APPROVAL_PENDING_DENY });
    expect(h.pushBranch).not.toHaveBeenCalled();
    expect(s.grants.size()).toBe(0);
  });

  test.each([
    ["rejected", "rejected" as WaitStatus | null],
    ["undecided", null],
  ])("the %s deny text contains no tool input (no branch name, no commit sha, no repository)", async (_n, read) => {
    const s = setup({ read });
    const verdict = await s.call({ ...INPUT });
    expect(verdict.behavior).toBe("deny");
    const text = verdict.message ?? "";
    expect(text).not.toContain(INPUT.branch);
    expect(text).not.toContain(SHA);
    expect(text).not.toContain("example-org");
    expect(text).not.toContain("example-repo");
  });

  test("the handler called directly after a deny finds no grant: refused as grant_missing, pushBranch not called", async () => {
    const s = setup({ read: "rejected" });
    await s.call({ ...INPUT });
    expect(s.grants.enforcing).toBe(true);
    const res = await s.handler({ ...INPUT });
    expect(res.isError).toBe(true);
    expect(JSON.parse(res.content[0].text)).toMatchObject({ error: GRANT_MISSING_MESSAGE, code: "approval_grant_missing", status: 403 });
    expect(h.pushBranch).not.toHaveBeenCalled();
  });

  test("the handler called with the gate never having run is refused too (requireGrant, not the legacy path)", async () => {
    const s = setup({ read: "approved" });
    expect(s.grants.enforcing).toBe(false);
    const res = await s.handler({ ...INPUT });
    expect(res.isError).toBe(true);
    expect(JSON.parse(res.content[0].text).code).toBe("approval_grant_missing");
    expect(h.pushBranch).not.toHaveBeenCalled();
  });
});

describe("the commit is the named branch's own, from the workspace to the push (#12668, AC8)", () => {
  const roots: string[] = [];
  afterAll(() => {
    for (const r of roots) rmSync(r, { recursive: true, force: true });
  });
  const git = (cwd: string, ...args: string[]) =>
    execFileSync("git", ["-c", "user.name=t", "-c", "user.email=t@example.test", ...args], { cwd, stdio: "pipe", encoding: "utf8", env: gitFixtureEnv(cwd) }).trim();
  /** A workspace on `main` whose work sits one commit ahead on `feat-work`, made in a linked worktree as the skills do. */
  function workspace(): { dir: string; head: string; tip: string } {
    const dir = mkdtempSync(join(tmpdir(), "cc-push-ws-"));
    roots.push(dir);
    git(dir, "init", "-q", "-b", "main");
    writeFileSync(join(dir, "a.txt"), "a");
    git(dir, "add", ".");
    git(dir, "commit", "-q", "-m", "base");
    const wt = join(dir, ".worktrees", "feat-work");
    git(dir, "worktree", "add", "-q", "-b", "feat-work", wt);
    writeFileSync(join(wt, "work.txt"), "work");
    git(wt, "add", ".");
    git(wt, "commit", "-q", "-m", "work");
    return { dir, head: git(dir, "rev-parse", "HEAD"), tip: git(wt, "rev-parse", "HEAD") };
  }
  const events = (sink: ReturnType<typeof vi.fn>) =>
    sink.mock.calls.map((c) => [(c[1] as { op?: string }).op, (c[1] as { tags?: { reason?: string } }).tags?.reason]);
  const nothingAsked = (s: ReturnType<typeof setup>) => {
    expect(s.submit).not.toHaveBeenCalled();
    expect(s.sendToClient).not.toHaveBeenCalled();
    expect(s.grants.size()).toBe(0);
    expect(h.pushBranch).not.toHaveBeenCalled();
  };

  test("a worktree commit is the one on the card, in the grant and in the push; the root's HEAD is in none of them", async () => {
    const ws = workspace();
    expect(ws.tip).not.toBe(ws.head);
    const s = setup({ read: "approved", workspacePath: ws.dir });
    const input = { branch: "feat-work", force: false };
    const verdict = await s.call(input);
    expect(verdict.behavior).toBe("allow");
    expect(s.submit.mock.calls[0][0].canonicalAction.fields).toMatchObject({ branch: "feat-work", headSha: ws.tip });
    const card = JSON.stringify(frames(s, "approval_request"));
    expect(card).toContain(ws.tip);
    expect(card).not.toContain(ws.head);
    const res = await s.handler({ ...(verdict.updatedInput ?? input) });
    expect(res.isError).toBeUndefined();
    expect(JSON.parse(res.content[0].text)).toMatchObject({ commit: ws.tip });
    expect(h.pushBranch.mock.calls.map((c) => [c[0].branch, c[0].commitSha])).toEqual([["feat-work", ws.tip]]);
  });

  test("a branch that does not exist: no card, the exact text, one warning event without the name", async () => {
    const s = setup({ read: "approved", workspacePath: workspace().dir });
    expect(await s.call({ branch: "feat-missing", force: false })).toEqual({
      behavior: "deny",
      message:
        "There is no local branch with that name, so nothing was pushed and no approval was requested. Create it at the commit you want with `git branch <name> <commit>`, then call this tool once more.",
    });
    nothingAsked(s);
    expect(events(h.warn)).toEqual([["approval-invalid-input", "branch_not_found"]]);
    expect(h.report).not.toHaveBeenCalled();
    expect(JSON.stringify(h.warn.mock.calls)).not.toContain("feat-missing");
  });

  test.each(["main", "master", ".hidden", "a..b", "x.lock"])("%s never reaches a card: one branch_name_invalid warning", async (branch) => {
    const ws = workspace();
    git(ws.dir, "branch", "master");
    const s = setup({ read: "approved", workspacePath: ws.dir });
    const verdict = await s.call({ branch, force: false });
    expect(verdict).toMatchObject({ behavior: "deny", message: expect.stringMatching(/^That branch name cannot be pushed to/) });
    nothingAsked(s);
    expect(events(h.warn)).toEqual([["approval-invalid-input", "branch_name_invalid"]]);
    expect(h.report).not.toHaveBeenCalled();
  });

  test("a symlinked ref: no card, the unavailable text, one error event", async () => {
    const ws = workspace();
    symlinkSync(join(ws.dir, ".git", "refs", "heads", "main"), join(ws.dir, ".git", "refs", "heads", "feat-link"));
    const s = setup({ read: "approved", workspacePath: ws.dir });
    expect(await s.call({ branch: "feat-link", force: false })).toEqual({ behavior: "deny", message: APPROVAL_UNAVAILABLE_DENY });
    nothingAsked(s);
    expect(events(h.report)).toEqual([["approval-head-read-failed", "ref_invalid"]]);
    expect(h.warn).not.toHaveBeenCalled();
  });

  test("an unreadable packed-refs is not 'no such branch': one error event and the unavailable text", async () => {
    const ws = workspace();
    // A symlink where packed-refs belongs: the reader refuses it, so the branch cannot be ruled out.
    symlinkSync(join(ws.dir, "a.txt"), join(ws.dir, ".git", "packed-refs"));
    const s = setup({ read: "approved", workspacePath: ws.dir });
    expect(await s.call({ branch: "feat-missing", force: false })).toEqual({ behavior: "deny", message: APPROVAL_UNAVAILABLE_DENY });
    nothingAsked(s);
    expect(events(h.report)).toEqual([["approval-head-read-failed", "ref_unresolvable"]]);
    expect(h.warn).not.toHaveBeenCalled();
  });
});
