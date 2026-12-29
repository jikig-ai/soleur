// #14806 (CTO ruling Q7): the one reader of workspaces.repo_disconnected_at. Any failure is "could not read", which the
// caller treats as "delete nothing".
import { beforeEach, describe, expect, it, vi } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";

const h = vi.hoisted(() => ({ result: vi.fn(), select: vi.fn(), eq: vi.fn(), warn: vi.fn(), create: vi.fn() }));
vi.mock("@/lib/supabase/service", () => ({ createServiceClient: h.create }));
vi.mock("@/server/observability", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/observability")>()),
  mirrorWarnWithDebounce: h.warn,
}));
process.env.SENTRY_USERID_PEPPER ??= "test-pepper";
import { readRepoDisconnectedAt } from "@/server/workspace-disconnect-record";

const ID = "abcdef01-2222-4333-8444-5555555555ab";
beforeEach(() => {
  vi.resetAllMocks();
  h.create.mockReturnValue({
    from: () => ({ select: (c: string) => (h.select(c), { eq: (k: string, v: string) => (h.eq(k, v), { maybeSingle: h.result }) }) }),
  });
});

describe("readRepoDisconnectedAt", () => {
  it("returns the recorded time, reading that one column for that one id", async () => {
    h.result.mockResolvedValue({ data: { repo_disconnected_at: "2026-12-29T10:00:00.123+00:00" }, error: null });
    expect(await readRepoDisconnectedAt(ID)).toEqual({ ok: true, atMs: Date.parse("2026-12-29T10:00:00.123Z") });
    expect(h.select).toHaveBeenCalledWith("repo_disconnected_at");
    expect(h.eq).toHaveBeenCalledWith("id", ID);
  });
  it.each([[{ repo_disconnected_at: null }], [null]])("never recorded, or no row: null (%j)", async (data) => {
    h.result.mockResolvedValue({ data, error: null });
    expect(await readRepoDisconnectedAt(ID)).toEqual({ ok: true, atMs: null });
    expect(h.warn).not.toHaveBeenCalled();
  });
  it.each([
    ["a missing column", () => h.result.mockResolvedValue({ data: null, error: { code: "42703", message: `x ${ID}` } })],
    ["a thrown client", () => h.create.mockImplementation(() => { throw new Error(`no env ${ID}`); })],
    ["a rejected request", () => h.result.mockRejectedValue(new Error(`fetch ${ID}`))],
    ["an unparseable value", () => h.result.mockResolvedValue({ data: { repo_disconnected_at: "soon" }, error: null })],
  ])("%s: not ok, one debounced report without the id", async (_n, arrange) => {
    arrange();
    expect(await readRepoDisconnectedAt(ID)).toEqual({ ok: false });
    expect(h.warn).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(h.warn.mock.calls[0].slice(0, 2))).not.toContain(ID);
  });
});

describe("service-role boundary", () => {
  const list = readFileSync(join(__dirname, "../.service-role-allowlist"), "utf8");
  it("the reader is allowlisted; the dispatcher and the shared step are not", () => {
    expect(list).toMatch(/^apps\/web-platform\/server\/workspace-disconnect-record\.ts$/m);
    expect(list).not.toMatch(/^apps\/web-platform\/server\/(cc-dispatcher|stale-workspace-copy|cc-reprovision)\.ts$/m);
  });
});
