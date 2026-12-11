/**
 * #11637 PR-3b2 review B2 (CLO L28(a), data-integrity P2-1): a live broker session's random-named CA bundle is removed when
 * the session closes, by the close hook every orderly close path runs (`handleCcCloseQuery`), keyed on the session's own ids.
 * A crash or restart skips this hook; the bundle it leaves is swept by the workspace's next `prepareBrokerSessionFiles`
 * (review D-N1, pinned in session-file-write.test.ts).
 */
import { describe, it, expect, vi, beforeEach } from "vitest";

process.env.NEXT_PUBLIC_SUPABASE_URL ??= "https://test.supabase.co";

const h = vi.hoisted(() => ({ release: vi.fn() }));

vi.mock("@anthropic-ai/claude-agent-sdk", () => ({ query: vi.fn(), tool: vi.fn(), createSdkMcpServer: vi.fn() }));
vi.mock("@sentry/nextjs", () => ({ captureException: vi.fn() }));
vi.mock("@/server/ws-handler", () => ({ sendToClient: vi.fn() }));
vi.mock("@/server/notifications", () => ({ notifyOfflineUser: vi.fn() }));
vi.mock("@/server/observability", () => ({
  reportSilentFallback: vi.fn(),
  warnSilentFallback: vi.fn(),
  mirrorWithDebounce: vi.fn(),
  __resetMirrorDebounceForTests: vi.fn(),
  MIRROR_DEBOUNCE_MS: 5 * 60 * 1000,
}));
vi.mock("@/server/logger", () => ({
  default: { info: vi.fn(), error: vi.fn(), warn: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({ info: vi.fn(), warn: vi.fn(), error: vi.fn() }),
}));
vi.mock("@/server/inflight-checkpoint", () => ({ checkpointInflightWorkForConversation: vi.fn(async () => {}) }));
vi.mock("@/server/broker-session-files", async (importOriginal) => ({
  ...(await importOriginal<typeof import("@/server/broker-session-files")>()),
  releaseBrokerSessionCa: (...a: unknown[]) => h.release(...a),
}));

import { handleCcCloseQuery, __resetDispatcherForTests } from "@/server/cc-dispatcher";

describe("the close hook removes the session's CA bundle", () => {
  beforeEach(() => {
    __resetDispatcherForTests();
    h.release.mockReset();
  });

  it.each([undefined, "disconnected", "stale-resume"] as const)("reason %s: releases (userId, conversationId) once", (reason) => {
    handleCcCloseQuery({ conversationId: "conv-ca", userId: "u-ca", ...(reason ? { reason } : {}) });
    expect(h.release).toHaveBeenCalledTimes(1);
    expect(h.release).toHaveBeenCalledWith("u-ca", "conv-ca");
  });
});
