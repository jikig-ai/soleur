import { describe, it, expect, vi, beforeEach } from "vitest";
import {
  __resetRepoStatusCooldownForTests,
  resolveNeedsReconnect,
  resolveRepoConnectionState,
} from "@/lib/repo-status";
import { resolveInstallationId } from "@/server/resolve-installation-id";
import { isCustomerInstallationBound } from "@/server/github/customer-bindings";
import { mirrorWarnWithDebounce } from "@/server/observability";

// `resolveNeedsReconnect` and `resolveRepoConnectionState` resolve server
// dependencies via dynamic imports. vitest intercepts dynamic imports too, so
// mocking the modules controls credential reads and observability mirrors.
vi.mock("@/server/resolve-installation-id", () => ({
  resolveInstallationId: vi.fn(),
}));

vi.mock("@/server/github/customer-bindings", () => ({
  isCustomerInstallationBound: vi.fn(),
}));

vi.mock("@/server/observability", () => ({
  mirrorWarnWithDebounce: vi.fn(),
}));

const mockResolve = vi.mocked(resolveInstallationId);
const mockIsBound = vi.mocked(isCustomerInstallationBound);
const mockMirrorWarn = vi.mocked(mirrorWarnWithDebounce);

describe("resolveNeedsReconnect", () => {
  beforeEach(() => {
    mockResolve.mockReset();
  });

  // AC1 — ready + NULL user column but a resolvable workspace install → the
  // workspace IS connected (org/workspace-shared install, ADR-044), so the
  // banner must NOT show. This is the bug: sync resumes via the workspace
  // credential while the old predicate read the always-NULL user column.
  it("is false for ready + null user install when workspace credential resolves", async () => {
    mockResolve.mockResolvedValue(987654);
    expect(await resolveNeedsReconnect("ready", null, "user-1")).toBe(false);
    expect(mockResolve).toHaveBeenCalledWith("user-1");
  });

  // AC2 — ready + NULL user column AND no resolvable workspace install → the
  // genuine #4706 silent-freeze class. The banner MUST still appear.
  // (verify-the-negative: the fix must not blind the alarm it backstops.)
  it("is true for ready + null user install when no workspace credential resolves", async () => {
    mockResolve.mockResolvedValue(null);
    expect(await resolveNeedsReconnect("ready", null, "user-1")).toBe(true);
    expect(mockResolve).toHaveBeenCalledWith("user-1");
  });

  it("is true for ready + undefined user install when no workspace credential resolves", async () => {
    mockResolve.mockResolvedValue(null);
    expect(await resolveNeedsReconnect("ready", undefined, "user-1")).toBe(true);
    // undefined must reach the RPC just like null — a regression that
    // short-circuits undefined before the RPC would skip the alarm check.
    expect(mockResolve).toHaveBeenCalledWith("user-1");
  });

  // Fail-loud contract: resolveInstallationId swallows the EXPECTED failures to
  // null itself (covered above), but a truly unexpected throw must propagate —
  // not be caught and swallowed to false (which would hide the #4706 freeze).
  it("propagates an unexpected credential-read rejection (fails loud, not swallowed to false)", async () => {
    mockResolve.mockRejectedValue(new Error("unexpected RPC failure"));
    await expect(resolveNeedsReconnect("ready", null, "user-1")).rejects.toThrow(
      "unexpected RPC failure",
    );
  });

  // AC3 — personal install set on the user column → connected, and the cheap
  // path short-circuits BEFORE the RPC (no redundant DB round-trip on the
  // common path).
  it("is false for ready + non-null user install WITHOUT resolving the workspace credential", async () => {
    expect(await resolveNeedsReconnect("ready", 12345, "user-1")).toBe(false);
    expect(mockResolve).not.toHaveBeenCalled();
  });

  it("is false for ready + bigint user install without resolving the workspace credential", async () => {
    expect(await resolveNeedsReconnect("ready", 12345n, "user-1")).toBe(false);
    expect(mockResolve).not.toHaveBeenCalled();
  });

  // AC4 — non-ready statuses short-circuit to false with no RPC, mirroring the
  // pure predicate's existing contract. it.each so a regression on a single
  // status reports the offending value rather than a bundled failure.
  it.each(["not_connected", "error", "cloning"])(
    "is false for non-ready status %s without resolving the workspace credential",
    async (status) => {
      expect(await resolveNeedsReconnect(status, null, "user-1")).toBe(false);
      expect(mockResolve).not.toHaveBeenCalled();
    },
  );

  it("is false for null repoStatus without resolving the workspace credential", async () => {
    expect(await resolveNeedsReconnect(null, null, "user-1")).toBe(false);
    expect(mockResolve).not.toHaveBeenCalled();
  });
});

describe("resolveRepoConnectionState", () => {
  beforeEach(() => {
    mockResolve.mockReset();
    mockIsBound.mockReset();
    mockMirrorWarn.mockReset();
    __resetRepoStatusCooldownForTests();
  });

  it("returns connectionNotEligible: true when ready + unbound installation", async () => {
    mockIsBound.mockResolvedValue("unbound");

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: true,
    });
    expect(mockResolve).not.toHaveBeenCalled();
    expect(mockIsBound).toHaveBeenCalledWith(4242);
    expect(mockMirrorWarn).not.toHaveBeenCalled();
  });

  it("returns both false when ready + bound installation", async () => {
    mockIsBound.mockResolvedValue("bound");

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(mockIsBound).toHaveBeenCalledWith(4242);
    expect(mockMirrorWarn).not.toHaveBeenCalled();
  });

  it("suppresses banner and emits debounced warning without installationId on unknown", async () => {
    mockIsBound.mockResolvedValue("unknown");

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(mockMirrorWarn).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-app",
        op: "repo-status-binding-unknown",
        extra: { state: "unknown" },
      }),
      "repo-status",
      "repo-status-binding-unknown",
    );
    const extra = mockMirrorWarn.mock.calls[0]?.[1]?.extra as Record<string, unknown>;
    expect(extra).not.toHaveProperty("installationId");
  });

  it("suppresses banner without duplicate Sentry mirror on AppCredentialsMissingError", async () => {
    const credErr = new Error("missing creds");
    credErr.name = "AppCredentialsMissingError";
    mockIsBound.mockRejectedValue(credErr);

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(mockMirrorWarn).not.toHaveBeenCalled();
  });

  it("suppresses banner and emits debounced warning on unexpected binding error", async () => {
    mockIsBound.mockRejectedValue(new TypeError("boom"));

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(mockMirrorWarn).toHaveBeenCalledWith(
      null,
      expect.objectContaining({
        feature: "github-app",
        op: "repo-status-binding-error",
        extra: { errName: "TypeError" },
      }),
      "repo-status",
      "repo-status-binding-error",
    );
  });

  it.each([0, -1, 0n, -1n, Number.NaN, 1.5, 9007199254740993n])(
    "suppresses banner and emits repo-status-invalid-id without calling binding check for invalid id %s",
    async (badId) => {
      expect(await resolveRepoConnectionState("ready", badId, "user-1")).toEqual({
        needsReconnect: false,
        connectionNotEligible: false,
      });
      expect(mockIsBound).not.toHaveBeenCalled();
      expect(mockMirrorWarn).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "github-app",
          op: "repo-status-invalid-id",
          extra: { errName: "InvalidInstallationId" },
        }),
        "repo-status",
        "repo-status-invalid-id",
      );
    },
  );

  it("enforces read-surface unknown cooldown so repeated calls during an outage skip redundant GitHub lookups", async () => {
    mockIsBound.mockResolvedValue("unknown");

    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: false,
    });
    expect(mockIsBound).toHaveBeenCalledTimes(1);
  });

  it("bounds slow binding lookups on read surfaces, enters cooldown, and recovers after TTL expiry", async () => {
    vi.useFakeTimers();
    try {
      mockIsBound.mockReturnValueOnce(new Promise(() => {}));
      const pending = resolveRepoConnectionState("ready", 4242, "user-1");
      await vi.advanceTimersByTimeAsync(1_000);
      expect(await pending).toEqual({
        needsReconnect: false,
        connectionNotEligible: false,
      });
      expect(mockMirrorWarn).toHaveBeenCalledWith(
        null,
        expect.objectContaining({
          feature: "github-app",
          op: "repo-status-binding-unknown",
        }),
        "repo-status",
        "repo-status-binding-unknown",
      );

      // Immediate follow-up stays in cooldown without re-hitting GitHub.
      expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
        needsReconnect: false,
        connectionNotEligible: false,
      });
      expect(mockIsBound).toHaveBeenCalledTimes(1);

      // After the 15s cooldown window expires, lookup resumes normally.
      mockIsBound.mockResolvedValueOnce("unbound");
      await vi.advanceTimersByTimeAsync(15_000);
      expect(await resolveRepoConnectionState("ready", 4242, "user-1")).toEqual({
        needsReconnect: false,
        connectionNotEligible: true,
      });
      expect(mockIsBound).toHaveBeenCalledTimes(2);
    } finally {
      vi.useRealTimers();
    }
  });

  it("coerces valid positive bigint installation ID to number", async () => {
    mockIsBound.mockResolvedValue("unbound");

    expect(await resolveRepoConnectionState("ready", 98765n, "user-1")).toEqual({
      needsReconnect: false,
      connectionNotEligible: true,
    });
    expect(mockIsBound).toHaveBeenCalledWith(98765);
  });

  it("returns needsReconnect: true without binding check when installation resolves to null", async () => {
    mockResolve.mockResolvedValue(null);

    expect(await resolveRepoConnectionState("ready", null, "user-1")).toEqual({
      needsReconnect: true,
      connectionNotEligible: false,
    });
    expect(mockResolve).toHaveBeenCalledWith("user-1");
    expect(mockIsBound).not.toHaveBeenCalled();
  });

  it("passes activeWorkspaceId through to resolveInstallationId once when provided", async () => {
    mockResolve.mockResolvedValue(555);
    mockIsBound.mockResolvedValue("unbound");

    expect(
      await resolveRepoConnectionState("ready", null, "user-1", "ws-team-1"),
    ).toEqual({
      needsReconnect: false,
      connectionNotEligible: true,
    });
    expect(mockResolve).toHaveBeenCalledTimes(1);
    expect(mockResolve).toHaveBeenCalledWith("user-1", "ws-team-1");
    expect(mockIsBound).toHaveBeenCalledWith(555);
  });

  it.each(["not_connected", "error", "cloning", null])(
    "returns both false for non-ready status %s without RPC or binding check",
    async (status) => {
      expect(await resolveRepoConnectionState(status, 4242, "user-1")).toEqual({
        needsReconnect: false,
        connectionNotEligible: false,
      });
      expect(mockResolve).not.toHaveBeenCalled();
      expect(mockIsBound).not.toHaveBeenCalled();
    },
  );
});
