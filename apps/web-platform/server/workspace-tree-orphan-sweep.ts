// Per-host orphan sweep of workspace trees (#13364 CTO B-1; opt-in reap arm #13388, #13418 item 2).
//
// Covers the backfill since 2026-11-08, for which no list of deleted ids exists: on every web host whose
// identity source is `web-host-key` and whose key matches `^web-[0-9]+$`, every 6 h (first run 10 min after
// boot), enumerate the UUID-named directories under each raw reap root, and for each one older than 1 h ask
// `workspace_tree_erasure_owner_gone` (since migration 197 one rule for every tree: no user row and no
// workspace_members row keys on it, request row or not). Emit ONE plain non-JSON count line per root to stdout
// (Better Stack) and a Sentry breadcrumb. Hash prefixes only, never an id or a path.
//
// DEFAULT IS REPORT-ONLY (`WORKSPACE_TREE_ORPHAN_SWEEP_REAP !== "true"`). In `mode=report_only` this module
// mutates nothing and never calls `paused`, `rootProof`, or `reapIfOwnerGone`. When explicitly enabled via
// `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"` (#13388), reaping goes solely through the Guard-5 chokepoint
// `reapIfOwnerGone` in `server/workspace-tree-erasure-reconciler.ts`, behind the shared Flagsmith pause flag
// (`workspace-tree-erasure-reconciler-paused`, R2-4 fail-closed), `proveReapRoots()`, `ORPHAN_MIN_AGE_MS`,
// and per-pass cross-root `handledIds` deduplication. This file imports zero fs mutators and never imports
// `workspace.ts` directly (Guard 6).

import { lstatSync, readdirSync } from "node:fs";
import { isAbsolute, join } from "node:path";
import * as Sentry from "@sentry/nextjs";
import { createServiceClient } from "@/lib/supabase/service";
import { describeHostIdentity } from "./host-identity";
import { reportSilentFallback } from "./observability";
import {
  idHashPrefix,
  WORKSPACE_TREE_ERASURE_HOST_KEY_RE,
  workspaceTreeErasureOwnerGone,
  type Rpc,
} from "./workspace-tree-erasure-ledger";
import {
  causeOf,
  defaultReapDeps,
  ESCALATION_REPEAT_MS,
  proveReapRoots,
  readErasurePauseFlag,
  reapIfOwnerGone,
  WORKSPACE_TREE_ERASURE_RECONCILER_OP,
  type PauseRead,
  type ReapDeps,
  type RootProof,
} from "./workspace-tree-erasure-reconciler";

export const ORPHAN_SWEEP_INTERVAL_MS = 6 * 60 * 60_000;
export const ORPHAN_SWEEP_FIRST_DELAY_MS = 10 * 60_000;
/** Only trees whose dir mtime is older than this are asked about (a fresh provision is never an orphan). */
export const ORPHAN_MIN_AGE_MS = 60 * 60_000;
/** Cap on hash prefixes per line so one line stays bounded. */
export const ORPHAN_HASH_PREFIX_CAP = 50;

const ORPHAN_SWEEP_FEATURE = "workspace-tree-orphan-sweep";
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export type SweepRootLabel = "workspaces" | "worktree";

/** The two raw reap roots, validated like workspaceReapRoots (absolute, not `/`, no `..`); bad ones skipped. */
export function sweepRoots(env: NodeJS.ProcessEnv = process.env): { label: SweepRootLabel; root: string }[] {
  const out: { label: SweepRootLabel; root: string }[] = [];
  for (const [label, raw] of [
    ["workspaces", env.WORKSPACES_ROOT || "/workspaces"],
    ["worktree", env.WORKTREE_ROOT || "/var/lib/soleur/worktrees"],
  ] as const) {
    const root = raw.replace(/\/+$/, "");
    if (root === "" || !isAbsolute(root) || root.split("/").includes("..")) continue;
    if (out.some((r) => r.root === root)) continue;
    out.push({ label, root });
  }
  return out;
}

export interface SweepState {
  /** Last pause value Flagsmith answered (R2-4); undefined until the first answer. */
  pausedLastKnown?: boolean;
  /** Hourly throttle timestamps for Sentry events (`<kind>:<reason>`). */
  lastAt: Map<string, number>;
}

export function newSweepState(): SweepState {
  return { lastAt: new Map() };
}

export interface SweepDeps {
  service: () => Rpc;
  identity: () => { id: string; source: string };
  roots: () => { label: SweepRootLabel; root: string }[];
  now: () => number;
  emitLine: (line: string) => void;
  breadcrumb: (data: Record<string, unknown>) => void;
  build: string;
  /** Opt-in reap gate (#13388): true ONLY when `WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true"`. Default false. */
  reapEnabled?: boolean;
  paused?: () => Promise<PauseRead>;
  rootProof?: () => RootProof;
  reapDeps?: ReapDeps;
  report?: typeof reportSilentFallback;
}

export function defaultSweepDeps(env: NodeJS.ProcessEnv = process.env): SweepDeps {
  return {
    service: () => createServiceClient(),
    identity: () => describeHostIdentity(env),
    roots: () => sweepRoots(env),
    now: () => Date.now(),
    emitLine: (line) => process.stdout.write(`${line}\n`),
    breadcrumb: (data) => Sentry.addBreadcrumb({ category: ORPHAN_SWEEP_FEATURE, level: "info", data }),
    build: env.BUILD_SHA || "dev",
    reapEnabled: env.WORKSPACE_TREE_ORPHAN_SWEEP_REAP === "true",
    paused: readErasurePauseFlag,
    rootProof: () => proveReapRoots(env),
    reapDeps: defaultReapDeps(),
    report: reportSilentFallback,
  };
}

function emitSweepSentry(
  deps: SweepDeps,
  st: SweepState,
  key: string,
  kind: "root-unverified" | "tick-failed",
  message: string,
  tags: Record<string, string>,
  extra: Record<string, unknown> = {},
): void {
  const last = st.lastAt.get(key);
  const now = deps.now();
  if (last !== undefined && now - last < ESCALATION_REPEAT_MS) return;
  st.lastAt.set(key, now);
  try {
    (deps.report ?? reportSilentFallback)(null, {
      feature: ORPHAN_SWEEP_FEATURE,
      op: WORKSPACE_TREE_ERASURE_RECONCILER_OP,
      message: `workspace tree orphan sweep: ${kind}: ${message}`,
      tags: { kind, ...tags },
      extra,
    });
  } catch {
    /* reporting must never stop the sweep */
  }
}

interface ReapLineFields {
  host: string;
  root: SweepRootLabel;
  build: string;
  scanned: number;
  owner_gone: number;
  reaped: number;
  skipped_live: number;
  not_gone: number;
  reap_failed: number;
  errors: number;
  root_proof: "ok" | "unverified" | "skipped";
  paused: 0 | 1;
  reason?: string;
  hash_prefixes: string[];
}

function formatReapLine(f: ReapLineFields): string {
  return (
    `workspace_tree_orphan_sweep host=${f.host} root=${f.root} build=${f.build} scanned=${f.scanned} ` +
    `owner_gone=${f.owner_gone} reaped=${f.reaped} skipped_live=${f.skipped_live} not_gone=${f.not_gone} ` +
    `reap_failed=${f.reap_failed} errors=${f.errors} root_proof=${f.root_proof} paused=${f.paused}` +
    (f.reason ? ` reason=${f.reason}` : "") +
    ` mode=reap hash_prefixes=${f.hash_prefixes.join(",")}`
  );
}

/** One orphan-sweep pass (`report_only` by default; `reap` only when `reapEnabled === true`). Never throws. */
export async function runOrphanSweep(deps: SweepDeps, st: SweepState = newSweepState()): Promise<string[]> {
  let host: string;
  try {
    const ident = deps.identity();
    if (ident.source !== "web-host-key" || !WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(ident.id)) return [];
    host = ident.id;
  } catch {
    return [];
  }

  const mode = deps.reapEnabled === true ? "reap" : "report_only";
  const lines: string[] = [];
  const emit = (label: SweepRootLabel, line: string, crumb: Record<string, unknown>) => {
    lines.push(line);
    try {
      deps.emitLine(line);
      deps.breadcrumb({ host, root: label, ...crumb, mode });
    } catch {
      /* reporting must never throw */
    }
  };

  if (mode === "report_only") {
    let service: Rpc;
    try {
      service = deps.service();
    } catch {
      // E8: a setup failure is a visible count line per root, never silence.
      for (const { label } of deps.roots()) {
        emit(
          label,
          `workspace_tree_orphan_sweep host=${host} root=${label} build=${deps.build} scanned=0 owner_gone=0 errors=1 ` +
            "reason=service_unavailable mode=report_only hash_prefixes=",
          { scanned: 0, owner_gone: 0, errors: 1, reason: "service_unavailable" },
        );
      }
      return lines;
    }
    for (const { label, root } of deps.roots()) {
      let scanned = 0;
      let ownerGone = 0;
      let errors = 0;
      const hashes: string[] = [];
      let names: string[] = [];
      try {
        names = readdirSync(root);
      } catch (err) {
        if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") errors += 1;
      }
      for (const name of names) {
        if (name.startsWith(".") || !UUID_RE.test(name)) continue;
        try {
          const stat = lstatSync(join(root, name));
          if (!stat.isDirectory() || stat.isSymbolicLink()) continue;
          if (deps.now() - stat.mtimeMs < ORPHAN_MIN_AGE_MS) continue;
        } catch {
          errors += 1;
          continue;
        }
        scanned += 1;
        try {
          if (await workspaceTreeErasureOwnerGone(service, name)) {
            ownerGone += 1;
            if (hashes.length < ORPHAN_HASH_PREFIX_CAP) hashes.push(idHashPrefix(name));
          }
        } catch {
          errors += 1;
        }
      }
      const line =
        `workspace_tree_orphan_sweep host=${host} root=${label} build=${deps.build} scanned=${scanned} ` +
        `owner_gone=${ownerGone} errors=${errors} mode=report_only hash_prefixes=${hashes.join(",")}`;
      emit(label, line, { scanned, owner_gone: ownerGone, errors });
    }
    return lines;
  }

  // --- mode=reap (#13388): fail closed on pause, service, root proof, and single-chokepoint reapIfOwnerGone ---
  let pauseRead: PauseRead | undefined;
  try {
    pauseRead = deps.paused ? await deps.paused() : undefined;
  } catch {
    pauseRead = { value: false, answered: false };
  }
  if (pauseRead?.answered) {
    st.pausedLastKnown = pauseRead.value === true;
  }
  const pausedNow = pauseRead?.answered ? pauseRead.value === true : st.pausedLastKnown;
  if (pausedNow !== false) {
    const pauseReason = pausedNow === undefined ? "flag_unavailable" : "paused";
    for (const { label } of deps.roots()) {
      emit(
        label,
        formatReapLine({
          host,
          root: label,
          build: deps.build,
          scanned: 0,
          owner_gone: 0,
          reaped: 0,
          skipped_live: 0,
          not_gone: 0,
          reap_failed: 0,
          errors: 0,
          root_proof: "skipped",
          paused: 1,
          reason: pauseReason,
          hash_prefixes: [],
        }),
        { scanned: 0, owner_gone: 0, reaped: 0, errors: 0, root_proof: "skipped", paused: 1, reason: pauseReason },
      );
    }
    return lines;
  }

  let service: Rpc;
  try {
    service = deps.service();
  } catch (err) {
    emitSweepSentry(
      deps,
      st,
      "tick-failed:service_unavailable",
      "tick-failed",
      "orphan sweep database client unavailable",
      { host, reason: "service_unavailable" },
      { cause: causeOf(err) },
    );
    for (const { label } of deps.roots()) {
      emit(
        label,
        formatReapLine({
          host,
          root: label,
          build: deps.build,
          scanned: 0,
          owner_gone: 0,
          reaped: 0,
          skipped_live: 0,
          not_gone: 0,
          reap_failed: 0,
          errors: 1,
          root_proof: "skipped",
          paused: 0,
          reason: "service_unavailable",
          hash_prefixes: [],
        }),
        { scanned: 0, owner_gone: 0, reaped: 0, errors: 1, root_proof: "skipped", paused: 0, reason: "service_unavailable" },
      );
    }
    return lines;
  }

  let proof: RootProof;
  try {
    proof = deps.rootProof ? deps.rootProof() : { ok: false, reason: "proof_threw" };
  } catch {
    proof = { ok: false, reason: "proof_threw" };
  }
  if (!proof.ok) {
    emitSweepSentry(
      deps,
      st,
      `root-unverified:${proof.reason}`,
      "root-unverified",
      "orphan sweep root proof failed; no directories scanned or reaped",
      { host, reason: proof.reason },
    );
    for (const { label } of deps.roots()) {
      emit(
        label,
        formatReapLine({
          host,
          root: label,
          build: deps.build,
          scanned: 0,
          owner_gone: 0,
          reaped: 0,
          skipped_live: 0,
          not_gone: 0,
          reap_failed: 0,
          errors: 0,
          root_proof: "unverified",
          paused: 0,
          reason: proof.reason,
          hash_prefixes: [],
        }),
        { scanned: 0, owner_gone: 0, reaped: 0, errors: 0, root_proof: "unverified", paused: 0, reason: proof.reason },
      );
    }
    return lines;
  }

  const reapDeps = deps.reapDeps;
  if (!reapDeps) {
    emitSweepSentry(
      deps,
      st,
      "tick-failed:reap_failed",
      "tick-failed",
      "orphan sweep reap deps missing",
      { host, reason: "reap_failed" },
      { cause: "reap_failed" },
    );
    for (const { label } of deps.roots()) {
      emit(
        label,
        formatReapLine({
          host,
          root: label,
          build: deps.build,
          scanned: 0,
          owner_gone: 0,
          reaped: 0,
          skipped_live: 0,
          not_gone: 0,
          reap_failed: 0,
          errors: 1,
          root_proof: "ok",
          paused: 0,
          reason: "reap_failed",
          hash_prefixes: [],
        }),
        { scanned: 0, owner_gone: 0, reaped: 0, errors: 1, root_proof: "ok", paused: 0, reason: "reap_failed" },
      );
    }
    return lines;
  }

  const handledIds = new Set<string>();
  const pushHash = (hashes: string[], id: string) => {
    if (hashes.length < ORPHAN_HASH_PREFIX_CAP) hashes.push(idHashPrefix(id));
  };

  for (const { label, root } of deps.roots()) {
    let scanned = 0;
    let ownerGone = 0;
    let reaped = 0;
    let skippedLive = 0;
    let notGone = 0;
    let reapFailed = 0;
    let errors = 0;
    const hashes: string[] = [];
    let names: string[] = [];
    try {
      names = readdirSync(root);
    } catch (err) {
      if ((err as NodeJS.ErrnoException)?.code !== "ENOENT") {
        errors += 1;
        emitSweepSentry(
          deps,
          st,
          "tick-failed:reap_failed",
          "tick-failed",
          "orphan sweep root readdir failed",
          { host, reason: "reap_failed" },
          { cause: "readdir_failed" },
        );
      }
    }
    for (const name of names) {
      if (name.startsWith(".") || !UUID_RE.test(name)) continue;
      try {
        const stat = lstatSync(join(root, name));
        if (!stat.isDirectory() || stat.isSymbolicLink()) continue;
        if (deps.now() - stat.mtimeMs < ORPHAN_MIN_AGE_MS) continue;
      } catch {
        errors += 1;
        emitSweepSentry(
          deps,
          st,
          "tick-failed:reap_failed",
          "tick-failed",
          "orphan sweep entry lstat failed",
          { host, reason: "reap_failed" },
          { cause: "lstat_failed" },
        );
        continue;
      }
      const normId = name.toLowerCase();
      if (handledIds.has(normId)) continue;
      handledIds.add(normId);
      scanned += 1;
      const out = await reapIfOwnerGone(reapDeps, service, normId);
      switch (out.verdict) {
        case "not_gone":
          notGone += 1;
          break;
        case "proof_error":
          errors += 1;
          emitSweepSentry(
            deps,
            st,
            "tick-failed:proof_error",
            "tick-failed",
            "orphan sweep owner-gone proof failed",
            { host, reason: "proof_error" },
            { cause: out.cause ?? "unknown" },
          );
          break;
        case "reaped":
          ownerGone += 1;
          reaped += 1;
          pushHash(hashes, normId);
          break;
        case "live":
          ownerGone += 1;
          skippedLive += 1;
          pushHash(hashes, normId);
          break;
        case "reap_failed":
          ownerGone += 1;
          reapFailed += 1;
          errors += 1;
          pushHash(hashes, normId);
          emitSweepSentry(
            deps,
            st,
            "tick-failed:reap_failed",
            "tick-failed",
            "orphan sweep reap failed",
            { host, reason: "reap_failed" },
            { cause: out.cause ?? "unknown" },
          );
          break;
      }
    }
    const line = formatReapLine({
      host,
      root: label,
      build: deps.build,
      scanned,
      owner_gone: ownerGone,
      reaped,
      skipped_live: skippedLive,
      not_gone: notGone,
      reap_failed: reapFailed,
      errors,
      root_proof: "ok",
      paused: 0,
      hash_prefixes: hashes,
    });
    emit(label, line, {
      scanned,
      owner_gone: ownerGone,
      reaped,
      skipped_live: skippedLive,
      not_gone: notGone,
      reap_failed: reapFailed,
      errors,
      root_proof: "ok",
      paused: 0,
    });
  }
  return lines;
}

/** Start the sweep loop (first pass after 10 min, then every 6 h). unref'd. Returns a stop for SIGTERM. */
export function startWorkspaceTreeOrphanSweep(deps: SweepDeps = defaultSweepDeps()): { stop: () => void } {
  const st = newSweepState();
  let running = false;
  const pass = async () => {
    if (running) return;
    running = true;
    try {
      await runOrphanSweep(deps, st);
    } catch {
      /* runOrphanSweep never throws */
    } finally {
      running = false;
    }
  };
  let interval: ReturnType<typeof setInterval> | undefined;
  const first = setTimeout(() => {
    void pass();
    interval = setInterval(() => void pass(), ORPHAN_SWEEP_INTERVAL_MS);
    interval.unref?.();
  }, ORPHAN_SWEEP_FIRST_DELAY_MS);
  first.unref?.();
  return {
    stop: () => {
      clearTimeout(first);
      if (interval) clearInterval(interval);
    },
  };
}
