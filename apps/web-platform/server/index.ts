// MUST be first import — before next, ws, or any app code.
// instrumentation.ts register() is NOT called by Next.js with custom servers.
import "../sentry.server.config";

import * as Sentry from "@sentry/nextjs";
import { createServer } from "http";
import next from "next";
import { parse } from "url";
import { WebSocket } from "ws";
import { setupWebSocket, attachProxiedSession } from "./ws-handler";
import { createProxyServer } from "./session-proxy";
import { startInngestExecReceiver } from "./inngest-exec-receiver";
import { loadProxyHelloKeys, logProxyCertExpiryAtStartup } from "./proxy-tls";
import { denyReporter } from "./proxy-deny-report";
import { ORIGIN_TLS_KEEPALIVE_TIMEOUT_MS, ORIGIN_TLS_REQUIRED_ENV, startOriginTlsListener } from "./origin-tls";
import { applyPlainHttpTimeouts } from "./http-timeouts";
import { streamReplayBuffer } from "./stream-replay-buffer";
import { WS_CLOSE_CODES } from "@/lib/types";
import {
  abortAllSessions,
  cleanupOrphanedConversations,
  startInactivityTimer,
  startStuckActiveReaper,
} from "./agent-runner";
import {
  activeCcQueryCount,
  drainCcQueriesForShutdown,
  startCcIdleReaper,
} from "./cc-dispatcher";
import { activeLegacySessionCount } from "./agent-session-registry";
import { startQuietWindowReporter } from "./quiet-window";
import { startProxyListenerReporter } from "./proxy-listener-status";
import { hostIdentityBootReport, isProdHostRun } from "./host-identity";
import {
  formatWorktreeLeaseCensusLine,
  readWorktreeLeaseCensus,
  releaseAllHeldLeases,
} from "./worktree-write-lease";
// feat-open-web-egress (#9534) — the orphan-forwarder reaper runs at BOOT,
// not lazily on first dispatch (getSoleurGoRunner): a dispatcher restart
// leaves the previous generation's forwarders reparented to init with live
// token files — waiting for the first dispatch leaves a window where dead
// sessions' credentials still authenticate at the gateway.
// GATED on SOLEUR_EGRESS_REAPER=1: only the dir-owning app containers (prod and
// the fresh-host start) set it. The deploy canary (ci-deploy.sh) runs this same
// server but neither mounts the dir nor sets the flag (ADR-278 canary isolation,
// pinned by lib/docker-run-tuple.py); the gate is the second layer — its /proc
// cannot see the prod forwarders, so an ungated sweep would mass-revoke the prod
// dispatcher's live tokens.
import { reapOrphanEgressForwarders } from "./egress-forwarder";
import { handleConversationMessages } from "./api-messages";
import { createChildLogger } from "./logger";
import { installCrashHandlers } from "./crash-handlers";
import { verifyPluginMountOnce } from "./plugin-mount-check";
import { assertSingleReplicaInvariant } from "./single-replica-assertion";
import { emitTeamWorkspaceInviteBootBreadcrumb } from "./team-workspace-boot";
import { failWaitingSavesForShutdown, logGitDataHostKeyPinAtStartup } from "./git-data-replication";
import { startSupabaseEdgeWarmer } from "./supabase-edge-warmer";
import {
  buildHealthResponse,
  buildInternalMetricsResponse,
  writeHealthResponse,
} from "./health";
import {
  handleReadyzRequest,
  verifyWorkspacesMountOnce,
  isWorkspacesPopulated,
} from "./readiness";
import { hasProxyMarkers, isLoopbackHost } from "./loopback";
import { verifyC4RenderSandboxOnce } from "./c4-render";
import { verifyAgentSandboxHardening } from "./agent-runner-sandbox-config";
import { startModelRelayAtBoot } from "./model-relay";
import { verifyOuterWrapInterpose } from "./agent-runner-query-options";
import { verifyOuterWrapRealizedIsolation } from "./agent-outer-wrap";
import { verifyBrokerMirrorBootPosture } from "./credential-broker/b1-seam";
import { startWatchdogDispatchClock } from "./watchdog-dispatch-clock";
import { startWorkspaceTreeErasureReconciler } from "./workspace-tree-erasure-reconciler";
import { startCarriedCopyReview } from "./carried-copy-review";
import { startWorkspaceTreeOrphanSweep } from "./workspace-tree-orphan-sweep";
import { startDsarExportTempReaper, stopDsarExportTempReaper } from "./dsar-workspace-source";
import { finishApprovedPushShutdown, startApprovedPushReaper, stopApprovedPushReaper } from "./approved-push-reaper";
import { beginApprovedPushShutdown } from "./approved-push-runs";
// NOTE: do NOT statically import "@/server/inngest/client" here — it throws at
// module-load when INNGEST_SIGNING_KEY is unset (client.ts), which would crash
// the server at startup in environments without Inngest configured (e2e CI,
// local dev). The self-arm below dynamic-imports it inside an INNGEST_SIGNING_KEY
// guard so the client only loads where Inngest is actually configured.
import { sendInngestWithRetry } from "@/server/inngest/send-with-retry";
import { reportSilentFallback } from "@/server/observability";

// isLoopbackHost (the /internal/metrics + /internal/readyz Host-header gate)
// lives in ./loopback — a leaf module shared with readiness.ts so the loopback
// logic has a single source of truth. See ./loopback for the CF-tunnel rationale.

const log = createChildLogger("startup");

/**
 * #14696 — see `failWaitingSavesForShutdown`. The count is logged even at 0, so "none waiting" reads differently from
 * "never reached". It leaves out the saves the drain below starts (#14713): 0 does not mean that nothing was lost.
 */
function recordUnpushedSaves(): void {
  const count = failWaitingSavesForShutdown();
  log.warn(
    { feature: "git-data-replication", op: "git-data-shutdown-waiting-saves", count },
    "git-data saves not pushed yet at shutdown",
  );
}

// #5417 — attribute crash-driven restarts. Installed at module scope (before any
// async server setup that could itself throw) so a fatal at any point is
// captured to Sentry and turned into a clean process.exit(1) restart instead of
// an un-attributable churn. sentry.server.config.ts disables Sentry's auto
// OnUncaughtException/OnUnhandledRejection integrations so these report once.
installCrashHandlers({ onFatal: recordUnpushedSaves });

// #14404 (CTO T43): OPENCODE_BROKER_ENCRYPTION_KEY belongs EXCLUSIVELY to the
// sibling `soleur-opencode-broker` container (UID 1002:1002). Fail closed at
// boot if it ever appears in the app container environment.
if (
  typeof process.env.OPENCODE_BROKER_ENCRYPTION_KEY === "string" &&
  process.env.OPENCODE_BROKER_ENCRYPTION_KEY.trim().length > 0
) {
  throw new Error(
    "FATAL: OPENCODE_BROKER_ENCRYPTION_KEY must never be present in soleur-web-platform environment (CTO T43)",
  );
}

// #12289 — read the relay hello keys (current and the verify-only slot, ADR-323 Decision 9) into module memory and
// delete both from process.env NOW, before the server can spawn any child process (a child spawned with the
// default or a spread environment would inherit them). Null values when the relay is not configured (dev / single host).
loadProxyHelloKeys();

const port = parseInt(process.env.PORT || "3000", 10);
const dev = process.env.NODE_ENV !== "production";
const app = next({ dev });
const handle = app.getRequestHandler();

app.prepare().then(() => {
  assertSingleReplicaInvariant();
  const relayStarted = startModelRelayAtBoot();
  verifyPluginMountOnce();
  // #5966 — one-shot boot-time deep-readiness mirror. verifyPluginMountOnce
  // above checks the PLUGIN mount, not /workspaces; this covers the host-local
  // workspace volume so a mis-mounted/read-only web-1 surfaces a Sentry event
  // at boot instead of only when a live request hits an empty /workspaces.
  verifyWorkspacesMountOnce();
  emitTeamWorkspaceInviteBootBreadcrumb();
  // #7226 — one warn-level line (git_data_pin=present fp=SHA256:… | absent | invalid):
  // the positive evidence that this release loaded the git-data host-key pin. Never throws.
  logGitDataHostKeyPinAtStartup();
  // #8978 — hold the Supabase edge (undici/TLS pool + PostgREST compute)
  // warm between requests; Phase-0 spans measured 20–38 s cold-upstream
  // stalls on per-request PostgREST/auth legs. Failure-tolerant, unref'd.
  // Deliberately NOT captured for the shutdown stop-list: unref'd + a
  // fire-and-forget 10 s-bounded tick can never block exit (unlike the
  // reaper/clock timers that ARE stopped below).
  startSupabaseEdgeWarmer();

  const server = createServer(async (req, res) => {
    const parsedUrl = parse(req.url!, true);

    // Health check for deployment
    if (parsedUrl.pathname === "/health") {
      // Status, headers and serialization live in writeHealthResponse (always
      // 200; the body is the paging and deploy-gate contract, see health.ts).
      writeHealthResponse(res, await buildHealthResponse());
      return;
    }

    // Internal metrics — host CPU/RAM + concurrent-session counts (#1052).
    // Gated to loopback Host to avoid exposing capacity signals to the public
    // (DoS-tuning feedback loop) or per-user counts (competitive scraping).
    // resource-monitor.sh curls http://127.0.0.1:3000/internal/metrics.
    if (parsedUrl.pathname === "/internal/metrics") {
      if (!isLoopbackHost(req.headers.host) || hasProxyMarkers(req.headers)) {
        res.writeHead(403, { "Content-Type": "application/json" });
        res.end(JSON.stringify({ error: "forbidden" }));
        return;
      }
      const metrics = await buildInternalMetricsResponse();
      res.writeHead(200, { "Content-Type": "application/json" });
      res.end(JSON.stringify(metrics));
      return;
    }

    // Deep-readiness (#5966, ADR-068 Sharp Edge C1). Unlike /health (liveness:
    // status:"ok" + shared-Supabase probe), this answers "can THIS host serve?"
    // — /workspaces writable + populated. Gated to the loopback transport peer
    // and returns 503 when the host cannot serve locally. All gating + the
    // fail-closed try/catch live in handleReadyzRequest (server/readiness.ts).
    if (parsedUrl.pathname === "/internal/readyz") {
      handleReadyzRequest(req, res);
      return;
    }

    // REST API: conversation message history
    const messagesMatch = parsedUrl.pathname?.match(
      /^\/api\/conversations\/([^/]+)\/messages$/,
    );
    if (messagesMatch && req.method === "GET") {
      handleConversationMessages(req, res, messagesMatch[1]);
      return;
    }

    handle(req, res, parsedUrl);
  });

  // #10479 (review of #12181): idle keep-alive must outlast Cloudflare's reuse of pooled origin connections.
  // Node's 5 s default closes them first, and Cloudflare then reuses a dead socket (intermittent 502/520) or
  // re-handshakes constantly. Same keep-alive constant as the :443 listener. The header phase is bounded explicitly by
  // applyPlainHttpTimeouts: 60 s for the headers inside a 300 s whole-request window (ADR-321 item 12, ruled by CTO agent
  // 2026-11-08). The earlier `headersTimeout = keepAlive + 5 s` assignment was inert: Node bounds the header phase by
  // min(headersTimeout, requestTimeout), so the operative cutoff was the inherited 300 s. The :443 listener keeps Node's
  // own 60 s default and assigns neither property (ruling R-A). Node sweeps on a 30 s interval, so the real cutoff is the
  // timeout plus up to 30 s. The canary is a health gate and does not exercise Cloudflare's connection reuse, so watch
  // the 502/520 rate after the deploy.
  server.keepAliveTimeout = ORIGIN_TLS_KEEPALIVE_TIMEOUT_MS;
  applyPlainHttpTimeouts(server);

  const wss = setupWebSocket(server, dev);

  // #10479 — the Cloudflare-to-origin TLS listener (strict SSL mode). Started inside the
  // `server.listen` callback below so both listeners come up together; inert (null) without valid
  // ORIGIN_TLS_* material and shares every handler with `server`. See ./origin-tls.
  let originTls: ReturnType<typeof startOriginTlsListener> = null;

  // #5274 Phase 3 Sub-PR 3.D (ADR-068 b2) — the OWNER host's private-net TLS
  // proxy listener. A session that lands on a non-owning web host is relayed
  // here (session-proxy.ts) and attached as a PRE-AUTHENTICATED native session
  // via `attachProxiedSession`. `createProxyServer` returns null in dev/
  // single-host (no PROXY_TLS material, SOLEUR_PROXY_BIND unset, no peer allowlist,
  // no usable hello key, a bad port, or a failed listen) — entirely inert, no throw. Log the long-lived cert's expiry once at startup (the only
  // expiry signal besides the Better Stack monitor).
  logProxyCertExpiryAtStartup();
  const proxyServer = createProxyServer({
    onProxiedSession: (proxiedWs, ctx) => {
      attachProxiedSession(proxiedWs, ctx).catch((err) => {
        reportSilentFallback(err, {
          feature: "control_plane_route",
          op: "proxied-attach",
          extra: { userId: ctx.userId, workspaceId: ctx.workspaceId },
        });
      });
    },
  });

  // #9137 (ADR-033 amendment 2026-11-10) — the exec host's private-TLS ingress
  // for forwarded Inngest step calls: sibling https listener on :8445 sharing
  // the app's own request handler (the origin-tls transport pattern — marked
  // POSTs to /api/inngest are re-emitted on `server`). Inert when the relay's
  // TLS material, private bind, or peer allowlist is absent — never throws.
  const execReceiver = startInngestExecReceiver({ httpServer: server });

  // Clean up conversations left in active/waiting_for_user from before restart
  cleanupOrphanedConversations().catch((err) => {
    log.error({ err }, "Failed to clean up orphaned conversations");
  });

  // Start periodic inactivity check (24h timeout, hourly checks)
  startInactivityTimer();

  // Start periodic stuck-active reaper (300s poll cadence, 240s slot-heartbeat
  // staleness threshold — SLOT_STALENESS_THRESHOLD_SECONDS, mig 133).
  // Defense-in-depth against the AC1 try/catch wrap:
  // catches process-killed-mid-stream + future regressions that strand
  // conversations at status='active'. See agent-runner.ts for the full
  // contract. Capture the timer so SIGTERM can stop it explicitly —
  // .unref() already prevents shutdown blocking, but explicit cleanup
  // avoids in-flight releaseSlot calls during shutdown.
  const stuckActiveReaperTimer = startStuckActiveReaper();

  // #5371 — start the cc-soleur-go idle reaper. `reapIdle()` existed on the
  // runner but nothing wired it at runtime, so idle cc queries persisted in
  // `activeQueries` until container restart (memory leak + a second
  // disconnect-class gap: a tab abandoned WITHOUT a socket close never fires
  // the ws-handler grace timer). Capture the timer so SIGTERM can stop it;
  // .unref() already prevents shutdown blocking (see startCcIdleReaper).
  const ccIdleReaperTimer = startCcIdleReaper();

  // #12910 + Vehicle #3 (Ref #14081) — which id the worktree write-lease places this
  // host under: one closed-grammar boot line (enums + boot_id + numeric server_id),
  // plus a Sentry event when the PROD container fell back off its verified var.web_hosts
  // key. Computed once here and shared with `startQuietWindowReporter` so the lease
  // census joins the exact boot report without a second call.
  const boot = hostIdentityBootReport();
  log.warn(
    { source: boot.source, bootId: boot.bootId, serverId: boot.numericServerId },
    boot.line,
  );
  if (boot.reportFallback) {
    reportSilentFallback(null, {
      feature: "host_identity",
      op: "resolveHostId.key-fallback",
      message: `${boot.line}: lease placement id is not the verified var.web_hosts key`,
      tags: { source: boot.source },
      extra: { source: boot.source },
    });
  }

  // #8211 / Vehicle #3 quiet-window — counts-only live agent-session read plus
  // prod-gated `worktree_lease_census` line joined to `host_identity` boot report.
  // Fixed-grammar pino WARN (`level >= 40`) per minute per host, unref'd and fenced.
  const quietWindowReporterTimer = startQuietWindowReporter({
    readCounts: () => ({
      ccQueries: activeCcQueryCount(),
      legacySessions: activeLegacySessionCount(),
    }),
    readLeaseCensus: isProdHostRun() ? () => readWorktreeLeaseCensus() : undefined,
    formatLeaseCensusLine: formatWorktreeLeaseCensusLine,
    hostBootReport: boot,
  });

  // #12167 — the relay reports its OWN bind: one fixed-grammar warn-level line per
  // minute (relay_probe proxy_state= addr= port= workspaces_populated=), read off-host
  // from Better Stack by host_name (no new HTTP endpoint). State is read at emit time;
  // the populated bit is the read-only readiness signal, never a write probe.
  const proxyListenerReporterTimer = startProxyListenerReporter({
    readWorkspacesPopulated: () => isWorkspacesPopulated(),
  });

  // #8495 / ADR-248 — the watchdog dispatch clock: fires workflow_dispatch for
  // the external Inngest watchdog (every 15 min) and the zot restart-loop alarm
  // (hourly), because GitHub Actions `schedule:` drops most of their ticks. Not
  // an Inngest function on purpose (it watches Inngest). Arms only on a deployed
  // host (NODE_ENV=production + SOLEUR_HOST_ID); the interval is unref'd, and
  // every tick is fenced so it can never take this process down.
  const watchdogClock = startWatchdogDispatchClock();

  // ── #13364 per-host Art. 17 loops (start) ──────────────────────────────────────────────────
  // The workspace-tree erasure reconciler (one tick at boot, then every 5 min) and the
  // report-only orphan sweep (10 min after boot, then every 6 h) run on EVERY web host; each
  // gates itself on describeHostIdentity().source === "web-host-key" (the deploy canary and an
  // unkeyed first-boot container work on nothing). Both unref'd and fenced; stopped on SIGTERM.
  // The #13366 DSAR export temp-dir reaper (every 1 h, removes `.dsar-export-*` dirs older than 2 h) is a
  // per-host loop of the same kind and gates itself the same way. Further per-host loops start here.
  const workspaceTreeErasureReconciler = startWorkspaceTreeErasureReconciler();
  const workspaceTreeOrphanSweep = startWorkspaceTreeOrphanSweep();
  // #14806: the working copies that a redeploy carried over. Gates itself like the two loops above.
  const carriedCopyReview = startCarriedCopyReview();
  startDsarExportTempReaper();
  // #14597: what an approved push left behind when its process stopped. Runs on every host, keyed or not.
  startApprovedPushReaper();
  // ── #13364 per-host Art. 17 loops (end) ────────────────────────────────────────────────────

  // Self-arm the one-time #4650 monitor-close oneshot (#4654). boot == deploy
  // (web-platform-release.yml restarts the container on every apps/web-platform/**
  // merge), so this re-fires each deploy; the stable event `id` dedups within
  // Inngest's window, and the handler's already-closed check is the cross-boot
  // idempotency guarantee. Future-`ts` delivery is the supported primitive; the
  // late-merge (past-`ts`) edge degrades gracefully (#4650 self-recovers via the
  // watchdog backstop). Guarded IIFE so even a synchronous throw routes to Sentry
  // rather than escaping as an unhandledRejection — under ADR-033 this oneshot
  // has NO Sentry monitor, so this catch is the only signal for a lost arm.
  // Only arm where Inngest is configured (prod). Absent the signing key (e2e CI,
  // local dev), skip entirely — there is no Inngest server to arm against, and
  // loading the client would throw at module-load.
  if (process.env.INNGEST_SIGNING_KEY) {
    void (async () => {
      try {
        const { inngest } = await import("@/server/inngest/client");
        await sendInngestWithRetry(
          () =>
            inngest.send({
              name: "oneshot/monitor-close-4650.fire",
              id: "oneshot-4650-close-2026-05-31-v1",
              ts: new Date("2026-05-31T09:00:00Z").getTime(),
              data: {
                issue: 4650,
                expected_date: "2026-05-31",
                actor: "platform" as const,
              },
            }),
          { feature: "oneshot-4650-arm", eventId: "oneshot-4650-close-2026-05-31-v1" },
        );
      } catch (err) {
        reportSilentFallback(err, {
          feature: "oneshot-4650-arm",
          op: "self-arm-send",
          message: "failed to arm oneshot-4650-monitor-close at boot",
        });
      }
    })();

    // Self-arm the one-time watchdog-recovery verifier (PR #4881 follow-up).
    // Fires at 2026-06-04 09:45 UTC (15 min after the daily 09:30 heartbeat) to
    // confirm the legal-audit/strategy-review false positives do NOT re-fire and
    // report community-monitor's genuine recovery to #2714. Same deploy-and-forget
    // contract as the 4650 arm above: stable event `id` dedups across re-deploys,
    // future-`ts` is the supported delivery primitive, and the oneshot has NO
    // Sentry monitor so this catch is the only signal for a lost arm.
    void (async () => {
      try {
        const { inngest } = await import("@/server/inngest/client");
        await sendInngestWithRetry(
          () =>
            inngest.send({
              name: "oneshot/heartbeat-recovery-verify.fire",
              id: "oneshot-heartbeat-recovery-verify-2026-06-04-v1",
              ts: new Date("2026-06-04T09:45:00Z").getTime(),
              data: {
                expected_date: "2026-06-04",
                actor: "platform" as const,
              },
            }),
          {
            feature: "oneshot-heartbeat-recovery-verify-arm",
            eventId: "oneshot-heartbeat-recovery-verify-2026-06-04-v1",
          },
        );
      } catch (err) {
        reportSilentFallback(err, {
          feature: "oneshot-heartbeat-recovery-verify-arm",
          op: "self-arm-send",
          message: "failed to arm oneshot-heartbeat-recovery-verify at boot",
        });
      }
    })();
  }

  server.listen(port, () => {
    originTls = startOriginTlsListener({ httpServer: server });
    // #9534 — reap orphaned forwarder processes + their gateway tokens before
    // serving dispatches (best-effort, never throws). Only on the owning
    // dispatcher — see the import comment.
    if (process.env.SOLEUR_EGRESS_REAPER === "1") {
      reapOrphanEgressForwarders();
    }
    // A REQUIRED start whose material is absent or invalid has already begun exiting (flush, then process.exit; a bind error
    // on :443 can still exit later, from its own handler): skip the ready log, startup event and probes on a process that is
    // dying, so they cannot report a healthy start. The reaper above stays first: it is idempotent cleanup the next boot needs.
    if (originTls === null && process.env[ORIGIN_TLS_REQUIRED_ENV] === "1") return;
    log.info({ port, env: dev ? "development" : "production" }, "Server ready");
    log.info({
      sentryConfigured: !!process.env.SENTRY_DSN,
      sentryEnvironment: process.env.NODE_ENV,
    }, "Sentry status");

    if (process.env.SENTRY_DSN) {
      // #5417 — tag the startup event so the restart-rate signal (the Sentry
      // "Server startup" issue) can be filtered/queried precisely: the
      // container-restart-monitor is the authoritative host-side rate alarm,
      // and AC12 reads this issue's stats API to verify the post-fix rate drop.
      Sentry.captureMessage(
        `Server startup v${process.env.BUILD_VERSION || "dev"}`,
        { level: "info", tags: { event_type: "server-startup" } },
      );
    }

    // #8696: prove the C4 render sandbox works in THIS container (real seccomp +
    // AppArmor) with one real fixture render. After listen and never awaited:
    // it spawns and takes ~4 s, and a throw must not reject app.prepare().
    // Report-only; it never gates a deploy (ADR-050 amendment).
    if (!dev) {
      void Promise.resolve()
        .then(verifyC4RenderSandboxOnce)
        .catch((err) =>
          reportSilentFallback(null, {
            feature: "c4-rerender",
            op: "sandbox-selfprobe",
            message: "c4 render sandbox self-probe threw",
            extra: { err: String(err) },
          }),
        );
      // #8752: the Agent SDK sandbox's hardening pair (enforced bwrap shim +
      // committed nested-userns filter artifact) is measured once here —
      // report-only like the C4 probe; it never gates a deploy.
      void Promise.resolve()
        .then(() => verifyAgentSandboxHardening())
        .catch((err) =>
          reportSilentFallback(null, {
            feature: "agent-sandbox",
            op: "sandbox-hardening-selfprobe",
            message: "agent sandbox hardening self-probe threw",
            extra: { err: String(err) },
          }),
        );
      // #5863: the outer-wrap interpose is installed ONLY when the rollout
      // flag is on — a flag-on-but-unwired build would silently run the CLI
      // unwrapped (the file-tool tier exposed). Same report-only fork.
      // It builds real session options, which need the relay; one that did not start has reported itself.
      void relayStarted
        .then((up) => (up ? verifyOuterWrapInterpose() : undefined))
        .catch((err) =>
          reportSilentFallback(null, {
            feature: "agent-sandbox",
            op: "outer-wrap-selfprobe",
            message: "agent sandbox outer-wrap self-probe threw",
            extra: { err: String(err) },
          }),
        );
      // #5863 T3.2 (opt-in): AGENT_OUTER_WRAP_BOOT_PROBE=1 runs the realized
      // mountns + shared payload once at boot inside the PROD container —
      // the file-cap posture measured where sessions will actually run.
      // NOTE: the probe is synchronous (spawnSync, 30s bound) — the resolved-
      // promise hop does not off-thread it, so flag-on stalls the event loop
      // up to ~30s once at boot. Opt-in-only by design; acceptable for a
      // bounded diagnostic, never enabled in the default rollout.
      void Promise.resolve()
        .then(() => verifyOuterWrapRealizedIsolation())
        .catch((err) =>
          reportSilentFallback(null, {
            feature: "agent-sandbox",
            op: "outer-wrap-realized-probe",
            message: "agent sandbox outer-wrap realized probe threw",
            extra: { err: String(err) },
          }),
        );
      // #13946 CPO P6-a / CTO-2 limb (1): if the broker env mirror is 1 while no
      // Flagsmith client is configured, emit reportBrokerFlagUnreadable("fell-back", true)
      // at boot so Sentry pages immediately instead of waiting for a live dispatch.
      // Report-only and non-throwing; /health stays untouched.
      void Promise.resolve()
        .then(verifyBrokerMirrorBootPosture)
        .catch((err) =>
          reportSilentFallback(null, {
            feature: "egress-chain",
            op: "broker-mirror-boot-selfprobe",
            message: "broker mirror boot self-probe threw",
            extra: { err: String(err) },
          }),
        );
    }
  });

  // Must be less than Docker stop --time (12s) to allow graceful drain before SIGKILL
  const SHUTDOWN_TIMEOUT_MS = 8_000;
  let shuttingDown = false;

  process.on("SIGTERM", async () => {
    if (shuttingDown) return;
    shuttingDown = true;

    // #14597: first and synchronous. No approved push starts from here on, preparing ones end, and each run prints its line.
    beginApprovedPushShutdown();

    log.info("SIGTERM received, starting graceful shutdown...");

    const forceExit = setTimeout(() => {
      log.warn("Shutdown timeout reached, forcing exit");
      server.closeAllConnections();
      originTls?.closeAllConnections();
      process.exit(1);
    }, SHUTDOWN_TIMEOUT_MS);
    forceExit.unref();

    // Stop the stuck-active reaper before aborting sessions — otherwise an
    // in-flight reaper tick could issue releaseSlot writes during shutdown.
    clearInterval(stuckActiveReaperTimer);
    // #5371 — stop the cc idle reaper before draining for the same reason.
    clearInterval(ccIdleReaperTimer);
    clearInterval(quietWindowReporterTimer);
    clearInterval(proxyListenerReporterTimer);
    // #8495 — stop the watchdog dispatch clock (synchronous; an in-flight tick is
    // bounded at 90 s and the other web host covers its slot).
    watchdogClock.stop();
    // ── #13364 per-host Art. 17 loops: stop (an in-flight tick finishes on its own; nothing awaits it)
    workspaceTreeErasureReconciler.stop();
    workspaceTreeOrphanSweep.stop();
    carriedCopyReview.stop();
    stopDsarExportTempReaper();
    stopApprovedPushReaper();
    // ── #13364 per-host Art. 17 loops: stop (end)

    recordUnpushedSaves(); // before anything below can end the process

    // Abort all active agent sessions first — stops API credit consumption
    // and triggers the catch block which updates conversation status to "failed".
    abortAllSessions();
    // #5371 — drain in-flight cc-soleur-go queries on shutdown. Aborts
    // WITHOUT checkpoint (legacy abortAllSessions parity); the disconnect
    // grace-abort terminal (#5362) is what preserves uncommitted work. Log
    // the count so a stuck deploy can tell "drain ran, closed N" from "drain
    // never reached" without SSH.
    const drained = drainCcQueriesForShutdown();
    log.info({ drained }, "cc drain on shutdown");
    // At most 2 s for the runs that are ending and 2 s for what they leave; it runs next to the steps below. Never rejects.
    const approvedPushesGone = finishApprovedPushShutdown();
    // feat-stream-since-disconnect (#5273) — drain the in-memory replay buffer
    // on shutdown (process-local; nothing to persist). See ADR-059.
    streamReplayBuffer.clearAll();

    // #5274 PR B — gracefully release every worktree write-lease this host
    // holds so a surviving host reclaims immediately rather than waiting out the
    // 240s heartbeat expiry. Best-effort + bounded (allSettled, never throws);
    // a lease that fails to release simply expires. Inert when the lease path is
    // gated off (the registry is empty) — no git-data dependency at flag-off.
    await releaseAllHeldLeases();

    server.close();
    server.closeIdleConnections();
    originTls?.close();

    // #5274 3.D — stop accepting new proxied sessions from peer hosts. Inert
    // (null) in dev/single-host. In-flight proxied sessions drain via the wss
    // client-close loop below, same as native ones.
    if (proxyServer) proxyServer.close();
    // #9137 — stop accepting forwarded step calls from peer hosts. Inert
    // (null) wherever the receiver never started.
    if (execReceiver) execReceiver.close();
    // Emit the open deny-window summary events and the relay_hello_window line before the process goes
    // away: a deploy (docker stop) lands exactly while a roll-stagger burst of denies is in flight.
    denyReporter.flush();

    for (const client of wss.clients) {
      if (client.readyState === WebSocket.OPEN) {
        client.close(WS_CLOSE_CODES.SERVER_GOING_AWAY, "Server shutting down");
      }
    }

    // Stage 3 KB semantic (#13311, CTO T2-r): abort background indexing, close active
    // SQLite handles, clear vectorMatrixLru, and dispose ONNX embedder within 2s bound.
    try {
      const { disposeHostedKbSemanticRuntime } = await import("./kb-semantic-service");
      await disposeHostedKbSemanticRuntime();
    } catch {
      // Never block graceful shutdown.
    }

    await approvedPushesGone;
    await Sentry.flush(2_000);

    log.info("Graceful shutdown complete");
    process.exit(0);
  });
});
