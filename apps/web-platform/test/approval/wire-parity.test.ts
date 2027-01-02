/**
 * #4672: the client-safe wire vocabularies (lib/approval-wire.ts) must equal the server's. This test imports the
 * server modules (client code must not) and derives the expected sets from `APPROVAL_STATUSES` (service.ts) and
 * `DECIDE_OUTCOMES` (decide.ts); the zod schemas must accept exactly those values and nothing else.
 */
import { describe, expect, test } from "vitest";
import {
  APPROVAL_WIRE_DECIDE_OUTCOMES,
  APPROVAL_WIRE_STATUSES,
  APPROVAL_WIRE_MERGE_TOOL,
  APPROVAL_WIRE_VEND_TOOL,
  isApprovalDecideOutcomeWire,
  isApprovalWireStatus,
} from "@/lib/approval-wire";
import { CREDENTIAL_VEND_TOOL, MERGE_PULL_REQUEST_TOOL } from "@/server/approval/tools";
import { approvalRequestFrame } from "@/server/approval/card-frame";
import { APPROVAL_STATUSES } from "@/server/approval/service";
import { DECIDE_OUTCOMES } from "@/server/approval/decide";
import { parseWSMessage } from "@/lib/ws-zod-schemas";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { renderApprovalView } from "@/server/approval/render";
import { VEND_CARD_COPY } from "@/lib/approval-copy";
import { SAMPLES } from "./fixtures";
import { restVend } from "../helpers/vend-rest-fixture";

const ID = "00000000-0000-4000-8000-000000000006";
const sorted = (a: readonly string[]) => [...a].sort();

describe("approval wire vocabularies equal the server's", () => {
  test("statuses", () => {
    expect(sorted(APPROVAL_WIRE_STATUSES)).toEqual(sorted(APPROVAL_STATUSES));
  });

  test("decide outcomes (9 values, including revoked, already_decided, stale and broker_off)", () => {
    // #11637 PR-3b2 (CTO R8): `broker_off` is the server's answer to a vend approve refused before the RPC (thrown
    // ApprovalBrokerOffError), so it is a wire outcome only: never in DECIDE_OUTCOMES, never an RPC outcome.
    expect(sorted(APPROVAL_WIRE_DECIDE_OUTCOMES)).toEqual(sorted([...DECIDE_OUTCOMES, "broker_off"]));
    expect(DECIDE_OUTCOMES as readonly string[]).not.toContain("broker_off");
    expect(APPROVAL_WIRE_DECIDE_OUTCOMES).toHaveLength(9);
    expect(APPROVAL_WIRE_DECIDE_OUTCOMES).toContain("broker_off");
    expect(APPROVAL_WIRE_DECIDE_OUTCOMES).toContain("stale");
    expect(APPROVAL_WIRE_DECIDE_OUTCOMES).toContain("revoked");
    expect(APPROVAL_WIRE_DECIDE_OUTCOMES).toContain("already_decided");
  });

  test("the guards accept exactly the tuples", () => {
    for (const v of APPROVAL_WIRE_STATUSES) expect(isApprovalWireStatus(v)).toBe(true);
    for (const v of APPROVAL_WIRE_DECIDE_OUTCOMES) expect(isApprovalDecideOutcomeWire(v)).toBe(true);
    for (const v of ["nope", "", null, undefined, 1, "Decided"]) {
      expect(isApprovalWireStatus(v)).toBe(false);
      expect(isApprovalDecideOutcomeWire(v)).toBe(false);
    }
  });

  test("the approval_status zod schema accepts every server status and outcome and rejects others", () => {
    const frame = (status: string, outcome?: string) => ({ type: "approval_status", approvalId: ID, conversationId: "c", status, ...(outcome ? { outcome } : {}) });
    for (const st of APPROVAL_STATUSES) expect(parseWSMessage(frame(st)).ok, st).toBe(true);
    for (const o of DECIDE_OUTCOMES) expect(parseWSMessage(frame("rejected", o)).ok, o).toBe(true);
    expect(parseWSMessage(frame("pending", "broker_off")).ok).toBe(true);
    expect(parseWSMessage(frame("maybe")).ok).toBe(false);
    expect(parseWSMessage(frame("rejected", "deleted")).ok).toBe(false);
  });
});

describe("the card view carries its own noun", () => {
  test("for every gated tool the view's noun is a non-empty single line (the single-use line may name only what is bound)", () => {
    for (const tool of Object.keys(SAMPLES)) {
      const v = renderApprovalView(canonicalizeAction(tool, SAMPLES[tool].input, SAMPLES[tool].server));
      expect(v.noun.length, tool).toBeGreaterThan(0);
      expect(v.noun, tool).not.toMatch(/[\r\n]/);
      expect(v.singleUse.length, tool).toBeGreaterThan(0);
    }
  });
});

describe("approval_request wire: withheld view and requester label (#9601)", () => {
  const frame = (over: Record<string, unknown> = {}) => {
    const s = SAMPLES["mcp__soleur_platform__email_send"];
    return {
      type: "approval_request",
      approvalId: ID,
      conversationId: "c",
      toolName: "mcp__soleur_platform__email_send",
      view: renderApprovalView(canonicalizeAction("mcp__soleur_platform__email_send", s.input, s.server)),
      status: "pending",
      expiresAt: "2030-01-01T00:00:00.000Z",
      requestCount: 1,
      viewerRole: "owner",
      ...over,
    };
  };

  test("a null view is accepted (the only representation of 'withheld from this viewer')", () => {
    expect(parseWSMessage(frame({ view: null, toolName: "redacted", viewerRole: "member" })).ok).toBe(true);
  });

  test("a missing view is still rejected", () => {
    const { view: _v, ...without } = frame();
    expect(parseWSMessage(without).ok).toBe(false);
  });

  test("a requester label is accepted; an empty or over-320-character one is not", () => {
    expect(parseWSMessage(frame({ requester: "jane@example.com" })).ok).toBe(true);
    expect(parseWSMessage(frame({ requester: "you" })).ok).toBe(true);
    expect(parseWSMessage(frame({ requester: "a".repeat(320) })).ok).toBe(true);
    expect(parseWSMessage(frame({ requester: "" })).ok).toBe(false);
    expect(parseWSMessage(frame({ requester: "a".repeat(321) })).ok).toBe(false);
    expect(parseWSMessage(frame({ requester: 7 })).ok).toBe(false);
  });

  test("the object stays strict: an unknown key next to a null view is still rejected", () => {
    expect(parseWSMessage(frame({ view: null, requesterEmail: "jane@example.com" })).ok).toBe(false);
  });

  test("the requester is a message-level field: ApprovalView (the hashed action's rendering) has no requester key", () => {
    for (const tool of Object.keys(SAMPLES)) {
      const v = renderApprovalView(canonicalizeAction(tool, SAMPLES[tool].input, SAMPLES[tool].server));
      expect(Object.keys(v), tool).not.toContain("requester");
    }
  });
});

// #11637 PR-3a (CTO F15, AC-A24), #14893: a credential vend or merge card carries the row's action_sha256, which the card echoes on
// approve (never recomputed); any other tool-call card carries none.
describe("approval_request wire: actionSha256 exactly for the vend and the merge name", () => {
  const HASH = "c".repeat(64);
  const base = (over: Record<string, unknown> = {}) => ({
    type: "approval_request",
    approvalId: ID,
    conversationId: "c",
    toolName: "mcp__soleur_platform__email_send",
    view: null,
    status: "pending",
    expiresAt: "2030-01-01T00:00:00.000Z",
    requestCount: 1,
    viewerRole: "owner",
    ...over,
  });

  const HASHED = [CREDENTIAL_VEND_TOOL, MERGE_PULL_REQUEST_TOOL];

  test("the client-safe names equal the server's", () => {
    expect([APPROVAL_WIRE_VEND_TOOL, APPROVAL_WIRE_MERGE_TOOL]).toEqual(HASHED);
  });

  test.each(HASHED)("%s: a frame without actionSha256 is refused; with it, accepted", (toolName) => {
    expect(parseWSMessage(base({ toolName })).ok).toBe(false);
    expect(parseWSMessage(base({ toolName, actionSha256: HASH })).ok).toBe(true);
  });

  test("any other frame carrying actionSha256 is refused, also when redacted", () => {
    expect(parseWSMessage(base({ actionSha256: HASH })).ok).toBe(false);
    expect(parseWSMessage(base({ toolName: "redacted", viewerRole: "member", actionSha256: HASH })).ok).toBe(false);
    expect(parseWSMessage(base()).ok).toBe(true);
  });

  test("a malformed actionSha256 is refused", () => {
    for (const bad of ["C".repeat(64), "c".repeat(63), "", 7]) {
      expect(parseWSMessage(base({ toolName: CREDENTIAL_VEND_TOOL, actionSha256: bad })).ok).toBe(false);
    }
  });

  test("the shared frame builder adds the row's hash for a vend and a merge row only, and every frame it builds parses", () => {
    const common = {
      approvalId: ID,
      conversationId: "c",
      actionSha256: HASH,
      view: null,
      status: "pending" as const,
      expiresAt: "2030-01-01T00:00:00.000Z",
      requestCount: 1,
      viewerRole: "owner" as const,
    };
    for (const toolName of HASHED) {
      const f = approvalRequestFrame({ ...common, toolName });
      expect(f.actionSha256).toBe(HASH);
      expect(parseWSMessage(f).ok).toBe(true);
    }
    for (const toolName of ["mcp__soleur_platform__email_send", "redacted"]) {
      const f = approvalRequestFrame({ ...common, toolName });
      expect("actionSha256" in f).toBe(false);
      expect(parseWSMessage(f).ok).toBe(true);
    }
  });
});

// #14893: the merge card's view is a server render too.
describe("approval_request wire: the merge view", () => {
  const sample = SAMPLES[MERGE_PULL_REQUEST_TOOL];
  const view = renderApprovalView(canonicalizeAction(MERGE_PULL_REQUEST_TOOL, sample.input, sample.server));
  const parse = (merge: unknown) =>
    parseWSMessage(
      approvalRequestFrame({
        approvalId: ID,
        conversationId: "c",
        toolName: MERGE_PULL_REQUEST_TOOL,
        actionSha256: "ab".repeat(32),
        view: { ...view, merge } as never,
        status: "pending",
        expiresAt: "2030-01-01T00:00:00.000Z",
        requestCount: 1,
        viewerRole: "owner",
      }),
    ).ok;

  test("the server's view is accepted, and an unknown key in it is not", () => {
    expect(parse(view.merge)).toBe(true);
    expect(parse({ ...view.merge, title: "text of the agent" })).toBe(false);
  });

  test("a link may only lead to GitHub", () => {
    for (const bad of ["https://evil.example/pull/1", "https://github.com.evil.example/x", "https://github.com@evil.example/x", "javascript:alert(1)", "http://github.com/a/b"]) {
      expect(parse({ ...view.merge, pullUrl: bad }), bad).toBe(false);
      expect(parse({ ...view.merge, filesUrl: bad }), bad).toBe(false);
    }
  });

  test("the result of a merge travels on approval_status, in closed words", () => {
    const status = (mergeResult: unknown) => parseWSMessage({ type: "approval_status", approvalId: ID, conversationId: "c", status: "consumed", mergeResult }).ok;
    const at = "2030-01-01T00:00:00.000Z";
    for (const result of ["merged", "not_merged_github", "not_merged_soleur", "unknown"]) expect(status({ result, at })).toBe(true);
    expect([status({ result: "merged" }), status({ result: "done", at }), status({ result: "merged", at: "now" }), status({ result: "merged", at, url: "x" })]).toEqual([
      false,
      false,
      false,
      false,
    ]);
  });
});

// #11637 PR-3a: the vend card's view is a server render; the client schema accepts exactly that shape.
describe("approval_request wire: the credential vend view", () => {
  const vendFrame = (view: unknown) =>
    approvalRequestFrame({
      approvalId: ID,
      conversationId: "c",
      toolName: CREDENTIAL_VEND_TOOL,
      actionSha256: "ab".repeat(32),
      view: view as never,
      status: "pending",
      expiresAt: "2030-01-01T00:00:00.000Z",
      requestCount: 1,
      viewerRole: "owner",
      agentWaiting: false,
    });
  const push = renderApprovalView(
    canonicalizeVendAction("git-push", "github.com", {
      repository: "o/r",
      updates: [
        { ref: "refs/heads/main", old: "a".repeat(40), new: "b".repeat(40), fast_forward: "unknown" },
        { ref: "refs/heads/old", old: "a".repeat(40), new: "0".repeat(40) },
      ],
      capabilities: ["report-status"],
      push_options: ["ci.skip"],
    }),
  );
  const rest = renderApprovalView(
    canonicalizeVendAction("rest", "api.github.com", restVend({ repository: "o/r" }).fields),
  );

  test("a git-push and a REST vend view parse", () => {
    expect(parseWSMessage(vendFrame(push)).ok).toBe(true);
    expect(parseWSMessage(vendFrame(rest)).ok).toBe(true);
  });

  test("the vend view stays strict: an unknown key inside it is rejected", () => {
    expect(parseWSMessage(vendFrame({ ...push, vend: { ...push.vend, extra: 1 } })).ok).toBe(false);
  });

  // #13872: the content of a REST write, `vend.body`.
  const pr = renderApprovalView(
    canonicalizeVendAction("rest", "api.github.com", restVend({ endpoint: "pull-request", repository: "o/r", bodyText: '{"title":"T","head":"u:h","base":"b","draft":true,"body":"x\\ny"}' }).fields),
  );
  const withBody = (body: unknown) => vendFrame({ ...pr, vend: { ...pr.vend, body } });

  test("a text at the 64 KiB cap crosses the wire whole", () => {
    const long = `${"x".repeat(65_536 - '{"body":""}'.length - 4)} end`;
    const view = renderApprovalView(canonicalizeVendAction("rest", "api.github.com", restVend({ repository: "o/r", bodyText: JSON.stringify({ body: long }) }).fields));
    const parsed = parseWSMessage(JSON.parse(JSON.stringify(vendFrame(view))));
    const entry = parsed.ok ? (parsed.msg as unknown as { view: typeof view }).view.vend?.body?.entries[0] : undefined;
    expect(entry?.text === long).toBe(true); // a boolean: a failure must not print 64 KiB
  });

  test("a REST view carries its content and the client receives it unchanged; a push view has no such key", () => {
    const parsed = parseWSMessage(JSON.parse(JSON.stringify(vendFrame(pr))));
    expect(parsed.ok).toBe(true);
    expect(parsed.ok && (parsed.msg as { view: unknown }).view).toEqual(pr);
    expect(pr.vend?.body).toEqual({
      endpoint: "pull-request",
      entries: [
        { kind: "line", label: "Title", text: "T", helper: null },
        { kind: "line", label: "From branch", text: "u:h", helper: VEND_CARD_COPY.bodyBlock.headOwner },
        { kind: "line", label: "Into branch", text: "b", helper: null },
        { kind: "line", label: "Draft", text: "Yes", helper: null },
        { kind: "note", label: "Let maintainers edit", text: VEND_CARD_COPY.bodyBlock.notSet },
        { kind: "box", label: "Description", text: "x\ny", helper: VEND_CARD_COPY.bodyBlock.size(2, 3) },
      ],
    });
    expect(push.vend).not.toHaveProperty("body");
  });

  test("the content is strict: its keys, its kinds and at least one entry", () => {
    const entry = { kind: "line", label: "Title", text: "T", helper: null };
    expect(parseWSMessage(withBody({ endpoint: "issue-comment", entries: [entry] })).ok).toBe(true);
    for (const body of [
      { endpoint: "issue-comment", entries: [] },
      { endpoint: "gist", entries: [entry] },
      { endpoint: "issue-comment", entries: [entry], extra: 1 },
      { endpoint: "issue-comment", entries: [{ ...entry, extra: 1 }] },
      { endpoint: "issue-comment", entries: [{ ...entry, kind: "html" }] },
      { endpoint: "issue-comment", entries: [{ ...entry, kind: "box" }] }, // a box always has its size line
      { endpoint: "issue-comment", entries: [{ ...entry, kind: "note" }] }, // a note has no helper
      null,
    ]) {
      expect(parseWSMessage(withBody(body)).ok, JSON.stringify(body)).toBe(false);
    }
  });

  // T12: a schema refusal would drop the whole card; the card itself hides Approve instead.
  test("a REST view without content still parses", () => {
    const { body: _body, ...vend } = pr.vend as NonNullable<typeof pr.vend>;
    expect(parseWSMessage(vendFrame({ ...pr, vend })).ok).toBe(true);
  });

  test("the content is not copied into the plain field list", () => {
    expect(JSON.stringify(pr.fields)).not.toContain("u:h");
  });
});
