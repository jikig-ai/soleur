// #7226 review (tdr P2) — the startup pin line is WIRED into the real boot path.
//
// A source regex over server/index.ts matched a commented-out call and an `if (false)`
// wrapper alike. This test instead imports the boot module itself, with every heavy
// dependency replaced, lets `app.prepare()` resolve, and asserts the boot callback
// actually invoked `logGitDataHostKeyPinAtStartup` exactly once.

import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

const h = vi.hoisted(() => ({
  logPin: vi.fn(),
  bootStarted: vi.fn(),
  listen: vi.fn(),
  startClock: vi.fn(),
  stopClock: vi.fn(),
  reporterStartMock: vi.fn(),
  order: [] as string[],
  failWaitingSaves: vi.fn(() => {
    h.order.push("failWaitingSavesForShutdown");
    return 2;
  }),
  logWarn: vi.fn(),
  startPushReaper: vi.fn(),
  stopPushReaper: vi.fn(),
  // Settles only when the test calls it, so the order does not depend on how long the steps before the wait take.
  releasePushDirs: () => {},
  finishPushShutdown: vi.fn(() => {
    h.order.push("finishApprovedPushShutdown");
    return new Promise<void>((resolve) => {
      h.releasePushDirs = resolve;
    });
  }),
  installCrashHandlers: vi.fn((_opts?: { onFatal?: () => void }) => {}),
  denyFlush: vi.fn(() => {
    h.order.push("denyFlush");
  }),
  sentryFlush: vi.fn(async () => {
    h.order.push("sentryFlush");
    return true;
  }),
}));

vi.mock("../sentry.server.config", () => ({}));
vi.mock("@sentry/nextjs", () => ({ captureMessage: vi.fn(), flush: h.sentryFlush }));
vi.mock("next", () => ({
  default: () => {
    h.order.push("next");
    return {
      prepare: () => {
        h.order.push("prepare");
        return Promise.resolve();
      },
      getRequestHandler: () => vi.fn(),
    };
  },
}));
vi.mock("http", async (importOriginal) => ({
  ...(await importOriginal<typeof import("http")>()),
  createServer: () => ({
    listen: h.listen,
    close: vi.fn(),
    closeAllConnections: vi.fn(),
    closeIdleConnections: vi.fn(),
  }),
}));
vi.mock("ws", () => ({ WebSocket: { OPEN: 1 } }));
vi.mock("../server/ws-handler", () => ({
  setupWebSocket: () => ({ clients: new Set() }),
  attachProxiedSession: vi.fn(),
}));
vi.mock("../server/session-proxy", () => ({
  createProxyServer: () => {
    h.order.push("createProxyServer");
    return null;
  },
}));
// #9137 — the exec-step receiver is a TLS listener; inert-by-mock like the relay.
vi.mock("../server/inngest-exec-receiver", () => ({
  startInngestExecReceiver: () => null,
}));
// #12289 — the hello key is read (and deleted from process.env) at boot, before anything can spawn.
vi.mock("../server/proxy-tls", () => ({
  logProxyCertExpiryAtStartup: vi.fn(),
  loadProxyHelloKeys: vi.fn(() => {
    h.order.push("loadProxyHelloKeys");
    return { current: null, acceptAlso: null };
  }),
}));
// #12288 — SIGTERM flushes the open deny window before the process goes away.
vi.mock("../server/proxy-deny-report", () => ({ denyReporter: { flush: h.denyFlush } }));
vi.mock("../server/stream-replay-buffer", () => ({ streamReplayBuffer: { clearAll: vi.fn() } }));
vi.mock("@/lib/types", () => ({ WS_CLOSE_CODES: { SERVER_GOING_AWAY: 1001 } }));
vi.mock("../server/agent-runner", () => ({
  abortAllSessions: vi.fn(() => {
    h.order.push("abortAllSessions");
  }),
  cleanupOrphanedConversations: () => Promise.resolve(),
  startInactivityTimer: vi.fn(),
  startStuckActiveReaper: vi.fn(),
}));
vi.mock("../server/cc-dispatcher", () => ({
  activeCcQueryCount: vi.fn(() => 0),
  drainCcQueriesForShutdown: vi.fn(() => {
    h.order.push("drainCcQueriesForShutdown");
  }),
  startCcIdleReaper: vi.fn(),
}));
// #8211 — the counts-only live-session reporter is armed once at boot.
vi.mock("../server/quiet-window", () => ({
  startQuietWindowReporter: (...a: unknown[]) => {
    h.reporterStartMock(...a);
    return setTimeout(() => {}, 0);
  },
}));
// #14597 - the real registry (its first shutdown step is what the test observes); the file system half is a double.
vi.mock("../server/approved-push-reaper", () => ({
  startApprovedPushReaper: h.startPushReaper,
  stopApprovedPushReaper: h.stopPushReaper,
  finishApprovedPushShutdown: h.finishPushShutdown,
}));
// The last step before the wait for the push directories.
vi.mock("../server/kb-semantic-service", () => ({
  disposeHostedKbSemanticRuntime: vi.fn(async () => {
    h.order.push("disposeKbSemantic");
  }),
}));
vi.mock("../server/api-messages", () => ({ handleConversationMessages: vi.fn() }));
// The real egress-forwarder's boot reaper scans /proc and deletes token
// files on a live host — a unit test must never touch it.
vi.mock("../server/egress-forwarder", () => ({
  reapOrphanEgressForwarders: vi.fn(),
  spawnEgressForwarder: vi.fn(),
  teardownEgressForwarder: vi.fn(),
  hasEgressForwarder: vi.fn(() => false),
  egressForwarderWorkspaceId: vi.fn(() => undefined),
}));
vi.mock("../server/worktree-write-lease", () => ({
  releaseAllHeldLeases: vi.fn(),
  readWorktreeLeaseCensus: vi.fn(),
  formatWorktreeLeaseCensusLine: vi.fn(),
}));
vi.mock("../server/logger", () => {
  const child = () => ({ info: vi.fn(), warn: h.logWarn, error: vi.fn(), debug: vi.fn(), child });
  return { createChildLogger: child, default: child() };
});
vi.mock("../server/crash-handlers", () => ({ installCrashHandlers: h.installCrashHandlers }));
vi.mock("../server/plugin-mount-check", () => ({ verifyPluginMountOnce: vi.fn() }));
vi.mock("../server/single-replica-assertion", () => ({
  // First call in the boot callback: proves the callback ran at all.
  assertSingleReplicaInvariant: h.bootStarted,
}));
vi.mock("../server/team-workspace-boot", () => ({ emitTeamWorkspaceInviteBootBreadcrumb: vi.fn() }));
vi.mock("../server/git-data-replication", () => ({
  logGitDataHostKeyPinAtStartup: h.logPin,
  failWaitingSavesForShutdown: h.failWaitingSaves,
}));
vi.mock("../server/health", () => ({
  buildHealthResponse: vi.fn(),
  buildInternalMetricsResponse: vi.fn(),
  writeHealthResponse: vi.fn(),
}));
vi.mock("../server/readiness", () => ({
  handleReadyzRequest: vi.fn(),
  verifyWorkspacesMountOnce: vi.fn(),
}));
vi.mock("../server/loopback", () => ({ isLoopbackHost: vi.fn(), hasProxyMarkers: vi.fn() }));
vi.mock("@/server/inngest/send-with-retry", () => ({ sendInngestWithRetry: vi.fn() }));
vi.mock("@/server/observability", () => ({ reportSilentFallback: vi.fn() }));
// #8495: the watchdog dispatch clock is armed at boot and stopped on SIGTERM.
vi.mock("../server/watchdog-dispatch-clock", () => ({
  startWatchdogDispatchClock: (...a: unknown[]) => {
    h.startClock(...a);
    return { stop: h.stopClock };
  },
}));

import { ApprovedPushEndedError, beginApprovedPushRun } from "../server/approved-push-runs";

describe("server/index.ts boot — git-data host-key pin line (#7226 AC16)", () => {
  let processOn: ReturnType<typeof vi.spyOn>;

  beforeEach(() => {
    vi.stubEnv("INNGEST_SIGNING_KEY", "");
    // The boot callback registers a SIGTERM handler; keep it off the test process.
    processOn = vi.spyOn(process, "on").mockImplementation(() => process);
  });

  afterEach(() => {
    processOn.mockRestore();
    vi.unstubAllEnvs();
  });

  it("the boot callback calls logGitDataHostKeyPinAtStartup exactly once", async () => {
    await import("../server/index");
    // Let `app.prepare().then(...)` run, and wait until the server reaches listen() —
    // i.e. the whole boot callback has executed, not merely started.
    await vi.waitFor(() => expect(h.listen).toHaveBeenCalledTimes(1));
    expect(h.bootStarted).toHaveBeenCalledTimes(1);
    expect(h.logPin).toHaveBeenCalledTimes(1);

    // #8211 / Vehicle #3 — the quiet-window reporter is armed exactly once, with both count sources,
    // hostBootReport, and prod-gated readLeaseCensus (undefined in test env).
    expect(h.reporterStartMock).toHaveBeenCalledTimes(1);
    const reporterDeps = h.reporterStartMock.mock.calls[0][0] as {
      readCounts: () => { ccQueries: number; legacySessions: number };
      readLeaseCensus?: unknown;
      hostBootReport?: { source: string; line: string };
    };
    expect(reporterDeps.readCounts()).toEqual({ ccQueries: 0, legacySessions: expect.any(Number) });
    expect(reporterDeps.readLeaseCensus).toBeUndefined();
    expect(reporterDeps.hostBootReport).toBeDefined();

    // #12289 — the hello key is loaded exactly once, before the relay listener is created.
    expect(h.order.filter((x) => x === "loadProxyHelloKeys")).toHaveLength(1);
    expect(h.order.indexOf("loadProxyHelloKeys")).toBeLessThan(h.order.indexOf("createProxyServer"));
    // ...and before next() is even constructed, so no child the framework spawns can inherit the key.
    expect(h.order.indexOf("next")).toBeGreaterThan(-1);
    expect(h.order.indexOf("loadProxyHelloKeys")).toBeLessThan(h.order.indexOf("next"));
    expect(h.order.indexOf("loadProxyHelloKeys")).toBeLessThan(h.order.indexOf("prepare"));

    // #8495 — the watchdog dispatch clock is armed exactly once, with defaults.
    expect(h.startClock).toHaveBeenCalledTimes(1);
    expect(h.startClock.mock.calls[0]).toEqual([]);
    // ...and SIGTERM stops it, synchronously (before the handler's first await).
    const sigterm = processOn.mock.calls.find((c: unknown[]) => c[0] === "SIGTERM")?.[1] as
      | (() => Promise<void>)
      | undefined;
    expect(sigterm).toBeTypeOf("function");
    const exit = vi.spyOn(process, "exit").mockImplementation((() => undefined) as never);
    try {
      // #14597 - the reaper of approved pushes starts at boot, without a host-identity condition.
      expect(h.startPushReaper).toHaveBeenCalledTimes(1);
      const ids = { userId: "u", conversationId: "c", workspaceId: "abcdef01-2222-4333-8444-5555555555ab" };
      const push = beginApprovedPushRun(ids);
      push.onShutdown = () => h.order.push("approvedPushLine");

      expect(h.stopClock).not.toHaveBeenCalled();
      expect(h.denyFlush).not.toHaveBeenCalled();
      void sigterm!();
      // Synchronously, before the first await: the run is ended and has reported, and no new one starts.
      expect(push.ended?.endedBy).toBe("shutdown");
      expect(() => beginApprovedPushRun(ids)).toThrow(ApprovedPushEndedError);
      expect(h.stopPushReaper).toHaveBeenCalledTimes(1);
      expect(h.order.filter((x) => x === "approvedPushLine")).toHaveLength(1);
      for (const later of ["abortAllSessions", "drainCcQueriesForShutdown", "finishApprovedPushShutdown"]) {
        expect(h.order.indexOf(later), later).toBeGreaterThan(h.order.indexOf("approvedPushLine"));
      }
      expect(h.stopClock).toHaveBeenCalledTimes(1);
      // #12288 — the deny reporter is flushed during the shutdown (before the final Sentry flush).
      await vi.waitFor(() => expect(h.denyFlush).toHaveBeenCalledTimes(1));
      // The process waits for the push directories (gone, or their time is up) before the final Sentry flush.
      await vi.waitFor(() => expect(h.order).toContain("disposeKbSemantic"));
      await new Promise((resolve) => setTimeout(resolve, 20));
      expect(h.order).not.toContain("sentryFlush");
      expect(exit).not.toHaveBeenCalled();
      h.releasePushDirs();
      await vi.waitFor(() => expect(exit).toHaveBeenCalled());
      // The deny summaries are queued BEFORE the final Sentry flush, or they are lost with the process.
      expect(h.order.indexOf("denyFlush")).toBeGreaterThan(-1);
      expect(h.order.indexOf("denyFlush")).toBeLessThan(h.order.indexOf("sentryFlush"));

      // #14696 — saves not pushed yet are marked and paged once, before any session is aborted, and the count
      // is logged.
      expect(h.failWaitingSaves).toHaveBeenCalledTimes(1);
      expect(h.order.indexOf("abortAllSessions")).toBeGreaterThan(-1);
      expect(h.order.indexOf("failWaitingSavesForShutdown")).toBeLessThan(h.order.indexOf("abortAllSessions"));
      expect(h.logWarn).toHaveBeenCalledWith(
        expect.objectContaining({ op: "git-data-shutdown-waiting-saves", count: 2 }),
        expect.any(String),
      );

      // A crash records them too.
      h.installCrashHandlers.mock.calls[0]![0]!.onFatal!();
      expect(h.failWaitingSaves).toHaveBeenCalledTimes(2);
    } finally {
      exit.mockRestore();
    }
  });
});
