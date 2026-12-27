// #13364 — per-host workspace-tree erasure reconciler (AC-9, Guard 5) and the report-only orphan sweep
// (AC-11, Guard 6). The reconciler is driven through injected deps and an in-memory fake of the
// migration-195 RPCs; the root proof and the sweep run on a real mkdtemp filesystem.
import { describe, test, expect, beforeEach, afterEach, vi } from "vitest";

// The 8-hex id prefix is pepper-keyed (CTO D4): set one before observability.ts reads it at module init.
vi.hoisted(() => {
  process.env.SENTRY_USERID_PEPPER = "test-pepper-reconciler";
});
import { spawnSync } from "node:child_process";
import { chmodSync, closeSync, existsSync, fstatSync, mkdirSync, mkdtempSync, openSync, readdirSync, readFileSync, realpathSync, rmSync, statSync, symlinkSync, writeFileSync } from "fs";
import { tmpdir } from "os";
import { dirname, join, resolve } from "path";
import {
  defaultReconcilerDeps,
  ESCALATION_REPEAT_MS,
  newEmitState,
  proveReapRoots,
  RECONCILER_BATCH,
  reconcileTick,
  WORKSPACE_TREE_ERASURE_KINDS,
  WORKSPACE_TREE_ERASURE_RECONCILER_OP,
  type ReconcilerDeps,
} from "../server/workspace-tree-erasure-reconciler";
import {
  defaultSweepDeps,
  newSweepState,
  runOrphanSweep,
  type SweepDeps,
} from "../server/workspace-tree-orphan-sweep";
import { WorkspaceReapError } from "../server/workspace-reap-error";

const A = "aaaaaaaa-1111-4111-8111-111111111111";
const B = "bbbbbbbb-2222-4222-8222-222222222222";
const DAY = 86_400;

interface FakeState {
  requests: Map<string, number>; // id -> age seconds
  done: Set<string>; // `${id}|${host}`
  gone: Map<string, unknown>; // owner_gone result per id (default true); an Error = RPC error
  listError?: { message: string; code?: string };
  markError?: { message: string; code?: string };
  finalizeError?: { message: string; code?: string };
  touchError?: { message: string; code?: string };
  finalized: number;
  /** finalize's R4-5 late-member retain count (migration 197). */
  retained?: number;
  /** A raw finalize row overriding the default (e.g. a 196-shaped row without `retained`). */
  finalizeRow?: Record<string, unknown>;
  mismatch: string[];
  calls: { name: string; args: Record<string, unknown> }[];
}

function fakeService(st: FakeState) {
  return {
    rpc: async (name: string, args: Record<string, unknown>) => {
      st.calls.push({ name, args });
      switch (name) {
        case "list_workspace_tree_erasure_open": {
          if (st.listError) return { data: null, error: st.listError };
          // Every fake row shares one requested_at, so the keyset (requested_at, workspace_id) orders by id.
          const after = args.p_after_workspace_id as string | undefined;
          const rows = [...st.requests.keys()]
            .sort()
            .filter((id) => !st.done.has(`${id}|${args.p_host_key}`))
            .filter((id) => after === undefined || id > after)
            .slice(0, args.p_limit as number)
            .map((id) => ({ workspace_id: id, requested_at: "2026-12-01T00:00:00Z" }));
          return { data: rows, error: null };
        }
        case "workspace_tree_erasure_owner_gone": {
          const v = st.gone.has(args.p_workspace_id as string) ? st.gone.get(args.p_workspace_id as string) : true;
          if (v instanceof Error) return { data: null, error: { message: v.message } };
          return { data: v, error: null };
        }
        case "touch_workspace_tree_erasure_host":
          if (st.touchError) return { data: null, error: st.touchError };
          return { data: null, error: null };
        case "mark_workspace_tree_erasure_done":
          if (st.markError) return { data: null, error: st.markError };
          st.done.add(`${args.p_workspace_id}|${args.p_host_key}`);
          return { data: null, error: null };
        case "finalize_workspace_tree_erasure":
          if (st.finalizeError) return { data: null, error: st.finalizeError };
          return { data: [st.finalizeRow ?? { finalized: st.finalized, mismatch_host_keys: st.mismatch, retained: st.retained ?? 0 }], error: null };
        case "workspace_tree_erasure_open_ages":
          return {
            data: [...st.requests.entries()].map(([id, age]) => ({
              age_seconds: age,
              owner_gone: (st.gone.has(id) ? st.gone.get(id) : true) === true,
              missing_host_keys: ((args.p_roster as string[]) ?? []).filter((k) => !st.done.has(`${id}|${k}`)),
            })),
            error: null,
          };
        default:
          return { data: null, error: { message: `unexpected rpc ${name}` } };
      }
    },
  };
}

let st: FakeState;
let deps: ReconcilerDeps;
let reaped: string[];
let order: string[];
let events: { kind: string; tags: Record<string, string>; op?: string; extra?: Record<string, unknown> }[];
let lines: string[];
let nowMs: number;

function makeDeps(over: Partial<ReconcilerDeps> = {}): ReconcilerDeps {
  return {
    service: () => {
      const s = fakeService(st);
      const rpc = s.rpc;
      return {
        ...s,
        rpc: (async (name: string, args: Record<string, unknown>) => {
          if (name === "workspace_tree_erasure_owner_gone") order.push(`gone:${args.p_workspace_id}`);
          return rpc(name, args);
        }) as never,
      } as never;
    },
    identity: () => ({ id: "web-2", source: "web-host-key" }),
    roster: () => ({ keys: ["web-3", "web-2"], valid: true }),
    paused: async () => ({ value: false, answered: true }),
    rootProof: () => ({ ok: true }),
    reap: async (id) => {
      order.push(`reap:${id}`);
      reaped.push(id);
    },
    abortSessions: (id) => void order.push(`abort:${id}`),
    drainSessions: async (id) => void order.push(`drain:${id}`),
    holdsLease: (id) => (order.push(`lease:${id}`), false),
    prodHostRun: () => true,
    claimedHostKey: () => "web-2",
    now: () => nowMs,
    emitLine: (l) => lines.push(l),
    report: ((_e: unknown, o: { tags?: Record<string, string>; op?: string; extra?: Record<string, unknown> }) =>
      events.push({ kind: o.tags?.kind ?? "", tags: o.tags ?? {}, op: o.op, extra: o.extra })) as never,
    build: "abc1234",
    ...over,
  };
}

const kinds = () => events.map((e) => e.kind);
const rpcNames = () => st.calls.map((c) => c.name);

beforeEach(() => {
  st = { requests: new Map([[A, 60]]), done: new Set(), gone: new Map(), finalized: 0, mismatch: [], calls: [] };
  reaped = [];
  order = [];
  events = [];
  lines = [];
  nowMs = 1_800_000_000_000;
  deps = makeDeps();
});

describe("reconciler tick (AC-9)", () => {
  test("happy path: lists for THIS host, reaps after owner_gone, writes its done row, finalizes against the roster, emits a plain build-anchored line", async () => {
    await reconcileTick(deps, newEmitState());
    const list = st.calls.find((c) => c.name === "list_workspace_tree_erasure_open");
    expect(list?.args).toEqual({ p_host_key: "web-2", p_limit: 25 });
    expect(reaped).toEqual([A]);
    expect(st.done.has(`${A}|web-2`)).toBe(true);
    expect(st.calls.find((c) => c.name === "finalize_workspace_tree_erasure")?.args).toEqual({ p_roster: ["web-3", "web-2"] });
    expect(lines).toHaveLength(1);
    expect(lines[0]).toMatch(
      /^workspace_tree_erasure_reconciler host=web-2 build=abc1234 open=1 done=1 failed=0 skipped_live=0 not_gone=0 finalized=0 root=ok paused=0 oldest_open_age_s=60$/,
    );
    expect(lines[0]).not.toContain(A);
    expect(events).toEqual([]);
  });

  test("only requests lacking this host's done row are worked", async () => {
    st.done.add(`${A}|web-2`);
    st.done.add(`${B}|web-3`);
    st.requests.set(B, 10);
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([B]);
  });

  test("pause flag: no reap, no done row, no finalize; logs paused=1 with root=skipped (the root proof did not run)", async () => {
    let proofs = 0;
    deps = makeDeps({ paused: async () => ({ value: true, answered: true }), rootProof: () => (proofs++, { ok: true }) });
    await reconcileTick(deps, newEmitState());
    // R3-1 heartbeat + R3-2 read-only age read only
    expect(rpcNames()).toEqual(["touch_workspace_tree_erasure_host", "workspace_tree_erasure_open_ages"]);
    expect(reaped).toEqual([]);
    expect(proofs).toBe(0);
    expect(lines[0]).toMatch(/ root=skipped paused=1 oldest_open_age_s=60$/);
  });

  test("identity gate: a non web-host-key source (or a throw) works on nothing; one identity-unverified event per process", async () => {
    const es = newEmitState();
    deps = makeDeps({ identity: () => ({ id: "web-1a", source: "web-host-key" }) }); // the host-key regex, not the source, decides
    await reconcileTick(deps, es);
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }) });
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    deps = makeDeps({
      identity: () => {
        throw new Error("no id in production");
      },
    });
    await reconcileTick(deps, es);
    // R4-7: the only RPC is the heartbeat under the CLAIMED web-N key (it can only make finalize refuse)
    expect(st.calls).toEqual(Array(4).fill({ name: "touch_workspace_tree_erasure_host", args: { p_host_key: "web-2" } }));
    expect(reaped).toEqual([]);
    expect(kinds()).toEqual(["identity-unverified"]);
  });

  test("root proof failure: no request worked, no done row, kind=root-unverified, root=unverified", async () => {
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "workspaces_root_empty_unmapped" }) });
    await reconcileTick(deps, newEmitState());
    expect(rpcNames()).not.toContain("list_workspace_tree_erasure_open");
    expect(rpcNames()).not.toContain("mark_workspace_tree_erasure_done");
    expect(reaped).toEqual([]);
    expect(kinds()).toContain("root-unverified");
    expect(lines[0]).toMatch(/ root=unverified /);
  });

  test("owner not gone: no reap, no done row", async () => {
    st.gone.set(A, false);
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
    expect(st.done.size).toBe(0);
    expect(lines[0]).toMatch(/ not_gone=1 /);
  });

  test("live-lease guard: a lease this host holds skips and counts skipped_live", async () => {
    deps = makeDeps({ holdsLease: (id) => id === A });
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(/ skipped_live=1 /);
  });

  test("CTO D1 + R4-3: no workspace_members read; after owner-gone the sessions are aborted and drained, owner-gone is asked AGAIN, THEN the lease check, THEN the reap", async () => {
    await reconcileTick(deps, newEmitState());
    expect(order).toEqual([`gone:${A}`, `abort:${A}`, `drain:${A}`, `gone:${A}`, `lease:${A}`, `reap:${A}`]);
    const src = readFileSync(resolve(__dirname, "../server/workspace-tree-erasure-reconciler.ts"), "utf8").replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, "");
    expect(src).not.toMatch(/workspace_members/);
    expect(src).toMatch(/abortSessions: \(id\) => abortAllSessionsForWorkspace\(id, "workspace_erased"\),/);
    expect(src).toMatch(/waitForWorkspaceSessionsToDeregister\(id\)/);
  });

  test("a not-gone owner is never aborted or drained", async () => {
    st.gone.set(A, false);
    await reconcileTick(deps, newEmitState());
    expect(order).toEqual([`gone:${A}`]);
  });

  test("a failed reap writes no done row and counts failed", async () => {
    deps = makeDeps({
      reap: async () => {
        throw new Error("rm failed");
      },
    });
    await reconcileTick(deps, newEmitState());
    expect(st.done.size).toBe(0);
    expect(lines[0]).toMatch(/ failed=1 /);
    expect(lines[0]).toMatch(/ reasons=reap_failed$/);
  });

  test("empty or invalid roster: finalize is NOT called, kind=roster-empty, done rows still written, reasons=roster_invalid (R2-5)", async () => {
    deps = makeDeps({ roster: () => ({ keys: [], valid: false }) });
    await reconcileTick(deps, newEmitState());
    expect(rpcNames()).not.toContain("finalize_workspace_tree_erasure");
    expect(st.done.has(`${A}|web-2`)).toBe(true);
    expect(kinds()).toContain("roster-empty");
    expect(lines[0]).toMatch(/ root=ok paused=0 oldest_open_age_s=60 reasons=roster_invalid$/);
  });

  test("a done row from a host outside the roster emits kind=roster-mismatch naming it, and reasons=roster_mismatch (R2-5)", async () => {
    st.mismatch = ["web-9"];
    await reconcileTick(deps, newEmitState());
    const e = events.find((x) => x.kind === "roster-mismatch");
    expect(e?.tags.mismatch_hosts).toBe("web-9");
    expect(lines[0]).toMatch(/ reasons=roster_mismatch$/);
  });

  test("absent table: tick skipped, never throws, kind=table-absent once per process", async () => {
    st.listError = { message: "Could not find the function", code: "PGRST202" };
    const es = newEmitState();
    await expect(reconcileTick(deps, es)).resolves.toBeDefined();
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "table-absent")).toHaveLength(1);
    expect(reaped).toEqual([]);
  });

  test("escalation: 20d and 28d tiers on the oldest owner-gone request, each re-emitted at most hourly, naming the missing hosts", async () => {
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "x" }) }); // keep the request open
    const es = newEmitState();
    st.requests.set(A, 20 * DAY + 5);
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "escalation-20d")).toHaveLength(1);
    expect(events.find((e) => e.kind === "escalation-20d")?.tags.missing_hosts).toBe("web-3,web-2");
    nowMs += ESCALATION_REPEAT_MS;
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "escalation-20d")).toHaveLength(2);
    st.requests.set(A, 28 * DAY + 5);
    await reconcileTick(deps, es);
    expect(kinds()).toContain("escalation-28d");
    expect(lines.at(-1)).toMatch(new RegExp(` oldest_open_age_s=${28 * DAY + 5}( |$)`));
  });

  test("a request older than 24 h whose owner still exists emits kind=request-stale-owner", async () => {
    st.gone.set(A, false);
    st.requests.set(A, DAY + 60);
    await reconcileTick(deps, newEmitState());
    expect(kinds()).toContain("request-stale-owner");
    expect(reaped).toEqual([]);
  });

  test("every event is under the existing op and carries a kind from the closed set", async () => {
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "x" }), roster: () => ({ keys: [], valid: false }) });
    await reconcileTick(deps, newEmitState());
    expect(events.length).toBeGreaterThan(0);
    for (const e of events) {
      expect(e.op).toBe("workspace-tree-erasure");
      expect(WORKSPACE_TREE_ERASURE_KINDS).toContain(e.kind as never);
    }
    expect(WORKSPACE_TREE_ERASURE_RECONCILER_OP).toBe("workspace-tree-erasure");
  });
});

describe("Guard 5 — the reconciler never reaps a live owner's tree", () => {
  test("row 1: an owner_gone RPC error is NOT gone (no reap)", async () => {
    st.gone.set(A, new Error("timeout"));
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(/ reasons=proof_error$/);
  });

  test("row 1b: a non-boolean result (the string 'true', 1) is NOT gone", async () => {
    for (const v of ["true", 1, null]) {
      st.gone.set(A, v);
      await reconcileTick(deps, newEmitState());
    }
    expect(reaped).toEqual([]);
  });

  test("row 3: a 2-request tick where request 1 is gone and request 2 is live reaps only request 1", async () => {
    st.requests = new Map([
      [A, 100],
      [B, 50],
    ]);
    st.gone.set(B, false);
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([A]);
    expect(st.done.has(`${B}|web-2`)).toBe(false);
  });

  test("row 4: owner_gone is asked BEFORE the reap, for the same id", async () => {
    await reconcileTick(deps, newEmitState());
    expect(order[0]).toBe(`gone:${A}`);
    expect(order.at(-1)).toBe(`reap:${A}`);
  });

  test("row 5: a live lease on this host skips the reap even when the owner is gone", async () => {
    deps = makeDeps({ holdsLease: () => true });
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
  });

  test("harness: a suite stub that always answers TRUE must still not reap a live-lease tree", async () => {
    st.gone.set(A, true);
    deps = makeDeps({ holdsLease: () => true });
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
  });

  test("row 2 (call-site census): the reap is reached from the reconciler only inside reapIfOwnerGone, after the proof", () => {
    const src = readFileSync(resolve(__dirname, "../server/workspace-tree-erasure-reconciler.ts"), "utf8").replace(
      /\/\/[^\n]*|\/\*[\s\S]*?\*\//g,
      "",
    );
    const chokepoint = src.match(/export async function reapIfOwnerGone\([\s\S]*?\n}\n/)?.[0] ?? "";
    expect(chokepoint).not.toBe("");
    // exactly one invocation of the injected reaper in the module, and it is inside the chokepoint
    expect(src.match(/deps\.reap\(/g)).toHaveLength(1);
    expect(chokepoint).toMatch(/deps\.reap\(/);
    // the proof precedes the reap inside the chokepoint
    expect(chokepoint.indexOf("workspaceTreeErasureOwnerGone(")).toBeGreaterThan(-1);
    expect(chokepoint.indexOf("workspaceTreeErasureOwnerGone(")).toBeLessThan(chokepoint.indexOf("deps.reap("));
    expect(chokepoint.indexOf("deps.holdsLease(")).toBeLessThan(chokepoint.indexOf("deps.reap("));
    // the real reaper is only ever bound as the injected dep, never called elsewhere
    expect(src.match(/reapWorkspaceTenantArtifacts\(/g)).toHaveLength(1);
    expect(src).toMatch(/reap: \(id\) => reapWorkspaceTenantArtifacts\(id\),/);
  });

  test("row 2b (importer census): only account-delete and the reconciler import reapWorkspaceTenantArtifacts in server/ and app/", () => {
    const appRoot = resolve(__dirname, "..");
    const hits: string[] = [];
    const walk = (dir: string) => {
      for (const e of readdirSync(dir, { withFileTypes: true })) {
        const p = join(dir, e.name);
        if (e.isDirectory()) {
          if (e.name !== "node_modules") walk(p);
        } else if (
          /\.(ts|tsx)$/.test(e.name) &&
          /(?:import|export)\s*\{[^}]*\breapWorkspaceTenantArtifacts\b[^}]*\}\s*from|function reapWorkspaceTenantArtifacts\b/.test(
            readFileSync(p, "utf8"),
          )
        ) {
          hits.push(p.slice(appRoot.length + 1));
        }
      }
    };
    walk(join(appRoot, "server"));
    walk(join(appRoot, "app"));
    walk(join(appRoot, "lib"));
    expect(hits.sort()).toEqual(
      ["server/account-delete.ts", "server/workspace-tree-erasure-reconciler.ts", "server/workspace.ts"].sort(),
    );
  });
});

// ---------------------------------------------------------------------------------------------------
// PR #13387 review: keyset cursor (CTO D3), tick-failed (E7), throttles and test-design survivors (E10).
// ---------------------------------------------------------------------------------------------------
const uuidN = (n: number) => `00000000-0000-4000-8000-${String(n).padStart(12, "0")}`;
const listCalls = () => st.calls.filter((c) => c.name === "list_workspace_tree_erasure_open").map((c) => c.args);

describe("keyset cursor (CTO D3)", () => {
  test("a full page advances an in-memory cursor; a short page resets it, so failing requests never starve the rest", async () => {
    st.requests = new Map(Array.from({ length: RECONCILER_BATCH + 5 }, (_, i) => [uuidN(i + 1), 60] as [string, number]));
    deps = makeDeps({
      reap: async () => {
        throw new Error("rm failed");
      },
    });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    const calls = listCalls();
    expect(calls[0]).toEqual({ p_host_key: "web-2", p_limit: RECONCILER_BATCH });
    expect(calls[1]).toEqual({
      p_host_key: "web-2",
      p_limit: RECONCILER_BATCH,
      p_after_requested_at: "2026-12-01T00:00:00Z",
      p_after_workspace_id: uuidN(RECONCILER_BATCH),
    });
    expect(calls[2]).toEqual({ p_host_key: "web-2", p_limit: RECONCILER_BATCH });
    expect(lines[1]).toMatch(/ open=5 /);
  });
});

describe("tick-failed (E7)", () => {
  const tickFailed = () => events.filter((e) => e.kind === "tick-failed");

  test("a list RPC error emits kind=tick-failed reason=rpc_error with a closed cause and no id, at most hourly per reason", async () => {
    st.listError = { message: `invalid input syntax for type uuid: "${A}"`, code: "22P02" };
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(tickFailed()).toHaveLength(1);
    expect(tickFailed()[0].tags).toMatchObject({ kind: "tick-failed", reason: "rpc_error", host: "web-2" });
    expect(tickFailed()[0].extra).toEqual({ cause: "list_workspace_tree_erasure_open:22P02" });
    expect(JSON.stringify(events)).not.toContain(A);
    nowMs += ESCALATION_REPEAT_MS;
    await reconcileTick(deps, es);
    expect(tickFailed()).toHaveLength(2);
  });

  test("mark_done_failed: no done row, failed=1, reasons=mark_done_failed and a tick-failed event naming it", async () => {
    st.markError = { message: "timeout", code: "57014" };
    await reconcileTick(deps, newEmitState());
    expect(st.done.size).toBe(0);
    expect(lines[0]).toMatch(/ failed=1 /);
    expect(lines[0]).toMatch(/ reasons=mark_done_failed$/);
    expect(tickFailed().map((e) => e.tags.reason)).toEqual(["mark_done_failed"]);
    expect(tickFailed()[0].extra).toEqual({ cause: "mark_workspace_tree_erasure_done:57014" });
  });

  test("reap_failed and proof_error each emit their own tick-failed reason", async () => {
    st.requests = new Map([
      [A, 100],
      [B, 50],
    ]);
    st.gone.set(B, new Error("timeout"));
    deps = makeDeps({
      reap: async () => {
        throw new Error(`rm ${A} failed`);
      },
    });
    await reconcileTick(deps, newEmitState());
    expect(tickFailed().map((e) => e.tags.reason).sort()).toEqual(["proof_error", "reap_failed"]);
    expect(JSON.stringify(events)).not.toContain(A);
    expect(JSON.stringify(events)).not.toContain(B);
  });

  test("service_unavailable emits tick-failed and prints root=skipped (R3-7: the root proof never ran)", async () => {
    let proofs = 0;
    deps = makeDeps({
      service: () => {
        throw new Error("no service key");
      },
      rootProof: () => (proofs++, { ok: true }),
    });
    await reconcileTick(deps, newEmitState());
    expect(proofs).toBe(0);
    expect(lines[0]).toMatch(/ root=skipped paused=0 oldest_open_age_s=0 reasons=service_unavailable$/);
    expect(lines[0]).not.toMatch(/ root=ok /);
    expect(tickFailed().map((e) => e.tags.reason)).toEqual(["service_unavailable"]);
  });

  test("a list or finalize failure never suppresses the age read and the escalation (own try)", async () => {
    st.listError = { message: "boom" };
    st.finalizeError = { message: "boom" };
    st.requests.set(A, 20 * DAY + 5);
    await reconcileTick(deps, newEmitState());
    expect(kinds()).toContain("escalation-20d");
    expect(lines[0]).toMatch(new RegExp(` oldest_open_age_s=${20 * DAY + 5} reasons=escalation_20d,rpc_error$`));
  });
});

describe("throttles and survivors (E7, E10)", () => {
  test("roster-empty is throttled hourly", async () => {
    deps = makeDeps({ roster: () => ({ keys: [], valid: false }) });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "roster-empty")).toHaveLength(1);
    nowMs += ESCALATION_REPEAT_MS;
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "roster-empty")).toHaveLength(2);
  });

  test("roster-mismatch is throttled hourly", async () => {
    st.mismatch = ["web-9"];
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "roster-mismatch")).toHaveLength(1);
    nowMs += ESCALATION_REPEAT_MS;
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "roster-mismatch")).toHaveLength(2);
  });

  test("root-unverified is throttled hourly PER REASON", async () => {
    let reason = "workspaces_root_empty_unmapped";
    deps = makeDeps({ rootProof: () => ({ ok: false, reason }) });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    reason = "worktree_root_not_writable";
    await reconcileTick(deps, es);
    expect(events.filter((e) => e.kind === "root-unverified").map((e) => e.tags.reason)).toEqual([
      "workspaces_root_empty_unmapped",
      "worktree_root_not_writable",
    ]);
  });

  test("identity-unverified is stdout-only (no Sentry) when the host-identity canary test says this is not a prod host run", async () => {
    deps = makeDeps({ identity: () => ({ id: "dev-local", source: "dev-sentinel" }), prodHostRun: () => false });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(events).toEqual([]);
    expect(lines).toEqual(["workspace_tree_erasure_reconciler identity=unverified source=dev-sentinel sentry=skipped"]);
    expect(st.calls).toEqual([]);
  });

  test("escalation keys on owner-gone requests only; a non-gone 30d request escalates nothing but warns stale-owner", async () => {
    st.gone.set(A, false);
    st.requests.set(A, 30 * DAY);
    await reconcileTick(deps, newEmitState());
    expect(kinds()).not.toContain("escalation-20d");
    expect(kinds()).not.toContain("escalation-28d");
    expect(kinds()).toContain("request-stale-owner");
  });

  test("stale-owner keys on NOT-gone requests only; an owner-gone 2-day request never warns", async () => {
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "x" }) });
    st.requests.set(A, 2 * DAY);
    await reconcileTick(deps, newEmitState());
    expect(kinds()).not.toContain("request-stale-owner");
  });

  test("a non-zero finalize count reaches the tick line", async () => {
    st.finalized = 2;
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).toMatch(/ finalized=2 /);
  });
});

// ---------------------------------------------------------------------------------------------------
// Fix round 2 (PR #13387): R2-3 canary detection, R2-4 held pause value, R2-5 roster/identity reasons,
// the cursor cleared on a list error.
// ---------------------------------------------------------------------------------------------------
describe("R2-3: the identity canary test is host-identity.ts's own, never an empty private IP", () => {
  const ROSTER = JSON.stringify({ "web-3": "10.0.1.3" });
  const prodNicLate = {
    NODE_ENV: "production",
    SOLEUR_PROXY_BIND: "0.0.0.0", // only the ci-deploy PROD docker run sets this literal
    SOLEUR_HOST_KEY: "web-3",
    SOLEUR_HOST_ROSTER: ROSTER,
    SOLEUR_HOST_PRIVATE_IP: "", // the #12910 incident shape: private NIC late at deploy
  } as unknown as NodeJS.ProcessEnv;
  const canary = { ...prodNicLate, SOLEUR_PROXY_BIND: "" } as unknown as NodeJS.ProcessEnv;

  const fromEnv = (env: NodeJS.ProcessEnv) => {
    const d = defaultReconcilerDeps(env);
    return makeDeps({ identity: d.identity, prodHostRun: d.prodHostRun, claimedHostKey: d.claimedHostKey });
  };

  test("a prod host with an EMPTY private IP (no canary marker) pages identity-unverified and prints a DEGRADED tick line", async () => {
    deps = fromEnv(prodNicLate);
    const es = newEmitState();
    const r = await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(r.ran).toBe(false);
    // R4-7: it still heartbeats under the claimed key (finalize on a stale roster must see it), and does nothing else
    expect(st.calls).toEqual(Array(2).fill({ name: "touch_workspace_tree_erasure_host", args: { p_host_key: "web-3" } }));
    expect(kinds()).toEqual(["identity-unverified"]); // once per process
    expect(lines).toHaveLength(2); // one line per tick, so the status probe sees the host
    expect(lines[0]).toBe(
      "workspace_tree_erasure_reconciler host=web-3 build=abc1234 open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=0 oldest_open_age_s=0 reasons=identity_unverified",
    );
  });

  test("the deploy canary (SOLEUR_PROXY_BIND empty) stays stdout-only, with no tick line", async () => {
    deps = fromEnv(canary);
    await reconcileTick(deps, newEmitState());
    expect(events).toEqual([]);
    expect(lines).toEqual([expect.stringMatching(/^workspace_tree_erasure_reconciler identity=unverified source=\S+ sentry=skipped$/)]);
  });

  test("a claimed key that is not roster-shaped is reported as host=unverified", async () => {
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }), claimedHostKey: () => "" });
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).toMatch(/^workspace_tree_erasure_reconciler host=unverified build=abc1234 .* reasons=identity_unverified$/);
  });

  test("the reconciler no longer reads SOLEUR_HOST_PRIVATE_IP itself", () => {
    const src = readFileSync(resolve(__dirname, "../server/workspace-tree-erasure-reconciler.ts"), "utf8").replace(/\/\/[^\n]*|\/\*[\s\S]*?\*\//g, "");
    expect(src).not.toMatch(/SOLEUR_HOST_PRIVATE_IP|hostPrivateIp/);
    // R3-6: the one prod-run predicate, used alone (never reportFallback, which also folds in the identity verdict)
    expect(src).toMatch(/prodHostRun: \(\) => isProdHostRun\(env\)/);
    expect(src).not.toMatch(/reportFallback|hostIdentityBootReport/);
  });
});

describe("R2-4: the pause read holds the last value Flagsmith answered", () => {
  const read = (...seq: ({ value: boolean; answered: boolean } | "throw")[]) => {
    let i = 0;
    return async () => {
      const r = seq[Math.min(i++, seq.length - 1)];
      if (r === "throw") throw new Error("flagsmith down");
      return r;
    };
  };

  test("no answer yet and Flagsmith unanswered: paused, and the tick line says why", async () => {
    deps = makeDeps({ paused: read({ value: false, answered: false }) });
    await reconcileTick(deps, newEmitState());
    expect(rpcNames()).toEqual(["touch_workspace_tree_erasure_host", "workspace_tree_erasure_open_ages"]);
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(/ root=skipped paused=1 oldest_open_age_s=60 reasons=flag_unavailable$/);
  });

  test("a read that throws with nothing known is also paused", async () => {
    deps = makeDeps({ paused: read("throw") });
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(/ paused=1 .*reasons=flag_unavailable$/);
  });

  test("Flagsmith said ON, then a blip whose env-mirror value is OFF: still paused (no reap on a blip)", async () => {
    deps = makeDeps({ paused: read({ value: true, answered: true }, { value: false, answered: false }) });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(reaped).toEqual([]);
    expect(lines.map((l) => / paused=1 /.test(l))).toEqual([true, true]);
    expect(lines[1]).not.toMatch(/flag_unavailable/);
  });

  test("Flagsmith said OFF, then a blip (or a throw): the held OFF keeps the reconciler running", async () => {
    deps = makeDeps({ paused: read({ value: false, answered: true }, { value: true, answered: false }, "throw") });
    const es = newEmitState();
    await reconcileTick(deps, es);
    st.done.clear();
    await reconcileTick(deps, es);
    st.done.clear();
    await reconcileTick(deps, es);
    expect(reaped).toEqual([A, A, A]);
    expect(lines.every((l) => / paused=0 /.test(l))).toBe(true);
  });

  test("the default read uses the detailed flag read (answered = Flagsmith answered, or no Flagsmith is configured)", () => {
    const src = readFileSync(resolve(__dirname, "../server/workspace-tree-erasure-reconciler.ts"), "utf8");
    expect(src).toMatch(/readRuntimeFlagDetailed\(WORKSPACE_TREE_ERASURE_PAUSE_FLAG, ANON_IDENTITY\)/);
    expect(src).not.toMatch(/getRuntimeFlag\(WORKSPACE_TREE_ERASURE_PAUSE_FLAG/);
  });
});

describe("keyset cursor: cleared on a list error", () => {
  test("full page, then a list error, then the next call is sent WITHOUT a cursor", async () => {
    st.requests = new Map(Array.from({ length: RECONCILER_BATCH + 5 }, (_, i) => [uuidN(i + 1), 60] as [string, number]));
    deps = makeDeps({
      reap: async () => {
        throw new Error("rm failed");
      },
    });
    const es = newEmitState();
    await reconcileTick(deps, es); // full page -> cursor set
    st.listError = { message: "Could not find the function", code: "PGRST202" }; // e.g. code ahead of migration 196
    await reconcileTick(deps, es);
    st.listError = undefined;
    await reconcileTick(deps, es);
    const calls = listCalls();
    expect(calls).toHaveLength(3);
    expect(calls[1]).toHaveProperty("p_after_workspace_id");
    expect(calls[2]).toEqual({ p_host_key: "web-2", p_limit: RECONCILER_BATCH });
  });
});

// ---------------------------------------------------------------------------------------------------
// Fix round 3 (PR #13387): R3-1 heartbeat, R3-2 paused ticks still read the ages, R3-3 escalation reason words,
// R3-6 the prod-run predicate alone, R3-7 (service_unavailable -> root=skipped, above).
// ---------------------------------------------------------------------------------------------------
describe("R3-1: every running tick sends the host heartbeat", () => {
  test("first RPC of the tick, for THIS host, before the pause read, the roster and the root proof", async () => {
    const seq: string[] = [];
    deps = makeDeps({
      paused: async () => (seq.push("pause"), { value: false, answered: true }),
      roster: () => (seq.push("roster"), { keys: ["web-3", "web-2"], valid: true }),
      rootProof: () => (seq.push("proof"), { ok: true }),
    });
    const base = deps.service;
    deps.service = () => {
      const svc = base() as unknown as { rpc: (n: string, a: Record<string, unknown>) => Promise<unknown> };
      return { rpc: (n: string, a: Record<string, unknown>) => (seq.push(`rpc:${n}`), svc.rpc(n, a)) } as never;
    };
    await reconcileTick(deps, newEmitState());
    expect(st.calls[0]).toEqual({ name: "touch_workspace_tree_erasure_host", args: { p_host_key: "web-2" } });
    const hb = seq.indexOf("rpc:touch_workspace_tree_erasure_host");
    expect(hb).toBe(0);
    for (const later of ["pause", "roster", "proof"]) expect(seq.indexOf(later), later).toBeGreaterThan(hb);
    expect(rpcNames().filter((n) => n === "touch_workspace_tree_erasure_host")).toHaveLength(1);
  });

  test("sent on a paused tick, a root-unverified tick and an invalid-roster tick too", async () => {
    for (const over of [
      { paused: async () => ({ value: true, answered: true }) },
      { rootProof: () => ({ ok: false, reason: "workspaces_root_empty_unmapped" }) },
      { roster: () => ({ keys: [], valid: false }) },
    ] as Partial<ReconcilerDeps>[]) {
      st.calls = [];
      await reconcileTick(makeDeps(over), newEmitState());
      expect(st.calls[0]?.name).toBe("touch_workspace_tree_erasure_host");
    }
  });

  test("R4-7: an unverified identity heartbeats under the CLAIMED web-N key only (a prod run); none without a claim", async () => {
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }) });
    await reconcileTick(deps, newEmitState());
    expect(st.calls).toEqual([{ name: "touch_workspace_tree_erasure_host", args: { p_host_key: "web-2" } }]);
    st.calls = [];
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }), claimedHostKey: () => "hetzner-1" });
    await reconcileTick(deps, newEmitState());
    expect(st.calls).toEqual([]);
    // the canary (not a prod run) never heartbeats
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }), prodHostRun: () => false });
    await reconcileTick(deps, newEmitState());
    expect(st.calls).toEqual([]);
  });

  test("R4-7: an unverified identity's failed heartbeat rides its tick line and pages tick-failed (hourly)", async () => {
    st.touchError = { message: "timeout", code: "57014" };
    deps = makeDeps({ identity: () => ({ id: "hetzner-1", source: "key-unverified" }) });
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(lines[0]).toMatch(/^workspace_tree_erasure_reconciler host=web-2 .* reasons=heartbeat_failed,identity_unverified$/);
    const tf = events.filter((e) => e.kind === "tick-failed");
    expect(tf).toHaveLength(1);
    expect(tf[0].tags).toMatchObject({ host: "web-2", reason: "heartbeat_failed" });
    expect(tf[0].extra).toEqual({ cause: "touch_workspace_tree_erasure_host:57014" });
  });

  test("R4-7: a heartbeat failure is a reason word plus a throttled tick-failed event, never a tick abort", async () => {
    st.touchError = { message: "timeout", code: "57014" };
    const es = newEmitState();
    await reconcileTick(deps, es);
    expect(reaped).toEqual([A]);
    expect(st.done.has(`${A}|web-2`)).toBe(true);
    expect(rpcNames()).toContain("finalize_workspace_tree_erasure");
    expect(lines[0]).toMatch(/ root=ok paused=0 oldest_open_age_s=60 reasons=heartbeat_failed$/);
    expect(events).toEqual([
      { kind: "tick-failed", tags: { kind: "tick-failed", host: "web-2", reason: "heartbeat_failed" }, op: WORKSPACE_TREE_ERASURE_RECONCILER_OP, extra: { cause: "touch_workspace_tree_erasure_host:57014" } },
    ]);
    nowMs += ESCALATION_REPEAT_MS - 1;
    await reconcileTick(deps, es);
    expect(events).toHaveLength(1); // hourly
    expect(lines[1]).toMatch(/ reasons=heartbeat_failed$/);
  });

  test("R4-7: an absent heartbeat function (migration 197 not applied) is its own word, heartbeat_absent", async () => {
    st.touchError = { message: "Could not find the function", code: "PGRST202" };
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([A]);
    expect(lines[0]).toMatch(/ reasons=heartbeat_absent$/);
    expect(events.map((e) => [e.kind, e.tags.reason, e.extra?.cause])).toEqual([["tick-failed", "heartbeat_absent", "ledger_absent"]]);
  });
});

describe("R4-3: the owner-gone proof is asked again after the drain", () => {
  test("a member who joins during the drain keeps this host's copy: no reap, no done row, not_gone=1", async () => {
    deps = makeDeps({ drainSessions: async (id) => void (order.push(`drain:${id}`), st.gone.set(id, false)) });
    await reconcileTick(deps, newEmitState());
    expect(order).toEqual([`gone:${A}`, `abort:${A}`, `drain:${A}`, `gone:${A}`]);
    expect(reaped).toEqual([]);
    expect(st.done.size).toBe(0);
    expect(lines[0]).toMatch(/ not_gone=1 /);
  });

  test("an RPC error on the second proof is proof_error (no reap)", async () => {
    deps = makeDeps({ drainSessions: async (id) => void st.gone.set(id, new Error("connection reset")) });
    await reconcileTick(deps, newEmitState());
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(/ failed=1 /);
    expect(lines[0]).toMatch(/ reasons=proof_error$/);
  });
});

describe("R4-5: finalize's late-member retain count is reported", () => {
  test("retained > 0: kind=request-retained-late-member (hourly, count only) and reasons=retained_late_member on that tick", async () => {
    const es = newEmitState();
    st.retained = 2;
    await reconcileTick(deps, es);
    expect(lines[0]).toMatch(/ reasons=retained_late_member$/);
    const ev = events.filter((e) => e.kind === "request-retained-late-member");
    expect(ev).toHaveLength(1);
    expect(ev[0]).toMatchObject({ op: WORKSPACE_TREE_ERASURE_RECONCILER_OP, tags: { host: "web-2" }, extra: { retained: 2 } });
    expect(JSON.stringify(ev[0])).not.toContain(A);
    await reconcileTick(deps, es); // throttled
    expect(events.filter((e) => e.kind === "request-retained-late-member")).toHaveLength(1);
    st.retained = 0;
    await reconcileTick(deps, es);
    expect(lines[2]).not.toMatch(/retained_late_member/);
  });

  test("a 196-shaped finalize row (no retained column) reads as 0", async () => {
    st.finalizeRow = { finalized: 0, mismatch_host_keys: [] };
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).not.toMatch(/reasons=/);
  });
});

describe("R4-7: a paused tick with an invalid roster says so", () => {
  test("paused + invalid roster -> reasons carry roster_invalid (and it rides the escalation's last_reason)", async () => {
    st.requests.set(A, 20 * DAY + 5);
    deps = makeDeps({ paused: async () => ({ value: true, answered: true }), roster: () => ({ keys: [], valid: false }) });
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).toMatch(/ paused=1 .* reasons=escalation_20d,roster_invalid$/);
    expect(events.find((e) => e.kind === "escalation-20d")?.tags.last_reason).toBe("paused,roster_invalid");
    expect(rpcNames()).not.toContain("finalize_workspace_tree_erasure");
  });
});

describe("R3-2: a paused tick still reads the ages (read-only) and escalates", () => {
  test("paused + an owner-gone request older than 20 days sends escalation-20d with the pause as last_reason", async () => {
    st.requests.set(A, 20 * DAY + 5);
    deps = makeDeps({ paused: async () => ({ value: true, answered: true }) });
    await reconcileTick(deps, newEmitState());
    const e = events.find((x) => x.kind === "escalation-20d");
    expect(e).toBeDefined();
    expect(e?.tags.last_reason).toBe("paused");
    expect(e?.tags.missing_hosts).toBe("web-3,web-2");
    // read-only: nothing listed, proven, reaped, marked or finalized
    for (const n of ["list_workspace_tree_erasure_open", "workspace_tree_erasure_owner_gone", "mark_workspace_tree_erasure_done", "finalize_workspace_tree_erasure"]) {
      expect(rpcNames(), n).not.toContain(n);
    }
    expect(reaped).toEqual([]);
    expect(lines[0]).toMatch(new RegExp(` root=skipped paused=1 oldest_open_age_s=${20 * DAY + 5} reasons=escalation_20d$`));
  });

  test("a pause forced by an unanswered flag names both in last_reason", async () => {
    st.requests.set(A, 28 * DAY + 5);
    deps = makeDeps({ paused: async () => ({ value: false, answered: false }) });
    await reconcileTick(deps, newEmitState());
    expect(events.find((x) => x.kind === "escalation-28d")?.tags.last_reason).toBe("flag_unavailable,paused");
    expect(lines[0]).toMatch(/ paused=1 .* reasons=escalation_28d,flag_unavailable$/);
  });

  test("paused with no service client: no age read, the tick line still prints", async () => {
    deps = makeDeps({
      paused: async () => ({ value: true, answered: true }),
      service: () => {
        throw new Error("no service key");
      },
    });
    await reconcileTick(deps, newEmitState());
    expect(st.calls).toEqual([]);
    expect(lines[0]).toMatch(/ root=skipped paused=1 oldest_open_age_s=0 reasons=service_unavailable$/);
  });
});

describe("R3-3: escalation and stale-owner ride the tick line's reasons= every tick", () => {
  test("escalation_20d on every tick while it holds, even when the Sentry event is throttled", async () => {
    st.requests.set(A, 20 * DAY + 5);
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "x" }) }); // keep the request open
    const es = newEmitState();
    await reconcileTick(deps, es);
    await reconcileTick(deps, es);
    expect(kinds().filter((k) => k === "escalation-20d")).toHaveLength(1);
    expect(lines.map((l) => / reasons=[^ ]*\bescalation_20d\b/.test(l))).toEqual([true, true]);
  });

  test("a 28-day request carries escalation_28d (not also escalation_20d)", async () => {
    st.requests.set(A, 28 * DAY + 5);
    deps = makeDeps({ rootProof: () => ({ ok: false, reason: "x" }) });
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).toMatch(/ reasons=escalation_28d,x$/);
  });

  test("a stale-owner request carries stale_owner", async () => {
    st.gone.set(A, false);
    st.requests.set(A, DAY + 60);
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).toMatch(/ reasons=stale_owner$/);
  });

  test("a young owner-gone request adds no reason word (the healthy line stays OK)", async () => {
    await reconcileTick(deps, newEmitState());
    expect(lines[0]).not.toMatch(/ reasons=/);
  });
});

describe("R3-6: the reconciler decides 'prod web run' from isProdHostRun alone", () => {
  test("prod env, a VERIFIED web-host-key whose id is hetzner-3: identity-unverified and a DEGRADED tick line", async () => {
    const env = {
      NODE_ENV: "production",
      SOLEUR_PROXY_BIND: "0.0.0.0",
      SOLEUR_HOST_KEY: "hetzner-3",
      SOLEUR_HOST_ROSTER: JSON.stringify({ "hetzner-3": "10.0.1.3" }),
      SOLEUR_HOST_PRIVATE_IP: "10.0.1.3",
    } as unknown as NodeJS.ProcessEnv;
    const d = defaultReconcilerDeps(env);
    expect(d.identity()).toEqual({ id: "hetzner-3", source: "web-host-key" }); // host-identity verifies it
    deps = makeDeps({ identity: d.identity, prodHostRun: d.prodHostRun, claimedHostKey: d.claimedHostKey });
    const r = await reconcileTick(deps, newEmitState());
    expect(r.ran).toBe(false);
    expect(st.calls).toEqual([]);
    expect(kinds()).toEqual(["identity-unverified"]);
    expect(events[0].tags.source).toBe("web-host-key");
    expect(lines).toEqual([
      "workspace_tree_erasure_reconciler host=unverified build=abc1234 open=0 done=0 failed=0 skipped_live=0 not_gone=0 finalized=0 root=skipped paused=0 oldest_open_age_s=0 reasons=identity_unverified",
    ]);
  });

  test("the same env on the canary (empty bind) stays stdout-only", async () => {
    const env = {
      NODE_ENV: "production",
      SOLEUR_PROXY_BIND: "",
      SOLEUR_HOST_KEY: "hetzner-3",
      SOLEUR_HOST_ROSTER: JSON.stringify({ "hetzner-3": "10.0.1.3" }),
      SOLEUR_HOST_PRIVATE_IP: "10.0.1.3",
      SOLEUR_HOST_ID: "hetzner-3",
    } as unknown as NodeJS.ProcessEnv;
    const d = defaultReconcilerDeps(env);
    deps = makeDeps({ identity: d.identity, prodHostRun: d.prodHostRun, claimedHostKey: d.claimedHostKey });
    await reconcileTick(deps, newEmitState());
    expect(events).toEqual([]);
    expect(lines).toEqual(["workspace_tree_erasure_reconciler identity=unverified source=web-host-key sentry=skipped"]);
  });
});

describe("tick line <-> status probe parity (the real line, parsed by the real script)", () => {
  const SCRIPT = resolve(__dirname, "../scripts/workspace-tree-erasure-status.sh");
  // The journald fields the web container's stdout rows carry (live rows, 2026-12-04): the status script counts
  // only rows with this container, unit and stdout priority.
  const WEB_ROW = { CONTAINER_NAME: "soleur-web-platform", _SYSTEMD_UNIT: "docker.service", PRIORITY: "6" };
  const probe = (tickLines: string[], fields: Record<string, string> = WEB_ROW): { out: string; rc: number } => {
    const dir = mkdtempSync(join(tmpdir(), "soleur-wtes-parity-"));
    try {
      const rows = tickLines.map((m, i) => JSON.stringify({ dt: `2026-12-02 10:0${i}:00`, raw: JSON.stringify({ host_name: "soleur-x", ...fields, message: m }) }));
      writeFileSync(join(dir, "rows.jsonl"), rows.join("\n") + "\n");
      const stub = join(dir, "q.sh");
      writeFileSync(stub, `#!/usr/bin/env bash\ncat "${join(dir, "rows.jsonl")}"\n`);
      chmodSync(stub, 0o755);
      const r = spawnSync("bash", [SCRIPT], {
        env: { NODE_ENV: "test", PATH: process.env.PATH ?? "", BETTERSTACK_QUERY_SH: stub, WORKSPACE_TREE_ERASURE_HOSTS: "web-2 web-3" },
        encoding: "utf8",
      });
      return { out: r.stdout.trim(), rc: r.status ?? -1 };
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  };
  const tickAs = async (host: string, over: Partial<ReconcilerDeps> = {}): Promise<string> => {
    lines = [];
    await reconcileTick(makeDeps({ identity: () => ({ id: host, source: "web-host-key" }), ...over }), newEmitState());
    return lines[lines.length - 1];
  };

  test("healthy ticks from both hosts -> RECONCILER_OK with the summed counts", async () => {
    const r = probe([await tickAs("web-2"), await tickAs("web-3")]);
    expect(r.rc).toBe(0);
    expect(r.out).toMatch(/^RECONCILER_OK open=\d+ failed=0 oldest_open_age_s=60$/);
  });

  test("the same healthy ticks from another container -> RECONCILER_STALE (the script counts the web container only)", async () => {
    const r = probe([await tickAs("web-2"), await tickAs("web-3")], { ...WEB_ROW, CONTAINER_NAME: "soleur-web-platform-canary" });
    expect(r.rc).toBe(1);
    expect(r.out).toBe("RECONCILER_STALE missing=web-2,web-3");
  });

  test("a paused tick -> RECONCILER_PAUSED (not ROOT_UNVERIFIED), with the flag_unavailable reason when it applies", async () => {
    const r = probe([await tickAs("web-2"), await tickAs("web-3", { paused: async () => ({ value: false, answered: false }) })]);
    expect(r.rc).toBe(3);
    expect(r.out).toBe("RECONCILER_PAUSED hosts=web-3 reasons=flag_unavailable");
  });

  test("roster faults and an unverified identity are DEGRADED, never OK (R2-5)", async () => {
    const invalid = await tickAs("web-2", { roster: () => ({ keys: [], valid: false }) });
    st.mismatch = ["web-9"];
    const mismatch = await tickAs("web-3");
    const r = probe([invalid, mismatch]);
    expect(r.rc).toBe(5);
    expect(r.out).toBe("RECONCILER_DEGRADED hosts=web-2,web-3 reasons=roster_invalid,roster_mismatch");
    st.mismatch = [];
    lines = [];
    await reconcileTick(makeDeps({ identity: () => ({ id: "hetzner-3", source: "key-unverified" }), claimedHostKey: () => "web-3" }), newEmitState());
    const unverifiedLine = lines[0];
    const r2 = probe([await tickAs("web-2"), unverifiedLine]);
    expect(r2.rc).toBe(5);
    expect(r2.out).toBe("RECONCILER_DEGRADED hosts=web-3 reasons=identity_unverified");
  });

  test("R4-11: a real paused tick carrying an escalation -> RECONCILER_PAUSED naming the escalation word", async () => {
    st.requests.set(A, 28 * DAY + 5);
    const paused = await tickAs("web-3", { paused: async () => ({ value: true, answered: true }), roster: () => ({ keys: [], valid: false }) });
    st.requests.set(A, 60);
    const r = probe([await tickAs("web-2"), paused]);
    expect(r.rc).toBe(3);
    expect(r.out).toBe("RECONCILER_PAUSED hosts=web-3 reasons=escalation_28d,roster_invalid");
  });

  test("R4-11: real heartbeat-failure, heartbeat-absent and late-member-retain ticks are DEGRADED, never OK", async () => {
    st.touchError = { message: "timeout", code: "57014" };
    const failed = await tickAs("web-2");
    st.touchError = { message: "Could not find the function", code: "PGRST202" };
    st.retained = 1;
    const absent = await tickAs("web-3");
    st.touchError = undefined;
    st.retained = 0;
    const r = probe([failed, absent]);
    expect(r.rc).toBe(5);
    expect(r.out).toBe("RECONCILER_DEGRADED hosts=web-2,web-3 reasons=heartbeat_absent,heartbeat_failed,retained_late_member");
  });
});

// ---------------------------------------------------------------------------------------------------
// Root proof (CTO A-P3) on a real filesystem.
// ---------------------------------------------------------------------------------------------------
describe("proveReapRoots", () => {
  let sb: string;
  beforeEach(() => {
    sb = mkdtempSync(join(tmpdir(), "soleur-rootproof-"));
    mkdirSync(join(sb, "ws", A), { recursive: true });
    mkdirSync(join(sb, "wt"));
    mkdirSync(join(sb, "home"));
  });
  afterEach(() => rmSync(sb, { recursive: true, force: true }));
  const env = (o: Record<string, string> = {}) =>
    ({ WORKSPACES_ROOT: join(sb, "ws"), WORKTREE_ROOT: join(sb, "wt"), HOME: join(sb, "home"), ...o }) as unknown as NodeJS.ProcessEnv;

  test("an empty WORKTREE_ROOT and no .claude/projects on a host with a populated WORKSPACES_ROOT proves OK", () => {
    expect(proveReapRoots(env())).toEqual({ ok: true });
  });
  test("an EMPTY, unmapped WORKSPACES_ROOT (failed volume attach) fails", () => {
    rmSync(join(sb, "ws", A), { recursive: true });
    const sys = { mountinfo: () => "36 35 8:1 / / rw - ext4 /dev/sda1 rw\n", dmName: () => "x" };
    expect(proveReapRoots(env(), sys)).toEqual({ ok: false, reason: "workspaces_root_empty_unmapped" });
  });
  test("the write probe: a read-only WORKSPACES_ROOT or WORKTREE_ROOT fails with its own reason", () => {
    chmodSync(join(sb, "ws"), 0o555);
    try {
      expect(proveReapRoots(env())).toEqual({ ok: false, reason: "workspaces_root_not_writable" });
    } finally {
      chmodSync(join(sb, "ws"), 0o755);
    }
    chmodSync(join(sb, "wt"), 0o555);
    try {
      expect(proveReapRoots(env())).toEqual({ ok: false, reason: "worktree_root_not_writable" });
    } finally {
      chmodSync(join(sb, "wt"), 0o755);
    }
  });
  test("a .claude/projects that is a regular file fails transcripts_not_dir", () => {
    mkdirSync(join(sb, "home", ".claude"));
    writeFileSync(join(sb, "home", ".claude", "projects"), "x");
    expect(proveReapRoots(env())).toEqual({ ok: false, reason: "transcripts_not_dir" });
  });
  describe("CTO D2: an EMPTY WORKSPACES_ROOT is proven by its own mountinfo entry on the `workspaces` dm mapper", () => {
    const emptyWs = () => {
      rmSync(join(sb, "ws", A), { recursive: true });
      return realpathSync(join(sb, "ws"));
    };
    const line = (mp: string, majMin: string, source: string) =>
      `36 35 ${majMin} / ${mp.replaceAll(" ", "\\040")} rw,noatime shared:1 - ext4 ${source} rw\n`;
    test("/dev/mapper/workspaces mounted at the root proves it", () => {
      const mp = emptyWs();
      const sys = { mountinfo: () => line("/", "8:1", "/dev/sda1") + line(mp, "253:0", "/dev/mapper/workspaces"), dmName: () => "x" };
      expect(proveReapRoots(env(), sys)).toEqual({ ok: true });
    });
    test("/dev/dm-N resolved through /sys/dev/block/<maj:min>/dm/name == workspaces proves it", () => {
      const mp = emptyWs();
      const asked: string[] = [];
      const sys = { mountinfo: () => line(mp, "253:3", "/dev/dm-3"), dmName: (mm: string) => (asked.push(mm), "workspaces\n") };
      expect(proveReapRoots(env(), sys)).toEqual({ ok: true });
      expect(asked).toEqual(["253:3"]);
    });
    test("another mapper, another mount point, or a plain disk does not", () => {
      const mp = emptyWs();
      for (const mi of [
        line(mp, "253:3", "/dev/dm-3"),
        line(`${mp}-other`, "253:0", "/dev/mapper/workspaces"),
        line(mp, "8:1", "/dev/sda1"),
        line(mp, "253:0", "/dev/mapper/workspaces-old"),
      ]) {
        expect(proveReapRoots(env(), { mountinfo: () => mi, dmName: () => "scratch" })).toEqual({
          ok: false,
          reason: "workspaces_root_empty_unmapped",
        });
      }
    });
    test("stacked mounts: /dev/mapper/workspaces, then a tmpfs over the SAME mount point -> the last entry wins, not proven", () => {
      const mp = emptyWs();
      const mi = line(mp, "253:0", "/dev/mapper/workspaces") + `37 36 0:52 / ${mp} rw,nosuid shared:2 - tmpfs tmpfs rw\n`;
      expect(proveReapRoots(env(), { mountinfo: () => mi, dmName: () => "workspaces" })).toEqual({
        ok: false,
        reason: "workspaces_root_empty_unmapped",
      });
    });
    test("an unreadable mountinfo with an empty root fails workspaces_root_mountinfo_unreadable", () => {
      emptyWs();
      const sys = {
        mountinfo: () => {
          throw new Error("EACCES");
        },
        dmName: () => "workspaces",
      };
      expect(proveReapRoots(env(), sys)).toEqual({ ok: false, reason: "workspaces_root_mountinfo_unreadable" });
    });
    test("a populated root needs no mapping (and an unreadable mountinfo does not matter)", () => {
      const sys = {
        mountinfo: () => {
          throw new Error("EACCES");
        },
        dmName: () => "x",
      };
      expect(proveReapRoots(env(), sys)).toEqual({ ok: true });
    });
  });
  test("a missing or symlinked root fails", () => {
    expect(proveReapRoots(env({ WORKTREE_ROOT: join(sb, "nope") }))).toMatchObject({ ok: false });
    symlinkSync(join(sb, "ws"), join(sb, "wslink"));
    expect(proveReapRoots(env({ WORKSPACES_ROOT: join(sb, "wslink") }))).toMatchObject({ ok: false });
  });
  test("harness: a proven host with an owner-gone request whose paths are absent still writes its done row", async () => {
    deps = makeDeps({ rootProof: () => proveReapRoots(env()), reap: async () => {} });
    await reconcileTick(deps, newEmitState());
    expect(st.done.has(`${A}|web-2`)).toBe(true);
  });
});

// ---------------------------------------------------------------------------------------------------
// Guard 6 — the orphan sweep defaults to report_only and reaps only through reapIfOwnerGone (#13388).
// ---------------------------------------------------------------------------------------------------
const APP = resolve(__dirname, "..");
const FS_SPECS = new Set(["fs", "node:fs", "fs/promises", "node:fs/promises"]);
const FS_MUTATORS = new Set([
  "rm",
  "rmSync",
  "rmdir",
  "rmdirSync",
  "unlink",
  "unlinkSync",
  "rename",
  "renameSync",
  "truncate",
  "truncateSync",
  "writeFile",
  "writeFileSync",
]);
const FORBIDDEN_NAMES = new Set(["removeWorkspaceDir", "removeWorkspaceDirAsync", "reapWorkspaceTenantArtifacts", "deleteWorkspace"]);
const ALLOWED_RECONCILER_EXPORTS = new Set([
  "causeOf",
  "defaultReapDeps",
  "ESCALATION_REPEAT_MS",
  "proveReapRoots",
  "readErasurePauseFlag",
  "reapIfOwnerGone",
  "WORKSPACE_TREE_ERASURE_RECONCILER_OP",
]);

function resolveLocal(fromFile: string, spec: string): string | null {
  let base: string;
  if (spec.startsWith("@/")) base = join(APP, spec.slice(2));
  else if (spec.startsWith(".")) base = resolve(dirname(fromFile), spec);
  else return null;
  for (const c of [base, `${base}.ts`, `${base}.tsx`, join(base, "index.ts")]) {
    if (existsSync(c) && statSync(c).isFile()) return c;
  }
  return null;
}

/**
 * The import graph census: every resolved local module reachable from `entry`, and every violation.
 * `stopAt` optionally halts traversal at an already-guarded chokepoint module (e.g. the Guard-5 reconciler)
 * while still checking every imported binding on that edge against `allowedAtStop`.
 */
function importCensus(
  entry: string,
  opts: { stopAt?: Set<string>; allowedAtStop?: Set<string> } = {},
): { modules: string[]; importedNames: string[]; violations: string[] } {
  const seen = new Set<string>();
  const importedNames: string[] = [];
  const violations: string[] = [];
  const queue = [entry];
  while (queue.length) {
    const file = queue.shift()!;
    if (seen.has(file)) continue;
    seen.add(file);
    const src = readFileSync(file, "utf8").replace(/\/\*[\s\S]*?\*\/|\/\/[^\n]*/g, "");
    if (/\brequire\(/.test(src)) violations.push(`${file}: require`);
    // a literal dynamic import is an edge of the graph like a static one
    for (const d of src.matchAll(/\bimport\(\s*["']([^"']+)["']\s*\)/g)) {
      const local = resolveLocal(file, d[1]);
      if (local) {
        if (!opts.stopAt?.has(local)) queue.push(local);
        else violations.push(`${file}: dynamic import of guarded boundary ${d[1]}`);
      } else if (FS_SPECS.has(d[1])) violations.push(`${file}: dynamic import of ${d[1]}`);
    }
    if (/\bimport\(\s*[^"'\s]/.test(src)) violations.push(`${file}: non-literal dynamic import`);
    for (const m of src.matchAll(/(?:import|export)\s+(type\s+)?([^'";]*?)\s*from\s*["']([^"']+)["']|import\s+["']([^"']+)["']/g)) {
      const typeOnly = Boolean(m[1]);
      const clause = (m[2] ?? "").trim();
      const spec = m[3] ?? m[4];
      const named = [...(clause.match(/\{([\s\S]*)\}/)?.[1] ?? "").split(",")]
        .map((s) => s.trim())
        .filter((s) => s && !s.startsWith("type "))
        .map((s) => s.split(/\s+as\s+/)[0].trim());
      if (!typeOnly) importedNames.push(...named);
      if (FS_SPECS.has(spec) && !typeOnly) {
        if (/\*/.test(clause) || /^\w+\s*(,|$)/.test(clause)) violations.push(`${file}: namespace/default import of ${spec}`);
        for (const n of named) if (FS_MUTATORS.has(n)) violations.push(`${file}: ${spec}.${n}`);
      }
      for (const n of named) if (FORBIDDEN_NAMES.has(n)) violations.push(`${file}: imports ${n}`);
      const local = resolveLocal(file, spec);
      if (local && !typeOnly) {
        if (opts.stopAt?.has(local)) {
          if (/\*/.test(clause) || /^\w+\s*(,|$)/.test(clause)) {
            violations.push(`${file}: namespace/default import of ${spec}`);
          }
          if (opts.allowedAtStop) {
            for (const n of named) {
              if (!opts.allowedAtStop.has(n)) violations.push(`${file}: unallowlisted import ${n} from ${spec}`);
            }
          }
        } else {
          queue.push(local);
        }
      }
    }
  }
  return { modules: [...seen].map((p) => p.slice(APP.length + 1)), importedNames, violations };
}

describe("Guard 6 — the orphan sweep defaults to report_only and reaps only through reapIfOwnerGone (#13388)", () => {
  test("rows 1-2: the sweep's import graph reaches no removal function and no fs mutator outside the Guard-5 reconciler chokepoint", () => {
    const reconcilerAbs = join(APP, "server/workspace-tree-erasure-reconciler.ts");
    const c = importCensus(join(APP, "server/workspace-tree-orphan-sweep.ts"), {
      stopAt: new Set([reconcilerAbs]),
      allowedAtStop: ALLOWED_RECONCILER_EXPORTS,
    });
    expect(c.violations).toEqual([]);
    expect(c.modules).not.toContain("server/workspace.ts");
    expect(c.modules).toContain("server/workspace-tree-orphan-sweep.ts");
    expect(c.importedNames).toContain("reapIfOwnerGone");
  });

  test("row 2c (static chokepoint & gating): strict === \"true\", single reapIfOwnerGone call (no direct .reap() bypass) ordered after host-key, pause, rootProof, age, and handledIds", () => {
    const src = readFileSync(join(APP, "server/workspace-tree-orphan-sweep.ts"), "utf8").replace(
      /\/\*[\s\S]*?\*\/|\/\/[^\n]*/g,
      "",
    );
    expect(src).toMatch(/WORKSPACE_TREE_ORPHAN_SWEEP_REAP\s*===\s*"true"/);
    expect(src).not.toMatch(/\.reap\s*\(/);
    expect(src).not.toMatch(/(?:const|let|var)\s*\{[^}]*\breap\b[^}]*\}\s*=/);
    expect(src).not.toMatch(/\[\s*["']reap["']\s*\]/);
    const reapCalls = src.match(/\breapIfOwnerGone\(/g) ?? [];
    expect(reapCalls).toHaveLength(1);
    const reapIdx = src.indexOf("reapIfOwnerGone(");
    const proofIdx = src.indexOf("proof.ok");
    expect(src.indexOf("WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(")).toBeGreaterThan(-1);
    expect(src.indexOf("WORKSPACE_TREE_ERASURE_HOST_KEY_RE.test(")).toBeLessThan(reapIdx);
    expect(src.indexOf("pausedNow !== false")).toBeGreaterThan(-1);
    expect(src.indexOf("pausedNow !== false")).toBeLessThan(reapIdx);
    expect(proofIdx).toBeGreaterThan(-1);
    expect(proofIdx).toBeLessThan(reapIdx);
    const reapArm = src.slice(proofIdx, reapIdx);
    expect(reapArm).toContain("ORPHAN_MIN_AGE_MS");
    expect(reapArm).toContain("handledIds.has(");
  });

  test("positive control: the census DOES see the reconciler import the reaper (a stubbed census cannot pass vacuously)", () => {
    const c = importCensus(join(APP, "server/workspace-tree-erasure-reconciler.ts"));
    expect(c.importedNames).toContain("reapWorkspaceTenantArtifacts");
    expect(c.violations.some((v) => v.includes("reapWorkspaceTenantArtifacts"))).toBe(true);
  });

  test("negative controls: aliased fs/promises rm and stopAt/allowedAtStop bypasses (named, export *, dynamic import) are caught", () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-census-"));
    try {
      const f = join(sb, "m.ts");
      writeFileSync(f, 'import { rm as tidy } from "node:fs/promises";\nexport const x = tidy;\n');
      expect(importCensus(f).violations).toEqual([`${f}: node:fs/promises.rm`]);

      const guarded = join(sb, "guarded.ts");
      writeFileSync(guarded, "export const allowed = 1; export const secret = 2;\n");
      const stopOpts = { stopAt: new Set([guarded]), allowedAtStop: new Set(["allowed"]) };

      const badNamed = join(sb, "bad-named.ts");
      writeFileSync(badNamed, 'import { secret } from "./guarded";\nexport const x = secret;\n');
      expect(importCensus(badNamed, stopOpts).violations).toEqual([`${badNamed}: unallowlisted import secret from ./guarded`]);

      const badStar = join(sb, "bad-star.ts");
      writeFileSync(badStar, 'export * from "./guarded";\n');
      expect(importCensus(badStar, stopOpts).violations).toEqual([`${badStar}: namespace/default import of ./guarded`]);

      const badDyn = join(sb, "bad-dyn.ts");
      writeFileSync(badDyn, 'export const load = () => import("./guarded");\n');
      expect(importCensus(badDyn, stopOpts).violations).toEqual([`${badDyn}: dynamic import of guarded boundary ./guarded`]);
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("row 3 (file boundary): the sweep lives in its own file and the reconciler does not define it", () => {
    const rec = readFileSync(join(APP, "server/workspace-tree-erasure-reconciler.ts"), "utf8");
    expect(rec).not.toMatch(/workspace_tree_orphan_sweep|runOrphanSweep/);
    expect(existsSync(join(APP, "server/workspace-tree-orphan-sweep.ts"))).toBe(true);
  });

  test("row 3b (strict env gate): defaultSweepDeps enables reap ONLY when WORKSPACE_TREE_ORPHAN_SWEEP_REAP === \"true\"", () => {
    for (const val of [undefined, "", "false", "1", "yes", "TRUE", " true "]) {
      const env: NodeJS.ProcessEnv = val === undefined ? { NODE_ENV: "test" } : { NODE_ENV: "test", WORKSPACE_TREE_ORPHAN_SWEEP_REAP: val };
      expect(defaultSweepDeps(env).reapEnabled).toBe(false);
    }
    expect(defaultSweepDeps({ NODE_ENV: "test", WORKSPACE_TREE_ORPHAN_SWEEP_REAP: "true" }).reapEnabled).toBe(true);
  });

  test("row 4 / must-PASS: default report_only over an owner-gone fixture leaves it byte-identical, skips paused/rootProof/reap, and emits report_only lines", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-"));
    try {
      const ws = join(sb, "ws");
      const wt = join(sb, "wt");
      for (const p of [join(ws, A), join(ws, B), join(wt, A), join(ws, ".hidden"), join(ws, "not-a-uuid")]) {
        mkdirSync(p, { recursive: true });
        writeFileSync(join(p, "f.txt"), p);
      }
      const snapshot = () => {
        const out: string[] = [];
        const walk = (d: string) => {
          for (const e of readdirSync(d, { withFileTypes: true }).sort((x, y) => x.name.localeCompare(y.name))) {
            const p = join(d, e.name);
            if (e.isFile()) {
              // Stat and read through one descriptor, so the snapshot cannot pair one
              // file's mtime with another file's content.
              const fd = openSync(p, "r");
              try {
                out.push(`${p}:${fstatSync(fd).mtimeMs}:${readFileSync(fd, "utf8")}`);
              } finally {
                closeSync(fd);
              }
            } else {
              out.push(`${p}:${statSync(p).mtimeMs}:dir`);
            }
            if (e.isDirectory()) walk(p);
          }
        };
        walk(sb);
        return out.join("\n");
      };
      const before = snapshot();
      const swept: string[] = [];
      let pausedCalled = 0;
      let rootProofCalled = 0;
      let reapCalled = 0;
      const sweepDeps: SweepDeps = {
        service: () => ({ rpc: async (name: string, args: Record<string, unknown>) => {
          swept.push(`${name}:${args.p_workspace_id}`);
          return { data: true, error: null };
        } }) as never,
        identity: () => ({ id: "web-3", source: "web-host-key" }),
        roots: () => [
          { label: "workspaces", root: ws },
          { label: "worktree", root: wt },
        ],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: false,
        paused: async () => {
          pausedCalled += 1;
          return { value: false, answered: true };
        },
        rootProof: () => {
          rootProofCalled += 1;
          return { ok: true };
        },
        reapDeps: {
          reap: async () => {
            reapCalled += 1;
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
      };
      const out = await runOrphanSweep(sweepDeps);
      expect(snapshot()).toBe(before);
      expect(pausedCalled).toBe(0);
      expect(rootProofCalled).toBe(0);
      expect(reapCalled).toBe(0);
      expect(out).toHaveLength(2);
      expect(out[0]).toMatch(
        /^workspace_tree_orphan_sweep host=web-3 root=workspaces build=abc1234 scanned=2 owner_gone=2 errors=0 mode=report_only hash_prefixes=[0-9a-f]{8},[0-9a-f]{8}$/,
      );
      expect(out[1]).toMatch(/ root=worktree .* scanned=1 owner_gone=1 .*mode=report_only/);
      for (const l of out) expect(l).not.toMatch(new RegExp(`${A}|${B}`));
      expect(swept.every((s) => s.startsWith("workspace_tree_erasure_owner_gone:"))).toBe(true);
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("E8: a setup failure (no service client) still emits the per-root count line with errors=1 reason=service_unavailable", async () => {
    const emitted: string[] = [];
    const out = await runOrphanSweep({
      service: () => {
        throw new Error("SUPABASE_SERVICE_ROLE_KEY unset");
      },
      identity: () => ({ id: "web-3", source: "web-host-key" }),
      roots: () => [
        { label: "workspaces", root: "/nonexistent-ws" },
        { label: "worktree", root: "/nonexistent-wt" },
      ],
      now: () => Date.now(),
      emitLine: (l) => emitted.push(l),
      breadcrumb: () => {},
      build: "abc1234",
    });
    expect(out).toEqual([
      "workspace_tree_orphan_sweep host=web-3 root=workspaces build=abc1234 scanned=0 owner_gone=0 errors=1 reason=service_unavailable mode=report_only hash_prefixes=",
      "workspace_tree_orphan_sweep host=web-3 root=worktree build=abc1234 scanned=0 owner_gone=0 errors=1 reason=service_unavailable mode=report_only hash_prefixes=",
    ]);
    expect(emitted).toEqual(out);
  });

  test("a tree younger than 1 h is not asked about (report_only AND mode=reap), and a non web-host-key or non-web-N identity sweeps nothing", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-"));
    try {
      mkdirSync(join(sb, A), { recursive: true });
      const calls: string[] = [];
      let reapCalled = 0;
      const base: SweepDeps = {
        service: () => ({ rpc: async (n: string) => (calls.push(n), { data: true, error: null }) }) as never,
        identity: () => ({ id: "web-3", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: sb }],
        now: () => Date.now(),
        emitLine: () => {},
        breadcrumb: () => {},
        build: "x",
      };
      const out = await runOrphanSweep(base);
      expect(out[0]).toMatch(/ scanned=0 owner_gone=0 /);
      expect(calls).toEqual([]);

      const reapOut = await runOrphanSweep({
        ...base,
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async () => {
            reapCalled += 1;
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report: (() => {}) as never,
      });
      expect(reapOut[0]).toContain("scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap");
      expect(calls).toEqual([]);
      expect(reapCalled).toBe(0);

      expect(await runOrphanSweep({ ...base, identity: () => ({ id: "hetzner-1", source: "key-absent" }) })).toEqual([]);
      expect(await runOrphanSweep({ ...base, identity: () => ({ id: "hetzner-3", source: "web-host-key" }) })).toEqual([]);
      expect(
        await runOrphanSweep({ ...base, reapEnabled: true, identity: () => ({ id: "hetzner-3", source: "web-host-key" }) }),
      ).toEqual([]);
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("mode=reap happy path + cross-root handledIds dedup + lowercase UUID invariant + unique root/root_proof keys + zero raw UUIDs", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-reap-"));
    try {
      const ws = join(sb, "ws");
      const wt = join(sb, "wt");
      mkdirSync(join(ws, A), { recursive: true });
      mkdirSync(join(wt, A), { recursive: true });
      mkdirSync(join(ws, B.toUpperCase()), { recursive: true });
      mkdirSync(join(ws, ".hidden"), { recursive: true });
      mkdirSync(join(ws, "not-a-uuid"), { recursive: true });
      symlinkSync(join(ws, "not-a-uuid"), join(ws, B));
      const reapedIds: string[] = [];
      const abortedIds: string[] = [];
      const drainedIds: string[] = [];
      const rpcCalls: string[] = [];
      const out = await runOrphanSweep({
        service: () =>
          ({
            rpc: async (name: string, args: Record<string, unknown>) => {
              rpcCalls.push(`${name}:${args.p_workspace_id}`);
              return { data: true, error: null };
            },
          }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [
          { label: "workspaces", root: ws },
          { label: "worktree", root: wt },
        ],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async (id) => {
            reapedIds.push(id);
          },
          abortSessions: (id) => abortedIds.push(id),
          drainSessions: async (id) => {
            drainedIds.push(id);
          },
          holdsLease: () => false,
        },
        report: (() => {}) as never,
      });
      expect(reapedIds).toEqual([A]);
      expect(abortedIds).toEqual([A]);
      expect(drainedIds).toEqual([A]);
      // Called twice for the one deduped id (before and after drain inside reapIfOwnerGone)
      expect(rpcCalls).toEqual([`workspace_tree_erasure_owner_gone:${A}`, `workspace_tree_erasure_owner_gone:${A}`]);
      expect(out).toHaveLength(2);
      expect(out[0]).toMatch(
        /^workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc1234 scanned=1 owner_gone=1 reaped=1 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=[0-9a-f]{8}$/,
      );
      expect(out[1]).toBe(
        "workspace_tree_orphan_sweep host=web-2 root=worktree build=abc1234 scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=",
      );
      for (const l of out) {
        expect(l.match(/\broot=/g)).toHaveLength(1);
        expect(l.match(/\broot_proof=/g)).toHaveLength(1);
        expect(l.toLowerCase()).not.toContain(A);
        expect(l.toLowerCase()).not.toContain(B);
      }
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("mode=reap #13418 item 2 & R4-3: owner_gone=false (co-member/live) or post-drain false never reaps", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-comember-"));
    try {
      const ws = join(sb, "ws");
      mkdirSync(join(ws, A), { recursive: true });
      mkdirSync(join(ws, B), { recursive: true });
      writeFileSync(join(ws, A, "keep.txt"), "keep");
      let bCalls = 0;
      const reapedIds: string[] = [];
      const out = await runOrphanSweep({
        service: () =>
          ({
            rpc: async (_name: string, args: Record<string, unknown>) => {
              if (args.p_workspace_id === A) return { data: false, error: null };
              bCalls += 1;
              // R4-3: true pre-drain, false post-drain (late-joining member)
              return { data: bCalls === 1, error: null };
            },
          }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async (id) => {
            reapedIds.push(id);
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report: (() => {}) as never,
      });
      expect(reapedIds).toEqual([]);
      expect(existsSync(join(ws, A, "keep.txt"))).toBe(true);
      expect(out[0]).toContain("scanned=2 owner_gone=0 reaped=0 skipped_live=0 not_gone=2 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap hash_prefixes=");
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("mode=reap R2-4 pause flag: paused=true, first-pass flag_unavailable, and held-pause all refuse with zero reaps and zero Sentry events", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-pause-"));
    try {
      const ws = join(sb, "ws");
      mkdirSync(join(ws, A), { recursive: true });
      let rootProofCalled = 0;
      let reapCalled = 0;
      const sentry: unknown[] = [];
      const mk = (paused: SweepDeps["paused"]): SweepDeps => ({
        service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused,
        rootProof: () => {
          rootProofCalled += 1;
          return { ok: true };
        },
        reapDeps: {
          reap: async () => {
            reapCalled += 1;
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report: ((...a: unknown[]) => sentry.push(a)) as never,
      });

      // 1. First pass unanswered or throwing -> flag_unavailable
      const unans = await runOrphanSweep(mk(async () => ({ value: false, answered: false })), newSweepState());
      expect(unans[0]).toBe(
        "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc1234 scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=0 root_proof=skipped paused=1 reason=flag_unavailable mode=reap hash_prefixes=",
      );
      const threw = await runOrphanSweep(
        mk(async () => {
          throw new Error("flagsmith unreachable");
        }),
        newSweepState(),
      );
      expect(threw[0]).toContain("root_proof=skipped paused=1 reason=flag_unavailable mode=reap");

      // 2. Answered paused=true, then unanswered on next pass -> held pause stays paused
      const sharedState = newSweepState();
      const p1 = await runOrphanSweep(mk(async () => ({ value: true, answered: true })), sharedState);
      expect(p1[0]).toContain("root_proof=skipped paused=1 reason=paused mode=reap");
      const p2 = await runOrphanSweep(mk(async () => ({ value: false, answered: false })), sharedState);
      expect(p2[0]).toContain("root_proof=skipped paused=1 reason=paused mode=reap");

      expect(rootProofCalled).toBe(0);
      expect(reapCalled).toBe(0);
      expect(sentry).toEqual([]);
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("mode=reap rootProof failure and throw: zero scanning/reaps, root_proof=unverified, hourly-throttled Sentry root-unverified", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-root-"));
    try {
      const ws = join(sb, "ws");
      mkdirSync(join(ws, A), { recursive: true });
      let reapCalled = 0;
      let t = 1_700_000_000_000;
      const sentry: { op?: string; tags?: Record<string, string>; message?: string }[] = [];
      const st = newSweepState();
      const mk = (rootProof: SweepDeps["rootProof"]): SweepDeps => ({
        service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => t,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof,
        reapDeps: {
          reap: async () => {
            reapCalled += 1;
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report: ((_e: unknown, ctx: { op?: string; tags?: Record<string, string>; message?: string }) => {
          sentry.push(ctx);
        }) as never,
      });

      const r1 = await runOrphanSweep(mk(() => ({ ok: false, reason: "workspaces_root_empty_unmapped" })), st);
      expect(r1[0]).toContain("root_proof=unverified paused=0 reason=workspaces_root_empty_unmapped mode=reap");
      expect(sentry).toHaveLength(1);
      expect(sentry[0]?.op).toBe("workspace-tree-erasure");
      expect(sentry[0]?.tags).toEqual({ kind: "root-unverified", host: "web-2", reason: "workspaces_root_empty_unmapped" });

      // Second pass within 1 h is throttled
      t += 60_000;
      await runOrphanSweep(mk(() => ({ ok: false, reason: "workspaces_root_empty_unmapped" })), st);
      expect(sentry).toHaveLength(1);

      // Throwing rootProof -> reason=proof_threw
      const r3 = await runOrphanSweep(
        mk(() => {
          throw new Error("EACCES");
        }),
        st,
      );
      expect(r3[0]).toContain("root_proof=unverified paused=0 reason=proof_threw mode=reap");
      expect(sentry).toHaveLength(2);
      expect(sentry[1]?.tags).toEqual({ kind: "root-unverified", host: "web-2", reason: "proof_threw" });
      expect(reapCalled).toBe(0);
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });

  test("mode=reap live lease, proof_error, reap_failed, and service_unavailable emit expected counts and throttled Sentry tick-failed without raw UUIDs", async () => {
    const sb = mkdtempSync(join(tmpdir(), "soleur-sweep-errs-"));
    try {
      const ws = join(sb, "ws");
      mkdirSync(join(ws, A), { recursive: true });
      mkdirSync(join(ws, B), { recursive: true });
      const sentry: { op?: string; tags?: Record<string, string>; extra?: Record<string, unknown>; message?: string }[] = [];
      const report = ((_e: unknown, ctx: { op?: string; tags?: Record<string, string>; extra?: Record<string, unknown>; message?: string }) => {
        sentry.push(ctx);
      }) as never;

      // 1. Live lease -> skipped_live=1, no Sentry
      const liveOut = await runOrphanSweep({
        service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async () => {
            throw new Error("must not reap");
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => true,
        },
        report,
      });
      expect(liveOut[0]).toContain("scanned=2 owner_gone=2 reaped=0 skipped_live=2 not_gone=0 reap_failed=0 errors=0 root_proof=ok paused=0 mode=reap");
      expect(sentry).toHaveLength(0);

      // 2. A -> proof_error, B -> reap_failed (WorkspaceReapError): reason= in stdout+breadcrumb and hourly throttle
      const crumbs: Record<string, unknown>[] = [];
      let t = Date.now() + 2 * 60 * 60_000;
      const errSt = newSweepState();
      const errDeps: SweepDeps = {
        service: () =>
          ({
            rpc: async (_n: string, args: Record<string, unknown>) => {
              if (args.p_workspace_id === A) return { data: null, error: { message: `bad ${A}`, code: "57014" } };
              return { data: true, error: null };
            },
          }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => t,
        emitLine: () => {},
        breadcrumb: (d) => crumbs.push(d),
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async () => {
            throw new WorkspaceReapError([{ root: "workspaces", kind: "error", code: "EACCES" }], [new Error("EACCES")], 1);
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report,
      };
      const errOut = await runOrphanSweep(errDeps, errSt);
      expect(errOut[0]).toContain(
        "scanned=2 owner_gone=1 reaped=0 skipped_live=0 not_gone=0 reap_failed=1 errors=2 root_proof=ok paused=0 reason=proof_error,reap_failed mode=reap",
      );
      expect(crumbs[0]?.reason).toBe("proof_error,reap_failed");
      expect(sentry.map((s) => s.tags?.reason).sort()).toEqual(["proof_error", "reap_failed"]);
      const reapFailEvent = sentry.find((s) => s.tags?.reason === "reap_failed");
      expect(reapFailEvent?.extra?.cause).toBe("workspaces:error(EACCES)");
      for (const s of sentry) {
        expect(s.op).toBe("workspace-tree-erasure");
        expect(s.tags?.kind).toBe("tick-failed");
        expect(JSON.stringify(s)).not.toContain(A);
        expect(JSON.stringify(s)).not.toContain(B);
      }

      // Repeat within 1 h is throttled; after > 1 h it re-emits
      t += 60_000;
      await runOrphanSweep(errDeps, errSt);
      expect(sentry).toHaveLength(2);
      t += ESCALATION_REPEAT_MS + 60_000;
      await runOrphanSweep(errDeps, errSt);
      expect(sentry).toHaveLength(4);

      // 3. service_unavailable and missing reapDeps in mode=reap
      sentry.length = 0;
      const svcOut = await runOrphanSweep({
        service: () => {
          throw new Error("missing key");
        },
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async () => {},
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report,
      });
      expect(svcOut[0]).toBe(
        "workspace_tree_orphan_sweep host=web-2 root=workspaces build=abc1234 scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=1 root_proof=skipped paused=0 reason=service_unavailable mode=reap hash_prefixes=",
      );
      expect(sentry).toHaveLength(1);
      expect(sentry[0]?.tags).toEqual({ kind: "tick-failed", host: "web-2", reason: "service_unavailable" });

      sentry.length = 0;
      const noDepsOut = await runOrphanSweep({
        service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [{ label: "workspaces", root: ws }],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        report,
      });
      expect(noDepsOut[0]).toContain("errors=1 root_proof=ok paused=0 reason=reap_failed mode=reap");
      expect(sentry).toHaveLength(1);
      expect(sentry[0]?.tags).toEqual({ kind: "tick-failed", host: "web-2", reason: "reap_failed" });

      // 4. readdir_failed (ENOTDIR) uses distinct throttle key so a real WorkspaceReapError on the next root is NOT suppressed
      sentry.length = 0;
      const notDir = join(sb, "not-a-dir");
      writeFileSync(notDir, "x");
      const distinctOut = await runOrphanSweep({
        service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
        identity: () => ({ id: "web-2", source: "web-host-key" }),
        roots: () => [
          { label: "workspaces", root: notDir },
          { label: "worktree", root: ws },
        ],
        now: () => Date.now() + 2 * 60 * 60_000,
        emitLine: () => {},
        breadcrumb: () => {},
        build: "abc1234",
        reapEnabled: true,
        paused: async () => ({ value: false, answered: true }),
        rootProof: () => ({ ok: true }),
        reapDeps: {
          reap: async () => {
            throw new WorkspaceReapError([{ root: "worktree", kind: "error", code: "EACCES" }], [new Error("EACCES")], 1);
          },
          abortSessions: () => {},
          drainSessions: async () => {},
          holdsLease: () => false,
        },
        report,
      });
      expect(distinctOut[0]).toContain("root=workspaces build=abc1234 scanned=0 owner_gone=0 reaped=0 skipped_live=0 not_gone=0 reap_failed=0 errors=1 root_proof=ok paused=0 reason=readdir_failed mode=reap");
      expect(distinctOut[1]).toContain("root=worktree build=abc1234 scanned=2 owner_gone=2 reaped=0 skipped_live=0 not_gone=0 reap_failed=2 errors=2 root_proof=ok paused=0 reason=reap_failed mode=reap");
      expect(sentry.map((s) => s.extra?.cause)).toEqual(["readdir_failed", "worktree:error(EACCES)"]);

      // 5. lstat_failed (directory readable but non-searchable when non-root) emits reason=lstat_failed & cause=lstat_failed
      if (typeof process.getuid === "function" && process.getuid() !== 0) {
        sentry.length = 0;
        const noExec = join(sb, "no-exec");
        mkdirSync(join(noExec, A), { recursive: true });
        chmodSync(noExec, 0o400);
        try {
          const lstatOut = await runOrphanSweep({
            service: () => ({ rpc: async () => ({ data: true, error: null }) }) as never,
            identity: () => ({ id: "web-2", source: "web-host-key" }),
            roots: () => [{ label: "workspaces", root: noExec }],
            now: () => Date.now() + 2 * 60 * 60_000,
            emitLine: () => {},
            breadcrumb: () => {},
            build: "abc1234",
            reapEnabled: true,
            paused: async () => ({ value: false, answered: true }),
            rootProof: () => ({ ok: true }),
            reapDeps: {
              reap: async () => {},
              abortSessions: () => {},
              drainSessions: async () => {},
              holdsLease: () => false,
            },
            report,
          });
          expect(lstatOut[0]).toContain("errors=1 root_proof=ok paused=0 reason=lstat_failed mode=reap");
          expect(sentry).toHaveLength(1);
          expect(sentry[0]?.extra?.cause).toBe("lstat_failed");
        } finally {
          chmodSync(noExec, 0o700);
        }
      }
    } finally {
      rmSync(sb, { recursive: true, force: true });
    }
  });
});

vi.setConfig({ testTimeout: 20_000 });

describe("server/index.ts wiring (4.6.6)", () => {
  test("starts the reconciler and the sweep at boot and stops both in the SIGTERM handler", () => {
    const src = readFileSync(join(APP, "server/index.ts"), "utf8").replace(/\/\/[^\n]*/g, "");
    expect(src).toMatch(/const workspaceTreeErasureReconciler = startWorkspaceTreeErasureReconciler\(\);/);
    expect(src).toMatch(/const workspaceTreeOrphanSweep = startWorkspaceTreeOrphanSweep\(\);/);
    const sigterm = src.slice(src.indexOf('process.on("SIGTERM"'));
    expect(sigterm).toMatch(/workspaceTreeErasureReconciler\.stop\(\);/);
    expect(sigterm).toMatch(/workspaceTreeOrphanSweep\.stop\(\);/);
  });
});
