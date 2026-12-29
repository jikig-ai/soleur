// #14806 (cto-ruling-pr-1b-1-review.md D4): the agent is told when its files may not be the ones the conversation worked with.
import { beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({ warn: vi.fn() }));
vi.mock("@/server/observability", () => ({ mirrorWarnWithDebounce: h.warn }));

import { WORKSPACE_FILES_NOTICE, workspaceFilesNotice } from "@/server/workspace-files-notice";

const CREATED = "2026-12-29T10:00:00.000Z";
const row = vi.fn();
const eq = vi.fn((_c: string, _v: string) => ({ maybeSingle: row }));
const from = vi.fn((_t: string) => ({ select: () => ({ eq }) }));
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
    expect([from.mock.calls, eq.mock.calls]).toEqual([[["conversations"]], [["id", "c-1"]]]);
    expect(h.warn).not.toHaveBeenCalled();
  });

  it("no known disconnect: nothing is read", async () => {
    expect(await notice(null)).toBeNull();
    expect(from).not.toHaveBeenCalled();
  });

  it.each([
    ["an error", "42501", () => row.mockResolvedValue({ data: null, error: { code: "42501" } })],
    ["an error without a code", "no-code", () => row.mockResolvedValue({ data: null, error: { code: "", message: "TypeError: fetch failed" } })],
    ["no row", "no-row", () => row.mockResolvedValue({ data: null, error: null })],
    ["a throw", "TypeError", () => row.mockRejectedValue(new TypeError("db"))],
  ])("%s: one warning with the cause, without the conversation id, and no text", async (_n, code, arrange) => {
    arrange();
    expect(await notice(Date.parse(CREATED) + 1)).toBeNull();
    expect(h.warn).toHaveBeenCalledTimes(1);
    expect(h.warn.mock.calls[0][1].extra).toEqual({ surface: "cc-dispatcher", code });
    expect(JSON.stringify(h.warn.mock.calls[0][1])).not.toContain("c-1");
  });

  it("a read that never answers does not hold up the start: it has a deadline", async () => {
    const timeout = vi.spyOn(AbortSignal, "timeout").mockReturnValue(AbortSignal.abort());
    // As the client answers: it resolves, with an empty code.
    const error = { code: "", message: "TimeoutError: The operation was aborted due to timeout" };
    row.mockReturnValue({ abortSignal: async () => ({ data: null, error }) });
    expect(await notice(Date.parse(CREATED) + 1)).toBeNull();
    expect(timeout.mock.calls).toEqual([[2_000]]);
    expect(h.warn.mock.calls[0][1].extra.code).toBe("timeout");
    timeout.mockRestore();
  });

  it("the text is the ruled one", () => {
    expect(WORKSPACE_FILES_NOTICE).toBe(
      "## Workspace files notice\nThe repository of this workspace was disconnected or changed after this conversation began. The files here may be a fresh copy, so files, edits and branches from earlier turns may no longer exist. Check that something exists before you refer to it or build on it. Do not say that an earlier change is in place unless you have checked. Do not recreate earlier files or changes without asking the user first.",
    );
  });
});
