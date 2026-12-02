// Per-host workspace-tree erasure reconciler (#13364, ADR: request ledger + per-host done rows).
//
// Runs in-process on EVERY web host (Inngest calls one SDK URL, so no cron reaches each host). Each
// tick, on a host whose identity source is `web-host-key`:
//   1. pause flag `workspace-tree-erasure-reconciler-paused` (getRuntimeFlag, ANON_IDENTITY) -> do nothing;
//   2. root proof (CTO A-P3) -> on failure work on nothing, write no done row, Sentry `root-unverified`;
//   3. list the requests lacking this host's done row; for each, through the ONE chokepoint
//      `reapIfOwnerGone`: owner-gone proof (TRUE only; any error / non-boolean = not gone), then the
//      live-member guard (a lease this host holds, or a workspace_members row), then
//      `reapWorkspaceTenantArtifacts`, then mark done. Any failure writes no done row;
//   4. finalize against the runtime roster (empty/invalid roster -> `roster-empty`, nothing finalized);
//   5. age read: 20d / 28d escalation (re-emitted at most hourly per tier), 24 h stale-owner warning.
// Every event goes under the existing op `workspace-tree-erasure` (rule
// art17_workspace_tree_erasure_incomplete) with a `kind` tag (CTO B-2). The tick line is plain non-JSON
// stdout (vector.toml drops pino JSON below level 40). Never logs or tags a workspace id.

import { randomBytes } from "node:crypto";
import { lstatSync, readdirSync, unlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { createServiceClient } from "@/lib/supabase/service";
import { ANON_IDENTITY, getRuntimeFlag } from "@/lib/feature-flags/server";
import { reportSilentFallback } from "./observability";
import { describeHostIdentity } from "./host-identity";
import { loadHostRoster } from "./host-roster";
import { holdsWorktreeLeaseFor } from "./worktree-write-lease";
import { reapWorkspaceTenantArtifacts } from "./workspace";
import { WORKSPACE_TREE_ERASURE_OP } from "./workspace-reap-error";
import {
  finalizeWorkspaceTreeErasure,
  listWorkspaceTreeErasureOpen,
  markWorkspaceTreeErasureDone,
  WORKSPACE_TREE_ERASURE_HOST_KEY_RE,
  WorkspaceTreeLedgerAbsentError,
  workspaceTreeErasureOpenAges,
  workspaceTreeErasureOwnerGone,
  type Rpc,
} from "./workspace-tree-erasure-ledger";

/** The op every event here is emitted under (= ART17_WORKSPACE_TREE_ERASURE_OP in account-delete.ts). */
export const WORKSPACE_TREE_ERASURE_RECONCILER_OP = WORKSPACE_TREE_ERASURE_OP;
export const WORKSPACE_TREE_ERASURE_RECONCILER_FEATURE = "workspace-tree-erasure-reconciler";
export const WORKSPACE_TREE_ERASURE_PAUSE_FLAG = "workspace-tree-erasure-reconciler-paused" as const;

/** Every `kind` tag value this PR emits under the op (account-delete emits `ledger-write-failed`). */
export const WORKSPACE_TREE_ERASURE_KINDS = [
  "escalation-20d",
  "escalation-28d",
  "ledger-write-failed",
  "roster-empty",
  "roster-mismatch",
  "request-stale-owner",
  "table-absent",
  "identity-unverified",
  "root-unverified",
] as const;
export type WorkspaceTreeErasureKind = (typeof WORKSPACE_TREE_ERASURE_KINDS)[number];

export const RECONCILER_INTERVAL_MS = 5 * 60_000;
export const RECONCILER_BATCH = 25;
export const AGES_LIMIT = 100;
export const ESCALATION_20D_SECONDS = 20 * 86_400;
export const ESCALATION_28D_SECONDS = 28 * 86_400;
/** Each escalation tier re-emits at most once per hour per process (cron-git-data-erasure-redrive.ts). */
export const ESCALATION_REPEAT_MS = 60 * 60_000;
/** A live owner holding a request row past this is an aborted delete cascade. */
export const STALE_OWNER_WARN_AFTER_SECONDS = 24 * 3_600;
export const STALE_OWNER_REPEAT_MS = 24 * 60 * 60_000;

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;


export type RootProof = { ok: true } | { ok: false; reason: string };

/** The readiness write/unlink probe (server/readiness.ts): O_EXCL file, unlinked at once. */
function writable(dir: string): boolean {
  const probe = join(dir, `.readyz-probe-${randomBytes(6).toString("hex")}`);
  try {
    writeFileSync(probe, "", { flag: "wx" });
    return true;
  } catch {
    return false;
  } finally {
    try {
      unlinkSync(probe);
    } catch {
      /* the verdict is already decided */
    }
  }
}

function realDir(p: string): boolean {
  try {
    const st = lstatSync(p);
    return st.isDirectory() && !st.isSymbolicLink();
  } catch {
    return false;
  }
}

/**
 * Root proof before a missing entry may count as success (CTO A-P3, refined at plan review).
 * WORKSPACES_ROOT (volume-backed): a real dir, writable, holding at least one UUID workspace dir (a
 * failed attach shows up as an empty dir). WORKTREE_ROOT (image dir, wiped each redeploy): a real dir
 * and writable; empty is fine. A transcripts dir that is absent under an existing $HOME is proven empty.
 */
export function proveReapRoots(env: NodeJS.ProcessEnv = process.env): RootProof {
  const ws = (env.WORKSPACES_ROOT || "/workspaces").replace(/\/+$/, "");
  const wt = (env.WORKTREE_ROOT || "/var/lib/soleur/worktrees").replace(/\/+$/, "");
  if (!realDir(ws)) return { ok: false, reason: "workspaces_root_not_dir" };
  if (!writable(ws)) return { ok: false, reason: "workspaces_root_not_writable" };
  let populated = false;
  try {
    for (const e of readdirSync(ws, { withFileTypes: true })) {
      if (e.isDirectory() && UUID_RE.test(e.name)) {
        populated = true;
        break;
      }
    }
  } catch {
    return { ok: false, reason: "workspaces_root_unreadable" };
  }
  if (!populated) return { ok: false, reason: "workspaces_root_empty" };
  if (!realDir(wt)) return { ok: false, reason: "worktree_root_not_dir" };
  if (!writable(wt)) return { ok: false, reason: "worktree_root_not_writable" };
  const home = env.HOME;
  if (home) {
    const projects = join(home, ".claude", "projects");
    try {
      const st = lstatSync(projects);
      if (!st.isDirectory() && !st.isSymbolicLink()) return { ok: false, reason: "transcripts_not_dir" };
    } catch (err) {
      if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") return { ok: false, reason: "transcripts_unreadable" };
      if (!realDir(home)) return { ok: false, reason: "home_not_dir" };
    }
  }
  return { ok: true };
}

/** Roster keys of the done-row shape. Anything else makes the roster invalid (finalizes nothing). */
export function rosterKeys(env: NodeJS.ProcessEnv = process.env): { keys: string[]; valid: boolean } {
  const keys = Object.keys(loadHostRoster(env)).sort();
  const valid = keys.length > 0 && keys.every((k) => WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(k));
  return { keys, valid };
}

export interface ReconcilerDeps {
  service: () => Rpc & { from: ReturnType<typeof createServiceClient>["from"] };
  identity: () => { id: string; source: string };
  roster: () => { keys: string[]; valid: boolean };
  paused: () => Promise<boolean>;
  rootProof: () => RootProof;
  reap: (id: string) => Promise<void>;
  holdsLease: (id: string) => boolean;
  now: () => number;
  emitLine: (line: string) => void;
  report: typeof reportSilentFallback;
  build: string;
}

export function defaultReconcilerDeps(): ReconcilerDeps {
  return {
    service: () => createServiceClient(),
    identity: () => describeHostIdentity(),
    roster: () => rosterKeys(),
    paused: () => getRuntimeFlag(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY),
    rootProof: () => proveReapRoots(),
    reap: (id) => reapWorkspaceTenantArtifacts(id),
    holdsLease: (id) => holdsWorktreeLeaseFor(id),
    now: () => Date.now(),
    emitLine: (line) => process.stdout.write(`${line}\n`),
    report: reportSilentFallback,
    build: process.env.BUILD_SHA || "dev",
  };
}

/** Process-local once-per-window state (one reconciler per process). */
interface EmitState {
  once: Set<string>;
  lastAt: Map<string, number>;
}

export function newEmitState(): EmitState {
  return { once: new Set(), lastAt: new Map() };
}

function emit(
  deps: ReconcilerDeps,
  kind: WorkspaceTreeErasureKind,
  message: string,
  tags: Record<string, string> = {},
  extra: Record<string, unknown> = {},
): void {
  try {
    deps.report(null, {
      feature: WORKSPACE_TREE_ERASURE_RECONCILER_FEATURE,
      op: WORKSPACE_TREE_ERASURE_RECONCILER_OP,
      message: `workspace tree erasure: ${kind}: ${message}`,
      tags: { kind, ...tags },
      extra,
    });
  } catch {
    // reporting must never stop the loop
  }
}

function emitOncePerProcess(deps: ReconcilerDeps, st: EmitState, kind: WorkspaceTreeErasureKind, message: string, tags?: Record<string, string>): void {
  if (st.once.has(kind)) return;
  st.once.add(kind);
  emit(deps, kind, message, tags);
}

function emitAtMostEvery(
  deps: ReconcilerDeps,
  st: EmitState,
  key: string,
  everyMs: number,
  kind: WorkspaceTreeErasureKind,
  message: string,
  tags?: Record<string, string>,
): void {
  const last = st.lastAt.get(key);
  const now = deps.now();
  if (last !== undefined && now - last < everyMs) return;
  st.lastAt.set(key, now);
  emit(deps, kind, message, tags);
}

export type ReapVerdict = "reaped" | "not_gone" | "proof_error" | "live" | "reap_failed";

/**
 * THE chokepoint (Guard 5): `reapWorkspaceTenantArtifacts` is reached from the reconciler only here,
 * only after `workspace_tree_erasure_owner_gone(id)` returned exactly TRUE in this call and the
 * live-member guard passed. Any RPC error, throw or non-boolean result means no reap.
 */
export async function reapIfOwnerGone(deps: ReconcilerDeps, service: ReturnType<ReconcilerDeps["service"]>, id: string): Promise<ReapVerdict> {
  let gone: boolean;
  try {
    gone = (await workspaceTreeErasureOwnerGone(service, id)) === true;
  } catch {
    return "proof_error";
  }
  if (!gone) return "not_gone";
  if (deps.holdsLease(id)) return "live";
  try {
    const { count, error } = await service
      .from("workspace_members")
      .select("workspace_id", { count: "exact", head: true })
      .eq("workspace_id", id);
    if (error || typeof count !== "number" || count > 0) return "live";
  } catch {
    return "live";
  }
  try {
    await deps.reap(id);
  } catch {
    return "reap_failed";
  }
  return "reaped";
}

export interface TickResult {
  ran: boolean;
  line?: string;
}

/** One reconciler tick. Never throws. */
export async function reconcileTick(deps: ReconcilerDeps, st: EmitState): Promise<TickResult> {
  let host: string;
  try {
    const ident = deps.identity();
    if (ident.source !== "web-host-key" || !WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)) {
      emitOncePerProcess(deps, st, "identity-unverified", "host identity is not a verified web-host key; the reconciler works on nothing", {
        source: ident.source,
      });
      return { ran: false };
    }
    host = ident.id;
  } catch {
    emitOncePerProcess(deps, st, "identity-unverified", "host identity is unresolved; the reconciler works on nothing", { source: "unresolved" });
    return { ran: false };
  }

  const counts = { open: 0, done: 0, failed: 0, skipped_live: 0, not_gone: 0, finalized: 0 };
  let rootWord = "ok";
  let paused = 0;
  let oldest = 0;
  const reasons = new Set<string>();
  const finish = (): TickResult => {
    const line =
      `workspace_tree_erasure_reconciler host=${host} build=${deps.build} open=${counts.open} done=${counts.done} ` +
      `failed=${counts.failed} skipped_live=${counts.skipped_live} not_gone=${counts.not_gone} finalized=${counts.finalized} ` +
      `root=${rootWord} paused=${paused} oldest_open_age_s=${oldest}` +
      (reasons.size ? ` reasons=${[...reasons].sort().join(",")}` : "");
    try {
      deps.emitLine(line);
    } catch {
      /* stdout gone: nothing to do */
    }
    return { ran: true, line };
  };

  try {
    if (await deps.paused()) {
      paused = 1;
      return finish();
    }
  } catch {
    // a flag read failure is treated as not paused (the flag defaults false)
  }

  let service: ReturnType<ReconcilerDeps["service"]>;
  try {
    service = deps.service();
  } catch {
    reasons.add("service_unavailable");
    return finish();
  }

  const proof = (() => {
    try {
      return deps.rootProof();
    } catch {
      return { ok: false, reason: "proof_threw" } as RootProof;
    }
  })();
  const roster = deps.roster();

  try {
    if (!proof.ok) {
      rootWord = "unverified";
      reasons.add(proof.reason);
      emit(deps, "root-unverified", "root proof failed; no request worked and no done row written this tick", {
        host,
        reason: proof.reason,
      });
    } else {
      const open = await listWorkspaceTreeErasureOpen(service, host, RECONCILER_BATCH);
      counts.open = open.length;
      for (const req of open) {
        const verdict = await reapIfOwnerGone(deps, service, req.workspaceId);
        if (verdict === "reaped") {
          try {
            await markWorkspaceTreeErasureDone(service, req.workspaceId, host);
            counts.done += 1;
          } catch {
            counts.failed += 1;
            reasons.add("mark_done_failed");
          }
        } else if (verdict === "live") {
          counts.skipped_live += 1;
        } else if (verdict === "not_gone") {
          counts.not_gone += 1;
        } else {
          counts.failed += 1;
          reasons.add(verdict);
        }
      }
    }

    if (!roster.valid) {
      emit(deps, "roster-empty", "host roster is empty or invalid; nothing finalized (done rows still written)", { host });
    } else {
      const fin = await finalizeWorkspaceTreeErasure(service, roster.keys);
      counts.finalized = fin.finalized;
      if (fin.mismatchHostKeys.length > 0) {
        emitAtMostEvery(deps, st, "roster-mismatch", ESCALATION_REPEAT_MS, "roster-mismatch", "a done row names a host outside the roster", {
          host,
          mismatch_hosts: fin.mismatchHostKeys.join(","),
        });
      }
    }

    const ages = await workspaceTreeErasureOpenAges(service, roster.valid ? roster.keys : [], AGES_LIMIT);
    oldest = ages.reduce((m, a) => Math.max(m, a.ageSeconds), 0);
    const gone = ages.filter((a) => a.ownerGone).sort((a, b) => b.ageSeconds - a.ageSeconds)[0];
    if (gone && gone.ageSeconds >= ESCALATION_20D_SECONDS) {
      const tier: WorkspaceTreeErasureKind = gone.ageSeconds >= ESCALATION_28D_SECONDS ? "escalation-28d" : "escalation-20d";
      emitAtMostEvery(deps, st, tier, ESCALATION_REPEAT_MS, tier, "an erasure request is still open on at least one roster host", {
        host,
        missing_hosts: gone.missingHostKeys.join(",") || "none",
        last_reason: [...reasons].sort().join(",") || (rootWord === "ok" ? "none" : "root_unverified"),
      });
    }
    if (ages.some((a) => !a.ownerGone && a.ageSeconds > STALE_OWNER_WARN_AFTER_SECONDS)) {
      emitAtMostEvery(deps, st, "request-stale-owner", STALE_OWNER_REPEAT_MS, "request-stale-owner", "a request older than 24 h still has live user rows (aborted delete cascade?)", { host });
    }
  } catch (err) {
    if (err instanceof WorkspaceTreeLedgerAbsentError) {
      reasons.add("table_absent");
      emitOncePerProcess(deps, st, "table-absent", "the workspace-tree erasure ledger is absent; tick skipped", { host });
    } else {
      reasons.add("rpc_error");
    }
  }
  return finish();
}

/**
 * Start the per-host loop (one tick at boot, then every {@link RECONCILER_INTERVAL_MS}). unref'd and
 * fenced. Returns a stop function for SIGTERM. Ticks never overlap.
 */
export function startWorkspaceTreeErasureReconciler(
  deps: ReconcilerDeps = defaultReconcilerDeps(),
  intervalMs: number = RECONCILER_INTERVAL_MS,
): { stop: () => void } {
  const st = newEmitState();
  let running = false;
  const tick = async () => {
    if (running) return;
    running = true;
    try {
      await reconcileTick(deps, st);
    } catch {
      /* reconcileTick never throws; belt and braces */
    } finally {
      running = false;
    }
  };
  void tick();
  const timer = setInterval(() => void tick(), intervalMs);
  timer.unref?.();
  return { stop: () => clearInterval(timer) };
}
