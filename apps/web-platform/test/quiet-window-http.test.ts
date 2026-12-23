import { describe, it, expect, vi, beforeEach } from "vitest";
import type { NewAgentSessionsPausedRead } from "@/lib/feature-flags/server";

// #8211 / Vehicle #3 (`web1-freeze-admission-prerequisite`, Ref #14081) —
// the shared HTTP refusal used by POST /api/repo/setup and /api/repo/create.
// Contract: null (proceed) ONLY on authoritative paused:false; otherwise 503 +
// Retry-After + stable `code` + static maintenance message + WARN breadcrumb
// (level >= 40) with hashed userId only. Zero synthetic exemption; fail-CLOSED on
// unknown or throwing flag read.

const {
  mockReadPausedDetailed,
  mockLogInfo,
  mockDefaultLogWarn,
  mockChildLogWarn,
  mockWarnSilentFallback,
  mockMirrorWarnWithDebounce,
  mockInfoSilentFallback,
} = vi.hoisted(() => ({
  mockReadPausedDetailed: vi.fn<() => Promise<NewAgentSessionsPausedRead>>(),
  mockLogInfo: vi.fn(),
  mockDefaultLogWarn: vi.fn(),
  mockChildLogWarn: vi.fn(),
  mockWarnSilentFallback: vi.fn(),
  mockMirrorWarnWithDebounce: vi.fn(),
  mockInfoSilentFallback: vi.fn(),
}));

vi.mock("@/lib/feature-flags/server", () => ({
  readNewAgentSessionsPausedDetailed: mockReadPausedDetailed,
}));
vi.mock("@/server/observability", () => ({
  warnSilentFallback: mockWarnSilentFallback,
  mirrorWarnWithDebounce: mockMirrorWarnWithDebounce,
  infoSilentFallback: mockInfoSilentFallback,
  reportSilentFallback: vi.fn(),
}));
vi.mock("@/server/userid-pseudonymize", () => ({
  hashUserIdValue: (id: string) => `h:${id}`,
}));
vi.mock("@/server/logger", () => ({
  default: { info: mockLogInfo, warn: mockDefaultLogWarn, error: vi.fn(), debug: vi.fn() },
  createChildLogger: () => ({
    info: mockLogInfo,
    warn: mockChildLogWarn,
    error: vi.fn(),
    debug: vi.fn(),
  }),
}));

import { quietWindowRefusal } from "@/server/quiet-window-http";
import * as quietWindowMod from "@/server/quiet-window";
import {
  QUIET_WINDOW_MESSAGE,
  __resetQuietWindowCountersForTests,
} from "@/server/quiet-window";
import { QUIET_WINDOW_CODE } from "@/lib/repo-connect-codes";

const AUTH_OFF: NewAgentSessionsPausedRead = { status: "authoritative", paused: false };
const AUTH_ON: NewAgentSessionsPausedRead = { status: "authoritative", paused: true };

beforeEach(() => {
  vi.clearAllMocks();
  __resetQuietWindowCountersForTests();
});

describe("quietWindowRefusal", () => {
  it("authoritative paused:false -> null: the route proceeds", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_OFF);
    await expect(quietWindowRefusal("repo-setup", "hash")).resolves.toBeNull();
    expect(mockDefaultLogWarn).not.toHaveBeenCalled();
    expect(mockChildLogWarn).not.toHaveBeenCalled();
    expect(mockLogInfo).not.toHaveBeenCalled();
  });

  it("authoritative paused:true -> 503 with Retry-After, stable code and static message only", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    const res = await quietWindowRefusal("repo-create", "hash");
    expect(res).not.toBeNull();
    expect(res!.status).toBe(503);
    expect(res!.headers.get("Retry-After")).toBe("300");
    expect(await res!.json()).toEqual({ error: QUIET_WINDOW_MESSAGE, code: QUIET_WINDOW_CODE });
  });

  it("logs a WARN breadcrumb (never info) with surface and pseudonymised id, never raw id", async () => {
    mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
    await quietWindowRefusal("repo-setup", "raw-user-1");
    expect(mockLogInfo).not.toHaveBeenCalled();
    expect(mockDefaultLogWarn).toHaveBeenCalledTimes(1);
    expect(mockDefaultLogWarn.mock.calls[0][0]).toMatchObject({
      feature: "quiet-window",
      op: "refuse-http",
      surface: "repo-setup",
      userIdHash: "h:raw-user-1",
    });
    expect(JSON.stringify(mockDefaultLogWarn.mock.calls[0][0])).not.toContain('"raw-user-1"');
  });

  it("synthetic exemption is disabled: even the configured UUID is refused 503", async () => {
    const exempt = "0b8f6f1e-3c1d-4a53-9a55-5b6f7c8d9e01";
    const original = process.env.QUIET_WINDOW_EXEMPT_USER_ID;
    process.env.QUIET_WINDOW_EXEMPT_USER_ID = exempt;
    try {
      mockReadPausedDetailed.mockResolvedValue(AUTH_ON);
      const resExempt = await quietWindowRefusal("repo-setup", exempt);
      expect(resExempt).not.toBeNull();
      expect(resExempt!.status).toBe(503);
      const resOther = await quietWindowRefusal("repo-setup", "1c9a7a2f-4d2e-4b64-8b66-6c7a8d9e0f12");
      expect(resOther).not.toBeNull();
      expect(resOther!.status).toBe(503);
    } finally {
      if (original === undefined) delete process.env.QUIET_WINDOW_EXEMPT_USER_ID;
      else process.env.QUIET_WINDOW_EXEMPT_USER_ID = original;
    }
  });

  it.each(["no-client", "fallback", "stale", "error"] as const)(
    "unknown flag reason=%s fails CLOSED (503) and logs WARN with op=refuse-http",
    async (reason) => {
      mockReadPausedDetailed.mockResolvedValue({ status: "unknown", reason });
      const res = await quietWindowRefusal("repo-setup", "raw-user-2");
      expect(res).not.toBeNull();
      expect(res!.status).toBe(503);
      expect(res!.headers.get("Retry-After")).toBe("300");
      expect(mockLogInfo).not.toHaveBeenCalled();
      expect(mockDefaultLogWarn).toHaveBeenCalledWith(
        expect.objectContaining({
          feature: "quiet-window",
          op: "refuse-http",
          surface: "repo-setup",
          userIdHash: "h:raw-user-2",
        }),
        expect.any(String),
      );
    },
  );

  it("a throwing flag read fails CLOSED (503) and logs WARN with op=refuse-http", async () => {
    mockReadPausedDetailed.mockRejectedValue(new Error("flagsmith down"));
    const res = await quietWindowRefusal("repo-setup", "raw-user-3");
    expect(res).not.toBeNull();
    expect(res!.status).toBe(503);
    expect(res!.headers.get("Retry-After")).toBe("300");
    expect(mockLogInfo).not.toHaveBeenCalled();
    expect(mockDefaultLogWarn).toHaveBeenCalledWith(
      expect.objectContaining({
        feature: "quiet-window",
        op: "refuse-http",
        surface: "repo-setup",
        userIdHash: "h:raw-user-3",
      }),
      expect.any(String),
    );
  });

  it("a throwing newAgentSessionsRefused hits quietWindowRefusal catch (op=refuse-http-error), returns 503, logs WARN, and mirrors to Sentry", async () => {
    const spy = vi
      .spyOn(quietWindowMod, "newAgentSessionsRefused")
      .mockRejectedValueOnce(new Error("gate crashed"));
    try {
      const res = await quietWindowRefusal("repo-create", "raw-user-4");
      expect(res).not.toBeNull();
      expect(res!.status).toBe(503);
      expect(res!.headers.get("Retry-After")).toBe("300");
      expect(mockLogInfo).not.toHaveBeenCalled();
      expect(mockDefaultLogWarn).toHaveBeenCalledWith(
        expect.objectContaining({
          feature: "quiet-window",
          op: "refuse-http-error",
          surface: "repo-create",
          userIdHash: "h:raw-user-4",
        }),
        expect.any(String),
      );
      expect(mockMirrorWarnWithDebounce).toHaveBeenCalledWith(
        expect.any(Error),
        expect.objectContaining({
          feature: "quiet-window",
          op: "refuse-http-error",
          extra: { surface: "repo-create" },
        }),
        "quiet-window",
        "quiet-window:refuse-http-error",
      );
    } finally {
      spy.mockRestore();
    }
  });

  it("the code constant is the stable wire value the connect-repo page maps", () => {
    expect(QUIET_WINDOW_CODE).toBe("quiet_window");
  });
});
