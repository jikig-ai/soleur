// #14980: the pick of a chapter runs on the founder's key, and its cost is in their usage records.
//
// Only the edges are replaced: the Agent SDK, the opening of the lease and the usage records. The router and the environment of
// its child process are the real ones.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import type { ChapterIndex } from "@/server/pdf-text-extract";

const { mockQuery, mockLease, mockPersist, reportSpy } = vi.hoisted(() => ({
  mockQuery: vi.fn(),
  mockLease: vi.fn(),
  mockPersist: vi.fn(),
  reportSpy: vi.fn(),
}));

vi.mock("@anthropic-ai/claude-agent-sdk", async (original) => ({
  ...(await original<typeof import("@anthropic-ai/claude-agent-sdk")>()),
  query: mockQuery,
}));
vi.mock("@/server/byok-resolver", async (original) => ({
  ...(await original<typeof import("@/server/byok-resolver")>()),
  resolveKeyOwnerThenLease: mockLease,
}));
vi.mock("@/server/cost-writer", () => ({ persistTurnCost: mockPersist }));
vi.mock("@/server/observability", async (original) => ({
  ...(await original<typeof import("@/server/observability")>()),
  reportSilentFallback: reportSpy,
}));

import { agentSessionTmpDir } from "@/server/agent-session-tmp";
import { CC_ROUTER_LEADER_ID } from "@/lib/cc-router-id";
import type { AgentCredential } from "@/server/agent-env";
import { ByokLeaseError, MissingByokKeyError } from "@/server/byok-lease";
import { pickChapterOnFounderKey } from "@/server/chapter-pick";
import { UNTRUSTED_PREAMBLES } from "@/server/untrusted-content";
import * as f from "./helpers/chat-turn-frames";

const USER = "11111111-1111-4111-8111-111111111111";
const CONVERSATION = "22222222-2222-4222-8222-222222222222";
const API_KEY: AgentCredential = { value: "founder-credential", scheme: "api_key" };

const outline: ChapterIndex[] = [
  { title: "Introduction", startPage: 1, endPage: 12, depth: 0 },
  { title: "Database design", startPage: 13, endPage: 47, depth: 0 },
];

const USAGE = { input_tokens: 900, output_tokens: 4, cache_read_input_tokens: 7, cache_creation_input_tokens: null };
const resultFrame = (extra: Record<string, unknown> = {}) => ({
  type: "result",
  subtype: "success",
  is_error: false,
  stop_reason: "end_turn",
  total_cost_usd: 0.004,
  usage: USAGE,
  session_id: "s",
  ...extra,
});

function answerWith(frames: readonly unknown[], thrown?: Error): void {
  mockQuery.mockReturnValue({
    async *[Symbol.asyncIterator]() {
      yield* frames;
      if (thrown) throw thrown;
    },
  });
}

/** The lease opens for the founder, with `credential`. */
function leaseWith(credential: AgentCredential, delegationId?: string): void {
  mockLease.mockImplementation(async (_caller: string, _workspace: string, fn: (lease: unknown) => Promise<unknown>) =>
    fn({ getAgentCredential: async () => credential, delegationId, workspaceContextUserId: USER }),
  );
}

const pick = (extra: Partial<Parameters<typeof pickChapterOnFounderKey>[0]> = {}) =>
  pickChapterOnFounderKey({
    userId: USER,
    conversationId: CONVERSATION,
    isOpen: () => true,
    question: "How is the data stored?",
    outline,
    conversationCostState: { totalCostUsd: 0, perConvCap: 5 },
    labelAsData: false,
    timeoutMs: 20_000,
    ...extra,
  });

beforeEach(() => {
  for (const mock of [mockQuery, mockLease, mockPersist, reportSpy]) mock.mockReset();
  leaseWith(API_KEY);
  answerWith([f.answer("2"), resultFrame()]);
});
afterEach(() => {
  vi.unstubAllEnvs();
  vi.useRealTimers();
});

describe("what the routing turn gets (S22)", () => {
  it.each([
    [API_KEY, "ANTHROPIC_API_KEY"],
    [{ value: "founder-credential", scheme: "oauth_token" } as AgentCredential, "CLAUDE_CODE_OAUTH_TOKEN"],
  ])("$scheme: the founder's credential and nothing of the server's", async (credential, variable) => {
    for (const name of ["ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN"]) {
      vi.stubEnv(name, `servers-${name}`);
    }
    vi.stubEnv("MADE_UP_SERVER_SECRET", "servers-secret");
    leaseWith(credential);

    expect(await pick()).toMatchObject({ kind: "selected", chapterIndex: 1 });
    // Both of the resolver's users are the founder: whose key it is, and whose workspace.
    expect(mockLease).toHaveBeenCalledWith(USER, USER, expect.any(Function), expect.anything());

    const { options } = mockQuery.mock.calls[0][0];
    expect(options.env[variable]).toBe("founder-credential");
    expect(JSON.stringify(options.env)).not.toContain("servers-");
    expect(Object.values(options.env).filter((v) => v === "founder-credential")).toHaveLength(1);
    // Its own folder for temporary files, which no other founder can read.
    expect(options.env.CLAUDE_CODE_TMPDIR).toBe(agentSessionTmpDir(USER));
    expect(options).toMatchObject({ persistSession: false, tools: [], settingSources: [] });
  });
});

describe("what the router is told", () => {
  it.each([
    [{}, false, false],
    [{ sentLast: 0, labelAsData: true }, true, true],
  ])("%o reaches its prompt", async (extra, last, label) => {
    await pick(extra);
    const { systemPrompt } = mockQuery.mock.calls[0][0].options;
    expect(systemPrompt.includes("The user asked about this entry last")).toBe(last);
    expect(systemPrompt.includes(UNTRUSTED_PREAMBLES.document_outline)).toBe(label);
  });
});

describe("no pick (S23)", () => {
  it.each([
    [new MissingByokKeyError(USER as never, USER as never), "no key for the pick: MissingByokKeyError"],
    [
      new ByokLeaseError("auth_mode_unresolved" as never, `text about ${USER}`, "unbound" as never),
      "no key for the pick: ByokLeaseError auth_mode_unresolved unbound",
    ],
    [new Error(`something about ${USER}`), "no key for the pick: Error"],
  ])("%#: no query, no row, and the reason holds closed values only", async (error, reason) => {
    mockLease.mockRejectedValue(error);
    expect(await pick()).toEqual({ kind: "router-error", reason, routingCostUsd: 0 });
    expect(mockQuery).not.toHaveBeenCalled();
    expect(mockPersist).not.toHaveBeenCalled();
  });

  it("the conversation was closed while the lease opened: nothing is paid for", async () => {
    expect(await pick({ isOpen: () => false })).toMatchObject({ kind: "router-error", routingCostUsd: 0 });
    expect(mockQuery).not.toHaveBeenCalled();
  });

  it("the time limit covers the opening of the lease, and a lease that opens later starts no query", async () => {
    vi.useFakeTimers();
    let open: () => void = () => {};
    const opened = new Promise<void>((resolve) => (open = resolve));
    mockLease.mockImplementation(async (_c: string, _w: string, fn: (lease: unknown) => Promise<unknown>) => {
      await opened;
      return fn({ getAgentCredential: async () => API_KEY, workspaceContextUserId: USER });
    });
    const picked = pick();
    await vi.advanceTimersByTimeAsync(20_000);
    expect(await picked).toMatchObject({ kind: "router-error", reason: "opening the key took too long" });
    open();
    await vi.advanceTimersByTimeAsync(1);
    expect(mockQuery).not.toHaveBeenCalled();
  });

  it("the time that the lease took is taken off the time for the pick", async () => {
    vi.useFakeTimers();
    mockLease.mockImplementation(async (_c: string, _w: string, fn: (lease: unknown) => Promise<unknown>) => {
      await new Promise((resolve) => setTimeout(resolve, 15_000));
      return fn({ getAgentCredential: async () => API_KEY, workspaceContextUserId: USER });
    });
    let stopped = false;
    mockQuery.mockImplementation(({ options }: { options: { abortController: AbortController } }) => ({
      async *[Symbol.asyncIterator]() {
        await new Promise<void>((resolve) => options.abortController.signal.addEventListener("abort", () => resolve()));
        stopped = true;
      },
    }));
    const picked = pick();
    await vi.advanceTimersByTimeAsync(19_000);
    expect(mockQuery).toHaveBeenCalledTimes(1);
    expect(stopped).toBe(false);
    await vi.advanceTimersByTimeAsync(1_001);
    expect(stopped).toBe(true);
    expect(await picked).toMatchObject({ kind: "router-error" });
  });
});

it("a pick that does not stop is not waited for, because later messages wait for this one; its cost is booked when it comes", async () => {
  vi.useFakeTimers();
  let stop!: () => void;
  const stopped = new Promise<void>((resolve) => (stop = resolve));
  mockQuery.mockImplementation(() => ({
    async *[Symbol.asyncIterator]() {
      await stopped;
      yield* [f.answer("2"), resultFrame()];
    },
  }));
  let result: unknown;
  void pick().then((r) => (result = r));
  await vi.advanceTimersByTimeAsync(27_900);
  expect(result).toBeUndefined();
  await vi.advanceTimersByTimeAsync(200);
  expect(result).toEqual({ kind: "router-error", reason: "the pick did not stop", routingCostUsd: 0 });
  expect(mockPersist).not.toHaveBeenCalled();
  stop();
  await vi.advanceTimersByTimeAsync(1);
  expect(mockPersist).toHaveBeenCalledTimes(1);
});

describe("the usage record (S24)", () => {
  const row = (totalCostUsd: number, delegation?: unknown) => [
    USER,
    CONVERSATION,
    CC_ROUTER_LEADER_ID,
    USER,
    { totalCostUsd, usage: { ...USAGE, cache_creation_input_tokens: 0 } },
    { source: "chapter-pick", model: expect.any(String) },
    delegation,
  ];

  it.each([
    ["picked", [f.answer("2"), resultFrame()], {}, "selected"],
    ["unclear", [f.answer("AMBIGUOUS"), resultFrame()], {}, "ambiguous"],
    ["empty", [resultFrame()], {}, "router-error"],
    ["cap reached", [f.answer("2"), resultFrame()], { conversationCostState: { totalCostUsd: 5, perConvCap: 5 } }, "cost-cap-hit"],
    ["refused", [f.refusalNotice(), { ...f.refusedResult(), total_cost_usd: 0.004, usage: USAGE }], {}, "router-error"],
  ] as const)("%s: one row", async (_name, frames, extra, kind) => {
    answerWith(frames);
    expect((await pick(extra)).kind).toBe(kind);
    expect(mockPersist.mock.calls).toEqual([row(0.004)]);
  });

  it("carries the delegation of its own lease", async () => {
    leaseWith(API_KEY, "delegation-1");
    await pick();
    expect(mockPersist.mock.calls).toEqual([row(0.004, { delegationId: "delegation-1", callerUserId: USER })]);
  });

  it("no row without a result", async () => {
    answerWith([f.answer("2")], new Error("socket hang up"));
    expect(await pick()).toMatchObject({ kind: "router-error", reason: "threw: Error" });
    expect(mockPersist).not.toHaveBeenCalled();
  });

  it("a result without a cost is booked as `no price known`", async () => {
    answerWith([f.answer("2"), resultFrame({ total_cost_usd: undefined })]);
    expect(await pick()).toMatchObject({ kind: "selected", routingCostUsd: 0 });
    expect(mockPersist.mock.calls).toEqual([row(Number.NaN)]);
  });

  it("an error from the API is reported with the founder and the conversation", async () => {
    answerWith([], new Error("upstream 500"));
    expect(await pick()).toMatchObject({ kind: "router-error" });
    expect(reportSpy.mock.calls.map(([, { op, extra }]) => [op, extra])).toEqual([
      ["selectChapter", expect.objectContaining({ userId: USER, conversationId: CONVERSATION })],
    ]);
  });

  it("a booking that throws is reported and does not lose the pick", async () => {
    mockPersist.mockImplementation(() => {
      throw new Error("no database");
    });
    expect(await pick()).toMatchObject({ kind: "selected", chapterIndex: 1 });
    expect(reportSpy).toHaveBeenCalledTimes(1);
    expect(reportSpy.mock.calls[0][1]).toMatchObject({ feature: "chapter-pick", op: "persistTurnCost" });
  });
});
