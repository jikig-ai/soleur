import { readFileSync } from "node:fs";
import { describe, expect, it, vi, beforeEach } from "vitest";
import type { EmailTriageItem } from "@/components/inbox/email-triage-row";
import type { InboxItemRowData } from "@/lib/inbox-severity";

// The SDK tool() wrapper → plain object so the handler is directly invokable.
vi.mock("@anthropic-ai/claude-agent-sdk", () => ({
  tool: vi.fn(
    (name: string, description: string, schema: unknown, handler: Function) => ({
      name,
      description,
      schema,
      handler,
    }),
  ),
}));

const getFreshTenantClient = vi.fn();
vi.mock("@/lib/supabase/tenant", () => ({
  getFreshTenantClient: (userId: string) => getFreshTenantClient(userId),
}));

const fetchInboxSources = vi.fn();
vi.mock("@/server/inbox-sources", () => ({
  fetchInboxSources: (...args: unknown[]) => fetchInboxSources(...args),
}));

const reportSilentFallback = vi.fn();
vi.mock("@/server/observability", () => ({
  reportSilentFallback: (...args: unknown[]) => reportSilentFallback(...args),
}));

// The founder-legal surface is ON for this user, and a legal_acceptance read would succeed: if the tool ever asked for legal rows
// they would be derived (pending), so "never carries a legal row" cannot pass by the gate being closed.
const isLegalSurfaceEnabled = vi.fn(async (_userId: string) => true);
vi.mock("@/server/legal-acceptance/surface", () => ({
  isLegalSurfaceEnabled: (userId: string) => isLegalSurfaceEnabled(userId),
}));
const legalReads: string[] = [];
// A tenant client whose legal-acceptance read answers with no rows (the founder has decided nothing), and which records every table read.
function tenantWithNoLegalDecisions() {
  const b: Record<string, unknown> = {};
  b.select = () => b;
  b.eq = () => b;
  b.in = () => Promise.resolve({ data: [], error: null });
  return {
    from: (t: string) => {
      legalReads.push(t);
      return b;
    },
  };
}

import { buildInboxTools } from "@/server/inbox-tools";

type ToolStub = {
  name: string;
  handler: (args: { status?: "archived" }) => Promise<{
    content: Array<{ type: "text"; text: string }>;
    isError?: true;
  }>;
};

function getListTool(userId = "u1"): ToolStub {
  const t = buildInboxTools({ userId }).find(
    (x) => (x as unknown as ToolStub).name === "inbox_list",
  );
  if (!t) throw new Error("inbox_list not found");
  return t as unknown as ToolStub;
}

const STATUTORY: EmailTriageItem = {
  id: "stat",
  message_id: null,
  sender: "regulator@example.gov",
  subject: "DSAR",
  summary: null,
  mail_class: null,
  statutory_class: "dsar",
  rule_id: null,
  status: "new",
  status_changed_at: null,
  acknowledged_at: null,
  received_at: "2026-06-01T00:00:00.000Z",
  created_at: "2026-06-01T00:00:00.000Z",
};

const NATIVE: InboxItemRowData = {
  id: "native",
  severity: "info",
  source: "task_completed",
  title: "Chief Legal Officer finished",
  source_ref: { conversationId: "c1" },
  status: "unread",
  created_at: "2026-07-04T00:00:00.000Z",
  read_at: null,
  acted_at: null,
  archived_at: null,
};

describe("inbox_list agent tool (agent-native parity)", () => {
  beforeEach(() => {
    vi.clearAllMocks();
    legalReads.length = 0;
    isLegalSurfaceEnabled.mockResolvedValue(true);
    getFreshTenantClient.mockResolvedValue(tenantWithNoLegalDecisions());
    fetchInboxSources.mockResolvedValue({
      inboxRows: [NATIVE],
      emailRows: [STATUTORY],
    });
  });

  it("returns the untrusted envelope then the merged, ranked payload", async () => {
    const res = await getListTool().handler({});
    expect(res.isError).toBeUndefined();
    expect(res.content).toHaveLength(2);
    expect(res.content[0].text).toMatch(/UNTRUSTED/);
    const items = JSON.parse(res.content[1].text) as Array<{ id: string; pinned: boolean }>;
    // Statutory pinned first (same order the operator sees).
    expect(items[0].id).toBe("stat");
    expect(items[0].pinned).toBe(true);
    expect(items.map((i) => i.id)).toContain("native");
  });

  it("exposes action_required system reconnect items with outstanding:true and source_ref.path intact (#14378)", async () => {
    const systemReconnect: InboxItemRowData = {
      id: "sys-reconnect-1",
      severity: "action_required",
      source: "system",
      title: "Reconnect GitHub in Settings so Soleur can keep your project up to date.",
      source_ref: { path: "/dashboard/settings#project" },
      status: "unread",
      created_at: "2026-12-25T06:23:00.000Z",
      read_at: null,
      acted_at: null,
      archived_at: null,
    };
    fetchInboxSources.mockResolvedValue({
      inboxRows: [systemReconnect, NATIVE],
      emailRows: [],
    });

    const res = await getListTool().handler({});
    expect(res.isError).toBeUndefined();
    const items = JSON.parse(res.content[1].text) as Array<{
      id: string;
      severity: string;
      outstanding: boolean;
      inbox?: { source: string; source_ref: Record<string, string> | null };
    }>;
    const item = items.find((i) => i.id === "sys-reconnect-1");
    expect(item).toBeDefined();
    expect(item?.severity).toBe("action_required");
    expect(item?.outstanding).toBe(true);
    expect(item?.inbox?.source).toBe("system");
    expect(item?.inbox?.source_ref).toEqual({ path: "/dashboard/settings#project" });
  });

  it("never carries a legal row, even with the founder surface ON and a pending text: the founder's legal rows are not agent data", async () => {
    const res = await getListTool("founder-id").handler({});
    const items = JSON.parse(res.content[1].text) as Array<{ kind: string }>;
    expect(items.map((i) => i.kind).sort()).toEqual(["email", "inbox"]);
    expect(JSON.stringify(items)).not.toContain("legal_acceptance");
    // Neither the gate nor the table was touched: the tool does not ask for legal rows at all.
    expect(isLegalSurfaceEnabled).not.toHaveBeenCalled();
    expect(legalReads).toEqual([]);
  });

  it("tells the agent the legal rows are not its data, and where to send the founder when the badge shows more", () => {
    const t = buildInboxTools({ userId: "u1" }).find((x) => (x as unknown as ToolStub).name === "inbox_list") as unknown as { description: string };
    expect(t.description).toMatch(/legal-text rows are deliberately not agent data/i);
    expect(t.description).toMatch(/badge shows more than this list.*open the Inbox/i);
  });

  it("tells the agent what an approval row leaves out, and where the user finds it (#11637, CPO 2026-12-31)", () => {
    const t = buildInboxTools({ userId: "u1" }).find((x) => (x as unknown as ToolStub).name === "inbox_list") as unknown as { description: string };
    expect(t.description).toContain(
      "Rows with source 'approval_required' come without the action, the expiry and the Owner's decision: never guess or state them. Unless the row is archived, tell the user to open that row in the Inbox, where the approval card shows the exact action, unless its details were removed 30 days after the request ended; if there are several, name each by its `created_at` time. An archived row can't be opened from the Inbox.",
    );
    // What the sentence says is left out is not in the row this tool reads.
    const columns = /const INBOX_COLUMNS =([^;]+);/.exec(readFileSync("server/inbox-sources.ts", "utf8"))![1];
    expect(columns).toMatch(/\bsource\b.*\bcreated_at\b/s);
    expect(columns).not.toMatch(/action\b|expir|decision|decided/);
  });

  it("passes archived through to the shared fetch helper", async () => {
    await getListTool().handler({ status: "archived" });
    expect(fetchInboxSources).toHaveBeenCalledWith(expect.anything(), {
      archived: true,
    });
  });

  it("mirrors + returns a tool error on query failure", async () => {
    fetchInboxSources.mockRejectedValueOnce(new Error("boom"));
    const res = await getListTool().handler({});
    expect(res.isError).toBe(true);
    expect(reportSilentFallback).toHaveBeenCalled();
  });
});
