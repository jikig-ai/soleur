/**
 * PR-B (#4379) — Tests for the Anthropic-SDK leader-prompt loop body of
 * `agent-on-spawn-requested` per AC1 (loop topology) + AC5/AC6/AC8/AC10/
 * AC17 (cache-token persistence, UUIDv5 conversationId, tool-allowlist,
 * failure-reason taxonomy, prompt-caching).
 *
 * Strategy mirrors the PR-A test (agent-on-spawn-requested.test.ts):
 * drive the handler directly with a mock `step` so Inngest runtime is
 * not required. Mocks include the Anthropic SDK, BYOK lease, cost-writer
 * awaitable, BYOK cap RPC wrapper, service-role Supabase client, and
 * GitHub App client factory.
 *
 * Replay determinism (AC1 sentinel): `step.run` results are memoized by
 * step name in this mock (mirroring Inngest's per-step memoization). A
 * second handler invocation with the SAME memoized results from turn 1
 * re-uses the cached cap-check / cost / cancel / progress / claude
 * outputs and re-runs ONLY the steps that errored on the first pass.
 */

import { beforeEach, describe, expect, it, vi } from "vitest";
import { LEADER_PROMPTS } from "@/server/inngest/leader-prompts";
import { runLikeInngest, type StepMemo } from "../../helpers/inngest-step-harness";
import { StepError } from "inngest";

// --- Module mocks (hoisted by vitest) ----------------------------------------

interface UpdateCall {
  table: string;
  patch: unknown;
  eqArgs: unknown[];
}
const updateCalls: UpdateCall[] = [];

// #5470: the install is resolved from the user's solo WORKSPACE row via the
// service-role resolver (resolveInstallationIdForWorkspace → from("workspaces")),
// no longer from users.github_installation_id. Keyed id=founderId (solo).
let workspaceInstallResult: { data: unknown; error: unknown } = {
  data: {
    repo_url: "https://github.com/acme/repo",
    github_installation_id: 99,
  },
  error: null,
};
let actionSendsSelectResult: { data: unknown; error: unknown } = {
  data: { cancellation_requested_at: null },
  error: null,
};
// feat-l5-runaway-guard: spawn-entry pause gate reads users.runtime_paused_at.
let usersSelectResult: { data: unknown; error: unknown } = {
  data: { runtime_paused_at: null, runtime_cost_cap_cents: 2000 },
  error: null,
};
let cumulativeCostCents = 0;
let auditSelectError: unknown = null;
// Layer-2 window (#7774). This fake returns rows regardless of predicates, so it
// CANNOT simulate the `.gt("created_at", …)` filter — asserting on the returned
// sum would certify nothing. Capture the predicate instead and assert the query
// carries it: that is the part the fake can actually witness.
interface RangeFilter {
  table: string;
  col: string;
  val: unknown;
}
let gtFilters: RangeFilter[] = [];

function buildSupabaseClient() {
  let currentTable = "";
  let currentPatch: unknown = undefined;
  let pendingSelectCols = "";
  const eqArgs: unknown[] = [];

  const chain = {
    from(table: string) {
      currentTable = table;
      return chain;
    },
    select(cols: string) {
      pendingSelectCols = cols;
      return chain;
    },
    update(patch: unknown) {
      currentPatch = patch;
      return chain;
    },
    eq(col: string, val: unknown) {
      eqArgs.push({ col, val });
      if (currentPatch !== undefined) {
        updateCalls.push({
          table: currentTable,
          patch: currentPatch,
          eqArgs: [...eqArgs],
        });
        currentPatch = undefined;
        return Promise.resolve({ error: null });
      }
      return chain;
    },
    gt(col: string, val: unknown) {
      gtFilters.push({ table: currentTable, col, val });
      return chain;
    },
    maybeSingle() {
      if (currentTable === "workspaces") {
        return Promise.resolve(workspaceInstallResult);
      }
      if (currentTable === "action_sends") {
        return Promise.resolve(actionSendsSelectResult);
      }
      if (currentTable === "users") {
        return Promise.resolve(usersSelectResult);
      }
      return Promise.resolve({ data: null, error: null });
    },
    // The Layer-2 window anchor read (`action_sends.clicked_at`) terminates in
    // `.single()`, unlike the sibling reads above which use `.maybeSingle()`.
    single() {
      if (currentTable === "action_sends") {
        return Promise.resolve(actionSendsSelectResult);
      }
      return Promise.resolve({ data: null, error: null });
    },
    // Used by the cumulative-cost query (turn-N-precheck-cost-ceiling).
    csv() {
      return Promise.resolve({ data: "", error: null });
    },
    // Cumulative-cost SUM query — handler awaits this terminator.
    then(onFulfilled: (v: unknown) => unknown) {
      // pendingSelectCols contains "unit_cost_cents"; return the sum as a
      // single-row aggregate-shape payload.
      void pendingSelectCols;
      const rows = auditSelectError
        ? { data: null, error: auditSelectError }
        : {
            data: [{ unit_cost_cents: cumulativeCostCents }],
            error: null,
          };
      return Promise.resolve(rows).then(onFulfilled);
    },
  };
  return chain;
}

vi.mock("@/lib/supabase/service", () => ({
  getServiceClient: vi.fn(() => buildSupabaseClient()),
}));

// GitHub App client factory — captures every Octokit tool call.
interface ToolInvocation {
  route: string;
  params: unknown;
}
const toolInvocations: ToolInvocation[] = [];
let octokitResponses: Record<string, unknown> = {};
let octokitThrowFor: string | null = null;
let octokitThrowStatus: number | undefined = 401;

const requestSpy = vi.fn(async (route: string, params: unknown) => {
  toolInvocations.push({ route, params });
  if (octokitThrowFor && route === octokitThrowFor) {
    const err = Object.assign(new Error("Bad credentials"), { status: octokitThrowStatus });
    throw err;
  }
  return octokitResponses[route] ?? { data: {} };
});
const createGitHubAppClientSpy = vi.fn(async () => ({ request: requestSpy }));
vi.mock("@/server/github/app-client", () => ({
  createGitHubAppClient: createGitHubAppClientSpy,
}));
vi.mock("@/server/workspace-binding-gate", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/workspace-binding-gate")>()),
  assertWorkspaceBound: assertWorkspaceBoundSpy,
}));
import { InstallationNotBoundSessionError } from "@/server/workspace-binding-gate";

// Observability — Sentry mirror.
// Paged dead-letter reasons use reportSilentFallback (error level); the rest use
// warnSilentFallback (warning level) — #8719.
// Hoisted: the leader-prompts import graph reaches @/server/observability at module
// load (via untrusted-content), so the factory runs before a plain const initialises.
const { reportSilentFallbackSpy, warnSilentFallbackSpy, assertWorkspaceBoundSpy } = vi.hoisted(() => ({
  reportSilentFallbackSpy: vi.fn(),
  warnSilentFallbackSpy: vi.fn(),
  assertWorkspaceBoundSpy: vi.fn(),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: reportSilentFallbackSpy,
  warnSilentFallback: warnSilentFallbackSpy,
}));

// Offline notification dispatch (feat-l5-runaway-guard). Records the payload
// AND the number of action_sends failure_reason UPDATEs already applied at
// call time — used to prove notify fires BEFORE the terminal UPDATE (AC3).
interface NotifyCall {
  userId: string;
  payload: Record<string, unknown>;
  actionSendsUpdatesBefore: number;
}
const notifyCalls: NotifyCall[] = [];
const notifyOfflineUserSpy = vi.fn(async (userId: string, payload: unknown) => {
  notifyCalls.push({
    userId,
    payload: payload as Record<string, unknown>,
    actionSendsUpdatesBefore: updateCalls.filter(
      (u) => (u.patch as Record<string, unknown>).failure_reason !== undefined,
    ).length,
  });
});
// Include isCostBreakerReason — the handler now imports it for the fire-guard.
// A wholesale factory that omitted it would make the guard call `undefined()`.
const COST_BREAKER_NOTIFY_REASONS_FIXTURE = [
  "cost_ceiling_exceeded",
  "byok_cap_exceeded",
  "leader_max_turns_exceeded",
  "cap_check_unavailable",
];
vi.mock("@/server/notifications", () => ({
  notifyOfflineUser: notifyOfflineUserSpy,
  isCostBreakerReason: (r: string) =>
    COST_BREAKER_NOTIFY_REASONS_FIXTURE.includes(r),
}));

// Inngest stub.
vi.mock("@/server/inngest/client", () => ({
  inngest: {
    createFunction: () => ({}) as unknown,
  },
}));

// BYOK cap RPC wrapper.
let capRpcResult: { cumulativeCents: number; killTripped: boolean } = {
  cumulativeCents: 0,
  killTripped: false,
};
let capRpcThrows: Error | null = null;
const recordByokUseAndCheckCapSpy = vi.fn(async () => {
  if (capRpcThrows) throw capRpcThrows;
  return capRpcResult;
});
vi.mock("@/server/byok-cap-rpc", () => ({
  recordByokUseAndCheckCap: recordByokUseAndCheckCapSpy,
}));

// BYOK lease — call fn directly (no real ALS scope; the handler uses lease
// only to obtain the API key, and we mock the Anthropic client below).
let leaseOpenThrows: Error | null = null;
// A spy (reset in beforeEach) so Guard 2 can make key retrieval throw and count
// how many times the step re-ran it.
const getRestApiKeySpy = vi.fn(async (): Promise<string> => "test-api-key");
const runWithByokLeaseSpy = vi.fn(async (_args: unknown, fn: unknown) => {
  if (leaseOpenThrows) throw leaseOpenThrows;
  const lease = {
    workspaceContextUserId: "founder-123",
    keyOwnerUserId: "founder-123",
    // Raw-REST consumer (`new Anthropic({apiKey})`) → getRestApiKey.
    getRestApiKey: getRestApiKeySpy,
  };
  return (fn as (l: unknown) => Promise<unknown>)(lease);
});
vi.mock("@/server/byok-lease", () => ({
  runWithByokLease: runWithByokLeaseSpy,
  ByokLeaseError: class ByokLeaseError extends Error {
    cause: string;
    constructor(cause: string, message: string) {
      super(message);
      this.cause = cause;
    }
  },
}));

// Cost-writer awaitable. Typed with a 5-arg shape so `mock.calls[i][j]`
// indices resolve under strict TS.
const persistTurnCostAwaitableSpy = vi.fn(
  async (
    _userId: string,
    _conversationId: string,
    _leaderId: string,
    _workspaceId: string,
    _input: unknown,
  ): Promise<void> => undefined,
);
vi.mock("@/server/cost-writer", () => ({
  persistTurnCost: vi.fn(),
  persistTurnCostAwaitable: persistTurnCostAwaitableSpy,
}));

// Anthropic SDK — mock the constructor + messages.create.
const anthropicCreateSpy = vi.fn();
class AnthropicMock {
  messages = { create: anthropicCreateSpy };
  constructor(public opts: { apiKey: string }) {}
}
// The REAL connection-error classes: production classifies them by
// `instanceof`, and their runtime `name` is "Error" (SDK 0.93), so a hand-named
// Error would test a shape production never sees (#8803).
vi.mock("@anthropic-ai/sdk", async () => {
  const actual = await vi.importActual<typeof import("@anthropic-ai/sdk")>("@anthropic-ai/sdk");
  return {
    default: AnthropicMock,
    APIConnectionError: actual.APIConnectionError,
    APIConnectionTimeoutError: actual.APIConnectionTimeoutError,
    __esModule: true,
  };
});

// --- Helpers ----------------------------------------------------------------

interface MockStep {
  calls: { name: string }[];
  memoized: Map<string, unknown>;
  run<T>(name: string, cb: () => Promise<T>): Promise<T>;
}

function makeStep(opts?: { seedMemo?: Map<string, unknown> }): MockStep {
  const calls: { name: string }[] = [];
  const memoized = opts?.seedMemo ?? new Map<string, unknown>();
  return {
    calls,
    memoized,
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      if (memoized.has(name)) {
        calls.push({ name });
        return memoized.get(name) as T;
      }
      calls.push({ name });
      const result = await cb();
      memoized.set(name, result);
      return result;
    },
  };
}

// Like makeStep, but re-invokes a throwing callback up to `retries` more times,
// the way Inngest's `retries: 3` does (makeStep memoizes only on success, so a
// re-invocation re-runs the callback). The error that finally escapes is
// rebuilt the way it survives Inngest's StepError round-trip: `message`,
// `stack` and a string `cause` are kept; `status` and a custom `name` are not.
function makeRetryingStep(opts: { retries: number }): MockStep {
  const calls: { name: string }[] = [];
  const memoized = new Map<string, unknown>();
  return {
    calls,
    memoized,
    async run<T>(name: string, cb: () => Promise<T>): Promise<T> {
      calls.push({ name });
      if (memoized.has(name)) return memoized.get(name) as T;
      let lastErr: unknown;
      for (let attempt = 0; attempt <= opts.retries; attempt++) {
        try {
          const result = await cb();
          memoized.set(name, result);
          return result;
        } catch (err) {
          lastErr = err;
        }
      }
      const e = lastErr as Error & { cause?: unknown };
      throw Object.assign(new Error(e.message), {
        cause: e.cause,
        stack: e.stack,
      });
    },
  };
}

// The SDK is vi.mock'ed, so its error classes are unavailable: synthesize the
// fields production reads (`status`, message prefix).
function apiError(
  status: number,
  message = "synthetic",
): Error & { status: number } {
  return Object.assign(
    new Error(
      `${status} {"type":"error","error":{"type":"x","message":"${message}"}}`,
    ),
    { status },
  );
}

const logger = { warn: vi.fn(), info: vi.fn(), error: vi.fn() };

// The model of makeEvent's default class.
const REVIEW_MODEL = LEADER_PROMPTS["engineering.pr_review_pending"].model;

// Both report spies' calls, in no particular order.
function reportCalls(): unknown[][] {
  return [...reportSilentFallbackSpy.mock.calls, ...warnSilentFallbackSpy.mock.calls];
}

// The dead-letter report reportSpawnDeadLetter sends through reportSilentFallback
// or warnSilentFallback (#8719: a plain-object error on the message path, with a
// `reason` tag).
function deadletterCall() {
  return reportCalls().find((c) =>
    String((c[1] as { message?: string } | undefined)?.message).includes(
      "deadlettered",
    ),
  );
}

// Exactly one dead-letter report per dead-lettered spawn (per invocation).
function deadletterTags(): Record<string, string> | undefined {
  const calls = reportCalls().filter((c) =>
    String((c[1] as { message?: string } | undefined)?.message).includes("deadlettered"),
  );
  expect(calls).toHaveLength(1);
  return (calls[0][1] as { tags?: Record<string, string> }).tags;
}

interface EventArgs {
  sourceRef: string;
  founderId?: string;
  messageId?: string;
  actionClass?: string;
  actionSendId?: string;
}

function makeEvent(args: EventArgs) {
  return {
    name: "agent.spawn.requested" as const,
    data: {
      founderId: args.founderId ?? "founder-123",
      messageId: args.messageId ?? "msg-abc",
      actionClass: (args.actionClass ?? "engineering.pr_review_pending") as never,
      sourceRef: args.sourceRef,
      actionSendId: args.actionSendId ?? "11111111-1111-1111-1111-111111111111",
    },
  };
}

function endTurnResponse(opts?: {
  tools?: { name: string; input: unknown }[];
  cacheRead?: number;
  cacheCreate?: number;
}) {
  const tools = opts?.tools ?? [];
  return {
    id: "msg_test",
    stop_reason: tools.length > 0 ? "tool_use" : "end_turn",
    content: [
      { type: "text", text: "ok" },
      ...tools.map((t, i) => ({
        type: "tool_use",
        id: `tu_${i}`,
        name: t.name,
        input: t.input,
      })),
    ],
    usage: {
      input_tokens: 100,
      output_tokens: 50,
      cache_read_input_tokens: opts?.cacheRead ?? 0,
      cache_creation_input_tokens: opts?.cacheCreate ?? 0,
    },
  };
}

// --- Test setup -------------------------------------------------------------

beforeEach(() => {
  vi.clearAllMocks();
  updateCalls.length = 0;
  toolInvocations.length = 0;
  workspaceInstallResult = {
    data: {
      repo_url: "https://github.com/acme/repo",
      github_installation_id: 99,
    },
    error: null,
  };
  assertWorkspaceBoundSpy.mockReset();
  assertWorkspaceBoundSpy.mockResolvedValue(undefined);
  actionSendsSelectResult = {
    // clicked_at is the Layer-2 window anchor (#7774); cancellation_requested_at
    // is read by the same table's cancel-check step.
    data: {
      cancellation_requested_at: null,
      clicked_at: "2026-09-03T10:00:00.000Z",
    },
    error: null,
  };
  usersSelectResult = {
    data: { runtime_paused_at: null, runtime_cost_cap_cents: 2000 },
    error: null,
  };
  notifyCalls.length = 0;
  cumulativeCostCents = 0;
  auditSelectError = null;
  gtFilters = [];
  octokitThrowStatus = 401;
  octokitResponses = {
    "POST /repos/{owner}/{repo}/issues/{issue_number}/comments": {
      data: { id: 42, html_url: "https://github.com/acme/repo/pull/7#c-42" },
    },
    "POST /repos/{owner}/{repo}/pulls/{pull_number}/comments": {
      data: { id: 7, html_url: "https://github.com/acme/repo/pull/7#dr-7" },
    },
    "POST /repos/{owner}/{repo}/issues/{issue_number}/labels": {
      data: [{ name: "soleur/triage" }],
    },
    "POST /repos/{owner}/{repo}/git/refs": {
      data: { ref: "refs/heads/soleur/fix-cve" },
    },
    "POST /repos/{owner}/{repo}/git/blobs": {
      data: { sha: "blob-sha" },
    },
    "POST /repos/{owner}/{repo}/git/commits": {
      data: { sha: "commit-sha" },
    },
    "POST /repos/{owner}/{repo}/pulls": {
      data: {
        number: 99,
        html_url: "https://github.com/acme/repo/pull/99",
        head: { ref: "soleur/fix-cve" },
      },
    },
  };
  octokitThrowFor = null;
  capRpcResult = { cumulativeCents: 0, killTripped: false };
  capRpcThrows = null;
  leaseOpenThrows = null;
  anthropicCreateSpy.mockReset();
  // The #8719 forced-throw case installs an implementation; clearAllMocks keeps it.
  reportSilentFallbackSpy.mockReset();
  warnSilentFallbackSpy.mockReset();
  // vitest 4: mockReset restores the original implementation, so a per-case
  // mockRejectedValue cannot leak into the next test.
  getRestApiKeySpy.mockReset();
  persistTurnCostAwaitableSpy.mockReset();
});

// --- Tests ------------------------------------------------------------------

describe("agent-on-spawn-requested — Anthropic leader loop (PR-B)", () => {
  it("happy path: single end_turn returns artifact_url, writes acknowledged_at and reversal_handles", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [
          {
            name: "createComment",
            input: { owner: "acme", repo: "repo", issue_number: 7, body: "LGTM" },
          },
        ],
      }),
    );
    // After tool_use, next turn returns end_turn with no tool calls.
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());

    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const step = makeStep();
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step,
      logger,
    });
    expect(result).toMatchObject({ acknowledged: true });

    // Step ordering: resolve-installation → pin-leader-prompt → turn-1 cap/cost/cancel/progress/
    // claude/tool → turn-2 cap/cost/cancel/progress/claude → mark-acknowledged.
    const names = step.calls.map((c) => c.name);
    expect(names[0]).toBe("resolve-installation");
    // Right after the (synchronous) kill-switch check, before anything reads a prompt.
    expect(names[1]).toBe("pin-leader-prompt");
    expect(names[2]).toBe("check-runtime-pause");
    expect(names).toContain("turn-1-cap-check");
    expect(names).toContain("turn-1-precheck-cost-ceiling");
    expect(names).toContain("turn-1-cancel-check");
    expect(names).toContain("turn-1-progress-write");
    expect(names).toContain("turn-1-claude");
    expect(names).toContain("turn-1-tool-0");
    expect(names).toContain("turn-2-claude");
    expect(names[names.length - 1]).toBe("mark-acknowledged");

    // The final UPDATE writes acknowledged_at + artifact_url + reversal_handles.
    const ackUpdates = updateCalls.filter(
      (u) =>
        u.table === "action_sends" &&
        (u.patch as Record<string, unknown>).acknowledged_at !== undefined,
    );
    expect(ackUpdates).toHaveLength(1);
    const patch = ackUpdates[0].patch as Record<string, unknown>;
    expect(Array.isArray(patch.reversal_handles)).toBe(true);
    expect((patch.reversal_handles as unknown[]).length).toBeGreaterThan(0);
    expect(typeof patch.artifact_url).toBe("string");
  });

  it("#8611: the leader-loop cost marker carries the turn index and the Inngest attempt (the double-bill signal)", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse({ cacheRead: 0, cacheCreate: 0 }));
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
      attempt: 2,
    });
    expect(persistTurnCostAwaitableSpy).toHaveBeenCalled();
    // The spy's typed signature stops at `input`; the 6th positional arg is the cost marker.
    const marker = (persistTurnCostAwaitableSpy.mock.calls[0] as unknown[])[5] as {
      source: string;
      turn?: number;
      attempt?: number;
    };
    expect(marker.source).toBe("leader-loop");
    expect(Number.isInteger(marker.turn)).toBe(true);
    expect(marker.attempt).toBe(2);
  });

  it("AC17: cache_read + cache_creation tokens flow through persistTurnCostAwaitable", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({ cacheRead: 1000, cacheCreate: 500 }),
    );
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(persistTurnCostAwaitableSpy).toHaveBeenCalled();
    const firstCall = persistTurnCostAwaitableSpy.mock.calls[0];
    // signature: (userId, conversationId, leaderId, workspaceId, { totalCostUsd, usage })
    const input = firstCall[4] as {
      usage: {
        cache_read_input_tokens: number;
        cache_creation_input_tokens: number;
      };
    };
    expect(input.usage.cache_read_input_tokens).toBe(1000);
    expect(input.usage.cache_creation_input_tokens).toBe(500);
  });

  it("AC6: conversationId is UUIDv5 of actionSendId under the frozen namespace", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({
        sourceRef: "pr-acme:repo:7",
        actionSendId: "00000000-0000-0000-0000-000000000000",
      }),
      step: makeStep(),
      logger,
    });
    expect(persistTurnCostAwaitableSpy).toHaveBeenCalled();
    const conversationId = persistTurnCostAwaitableSpy.mock.calls[0][1];
    // Derived deterministically; specific value is pinned in
    // conversation-namespace-stability.test.ts (Phase 3 sentinel).
    expect(conversationId).toMatch(
      /^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/,
    );
  });

  it("AC10 byok_cap_exceeded: cap-check killTripped → persist failure, no Anthropic call", async () => {
    capRpcResult = { cumulativeCents: 9999, killTripped: true };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "byok_cap_exceeded",
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    const failureUpdates = updateCalls.filter(
      (u) =>
        (u.patch as Record<string, unknown>).failure_reason ===
        "byok_cap_exceeded",
    );
    expect(failureUpdates.length).toBeGreaterThanOrEqual(1);
    expect(deadletterTags()).toEqual({ reason: "byok_cap_exceeded", model: REVIEW_MODEL });
  });

  it("#7774 Layer 2 is scoped to THIS spawn — the sum excludes rows predating the action send", async () => {
    // `leaderId` is `agent.spawn.requested:${actionClass}` — an action CLASS,
    // constant across every spawn — so the two `.eq` filters alone summed the
    // founder's LIFETIME spend for that class. Once it crossed 260¢ every later
    // spawn of the class failed at turn 1, permanently, and audit_byok_use is
    // WORM so the balance could not be trimmed.
    //
    // This fake returns rows regardless of predicates, so it cannot simulate
    // the filter; asserting on the returned sum would certify nothing. Assert
    // the query CARRIES the predicate, with the anchor read from the DB.
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });

    const window = gtFilters.filter((f) => f.table === "audit_byok_use");
    expect(
      window.length,
      "the ceiling query must be window-bounded on every turn",
    ).toBeGreaterThan(0);
    for (const f of window) {
      expect(f.col).toBe("created_at");
      // The DB value, not a wall-clock `new Date()` — an Inngest replay
      // re-executes the body, and a wall-clock anchor would re-derive a
      // different window on every retry.
      expect(f.val).toBe("2026-09-03T10:00:00.000Z");
    }
  });

  it("#7774 the window anchor read fails CLOSED — a missing action_sends row halts the spawn", async () => {
    // Without this, a failed anchor read would widen the window back to all of
    // history, silently restoring the defect the window exists to close.
    actionSendsSelectResult = { data: null, error: { message: "no row" } };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await expect(
      agentOnSpawnRequestedHandler({
        event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
        step: makeStep(),
        logger,
      }),
    ).rejects.toThrow(/could not read action_sends\.clicked_at/);
    // Fail-closed means no model spend on an unverifiable window.
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
  });

  it("AC10 cost_ceiling_exceeded: cumulative ≥ $2.60 → persist failure, no Anthropic call", async () => {
    cumulativeCostCents = 300; // > PER_SPAWN_COST_CEILING_CENTS (260)
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "cost_ceiling_exceeded",
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    // Notifies against the per-spawn window with honest amount-vs-ceiling.
    expect(notifyCalls).toHaveLength(1);
    expect(notifyCalls[0].payload.reason).toBe("cost_ceiling_exceeded");
    expect(notifyCalls[0].payload.which_window).toBe("spawn");
    expect(deadletterTags()).toEqual({ reason: "cost_ceiling_exceeded", model: REVIEW_MODEL });
  });

  it("AC10 cancelled_by_operator: cancellation_requested_at NOT NULL → short-circuit", async () => {
    actionSendsSelectResult = {
      // clicked_at is present on every real action_sends row and is the
      // Layer-2 window anchor (#7774); a fixture omitting it models a row
      // the producer cannot emit.
      data: {
        cancellation_requested_at: "2026-05-25T12:00:00Z",
        clicked_at: "2026-09-03T10:00:00.000Z",
      },
      error: null,
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "cancelled_by_operator",
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
  });

  // --- feat-l5-runaway-guard PR-A --------------------------------------------

  it("AC1 run_paused: paused founder halts at the entry gate before any cap-check or Anthropic call", async () => {
    usersSelectResult = {
      data: {
        runtime_paused_at: "2026-07-01T09:00:00Z",
        runtime_cost_cap_cents: 2000,
      },
      error: null,
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "run_paused",
    });
    // Never entered the turn loop: no cap-check RPC (⇒ zero new
    // audit_byok_use rows) and no Anthropic spend.
    expect(recordByokUseAndCheckCapSpy).not.toHaveBeenCalled();
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
  });

  it("AC1 fail-closed: a users-read error at the entry gate HALTS (run_paused), never enters the loop", async () => {
    // CTO ruling (#5767-vs-#5919): the pause gate is the SOLE working-pause
    // guard (the cap RPC no longer backstops the paused case), so it must fail
    // CLOSED — an unverifiable pause state must not admit a possibly-paused
    // founder into the loop.
    usersSelectResult = { data: null, error: { message: "connection reset" } };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "run_paused" });
    expect(recordByokUseAndCheckCapSpy).not.toHaveBeenCalled();
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    // Mirrored to Sentry (persistFailure → reportSpawnDeadLetter); run_paused is
    // not a paged reason, so it goes out at warning level.
    expect(deadletterTags()).toEqual({ reason: "run_paused" });
    expect(warnSilentFallbackSpy).toHaveBeenCalled();
  });

  it("cap_check_unavailable: a transient cap-check RPC error is NOT reported as byok_cap_exceeded", async () => {
    capRpcThrows = new Error("connection reset by peer");
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "cap_check_unavailable",
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    // Still notifies (honest "couldn't verify" copy), tagged to the 1h window.
    expect(notifyCalls).toHaveLength(1);
    expect(notifyCalls[0].payload.reason).toBe("cap_check_unavailable");
    expect(notifyCalls[0].payload.which_window).toBe("cap-1h");
    expect(deadletterTags()).toEqual({ reason: "cap_check_unavailable", model: REVIEW_MODEL });
  });

  it("AC3 notify: byok_cap_exceeded fires cost_breaker_tripped BEFORE the action_sends UPDATE", async () => {
    capRpcResult = { cumulativeCents: 9999, killTripped: true };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(notifyCalls).toHaveLength(1);
    expect(notifyCalls[0].userId).toBe("founder-123");
    expect(notifyCalls[0].payload.type).toBe("cost_breaker_tripped");
    expect(notifyCalls[0].payload.reason).toBe("byok_cap_exceeded");
    expect(notifyCalls[0].payload.which_window).toBe("cap-1h");
    // Ordering (AC3): notify fires before the terminal failure_reason UPDATE.
    expect(notifyCalls[0].actionSendsUpdatesBefore).toBe(0);
  });

  it("AC3 notify: run_paused does NOT notify (avoids a paged-every-blocked-spawn storm)", async () => {
    // The founder was already paged by the byok_cap_exceeded breach that set
    // the pause; the Today card surfaces this blocked spawn + Resume. Re-paging
    // every subsequent paused spawn would be a storm from the guard itself.
    usersSelectResult = {
      data: {
        runtime_paused_at: "2026-07-01T09:00:00Z",
        runtime_cost_cap_cents: 2000,
      },
      error: null,
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "run_paused" });
    expect(notifyOfflineUserSpy).not.toHaveBeenCalled();
  });

  it("AC3 notify: cancelled_by_operator NEVER notifies (operator-initiated stops are not surprises)", async () => {
    actionSendsSelectResult = {
      // clicked_at is present on every real action_sends row and is the
      // Layer-2 window anchor (#7774); a fixture omitting it models a row
      // the producer cannot emit.
      data: {
        cancellation_requested_at: "2026-05-25T12:00:00Z",
        clicked_at: "2026-09-03T10:00:00.000Z",
      },
      error: null,
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(notifyOfflineUserSpy).not.toHaveBeenCalled();
  });

  it("AC10 leader_response_truncated: stop_reason=max_tokens → persist failure", async () => {
    anthropicCreateSpy.mockResolvedValueOnce({
      id: "msg_truncated",
      stop_reason: "max_tokens",
      content: [{ type: "text", text: "..." }],
      usage: {
        input_tokens: 4000,
        output_tokens: 4096,
        cache_read_input_tokens: 0,
        cache_creation_input_tokens: 0,
      },
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "leader_response_truncated",
    });
    expect(deadletterTags()).toEqual({
      reason: "leader_response_truncated",
      stop_reason: "max_tokens",
      model: REVIEW_MODEL,
    });
  });

  it("#8719: a failed persist-failure write is reported with a hashable founder id, never logged raw", async () => {
    anthropicCreateSpy.mockResolvedValueOnce({
      ...endTurnResponse(),
      stop_reason: "max_tokens",
    });
    const base = makeStep();
    const step: MockStep = {
      ...base,
      run<T>(name: string, cb: () => Promise<T>): Promise<T> {
        if (name === "persist-failure") {
          return Promise.reject(new Error("synthetic action_sends update failure"));
        }
        return base.run(name, cb);
      },
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7", founderId: "founder-raw-id-8719" }),
      step,
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "leader_response_truncated" });
    const report = reportSilentFallbackSpy.mock.calls.find(
      (c) => (c[1] as { op?: string }).op === "persist-failure",
    );
    expect(report).toBeDefined();
    const opts = report![1] as { tags: Record<string, string>; extra: Record<string, unknown> };
    expect(opts.tags).toEqual({ reason: "leader_response_truncated" });
    expect(opts.extra.actionSendId).toEqual(expect.any(String));
    // Passed as `userId` so reportSilentFallback hashes it; never as `founderId`.
    expect(opts.extra.userId).toBe("founder-raw-id-8719");
    expect(opts.extra.founderId).toBeUndefined();
    // The Inngest ctx logger (not pino, so unhashed) carries nothing about it.
    expect(JSON.stringify(logger.warn.mock.calls)).not.toContain("founder-raw-id-8719");
  });

  it("#8719: a model-chosen tool name is sanitized in BOTH extra.tool and the error message", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({ tools: [{ name: "evil\u2028name", input: {} }] }),
    );
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "leader_tool_invalid" });
    expect(deadletterTags()).toEqual({ reason: "leader_tool_invalid", model: REVIEW_MODEL });
    const call = deadletterCall()!;
    expect((call[1] as { extra: Record<string, unknown> }).extra.tool).toBe("evil?name");
    expect(JSON.stringify(call)).not.toContain("\u2028");
    expect((call[0] as { message: string }).message).toContain("evil?name");
  });

  it("AC10 leader_tool_invalid: out-of-allowlist tool call → persist failure", async () => {
    // pr_review_pending allowlist = [createPullRequestReviewComment, createComment].
    // Model tries `addLabels`, which is NOT in its allowlist.
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [
          {
            name: "addLabels",
            input: { owner: "acme", repo: "repo", issue_number: 7, labels: ["x"] },
          },
        ],
      }),
    );
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "leader_tool_invalid",
    });
    expect(deadletterTags()).toEqual({ reason: "leader_tool_invalid", model: REVIEW_MODEL });
    expect(
      (deadletterCall()![1] as { extra: Record<string, unknown> }).extra,
    ).toMatchObject({
      tool: "addLabels",
      turn: 1,
      model: LEADER_PROMPTS["engineering.pr_review_pending"].model,
    });
    // The out-of-allowlist tool must NEVER be invoked on GitHub.
    expect(
      toolInvocations.filter(
        (t) =>
          t.route ===
          "POST /repos/{owner}/{repo}/issues/{issue_number}/labels",
      ).length,
    ).toBe(0);
  });

  it("AC10 leader_max_turns_exceeded: 8 tool-use turns with no end_turn → persist failure", async () => {
    // Every turn requests a tool call → loop runs to LEADER_MAX_TURNS (8)
    // without an end_turn signal.
    for (let i = 0; i < 8; i++) {
      anthropicCreateSpy.mockResolvedValueOnce(
        endTurnResponse({
          tools: [
            {
              name: "createComment",
              input: {
                owner: "acme",
                repo: "repo",
                issue_number: 7,
                body: `turn ${i + 1}`,
              },
            },
          ],
        }),
      );
    }
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "leader_max_turns_exceeded",
    });
    // 8 anthropic calls, 8 tool invocations.
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(8);
    expect(deadletterTags()).toEqual({ reason: "leader_max_turns_exceeded", model: REVIEW_MODEL });
  });

  it("AC10 byok_lease_unavailable: lease opener throws → persist failure", async () => {
    leaseOpenThrows = Object.assign(new Error("no key"), {
      cause: "fetch_failed",
      name: "ByokLeaseError",
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "byok_lease_unavailable",
    });
  });

  it("AC10 anthropic_rate_limited: an in-process SDK 429 error classifies as rate-limited", async () => {
    anthropicCreateSpy.mockRejectedValueOnce(
      Object.assign(new Error("Rate limited"), { status: 429 }),
    );
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "anthropic_rate_limited",
    });
  });

  it("AC10 anthropic_timeout: SDK times out → persist failure", async () => {
    const { APIConnectionTimeoutError } = await vi.importActual<
      typeof import("@anthropic-ai/sdk")
    >("@anthropic-ai/sdk");
    const err = new APIConnectionTimeoutError();
    // The shape production sees: no custom name, no status (#8803).
    expect(err.name).toBe("Error");
    expect((err as { status?: unknown }).status).toBeUndefined();
    anthropicCreateSpy.mockRejectedValueOnce(err);
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "anthropic_timeout",
    });
  });

  it("AC1 replay determinism: memoized turn-1 + forced fail on turn-2 → only turn-2 re-runs on replay", async () => {
    // First pass: turn-1 tool_use succeeds; turn-2 anthropic call rejects.
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [
          {
            name: "createComment",
            input: { owner: "acme", repo: "repo", issue_number: 7, body: "ok" },
          },
        ],
      }),
    );
    anthropicCreateSpy.mockRejectedValueOnce(
      Object.assign(new Error("Rate limited"), { status: 429 }),
    );

    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const step1 = makeStep();
    const result1 = await agentOnSpawnRequestedHandler({
      event: makeEvent({
        sourceRef: "pr-acme:repo:7",
        actionSendId: "22222222-2222-2222-2222-222222222222",
      }),
      step: step1,
      logger,
    });
    expect(result1).toMatchObject({
      acknowledged: false,
      failureReason: "anthropic_rate_limited",
    });

    // Second pass: re-use the memoized step results. anthropic.messages.create
    // returns end_turn this time.
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const step2 = makeStep({ seedMemo: step1.memoized });
    // Drop the memoized turn-2 entries so they re-run (persist-failure
    // and turn-2-claude). In real Inngest replay, the failed step is the
    // one that re-runs.
    step2.memoized.delete("turn-2-claude");
    step2.memoized.delete("persist-failure");

    const callCountBefore = anthropicCreateSpy.mock.calls.length;
    const result2 = await agentOnSpawnRequestedHandler({
      event: makeEvent({
        sourceRef: "pr-acme:repo:7",
        actionSendId: "22222222-2222-2222-2222-222222222222",
      }),
      step: step2,
      logger,
    });
    expect(result2).toMatchObject({ acknowledged: true });
    // Only turn-2 anthropic call re-ran; turn-1 came from memoization.
    expect(anthropicCreateSpy.mock.calls.length - callCountBefore).toBe(1);
  });

  it("AC2 per-class happy path: triage.p0p1_issue with addLabels + createComment writes both reversal handles", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [
          {
            name: "addLabels",
            input: {
              owner: "acme",
              repo: "repo",
              issue_number: 42,
              labels: ["soleur/triage"],
            },
          },
          {
            name: "createComment",
            input: {
              owner: "acme",
              repo: "repo",
              issue_number: 42,
              body: "Triaged",
            },
          },
        ],
      }),
    );
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());

    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({
        sourceRef: "issue-acme:repo:42",
        actionClass: "triage.p0p1_issue",
      }),
      step: makeStep(),
      logger,
    });
    expect(result).toMatchObject({ acknowledged: true });
    const ackUpdate = updateCalls.find(
      (u) =>
        (u.patch as Record<string, unknown>).acknowledged_at !== undefined,
    );
    expect(ackUpdate).toBeDefined();
    const handles = (ackUpdate!.patch as Record<string, unknown>)
      .reversal_handles as unknown[];
    expect(handles).toHaveLength(2);
    const kinds = handles.map((h) => (h as { kind: string }).kind);
    expect(kinds).toContain("issue_label");
    expect(kinds).toContain("issue_comment");
  });

  it("addLabels stores a handle for every label it added, and none for a label the issue already had", async () => {
    octokitResponses["GET /repos/{owner}/{repo}/issues/{issue_number}"] = {
      data: { labels: ["bug", { name: "Priority/P1" }] },
    };
    octokitResponses["POST /repos/{owner}/{repo}/issues/{issue_number}/labels"] = { data: [{ name: "bug" }] };
    const labels = ["bug", "priority/p1", "domain/legal", "soleur/triage", "Soleur/Triage"];
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [{ name: "addLabels", input: { owner: "acme", repo: "repo", issue_number: 42, labels } }],
      }),
    );
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "issue-acme:repo:42", actionClass: "triage.p0p1_issue" }),
      step: makeStep(),
      logger,
    });
    const patch = updateCalls.find((u) => (u.patch as Record<string, unknown>).acknowledged_at !== undefined)!
      .patch as Record<string, unknown>;
    const handle = { kind: "issue_label", owner: "acme", repo: "repo", issueNumber: 42, installationId: 99 };
    expect(patch.reversal_handles).toEqual([
      { ...handle, labelName: "domain/legal" },
      { ...handle, labelName: "soleur/triage" },
    ]);
    // What the model asked for is sent unchanged.
    expect(toolInvocations.at(-1)?.params).toMatchObject({ labels });
  });

  it.each([
    [502, 1],
    [undefined, 1],
    [422, 0],
  ])("addLabels answered with %s: a handle only when GitHub may have added the label", async (status, handles) => {
    octokitThrowFor = "POST /repos/{owner}/{repo}/issues/{issue_number}/labels";
    octokitThrowStatus = status;
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({ tools: [{ name: "addLabels", input: { owner: "acme", repo: "repo", issue_number: 42, labels: ["domain/legal"] } }] }),
    );
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const { agentOnSpawnRequestedHandler } = await import("@/server/inngest/functions/agent-on-spawn-requested");
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "issue-acme:repo:42", actionClass: "triage.p0p1_issue" }),
      step: makeStep(),
      logger,
    });
    const patch = updateCalls.find((u) => (u.patch as Record<string, unknown>).acknowledged_at !== undefined)!
      .patch as Record<string, unknown>;
    expect(patch.reversal_handles).toHaveLength(handles);
    // The model is told that the call failed.
    expect(JSON.stringify(anthropicCreateSpy.mock.calls.at(-1))).toContain('"is_error":true');
  });

  it("AC8: all Octokit calls route through createGitHubAppClient(installationId, founderId)", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(
      endTurnResponse({
        tools: [
          {
            name: "createComment",
            input: { owner: "acme", repo: "repo", issue_number: 7, body: "ok" },
          },
        ],
      }),
    );
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(createGitHubAppClientSpy).toHaveBeenCalledWith("customer", 99, "founder-123");
  });

  it("PR-A I1 inherited: founder whose solo workspace has no install deadletters with github_installation_unauthorized", async () => {
    workspaceInstallResult = {
      data: { github_installation_id: null },
      error: null,
    };
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "github_installation_unauthorized",
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    expect(createGitHubAppClientSpy).not.toHaveBeenCalled();
    // #8719: the error text reaches Sentry/Better Stack verbatim — no founder id in it.
    expect(JSON.stringify(deadletterCall()![0])).not.toContain("founder-123");
  });

  it("T45: an unbound stored installation deadletters before messages.create or Octokit", async () => {
    assertWorkspaceBoundSpy.mockRejectedValue(
      new InstallationNotBoundSessionError(),
    );
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );

    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });

    expect(result).toEqual({
      acknowledged: false,
      failureReason: "github_installation_unauthorized",
    });
    expect(assertWorkspaceBoundSpy).toHaveBeenCalledWith({
      repo_url: "https://github.com/acme/repo",
      github_installation_id: 99,
    });
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    expect(createGitHubAppClientSpy).not.toHaveBeenCalled();
  });

  it("LEADER_CLASSES_DISABLED kill switch: configured class deadletters with leader_class_disabled, no Anthropic call", async () => {
    const original = process.env.LEADER_CLASSES_DISABLED;
    process.env.LEADER_CLASSES_DISABLED = "engineering.pr_review_pending";
    try {
      const { agentOnSpawnRequestedHandler } = await import(
        "@/server/inngest/functions/agent-on-spawn-requested"
      );
      const result = await agentOnSpawnRequestedHandler({
        event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
        step: makeStep(),
        logger,
      });
      expect(result).toEqual({
        acknowledged: false,
        failureReason: "leader_class_disabled",
      });
      expect(anthropicCreateSpy).not.toHaveBeenCalled();
    } finally {
      if (original === undefined) {
        delete process.env.LEADER_CLASSES_DISABLED;
      } else {
        process.env.LEADER_CLASSES_DISABLED = original;
      }
    }
  });

  it("LEADER_CLASSES_DISABLED kill switch: classes NOT in the list still run", async () => {
    const original = process.env.LEADER_CLASSES_DISABLED;
    process.env.LEADER_CLASSES_DISABLED = "engineering.ci_failed,triage.p0p1_issue";
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    try {
      const { agentOnSpawnRequestedHandler } = await import(
        "@/server/inngest/functions/agent-on-spawn-requested"
      );
      const result = await agentOnSpawnRequestedHandler({
        event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
        step: makeStep(),
        logger,
      });
      expect(result).toMatchObject({ acknowledged: true });
      expect(anthropicCreateSpy).toHaveBeenCalled();
    } finally {
      if (original === undefined) {
        delete process.env.LEADER_CLASSES_DISABLED;
      } else {
        process.env.LEADER_CLASSES_DISABLED = original;
      }
    }
  });

  it("AC5: persistTurnCostAwaitable called with leaderId scoped to actionClass", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse());
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    const leaderId = persistTurnCostAwaitableSpy.mock.calls[0][2];
    expect(leaderId).toBe(
      "agent.spawn.requested:engineering.pr_review_pending",
    );
  });
});

// --- Guard 1: cache breakpoints stay under the API cap (ADR-042 §I5) ---------

// Counts every `cache_control` object key anywhere in the request: top-level,
// system, tools and messages. A quoted "cache_control" inside prompt text
// serializes as \"cache_control\", which this regex does not match, so only an
// object key counts. Such a key in a tool schema or tool_use input would fail
// loud (a false RED), never silently.
function countBreakpoints(params: unknown): number {
  return JSON.stringify(params).match(/"cache_control"/g)?.length ?? 0;
}

type CreateParams = Record<string, unknown> & {
  system: { cache_control?: unknown }[];
  messages: { role: string; content: unknown }[];
};

function expectCompliantRequest(params: CreateParams, cls: string): void {
  // The Messages API rejects a request with more than 4 breakpoints (the
  // top-level automatic one included). `=== 2` is the tighter pin: one explicit
  // system marker plus the automatic one, on every turn.
  expect(countBreakpoints(params)).toBeLessThanOrEqual(4);
  expect(countBreakpoints(params)).toBe(2);
  // Exact shape, so no `ttl` can creep in: MODEL_PRICING's cache-write rate
  // assumes the 5-minute default.
  expect(params.cache_control).toEqual({ type: "ephemeral" });
  expect(params.system.at(-1)?.cache_control).toEqual({ type: "ephemeral" });
  const { effort } = LEADER_PROMPTS[cls as keyof typeof LEADER_PROMPTS];
  if (effort === null) expect(params).not.toHaveProperty("output_config");
  else expect(params.output_config).toEqual({ effort });
  // Tools go out exactly as the class module defines them, with no marker.
  expect(params.tools).toEqual(
    LEADER_PROMPTS[cls as keyof typeof LEADER_PROMPTS].tools,
  );
}

describe("Guard 1 — leader-loop cache breakpoints (ADR-042 §I5)", () => {
  it.each(Object.keys(LEADER_PROMPTS))(
    "%s: one system marker plus top-level automatic caching, tools unmarked",
    async (cls) => {
      const captured: CreateParams[] = [];
      anthropicCreateSpy.mockImplementation(async (p: CreateParams) => {
        captured.push(structuredClone(p));
        return endTurnResponse();
      });
      const { agentOnSpawnRequestedHandler } = await import(
        "@/server/inngest/functions/agent-on-spawn-requested"
      );
      await agentOnSpawnRequestedHandler({
        event: makeEvent({ sourceRef: "pr-acme:repo:7", actionClass: cls }),
        step: makeStep(),
        logger,
      });
      // Floor: a class that exits before `create` must not pass over zero calls.
      expect(captured.length).toBeGreaterThan(0);
      for (const params of captured) expectCompliantRequest(params, cls);
    },
  );

  it("multi-turn: every request stays compliant as the conversation grows", async () => {
    const cls = "engineering.pr_review_pending";
    const toolTurn = () =>
      endTurnResponse({
        tools: [
          {
            name: "createComment",
            input: { owner: "acme", repo: "repo", issue_number: 7, body: "ok" },
          },
        ],
      });
    const responses = [toolTurn(), toolTurn(), endTurnResponse()];
    // The handler passes one shared `messages` array and appends to it after
    // each call, so `mock.calls[i][0]` would all show the final state. Clone
    // each request as it is made.
    const captured: CreateParams[] = [];
    anthropicCreateSpy.mockImplementation(async (p: CreateParams) => {
      captured.push(structuredClone(p));
      return responses.shift();
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7", actionClass: cls }),
      step: makeStep(),
      logger,
    });
    expect(result).toMatchObject({ acknowledged: true });
    expect(captured).toHaveLength(3);
    expect(captured[0].messages).toHaveLength(1);
    for (const params of captured) expectCompliantRequest(params, cls);
    const blockTypes = captured[2].messages.flatMap((m) =>
      Array.isArray(m.content)
        ? (m.content as { type: string }[]).map((b) => b.type)
        : [],
    );
    expect(blockTypes).toContain("tool_use");
    expect(blockTypes).toContain("tool_result");
  });
});

// --- Guard 1b: the cached prefix is byte-stable across turns ------------------

describe("Guard 1 — the cached prefix is byte-stable across turns (ADR-042 §I5)", () => {
  it("system, tools and every earlier message are unchanged on each later turn", async () => {
    const toolTurn = () =>
      endTurnResponse({
        tools: [
          {
            name: "createComment",
            input: { owner: "acme", repo: "repo", issue_number: 7, body: "ok" },
          },
        ],
      });
    const responses = [toolTurn(), toolTurn(), endTurnResponse()];
    const captured: CreateParams[] = [];
    anthropicCreateSpy.mockImplementation(async (p: CreateParams) => {
      captured.push(structuredClone(p));
      return responses.shift();
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(captured).toHaveLength(3);
    for (let i = 1; i < captured.length; i++) {
      const prev = captured[i - 1];
      const cur = captured[i];
      // Anything that varies per turn in this prefix breaks the cache on
      // every call, which is the change's whole point.
      expect(JSON.stringify(cur.system)).toBe(JSON.stringify(prev.system));
      expect(JSON.stringify(cur.tools)).toBe(JSON.stringify(prev.tools));
      expect(cur.messages.length).toBeGreaterThan(prev.messages.length);
      expect(cur.messages.slice(0, prev.messages.length)).toEqual(
        prev.messages,
      );
    }
  });
});

// --- Guard 2: deterministic API rejections are returned, not retried --------

describe("Guard 2 — deterministic rejections are returned from the step (ADR-042 §I1)", () => {
  async function runWith(step: MockStep) {
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    return agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step,
      logger,
    });
  }

  it("400 → anthropic_request_rejected after one create call; Sentry gets the SDK message and stack", async () => {
    const original = apiError(400);
    anthropicCreateSpy.mockRejectedValue(original);
    const result = await runWith(makeRetryingStep({ retries: 3 }));
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "anthropic_request_rejected",
    });
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(1);
    expect(persistTurnCostAwaitableSpy).not.toHaveBeenCalled();
    const call = deadletterCall();
    expect(call).toBeDefined();
    expect((call![0] as Error).message.startsWith("400 ")).toBe(true);
    expect((call![0] as Error).stack).toBe(original.stack);
    expect(call![0]).not.toBeInstanceOf(Error);
    expect((call![1] as { tags: Record<string, string> }).tags).toEqual({
      reason: "anthropic_request_rejected",
      model: REVIEW_MODEL,
    });
    expect((call![1] as { extra: Record<string, unknown> }).extra).toMatchObject({
      status: 400,
      turn: 1,
      model: LEADER_PROMPTS["engineering.pr_review_pending"].model,
    });
  });

  it.each([404, 413, 422])(
    "%i → anthropic_request_rejected after one create call",
    async (status) => {
      anthropicCreateSpy.mockRejectedValue(apiError(status));
      const result = await runWith(makeRetryingStep({ retries: 3 }));
      expect(result).toEqual({
        acknowledged: false,
        failureReason: "anthropic_request_rejected",
      });
      expect(anthropicCreateSpy).toHaveBeenCalledTimes(1);
      expect(deadletterCall()![0]).not.toBeInstanceOf(Error);
      expect(deadletterTags()).toEqual({
        reason: "anthropic_request_rejected",
        model: REVIEW_MODEL,
      });
    },
  );

  it("a throwing dead-letter report never skips the terminal write (#8719)", async () => {
    // Throw ONLY for the dead-letter call, so an unrelated earlier caller cannot absorb it.
    reportSilentFallbackSpy.mockImplementation((_err: unknown, opts: { message?: string }) => {
      if (String(opts?.message).includes("deadlettered")) {
        throw new Error("synthetic reporter failure");
      }
    });
    anthropicCreateSpy.mockRejectedValue(apiError(400));
    const step = makeRetryingStep({ retries: 3 });
    const result = await runWith(step);
    expect(
      reportSilentFallbackSpy.mock.results.some((r) => r.type === "throw"),
    ).toBe(true);
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "anthropic_request_rejected",
    });
    expect(step.memoized.has("persist-failure")).toBe(true);
  });

  it.each([
    [401, "invalid x-api-key"],
    [402, "billing"],
    [403, "permission"],
    // The founder's account, reported as 400 invalid_request_error.
    [400, "Your credit balance is too low to access the Anthropic API."],
    [400, "You have reached your specified API usage limits."],
  ])(
    "%i (%s) → byok_lease_unavailable after one create call",
    async (status, message) => {
      anthropicCreateSpy.mockRejectedValue(apiError(status, message));
      const result = await runWith(makeRetryingStep({ retries: 3 }));
      expect(result).toEqual({
        acknowledged: false,
        failureReason: "byok_lease_unavailable",
      });
      expect(anthropicCreateSpy).toHaveBeenCalledTimes(1);
      expect(persistTurnCostAwaitableSpy).not.toHaveBeenCalled();
    },
  );

  it("MissingByokKeyError → byok_lease_unavailable after one key read, no create call", async () => {
    getRestApiKeySpy.mockRejectedValue(
      Object.assign(new Error("no key configured"), {
        name: "MissingByokKeyError",
      }),
    );
    const step = makeRetryingStep({ retries: 3 });
    const result = await runWith(step);
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "byok_lease_unavailable",
    });
    expect(getRestApiKeySpy).toHaveBeenCalledTimes(1);
    expect(anthropicCreateSpy).not.toHaveBeenCalled();
    expect(
      (step.memoized.get("turn-1-claude") as { status: unknown }).status,
    ).toBeNull();
  });

  // Transient errors are thrown and retried. The step rebuilds the final error
  // the way Inngest does, so `status` is gone by the time the handler
  // classifies it. The live error is tagged with its FailureReason as a string
  // `cause` inside the step, which survives (#8783).
  it.each([
    [429, "anthropic_rate_limited"],
    [500, "anthropic_timeout"],
    [408, "anthropic_timeout"],
    [409, "anthropic_timeout"],
    // The open 5xx range, not just its lower edge: 503 and 529 (overloaded).
    [503, "anthropic_timeout"],
    [529, "anthropic_timeout"],
  ])(
    "%i is transient: thrown, retried 3 times, then %s",
    async (status, reason) => {
      anthropicCreateSpy.mockRejectedValue(apiError(status));
      const step = makeRetryingStep({ retries: 3 });
      const result = await runWith(step);
      expect(result).toEqual({
        acknowledged: false,
        failureReason: reason,
      });
      expect(anthropicCreateSpy).toHaveBeenCalledTimes(4);
      expect(step.memoized.has("turn-1-claude")).toBe(false);
    },
  );

  it("a lease ByokLeaseError(fetch_failed) is thrown, retried, and classified by its surviving cause", async () => {
    getRestApiKeySpy.mockRejectedValue(
      Object.assign(new Error("fetch failed"), {
        name: "ByokLeaseError",
        cause: "fetch_failed",
      }),
    );
    const result = await runWith(makeRetryingStep({ retries: 3 }));
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "byok_lease_unavailable",
    });
    expect(getRestApiKeySpy).toHaveBeenCalledTimes(4);
  });

  it("a rejection on turn 2 records turn 2, after turn 1's cost", async () => {
    anthropicCreateSpy
      .mockResolvedValueOnce(
        endTurnResponse({
          tools: [
            {
              name: "createComment",
              input: { owner: "acme", repo: "repo", issue_number: 7, body: "ok" },
            },
          ],
        }),
      )
      .mockRejectedValueOnce(apiError(400));
    const result = await runWith(makeRetryingStep({ retries: 3 }));
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "anthropic_request_rejected",
    });
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(2);
    expect(persistTurnCostAwaitableSpy).toHaveBeenCalledTimes(1);
    expect(
      (deadletterCall()![1] as { extra: Record<string, unknown> }).extra,
    ).toMatchObject({ status: 400, turn: 2 });
  });

  it("an error after billing is never read as a rejection, even with a 4xx status", async () => {
    anthropicCreateSpy.mockResolvedValue(endTurnResponse());
    persistTurnCostAwaitableSpy.mockRejectedValue(
      Object.assign(new Error("rpc failed"), { status: 400 }),
    );
    const step = makeRetryingStep({ retries: 3 });
    const result = await runWith(step);
    expect(step.memoized.has("turn-1-claude")).toBe(false);
    // Our own post-billing defect: no arm positively identifies it, so it pages
    // instead of reading as an Anthropic timeout (#8803).
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "leader_internal_error",
    });
  });

  it("an unclassified in-step error (a plain TypeError from create) → leader_internal_error, error level", async () => {
    anthropicCreateSpy.mockRejectedValue(new TypeError("cannot read properties of undefined"));
    const result = await runWith(makeRetryingStep({ retries: 3 }));
    expect(result).toEqual({
      acknowledged: false,
      failureReason: "leader_internal_error",
    });
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(4);
    const paged = reportSilentFallbackSpy.mock.calls.filter((c) =>
      String((c[1] as { message?: string }).message).includes("deadlettered"),
    );
    expect(paged).toHaveLength(1);
    expect((paged[0][1] as { tags: Record<string, string> }).tags).toEqual({
      reason: "leader_internal_error",
      model: REVIEW_MODEL,
    });
  });

  it.each(["subscription_limit", "decrypt_failed", "escape"])(
    "a ByokLeaseError(%s) after retries → byok_lease_unavailable (the classifier is cause-only)",
    async (cause) => {
      getRestApiKeySpy.mockRejectedValue(
        Object.assign(new Error(`lease ${cause}`), { name: "ByokLeaseError", cause }),
      );
      const result = await runWith(makeRetryingStep({ retries: 3 }));
      expect(result).toEqual({
        acknowledged: false,
        failureReason: "byok_lease_unavailable",
      });
    },
  );

  // makeRetryingStep copies `cause` by hand, so only the REAL serializer proves
  // the tag crosses the step boundary (#8783, Guard 3).
  describe("through the real step boundary (runLikeInngest)", () => {
    async function runReal(memo: StepMemo) {
      const { agentOnSpawnRequestedHandler } = await import(
        "@/server/inngest/functions/agent-on-spawn-requested"
      );
      return runLikeInngest(
        ({ step, attempt }) =>
          agentOnSpawnRequestedHandler({
            event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
            step,
            logger,
            attempt,
          }),
        { maxAttempts: 4, memo },
      );
    }

    it("a 429 on every attempt → anthropic_rate_limited, memoized as a StepError with cause anthropic_rate_limited", async () => {
      anthropicCreateSpy.mockRejectedValue(apiError(429));
      const memo: StepMemo = new Map();
      const out = await runReal(memo);
      expect(out.outcome).toBe("returned");
      expect(out.value).toEqual({
        acknowledged: false,
        failureReason: "anthropic_rate_limited",
      });
      const entry = memo.get("turn-1-claude");
      expect(entry?.ok).toBe(false);
      const stepErr = (entry as { ok: false; error: Error & { cause?: unknown } }).error;
      // The harness rebuilt it through the real serializer (not an in-process pass-through).
      expect(stepErr).toBeInstanceOf(StepError);
      expect(stepErr.cause).toBe("anthropic_rate_limited");
      expect(anthropicCreateSpy).toHaveBeenCalledTimes(4);
    });

    it("a ByokLeaseError(subscription_limit) on every attempt → byok_lease_unavailable, its own cause surviving", async () => {
      getRestApiKeySpy.mockRejectedValue(
        Object.assign(new Error("subscription limit"), {
          name: "ByokLeaseError",
          cause: "subscription_limit",
        }),
      );
      const memo: StepMemo = new Map();
      const out = await runReal(memo);
      expect(out.value).toEqual({
        acknowledged: false,
        failureReason: "byok_lease_unavailable",
      });
      const entry = memo.get("turn-1-claude") as { ok: false; error: Error & { cause?: unknown } };
      expect(entry.ok).toBe(false);
      expect(entry.error.cause).toBe("subscription_limit");
    });
  });

  it("the returned rejection is plain JSON (Inngest memoizes it as-is)", async () => {
    anthropicCreateSpy.mockRejectedValue(apiError(400));
    const step = makeRetryingStep({ retries: 3 });
    await runWith(step);
    const memo = step.memoized.get("turn-1-claude") as Record<string, unknown>;
    expect(JSON.parse(JSON.stringify(memo))).toEqual(memo);
    expect(memo).toMatchObject({
      kind: "turn_rejection",
      rejected: "anthropic_request_rejected",
      status: 400,
    });
    expect(String(memo.message).startsWith("400 ")).toBe(true);
    expect(typeof memo.stack).toBe("string");
  });
});

// --- The pinned prompt (ADR-042 §I4) -------------------------------------------

describe("pin-leader-prompt — one prompt for the whole run (ADR-042 §I4)", () => {
  const CLS = "engineering.pr_review_pending";
  type LiveModule = (typeof LEADER_PROMPTS)[typeof CLS];

  const comment = (body: string) => ({
    name: "createComment",
    input: { owner: "acme", repo: "repo", issue_number: 7, body },
  });

  /** What a deploy does to the live module, undone after `fn`. */
  async function withLiveModule<T>(patch: Partial<LiveModule>, fn: () => Promise<T>): Promise<T> {
    const live = LEADER_PROMPTS[CLS];
    const before = { ...live };
    try {
      Object.assign(live, patch);
      return await fn();
    } finally {
      Object.assign(live, before);
    }
  }

  const DEPLOYED: Partial<LiveModule> = {
    systemPrompt: "A LATER PROMPT",
    userPromptTemplate: () => "A LATER FIRST MESSAGE",
    promptVersion: "v99.0.0",
    tools: [
      ...LEADER_PROMPTS[CLS].tools,
      { name: "addLabels", description: "new", input_schema: { type: "object", properties: {} } },
    ],
  };

  function capture(responses: unknown[], onCall?: (n: number) => void): CreateParams[] {
    const captured: CreateParams[] = [];
    anthropicCreateSpy.mockImplementation(async (p: CreateParams) => {
      captured.push(structuredClone(p));
      onCall?.(captured.length);
      return responses.shift();
    });
    return captured;
  }

  async function runReal(memo: StepMemo = new Map()) {
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const out = await runLikeInngest(
      ({ step }) =>
        agentOnSpawnRequestedHandler({
          event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
          step,
          logger,
        }),
      { maxAttempts: 1, memo },
    );
    return { out, memo };
  }

  const prefix = (p: CreateParams) => ({
    system: p.system,
    tools: p.tools,
    first: p.messages[0],
  });

  const recordedPin = (memo: StepMemo) => (memo.get("pin-leader-prompt") as { data: unknown }).data;

  it("a run that spans a prompt and tool change sends the same system, tools and first message", async () => {
    const original = { ...LEADER_PROMPTS[CLS] };
    await withLiveModule({}, async () => {
      const captured = capture(
        [
          endTurnResponse({ tools: [comment("1")] }),
          endTurnResponse({ tools: [comment("2")] }),
          endTurnResponse(),
        ],
        (n) => {
          if (n === 1) Object.assign(LEADER_PROMPTS[CLS], DEPLOYED);
        },
      );
      const { out, memo } = await runReal();
      expect(out.value).toMatchObject({ acknowledged: true });
      expect(captured).toHaveLength(3);
      expect(captured[0].system[0]).toMatchObject({ text: original.systemPrompt });
      expect(captured[0].tools).toEqual(original.tools);
      expect(prefix(captured[1])).toEqual(prefix(captured[0]));
      expect(prefix(captured[2])).toEqual(prefix(captured[0]));
      expect(recordedPin(memo)).toEqual({
        systemPrompt: original.systemPrompt,
        tools: original.tools,
        promptVersion: original.promptVersion,
        userPrompt: captured[0].messages[0].content,
      });
    });
  });

  it("prompt_version is the pinned one, while model and effort stay live", async () => {
    const pinnedVersion = LEADER_PROMPTS[CLS].promptVersion;
    const liveModel = LEADER_PROMPTS["triage.p0p1_issue"].model;
    const { memo } = await (async () => {
      capture([endTurnResponse()]);
      return runReal();
    })();
    const pinOnly: StepMemo = new Map([["pin-leader-prompt", memo.get("pin-leader-prompt")!]]);
    updateCalls.length = 0;
    await withLiveModule({ ...DEPLOYED, model: liveModel, effort: null }, async () => {
      const captured = capture([endTurnResponse()]);
      await runReal(pinOnly);
      const versions = updateCalls
        .map((u) => (u.patch as Record<string, unknown>).prompt_version)
        .filter((v) => v !== undefined);
      expect(versions).toEqual([pinnedVersion]);
      expect(captured[0].model).toBe(liveModel);
      expect(captured[0]).not.toHaveProperty("output_config");
      expect(captured[0].system[0]).not.toMatchObject({ text: DEPLOYED.systemPrompt });
    });
  });

  it("a run whose turn 1 predates the step records the pin once on its next replay and goes on", async () => {
    // Turn 1 as the old code left it: every step memoized, and no pin.
    capture([endTurnResponse({ tools: [comment("1")] }), endTurnResponse()]);
    const { memo: full } = await runReal();
    const inFlight: StepMemo = new Map(
      [...full].filter(([id]) => id !== "pin-leader-prompt" && !/^(turn-2-|mark-)/.test(id)),
    );
    expect(inFlight.has("turn-1-tool-0")).toBe(true);
    updateCalls.length = 0;
    toolInvocations.length = 0;

    const captured = capture(
      [endTurnResponse({ tools: [comment("2")] }), endTurnResponse()],
      (n) => {
        // A second deploy, after the replay that recorded the pin.
        if (n === 1) Object.assign(LEADER_PROMPTS[CLS], DEPLOYED);
      },
    );
    await withLiveModule({}, async () => {
      const { out, memo } = await runReal(inFlight);
      expect(out.value).toMatchObject({ acknowledged: true });
      expect(recordedPin(memo)).toEqual(recordedPin(full));
      // Turns 2 and 3 only: turn 1 is neither billed nor posted again.
      expect(captured).toHaveLength(2);
      expect(toolInvocations).toHaveLength(1);
      expect(captured[0].messages).toHaveLength(3);
      expect(prefix(captured[1])).toEqual(prefix(captured[0]));
      expect(prefix(captured[0]).system[0]).not.toMatchObject({ text: DEPLOYED.systemPrompt });
    });
  });

  it("a pinned tool that the live module dropped returns an error result and never runs", async () => {
    const kept = LEADER_PROMPTS[CLS].tools.filter((t) => t.name !== "createComment");
    // The new tool is not in the pin, so the model must not be told about it.
    const without = [...kept, { ...kept[0], name: "addLabels" }] as typeof kept;
    await withLiveModule({}, async () => {
      const captured = capture([endTurnResponse({ tools: [comment("1")] }), endTurnResponse()], (n) => {
        if (n === 1) LEADER_PROMPTS[CLS].tools = without;
      });
      const { out } = await runReal();
      expect(out.value).toEqual({ acknowledged: true, artifactUrl: "" });
      expect(toolInvocations).toHaveLength(0);
      expect(createGitHubAppClientSpy).not.toHaveBeenCalled();
      const results = captured[1].messages.at(-1)?.content as Record<string, unknown>[];
      expect(results).toEqual([
        {
          type: "tool_result",
          tool_use_id: "tu_0",
          is_error: true,
          content: JSON.stringify({
            error:
              "tool createComment was removed during this run and will not come back. Do not call it again. " +
              "Still available: createPullRequestReviewComment",
          }),
        },
      ]);
      // Once per call, although the handler replays after every step.
      const withdrawn = warnSilentFallbackSpy.mock.calls.filter(
        (c) => (c[1] as { op?: string }).op === "leader-tool-withdrawn",
      );
      expect(withdrawn).toEqual([
        [null, expect.objectContaining({ feature: "spawn-agent", tags: { tool: "createComment" } })],
      ]);
      // The model still sees the tool it was given, so the prefix does not change.
      expect(captured[1].tools).toEqual(captured[0].tools);
    });
  });

  it("a tool added after the pin ends the run, although the live module lists it", async () => {
    await withLiveModule({}, async () => {
      capture(
        [
          endTurnResponse({
            tools: [
              { name: "addLabels", input: { owner: "acme", repo: "repo", issue_number: 7, labels: ["x"] } },
            ],
          }),
        ],
        () => Object.assign(LEADER_PROMPTS[CLS], DEPLOYED),
      );
      const { out } = await runReal();
      expect(out.value).toEqual({ acknowledged: false, failureReason: "leader_tool_invalid" });
      expect(toolInvocations).toHaveLength(0);
    });
  });

  it("a disabled class pins nothing", async () => {
    vi.stubEnv("LEADER_CLASSES_DISABLED", CLS);
    try {
      const { memo } = await runReal();
      expect(memo.has("pin-leader-prompt")).toBe(false);
    } finally {
      vi.unstubAllEnvs();
    }
  });
});

// --- A failure after a tool ran (Undo, and the model that answered) ---------------

describe("a run that fails after it wrote to GitHub", () => {
  const CLS = "engineering.pr_review_pending";
  const COMMENT_TURN = endTurnResponse({
    tools: [
      { name: "createComment", input: { owner: "acme", repo: "repo", issue_number: 7, body: "hi" } },
    ],
  });
  const stop = (stopReason: string) => ({ ...endTurnResponse(), stop_reason: stopReason });

  /** Replays after every step, as Inngest does, so nothing kept outside a step's result survives. */
  async function run(memo: StepMemo = new Map()) {
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const out = await runLikeInngest(
      ({ step }) =>
        agentOnSpawnRequestedHandler({ event: makeEvent({ sourceRef: "pr-acme:repo:7" }), step, logger }),
      { maxAttempts: 1, memo, maxInvocations: 100 },
    );
    return { out, memo, maxInvocations: 100 };
  }

  const failureWrites = () =>
    updateCalls
      .map((u) => u.patch as Record<string, unknown>)
      .filter((p) => p.failure_reason !== undefined);

  it.each<[string, () => void]>([
    ["leader_refused", () => anthropicCreateSpy.mockResolvedValueOnce(stop("refusal"))],
    ["leader_response_truncated", () => anthropicCreateSpy.mockResolvedValueOnce(stop("max_tokens"))],
    ["anthropic_request_rejected", () => anthropicCreateSpy.mockRejectedValueOnce(apiError(400))],
    ["anthropic_timeout", () => anthropicCreateSpy.mockRejectedValueOnce(apiError(529))],
    [
      "leader_tool_invalid",
      () => anthropicCreateSpy.mockResolvedValueOnce(endTurnResponse({ tools: [{ name: "addLabels", input: {} }] })),
    ],
    ["byok_cap_exceeded", () => { capRpcResult = { cumulativeCents: 9999, killTripped: true }; }],
    ["cap_check_unavailable", () => { capRpcThrows = new Error("db"); }],
    ["cost_ceiling_exceeded", () => { cumulativeCostCents = 9999; }],
    [
      "cancelled_by_operator",
      () => {
        actionSendsSelectResult = {
          data: { cancellation_requested_at: "2026-12-28T00:00:00Z", clicked_at: "2026-12-28T00:00:00Z" },
          error: null,
        };
      },
    ],
    ["leader_max_turns_exceeded", () => anthropicCreateSpy.mockResolvedValue(COMMENT_TURN)],
  ])("%s on turn 2 stores the comment's handle and its URL with the reason", async (reason, breakTurn2) => {
    anthropicCreateSpy.mockImplementationOnce(async () => {
      breakTurn2();
      return COMMENT_TURN;
    });
    const { out } = await run();
    expect(out.value).toEqual({ acknowledged: false, failureReason: reason });
    const comments = toolInvocations.length;
    expect(comments).toBe(reason === "leader_max_turns_exceeded" ? 8 : 1);
    const handle = { kind: "pr_comment", owner: "acme", repo: "repo", commentId: 42, issueNumber: 7, installationId: 99 };
    expect(failureWrites()).toEqual([
      {
        failure_reason: reason,
        reversal_handles: Array(comments).fill(handle),
        artifact_url: "https://github.com/acme/repo/issues/7#issuecomment-42",
      },
    ]);
    // What the Today card makes of that row.
    const { deriveTodayCardState } = await import("@/components/dashboard/today-card-state-matrix");
    const row = {
      undone_at: null,
      acknowledged_at: null,
      cancellation_requested_at: null,
      current_turn: 2,
      ...failureWrites()[0],
    };
    expect(deriveTodayCardState(row as never)).toMatchObject({ kind: "failure_with_artifact", showUndo: true });
  });

  it("a failed acknowledgment write keeps the handle too", async () => {
    const error = new StepError("mark-acknowledged", { name: "Error", message: "db" });
    anthropicCreateSpy.mockResolvedValueOnce(COMMENT_TURN).mockResolvedValueOnce(endTurnResponse());
    const { out } = await run(new Map([["mark-acknowledged", { ok: false, error }]]));
    expect(out.value).toEqual({ acknowledged: false, failureReason: "acknowledgment_persist_failed" });
    expect(failureWrites()).toEqual([
      expect.objectContaining({ reversal_handles: [expect.objectContaining({ commentId: 42 })] }),
    ]);
  });

  it("without a handle the write holds the reason only", async () => {
    anthropicCreateSpy.mockResolvedValueOnce(stop("refusal"));
    await run();
    expect(failureWrites()).toEqual([{ failure_reason: "leader_refused" }]);
  });

  // A deploy between the answer and the report changes the live model. The report names the model that answered.
  it.each<[string, unknown]>([
    ["leader_refused", { ...stop("refusal"), model: "claude-haiku-5-5" }],
    ["leader_tool_invalid", { ...endTurnResponse({ tools: [{ name: "addLabels", input: {} }] }), model: "claude-haiku-5-5" }],
  ])("%s is reported with the model in the memoized response", async (reason, response) => {
    anthropicCreateSpy.mockResolvedValueOnce(response);
    await run();
    expect(deadletterTags()).toMatchObject({ reason, model: "claude-haiku-5-5" });
  });

  it("a rejected request is reported with the model it asked for", async () => {
    anthropicCreateSpy.mockRejectedValueOnce(apiError(400));
    const { memo } = await run();
    const live = LEADER_PROMPTS[CLS];
    const before = live.model;
    warnSilentFallbackSpy.mockClear();
    reportSilentFallbackSpy.mockClear();
    try {
      live.model = LEADER_PROMPTS["triage.p0p1_issue"].model;
      await run(memo);
    } finally {
      live.model = before;
    }
    expect(deadletterTags()).toMatchObject({ reason: "anthropic_request_rejected", model: before });
  });
});

// --- Terminal stop reasons ------------------------------------------------------

describe("stop_reason other than end_turn/tool_use is terminal", () => {
  it.each([
    ["refusal", "leader_refused"],
    ["model_context_window_exceeded", "leader_response_truncated"],
    ["max_tokens", "leader_response_truncated"],
    ["schema_enforcement_failed", "leader_response_truncated"],
  ])("%s → %s, with no further create call", async (stopReason, reason) => {
    anthropicCreateSpy.mockResolvedValueOnce({
      ...endTurnResponse(),
      stop_reason: stopReason,
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "pr-acme:repo:7" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: reason });
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(1);
    expect(deadletterTags()).toEqual({ reason, stop_reason: stopReason, model: REVIEW_MODEL });
  });

  // Haiku 5.5 can end a turn with stop_reason "refusal" and a stop_details.category
  // (cyber | bio | frontier_llm | general_harms); there is no server-side fallback on
  // Haiku. triage.p0p1_issue reads issue bodies that can be security-flavored, so a
  // refusal on a legitimate report is newly possible. It must dead-letter VISIBLY
  // (a Sentry issue naming the category), never drop silently or retry blindly.
  it("a Haiku-class (triage.p0p1_issue) refusal dead-letters as leader_refused with the category in extra", async () => {
    anthropicCreateSpy.mockResolvedValueOnce({
      ...endTurnResponse(),
      stop_reason: "refusal",
      stop_details: {
        type: "refusal",
        category: "cyber",
        explanation: "SENTINEL-explanation-8d2",
      },
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({
        sourceRef: "issue-acme:repo:31",
        actionClass: "triage.p0p1_issue",
      }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "leader_refused" });
    expect(anthropicCreateSpy).toHaveBeenCalledTimes(1);
    expect(deadletterTags()).toEqual({
      reason: "leader_refused",
      stop_reason: "refusal",
      category: "cyber",
      model: LEADER_PROMPTS["triage.p0p1_issue"].model,
    });
    // The model on the request is the Haiku tier and no `fallbacks` field is sent.
    const req = anthropicCreateSpy.mock.calls[0][0] as Record<string, unknown>;
    expect(req.model).toBe("claude-haiku-5-5");
    expect(req).not.toHaveProperty("fallbacks");
    const extra = (deadletterCall()![1] as { extra?: Record<string, unknown> }).extra;
    expect(extra).toMatchObject({ category: "cyber", model: "claude-haiku-5-5", turn: 1 });
    // Only the allowlisted category rides along: never stop_details.explanation.
    expect(JSON.stringify(deadletterCall())).not.toContain("SENTINEL-explanation");
    expect(Object.keys(extra ?? {})).not.toContain("explanation");
  });

  it("a hostile category and a hostile stop_reason are allowlisted before the dead-letter event", async () => {
    anthropicCreateSpy.mockResolvedValueOnce({
      ...endTurnResponse(),
      stop_reason: "refusal",
      stop_details: { category: "SENTINEL-category-" + "z".repeat(300) },
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "issue-acme:repo:32", actionClass: "triage.p0p1_issue" }),
      step: makeStep(),
      logger,
    });
    const extra = (deadletterCall()![1] as { extra?: Record<string, unknown> }).extra;
    expect(extra?.category).toBe("unrecognized");
    expect(JSON.stringify(deadletterCall())).not.toContain("SENTINEL");
  });

  it("an unknown stop_reason dead-letters as truncated with the value allowlisted in the error text", async () => {
    anthropicCreateSpy.mockResolvedValueOnce({
      ...endTurnResponse(),
      stop_reason: "SENTINEL-stop-" + "q".repeat(300),
    });
    const { agentOnSpawnRequestedHandler } = await import(
      "@/server/inngest/functions/agent-on-spawn-requested"
    );
    const result = await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: "issue-acme:repo:33", actionClass: "triage.p0p1_issue" }),
      step: makeStep(),
      logger,
    });
    expect(result).toEqual({ acknowledged: false, failureReason: "leader_response_truncated" });
    expect(JSON.stringify(deadletterCall())).not.toContain("SENTINEL");
    expect(JSON.stringify(deadletterCall())).toContain("stop_reason=unknown");
    expect(deadletterTags()).toMatchObject({ stop_reason: "unknown" });
  });
});

describe("retired and unknown action classes fail closed (#14420)", () => {
  it("fails closed with leader_class_disabled for retired security.cve_alert without Anthropic, Octokit, or BYOK calls", async () => {
    const prevDisabled = process.env.LEADER_CLASSES_DISABLED;
    delete process.env.LEADER_CLASSES_DISABLED;
    try {
      const { agentOnSpawnRequestedHandler } = await import(
        "@/server/inngest/functions/agent-on-spawn-requested"
      );
      const step = makeStep();
      const result = await agentOnSpawnRequestedHandler({
        event: makeEvent({
          sourceRef: "cve-GHSA-0000-0000-0001",
          actionClass: "security.cve_alert",
        }),
        step,
        logger,
      });

      expect(result).toEqual({
        acknowledged: false,
        failureReason: "leader_class_disabled",
      });
      expect(updateCalls).toContainEqual(
        expect.objectContaining({
          table: "action_sends",
          patch: expect.objectContaining({ failure_reason: "leader_class_disabled" }),
        }),
      );
      expect(deadletterTags()).toEqual({ reason: "leader_class_disabled" });
      expect(deadletterCall()?.[0]).toMatchObject({
        message: expect.stringContaining(
          "no leader module for class security.cve_alert",
        ),
      });
      expect(step.calls.map((c) => c.name)).not.toContain("turn-1-claude");
      expect(anthropicCreateSpy).not.toHaveBeenCalled();
      expect(createGitHubAppClientSpy).not.toHaveBeenCalled();
      expect(requestSpy).not.toHaveBeenCalled();
      expect(runWithByokLeaseSpy).not.toHaveBeenCalled();
      expect(recordByokUseAndCheckCapSpy).not.toHaveBeenCalled();
    } finally {
      if (prevDisabled === undefined) {
        delete process.env.LEADER_CLASSES_DISABLED;
      } else {
        process.env.LEADER_CLASSES_DISABLED = prevDisabled;
      }
    }
  });

  it.each(["toString", "constructor"])(
    "fails closed with leader_class_disabled on Object.prototype key %s",
    async (protoKey) => {
      const prevDisabled = process.env.LEADER_CLASSES_DISABLED;
      delete process.env.LEADER_CLASSES_DISABLED;
      try {
        const { agentOnSpawnRequestedHandler } = await import(
          "@/server/inngest/functions/agent-on-spawn-requested"
        );
        const step = makeStep();
        const result = await agentOnSpawnRequestedHandler({
          event: makeEvent({
            sourceRef: "pr-acme:repo:1",
            actionClass: protoKey,
          }),
          step,
          logger,
        });

        expect(result).toEqual({
          acknowledged: false,
          failureReason: "leader_class_disabled",
        });
        expect(deadletterTags()).toEqual({ reason: "leader_class_disabled" });
        expect(deadletterCall()?.[0]).toMatchObject({
          message: expect.stringContaining(
            `no leader module for class ${protoKey}`,
          ),
        });
        expect(anthropicCreateSpy).not.toHaveBeenCalled();
        expect(runWithByokLeaseSpy).not.toHaveBeenCalled();
      } finally {
        if (prevDisabled === undefined) {
          delete process.env.LEADER_CLASSES_DISABLED;
        } else {
          process.env.LEADER_CLASSES_DISABLED = prevDisabled;
        }
      }
    },
  );
});

// Every leader tool is a write, and its result carries ids, URLs, SHAs, a ref or the issue's label names: no issue or
// pull-request body (#10194). The mocked responses carry an extra `body`, so passing one through unfiltered fails here.
describe("leader tool results carry no third-party body (#10194)", () => {
  const PR = { actionClass: "engineering.pr_review_pending", sourceRef: "pr-acme:repo:7" };
  const ISSUE = { actionClass: "triage.p0p1_issue", sourceRef: "issue-acme:repo:42" };
  const DRIFT = { actionClass: "knowledge.kb_drift", sourceRef: "issue-acme:repo:42" };
  const repo = { owner: "acme", repo: "repo" };
  const BODY = "CANARY_BODY_7f3a";
  const TOOLS = [
    {
      name: "createComment",
      ...PR,
      route: "POST /repos/{owner}/{repo}/issues/{issue_number}/comments",
      input: { ...repo, issue_number: 7, body: "ok" },
      data: { id: 42, html_url: "u", body: BODY },
      result: { id: 42, html_url: "u" },
    },
    {
      name: "createPullRequestReviewComment",
      ...PR,
      route: "POST /repos/{owner}/{repo}/pulls/{pull_number}/comments",
      input: { ...repo, pull_number: 7, body: "ok", path: "a.ts", line: 1 },
      data: { id: 7, html_url: "u", body: BODY },
      result: { id: 7, html_url: "u" },
    },
    {
      name: "addLabels",
      ...ISSUE,
      route: "POST /repos/{owner}/{repo}/issues/{issue_number}/labels",
      input: { ...repo, issue_number: 42, labels: ["a"] },
      data: [
        { name: "a", body: BODY },
        { name: "b", body: BODY },
      ],
      result: { added: ["a", "b"] },
    },
    {
      name: "createBranch",
      ...DRIFT,
      route: "POST /repos/{owner}/{repo}/git/refs",
      input: { ...repo, branch_name: "soleur/x", sha: "s" },
      data: { ref: "refs/heads/soleur/x", body: BODY },
      result: { ref: "refs/heads/soleur/x" },
    },
    {
      name: "createBlob",
      ...DRIFT,
      route: "POST /repos/{owner}/{repo}/git/blobs",
      input: { ...repo, content: "x" },
      data: { sha: "blob-sha", body: BODY },
      result: { sha: "blob-sha" },
    },
    {
      name: "createCommit",
      ...DRIFT,
      route: "POST /repos/{owner}/{repo}/git/commits",
      input: { ...repo, message: "m", tree: "t" },
      data: { sha: "commit-sha", body: BODY },
      result: { sha: "commit-sha" },
    },
  ];

  /** Runs one tool call through the handler and returns the tool_result in the second model request. */
  async function toolResult(row: (typeof TOOLS)[number]) {
    octokitResponses[row.route] = { data: row.data };
    const responses = [endTurnResponse({ tools: [{ name: row.name, input: row.input }] }), endTurnResponse()];
    const captured: Array<{ messages: Array<{ content: unknown }> }> = [];
    anthropicCreateSpy.mockImplementation(async (params: (typeof captured)[number]) => {
      captured.push(structuredClone(params));
      return responses.shift();
    });
    const { agentOnSpawnRequestedHandler } = await import("@/server/inngest/functions/agent-on-spawn-requested");
    await agentOnSpawnRequestedHandler({
      event: makeEvent({ sourceRef: row.sourceRef, actionClass: row.actionClass }),
      step: makeStep(),
      logger,
    });
    expect(captured).toHaveLength(2);
    const blocks = captured[1]!.messages.at(-1)!.content as Array<{ type: string; content: string; is_error?: boolean }>;
    const results = blocks.filter((b) => b.type === "tool_result");
    expect(results).toHaveLength(1);
    return { payload: JSON.parse(results[0]!.content) as unknown, isError: results[0]!.is_error };
  }

  it("covers every leader tool", () => {
    const names = Object.values(LEADER_PROMPTS).flatMap((prompt) => prompt.tools.map((tool) => tool.name));
    expect(TOOLS.map((row) => row.name).sort()).toEqual([...new Set(names)].sort());
  });

  it.each(TOOLS)("$name: exactly the known fields", async (row) => {
    expect(await toolResult(row)).toEqual({ payload: row.result, isError: false });
  });

  it.each(TOOLS)("$name: a failed call gives the error text and the status only", async (row) => {
    octokitThrowFor = row.route;
    expect(await toolResult(row)).toEqual({ payload: { error: "Bad credentials", status: 401 }, isError: true });
  });
});
