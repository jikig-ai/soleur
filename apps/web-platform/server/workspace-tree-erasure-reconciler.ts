// Per-host workspace-tree erasure reconciler (#13364, ADR: request ledger + per-host done rows).
//
// Runs in-process on EVERY web host (Inngest calls one SDK URL, so no cron reaches each host). Each
// tick, on a host whose identity source is `web-host-key` (and whose key matches the roster shape; otherwise
// `identity-unverified` once per process and a tick line with `reasons=identity_unverified` on a prod web run, or
// stdout only on the deploy canary and in dev, told apart by host-identity.ts's `isProdHostRun` alone, R3-6):
//   0. heartbeat (R3-1, migration 197): `touch_workspace_tree_erasure_host` records this host as running ticks (the
//      finalize roster guard reads it), before the pause, the roster checks and the root proof. A failure is never
//      a tick abort: a closed reason word (`heartbeat_absent` when the function is missing, `heartbeat_failed`
//      otherwise, R4-7) mirrored to Sentry as `tick-failed` under the hourly throttle. No service client:
//      `service_unavailable`, then `root=skipped` (R3-7). A prod run whose identity fell back while SOLEUR_HOST_KEY
//      claims a `web-N` key still heartbeats under that key (R4-7): a heartbeat can only make finalize refuse;
//   1. pause flag `workspace-tree-erasure-reconciler-paused` (readRuntimeFlagDetailed, ANON_IDENTITY = the `prd`
//      role segment) -> no reap, no done row, no finalize (`root=skipped paused=1`); the read-only age read of
//      step 5 still runs (R3-2), so a stuck pause is caught by the 20d escalation, and an invalid roster still
//      reads `roster_invalid` (R4-7). The last value Flagsmith ANSWERED is held; with none known and Flagsmith
//      unanswered the tick is paused too (`reasons=flag_unavailable`, R2-4);
//   2. root proof (CTO A-P3, D2) -> on failure work on nothing, write no done row, Sentry `root-unverified`
//      (at most hourly per reason);
//   3. list (keyset-paged, migration 196) the non-retained, owner-gone requests lacking this host's done row;
//      for each, through the ONE chokepoint `reapIfOwnerGone`: owner-gone proof (TRUE only; any error /
//      non-boolean = not gone; it includes "no workspace_members row", migration 197), then abort + bounded drain
//      of the workspace's sessions (CTO D1), then the owner-gone proof AGAIN (R4-3: a member who joined during
//      the drain keeps this host's copy), then the live-lease guard, then `reapWorkspaceTenantArtifacts`, then mark
//      done. Any failure writes no done row;
//   4. finalize against the runtime roster (empty/invalid roster -> `roster-empty`, nothing finalized,
//      `reasons=roster_invalid`; a host outside the roster seen < 24 h ago -> `roster-mismatch`,
//      `reasons=roster_mismatch`). SQL-side, finalize first marks RETAINED a request whose owner rows are gone while
//      a member row exists (a member who joined after account-delete's last read, R3-5 b) and returns how many
//      (R4-5): each such tick emits `request-retained-late-member` (hourly) and `reasons=retained_late_member`;
//   5. age read (its own try, so a list/finalize failure never suppresses it; also on a paused tick): 20d / 28d
//      escalation (re-emitted at most hourly per tier), 24 h stale-owner warning. While one holds, the tick line's
//      reasons= carries `escalation_20d` / `escalation_28d` / `stale_owner` every tick (R3-3), so the status probe
//      reads DEGRADED (or PAUSED), never OK;
//   6. `tick-failed` at most hourly per reason for rpc_error / service_unavailable / reap_failed /
//      mark_done_failed / proof_error / heartbeat_absent / heartbeat_failed, with a closed `cause` (RPC name +
//      SQLSTATE, or reap failure kinds).
// Every event goes under the existing op `workspace-tree-erasure` (rule
// art17_workspace_tree_erasure_incomplete) with a `kind` tag (CTO B-2). The tick line is plain non-JSON
// stdout (vector.toml drops pino JSON below level 40). Never logs or tags a workspace id.

import { randomBytes } from "node:crypto";
import { lstatSync, opendirSync, readFileSync, realpathSync, unlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { createServiceClient } from "@/lib/supabase/service";
import { ANON_IDENTITY, readRuntimeFlagDetailed } from "@/lib/feature-flags/server";
import { reportSilentFallback } from "./observability";
import { createChildLogger } from "./logger";
import { describeHostIdentity, isProdHostRun } from "./host-identity";
import { loadHostRoster } from "./host-roster";
import { holdsWorktreeLeaseFor } from "./worktree-write-lease";
import { abortAllSessionsForWorkspace, drainBeforeReap, waitForWorkspaceSessionsToDeregister } from "./agent-session-registry";
import { reapWorkspaceTenantArtifacts } from "./workspace";
import { WORKSPACE_TREE_ERASURE_OP, WorkspaceReapError } from "./workspace-reap-error";
import {
  finalizeWorkspaceTreeErasure,
  idHashPrefix,
  listWorkspaceTreeErasureOpen,
  markWorkspaceTreeErasureDone,
  touchWorkspaceTreeErasureHost,
  WORKSPACE_TREE_ERASURE_HOST_KEY_RE,
  WorkspaceTreeLedgerAbsentError,
  WorkspaceTreeLedgerRpcError,
  workspaceTreeErasureOpenAges,
  workspaceTreeErasureOwnerGone,
  type OpenRequest,
  type Rpc,
} from "./workspace-tree-erasure-ledger";

const log = createChildLogger("workspace-tree-erasure-reconciler");

/** The op every event here is emitted under (= ART17_WORKSPACE_TREE_ERASURE_OP in account-delete.ts). */
export const WORKSPACE_TREE_ERASURE_RECONCILER_OP = WORKSPACE_TREE_ERASURE_OP;
export const WORKSPACE_TREE_ERASURE_RECONCILER_FEATURE = "workspace-tree-erasure-reconciler";
export const WORKSPACE_TREE_ERASURE_PAUSE_FLAG = "workspace-tree-erasure-reconciler-paused" as const;

/**
 * Every `kind` tag value emitted under the op: the reconciler's, account-delete's (`ledger-write-failed`,
 * `membership-read-failed`) and the ledger's (`pepper-unset`). `retained-members-remain` is deliberately NOT
 * here: it is an expected outcome, written as one plain stdout line only, because every event under the op pages.
 */
export const WORKSPACE_TREE_ERASURE_KINDS = [
  "escalation-20d",
  "escalation-28d",
  "ledger-write-failed",
  "membership-read-failed",
  "pepper-unset",
  "roster-empty",
  "roster-mismatch",
  "request-stale-owner",
  "request-retained-late-member",
  "table-absent",
  "identity-unverified",
  "root-unverified",
  "tick-failed",
] as const;
export type WorkspaceTreeErasureKind = (typeof WORKSPACE_TREE_ERASURE_KINDS)[number];

/** The tick failure reasons that page through `tick-failed` (E7). */
export const TICK_FAILED_REASONS = [
  "rpc_error",
  "service_unavailable",
  "reap_failed",
  "mark_done_failed",
  "proof_error",
  "heartbeat_absent",
  "heartbeat_failed",
] as const;
type TickFailedReason = (typeof TICK_FAILED_REASONS)[number];

export const RECONCILER_INTERVAL_MS = 5 * 60_000;
export const RECONCILER_BATCH = 25;
export const AGES_LIMIT = 100;
export const ESCALATION_20D_SECONDS = 20 * 86_400;
export const ESCALATION_28D_SECONDS = 28 * 86_400;
/** Each escalation tier (and every throttled kind) re-emits at most once per hour per process. */
export const ESCALATION_REPEAT_MS = 60 * 60_000;
/** A live owner holding a request row past this is an aborted delete cascade. */
export const STALE_OWNER_WARN_AFTER_SECONDS = 24 * 3_600;
export const STALE_OWNER_REPEAT_MS = 24 * 60 * 60_000;

/** The dm-crypt mapper name the workspaces volume is opened under (cloud-init `cryptsetup open ... workspaces`). */
export const WORKSPACES_DM_NAME = "workspaces";

const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type RootProof = { ok: true } | { ok: false; reason: string };

/** The kernel views the root proof reads, injectable for tests. */
export interface RootProofSys {
  /** /proc/self/mountinfo of THIS process (the container's own mount namespace). */
  mountinfo: () => string;
  /** /sys/dev/block/<maj:min>/dm/name for a device-mapper device. */
  dmName: (majMin: string) => string;
}

export const defaultRootProofSys: RootProofSys = {
  mountinfo: () => readFileSync("/proc/self/mountinfo", "utf8"),
  dmName: (majMin) => readFileSync(`/sys/dev/block/${majMin}/dm/name`, "utf8"),
};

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

/** mountinfo escapes space, tab, newline and backslash as \ooo octal. */
function unescapeMountField(f: string): string {
  return f.replace(/\\([0-7]{3})/g, (_, o: string) => String.fromCharCode(parseInt(o, 8)));
}

/**
 * Is `root` the mount point of a filesystem backed by the `workspaces` dm mapper, in THIS process's mount
 * namespace? The LAST mountinfo entry for the mount point wins (stacked mounts). The source is either
 * `/dev/mapper/workspaces` or a `/dev/dm-N` whose sysfs dm name is `workspaces` (CTO D2, deployment seat).
 * Throws when mountinfo is unreadable.
 */
function mountedOnWorkspacesMapper(root: string, sys: RootProofSys): boolean {
  const text = sys.mountinfo();
  let hit: { majMin: string; source: string } | null = null;
  for (const line of text.split("\n")) {
    const fields = line.split(" ");
    const sep = fields.indexOf("-");
    if (fields.length < 7 || sep < 6 || fields.length < sep + 3) continue;
    if (unescapeMountField(fields[4]) !== root) continue;
    hit = { majMin: fields[2], source: unescapeMountField(fields[sep + 2]) };
  }
  if (!hit) return false;
  if (hit.source === `/dev/mapper/${WORKSPACES_DM_NAME}`) return true;
  if (/^\/dev\/dm-[0-9]+$/.test(hit.source) && /^[0-9]+:[0-9]+$/.test(hit.majMin)) {
    try {
      return sys.dmName(hit.majMin).trim() === WORKSPACES_DM_NAME;
    } catch {
      return false;
    }
  }
  return false;
}

/** At least one UUID-named directory directly under `root`; stops at the first (opendirSync, no full listing). */
function hasWorkspaceDir(root: string): boolean {
  const dir = opendirSync(root);
  try {
    for (let e = dir.readSync(); e !== null; e = dir.readSync()) {
      if (e.isDirectory() && UUID_RE.test(e.name)) return true;
    }
    return false;
  } finally {
    dir.closeSync();
  }
}

/**
 * Root proof before a missing entry may count as success (CTO A-P3, amended by CTO D2).
 * WORKSPACES_ROOT (volume-backed): a real dir, writable, and EITHER this process's own mountinfo shows it
 * mounted from the `workspaces` dm mapper (checked first) OR it holds at least one UUID workspace dir. A
 * failed attach shows up as an empty dir on the root filesystem: `workspaces_root_empty_unmapped`, or
 * `workspaces_root_mountinfo_unreadable` when the mapping could not be read at all.
 * WORKTREE_ROOT (image dir, wiped each redeploy): a real dir and writable; empty is fine. A transcripts dir
 * that is absent under an existing $HOME is proven empty.
 */
export function proveReapRoots(env: NodeJS.ProcessEnv = process.env, sys: RootProofSys = defaultRootProofSys): RootProof {
  const ws = (env.WORKSPACES_ROOT || "/workspaces").replace(/\/+$/, "");
  const wt = (env.WORKTREE_ROOT || "/var/lib/soleur/worktrees").replace(/\/+$/, "");
  if (!realDir(ws)) return { ok: false, reason: "workspaces_root_not_dir" };
  if (!writable(ws)) return { ok: false, reason: "workspaces_root_not_writable" };
  let mapped = false;
  let mountinfoUnreadable = false;
  try {
    mapped = mountedOnWorkspacesMapper(realpathSync(ws), sys);
  } catch {
    mountinfoUnreadable = true;
  }
  if (!mapped) {
    let populated: boolean;
    try {
      populated = hasWorkspaceDir(ws);
    } catch {
      return { ok: false, reason: "workspaces_root_unreadable" };
    }
    if (!populated) {
      return { ok: false, reason: mountinfoUnreadable ? "workspaces_root_mountinfo_unreadable" : "workspaces_root_empty_unmapped" };
    }
  }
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

/**
 * One read of the pause flag. `answered` = Flagsmith answered, or no Flagsmith is configured (then the env mirror
 * IS the authority). An unanswered read's `value` is the deploy-baked env mirror and is never acted on (R2-4).
 */
export interface PauseRead {
  value: boolean;
  answered: boolean;
}

export interface ReconcilerDeps {
  service: () => Rpc;
  identity: () => { id: string; source: string };
  roster: () => { keys: string[]; valid: boolean };
  paused: () => Promise<PauseRead>;
  rootProof: () => RootProof;
  reap: (id: string) => Promise<void>;
  /** Abort (signal) every live session bound to the workspace (CTO D1). */
  abortSessions: (id: string) => void;
  /** Bounded wait for the aborted sessions to deregister; never throws. */
  drainSessions: (id: string) => Promise<void>;
  holdsLease: (id: string) => boolean;
  /**
   * host-identity.ts's one "is this the production web run" predicate (`isProdHostRun(env)`, keyed on the PROD
   * docker run's SOLEUR_PROXY_BIND), used ALONE (R3-6): a prod run whose identity is unusable here pages, whatever
   * host-identity's own verdict (a VERIFIED key that is not `web-<n>` included). FALSE on the deploy canary and in
   * dev: stdout only. NEVER an empty private IP: that is the #12910 late-NIC prod shape.
   */
  prodHostRun: () => boolean;
  /** SOLEUR_HOST_KEY as configured (unverified): the host= word of an identity_unverified tick line. */
  claimedHostKey: () => string;
  now: () => number;
  emitLine: (line: string) => void;
  report: typeof reportSilentFallback;
  build: string;
}

export type ReapDeps = Pick<ReconcilerDeps, "reap" | "abortSessions" | "drainSessions" | "holdsLease">;

export function defaultReapDeps(): ReapDeps {
  return {
    reap: (id) => reapWorkspaceTenantArtifacts(id),
    abortSessions: (id) => abortAllSessionsForWorkspace(id, "workspace_erased"),
    drainSessions: (id) =>
      drainBeforeReap(() => waitForWorkspaceSessionsToDeregister(id), log, { workspaceIdHashPrefix: idHashPrefix(id) }),
    holdsLease: (id) => holdsWorktreeLeaseFor(id),
  };
}

export async function readErasurePauseFlag(): Promise<PauseRead> {
  const r = await readRuntimeFlagDetailed(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY);
  return { value: r.value, answered: !r.fellBack };
}

export function defaultReconcilerDeps(env: NodeJS.ProcessEnv = process.env): ReconcilerDeps {
  return {
    service: () => createServiceClient(),
    identity: () => describeHostIdentity(env),
    roster: () => rosterKeys(env),
    paused: readErasurePauseFlag,
    rootProof: () => proveReapRoots(),
    ...defaultReapDeps(),
    prodHostRun: () => isProdHostRun(env),
    claimedHostKey: () => (env.SOLEUR_HOST_KEY ?? "").trim(),
    now: () => Date.now(),
    emitLine: (line) => process.stdout.write(`${line}\n`),
    report: reportSilentFallback,
    build: env.BUILD_SHA || "dev",
  };
}

/** Process-local reconciler state (one reconciler per process): emit windows, the keyset cursor, the held pause. */
interface EmitState {
  once: Set<string>;
  lastAt: Map<string, number>;
  /** The last row of the previous FULL page; reset on a short page and on a list error (CTO D3). */
  cursor?: OpenRequest;
  /** The last pause value Flagsmith answered (R2-4); undefined until the first answer. */
  pausedLastKnown?: boolean;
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
  extra?: Record<string, unknown>,
): void {
  const last = st.lastAt.get(key);
  const now = deps.now();
  if (last !== undefined && now - last < everyMs) return;
  st.lastAt.set(key, now);
  emit(deps, kind, message, tags, extra);
}

/** A closed, id-free cause word for a failure (RPC name + SQLSTATE, reap failure kinds, or an error name). */
export function causeOf(err: unknown): string {
  if (err instanceof WorkspaceTreeLedgerRpcError) return `${err.rpc}:${err.code ?? "none"}`;
  if (err instanceof WorkspaceTreeLedgerAbsentError) return "ledger_absent";
  if (err instanceof WorkspaceReapError) {
    const kinds = [...new Set(err.failures.map((f) => `${f.label ? `${f.root}:${f.label}` : f.root}:${f.kind}${f.code ? `(${f.code})` : ""}`))];
    return kinds.slice(0, 8).join(",") || "WorkspaceReapError";
  }
  return err instanceof Error ? err.name : typeof err;
}

export type ReapVerdict = "reaped" | "not_gone" | "proof_error" | "live" | "reap_failed";
export interface ReapOutcome {
  verdict: ReapVerdict;
  /** Closed, id-free cause for proof_error / reap_failed. */
  cause?: string;
}

/**
 * THE chokepoint (Guard 5): `reapWorkspaceTenantArtifacts` is reached from the reconciler only here,
 * only after `workspace_tree_erasure_owner_gone(id)` returned exactly TRUE in this call, the workspace's
 * sessions were aborted and drained (CTO D1), owner_gone returned exactly TRUE AGAIN after the drain (R4-3: the
 * drain can take a while, and a member who joined during it must keep this host's copy too), and the live-lease
 * guard passed. Any RPC error, throw or non-boolean result, on either proof, means no reap.
 */
export async function reapIfOwnerGone(deps: ReapDeps, service: Rpc, id: string): Promise<ReapOutcome> {
  const proveGone = async (): Promise<ReapOutcome | null> => {
    let gone: boolean;
    try {
      gone = (await workspaceTreeErasureOwnerGone(service, id)) === true;
    } catch (err) {
      return { verdict: "proof_error", cause: causeOf(err) };
    }
    return gone ? null : { verdict: "not_gone" };
  };
  const before = await proveGone();
  if (before) return before;
  try {
    deps.abortSessions(id);
  } catch {
    // abort only signals; the bounded drain below still runs
  }
  await deps.drainSessions(id);
  const after = await proveGone();
  if (after) return after;
  if (deps.holdsLease(id)) return { verdict: "live" };
  try {
    await deps.reap(id);
  } catch (err) {
    return { verdict: "reap_failed", cause: causeOf(err) };
  }
  return { verdict: "reaped" };
}

export interface TickResult {
  ran: boolean;
  line?: string;
}

/** The tick line's fields. `reasons` are closed words (TICK_FAILED_REASONS, root-proof reasons, the R2 words). */
export interface TickLineFields {
  host: string;
  build: string;
  open: number;
  done: number;
  failed: number;
  skipped_live: number;
  not_gone: number;
  finalized: number;
  /** ok | unverified (root proof failed) | skipped (the proof did not run: paused, identity unverified, no service). */
  root: "ok" | "unverified" | "skipped";
  paused: 0 | 1;
  oldest_open_age_s: number;
  reasons: Iterable<string>;
}

/**
 * THE tick line (plain non-JSON stdout; vector.toml drops pino JSON below level 40). The status probe
 * (scripts/workspace-tree-erasure-status.sh) parses exactly this shape; the parity test feeds real lines to it.
 */
export function formatTickLine(f: TickLineFields): string {
  const reasons = [...new Set(f.reasons)].sort();
  return (
    `workspace_tree_erasure_reconciler host=${f.host} build=${f.build} open=${f.open} done=${f.done} ` +
    `failed=${f.failed} skipped_live=${f.skipped_live} not_gone=${f.not_gone} finalized=${f.finalized} ` +
    `root=${f.root} paused=${f.paused} oldest_open_age_s=${f.oldest_open_age_s}` +
    (reasons.length ? ` reasons=${reasons.join(",")}` : "")
  );
}

function writeLine(deps: ReconcilerDeps, line: string): void {
  try {
    deps.emitLine(line);
  } catch {
    /* stdout gone: nothing to do */
  }
}

/**
 * The heartbeat (R3-1, R4-7). Never throws: a failure is a closed reason word (`heartbeat_absent` when the function
 * is missing, i.e. migration 197 is not applied; `heartbeat_failed` otherwise) with an id-free cause.
 */
async function sendHeartbeat(service: Rpc, key: string): Promise<{ reason: TickFailedReason; cause: string } | null> {
  try {
    await touchWorkspaceTreeErasureHost(service, key);
    return null;
  } catch (err) {
    return { reason: err instanceof WorkspaceTreeLedgerAbsentError ? "heartbeat_absent" : "heartbeat_failed", cause: causeOf(err) };
  }
}

function emitTickFailed(deps: ReconcilerDeps, st: EmitState, host: string, reason: TickFailedReason, cause: string): void {
  emitAtMostEvery(deps, st, "tick-failed:" + reason, ESCALATION_REPEAT_MS, "tick-failed", "a reconciler tick step failed; it is retried next tick", { host, reason }, { cause });
}

/** One reconciler tick. Never throws. */
export async function reconcileTick(deps: ReconcilerDeps, st: EmitState): Promise<TickResult> {
  let host: string;
  const unverified = async (source: string, message: string): Promise<TickResult> => {
    let reportable: boolean;
    try {
      reportable = deps.prodHostRun();
    } catch {
      reportable = true; // fail loud: an unknown run is treated as a prod host
    }
    if (!reportable) {
      // The deploy canary (and dev) is never a roster host: one stdout line, no Sentry, no tick line.
      if (!st.once.has("identity-unverified-stdout")) {
        st.once.add("identity-unverified-stdout");
        writeLine(deps, `workspace_tree_erasure_reconciler identity=unverified source=${source} sentry=skipped`);
      }
      return { ran: false };
    }
    emitOncePerProcess(deps, st, "identity-unverified", message, { source });
    // R2-5: a tick line every tick under the CLAIMED key, so the status probe reads DEGRADED, not OK or STALE.
    let claimed = "";
    try {
      claimed = deps.claimedHostKey();
    } catch {
      /* no claim */
    }
    const claimedKey = WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(claimed) ? claimed : "";
    const lineReasons = ["identity_unverified"];
    // R4-7: a prod run claiming a web-N key still heartbeats under it. This host is the one a stale roster most
    // needs to see, and a heartbeat can only make finalize REFUSE (never a reap): it fails safe.
    if (claimedKey) {
      let svc: Rpc | undefined;
      try {
        svc = deps.service();
      } catch (err) {
        lineReasons.push("service_unavailable");
        emitTickFailed(deps, st, claimedKey, "service_unavailable", causeOf(err));
      }
      const hb = svc ? await sendHeartbeat(svc, claimedKey) : null;
      if (hb) {
        lineReasons.push(hb.reason);
        emitTickFailed(deps, st, claimedKey, hb.reason, hb.cause);
      }
    }
    const line = formatTickLine({
      host: claimedKey || "unverified",
      build: deps.build,
      open: 0,
      done: 0,
      failed: 0,
      skipped_live: 0,
      not_gone: 0,
      finalized: 0,
      root: "skipped",
      paused: 0,
      oldest_open_age_s: 0,
      reasons: lineReasons,
    });
    writeLine(deps, line);
    return { ran: false, line };
  };
  try {
    const ident = deps.identity();
    if (ident.source !== "web-host-key" || !WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)) {
      return await unverified(ident.source, "host identity is not a verified web-host key; the reconciler works on nothing");
    }
    host = ident.id;
  } catch {
    return await unverified("unresolved", "host identity is unresolved; the reconciler works on nothing");
  }

  const counts = { open: 0, done: 0, failed: 0, skipped_live: 0, not_gone: 0, finalized: 0 };
  let rootWord: TickLineFields["root"] = "ok";
  let paused: 0 | 1 = 0;
  let oldest = 0;
  const reasons = new Set<string>();
  const causes = new Map<TickFailedReason, string>();
  const failWith = (reason: TickFailedReason, cause: string | undefined) => {
    reasons.add(reason);
    if (!causes.has(reason)) causes.set(reason, cause ?? "unknown");
  };
  const ledgerFault = (err: unknown) => {
    if (err instanceof WorkspaceTreeLedgerAbsentError) {
      reasons.add("table_absent");
      emitOncePerProcess(deps, st, "table-absent", "the workspace-tree erasure ledger is absent; tick skipped", { host });
    } else {
      failWith("rpc_error", causeOf(err));
    }
  };
  const finish = (): TickResult => {
    for (const [reason, cause] of causes) emitTickFailed(deps, st, host, reason, cause);
    const line = formatTickLine({ host, build: deps.build, ...counts, root: rootWord, paused, oldest_open_age_s: oldest, reasons });
    writeLine(deps, line);
    return { ran: true, line };
  };

  // 5. Ages + escalation: read-only, its own try (E7), run on paused ticks too (R3-2). `last_reason` names what the
  //    tick knew before the read (the pause included). While a tier or the stale-owner warning holds, its reason word
  //    rides the tick line EVERY tick (R3-3; the Sentry event itself is throttled), so the probe never reads OK.
  const readAges = async (svc: Rpc, keys: string[]): Promise<void> => {
    const lastReason =
      [...reasons, ...(paused ? ["paused"] : [])].sort().join(",") || (rootWord === "ok" ? "none" : `root_${rootWord}`);
    try {
      const ages = await workspaceTreeErasureOpenAges(svc, keys, AGES_LIMIT);
      oldest = ages.reduce((m, a) => Math.max(m, a.ageSeconds), 0);
      const gone = ages.filter((a) => a.ownerGone).sort((a, b) => b.ageSeconds - a.ageSeconds)[0];
      if (gone && gone.ageSeconds >= ESCALATION_20D_SECONDS) {
        const tier: WorkspaceTreeErasureKind = gone.ageSeconds >= ESCALATION_28D_SECONDS ? "escalation-28d" : "escalation-20d";
        reasons.add(tier === "escalation-28d" ? "escalation_28d" : "escalation_20d");
        emitAtMostEvery(deps, st, tier, ESCALATION_REPEAT_MS, tier, "an erasure request is still open on at least one roster host", {
          host,
          missing_hosts: gone.missingHostKeys.join(",") || "none",
          last_reason: lastReason,
        });
      }
      if (ages.some((a) => !a.ownerGone && a.ageSeconds > STALE_OWNER_WARN_AFTER_SECONDS)) {
        reasons.add("stale_owner");
        emitAtMostEvery(
          deps,
          st,
          "request-stale-owner",
          STALE_OWNER_REPEAT_MS,
          "request-stale-owner",
          "a request older than 24 h is not owner-gone (live user rows: an aborted delete cascade; or a member row awaiting finalize's retain mark)",
          { host },
        );
      }
    } catch (err) {
      ledgerFault(err);
    }
  };

  // 0. Heartbeat (R3-1), before the pause, the roster checks and the root proof: the finalize roster guard must see
  //    every host that is running ticks, not only the ones that reaped something in the last 24 h. A failure is a
  //    closed reason word plus a throttled tick-failed event (R4-7), never a tick abort. No service client -> no
  //    heartbeat and nothing below but the pause read.
  let service: Rpc | undefined;
  try {
    service = deps.service();
  } catch (err) {
    failWith("service_unavailable", causeOf(err));
  }
  if (service) {
    const hb = await sendHeartbeat(service, host);
    if (hb) failWith(hb.reason, hb.cause);
  }
  let roster: { keys: string[]; valid: boolean };
  try {
    roster = deps.roster();
  } catch {
    roster = { keys: [], valid: false };
  }

  // 1. Pause (R2-4). Only a value Flagsmith ANSWERED counts, and it is held across blips: the env-mirror value an
  //    unanswered read carries is baked at deploy and can be OFF while the emergency stop is ON. Nothing known and
  //    no answer -> paused: deferring a reap is safe, the 20d escalation (step 5, still run) catches a stuck one.
  let read: PauseRead | null = null;
  try {
    read = await deps.paused();
  } catch {
    read = null;
  }
  if (read?.answered) st.pausedLastKnown = read.value === true;
  const pausedNow = read?.answered ? read.value === true : st.pausedLastKnown;
  if (pausedNow !== false) {
    paused = 1;
    rootWord = "skipped";
    if (pausedNow === undefined) reasons.add("flag_unavailable");
    // R4-7: the roster is checked on a paused tick too (finalize is skipped, so roster-empty is not re-emitted).
    if (!roster.valid) reasons.add("roster_invalid");
    if (service) await readAges(service, roster.valid ? roster.keys : []);
    return finish();
  }

  if (!service) {
    rootWord = "skipped"; // R3-7: the root proof never ran
    return finish();
  }

  const proof = (() => {
    try {
      return deps.rootProof();
    } catch {
      return { ok: false, reason: "proof_threw" } as RootProof;
    }
  })();

  // 3. List + reap. Its own try: a failure here never suppresses finalize or the age read.
  try {
    if (!proof.ok) {
      rootWord = "unverified";
      reasons.add(proof.reason);
      emitAtMostEvery(deps, st, `root-unverified:${proof.reason}`, ESCALATION_REPEAT_MS, "root-unverified", "root proof failed; no request worked and no done row written this tick", {
        host,
        reason: proof.reason,
      });
    } else {
      let open: OpenRequest[];
      try {
        open = await listWorkspaceTreeErasureOpen(service, host, RECONCILER_BATCH, st.cursor);
      } catch (err) {
        // A failing cursor call must not stick: the next tick starts from the first page (which also binds the
        // 195 two-arg signature if code runs ahead of migration 196).
        st.cursor = undefined;
        throw err;
      }
      st.cursor = open.length < RECONCILER_BATCH ? undefined : open[open.length - 1];
      counts.open = open.length;
      for (const req of open) {
        const out = await reapIfOwnerGone(deps, service, req.workspaceId);
        if (out.verdict === "reaped") {
          try {
            await markWorkspaceTreeErasureDone(service, req.workspaceId, host);
            counts.done += 1;
          } catch (err) {
            counts.failed += 1;
            failWith("mark_done_failed", causeOf(err));
          }
        } else if (out.verdict === "live") {
          counts.skipped_live += 1;
        } else if (out.verdict === "not_gone") {
          counts.not_gone += 1;
        } else {
          counts.failed += 1;
          failWith(out.verdict, out.cause);
        }
      }
    }
  } catch (err) {
    ledgerFault(err);
  }

  // 4. Finalize.
  try {
    if (!roster.valid) {
      reasons.add("roster_invalid");
      emitAtMostEvery(deps, st, "roster-empty", ESCALATION_REPEAT_MS, "roster-empty", "host roster is empty or invalid; nothing finalized (done rows still written)", { host });
    } else {
      const fin = await finalizeWorkspaceTreeErasure(service, roster.keys);
      counts.finalized = fin.finalized;
      if (fin.retained > 0) {
        // R4-5: finalize marked a request retained (a member joined after account-delete's last read). Expected, but
        // the CLO wants each one seen: one throttled event (count only, no id) and a word on this tick's line.
        reasons.add("retained_late_member");
        emitAtMostEvery(
          deps,
          st,
          "request-retained-late-member",
          ESCALATION_REPEAT_MS,
          "request-retained-late-member",
          "finalize marked a request retained: a member joined the workspace after account-delete's last membership read",
          { host },
          { retained: fin.retained },
        );
      }
      if (fin.mismatchHostKeys.length > 0) {
        reasons.add("roster_mismatch");
        emitAtMostEvery(deps, st, "roster-mismatch", ESCALATION_REPEAT_MS, "roster-mismatch", "a host outside the roster is running ticks or wrote a done row (finalize refuses while it was seen < 24 h ago)", {
          host,
          mismatch_hosts: fin.mismatchHostKeys.join(","),
        });
      }
    }
  } catch (err) {
    ledgerFault(err);
  }

  await readAges(service, roster.valid ? roster.keys : []);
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
