import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, test } from "vitest";
import type postgres from "postgres";
import { connect, rolledBackRaw } from "./harness-fixture";
import type { ApprovalRpcClient } from "@/server/approval/service";
import { deriveApprovalHashKey } from "@/server/approval/hash-key";
import { createVendApprovalRequest } from "@/server/credential-broker/vend-create";
import { readStoredApproval, type StoredApprovalRow } from "@/server/approval/view-model";
import { canonicalizeAction } from "@/server/approval/canonical";
import { SAMPLES } from "../approval/fixtures";
import { restVend } from "../helpers/vend-rest-fixture";

// Live-database cases for 198_approval_request_vend_surfaces and 214_approval_request_vend_used_before (#11637 PR-3a, #13618; plan Guards 1-2, AC-A1/A2/A4/A5/A18/A22/A23/
// A27/A28). They run on the throwaway local Supabase that rls-authz-fuzz.yml starts, BEFORE any PR lets the dev lane apply
// 198 (an up file is frozen once dev applies it). Gated like the rest of the harness (assertLocalDsn refuses anything
// but a local disposable Postgres). Every case runs in its own transaction that rolls back; every row is written through
// the real RPCs and triggers. Each refusal asserts its SQLSTATE, never only the row state (Guard 1 harness row).
// Synthetic data only (cq-test-fixtures-synthesized-only): random uuids, example.test addresses.

const ENABLED = process.env.RLS_FUZZ_LOCAL === "1";
const DSN = process.env.RLS_FUZZ_DATABASE_URL ?? "postgres://postgres:postgres@127.0.0.1:54322/postgres";

type Txn = postgres.TransactionSql<{}>;

const VEND = "mcp__soleur_platform__credential_vend";
const TOOL = "mcp__soleur_platform__email_send";
const VEND_CANON = {
  v: 1,
  tool: VEND,
  fields: { kind: "git-push", host: "github.com", repository: "example-org/example-repo" },
};
const MERGE = "mcp__soleur_platform__github_merge_pull_request";
// The stored form the app writes, from the same sample as the offline tests.
const MERGE_CANON = canonicalizeAction(MERGE, SAMPLES[MERGE].input, SAMPLES[MERGE].server);
const TOOL_CANON = { v: 1, tool: TOOL, fields: { to: "someone@example.test", subject: "s", body: "b", jurisdiction: "unknown" } };
const hashN = (n: number) => n.toString(16).padStart(64, "0");
const H1 = hashN(1);
const H2 = hashN(2);

interface Ctx {
  owner: string; // wsA owner
  member: string; // wsA plain member
  owner2: string; // wsA second owner
  ws: string;
  convs: string[]; // six active wsA conversations
}

let sql: postgres.Sql<{}>;

async function seed(t: Txn): Promise<Ctx> {
  const [owner, member, owner2] = [1, 2, 3].map(() => randomUUID());
  for (const [n, u] of Object.entries({ o: owner, m: member, p: owner2 })) {
    await t`insert into auth.users (id, email) values (${u}, ${`${n}-${u}@example.test`})`;
  }
  const [a] = await t`select workspace_id from workspace_members where user_id = ${owner} limit 1`;
  const ws = a.workspace_id as string;
  await t`insert into workspace_members (workspace_id, user_id, role) values (${ws}, ${member}, 'member'), (${ws}, ${owner2}, 'owner')`;
  const convs = [1, 2, 3, 4, 5, 6].map(() => randomUUID());
  for (const id of convs) {
    await t`insert into conversations (id, user_id, workspace_id, status, visibility) values (${id}, ${owner}, ${ws}, 'active', 'workspace')`;
  }
  return { owner, member, owner2, ws, convs };
}

const scenario = (fn: (t: Txn, c: Ctx) => Promise<void>): Promise<void> => rolledBackRaw(sql, async (t) => fn(t, await seed(t)));

/** Run fn as a database role with request claims; back to the owner role afterwards. */
async function as<T>(t: Txn, role: "service_role" | "authenticated" | "anon", sub: string | null, fn: () => Promise<T>): Promise<T> {
  await t.unsafe(`set local role ${role}`);
  await t`select set_config('request.jwt.claims', ${JSON.stringify(sub ? { sub, role } : { role })}, true)`;
  try {
    return await fn();
  } finally {
    await t.unsafe("reset role").catch(() => undefined);
  }
}

/** fn must fail with exactly this SQLSTATE; the failing statement is isolated in a savepoint. Returns the error. */
async function failsWithCode(t: Txn, code: string, fn: () => Promise<unknown>): Promise<{ code?: string; message?: string; hint?: string }> {
  let err: { code?: string; message?: string; hint?: string } | null = null;
  try {
    await t.savepoint(async () => {
      await fn();
    });
  } catch (e) {
    err = e as { code?: string; message?: string; hint?: string };
  }
  expect(err, `expected SQLSTATE ${code}`).not.toBeNull();
  expect(`${err?.code}`, err?.message).toBe(code);
  return err ?? {};
}

const createTool = (t: Txn, c: Ctx, o: { hash?: string; conv?: string } = {}) =>
  as(t, "service_role", null, async () => {
    const [r] = await t<{ r: any }[]>`select public.create_approval_request(${c.ws}::uuid, ${o.conv ?? c.convs[0]}::uuid,
      ${c.owner}::uuid, ${TOOL}::text, ${o.hash ?? H1}::text, ${t.json(TOOL_CANON as never)}::jsonb, 86400) as r`;
    return r.r;
  });

/** A merge request is a tool-call request (mig 217): the same RPC as any other tool call. */
const createMerge = (t: Txn, c: Ctx, o: { hash?: string; conv?: string } = {}) =>
  as(t, "service_role", null, async () => {
    const [r] = await t<{ r: any }[]>`select public.create_approval_request(${c.ws}::uuid, ${o.conv ?? c.convs[0]}::uuid,
      ${c.owner}::uuid, ${MERGE}::text, ${o.hash ?? H1}::text, ${t.json(MERGE_CANON as never)}::jsonb, 86400) as r`;
    return r.r;
  });

const createVend = (t: Txn, c: Ctx, o: { hash?: string; conv?: string; user?: string } = {}) =>
  as(t, "service_role", null, async () => {
    const [r] = await t<{ r: any }[]>`select public.create_vend_approval_request(${c.ws}::uuid, ${o.conv ?? c.convs[0]}::uuid,
      ${o.user ?? c.owner}::uuid, ${o.hash ?? H1}::text, ${t.json(VEND_CANON as never)}::jsonb) as r`;
    return r.r;
  });

/** decide_approval as an authenticated user; `shown` undefined sends the two-argument call. */
const decide = (t: Txn, who: string, id: string, decision: string, shown?: string | null) =>
  as(t, "authenticated", who, async () => {
    const [r] =
      shown === undefined
        ? await t<{ r: any }[]>`select public.decide_approval(${id}::uuid, ${decision}::text) as r`
        : await t<{ r: any }[]>`select public.decide_approval(${id}::uuid, ${decision}::text, ${shown}::text) as r`;
    return r.r;
  });

/** Time-forge a row (owner role, trigger disabled for one statement). */
async function forge(t: Txn, id: string, setClause: string) {
  await t.unsafe("alter table public.approval_request disable trigger approval_request_guard");
  await t.unsafe(`update public.approval_request set ${setClause} where id = '${id}'`);
  await t.unsafe("alter table public.approval_request enable trigger approval_request_guard");
}

const row = async (t: Txn, id: string) => (await t`select * from public.approval_request where id = ${id}`)[0] as any;
const rpcGuc = (t: Txn) => t`select set_config('app.approval_rpc', 'on', true)`;

describe.skipIf(!ENABLED)("migration 198: credential vend approval surfaces (local, live database)", () => {
  beforeAll(() => {
    sql = connect(DSN);
  });
  afterAll(async () => {
    if (sql) await sql.end({ timeout: 5 });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Catalog (AC-A1, Guard 2 row 2)
  // ---------------------------------------------------------------------------------------------------------------

  test("exactly one decide_approval, EXECUTE for authenticated only; the vend RPC EXECUTE for service_role only", async () => {
    const fns = await rolledBackRaw(sql, (t) =>
      t<{ proname: string; args: string }[]>`select p.proname, pg_get_function_identity_arguments(p.oid) as args
        from pg_proc p join pg_namespace n on n.oid = p.pronamespace
       where n.nspname = 'public' and p.proname in ('decide_approval', 'create_vend_approval_request') order by 1`,
    );
    // Plain arrays: a postgres.js row list carries own properties (count, command, ...) that toEqual would compare.
    expect(Array.from(fns, (f) => ({ ...f }))).toEqual([
      { proname: "create_vend_approval_request", args: "p_workspace_id uuid, p_conversation_id uuid, p_requested_by uuid, p_action_sha256 text, p_canonical_action jsonb" },
      { proname: "decide_approval", args: "p_id uuid, p_decision text, p_shown_action_sha256 text" },
    ]);
    const grants = await rolledBackRaw(sql, (t) =>
      t<{ fn: string; role: string; ok: boolean }[]>`select f.fn, r.role, has_function_privilege(r.role, f.fn, 'EXECUTE') as ok
        from (values ('public.decide_approval(uuid, text, text)'), ('public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb)')) f(fn)
        cross join (values ('anon'), ('authenticated'), ('service_role')) r(role) order by 1, 2`,
    );
    const granted = Array.from(grants).filter((g) => g.ok).map((g) => `${g.fn} -> ${g.role}`);
    // Floor on the census's own dispatch (Guard 2 row 4): six (function, role) pairs were read.
    expect(grants).toHaveLength(6);
    expect(granted).toEqual([
      "public.create_vend_approval_request(uuid, uuid, uuid, text, jsonb) -> service_role",
      "public.decide_approval(uuid, text, text) -> authenticated",
    ]);
  });

  test("both new CHECKs exist and are validated; the vend CHECK keeps its IS NOT NULL conjunct", async () => {
    const cons = await rolledBackRaw(sql, (t) =>
      t<{ conname: string; convalidated: boolean; def: string }[]>`select conname, convalidated, pg_get_constraintdef(oid) as def
        from pg_constraint where conrelid = 'public.approval_request'::regclass and contype = 'c'
         and conname in ('approval_request_shown_action_sha256_format', 'approval_request_vend_shown_hash_check') order by 1`,
    );
    expect(cons).toHaveLength(2);
    expect(cons.every((c) => c.convalidated)).toBe(true);
    expect(cons[1].def).toContain("shown_action_sha256 IS NOT NULL");
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Guard 1 — a vend row is approved only with the shown hash (AC-A1, AC-A2, AC-A27)
  // ---------------------------------------------------------------------------------------------------------------

  test("G1-1/G1-6: a direct UPDATE of a vend row to approved with the shown hash NULL is refused by the CHECK (23514)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      await rpcGuc(t);
      await failsWithCode(t, "23514", () =>
        t`update public.approval_request set status = 'approved', decided_at = now(), decided_by = ${c.owner} where id = ${a.id}`,
      );
      expect((await row(t, a.id)).status).toBe("pending");
    });
  });

  test("G1-1b: a direct UPDATE to approved with a shown hash for another action is refused by the CHECK (23514)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      await rpcGuc(t);
      await failsWithCode(t, "23514", () =>
        t`update public.approval_request set status = 'approved', decided_at = now(), decided_by = ${c.owner},
            shown_action_sha256 = ${H2} where id = ${a.id}`,
      );
    });
  });

  test("G1-2: decide_approval refuses a vend approve without a hash (AP409), on the two- and three-argument call; nothing is recorded", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      await failsWithCode(t, "AP409", () => decide(t, c.owner, a.id, "approve"));
      await failsWithCode(t, "AP409", () => decide(t, c.owner, a.id, "approve", null));
      const r = await row(t, a.id);
      expect(r.status).toBe("pending");
      expect(r.decided_by).toBeNull();
      expect(r.shown_action_sha256).toBeNull();
    });
  });

  test("G1-3: the matching hash approves and is stored; a second vend row with another action's hash is refused (AP409)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      const ok = await decide(t, c.owner, a.id, "approve", H1);
      expect(ok.outcome).toBe("decided");
      expect(ok.approval.status).toBe("approved");
      expect((await row(t, a.id)).shown_action_sha256).toBe(H1);
      const b = (await createVend(t, c, { hash: H2, conv: c.convs[1] })).approval;
      await failsWithCode(t, "AP409", () => decide(t, c.owner, b.id, "approve", H1));
      expect((await row(t, b.id)).status).toBe("pending");
    });
  });

  test("deny needs no hash; revoke of an approved vend row needs no hash; neither writes shown_action_sha256", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      expect((await decide(t, c.owner, a.id, "deny")).outcome).toBe("decided");
      expect((await row(t, a.id)).shown_action_sha256).toBeNull();
      const b = (await createVend(t, c, { hash: H2 })).approval;
      expect((await decide(t, c.owner, b.id, "approve", H2)).outcome).toBe("decided");
      const rv = await decide(t, c.owner2, b.id, "deny");
      expect(rv.outcome).toBe("revoked");
      const r = await row(t, b.id);
      expect(r.status).toBe("rejected");
      expect(r.shown_action_sha256).toBe(H2); // the approval facts are kept
    });
  });

  test("a deny that carries the hash records the deny and no shown hash", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      expect((await decide(t, c.owner, a.id, "deny", H1)).approval.status).toBe("rejected");
      expect((await row(t, a.id)).shown_action_sha256).toBeNull();
    });
  });

  test("only a workspace Owner approves a vend row: a member is refused (42501), with the matching hash", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { user: c.member })).approval;
      await failsWithCode(t, "42501", () => decide(t, c.member, a.id, "approve", H1));
      expect((await row(t, a.id)).status).toBe("pending");
    });
  });

  test("must-pass: a non-vend approve with no hash succeeds; a non-vend decision carrying a hash is 22023 (AC-A27)", async () => {
    await scenario(async (t, c) => {
      const a = (await createTool(t, c, { hash: H1 })).approval;
      await failsWithCode(t, "22023", () => decide(t, c.owner, a.id, "approve", H1));
      await failsWithCode(t, "22023", () => decide(t, c.owner, a.id, "deny", H1));
      const ok = await decide(t, c.owner, a.id, "approve");
      expect(ok.outcome).toBe("decided");
      expect((await row(t, a.id)).shown_action_sha256).toBeNull();
    });
  });

  test("a malformed shown hash is 22023", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      await failsWithCode(t, "22023", () => decide(t, c.owner, a.id, "approve", "A".repeat(64)));
    });
  });

  test("G1-4c: the guard lets shown_action_sha256 be set only once, only with pending -> approved, only on a vend row (P0001)", async () => {
    await scenario(async (t, c) => {
      const v = (await createVend(t, c, { hash: H1 })).approval;
      const tl = (await createTool(t, c, { hash: H2 })).approval;
      await rpcGuc(t);
      // Set on a pending row without the transition.
      await failsWithCode(t, "P0001", () => t`update public.approval_request set shown_action_sha256 = ${H1} where id = ${v.id}`);
      // Set on a non-vend approve.
      await failsWithCode(t, "P0001", () =>
        t`update public.approval_request set status = 'approved', decided_at = now(), decided_by = ${c.owner},
            shown_action_sha256 = ${H2} where id = ${tl.id}`,
      );
      // Changed after the approve.
      expect((await decide(t, c.owner, v.id, "approve", H1)).outcome).toBe("decided");
      await rpcGuc(t);
      await failsWithCode(t, "P0001", () => t`update public.approval_request set shown_action_sha256 = ${H2} where id = ${v.id}`);
      await failsWithCode(t, "P0001", () => t`update public.approval_request set shown_action_sha256 = null where id = ${v.id}`);
    });
  });

  test("a consumed vend row keeps its shown hash: consume_approval releases it once", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "approve", H1);
      const r = await as(t, "service_role", null, async () =>
        (await t`select public.consume_approval(${a.id}::uuid, ${H1}::text, ${c.convs[0]}::uuid) as r`)[0].r,
      );
      expect(r).toEqual({ consumed: true, reason: "ok" });
      const after = await row(t, a.id);
      expect(after.status).toBe("consumed");
      expect(after.shown_action_sha256).toBe(H1);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // #14893 (mig 217) — a merge row is approved only with the shown hash, like a vend row
  // ---------------------------------------------------------------------------------------------------------------

  test("merge: decide_approval refuses an approve without the hash, or with another one (AP409); nothing is recorded (mig 217)", async () => {
    await scenario(async (t, c) => {
      const a = (await createMerge(t, c)).approval;
      await failsWithCode(t, "AP409", () => decide(t, c.owner, a.id, "approve"));
      await failsWithCode(t, "AP409", () => decide(t, c.owner, a.id, "approve", H2));
      const r = await row(t, a.id);
      expect([r.status, r.decided_by, r.shown_action_sha256]).toEqual(["pending", null, null]);
    });
  });

  test("merge: the CHECK refuses an approved row without the hash, whoever writes it (23514) (mig 217)", async () => {
    await scenario(async (t, c) => {
      const a = (await createMerge(t, c)).approval;
      await rpcGuc(t);
      for (const shown of [null, H2]) {
        await failsWithCode(t, "23514", () =>
          t`update public.approval_request set status = 'approved', decided_at = now(), decided_by = ${c.owner},
              shown_action_sha256 = ${shown} where id = ${a.id}`,
        );
      }
    });
  });

  test("merge: the matching hash approves, is stored, cannot be changed, and the row is consumed once (mig 217)", async () => {
    await scenario(async (t, c) => {
      const a = (await createMerge(t, c)).approval;
      expect((await decide(t, c.owner, a.id, "approve", H1)).outcome).toBe("decided");
      await rpcGuc(t);
      await failsWithCode(t, "P0001", () => t`update public.approval_request set shown_action_sha256 = null where id = ${a.id}`);
      const consume = () =>
        as(t, "service_role", null, async () => (await t`select public.consume_approval(${a.id}::uuid, ${H1}::text, ${c.convs[0]}::uuid) as r`)[0].r);
      expect(await consume()).toEqual({ consumed: true, reason: "ok" });
      expect((await consume()).consumed).toBe(false);
      const r = await row(t, a.id);
      expect([r.status, r.shown_action_sha256]).toEqual(["consumed", H1]);
    });
  });

  test("merge: a deny and a revoke need no hash (mig 217)", async () => {
    await scenario(async (t, c) => {
      const a = (await createMerge(t, c)).approval;
      expect((await decide(t, c.owner, a.id, "deny")).approval.status).toBe("rejected");
      const b = (await createMerge(t, c, { hash: H2 })).approval;
      await decide(t, c.owner, b.id, "approve", H2);
      expect((await decide(t, c.owner, b.id, "deny")).outcome).toBe("revoked");
    });
  });

  test("merge: it counts with the tool calls, not with the vend requests (mig 217)", async () => {
    await scenario(async (t, c) => {
      for (let i = 1; i <= 5; i++) await createMerge(t, c, { hash: hashN(i) });
      await failsWithCode(t, "AP429", () => createTool(t, c, { hash: hashN(9) }));
      expect((await createVend(t, c, { hash: hashN(10) })).created).toBe(true);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Guard 2 — vend rows are created only by the vend RPC (AC-A4, AC-A22)
  // ---------------------------------------------------------------------------------------------------------------

  test("G2-1: create_approval_request refuses the vend name (22023); nothing is written", async () => {
    await scenario(async (t, c) => {
      await failsWithCode(t, "22023", () =>
        as(t, "service_role", null, () => t`select public.create_approval_request(${c.ws}::uuid, ${c.convs[0]}::uuid,
          ${c.owner}::uuid, ${VEND}::text, ${H1}::text, ${t.json(VEND_CANON as never)}::jsonb, 3600)`),
      );
      expect((await t`select count(*)::int as n from public.approval_request where workspace_id = ${c.ws}`)[0].n).toBe(0);
    });
  });

  test("G2-3: the vend RPC takes no tool name (a six-argument call does not resolve, 42883) and writes the vend name", async () => {
    await scenario(async (t, c) => {
      const ok = await createVend(t, c);
      expect(ok.created).toBe(true);
      expect(ok.approval.tool_name).toBe(VEND);
      await failsWithCode(t, "42883", () =>
        as(t, "service_role", null, () => t`select public.create_vend_approval_request(${c.ws}::uuid, ${c.convs[0]}::uuid,
          ${c.owner}::uuid, ${TOOL}::text, ${H2}::text, ${t.json(TOOL_CANON as never)}::jsonb)`),
      );
    });
  });

  test("G2-2: anon and authenticated cannot execute the vend RPC (42501); service_role can", async () => {
    await scenario(async (t, c) => {
      const call = () => t`select public.create_vend_approval_request(${c.ws}::uuid, ${c.convs[0]}::uuid, ${c.owner}::uuid,
        ${H1}::text, ${t.json(VEND_CANON as never)}::jsonb)`;
      await failsWithCode(t, "42501", () => as(t, "anon", null, call));
      await failsWithCode(t, "42501", () => as(t, "authenticated", c.owner, call));
      expect((await createVend(t, c)).created).toBe(true);
    });
  });

  test("AC-A22: a vend row expires exactly 3600 s after creation, and the RPC takes no TTL (42883)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c)).approval;
      const r = await row(t, a.id);
      expect(new Date(r.expires_at).getTime() - new Date(r.created_at).getTime()).toBe(3_600_000);
      await failsWithCode(t, "42883", () =>
        as(t, "service_role", null, () => t`select public.create_vend_approval_request(${c.ws}::uuid, ${c.convs[0]}::uuid,
          ${c.owner}::uuid, ${H2}::text, ${t.json(VEND_CANON as never)}::jsonb, 60)`),
      );
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Vend create contract (task 5.2): the wrapper PR-3b's dispatcher calls, against the real function
  // ---------------------------------------------------------------------------------------------------------------

  /**
   * An RPC client that runs the call as service_role in this transaction, in NAMED notation: a parameter name the wrapper
   * sends that the function does not declare fails with 42883, so the call itself proves the names against the catalog.
   */
  const txClient = (t: Txn): ApprovalRpcClient => ({
    rpc: async (fn, args = {}) => {
      const keys = Object.keys(args);
      if (!/^[a-z_]+$/.test(fn) || !keys.every((k) => /^p_[a-z0-9_]+$/.test(k))) throw new Error("unsafe identifier");
      const cast = (k: string) => (k === "p_canonical_action" ? "jsonb" : k.endsWith("_id") || k === "p_requested_by" ? "uuid" : "text");
      const list = keys.map((k, i) => `${k} => $${i + 1}::${cast(k)}`).join(", ");
      // jsonb rides t.json like every other binding in this file: postgres.js serializes a jsonb-typed parameter itself,
      // so a pre-stringified value arrives as a json STRING and the RPC refuses it (22023, not an object).
      const vals = keys.map((k) => (k === "p_canonical_action" ? t.json(args[k] as never) : args[k]));
      try {
        return await as(t, "service_role", null, () =>
          t.savepoint(async (sp) => {
            const [r] = await sp.unsafe(`select public.${fn}(${list}) as r`, vals as never[]);
            return { data: (r as unknown as { r: unknown }).r, error: null };
          }),
        );
      } catch (e) {
        const err = e as { code?: string; message?: string; hint?: string };
        return { data: null, error: { message: err.message ?? "", code: err.code, hint: err.hint } };
      }
    },
  });
  const PUSH_REQ = {
    kind: "git-push",
    host: "github.com",
    fields: {
      repository: "example-org/example-repo",
      updates: [{ ref: "refs/heads/feature-x", old: "0".repeat(40), new: "a".repeat(40) }],
      capabilities: ["report-status"],
      push_options: [],
    },
  };

  test("vend create contract: the wrapper's call creates the row decideVend looks up; a repeat answers the same row; a denied one is denied-recently", async () => {
    const pepper = process.env.SENTRY_USERID_PEPPER;
    process.env.SENTRY_USERID_PEPPER = "rls-fuzz-vend-contract-pepper";
    // The create hashes under the key the dispatcher injects (review of #13848, CTO R4): the env-derived one here.
    const key = () => deriveApprovalHashKey();
    try {
      await scenario(async (t, c) => {
        const b = { workspaceId: c.ws, conversationId: c.convs[0], requesterUserId: c.owner };
        const first = await createVendApprovalRequest(txClient(t), b, PUSH_REQ, key);
        expect(first).toMatchObject({ ok: true, created: true, requestCount: 1 });
        if (!first.ok) return;
        const r = await row(t, first.approvalId);
        expect([r.tool_name, r.status, r.workspace_id, r.conversation_id, r.requested_by_user_id]).toEqual([VEND, "pending", c.ws, c.convs[0], c.owner]);
        expect(r.canonical_action.tool).toBe(VEND);
        const again = await createVendApprovalRequest(txClient(t), b, PUSH_REQ, key);
        expect(again).toMatchObject({ ok: true, created: false, approvalId: first.approvalId });
        await decide(t, c.owner, first.approvalId, "deny");
        const denied = await createVendApprovalRequest(txClient(t), b, PUSH_REQ, key);
        expect(denied).toMatchObject({ ok: false, reason: "denied-recently" });
        // The live HINT parses (CTO F57): a strict UTC instant became "HH:MM UTC".
        expect((denied as { liftsAt?: string }).liftsAt).toMatch(/^\d{2}:\d{2} UTC$/);
      });
    } finally {
      if (pepper === undefined) Reflect.deleteProperty(process.env, "SENTRY_USERID_PEPPER");
      else process.env.SENTRY_USERID_PEPPER = pepper;
    }
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Deny stickiness (AP431; AC-A22, AC-A27)
  // ---------------------------------------------------------------------------------------------------------------

  test("AP431: a denied vend action cannot be asked again in the same conversation within 3600 s; another action or conversation can", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "deny");
      await failsWithCode(t, "AP431", () => createVend(t, c, { hash: H1 }));
      expect((await createVend(t, c, { hash: H2 })).created).toBe(true);
      expect((await createVend(t, c, { hash: H1, conv: c.convs[1] })).created).toBe(true);
    });
  });

  test("AP431's HINT is the instant the block lifts (decided_at + 3600 s, ISO-8601 UTC) (CTO F57)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "deny");
      // A session that is not on UTC: the HINT must still be UTC (a to_char without AT TIME ZONE 'UTC' reds here).
      await t.unsafe("set local timezone = 'America/New_York'");
      const err = await failsWithCode(t, "AP431", () => createVend(t, c, { hash: H1 }));
      expect(err.hint ?? "").toMatch(/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}Z$/);
      const r = await row(t, a.id);
      expect(Math.abs(Date.parse(err.hint ?? "") - (new Date(r.decided_at).getTime() + 3_600_000))).toBeLessThan(1000);
    });
  });

  test("previous_status is the newest settled row for the action: null first, then the settled row's status (CTO F57)", async () => {
    await scenario(async (t, c) => {
      const first = await createVend(t, c, { hash: H1 });
      expect(first.previous_status).toBeNull();
      await decide(t, c.owner, first.approval.id, "deny");
      await forge(t, first.approval.id, "decided_at = now() - interval '3601 seconds', created_at = now() - interval '2 hours'");
      const second = await createVend(t, c, { hash: H1 });
      expect(second.created).toBe(true);
      expect(second.previous_status).toBe("rejected");
    });
  });

  // used_before (mig 214, #13618): a used approval stays remembered after a later card was settled.
  /** One card for H1, approved with the shown hash and consumed, then dated `hours` back. */
  const useOnce = async (t: Txn, c: Ctx, o: { hash?: string; conv?: string } = {}) => {
    const hash = o.hash ?? H1;
    const a = (await createVend(t, c, { hash, conv: o.conv })).approval;
    await decide(t, c.owner, a.id, "approve", hash);
    const consumed = await as(t, "service_role", null, async () => {
      const [r] = await t<{ r: any }[]>`select public.consume_approval(${a.id}::uuid, ${hash}::text, ${o.conv ?? c.convs[0]}::uuid) as r`;
      return r.r;
    });
    expect(consumed.consumed).toBe(true);
    await forge(t, a.id, "created_at = now() - interval '5 hours'");
    expect((await row(t, a.id)).status).toBe("consumed");
  };

  test.each(["rejected", "expired"] as const)("used_before stays true after a used approval when the second card was %s, while previous_status forgets it (mig 214)", async (status) => {
    await scenario(async (t, c) => {
      await useOnce(t, c);
      const second = await createVend(t, c, { hash: H1 });
      expect([second.created, second.previous_status, second.used_before]).toEqual([true, "consumed", true]);
      if (status === "rejected") {
        await decide(t, c.owner, second.approval.id, "deny");
        await forge(t, second.approval.id, "decided_at = now() - interval '3601 seconds', created_at = now() - interval '2 hours'");
      } else {
        // Overdue: the next create expires it itself, as in production.
        await forge(t, second.approval.id, "created_at = now() - interval '2 hours', expires_at = now() - interval '1 hour'");
      }
      const third = await createVend(t, c, { hash: H1 });
      expect((await row(t, second.approval.id)).status).toBe(status);
      expect([third.created, third.previous_status, third.used_before]).toEqual([true, status, true]);
    });
  });

  test("used_before is false for an action never used, and a use in another conversation or of another action does not count (mig 214)", async () => {
    await scenario(async (t, c) => {
      await useOnce(t, c, { hash: H1, conv: c.convs[1] });
      await useOnce(t, c, { hash: H2 });
      expect((await createVend(t, c, { hash: H1 })).used_before).toBe(false);
      expect((await createVend(t, c, { hash: hashN(3) })).used_before).toBe(false);
      expect((await createVend(t, c, { hash: H1, conv: c.convs[1] })).used_before).toBe(true);
    });
  });

  test("a used request of another tool with the same hash does not count as a used vend (mig 214)", async () => {
    await scenario(async (t, c) => {
      const tool = (await createTool(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, tool.id, "approve");
      await as(t, "service_role", null, async () => {
        await t`select public.consume_approval(${tool.id}::uuid, ${H1}::text, ${c.convs[0]}::uuid)`;
      });
      expect((await row(t, tool.id)).status).toBe("consumed");
      expect((await createVend(t, c, { hash: H1 })).used_before).toBe(false);
    });
  });

  test("a live card (created: false) answers used_before too (mig 214)", async () => {
    await scenario(async (t, c) => {
      expect((await createVend(t, c, { hash: H2 })).used_before).toBe(false);
      const fresh = await createVend(t, c, { hash: H2 });
      expect([fresh.created, fresh.used_before]).toEqual([false, false]);
      await useOnce(t, c);
      await createVend(t, c, { hash: H1 });
      const again = await createVend(t, c, { hash: H1 });
      expect([again.created, again.used_before]).toEqual([false, true]);
    });
  });

  test("the deny block is checked before the caps: a denied action with 5 pending vend rows is AP431, not AP429", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "deny");
      for (let i = 1; i <= 5; i++) await createVend(t, c, { hash: hashN(300 + i) });
      await failsWithCode(t, "AP431", () => createVend(t, c, { hash: H1 }));
      await failsWithCode(t, "AP429", () => createVend(t, c, { hash: hashN(306) }));
    });
  });

  test("AP431 ends 3600 s after the deny", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "deny");
      await forge(t, a.id, "decided_at = now() - interval '3601 seconds', created_at = now() - interval '2 hours'");
      expect((await createVend(t, c, { hash: H1 })).created).toBe(true);
    });
  });

  test("AC-A27: revoke 50 min after approve, identical retry 20 min later is AP431 (the window starts at revoked_at)", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "approve", H1);
      await decide(t, c.owner, a.id, "deny");
      await forge(
        t,
        a.id,
        "created_at = now() - interval '2 hours', decided_at = now() - interval '70 minutes', revoked_at = now() - interval '20 minutes'",
      );
      await failsWithCode(t, "AP431", () => createVend(t, c, { hash: H1 }));
    });
  });

  test("a tool-call deny is not sticky (parity: tool-call create is unchanged)", async () => {
    await scenario(async (t, c) => {
      const a = (await createTool(t, c, { hash: H1 })).approval;
      await decide(t, c.owner, a.id, "deny");
      expect((await createTool(t, c, { hash: H1 })).created).toBe(true);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Per-class caps (AC-A5, AC-A28)
  // ---------------------------------------------------------------------------------------------------------------

  test("conversation cap per class: 5 pending vend rows cap vend (AP429) but not tool-call, and the reverse", async () => {
    await scenario(async (t, c) => {
      for (let i = 1; i <= 5; i++) await createVend(t, c, { hash: hashN(100 + i) });
      await failsWithCode(t, "AP429", () => createVend(t, c, { hash: hashN(106) }));
      for (let i = 1; i <= 5; i++) expect((await createTool(t, c, { hash: hashN(200 + i) })).created).toBe(true);
      await failsWithCode(t, "AP429", () => createTool(t, c, { hash: hashN(206) }));
    });
  });

  test("workspace cap per class: 20 pending vend rows cap vend (AP430) but not tool-call", async () => {
    await scenario(async (t, c) => {
      for (let k = 0; k < 4; k++) for (let i = 1; i <= 5; i++) await createVend(t, c, { hash: hashN(300 + k * 10 + i), conv: c.convs[k] });
      await failsWithCode(t, "AP430", () => createVend(t, c, { hash: hashN(399), conv: c.convs[4] }));
      expect((await createTool(t, c, { hash: hashN(398), conv: c.convs[4] })).created).toBe(true);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Notify coalescing per class, measured from notify_sent_at (AC-A23, AC-A28)
  // ---------------------------------------------------------------------------------------------------------------

  test("parity: the first request notifies and records notify_sent_at; a second within 10 minutes and a re-ask do not", async () => {
    await scenario(async (t, c) => {
      const r1 = await createTool(t, c, { hash: H1 });
      expect(r1.notify).toBe(true);
      expect((await row(t, r1.approval.id)).notify_sent_at).not.toBeNull();
      const r2 = await createTool(t, c, { hash: H2 });
      expect(r2.notify).toBe(false);
      expect((await row(t, r2.approval.id)).notify_sent_at).toBeNull();
      expect((await createTool(t, c, { hash: H1 })).notify).toBe(false);
    });
  });

  test("the window does not slide: a pending row created 5 min ago that did not notify does not suppress, once the last notification is 11 min old", async () => {
    await scenario(async (t, c) => {
      const r1 = await createTool(t, c, { hash: H1 });
      const r2 = await createTool(t, c, { hash: H2 });
      await forge(t, r1.approval.id, "created_at = now() - interval '20 minutes', notify_sent_at = now() - interval '11 minutes'");
      await forge(t, r2.approval.id, "created_at = now() - interval '5 minutes'");
      expect((await createTool(t, c, { hash: hashN(3) })).notify).toBe(true);
    });
  });

  test("a steady drip notifies at least once every 10 minutes", async () => {
    await scenario(async (t, c) => {
      // Five rows, one every 5 minutes over 25 minutes: the sent notifications are at 0, 10 (row at 10) and 20.
      const sent: boolean[] = [];
      const ids: string[] = [];
      for (let i = 0; i < 5; i++) {
        // Shift every earlier row 5 minutes into the past, then create the next one "now".
        for (const id of ids) {
          await forge(t, id, "created_at = created_at - interval '5 minutes', notify_sent_at = notify_sent_at - interval '5 minutes'");
        }
        const r = await createTool(t, c, { hash: hashN(500 + i) });
        ids.push(r.approval.id);
        sent.push(r.notify);
      }
      expect(sent).toEqual([true, false, true, false, true]);
    });
  });

  test("per class: a recent vend notification does not silence a tool-call request, and the reverse", async () => {
    await scenario(async (t, c) => {
      expect((await createVend(t, c, { hash: H1 })).notify).toBe(true);
      expect((await createTool(t, c, { hash: H2 })).notify).toBe(true);
      expect((await createVend(t, c, { hash: hashN(3) })).notify).toBe(false);
      expect((await createTool(t, c, { hash: hashN(4) })).notify).toBe(false);
    });
  });

  test("notify_sent_at is write-once (P0001)", async () => {
    await scenario(async (t, c) => {
      const a = (await createTool(t, c, { hash: H1 })).approval;
      await rpcGuc(t);
      await failsWithCode(t, "P0001", () => t`update public.approval_request set notify_sent_at = now() - interval '1 hour' where id = ${a.id}`);
    });
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Erasure (AC-A18)
  // ---------------------------------------------------------------------------------------------------------------

  test("AC-A18: anonymise_approval_request anonymises a vend row created through the vend RPC; a REST row with a body at the cap reads back exactly, and the 30-day sweep and erasure clear it", async () => {
    await scenario(async (t, c) => {
      const a = (await createVend(t, c, { user: c.member })).approval;
      const n = await as(t, "service_role", null, async () => (await t`select public.anonymise_approval_request(${c.member}::uuid) as r`)[0].r);
      expect(n).toBe(1);
      const r = await row(t, a.id);
      expect(r.requested_by_user_id).toBeNull();
      expect(r.canonical_action).toBeNull();
      expect(r.status).toBe("expired");
      expect(r.tool_name).toBe(VEND);
    });

    // #13872: the row now holds the exact JSON text of a pull request or comment, up to 64 KiB. `jsonb` must give it back
    // unchanged (or the card would read "unverifiable"), and both removal paths must clear it.
    const pepper = process.env.SENTRY_USERID_PEPPER;
    process.env.SENTRY_USERID_PEPPER = "rls-fuzz-vend-body-pepper";
    try {
      await scenario(async (t, c) => {
        // Escapes, a lone CR, a zero-width space, an emoji and spare white space: everything `jsonb` could be thought to touch.
        const head = '{ "body" : "\\u0001 \\"q\\" \\\\ \\r \u200b \u{1f600} ';
        const bodyText = `${head}${"x".repeat(65_536 - Buffer.byteLength(head) - 4)}"  }`;
        const f = restVend({ bodyText });
        expect(f.bodyBytes).toBe(65_536);
        const make = async (requesterUserId: string, conversationId: string) => {
          const out = await createVendApprovalRequest(
            txClient(t),
            { workspaceId: c.ws, conversationId, requesterUserId },
            { kind: "rest", host: "api.github.com", fields: f.fields, bodyBytes: f.bodyBytes },
            () => deriveApprovalHashKey(),
          );
          expect(out).toMatchObject({ ok: true, created: true });
          return (out as { approvalId: string }).approvalId;
        };
        const swept = await make(c.owner, c.convs[0]);
        const erased = await make(c.member, c.convs[1]);
        for (const id of [swept, erased]) {
          const r = await row(t, id);
          expect(r.canonical_action.fields.body).toBe(bodyText);
          expect(readStoredApproval(r as StoredApprovalRow).kind).toBe("ok");
        }

        await decide(t, c.owner2, swept, "deny");
        const sweep = () => as(t, "service_role", null, async () => (await t`select public.sweep_approvals() as r`)[0].r as { scrubbed: number });
        await sweep();
        expect((await row(t, swept)).canonical_action).not.toBeNull(); // control: not before the 30 days
        await forge(t, swept, "created_at = now() - interval '32 days', decided_at = now() - interval '31 days'");
        expect((await sweep()).scrubbed).toBeGreaterThanOrEqual(1);
        expect((await row(t, swept)).canonical_action).toBeNull();

        await as(t, "service_role", null, async () => t`select public.anonymise_approval_request(${c.member}::uuid)`);
        expect((await row(t, erased)).canonical_action).toBeNull();
      });
    } finally {
      if (pepper === undefined) delete process.env.SENTRY_USERID_PEPPER;
      else process.env.SENTRY_USERID_PEPPER = pepper;
    }
  });

  // ---------------------------------------------------------------------------------------------------------------
  // Migration 199 (#11534): anonymise_approval_request returns the DISTINCT rows it anonymised or deleted, with its
  // erasure effect unchanged (CPO H11.3); and the disclosed expiry behaviour of the inbox settle helper (CTO H10).
  // The user under test is owner2: a plain member cannot decide, and owner2's personal workspace (id = owner2) can be
  // made memberless by deleting its one membership row, as the deletion saga's step 5.7 does.
  // ---------------------------------------------------------------------------------------------------------------

  const anonymise = (t: Txn, user: string) =>
    as(t, "service_role", null, async () => (await t`select public.anonymise_approval_request(${user}::uuid) as r`)[0].r as number);

  /** A tool-call request by `user` in workspace `ws`, on a fresh conversation of that workspace. */
  async function requestIn(t: Txn, ws: string, user: string, hash: string): Promise<{ id: string }> {
    const conv = randomUUID();
    await t`insert into conversations (id, user_id, workspace_id, status, visibility) values (${conv}, ${user}, ${ws}, 'active', 'workspace')`;
    return as(t, "service_role", null, async () => {
      const [r] = await t<{ r: any }[]>`select public.create_approval_request(${ws}::uuid, ${conv}::uuid, ${user}::uuid,
        ${TOOL}::text, ${hash}::text, ${t.json(TOOL_CANON as never)}::jsonb, 86400) as r`;
      return r.r.approval;
    });
  }

  const inboxOf = async (t: Txn, ws: string, id: string) =>
    (await t`select severity, acted_at from public.inbox_item where workspace_id = ${ws} and source = 'approval_required' and dedup_key = ${id}`)[0] as any;

  /** Personal workspace of `user`: its id is the user's id, and the user is its one member at signup. */
  async function personalWs(t: Txn, user: string): Promise<string> {
    const [m] = await t`select count(*)::int as n from workspace_members where workspace_id = ${user} and user_id = ${user}`;
    expect(m.n).toBe(1);
    return user;
  }

  test("F1 (199): erasure parity on a memberless personal workspace plus three team rows; returns 4 distinct rows (180 returned 5)", async () => {
    await scenario(async (t, c) => {
      const pws = await personalWs(t, c.owner2);
      const personal = await requestIn(t, pws, c.owner2, hashN(21));
      const requestedDecided = await requestIn(t, c.ws, c.owner2, hashN(22));
      await decide(t, c.owner, requestedDecided.id, "deny");
      const decidedOnly = await requestIn(t, c.ws, c.owner, hashN(23));
      await decide(t, c.owner2, decidedOnly.id, "approve");
      const pending = await requestIn(t, c.ws, c.owner2, hashN(24));
      expect(await inboxOf(t, pws, personal.id)).toBeDefined();
      await t`delete from workspace_members where workspace_id = ${pws} and user_id = ${c.owner2}`;

      expect(await anonymise(t, c.owner2)).toBe(4);

      const [left] = await t`select count(*)::int as n from public.approval_request
        where requested_by_user_id = ${c.owner2} or decided_by = ${c.owner2} or revoked_by = ${c.owner2}`;
      expect(left.n).toBe(0);
      for (const id of [requestedDecided.id, pending.id]) {
        const r = await row(t, id);
        expect(r.requested_by_user_id).toBeNull();
        expect(r.canonical_action).toBeNull();
      }
      const d = await row(t, decidedOnly.id);
      expect(d.requested_by_user_id).toBe(c.owner);
      expect(d.canonical_action).not.toBeNull();
      expect(d.decided_by).toBeNull();
      expect(d.status).toBe("approved");
      const p = await row(t, pending.id);
      expect(p.status).toBe("expired");
      expect(p.expired_at).not.toBeNull();
      expect((await inboxOf(t, c.ws, pending.id)).severity).toBe("info");
      expect(await row(t, personal.id)).toBeUndefined();
      const [pin] = await t`select count(*)::int as n from public.inbox_item where workspace_id = ${pws} and source = 'approval_required'`;
      expect(pin.n).toBe(0);
    });
  });

  test("F2 (199): a personal workspace that still has a member keeps its row; returns 1 and deletes nothing", async () => {
    await scenario(async (t, c) => {
      const pws = await personalWs(t, c.owner2);
      const personal = await requestIn(t, pws, c.owner2, hashN(31));
      await t`insert into workspace_members (workspace_id, user_id, role) values (${pws}, ${c.member}, 'owner')`;
      await t`delete from workspace_members where workspace_id = ${pws} and user_id = ${c.owner2}`;

      expect(await anonymise(t, c.owner2)).toBe(1);

      const r = await row(t, personal.id);
      expect(r).toBeDefined();
      expect(r.requested_by_user_id).toBeNull();
      expect(r.status).toBe("expired");
      expect(await inboxOf(t, pws, personal.id)).toBeDefined();
    });
  });

  test("F3 (199): a second call for the same user returns 0 and raises nothing", async () => {
    await scenario(async (t, c) => {
      await requestIn(t, c.ws, c.owner2, hashN(41));
      expect(await anonymise(t, c.owner2)).toBe(1);
      expect(await anonymise(t, c.owner2)).toBe(0);
    });
  });

  test("F5 (199): a deleted-but-not-scrubbed personal row counts once; returns 4 distinct rows (affected 3, overlap 2, deleted 3)", async () => {
    await scenario(async (t, c) => {
      const pws = await personalWs(t, c.owner2);
      const own1 = await requestIn(t, pws, c.owner2, hashN(61));
      const own2 = await requestIn(t, pws, c.owner2, hashN(62));
      await t`insert into workspace_members (workspace_id, user_id, role) values (${pws}, ${c.member}, 'member')`;
      const otherMember = await requestIn(t, pws, c.member, hashN(63));
      const team = await requestIn(t, c.ws, c.owner2, hashN(64));
      await t`delete from workspace_members where workspace_id = ${pws}`;

      // Mutants: RETURN affected -> 3; RETURN deleted -> 3; affected + deleted (180) -> 6;
      // affected + deleted - 1 -> 5; GREATEST(affected, deleted) -> 3. Only affected - v_overlap + deleted gives 4.
      expect(await anonymise(t, c.owner2)).toBe(4);

      for (const id of [own1.id, own2.id, otherMember.id]) {
        expect(await row(t, id)).toBeUndefined();
      }
      const r = await row(t, team.id);
      expect(r.requested_by_user_id).toBeNull();
      expect(r.canonical_action).toBeNull();
      expect(r.status).toBe("expired");
      const [pin] = await t`select count(*)::int as n from public.inbox_item where workspace_id = ${pws} and source = 'approval_required'`;
      expect(pin.n).toBe(0);
    });
  });

  test("F4 (H10 pin): an expired approval's inbox item becomes info whether or not it was approved; acted_at is kept", async () => {
    await scenario(async (t, c) => {
      const approved = await requestIn(t, c.ws, c.owner, hashN(51));
      await decide(t, c.owner2, approved.id, "approve");
      expect((await inboxOf(t, c.ws, approved.id)).acted_at).not.toBeNull();
      const pendingRow = await requestIn(t, c.ws, c.owner, hashN(52));
      for (const id of [approved.id, pendingRow.id]) {
        await forge(t, id, "created_at = now() - interval '2 hours', expires_at = now() - interval '1 second'");
      }

      await as(t, "service_role", null, async () => t`select public.sweep_approvals()`);

      expect((await row(t, approved.id)).status).toBe("expired");
      const a = await inboxOf(t, c.ws, approved.id);
      expect(a.severity).toBe("info");
      expect(a.acted_at).not.toBeNull();
      expect((await row(t, pendingRow.id)).status).toBe("expired");
      const p = await inboxOf(t, c.ws, pendingRow.id);
      expect(p.severity).toBe("info");
      expect(p.acted_at).toBeNull();
    });
  });
});
