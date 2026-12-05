// E10 (PR #13387 review): SQL <-> TS parity for the workspace-tree erasure ledger. The TS wrappers and the
// migrations 195/196/197 are separate artifacts; a renamed RPC, a renamed param, a widened host-key shape or a
// bucket added on one side only would pass every unit test that fakes the RPC. Pinned here by DRIVING each
// wrapper against a recording fake and comparing what it sends with the LATEST SQL definition.
import { describe, test, expect } from "vitest";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import {
  finalizeWorkspaceTreeErasure,
  listWorkspaceTreeErasureOpen,
  markWorkspaceTreeErasureDone,
  recordWorkspaceTreeErasureRequest,
  revokeInvitationsAndReadMembers,
  touchWorkspaceTreeErasureHost,
  WORKSPACE_TREE_ERASURE_HOST_KEY_RE,
  workspaceTreeErasureOpenAges,
  workspaceTreeErasureOwnerGone,
} from "../server/workspace-tree-erasure-ledger";

const MIG = join(__dirname, "../supabase/migrations");
const strip = (s: string) => s.replace(/--[^\n]*/g, "");
const m195 = strip(readFileSync(join(MIG, "195_workspace_tree_erasure_ledger.sql"), "utf8"));
const m196 = strip(readFileSync(join(MIG, "196_workspace_tree_erasure_retained_and_paging.sql"), "utf8"));
const m197 = strip(readFileSync(join(MIG, "197_workspace_tree_erasure_hosts_and_late_members.sql"), "utf8"));
const ALL = `${m195}\n${m196}\n${m197}`;
/** SQL-internal helpers: called by the ledger functions only, never by a TS wrapper (still service_role-only). */
const SQL_ONLY = new Set(["workspace_tree_erasure_user_rows_gone"]);

/** The latest definition's parameter list: 197 when it (re)defines the function, else 196, else 195. */
function latestParams(name: string): { all: string[]; required: string[] } | null {
  for (const src of [m197, m196, m195]) {
    const m = src.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\s*\\(([\\s\\S]*?)\\)\\s*RETURNS`, "i"));
    if (!m) continue;
    const params = m[1].split(",").map((p) => p.trim()).filter(Boolean);
    return {
      all: params.map((p) => p.split(/\s+/)[0]),
      required: params.filter((p) => !/\bDEFAULT\b/i.test(p)).map((p) => p.split(/\s+/)[0]),
    };
  }
  return null;
}

const ID = "3f2504e0-4f89-41d3-9a0c-0305e82c3301";

async function capture(): Promise<{ name: string; keys: string[] }[]> {
  const calls: { name: string; keys: string[] }[] = [];
  const svc = {
    rpc: async (name: string, args: Record<string, unknown>) => {
      calls.push({ name, keys: Object.keys(args).sort() });
      return { data: null, error: null };
    },
  } as never;
  await recordWorkspaceTreeErasureRequest(svc, ID);
  await recordWorkspaceTreeErasureRequest(svc, ID, "workspace_has_members");
  await listWorkspaceTreeErasureOpen(svc, "web-3", 25);
  await listWorkspaceTreeErasureOpen(svc, "web-3", 25, { requestedAt: "2026-12-01T00:00:00Z", workspaceId: ID });
  await markWorkspaceTreeErasureDone(svc, ID, "web-3");
  await finalizeWorkspaceTreeErasure(svc, ["web-3"]);
  await workspaceTreeErasureOwnerGone(svc, ID);
  await workspaceTreeErasureOpenAges(svc, ["web-3"], 10);
  await touchWorkspaceTreeErasureHost(svc, "web-3");
  await revokeInvitationsAndReadMembers(svc, ID).catch(() => undefined); // the fake's null data is malformed
  return calls;
}

describe("ledger SQL <-> TS parity", () => {
  test("every RPC a wrapper calls exists in 195/196/197 and every arg set binds its latest signature", async () => {
    const calls = await capture();
    expect(new Set(calls.map((c) => c.name)).size).toBe(8);
    for (const c of calls) {
      const p = latestParams(c.name);
      expect(p, `${c.name} defined in 195/196/197`).not.toBeNull();
      for (const k of c.keys) expect(p!.all, `${c.name}: ${k} is a param`).toContain(k);
      for (const r of p!.required) expect(c.keys, `${c.name}: required ${r} sent`).toContain(r);
    }
  });

  test("every ledger RPC created in 195/196/197 has a TS wrapper (no dead or unwrapped RPC); SQL-only helpers excepted", async () => {
    const called = new Set((await capture()).map((c) => c.name));
    const created = new Set([...ALL.matchAll(/CREATE\s+(?:OR\s+REPLACE\s+)?FUNCTION\s+public\.(\w+)/gi)].map((m) => m[1]));
    for (const h of SQL_ONLY) {
      expect(created.has(h), h).toBe(true);
      created.delete(h);
    }
    expect([...created].sort()).toEqual([...called].sort());
  });

  test("the finalize row the wrapper reads is the latest (197) RETURNS TABLE: finalized, mismatch_host_keys, retained", () => {
    const fin = m197.match(/FUNCTION public\.finalize_workspace_tree_erasure\(p_roster text\[\]\)\s+RETURNS TABLE \(([^)]*)\)/)?.[1] ?? "";
    expect(fin.split(",").map((c) => c.trim().split(/\s+/)[0])).toEqual(["finalized", "mismatch_host_keys", "retained"]);
    const rev = m197.match(/FUNCTION public\.revoke_invitations_and_read_members\(p_workspace_id uuid\)\s+RETURNS TABLE \(([^)]*)\)/)?.[1] ?? "";
    expect(rev.split(",").map((c) => c.trim().split(/\s+/)[0])).toEqual(["revoked", "member_user_ids"]);
  });

  test("the TS host-key shape is the SQL CHECK and every SQL host-key guard", () => {
    expect(WORKSPACE_TREE_ERASURE_HOST_KEY_RE.source).toBe("^web-[0-9]+$");
    expect(m195).toMatch(/host_key\s+text\s+NOT NULL CHECK \(host_key ~ '\^web-\[0-9\]\+\$'\)/);
    const guards = [...ALL.matchAll(/!~\s*'([^']+)'/g)].map((m) => m[1]);
    expect(guards.length).toBeGreaterThan(0);
    for (const g of guards) expect(g).toBe(WORKSPACE_TREE_ERASURE_HOST_KEY_RE.source);
  });

  test("the finalize bucket CASE (latest definition) emits exactly the counter CHECK's bucket list", () => {
    const check = m195.match(/CHECK \(bucket IN \(([^)]*)\)\)/)?.[1] ?? "";
    const checkBuckets = [...check.matchAll(/'([a-z0-9_]+)'/g)].map((m) => m[1]).sort();
    const fin = m197.match(/FUNCTION public\.finalize_workspace_tree_erasure[\s\S]*?\$\$;/)?.[0] ?? "";
    const caseBuckets = [...fin.matchAll(/THEN '([a-z0-9_]+)'|ELSE '([a-z0-9_]+)'/g)].map((m) => m[1] ?? m[2]).sort();
    expect(checkBuckets).toEqual(["ge_20d", "lt_1h", "lt_20d", "lt_24h", "lt_7d"]);
    expect(caseBuckets).toEqual(checkBuckets);
  });
});
