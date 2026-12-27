import { beforeEach, describe, expect, it, vi } from "vitest";
import type { ReactElement, ReactNode } from "react";

const h = vi.hoisted(() => ({
  scopeGrantRowsData: [] as Array<{
    action_class: string;
    tier: string;
    granted_at: string;
  }>,
  ScopeGrantRow: vi.fn((_props: Record<string, unknown>) => null),
  reportSilentFallback: vi.fn(),
  Noop: () => null,
}));

vi.mock("next/navigation", () => ({
  redirect: (to: string) => {
    throw new Error(`NEXT_REDIRECT:${to}`);
  },
}));
vi.mock("@/lib/supabase/server", () => ({
  createClient: async () => ({
    auth: { getUser: async () => ({ data: { user: { id: "u1" } } }) },
    from: (table: string) => {
      const row =
        table === "workspace_members"
          ? { role: "owner" }
          : table === "users"
            ? { role: "prd" }
            : null;
      const listData =
        table === "scope_grants" ? h.scopeGrantRowsData : [];
      const chain: Record<string, unknown> = {};
      for (const m of ["select", "eq", "is", "order"]) chain[m] = () => chain;
      chain.maybeSingle = async () => ({ data: row, error: null });
      chain.single = async () => ({ data: row, error: null });
      chain.then = (res: (v: unknown) => unknown) =>
        Promise.resolve({ data: listData, error: null, count: 0 }).then(res);
      return chain;
    },
  }),
}));
vi.mock("@/server/egress-audit-read", () => ({
  loadEgressCardState: async () => ({
    lastRequestAt: null,
    collection: "unknown" as const,
    workspaceId: "ws-1",
  }),
}));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: h.reportSilentFallback,
}));
vi.mock("@/server/workspace-resolver", () => ({
  resolveCurrentWorkspaceId: async () => "ws-1",
}));
vi.mock("@/server/resolve-bash-autonomous", () => ({
  resolveBashAutonomous: async () => false,
}));
vi.mock("@/server/resolve-debug-mode", () => ({
  resolveDebugMode: async () => false,
}));
vi.mock("@/server/resolve-web-egress", () => ({
  resolveWebEgress: async () => false,
}));
vi.mock("@/lib/feature-flags/server", () => ({
  isDebugModeAvailable: async () => false,
}));
vi.mock("@/components/settings/web-egress-toggle", () => ({
  WebEgressToggle: h.Noop,
}));
vi.mock("@/components/settings/bash-autonomous-toggle", () => ({
  BashAutonomousToggle: h.Noop,
}));
vi.mock("@/components/settings/debug-mode-toggle", () => ({
  DebugModeToggle: h.Noop,
}));
vi.mock("@/components/scope-grants/scope-grant-row", () => ({
  ScopeGrantRow: h.ScopeGrantRow,
}));
vi.mock("@/components/scope-grants/template-authorization-row", () => ({
  TemplateAuthorizationRow: h.Noop,
}));

import ScopeGrantsPage from "@/app/(dashboard)/dashboard/settings/scope-grants/page";

function collectAllByType(node: ReactNode, type: unknown): ReactElement[] {
  const results: ReactElement[] = [];
  function walk(n: ReactNode) {
    if (Array.isArray(n)) {
      for (const child of n) walk(child);
      return;
    }
    if (typeof n !== "object" || n === null) return;
    const el = n as ReactElement<{ children?: ReactNode }>;
    if (el.type === type) results.push(el);
    walk(el.props?.children);
  }
  walk(node);
  return results;
}

function collectText(node: ReactNode): string {
  if (typeof node === "string" || typeof node === "number") return String(node);
  if (Array.isArray(node)) return node.map(collectText).join(" ");
  if (typeof node !== "object" || node === null) return "";
  const el = node as ReactElement<{ children?: ReactNode }>;
  return collectText(el.props?.children);
}

beforeEach(() => {
  vi.clearAllMocks();
  h.scopeGrantRowsData = [];
});

describe("ScopeGrantsPage retired security.cve_alert filtering (#14716)", () => {
  it("Partner #1 (0 grants): renders all 7 active categories & 15 active rows, omits Security and Retired action classes, shows No grants yet", async () => {
    const tree = (await ScopeGrantsPage()) as ReactElement;
    const rows = collectAllByType(tree, h.ScopeGrantRow);
    const classes = rows.map(
      (r) => (r.props as Record<string, unknown>).actionClass,
    );
    const headings = collectAllByType(tree, "h2").map((el) =>
      collectText(el).trim(),
    );
    const fullText = collectText(tree);

    expect(rows).toHaveLength(15);
    expect(classes).toContain("finance.payment_failed");
    expect(classes).not.toContain("security.cve_alert");
    expect(headings).toContain("Money");
    expect(headings).toContain("Engineering");
    expect(headings).not.toContain("Security");
    expect(headings).not.toContain("Retired action classes");
    expect(fullText).toContain("No grants yet");
  });

  it("Legacy dogfood user (unrevoked security.cve_alert only): omits Security, keeps No grants yet, renders Retired action classes with security.cve_alert row", async () => {
    h.scopeGrantRowsData = [
      {
        action_class: "security.cve_alert",
        tier: "draft_one_click",
        granted_at: "2026-05-19T00:00:00Z",
      },
    ];

    const tree = (await ScopeGrantsPage()) as ReactElement;
    const rows = collectAllByType(tree, h.ScopeGrantRow);
    const cveRows = rows.filter(
      (r) =>
        (r.props as Record<string, unknown>).actionClass ===
        "security.cve_alert",
    );
    const headings = collectAllByType(tree, "h2").map((el) =>
      collectText(el).trim(),
    );
    const fullText = collectText(tree);

    expect(rows).toHaveLength(16);
    expect(headings).toContain("Money");
    expect(headings).not.toContain("Security");
    expect(headings).toContain("Retired action classes");
    expect(cveRows).toHaveLength(1);
    expect((cveRows[0].props as Record<string, unknown>).currentTier).toBe(
      "draft_one_click",
    );
    expect((cveRows[0].props as Record<string, unknown>).grantedAt).toBe(
      "2026-05-19T00:00:00Z",
    );
    // Active non-retired grant count is 0, so empty state still renders.
    expect(fullText).toContain("No grants yet");
    // Retired action classes sits before Template authorizations.
    expect(headings.indexOf("Retired action classes")).toBeLessThan(
      headings.indexOf("Template authorizations"),
    );
  });

  it("Mixed grants (1 active non-retired + 1 retired security.cve_alert): passes active grant props, hides No grants yet, renders Retired action classes once, omits Security", async () => {
    h.scopeGrantRowsData = [
      {
        action_class: "finance.payment_failed",
        tier: "draft_one_click",
        granted_at: "2026-06-01T00:00:00Z",
      },
      {
        action_class: "security.cve_alert",
        tier: "approve_every_time",
        granted_at: "2026-05-19T00:00:00Z",
      },
    ];

    const tree = (await ScopeGrantsPage()) as ReactElement;
    const rows = collectAllByType(tree, h.ScopeGrantRow);
    const financeRows = rows.filter(
      (r) =>
        (r.props as Record<string, unknown>).actionClass ===
        "finance.payment_failed",
    );
    const cveRows = rows.filter(
      (r) =>
        (r.props as Record<string, unknown>).actionClass ===
        "security.cve_alert",
    );
    const headings = collectAllByType(tree, "h2").map((el) =>
      collectText(el).trim(),
    );
    const fullText = collectText(tree);

    expect(financeRows).toHaveLength(1);
    expect((financeRows[0].props as Record<string, unknown>).currentTier).toBe(
      "draft_one_click",
    );
    expect(cveRows).toHaveLength(1);
    expect(headings).toContain("Money");
    expect(headings).not.toContain("Security");
    expect(headings).toContain("Retired action classes");
    expect(fullText).not.toContain("No grants yet");
  });

  it("Unknown/corrupt action_class row is dropped at ingestion, mirrored via reportSilentFallback, and keeps No grants yet visible", async () => {
    h.scopeGrantRowsData = [
      {
        action_class: "unknown.corrupt_class",
        tier: "draft_one_click",
        granted_at: "2026-06-01T00:00:00Z",
      },
    ];

    const tree = (await ScopeGrantsPage()) as ReactElement;
    const rows = collectAllByType(tree, h.ScopeGrantRow);
    const headings = collectAllByType(tree, "h2").map((el) =>
      collectText(el).trim(),
    );
    const fullText = collectText(tree);

    expect(rows).toHaveLength(15);
    expect(headings).not.toContain("Retired action classes");
    expect(fullText).toContain("No grants yet");
    expect(h.reportSilentFallback).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "scope-grants",
        op: "partition-active-grants",
        extra: { actionClass: "unknown.corrupt_class" },
      }),
    );
  });
});
