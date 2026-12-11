import { lstatSync, writeFileSync, unlinkSync } from "fs";
import { join } from "path";
import { randomBytes } from "crypto";
import type { IncomingMessage, ServerResponse } from "http";
import { countWorkspaceDirsAt } from "./session-metrics";
import { reportSilentFallback } from "./observability";
import { hasProxyMarkers, isLoopbackHost, isLoopbackPeer } from "./loopback";
import { getProxyStatus, type ProxyStatus } from "./proxy-listener-status";
import { resolveHostId } from "./host-identity";
import { createChildLogger } from "./logger";

const log = createChildLogger("readiness");

// Deep-readiness (#5966, ADR-068 Sharp Edge C1; extended by #13365 PR-3b).
// `/health` is liveness-only (hardcoded status:"ok" + a SHARED-Supabase probe) —
// neither signal reflects whether the RESPONDING host's own `/workspaces` block
// volume is mounted and populated, or whether WORKTREE_ROOT and $HOME/.claude
// reside on that same LUKS block device. On the ADR-068 multi-host topology each
// web host serves its own host-local `/workspaces`, so a bare web-2 (empty/unmounted,
// not in rotation) returns 200/status:ok — a routing lie. This module answers "can
// THIS host actually serve?" so the drain/undrain tooling (and, at GA, the LB
// pre-pool check) can gate live weight on it. `/health` stays untouched — this is a
// SEPARATE endpoint, physically enforcing the "no mount coupling on /health"
// invariant the blue-green amendment requires (shared Supabase → body coupling
// would eject the sole live origin on a DB blip).
//
// Fail-closed everywhere: any uncertainty (stat error, missing root, symlink,
// unexpected throw) → ready:false. A false 2xx on a bare host is a workspace-gone
// incident; a false 503 on web-1 drains the origin. Both are single-user-
// incident class, so every ambiguous branch resolves to not-ready.

export interface ReadinessResponse {
  ready: boolean;
  checks: {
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
    // #13365 (R-PR3-PROD-ENFORCE): raw WORKTREE_ROOT is a real directory (not a
    // symlink) sharing st_dev with WORKSPACES_ROOT (both bind-mounted from the
    // host LUKS volume /dev/mapper/workspaces).
    worktrees_on_luks: boolean;
    // #13365: raw WORKTREE_ROOT accepts an O_EXCL write+unlink probe.
    worktrees_writable: boolean;
    // #13365 (R-PR3-CLAUDE-MOUNT): BOTH $HOME/.claude and $HOME/.claude/projects
    // are real directories (not symlinks) sharing st_dev with WORKSPACES_ROOT.
    transcripts_on_luks: boolean;
    // #13365: BOTH $HOME/.claude and $HOME/.claude/projects accept an O_EXCL
    // write+unlink probe.
    transcripts_writable: boolean;
  };
  // NON-GATING (#12167): what this host's session relay is actually bound to. It is
  // deliberately NOT part of `ready`: web-1 has no relay bind or TLS material, so
  // folding it in would make web-1 permanently not-ready and break luks-monitor.
  // The off-host bind proof is the `relay_probe` warn line (proxy-listener-status).
  proxy: ProxyStatus;
}

const ALL_CHECKS_FALSE: ReadinessResponse["checks"] = {
  workspaces_writable: false,
  workspaces_populated: false,
  worktrees_on_luks: false,
  worktrees_writable: false,
  transcripts_on_luks: false,
  transcripts_writable: false,
};

type LuksDriftReason =
  | "worktrees_luks_not_on_luks"
  | "worktrees_luks_not_writable";

const LUKS_DRIFT_COOLDOWN_MS = 15 * 60 * 1000;
const _lastLuksDriftEmitMs = new Map<LuksDriftReason, number>();

function getWorkspacesRoot(): string {
  return process.env.WORKSPACES_ROOT || "/workspaces";
}

// Raw env/default — NEVER workspaceEffectiveRoot() (a flag-collapsed root when
// GIT_DATA_STORE_ENABLED=false would mask an unmounted WORKTREE_ROOT).
function getWorktreeRoot(): string {
  return process.env.WORKTREE_ROOT || "/var/lib/soleur/worktrees";
}

function getClaudeDir(): string {
  return join(process.env.HOME || "/home/soleur", ".claude");
}

// Strip trailing slashes before lstatSync so a symlink with a trailing slash
// (e.g. `/var/lib/soleur/worktrees/`) is inspected as the symlink itself, not
// dereferenced to its target directory. Empty strings stay empty so lstatSync
// fails closed with ENOENT instead of silently rewriting `""` to `"/"`.
function normalizeDirPath(p: string): string {
  if (!p) return "";
  return p.replace(/\/+$/, "") || "/";
}

function getDirDevice(target: string): number | null {
  try {
    const lst = lstatSync(normalizeDirPath(target));
    return !lst.isSymbolicLink() && lst.isDirectory() ? lst.dev : null;
  } catch {
    return null;
  }
}

// Fail-closed device comparison using lstatSync ONLY (rejects symlinks,
// trailing-slash symlinks, non-directories, missing targets, and stat errors).
export function isDirOnSameDevice(target: string, referenceDev: number): boolean {
  return getDirDevice(target) === referenceDev;
}

// Write+unlink a probe inside a directory ALREADY verified by getDev (non-null
// dev proves it is a real, non-symlink directory, avoiding a redundant lstatSync
// and refusing to probe missing/symlink/non-dir targets). The probe is a regular
// file (not a dir), so countWorkspaceDirsAt's isDirectory() filter excludes it
// from the populated count even in the window before unlink (there is no
// dotfile-name filter — the isDirectory() check is what saves it). Opened O_EXCL
// (`wx`) so it refuses to follow a final symlink and fails EEXIST rather than
// truncating a target (CWE-59/CWE-377 defense-in-depth); `created` guards
// unlinkSync so an EEXIST failure never deletes a pre-existing file. FAIL CLOSED
// on any error.
function isVerifiedDirWritable(dir: string, dev: number | null): boolean {
  if (dev === null) return false;
  const probe = join(
    normalizeDirPath(dir),
    `.readyz-probe-${randomBytes(6).toString("hex")}`,
  );
  let created = false;
  try {
    writeFileSync(probe, "", { flag: "wx" });
    created = true;
    return true;
  } catch {
    return false;
  } finally {
    if (created) {
      try {
        unlinkSync(probe);
      } catch {
        /* best-effort cleanup — a racing sweep may have removed it;
           either way the writable verdict is already decided. */
      }
    }
  }
}

// Host tag for observability emits — never throws even on first-boot or canary
// containers where resolveHostId() throws in production without a verified key.
// Strictly returns "unknown" on error — NEVER falls back to unverified raw
// SOLEUR_HOST_KEY (#12910).
function safeHostTag(): string {
  try {
    const id = resolveHostId().trim();
    if (id) return id;
  } catch {
    /* fail closed to "unknown" — never interpolate unverified env text */
  }
  return "unknown";
}

// Per-reason rate-limited Sentry drift mirror when production LUKS enforcement
// fails. Routes through `sentry_alert.workspaces_luks_drift`
// (`feature == "workspaces-luks"` AND `op == "workspaces-luks-drift"`).
// Keyed by `LuksDriftReason` so `worktrees_luks_not_writable` never suppresses
// `worktrees_luks_not_on_luks`; backward clock jumps (`now < last`) do not
// extend suppression. Passes rawErr=null to preserve the #8629 pino-mirror
// non-dedupe invariant.
function maybeEmitLuksDrift(checks: ReadinessResponse["checks"]): void {
  const reason: LuksDriftReason =
    !checks.worktrees_on_luks || !checks.transcripts_on_luks
      ? "worktrees_luks_not_on_luks"
      : "worktrees_luks_not_writable";
  const now = Date.now();
  const last = _lastLuksDriftEmitMs.get(reason);
  if (last !== undefined && now >= last && now - last < LUKS_DRIFT_COOLDOWN_MS) {
    return;
  }
  _lastLuksDriftEmitMs.set(reason, now);
  const host = safeHostTag();
  reportSilentFallback(null, {
    feature: "workspaces-luks",
    op: "workspaces-luks-drift",
    message: `worktrees/transcripts LUKS readiness check failed (${reason})`,
    tags: { host, reason },
    extra: { checks, enforced: true, host, reason },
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
// `opts.getDev` is an injectable test seam (mirroring `handleReadyzRequest`'s
// `build` seam) so unit tests can deterministically exercise cross-device
// (`st_dev`) mismatches on single-filesystem runners; production uses default.
export function buildReadinessResponse(opts?: {
  getDev?: (target: string) => number | null;
}): ReadinessResponse {
  try {
    // Resolve every root fresh per call (never module-cached) so runtime env
    // overrides and mount checks cannot split-brain.
    const getDev = opts?.getDev ?? getDirDevice;
    const workspacesRoot = getWorkspacesRoot();
    const worktreeRoot = getWorktreeRoot();
    const claudeDir = getClaudeDir();
    const claudeProjectsDir = join(claudeDir, "projects");

    // Single lstatSync pass per directory (4 calls total instead of 8).
    const wsDev = getDev(workspacesRoot);
    const wtDev = getDev(worktreeRoot);
    const claudeDev = getDev(claudeDir);
    const claudeProjectsDev = getDev(claudeProjectsDir);

    const workspaces_writable = isVerifiedDirWritable(workspacesRoot, wsDev);
    const workspaces_populated = isWorkspacesPopulated(workspacesRoot);

    const worktrees_on_luks =
      wsDev !== null && wtDev !== null && wtDev === wsDev;
    const worktrees_writable = isVerifiedDirWritable(worktreeRoot, wtDev);
    const transcripts_on_luks =
      wsDev !== null &&
      claudeDev !== null &&
      claudeProjectsDev !== null &&
      claudeDev === wsDev &&
      claudeProjectsDev === wsDev;
    const transcripts_writable =
      claudeDev !== null &&
      claudeProjectsDev !== null &&
      isVerifiedDirWritable(claudeDir, claudeDev) &&
      isVerifiedDirWritable(claudeProjectsDir, claudeProjectsDev);

    const checks: ReadinessResponse["checks"] = {
      workspaces_writable,
      workspaces_populated,
      worktrees_on_luks,
      worktrees_writable,
      transcripts_on_luks,
      transcripts_writable,
    };

    // R-PR3-PROD-ENFORCE: unconditional in production, independent of
    // GIT_DATA_STORE_ENABLED. `ready` is host-local volume state ONLY; the
    // proxy block never gates it.
    const enforceLuks = process.env.NODE_ENV === "production";
    const luksOk =
      worktrees_on_luks &&
      worktrees_writable &&
      transcripts_on_luks &&
      transcripts_writable;
    const ready = workspaces_writable && workspaces_populated && (!enforceLuks || luksOk);

    // Silent on benign web-2 (workspaces_populated=false with all 4 LUKS checks true).
    if (enforceLuks && !luksOk) {
      maybeEmitLuksDrift(checks);
    }

    return { ready, checks, proxy: getProxyStatus() };
  } catch {
    return {
      ready: false,
      checks: { ...ALL_CHECKS_FALSE },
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
          checks: { ...ALL_CHECKS_FALSE },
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
  const enforceLuks = process.env.NODE_ENV === "production";
  const host = safeHostTag();
  log.warn(
    { event: "worktrees_luks_probe", enforced: enforceLuks ? 1 : 0, host, ...r.checks },
    `worktrees_luks_probe enforced=${enforceLuks ? 1 : 0} host=${host} worktrees_on_luks=${r.checks.worktrees_on_luks} worktrees_writable=${r.checks.worktrees_writable} transcripts_on_luks=${r.checks.transcripts_on_luks} transcripts_writable=${r.checks.transcripts_writable} workspaces_writable=${r.checks.workspaces_writable} workspaces_populated=${r.checks.workspaces_populated}`,
  );
  if (!r.ready) {
    reportSilentFallback(null, {
      feature: "workspaces-mount",
      op: "boot-readiness",
      message: "workspaces not ready at boot",
      extra: { checks: r.checks, workspacesRoot: getWorkspacesRoot() },
    });
  }
}
