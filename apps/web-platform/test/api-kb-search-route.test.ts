import { describe, it, expect, vi, beforeEach } from "vitest";
import { mkdtempSync, mkdirSync, existsSync, rmSync, writeFileSync } from "node:fs";
import os from "node:os";
import path from "node:path";

const mockResolveActiveWorkspaceKbRoot = vi.fn();
const mockResolveIdentity = vi.fn();
const mockIsKbSemanticSearchEnabled = vi.fn();
const mockSearchKbHybrid = vi.fn();

vi.mock("@/lib/supabase/server", () => ({
  createClient: vi.fn(async () => ({})),
  createServiceClient: vi.fn(() => ({})),
}));

vi.mock("@/server/request-auth", () => ({
  requireAuth: vi.fn(),
}));

vi.mock("@/server/with-user-rate-limit", () => ({
  withUserRateLimit:
    (handler: (req: Request, user: { id: string }) => Promise<Response>) =>
    (req: Request) =>
      handler(req, { id: "user-123" }),
}));

vi.mock("@/server/workspace-resolver", () => ({
  resolveActiveWorkspaceKbRoot: (...args: unknown[]) =>
    mockResolveActiveWorkspaceKbRoot(...args),
}));

vi.mock("@/lib/feature-flags/identity", () => ({
  resolveIdentity: (...args: unknown[]) => mockResolveIdentity(...args),
}));

vi.mock("@/lib/feature-flags/server", () => ({
  isKbSemanticSearchEnabled: (...args: unknown[]) =>
    mockIsKbSemanticSearchEnabled(...args),
}));

vi.mock("@/server/kb-semantic-service", () => ({
  searchKbHybrid: (...args: unknown[]) => mockSearchKbHybrid(...args),
}));

import { GET } from "@/app/api/kb/search/route";
import { searchKb } from "@/server/kb-reader";

describe("GET /api/kb/search (Stage 3 dark-launch route contract)", () => {
  let tmpDir: string;
  let kbRoot: string;

  beforeEach(() => {
    vi.clearAllMocks();
    tmpDir = mkdtempSync(path.join(os.tmpdir(), "kb-search-route-"));
    kbRoot = path.join(tmpDir, "knowledge-base");
    mkdirSync(kbRoot, { recursive: true });
    writeFileSync(path.join(kbRoot, "pricing.md"), "# Pricing\nAnnual plan costs $99.\n");
    mockResolveActiveWorkspaceKbRoot.mockResolvedValue({
      ok: true,
      activeWorkspaceId: "ws-active-1",
      workspacePath: tmpDir,
      kbRoot,
      repoStatus: "ready",
      organizationId: "org-active-99",
    });
    mockResolveIdentity.mockResolvedValue({
      userId: "user-123",
      role: "dev",
      orgId: "org-oldest-1",
      email: null,
      subscriptionStatus: null,
    });
  });

  it("validates empty and >200 char queries BEFORE Flagsmith, SQLite, or hybrid search", async () => {
    const emptyRes = await GET(new Request("http://localhost/api/kb/search?q="));
    expect(emptyRes.status).toBe(400);
    expect(mockIsKbSemanticSearchEnabled).not.toHaveBeenCalled();
    expect(mockSearchKbHybrid).not.toHaveBeenCalled();

    const longQ = "a".repeat(201);
    const longRes = await GET(new Request(`http://localhost/api/kb/search?q=${longQ}`));
    expect(longRes.status).toBe(400);
    expect(mockIsKbSemanticSearchEnabled).not.toHaveBeenCalled();
    expect(mockSearchKbHybrid).not.toHaveBeenCalled();
    rmSync(tmpDir, { recursive: true, force: true });
  });

  it("flag OFF returns byte-identical searchKb results, creates zero .soleur/, and never calls searchKbHybrid", async () => {
    mockIsKbSemanticSearchEnabled.mockResolvedValueOnce(false);
    const res = await GET(new Request("http://localhost/api/kb/search?q=Annual"));
    expect(res.status).toBe(200);
    const body = await res.json();
    const expected = await searchKb(kbRoot, "Annual");
    expect(body).toEqual({ query: "Annual", ...expected });
    expect(mockSearchKbHybrid).not.toHaveBeenCalled();
    expect(existsSync(path.join(tmpDir, ".soleur"))).toBe(false);
    rmSync(tmpDir, { recursive: true, force: true });
  });

  it("flag ON evaluates Flagsmith with ACTIVE workspace organizationId and delegates to searchKbHybrid", async () => {
    mockIsKbSemanticSearchEnabled.mockResolvedValueOnce(true);
    mockSearchKbHybrid.mockResolvedValueOnce({
      results: [
        {
          path: "pricing.md",
          frontmatter: {},
          matches: [{ line: 2, text: "Annual plan costs $99.", highlight: [0, 6] }],
          kind: "content",
        },
      ],
      total: 1,
    });

    const res = await GET(new Request("http://localhost/api/kb/search?q=subscription"));
    expect(res.status).toBe(200);
    expect(mockIsKbSemanticSearchEnabled).toHaveBeenCalledWith(
      expect.objectContaining({
        userId: "user-123",
        role: "dev",
        orgId: "org-active-99",
      }),
    );
    expect(mockSearchKbHybrid).toHaveBeenCalledWith(tmpDir, kbRoot, "subscription", {
      workspaceId: "ws-active-1",
      userId: "user-123",
    });
    const body = await res.json();
    expect(body.total).toBe(1);
    expect(body.results[0].path).toBe("pricing.md");
    rmSync(tmpDir, { recursive: true, force: true });
  });
});
