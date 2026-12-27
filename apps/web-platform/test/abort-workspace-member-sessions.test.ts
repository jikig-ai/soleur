import { describe, it, expect, beforeEach, afterEach } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  __test_only__,
  registerSession,
  setUserWorkspace,
  clearUserWorkspace,
  getUserWorkspace,
  abortAllWorkspaceMemberSessions,
  abortAllSessionsForWorkspace,
  abortAllUserSessions,
} from "@/server/agent-session-registry";
import { __resetApprovedPushRunsForTests, beginApprovedPushRun } from "@/server/approved-push-runs";
import type { AgentSession } from "@/server/review-gate";
import { classifyAbortReason } from "@/server/abort-classifier";

function makeSession(): AgentSession & { reasonReceived?: unknown } {
  const ctrl = new AbortController();
  const session: AgentSession & { reasonReceived?: unknown } = {
    abort: ctrl,
    reviewGateResolvers: new Map(),
    sessionId: null,
  };
  ctrl.signal.addEventListener("abort", () => {
    session.reasonReceived = ctrl.signal.reason;
  });
  return session;
}

const JIKIGAI = "ws-jikigai";
const PERSONAL = "ws-personal";
const HARRY = "user-harry";
const JEAN = "user-jean";

describe("abortAllWorkspaceMemberSessions", () => {
  beforeEach(() => {
    __test_only__.clear();
  });

  it("aborts only sessions of the given user in the given workspace", () => {
    const harrySession = makeSession();
    registerSession(HARRY, "conv-1", harrySession);
    setUserWorkspace(HARRY, JIKIGAI);

    const jeanSession = makeSession();
    registerSession(JEAN, "conv-2", jeanSession);
    setUserWorkspace(JEAN, JIKIGAI);

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);

    expect(harrySession.abort.signal.aborted).toBe(true);
    expect(jeanSession.abort.signal.aborted).toBe(false);
  });

  it("Kieran C5: does NOT abort when user's workspace binding doesn't match", () => {
    const session = makeSession();
    registerSession(HARRY, "conv-1", session);
    // Harry's current workspace is PERSONAL, not JIKIGAI
    setUserWorkspace(HARRY, PERSONAL);

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);

    expect(session.abort.signal.aborted).toBe(false);
  });

  it("no-op when user has no workspace binding", () => {
    const session = makeSession();
    registerSession(HARRY, "conv-1", session);
    // No setUserWorkspace call — pre-Phase-5.5 session shape

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);

    expect(session.abort.signal.aborted).toBe(false);
  });

  it("aborts ALL sessions for the matching user (multi-leader, multi-conversation)", () => {
    const s1 = makeSession();
    const s2 = makeSession();
    const s3 = makeSession();
    registerSession(HARRY, "conv-1", s1);
    registerSession(HARRY, "conv-2", s2);
    registerSession(HARRY, "conv-1", s3, "cmo");
    setUserWorkspace(HARRY, JIKIGAI);

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);

    expect(s1.abort.signal.aborted).toBe(true);
    expect(s2.abort.signal.aborted).toBe(true);
    expect(s3.abort.signal.aborted).toBe(true);
  });

  it("aborted sessions carry the workspace_membership_revoked AbortKind", () => {
    const session = makeSession();
    registerSession(HARRY, "conv-1", session);
    setUserWorkspace(HARRY, JIKIGAI);

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);

    const classified = classifyAbortReason(session.abort.signal.reason);
    expect(classified.kind).toBe("workspace_membership_revoked");
  });

  it("clearUserWorkspace removes the binding (subsequent abort calls are no-ops)", () => {
    const session = makeSession();
    registerSession(HARRY, "conv-1", session);
    setUserWorkspace(HARRY, JIKIGAI);
    expect(getUserWorkspace(HARRY)).toBe(JIKIGAI);

    clearUserWorkspace(HARRY);
    expect(getUserWorkspace(HARRY)).toBeUndefined();

    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);
    expect(session.abort.signal.aborted).toBe(false);
  });

  it("setUserWorkspace ignores empty/undefined values (defensive)", () => {
    setUserWorkspace(HARRY, "");
    expect(getUserWorkspace(HARRY)).toBeUndefined();
  });
});

describe("abortAllSessionsForWorkspace (ADR-044 PR-2 — shared team-dir teardown)", () => {
  beforeEach(() => {
    __test_only__.clear();
  });

  it("aborts EVERY member's session bound to the workspace (not just the caller)", () => {
    // The distinction from abortAllWorkspaceMemberSessions: a disconnect tears
    // down the SHARED clone, so BOTH members in the team workspace must abort —
    // a per-caller abort (the sibling fn) would leave JEAN mid-write → ENOENT.
    const harry = makeSession();
    const jean = makeSession();
    registerSession(HARRY, "conv-1", harry);
    setUserWorkspace(HARRY, JIKIGAI);
    registerSession(JEAN, "conv-2", jean);
    setUserWorkspace(JEAN, JIKIGAI);

    abortAllSessionsForWorkspace(JIKIGAI, "repo_disconnected");

    expect(harry.abort.signal.aborted).toBe(true);
    expect(jean.abort.signal.aborted).toBe(true);
  });

  it("leaves sessions bound to a DIFFERENT workspace untouched", () => {
    const teamSession = makeSession();
    const personalSession = makeSession();
    registerSession(HARRY, "conv-1", teamSession);
    setUserWorkspace(HARRY, JIKIGAI);
    registerSession(JEAN, "conv-2", personalSession);
    setUserWorkspace(JEAN, PERSONAL);

    abortAllSessionsForWorkspace(JIKIGAI, "repo_disconnected");

    expect(teamSession.abort.signal.aborted).toBe(true);
    expect(personalSession.abort.signal.aborted).toBe(false);
  });

  it("no-op when no session is bound to the workspace (e.g. solo with no live turn)", () => {
    const session = makeSession();
    registerSession(JEAN, "conv-2", session);
    setUserWorkspace(JEAN, PERSONAL);

    abortAllSessionsForWorkspace(JIKIGAI, "repo_disconnected");

    expect(session.abort.signal.aborted).toBe(false);
  });
});

describe("approved pushes that have not started end with the event (#14597)", () => {
  const run = (userId: string, workspaceId: string, conversationId = "conv-1") => beginApprovedPushRun({ userId, workspaceId, conversationId });
  beforeEach(() => {
    __test_only__.clear();
    __resetApprovedPushRunsForTests();
  });
  afterEach(() => __resetApprovedPushRunsForTests());

  it("member removed: matched on user AND workspace, also when the user's connection is bound elsewhere", () => {
    setUserWorkspace(HARRY, PERSONAL); // the session abort returns early on this
    const hit = run(HARRY, JIKIGAI);
    const otherWorkspace = run(HARRY, PERSONAL);
    const otherMember = run(JEAN, JIKIGAI);
    abortAllWorkspaceMemberSessions(JIKIGAI, HARRY);
    expect(hit.ended?.endedBy).toBe("member_change");
    expect([otherWorkspace.ended, otherMember.ended]).toEqual([undefined, undefined]);
  });

  it("account erased: every run of the user, in any workspace, and nobody else's", () => {
    const [a, b, other] = [run(HARRY, JIKIGAI), run(HARRY, PERSONAL), run(JEAN, JIKIGAI)];
    abortAllUserSessions(HARRY);
    expect([a.ended?.endedBy, b.ended?.endedBy, other.ended]).toEqual(["account_erased", "account_erased", undefined]);
  });

  it("repository disconnected or workspace erased: every member's run of that workspace, with its own cause; a started push goes on", () => {
    const [a, b, elsewhere] = [run(HARRY, JIKIGAI), run(JEAN, JIKIGAI), run(JEAN, PERSONAL)];
    const started = run(HARRY, JIKIGAI, "conv-2");
    started.markPushStarted();
    abortAllSessionsForWorkspace(JIKIGAI, "repo_disconnected");
    expect([a.ended?.endedBy, b.ended?.endedBy, elsewhere.ended, started.ended]).toEqual(["repo_disconnected", "repo_disconnected", undefined, undefined]);
    abortAllSessionsForWorkspace(PERSONAL, "workspace_erased");
    expect(elsewhere.ended?.endedBy).toBe("workspace_erased");
  });

  it("the three callers name their cause", () => {
    const read = (f: string) => readFileSync(join(__dirname, "..", "server", f), "utf8");
    expect(read("../app/api/repo/disconnect/route.ts")).toContain('abortAllSessionsForWorkspace(activeWorkspaceId, "repo_disconnected")');
    expect(read("workspace-tree-erasure-reconciler.ts")).toContain('abortAllSessionsForWorkspace(id, "workspace_erased")');
    expect(read("account-delete.ts")).toContain('abortAllSessionsForWorkspace(userId, "workspace_erased")');
  });
});
