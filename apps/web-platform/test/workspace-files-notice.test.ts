// #14806 (cto-ruling-pr-1b-1-review.md D4): the agent is told when its files may not be the ones the conversation worked with.
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ warn: vi.fn() }));
vi.mock("@/server/observability", () => ({ mirrorWarnWithDebounce: h.warn }));

import { WORKSPACE_FILES_NOTICE, workspaceFilesNotice } from "@/server/workspace-files-notice";

const CREATED = "2026-12-29T10:00:00.000Z";
const row = vi.fn();
const from = vi.fn(() => ({ select: () => ({ eq: () => ({ maybeSingle: row }) }) }));
const notice = (disconnectedAtMs: number | null) =>
  workspaceFilesNotice({ tenant: { from }, conversationId: "c-1", disconnectedAtMs, feature: "cc-dispatcher" });

beforeEach(() => {
  vi.clearAllMocks();
  row.mockResolvedValue({ data: { created_at: CREATED }, error: null });
});

describe("workspaceFilesNotice", () => {
  it.each([
    ["older than the disconnect", Date.parse(CREATED) + 1, WORKSPACE_FILES_NOTICE],
    ["created at the same time", Date.parse(CREATED), null],
    ["newer than the disconnect", Date.parse(CREATED) - 1, null],
  ])("a conversation %s", async (_n, at, expected) => {
    expect(await notice(at)).toBe(expected);
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("no known disconnect: nothing is read", async () => {
    expect(await notice(null)).toBeNull();
    expect(from).not.toHaveBeenCalled();
  });

  it.each([
    ["an error", () => row.mockResolvedValue({ data: null, error: { code: "42501" } })],
    ["no row", () => row.mockResolvedValue({ data: null, error: null })],
    ["a throw", () => row.mockRejectedValue(new Error("db"))],
  ])("%s: one warning without the conversation id, and no text", async (_n, arrange) => {
    arrange();
    expect(await notice(Date.parse(CREATED) + 1)).toBeNull();
    expect(h.warn).toHaveBeenCalledTimes(1);
    expect(JSON.stringify(h.warn.mock.calls[0][1])).not.toContain("c-1");
  });

  it("the text is fixed", () => {
    expect(WORKSPACE_FILES_NOTICE).toMatch(/^## Workspace files notice\n/);
    expect(WORKSPACE_FILES_NOTICE).toContain("may be a fresh copy");
    expect(WORKSPACE_FILES_NOTICE).toContain("Do not recreate earlier files or changes without asking the user first.");
  });
});
