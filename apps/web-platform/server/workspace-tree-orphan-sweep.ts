// Report-only orphan sweep of workspace trees (#13364, CTO B-1).
//
// Covers the backfill since 2026-11-08, for which no list of deleted ids exists: on every web host whose
// identity source is `web-host-key`, every 6 h (first run 10 min after boot), enumerate the UUID-named
// directories under each raw reap root, and for each one older than 1 h ask
// `workspace_tree_erasure_owner_gone` (since migration 196 one rule for every tree: no user row and no
// workspace_members row keys on it, request row or not). Emit ONE plain non-JSON count line per root to stdout
// (Better Stack) and a Sentry breadcrumb. Hash prefixes only, never an id or a path.
//
// THIS MODULE REMOVES NOTHING. It contains no removal code and its import graph reaches no removal
// function (Guard 6, pinned by test/workspace-tree-erasure-reconciler.test.ts's import census). The reap
// arm is a separate reviewed PR under #13388, so the irreversible flip is a code review, not a flag.
// Its imports are deliberately leaves (no workspace.ts, no workspace-resolver.ts). It reaches observability.ts
// only through the ledger's idHashPrefix (the pepper-keyed 8-hex prefix and its one pepper-unset event); the
// Guard 6 import census still proves the whole graph holds no removal function and no fs mutator.

import { lstatSync, readdirSync } from "node:fs";
import { isAbsolute, join } from "node:path";
import * as Sentry from "@sentry/nextjs";
import { createServiceClient } from "@/lib/supabase/service";
import { describeHostIdentity } from "./host-identity";
import { idHashPrefix, workspaceTreeErasureOwnerGone, type Rpc } from "./workspace-tree-erasure-ledger";

export const ORPHAN_SWEEP_INTERVAL_MS = 6 * 60 * 60_000;
export const ORPHAN_SWEEP_FIRST_DELAY_MS = 10 * 60_000;
/** Only trees whose dir mtime is older than this are asked about (a fresh provision is never an orphan). */
export const ORPHAN_MIN_AGE_MS = 60 * 60_000;
/** Cap on hash prefixes per line so one line stays bounded. */
export const ORPHAN_HASH_PREFIX_CAP = 50;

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

export interface SweepDeps {
  service: () => Rpc;
  identity: () => { id: string; source: string };
  roots: () => { label: SweepRootLabel; root: string }[];
  now: () => number;
  emitLine: (line: string) => void;
  breadcrumb: (data: Record<string, unknown>) => void;
  build: string;
}

export function defaultSweepDeps(): SweepDeps {
  return {
    service: () => createServiceClient(),
    identity: () => describeHostIdentity(),
    roots: () => sweepRoots(),
    now: () => Date.now(),
    emitLine: (line) => process.stdout.write(`${line}\n`),
    breadcrumb: (data) => Sentry.addBreadcrumb({ category: "workspace-tree-orphan-sweep", level: "info", data }),
    build: process.env.BUILD_SHA || "dev",
  };
}

/** One report-only pass. Never throws; returns the lines it emitted. */
export async function runOrphanSweep(deps: SweepDeps): Promise<string[]> {
  let host: string;
  try {
    const ident = deps.identity();
    if (ident.source !== "web-host-key") return [];
    host = ident.id;
  } catch {
    return [];
  }
  const lines: string[] = [];
  const emit = (label: SweepRootLabel, line: string, crumb: Record<string, unknown>) => {
    lines.push(line);
    try {
      deps.emitLine(line);
      deps.breadcrumb({ host, root: label, ...crumb, mode: "report_only" });
    } catch {
      /* reporting must never throw */
    }
  };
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
        const st = lstatSync(join(root, name));
        if (!st.isDirectory() || st.isSymbolicLink()) continue;
        if (deps.now() - st.mtimeMs < ORPHAN_MIN_AGE_MS) continue;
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

/** Start the sweep loop (first pass after 10 min, then every 6 h). unref'd. Returns a stop for SIGTERM. */
export function startWorkspaceTreeOrphanSweep(deps: SweepDeps = defaultSweepDeps()): { stop: () => void } {
  let running = false;
  const pass = async () => {
    if (running) return;
    running = true;
    try {
      await runOrphanSweep(deps);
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
