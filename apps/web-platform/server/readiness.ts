import { lstatSync, statSync, writeFileSync, unlinkSync } from "fs";
import { join } from "path";
import { randomBytes } from "crypto";
import type { IncomingMessage, ServerResponse } from "http";
import { countWorkspaceDirsAt } from "./session-metrics";
import { reportSilentFallback } from "./observability";
import { hasProxyMarkers, isLoopbackHost, isLoopbackPeer } from "./loopback";
import { getProxyStatus, type ProxyStatus } from "./proxy-listener-status";
import { isGitDataStoreEnabled, workspaceEffectiveRoot } from "./workspace-resolver";
import logger from "./logger";

// Deep-readiness (#5966, ADR-068 Sharp Edge C1). `/health` is liveness-only
// (hardcoded status:"ok" + a SHARED-Supabase probe) — neither signal reflects
// whether the RESPONDING host's own `/workspaces` block volume is mounted and
// populated. On the ADR-068 multi-host topology each web host serves its own
// host-local `/workspaces`, so a bare web-2 (empty/unmounted, not in rotation)
// returns 200/status:ok — a routing lie. This module answers "can THIS host
// actually serve?" so the drain/undrain tooling (and, at GA, the LB pre-pool
// check) can gate live weight on it. `/health` stays untouched — this is a
// SEPARATE endpoint, physically enforcing the "no mount coupling on /health"
// invariant the blue-green amendment requires (shared Supabase → body coupling
// would eject the sole live origin on a DB blip).
//
// Fail-closed everywhere: any uncertainty (stat error, missing root, unexpected
// throw) → ready:false. A false 2xx on a bare host is a workspace-gone
// incident; a false 503 on web-1 drains the origin. Both are single-user-
// incident class, so every ambiguous branch resolves to not-ready.

export interface ReadinessChecks {
  // Host can create+unlink under WORKSPACES_ROOT — proves the volume is
  // mounted AND writable from inside the container. This is the ONLY signal
  // that actually works here: /workspaces is a docker `-v` bind mount over an
  // overlay root, so the classic st_dev mountpoint check is inert (always
  // distinct) and cannot detect a failed Hetzner volume attach (docker
  // auto-creates the source dir on the host root fs). A write probe catches
  // absent (ENOENT), read-only (EROFS), permission (EACCES) and I/O (EIO).
  workspaces_writable: boolean;
  // ≥1 host-local workspace dir (`.orphaned-`/`.cron`/`lost+found` excluded).
  // Rejects a fresh/empty volume that is writable but carries no state.
  workspaces_populated: boolean;
  // #13365 (ADR-068 addendum): in production with GIT_DATA_STORE_ENABLED=true,
  // WORKTREE_ROOT and $HOME/.claude/projects MUST be bind-mounted from the same
  // host LUKS volume (/dev/mapper/workspaces) that backs WORKSPACES_ROOT
  // (st_dev equality + non-symlink + O_EXCL write+unlink probe).
  worktrees_on_luks?: boolean;
  worktrees_writable?: boolean;
  transcripts_on_luks?: boolean;
  transcripts_writable?: boolean;
}

export interface ReadinessResponse {
  ready: boolean;
  checks: ReadinessChecks;
  // NON-GATING (#12167): what this host's session relay is actually bound to. It is
  // deliberately NOT part of `ready`: web-1 has no relay bind or TLS material, so
  // folding it in would make web-1 permanently not-ready and break luks-monitor.
  // The off-host bind proof is the `relay_probe` warn line (proxy-listener-status).
  proxy: ProxyStatus;
}

export interface ReadinessOptions {
  nodeEnv?: string;
  gitDataStoreEnabled?: boolean;
  workspacesRoot?: string;
  worktreeRoot?: string;
  transcriptsRoot?: string;
  statFn?: typeof statSync;
  lstatFn?: typeof lstatSync;
}

const WORKTREE_ROOT_FALLBACK = "/var/lib/soleur/worktrees";
const WORKTREES_LUKS_ALERT_COOLDOWN_MS = 5 * 60 * 1000;
let _lastWorktreesLuksAlertMs = 0;

export function __resetWorktreesLuksAlertForTests(): void {
  _lastWorktreesLuksAlertMs = 0;
}

function getWorkspacesRoot(): string {
  return process.env.WORKSPACES_ROOT || "/workspaces";
}

export function resolveTranscriptsRoot(env: NodeJS.ProcessEnv = process.env): string {
  return join(env.HOME || "/home/soleur", ".claude", "projects");
}

function resolveWorktreeRootForReadiness(options?: ReadinessOptions): string {
  if (options?.worktreeRoot) return options.worktreeRoot;
  if (isGitDataStoreEnabled()) return workspaceEffectiveRoot();
  return process.env.WORKTREE_ROOT || WORKTREE_ROOT_FALLBACK;
}

// Write+unlink a probe. The probe is a regular file (not a dir), so
// countWorkspaceDirsAt's isDirectory() filter excludes it from the populated
// count even in the window before unlink (there is no dotfile-name filter — the
// isDirectory() check is what saves it). Opened O_EXCL (`wx`) so it refuses to
// follow a final symlink and fails EEXIST rather than truncating a target
// (CWE-59/CWE-377 defense-in-depth); the 48-bit random name makes a collision
// with a real file a non-event. FAIL CLOSED on any error.
function isWorkspacesWritable(root: string): boolean {
  const probe = join(root, `.readyz-probe-${randomBytes(6).toString("hex")}`);
  try {
    writeFileSync(probe, "", { flag: "wx" });
    return true;
  } catch {
    return false;
  } finally {
    try {
      unlinkSync(probe);
    } catch {
      /* best-effort cleanup — the write may have failed, or a racing sweep
         removed it; either way the writable verdict is already decided. */
    }
  }
}

function probeSameDeviceAndWritable(
  targetRoot: string,
  workspacesDev: number | null,
  fns: { statFn: typeof statSync; lstatFn: typeof lstatSync },
): { onLuks: boolean; writable: boolean } {
  try {
    const lst = fns.lstatFn(targetRoot);
    if (lst.isSymbolicLink() || !lst.isDirectory()) {
      return { onLuks: false, writable: false };
    }
    const st = fns.statFn(targetRoot);
    const onLuks = workspacesDev !== null && st.dev === workspacesDev;
    const writable = isWorkspacesWritable(targetRoot);
    return { onLuks, writable };
  } catch {
    return { onLuks: false, writable: false };
  }
}

function formatWorktreesLuksProbeLine(checks: ReadinessChecks): string {
  return (
    `worktrees_luks_probe enforced=1` +
    ` worktrees_on_luks=${checks.worktrees_on_luks ? 1 : 0}` +
    ` worktrees_writable=${checks.worktrees_writable ? 1 : 0}` +
    ` transcripts_on_luks=${checks.transcripts_on_luks ? 1 : 0}` +
    ` transcripts_writable=${checks.transcripts_writable ? 1 : 0}`
  );
}

function hasWorktreesLuksFailure(checks: ReadinessChecks): boolean {
  return (
    checks.worktrees_on_luks === false ||
    checks.worktrees_writable === false ||
    checks.transcripts_on_luks === false ||
    checks.transcripts_writable === false
  );
}

function emitWorktreesLuksFailure(
  checks: ReadinessChecks,
  opts?: { worktreeRoot?: string; transcriptsRoot?: string; skipWarn?: boolean; nowMs?: number },
): void {
  const now = opts?.nowMs ?? Date.now();
  if (_lastWorktreesLuksAlertMs !== 0 && now - _lastWorktreesLuksAlertMs < WORKTREES_LUKS_ALERT_COOLDOWN_MS) {
    return;
  }
  _lastWorktreesLuksAlertMs = now;
  if (!opts?.skipWarn) {
    logger.warn(formatWorktreesLuksProbeLine(checks));
  }
  reportSilentFallback(null, {
    feature: "workspaces-luks",
    op: "workspaces-luks-drift",
    message: "worktrees or session transcripts not on LUKS volume or not writable",
    tags: {
      reason: "worktrees_luks_not_mounted",
      worktrees_on_luks: String(checks.worktrees_on_luks),
      worktrees_writable: String(checks.worktrees_writable),
      transcripts_on_luks: String(checks.transcripts_on_luks),
      transcripts_writable: String(checks.transcripts_writable),
    },
    extra: {
      worktree_root: opts?.worktreeRoot ?? resolveWorktreeRootForReadiness(),
      transcripts_root: opts?.transcriptsRoot ?? resolveTranscriptsRoot(),
    },
  });
}

// Read-only populated signal (no write probe, nothing written to disk): the one
// definition shared by the readyz builder and the per-minute relay_probe line.
// It counts the legacy /workspaces root only, never WORKTREE_ROOT (per-user git-data
// worktrees, #8211), so a relay_probe `workspaces_populated=0` on a host whose turns all
// run from WORKTREE_ROOT is expected and is not by itself a relay defect (#12910: web-2).
// /internal/readyz still reports `ready:false` there by design (ready = writable AND
// populated), and the LUKS scripts that read readyz rely on that.
export function isWorkspacesPopulated(root: string = getWorkspacesRoot()): boolean {
  return countWorkspaceDirsAt(root) > 0;
}

// Never throws — any internal error resolves to ready:false (fail-closed). The
// route handler wraps this too (belt-and-suspenders), but keeping the builder
// itself total means the boot mirror and any future caller are equally safe.
export function buildReadinessResponse(options?: ReadinessOptions): ReadinessResponse {
  try {
    // Resolve the root ONCE and pass it into BOTH signals — do NOT call
    // getActiveWorkspaceCount() (it reads a module-load cached root, which would
    // split-brain with the `root` the write probe uses).
    const root = options?.workspacesRoot ?? getWorkspacesRoot();
    const workspaces_writable = isWorkspacesWritable(root);
    const workspaces_populated = isWorkspacesPopulated(root);
    const enforceWorktreesLuks =
      (options?.nodeEnv ?? process.env.NODE_ENV) === "production" &&
      (options?.gitDataStoreEnabled ?? isGitDataStoreEnabled());

    if (!enforceWorktreesLuks) {
      // `ready` is host-local volume state ONLY; the proxy block never gates it.
      const ready = workspaces_writable && workspaces_populated;
      return { ready, checks: { workspaces_writable, workspaces_populated }, proxy: getProxyStatus() };
    }

    const statFn = options?.statFn ?? statSync;
    const lstatFn = options?.lstatFn ?? lstatSync;
    let workspacesDev: number | null = null;
    try {
      const wsLst = lstatFn(root);
      if (!wsLst.isSymbolicLink() && wsLst.isDirectory()) {
        workspacesDev = statFn(root).dev;
      }
    } catch {
      workspacesDev = null;
    }

    const worktreeRoot = resolveWorktreeRootForReadiness(options);
    const transcriptsRoot = options?.transcriptsRoot ?? resolveTranscriptsRoot();
    const wt = probeSameDeviceAndWritable(worktreeRoot, workspacesDev, { statFn, lstatFn });
    const tr = probeSameDeviceAndWritable(transcriptsRoot, workspacesDev, { statFn, lstatFn });

    const checks: ReadinessChecks = {
      workspaces_writable,
      workspaces_populated,
      worktrees_on_luks: wt.onLuks,
      worktrees_writable: wt.writable,
      transcripts_on_luks: tr.onLuks,
      transcripts_writable: tr.writable,
    };
    const ready =
      workspaces_writable &&
      workspaces_populated &&
      wt.onLuks &&
      wt.writable &&
      tr.onLuks &&
      tr.writable;
    return { ready, checks, proxy: getProxyStatus() };
  } catch {
    return {
      ready: false,
      checks: { workspaces_writable: false, workspaces_populated: false },
      proxy: getProxyStatus(),
    };
  }
}

// Handle GET /internal/readyz. Loopback-gated: mount/topology state is
// attacker-useful (DoS-tuning, cluster-shape scraping). Behind the CF tunnel the
// socket peer is loopback for ALL relayed traffic, so the Host-header clause
// (isLoopbackHost) is the load-bearing boundary for tunnel traffic; the
// transport-peer clause (isLoopbackPeer) additionally blocks direct off-host TCP
// to the port (the firewall's job too). Both must hold — see ./loopback. On-host
// consumers (drain/undrain tooling, GA pre-pool check) therefore MUST run on
// loopback with a loopback Host header, not probe readyz as a direct off-host LB
// healthcheck.
//
// CONTAINER TOPOLOGY: the prod app runs on the DEFAULT docker bridge with
// `-p 0.0.0.0:3000:3000` (ci-deploy.sh — NOT `--network host`), so a HOST-side
// `curl 127.0.0.1:3000/internal/readyz` arrives with the docker bridge gateway
// (e.g. 172.17.0.1) as its peer, NOT loopback → 403. The on-host ops probes fix
// this by running INSIDE the container (`docker exec … curl 127.0.0.1:3000/...`,
// see workspaces-luks-emit.sh:wl_probe_readyz), where the peer is a genuine
// 127.0.0.1. Do NOT "simplify" by widening isLoopbackPeer to accept the bridge
// gateway: under docker's default userland-proxy the gateway is ALSO the source
// of genuine off-host traffic through the published port, so accepting it would
// collapse this boundary to the attacker-controlled Host header alone.
//
// FAIL CLOSED: the ENTIRE body (gate included) is wrapped so any throw becomes a
// 503, never an escaped uncaught throw → installCrashHandlers() → process.exit(1),
// which would *restart* live web-1 (strictly worse than a 503). `build` is
// injectable purely for testing the catch path; production callers use the default.
export function handleReadyzRequest(
  req: IncomingMessage,
  res: ServerResponse,
  build: () => ReadinessResponse = buildReadinessResponse,
): void {
  try {
    const peerLoopback = isLoopbackPeer(req.socket?.remoteAddress);
    if (!peerLoopback || !isLoopbackHost(req.headers.host) || hasProxyMarkers(req.headers)) {
      res.writeHead(403, { "Content-Type": "application/json" });
      res.end(JSON.stringify({ error: "forbidden" }));
      return;
    }
    const readiness = build();
    if (hasWorktreesLuksFailure(readiness.checks)) {
      emitWorktreesLuksFailure(readiness.checks);
    }
    res.writeHead(readiness.ready ? 200 : 503, {
      "Content-Type": "application/json",
    });
    res.end(JSON.stringify(readiness));
  } catch {
    if (!res.headersSent) {
      res.writeHead(503, { "Content-Type": "application/json" });
      res.end(
        JSON.stringify({
          ready: false,
          checks: { workspaces_writable: false, workspaces_populated: false },
          proxy: getProxyStatus(),
        }),
      );
    }
  }
}

// Latched one-shot boot-time readiness check. verifyPluginMountOnce covers the
// PLUGIN mount, NOT /workspaces (it passes on a bare volume), so a mis-mounted /
// read-only web-1 would otherwise be invisible until a request hit it. This is
// the async/push observability layer the pull-only readyz endpoint lacks: one
// Sentry event at boot, no LB-poll flood. Latched so repeat calls do not flap.
let _bootChecked = false;
export function verifyWorkspacesMountOnce(): void {
  if (_bootChecked) return;
  _bootChecked = true;
  const r = buildReadinessResponse();
  if (r.checks.worktrees_on_luks !== undefined) {
    // Positive in-container liveness proof on BOTH web-1 and web-2 (#13365).
    logger.warn(formatWorktreesLuksProbeLine(r.checks));
    if (hasWorktreesLuksFailure(r.checks)) {
      emitWorktreesLuksFailure(r.checks, { skipWarn: true });
    }
  }
  if (!r.ready) {
    reportSilentFallback(null, {
      feature: "workspaces-mount",
      op: "boot-readiness",
      message: "workspaces not ready at boot",
      extra: { checks: r.checks, workspacesRoot: getWorkspacesRoot() },
    });
  }
}
