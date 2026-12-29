/**
 * #4672 task 3.1: the inbox row and the nav badge for `approval_required` rows (wireframe 06), plus the GET /api/inbox
 * enrichment that gives the row its text and expiry chip from the request itself.
 */
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";
import { cleanup, fireEvent, render, screen } from "@testing-library/react";
import { countOutstandingActionRequired, mergeAndRank, type InboxItemRowData } from "@/lib/inbox-severity";
import { canonicalizeAction, canonicalizeVendAction } from "@/server/approval/canonical";
import { computeActionHash } from "@/server/approval/hash-key";
import { enrichApprovalInboxRows } from "@/server/approval/inbox-enrich";
import { CREDENTIAL_VEND_TOOL } from "@/server/approval/tools";
import { restVend } from "../helpers/vend-rest-fixture";
import { APPROVAL_ID, CONVERSATION_ID, SAMPLES, TOOLS, WORKSPACE_ID, withoutCommit } from "./fixtures";

const mockPush = vi.fn();
vi.mock("next/navigation", () => ({ useRouter: () => ({ push: mockPush }) }));

const reportOp = vi.fn();
vi.mock("@/server/approval/ops", async (orig) => ({
  ...(await orig<typeof import("@/server/approval/ops")>()),
  reportApprovalOp: (...a: unknown[]) => reportOp(...a),
}));

// The real renderers behind spies: a row can make one of them throw, and the card must never be built for an inbox load.
vi.mock("@/server/approval/render", { spy: true });

import { renderApprovalInboxTitle, renderApprovalView } from "@/server/approval/render";
import { readStoredApproval, type StoredApprovalRow } from "@/server/approval/view-model";
import { APPROVAL_TITLE_MAX_CHARS, InboxItemRow } from "@/components/inbox/inbox-item-row";

const STATIC_TITLE = "An action needs your approval";
const row = (over: Partial<InboxItemRowData> = {}): InboxItemRowData => ({
  id: "11111111-1111-4111-8111-111111111111",
  severity: "action_required",
  source: "approval_required",
  title: STATIC_TITLE,
  source_ref: { approvalId: APPROVAL_ID, conversationId: CONVERSATION_ID },
  status: "unread",
  created_at: "2026-10-28T10:00:00.000Z",
  read_at: null,
  acted_at: null,
  archived_at: null,
  ...over,
});

beforeEach(() => {
  mockPush.mockClear();
  reportOp.mockClear();
  vi.mocked(renderApprovalInboxTitle).mockClear();
  vi.mocked(renderApprovalView).mockClear();
  global.fetch = vi.fn().mockResolvedValue({ ok: true, json: async () => ({ ok: true }) }) as unknown as typeof fetch;
});
afterEach(cleanup);

describe("nav badge count (shared countOutstandingActionRequired)", () => {
  it("a pending approval row counts, a decided one (acted) and an expired one (FYI) do not", () => {
    const pending = row();
    const decided = row({ id: "22222222-2222-4222-8222-222222222222", acted_at: "2026-10-28T10:05:00Z", status: "read" });
    const expired = row({ id: "33333333-3333-4333-8333-333333333333", severity: "attention" });
    expect(countOutstandingActionRequired(mergeAndRank([pending, decided, expired], []))).toBe(1);
  });
});

describe("InboxItemRow for approval_required", () => {
  const pendingInfo = { status: "pending" as const, expiresAt: new Date(Date.now() + 38 * 60_000 + 30_000).toISOString() };

  it("navigates to the landing page built from the approval id", () => {
    render(<InboxItemRow item={row({ title: "Approval needed: send email to a@example.test", approval: pendingInfo })} />);
    fireEvent.click(screen.getByRole("button", { name: /approval needed/i }));
    expect(mockPush).toHaveBeenCalledWith(`/dashboard/approvals/${APPROVAL_ID}`);
  });

  it("shows the expiry chip and the open-to-decide line, and NO Approve or Deny on the row", () => {
    render(<InboxItemRow item={row({ approval: pendingInfo })} />);
    expect(screen.getByTestId("approval-row-expiry").textContent).toMatch(/^Expires in 3[78]m$/);
    expect(screen.getByText("Open to see the exact action and decide")).toBeTruthy();
    expect(screen.queryByRole("button", { name: /^(approve|deny)$/i })).toBeNull();
  });

  it("an un-acted approval row can be neither marked done nor archived (it leaves NEEDS YOU only when decided or expired)", () => {
    render(<InboxItemRow item={row({ approval: pendingInfo })} />);
    expect(screen.queryByRole("button", { name: "Mark done" })).toBeNull();
    expect(screen.queryByRole("button", { name: "Archive item" })).toBeNull();
  });

  it("an expired (FYI) row says the request ran nothing and can be archived", () => {
    render(
      <InboxItemRow
        item={row({ severity: "attention", title: "Approval expired: send email to a@example.test. This request ran nothing.", approval: { status: "expired", expiresAt: "2026-10-28T10:00:00Z" } })}
      />,
    );
    expect(screen.getByText(/This request ran nothing\. Saved for your agent/)).toBeTruthy();
    expect(screen.getByRole("button", { name: "Archive item" })).toBeTruthy();
    expect(screen.queryByTestId("approval-row-expiry")).toBeNull();
  });

  it("a decided row (acted) offers Archive again", () => {
    render(<InboxItemRow item={row({ acted_at: "2026-10-28T10:05:00Z", status: "read", approval: { status: "approved", expiresAt: "2026-10-29T10:00:00Z" } })} />);
    expect(screen.getByRole("button", { name: "Archive item" })).toBeTruthy();
  });

  it("other sources keep their Mark done and Archive controls (no regression)", () => {
    render(<InboxItemRow item={row({ source: "system", source_ref: null, title: "billing failed" })} />);
    expect(screen.getByRole("button", { name: "Mark done" })).toBeTruthy();
  });

  it("an approval row title longer than the sanitizer's default 200-character cap is shown in full; other rows are still capped", () => {
    const long = "Approval needed: send email to " + "a".repeat(400) + "@example.test";
    const { unmount } = render(<InboxItemRow item={row({ title: long, approval: pendingInfo })} />);
    expect(document.body.textContent).toContain(long);
    unmount();
    render(<InboxItemRow item={row({ source: "system", source_ref: null, title: "b".repeat(400) })} />);
    expect(document.body.textContent).not.toContain("b".repeat(201));
  });

  it("an approval row title past the generous bound shows the head, then says how many characters are not shown (never silently dropped)", () => {
    const over = 37;
    const long = "Approval needed: " + "c".repeat(APPROVAL_TITLE_MAX_CHARS - "Approval needed: ".length + over);
    render(<InboxItemRow item={row({ title: long, approval: pendingInfo })} />);
    const text = document.body.textContent ?? "";
    expect(text).toContain(long.slice(0, APPROVAL_TITLE_MAX_CHARS));
    expect(text).not.toContain(long);
    expect(text).toContain(`… (${over} more characters)`);
  });

  it("an approval row title exactly at the bound is shown whole, with no marker", () => {
    const exact = "Approval needed: " + "d".repeat(APPROVAL_TITLE_MAX_CHARS - "Approval needed: ".length);
    render(<InboxItemRow item={row({ title: exact, approval: pendingInfo })} />);
    expect(document.body.textContent).toContain(exact);
    expect(document.body.textContent).not.toMatch(/more characters/);
  });

  it("renders the title as plain text (the row text comes from the server, never markup)", () => {
    render(<InboxItemRow item={row({ title: "Approval needed: <b>x</b>" })} />);
    expect(document.querySelector("b")).toBeNull();
  });

  it("an approval row title makes an invisible direction override visible instead of dropping it silently", () => {
    const title = "Approval needed: send email to ok@example.test" + String.fromCharCode(0x202e) + "txt.evil";
    render(<InboxItemRow item={row({ title, approval: pendingInfo })} />);
    expect(document.body.textContent).toContain("<U+202E>");
  });

  it("a malformed approval id builds no deep link (one shared UUID check)", () => {
    render(<InboxItemRow item={row({ source_ref: { approvalId: "../x" }, title: "Approval needed: send email" })} />);
    fireEvent.click(screen.getByText(/approval needed/i));
    expect(mockPush).not.toHaveBeenCalled();
  });
});

describe("enrichApprovalInboxRows (GET /api/inbox)", () => {
  const s = SAMPLES[TOOLS.emailSend];
  const action = canonicalizeAction(TOOLS.emailSend, s.input, s.server);
  const hash = computeActionHash({ toolName: TOOLS.emailSend, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action });
  const stored = (over: Record<string, unknown> = {}) => ({
    id: APPROVAL_ID,
    workspace_id: WORKSPACE_ID,
    conversation_id: CONVERSATION_ID,
    tool_name: TOOLS.emailSend,
    action_sha256: hash,
    status: "pending",
    expires_at: "2026-10-29T10:00:00Z",
    created_at: "2026-10-28T10:00:00Z",
    decided_at: null,
    decided_by: null,
    consumed_at: null,
    revoked_at: null,
    canonical_action: action,
    ...over,
  });
  const client = (data: unknown, error: unknown = null) => {
    const inFn = vi.fn(async () => ({ data, error }));
    return { c: { from: vi.fn(() => ({ select: vi.fn(() => ({ in: inFn })) })) }, inFn };
  };

  it("names the action in full from the stored canonical object and adds the expiry facts", async () => {
    const { c } = client([stored()]);
    const [out] = await enrichApprovalInboxRows(c, [row()]);
    expect(out.title).toBe(`Approval needed: send email to ${String(s.input.to)}, subject “${String(s.input.subject)}”`);
    expect(out.approval).toEqual({ status: "pending", expiresAt: "2026-10-29T10:00:00Z" });
  });

  it("states per request status: expired says the request ran nothing; approved-then-expired says the agent never asked again", async () => {
    const [a] = await enrichApprovalInboxRows(client([stored({ status: "expired" })]).c, [row()]);
    expect(a.title.endsWith("This request ran nothing.")).toBe(true);
    expect(a.title.startsWith("Approval expired: ")).toBe(true);
    const [b] = await enrichApprovalInboxRows(client([stored({ status: "expired", decided_at: "2026-10-28T11:00:00Z" })]).c, [row()]);
    expect(b.title.startsWith("You approved this, but your agent never asked again: ")).toBe(true);
  });

  it.each([TOOLS.pushBranch, TOOLS.triggerWorkflow])("%s approved, then expired: no claim that the agent never asked again, because a moved commit makes another request", async (tool) => {
    const own = canonicalizeAction(tool, SAMPLES[tool].input, SAMPLES[tool].server);
    const bound = stored({
      tool_name: tool,
      canonical_action: own,
      action_sha256: computeActionHash({ toolName: tool, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: own }),
      status: "expired",
      decided_at: "2026-10-28T11:00:00Z",
    });
    const [out] = await enrichApprovalInboxRows(client([bound]).c, [row()]);
    expect(out.title.startsWith("This was approved, but it expired before your agent used it: ")).toBe(true);
    expect(out.title.endsWith("This request ran nothing.")).toBe(true);
  });

  it("a revoked row (rejected with revoked_at) reads 'You revoked', a plain denial reads 'You denied'", async () => {
    const [rev] = await enrichApprovalInboxRows(
      client([stored({ status: "rejected", decided_at: "2026-10-28T11:00:00Z", revoked_at: "2026-10-28T11:30:00Z" })]).c,
      [row()],
    );
    expect(rev.title.startsWith("You revoked: send email to ")).toBe(true);
    const [den] = await enrichApprovalInboxRows(client([stored({ status: "rejected", decided_at: "2026-10-28T11:00:00Z" })]).c, [row()]);
    expect(den.title.startsWith("You denied: send email to ")).toBe(true);
  });

  it("keeps the static title when the stored text no longer verifies against the bound hash", async () => {
    const tampered = structuredClone(action) as unknown as { fields: Record<string, unknown> };
    tampered.fields.to = "someone.else@example.test";
    const [out] = await enrichApprovalInboxRows(client([stored({ canonical_action: tampered })]).c, [row()]);
    expect(out.title).toBe(STATIC_TITLE);
  });

  it("a pending workflow request saved without its commit falls back to the static title; a finished one keeps its text (#14595)", async () => {
    const old = withoutCommit(canonicalizeAction(TOOLS.triggerWorkflow, SAMPLES[TOOLS.triggerWorkflow].input, SAMPLES[TOOLS.triggerWorkflow].server));
    const oldRow = stored({
      tool_name: TOOLS.triggerWorkflow,
      canonical_action: old,
      action_sha256: computeActionHash({ toolName: TOOLS.triggerWorkflow, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action: old }),
    });
    const [superseded] = await enrichApprovalInboxRows(client([oldRow]).c, [row()]);
    expect(superseded.title).toBe(STATIC_TITLE);
    const [finished] = await enrichApprovalInboxRows(client([{ ...oldRow, status: "consumed" }]).c, [row()]);
    expect(finished.title).toBe("Released to your agent: start workflow 4242 on feat/pricing in example-org/example-repo");
  });

  it("keeps the static title for a scrubbed row, and for a row the viewer cannot read (RLS returns nothing)", async () => {
    const [scrubbed] = await enrichApprovalInboxRows(client([stored({ canonical_action: null })]).c, [row()]);
    expect(scrubbed.title).toBe(STATIC_TITLE);
    const [hidden] = await enrichApprovalInboxRows(client([]).c, [row()]);
    expect(hidden.title).toBe(STATIC_TITLE);
    expect(hidden.approval).toBeUndefined();
  });

  it("a failed read leaves every row untouched and reports its own op", async () => {
    const r = row();
    const out = await enrichApprovalInboxRows(client(null, { message: "boom" }).c, [r]);
    expect(out).toEqual([r]);
    expect(reportOp).toHaveBeenCalledWith("inboxEnrichFailed", expect.anything(), {});
  });

  it("does no read at all when there is no approval row, and never touches other sources", async () => {
    const other = row({ source: "system", source_ref: null, title: "billing failed" });
    const { c, inFn } = client([]);
    expect(await enrichApprovalInboxRows(c, [other])).toEqual([other]);
    expect(inFn).not.toHaveBeenCalled();
  });

  // #13872 (CTO T22): every stored action is verified again on each inbox load, and a REST action now holds up to 64 KiB of
  // JSON. A full page (100 rows) of the slowest bodies. The bound only catches a cost that stops being linear.
  it("a full page of REST requests at the body cap is enriched in bounded time", { timeout: 60_000 }, async () => {
    const id = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
    const rows: InboxItemRowData[] = [];
    const data: unknown[] = [];
    for (let i = 1; i <= 100; i++) {
      const prefix = `{"body":"${i} `;
      const { fields, bodyBytes } = restVend({ bodyText: `${prefix}${'\\"'.repeat(Math.floor((65_536 - prefix.length - 2) / 2))}"}` });
      expect(bodyBytes).toBeGreaterThan(65_500);
      const action = canonicalizeVendAction("rest", "api.github.com", fields);
      const hash = computeActionHash({ toolName: CREDENTIAL_VEND_TOOL, workspaceId: WORKSPACE_ID, conversationId: CONVERSATION_ID, action });
      data.push(stored({ id: id(i), tool_name: CREDENTIAL_VEND_TOOL, canonical_action: action, action_sha256: hash }));
      rows.push(row({ id: id(1000 + i), source_ref: { approvalId: id(i), conversationId: CONVERSATION_ID } }));
    }
    const { c } = client(data);
    let out: Awaited<ReturnType<typeof enrichApprovalInboxRows>> = [];
    let ms = Infinity;
    // Best of up to three: a busy host may slow one run, a quadratic scan slows them all.
    for (let run = 0; run < 3 && ms >= 10_000; run++) {
      const started = performance.now();
      out = await enrichApprovalInboxRows(c, rows);
      ms = performance.now() - started;
    }
    if (process.env.INBOX_COST_REPORT) process.stderr.write(`INBOX_COST_MS=${Math.round(ms)}\n`);
    expect(out.filter((r) => r.title !== STATIC_TITLE)).toHaveLength(100);
    expect(ms).toBeLessThan(10_000);
  });

  // #13946 (CTO T22): the inbox shows a title, never a card, and a long page must not hold the server's one thread.
  const nth = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
  const page = (n: number) => ({
    rows: Array.from({ length: n }, (_, i) => row({ id: nth(1000 + i), title: `static ${i}`, source_ref: { approvalId: nth(i), conversationId: CONVERSATION_ID } })),
    data: Array.from({ length: n }, (_, i) => stored({ id: nth(i) })),
  });

  it("an inbox load builds no card", async () => {
    const { rows, data } = page(3);
    const out = await enrichApprovalInboxRows(client(data).c, rows);
    expect(out.every((r) => r.title.startsWith("Approval needed: "))).toBe(true);
    expect(renderApprovalInboxTitle).toHaveBeenCalledTimes(3);
    expect(renderApprovalView).not.toHaveBeenCalled();
  });

  it.each([["that verify", {}], ["that do not verify", { action_sha256: "0".repeat(64) }]])(
    "other work gets a turn at least once every ten approval rows (rows %s), and the order is kept",
    async (_n, over) => {
      const { rows, data } = page(45);
      const other = (i: number) => row({ id: nth(2000 + i), source: "system", source_ref: null, title: `system ${i}` });
      const mixed = rows.flatMap((r, i) => (i % 3 === 0 ? [other(i), r] : [r]));
      let done = 0;
      const counted = data.map((d) => Object.defineProperty({ ...d, ...over }, "action_sha256", { enumerable: true, get: () => (done++, "action_sha256" in over ? over.action_sha256 : hash) }));
      const { c } = client(counted);
      const gaps: number[] = [];
      let seen = 0;
      let running = true;
      const turn = () => {
        gaps.push(done - seen);
        seen = done;
        if (running) setImmediate(turn);
      };
      setImmediate(turn);
      const out = await enrichApprovalInboxRows(c, mixed);
      running = false;
      gaps.push(done - seen);
      expect(done).toBe(45);
      expect(Math.max(...gaps)).toBeLessThanOrEqual(10);
      expect(out.map((r) => r.id)).toEqual(mixed.map((r) => r.id));
    },
  );

  it("a title that cannot be built keeps the static title for that row only, and the load reports it once", async () => {
    const { rows, data } = page(5);
    const boom = new Error("synthetic title fault");
    const real = vi.mocked(renderApprovalInboxTitle).getMockImplementation();
    let call = 0;
    vi.mocked(renderApprovalInboxTitle).mockImplementation(() => {
      call += 1;
      if (call === 2 || call === 4) throw boom;
      return `title ${call}`;
    });
    try {
      const out = await enrichApprovalInboxRows(client(data).c, rows);
      expect(out.map((r) => r.title)).toEqual(["title 1", "static 1", "title 3", "static 3", "title 5"]);
      expect(out.every((r) => r.approval?.status === "pending")).toBe(true);
      expect(reportOp.mock.calls).toEqual([["inboxEnrichFailed", boom, {}]]);
    } finally {
      if (real) vi.mocked(renderApprovalInboxTitle).mockImplementation(real);
      else vi.mocked(renderApprovalInboxTitle).mockReset();
    }
  });

  it("the approval page's read still answers unverifiable (shape) when the card cannot be built", () => {
    vi.mocked(renderApprovalView).mockImplementationOnce(() => {
      throw new Error("synthetic card fault");
    });
    expect(readStoredApproval(stored() as unknown as StoredApprovalRow)).toEqual({ kind: "unverifiable", cause: "shape" });
    expect(readStoredApproval(stored() as unknown as StoredApprovalRow).kind).toBe("ok");
  });

  it("asks only for the ids the rows point at (one batched read)", async () => {
    const { c, inFn } = client([stored()]);
    await enrichApprovalInboxRows(c, [row(), row({ id: "44444444-4444-4444-8444-444444444444" })]);
    expect(inFn).toHaveBeenCalledTimes(1);
    expect(inFn).toHaveBeenCalledWith("id", [APPROVAL_ID]);
  });
});
