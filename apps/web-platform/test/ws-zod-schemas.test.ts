import { describe, test, expect } from "vitest";
import {
  parseWSMessage,
  wsMessageTypeLiterals,
  wsMessageSchema,
  interactivePromptPayloadSchema,
  interactivePromptResponseSchema,
} from "@/lib/ws-zod-schemas";

// Schema-level tests for the Stage 3 WS protocol (#2885). These tests run
// independently of the WS plumbing so a schema/union drift surfaces before
// `ws-client.ts:onmessage` is wired up.
//
// The bidirectional `_SchemaCovers` compile-time assertion in
// `lib/ws-zod-schemas.ts` is the load-bearing drift gate; these runtime tests
// pin a representative round-trip per variant and a representative rejection
// per failure shape.

describe("wsMessageSchema: existing variants round-trip", () => {
  test("session_started succeeds", () => {
    const r = parseWSMessage({ type: "session_started", conversationId: "c-1" });
    expect(r.ok).toBe(true);
    if (r.ok) expect(r.msg.type).toBe("session_started");
  });

  test("stream succeeds", () => {
    const r = parseWSMessage({
      type: "stream",
      content: "hi",
      partial: true,
      leaderId: "cmo",
    });
    expect(r.ok).toBe(true);
  });

  test("complete answer snapshots round-trip and reject invalid markers", () => {
    const frame = { type: "stream", content: "Complete synthetic answer", partial: true, leaderId: "cc_router", answerSnapshot: true };
    const result = parseWSMessage(frame);
    expect(result.ok).toBe(true);
    if (result.ok) expect(result.msg).toEqual(frame);
    expect(parseWSMessage({ ...frame, answerSnapshot: "true" }).ok).toBe(false);
  });

  test("auth_ok succeeds (no payload fields)", () => {
    const r = parseWSMessage({ type: "auth_ok" });
    expect(r.ok).toBe(true);
  });
});

describe("wsMessageSchema: autonomous consent + posture frames (P1)", () => {
  test("autonomous_disclosure round-trips", () => {
    const r = parseWSMessage({
      type: "autonomous_disclosure",
      gateId: "g-1",
      existingWorkspace: false,
    });
    expect(r.ok).toBe(true);
  });

  test("autonomous_disclosure_response round-trips", () => {
    const r = parseWSMessage({
      type: "autonomous_disclosure_response",
      gateId: "g-1",
      selection: "Got it",
    });
    expect(r.ok).toBe(true);
  });

  test("autonomous_posture round-trips (server truth for the chip)", () => {
    const on = parseWSMessage({ type: "autonomous_posture", autonomous: true });
    expect(on.ok).toBe(true);
    const off = parseWSMessage({
      type: "autonomous_posture",
      autonomous: false,
    });
    expect(off.ok).toBe(true);
  });

  test("autonomous_posture rejects a missing autonomous field (strictObject)", () => {
    const r = parseWSMessage({ type: "autonomous_posture" });
    expect(r.ok).toBe(false);
  });

  test("autonomous_posture rejects a forged userId (strictObject — TR4)", () => {
    const r = parseWSMessage({
      type: "autonomous_posture",
      autonomous: true,
      userId: "attacker",
    });
    expect(r.ok).toBe(false);
  });
});

describe("wsMessageSchema: new Stage 3 variants round-trip", () => {
  test("subagent_spawn succeeds", () => {
    const r = parseWSMessage({
      type: "subagent_spawn",
      parentId: "p-1",
      leaderId: "cmo",
      spawnId: "s-1",
    });
    expect(r.ok).toBe(true);
  });

  test("subagent_complete succeeds", () => {
    const r = parseWSMessage({
      type: "subagent_complete",
      spawnId: "s-1",
      status: "success",
    });
    expect(r.ok).toBe(true);
  });

  test("workflow_started succeeds", () => {
    const r = parseWSMessage({
      type: "workflow_started",
      workflow: "brainstorm",
      conversationId: "c-1",
    });
    expect(r.ok).toBe(true);
  });

  test("workflow_ended succeeds with summary", () => {
    const r = parseWSMessage({
      type: "workflow_ended",
      workflow: "plan",
      status: "completed",
      summary: "Plan ready.",
    });
    expect(r.ok).toBe(true);
  });

  test("workflow_ended succeeds without summary", () => {
    const r = parseWSMessage({
      type: "workflow_ended",
      workflow: "plan",
      status: "user_aborted",
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt: ask_user kind succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "ask_user",
      payload: { question: "Q?", options: ["a", "b"], multiSelect: false },
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt: diff kind succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-2",
      conversationId: "c-1",
      kind: "diff",
      payload: { path: "/foo", additions: 3, deletions: 1 },
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt: todo_write kind succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-3",
      conversationId: "c-1",
      kind: "todo_write",
      payload: {
        items: [
          { id: "1", content: "do thing", status: "pending" },
          { id: "2", content: "next", status: "in_progress" },
        ],
      },
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt_response: ask_user with string succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "ask_user",
      response: "a",
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt_response: ask_user with array succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "ask_user",
      response: ["a", "b"],
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt_response: plan_preview accept succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "plan_preview",
      response: "accept",
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt_response: bash_approval deny succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "bash_approval",
      response: "deny",
    });
    expect(r.ok).toBe(true);
  });

  test("interactive_prompt_response: diff ack succeeds", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "diff",
      response: "ack",
    });
    expect(r.ok).toBe(true);
  });
});

describe("wsMessageSchema: c4_diagram_saved (#8739)", () => {
  test("a valid frame round-trips", () => {
    const r = parseWSMessage({
      type: "c4_diagram_saved",
      dirPath: "engineering/architecture/diagrams",
      rerendered: true,
    });
    expect(r.ok).toBe(true);
    if (r.ok && r.msg.type === "c4_diagram_saved") {
      expect(r.msg.dirPath).toBe("engineering/architecture/diagrams");
      expect(r.msg.rerendered).toBe(true);
    }
  });

  test("diagnostic is optional and nullable", () => {
    for (const diagnostic of [undefined, null, "superseded by a newer save"]) {
      const r = parseWSMessage({
        type: "c4_diagram_saved",
        dirPath: "engineering/architecture/diagrams",
        rerendered: false,
        diagnostic,
      });
      expect(r.ok).toBe(true);
    }
  });

  test("missing dirPath rejects", () => {
    const r = parseWSMessage({ type: "c4_diagram_saved", rerendered: true });
    expect(r.ok).toBe(false);
  });

  test("non-boolean rerendered rejects", () => {
    const r = parseWSMessage({
      type: "c4_diagram_saved",
      dirPath: "engineering/architecture/diagrams",
      rerendered: "yes",
    });
    expect(r.ok).toBe(false);
  });

  test("unknown extra keys reject (strictObject)", () => {
    const r = parseWSMessage({
      type: "c4_diagram_saved",
      dirPath: "engineering/architecture/diagrams",
      rerendered: true,
      extra: 1,
    });
    expect(r.ok).toBe(false);
  });
});

describe("wsMessageSchema: rejection cases", () => {
  test("missing type rejects", () => {
    const r = parseWSMessage({ conversationId: "c-1" });
    expect(r.ok).toBe(false);
  });

  test("unknown type rejects", () => {
    const r = parseWSMessage({ type: "made_up", whatever: 1 });
    expect(r.ok).toBe(false);
  });

  test("interactive_prompt without kind rejects", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      payload: { foo: "bar" },
    });
    expect(r.ok).toBe(false);
  });

  test("interactive_prompt with malformed payload rejects (diff: additions wrong type)", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "diff",
      payload: { path: "/foo", additions: "not-a-number", deletions: 1 },
    });
    expect(r.ok).toBe(false);
  });

  test("workflow_ended with unknown status rejects", () => {
    const r = parseWSMessage({
      type: "workflow_ended",
      workflow: "plan",
      status: "made_up_status",
    });
    expect(r.ok).toBe(false);
  });

  test("workflow_started with unknown workflow name rejects", () => {
    const r = parseWSMessage({
      type: "workflow_started",
      workflow: "made_up",
      conversationId: "c-1",
    });
    expect(r.ok).toBe(false);
  });

  test("subagent_complete with unknown status rejects", () => {
    const r = parseWSMessage({
      type: "subagent_complete",
      spawnId: "s-1",
      status: "rotated",
    });
    expect(r.ok).toBe(false);
  });
});

describe("interactivePromptPayloadSchema (standalone)", () => {
  test("rejects unknown kind", () => {
    const r = interactivePromptPayloadSchema.safeParse({
      kind: "totally_new",
      payload: {},
    });
    expect(r.success).toBe(false);
  });

  test("ask_user payload requires multiSelect", () => {
    const r = interactivePromptPayloadSchema.safeParse({
      kind: "ask_user",
      payload: { question: "Q?", options: ["a"] },
    });
    expect(r.success).toBe(false);
  });
});

describe("interactivePromptResponseSchema (standalone)", () => {
  test("ack-only kinds reject string responses", () => {
    const r = interactivePromptResponseSchema.safeParse({
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "todo_write",
      response: "accept",
    });
    expect(r.success).toBe(false);
  });

  test("plan_preview rejects ack", () => {
    const r = interactivePromptResponseSchema.safeParse({
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "plan_preview",
      response: "ack",
    });
    expect(r.success).toBe(false);
  });
});

describe("wsMessageSchema: schema export shape", () => {
  test("wsMessageSchema is a Zod schema", () => {
    expect(wsMessageSchema).toBeDefined();
    expect(typeof wsMessageSchema.safeParse).toBe("function");
  });
});

describe("wsMessageSchema: strict-mode rejects unknown fields (CWE-201 defense)", () => {
  test("session_started rejects an extra unknown field", () => {
    const r = parseWSMessage({
      type: "session_started",
      conversationId: "c-1",
      sneakyExtraField: "this should not pass",
    });
    expect(r.ok).toBe(false);
  });

  test("subagent_spawn rejects an extra field", () => {
    const r = parseWSMessage({
      type: "subagent_spawn",
      parentId: "p-1",
      leaderId: "cmo",
      spawnId: "s-1",
      extra: 1,
    });
    expect(r.ok).toBe(false);
  });

  test("interactive_prompt rejects an extra field", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "ask_user",
      payload: { question: "Q?", options: ["a"], multiSelect: false },
      extra: "leak",
    });
    expect(r.ok).toBe(false);
  });

  test("interactive_prompt_response rejects an extra field", () => {
    const r = parseWSMessage({
      type: "interactive_prompt_response",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "ask_user",
      response: "x",
      extra: "leak",
    });
    expect(r.ok).toBe(false);
  });
});

describe("wsMessageSchema: ID validation (length 1+)", () => {
  test("empty promptId rejects", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "",
      conversationId: "c-1",
      kind: "ask_user",
      payload: { question: "Q?", options: ["a"], multiSelect: false },
    });
    expect(r.ok).toBe(false);
  });

  test("empty conversationId rejects", () => {
    const r = parseWSMessage({
      type: "workflow_started",
      workflow: "brainstorm",
      conversationId: "",
    });
    expect(r.ok).toBe(false);
  });

  test("empty spawnId rejects", () => {
    const r = parseWSMessage({
      type: "subagent_complete",
      spawnId: "",
      status: "success",
    });
    expect(r.ok).toBe(false);
  });
});

describe("wsMessageSchema: bash_approval payload size caps (CWE-400)", () => {
  test("rejects command longer than 16384 chars", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "bash_approval",
      payload: { command: "x".repeat(16_385), cwd: "/", gated: false },
    });
    expect(r.ok).toBe(false);
  });

  test("rejects cwd longer than 4096 chars", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "bash_approval",
      payload: { command: "ls", cwd: "/" + "a".repeat(4_096), gated: false },
    });
    expect(r.ok).toBe(false);
  });

  test("accepts command at the 16384 boundary", () => {
    const r = parseWSMessage({
      type: "interactive_prompt",
      promptId: "pr-1",
      conversationId: "c-1",
      kind: "bash_approval",
      payload: { command: "x".repeat(16_384), cwd: "/", gated: false },
    });
    expect(r.ok).toBe(true);
  });
});

describe("approval frames (#4672)", () => {
  const ID = "00000000-0000-4000-8000-000000000006";
  const view = {
    tool: "mcp__soleur_platform__email_send",
    title: "t",
    verbPhrase: "v",
    fields: [{ label: "To", value: "maria@example.test", kind: "text" }],
    consequence: "c",
    singleUse: "s",
    noun: "email",
    approveLabel: "Approve",
    denyLabel: "Deny",
    danger: false,
  };
  const request = {
    type: "approval_request",
    approvalId: ID,
    conversationId: "c",
    toolName: view.tool,
    view,
    status: "pending",
    expiresAt: "2030-01-01T00:00:00.000Z",
    requestCount: 1,
    viewerRole: "owner",
  };

  test("approval_request round-trips and rejects forged or unknown fields", () => {
    expect(parseWSMessage(request).ok).toBe(true);
    expect(parseWSMessage({ ...request, options: ["Approve"] }).ok).toBe(false);
    expect(parseWSMessage({ ...request, status: "consumed" }).ok).toBe(false); // only live statuses are cards
    expect(parseWSMessage({ ...request, view: { ...view, approveLabel: "Approve all" } }).ok).toBe(false);
    expect(parseWSMessage({ ...request, view: { ...view, extra: 1 } }).ok).toBe(false);
  });

  test("approval_request round-trips with a null view (withheld) and with a valid requester label (#9601)", () => {
    const redacted = { ...request, toolName: "redacted", view: null, viewerRole: "member" };
    const parsed = parseWSMessage(redacted);
    expect(parsed.ok).toBe(true);
    expect(parseWSMessage({ ...request, requester: "you" }).ok).toBe(true);
    const withLabel = parseWSMessage({ ...request, requester: "jane@example.com" });
    expect(withLabel.ok).toBe(true);
    // The forged-field rejection keeps working next to the new keys.
    expect(parseWSMessage({ ...redacted, options: ["Approve"] }).ok).toBe(false);
    expect(parseWSMessage({ ...request, requester: "" }).ok).toBe(false);
  });

  test("the requester label is capped at exactly 320 characters on the wire: 320 accepted, 321 rejected (literal numbers)", () => {
    expect(parseWSMessage({ ...request, requester: "a".repeat(320) }).ok).toBe(true);
    expect(parseWSMessage({ ...request, requester: "a".repeat(321) }).ok).toBe(false);
    expect(parseWSMessage({ ...request, requester: "a" }).ok).toBe(true);
  });

  test("the card view carries a non-empty noun (the client never parses a display sentence)", () => {
    const { noun: _n, ...withoutNoun } = view;
    expect(parseWSMessage({ ...request, view: withoutNoun }).ok).toBe(false);
    expect(parseWSMessage({ ...request, view: { ...view, noun: "" } }).ok).toBe(false);
  });

  test("approval_status round-trips; outcome is a closed enum", () => {
    const st = { type: "approval_status", approvalId: ID, conversationId: "c", status: "approved" };
    expect(parseWSMessage(st).ok).toBe(true);
    expect(parseWSMessage({ ...st, outcome: "conflict" }).ok).toBe(true);
    for (const outcome of ["decided", "unchanged", "already_decided", "conflict", "revoked", "expired", "closed"]) {
      expect(parseWSMessage({ ...st, status: "rejected", outcome }).ok, outcome).toBe(true);
    }
    expect(parseWSMessage({ ...st, outcome: "whatever" }).ok).toBe(false);
    expect(parseWSMessage({ ...st, status: "maybe" }).ok).toBe(false);
  });

  test.each(["agentWaitUnknown", "expiredAfterApproval"])("%s is set in the browser only: a frame that carries it is refused (#14596)", (field) => {
    const st = { type: "approval_status", approvalId: ID, conversationId: "c", status: "expired" };
    expect(parseWSMessage(st).ok).toBe(true);
    expect(parseWSMessage({ ...st, [field]: true }).ok).toBe(false);
  });

  test("agentWaiting is an optional boolean on both server frames", () => {
    expect(parseWSMessage({ ...request, agentWaiting: true }).ok).toBe(true);
    expect(parseWSMessage({ ...request, agentWaiting: "yes" }).ok).toBe(false);
    const st = { type: "approval_status", approvalId: ID, conversationId: "c", status: "pending" };
    expect(parseWSMessage({ ...st, agentWaiting: false }).ok).toBe(true);
    expect(parseWSMessage({ ...st, agentWaiting: 0 }).ok).toBe(false);
  });

  test("the discriminator literal set admits the three approval frames", () => {
    const types = wsMessageTypeLiterals();
    for (const t of ["approval_request", "approval_status", "approval_decide"]) expect(types.has(t)).toBe(true);
  });
});

// #11086 — the server may tag a `key_invalid` error frame with the credential
// scheme the CLI ran under so the client can show scheme-correct copy.
describe("wsMessageSchema: error frame credentialScheme (#11086)", () => {
  const base = { type: "error", message: "msg", errorCode: "key_invalid" } as const;

  test.each(["api_key", "oauth_token"])("accepts credentialScheme %s", (scheme) => {
    const r = parseWSMessage({ ...base, credentialScheme: scheme });
    expect(r.ok).toBe(true);
    if (r.ok && r.msg.type === "error") expect(r.msg.credentialScheme).toBe(scheme);
  });

  test("scheme-less frame still parses (old servers)", () => {
    const r = parseWSMessage(base);
    expect(r.ok).toBe(true);
    if (r.ok && r.msg.type === "error") expect(r.msg.credentialScheme).toBeUndefined();
  });

  test("rejects an unknown credentialScheme value", () => {
    expect(parseWSMessage({ ...base, credentialScheme: "bearer" }).ok).toBe(false);
    expect(parseWSMessage({ ...base, credentialScheme: "" }).ok).toBe(false);
  });
});

// #13891 (B-3, CTO V7) — the workspace storage state frame. A state snapshot: `variant` is the strongest host-only
// marker for this user's worktree, or `null` (removes the card). Outside the ADR-025 lifecycle-notice family.
describe("wsMessageSchema: workspace_storage_notice (#13891)", () => {
  test.each(["stale_workspace", "backup_failed", null])("variant %s round-trips", (variant) => {
    const r = parseWSMessage({ type: "workspace_storage_notice", variant, conversationId: "conv-1" });
    expect(r.ok).toBe(true);
    if (r.ok && r.msg.type === "workspace_storage_notice") {
      expect(r.msg.variant).toBe(variant);
      expect(r.msg.conversationId).toBe("conv-1");
    }
  });

  test("the type literal is in the derived discriminator set", () => {
    expect(wsMessageTypeLiterals().has("workspace_storage_notice")).toBe(true);
  });

  test("the cut store_unavailable variant rejects (V8)", () => {
    const r = parseWSMessage({ type: "workspace_storage_notice", variant: "store_unavailable", conversationId: "c" });
    expect(r.ok).toBe(false);
  });

  test("a missing variant rejects (null is explicit, never implied)", () => {
    const r = parseWSMessage({ type: "workspace_storage_notice", conversationId: "c" });
    expect(r.ok).toBe(false);
  });

  test("an empty conversationId rejects", () => {
    const r = parseWSMessage({ type: "workspace_storage_notice", variant: null, conversationId: "" });
    expect(r.ok).toBe(false);
  });

  test("unknown extra keys reject (strictObject; no reason, no spellId)", () => {
    for (const extra of [{ reason: "store_offline" }, { spellId: "s" }, { seq: 1 }]) {
      const r = parseWSMessage({ type: "workspace_storage_notice", variant: "backup_failed", conversationId: "c", ...extra });
      expect(r.ok).toBe(false);
    }
  });
});
