import { randomUUID } from "node:crypto";
import { afterAll, beforeAll, describe, expect, test } from "vitest";
import type postgres from "postgres";
import { attackAsAnon, connect, rolledBackRaw, withTransientRetry } from "./harness-fixture";

// Live-database cases for 195_workspace_tree_erasure_ledger (#13364). Gated like the rest of the harness
// (a local disposable Postgres only; assertLocalDsn refuses anything else). The ledger has no foreign
// keys, so most cases need no tenant seed. Every case runs inside a transaction that rolls back.
// Synthetic data only (cq-test-fixtures-synthesized-only): random uuids, *.example.test emails.

const ENABLED = process.env.RLS_FUZZ_LOCAL === "1";
const DSN = process.env.RLS_FUZZ_DATABASE_URL ?? "postgres://postgres:postgres@127.0.0.1:54322/postgres";

type Txn = postgres.TransactionSql<{}>;

let sql: postgres.Sql<{}>;

// Every statement on the raw handle rides withTransientRetry (rls-fuzz-census, #9779).
const q = <T extends object = Record<string, unknown>>(strings: TemplateStringsArray, ...values: unknown[]) =>
  withTransientRetry(() => sql<T[]>(strings, ...(values as never[])));

const asService = <T>(fn: (t: Txn) => Promise<T>): Promise<T> =>
  rolledBackRaw(sql, async (t) => {
    await t`set local role service_role`;
    return fn(t);
  });

const asAuthenticated = <T>(fn: (t: Txn) => Promise<T>): Promise<T> =>
  rolledBackRaw(sql, async (t) => {
    await t`set local role authenticated`;
    await t.unsafe("select set_config('request.jwt.claims', $1, true)", [
      JSON.stringify({ sub: randomUUID(), role: "authenticated" }),
    ]);
    return fn(t);
  });

const as = {
  anon: <T>(fn: (t: Txn) => Promise<T>) => attackAsAnon(sql, fn),
  authenticated: asAuthenticated,
  service_role: asService,
};

const ANY_ID = randomUUID();
const RPC_CALLS = [
  `select public.record_workspace_tree_erasure_request('${ANY_ID}'::uuid)`,
  `select * from public.list_workspace_tree_erasure_open('web-1', 5)`,
  `select public.mark_workspace_tree_erasure_done('${ANY_ID}'::uuid, 'web-1')`,
  `select * from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`,
  `select public.workspace_tree_erasure_owner_gone('${ANY_ID}'::uuid)`,
  `select * from public.workspace_tree_erasure_open_ages(array['web-1'], 10)`,
];

const TABLES = ["workspace_tree_erasure_requests", "workspace_tree_erasure_done", "workspace_tree_erasure_counts"] as const;
const DML: Record<(typeof TABLES)[number], string[]> = {
  workspace_tree_erasure_requests: [
    "select count(*) from public.workspace_tree_erasure_requests",
    `insert into public.workspace_tree_erasure_requests (workspace_id) values ('${ANY_ID}')`,
    "update public.workspace_tree_erasure_requests set requested_at = now()",
    "delete from public.workspace_tree_erasure_requests",
  ],
  workspace_tree_erasure_done: [
    "select count(*) from public.workspace_tree_erasure_done",
    `insert into public.workspace_tree_erasure_done (workspace_id, host_key) values ('${ANY_ID}', 'web-1')`,
    "update public.workspace_tree_erasure_done set done_at = now()",
    "delete from public.workspace_tree_erasure_done",
  ],
  workspace_tree_erasure_counts: [
    "select count(*) from public.workspace_tree_erasure_counts",
    "insert into public.workspace_tree_erasure_counts (month, bucket, count) values ('2026-01-01', 'lt_1h', 1)",
    "update public.workspace_tree_erasure_counts set count = 1",
    "delete from public.workspace_tree_erasure_counts",
  ],
};

describe.skipIf(!ENABLED)("workspace_tree_erasure ledger (local, live database)", () => {
  beforeAll(async () => {
    sql = connect(DSN);
    await q`delete from public.workspace_tree_erasure_done`;
    await q`delete from public.workspace_tree_erasure_requests`;
  });
  afterAll(async () => {
    if (sql) await sql.end({ timeout: 5 });
  });

  test("anon and authenticated cannot execute any RPC; service_role can (positive control)", async () => {
    for (const stmt of RPC_CALLS) {
      await expect(as.authenticated((t) => t.unsafe(stmt)), stmt).rejects.toMatchObject({ code: "42501" });
      await expect(as.anon((t) => t.unsafe(stmt)), stmt).rejects.toMatchObject({ code: "42501" });
      await expect(as.service_role((t) => t.unsafe(stmt)), stmt).resolves.toBeDefined();
    }
  });

  test("no role has any direct SELECT/INSERT/UPDATE/DELETE on any of the three tables", async () => {
    for (const role of ["anon", "authenticated", "service_role"] as const) {
      for (const table of TABLES) {
        for (const stmt of DML[table]) {
          await expect(as[role]((t) => t.unsafe(stmt)), `${role}: ${stmt}`).rejects.toMatchObject({ code: "42501" });
        }
      }
    }
  });

  test("record keeps the FIRST requested_at on a retried deletion", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`reset role`;
      await t`update public.workspace_tree_erasure_requests set requested_at = now() - interval '2 days' where workspace_id = ${id}`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`reset role`;
      return t<{ age_s: number }[]>`select extract(epoch from now() - requested_at)::int as age_s
        from public.workspace_tree_erasure_requests where workspace_id = ${id}`;
    });
    expect(out).toHaveLength(1);
    expect(out[0].age_s).toBe(2 * 86_400);
  });

  test("host_key CHECK refuses a non-roster-shaped key", async () => {
    const id = randomUUID();
    await expect(
      asService(async (t) => {
        await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
        await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'hetzner-1')`;
      }),
    ).rejects.toBeDefined();
  });

  test("list_open omits a request once THIS host's done row exists, keeps it for the other host", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-1')`;
      const a = await t`select workspace_id from public.list_workspace_tree_erasure_open('web-1', 100) where workspace_id = ${id}`;
      const b = await t`select workspace_id from public.list_workspace_tree_erasure_open('web-2', 100) where workspace_id = ${id}`;
      return { a: a.length, b: b.length };
    });
    expect(out).toEqual({ a: 0, b: 1 });
  });

  test("finalize: empty roster finalizes nothing; partial roster nothing; full roster deletes request + done rows and counts", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-1')`;
      const [empty] = await t<{ finalized: number }[]>`select finalized from public.finalize_workspace_tree_erasure(array[]::text[])`;
      const [partial] = await t<{ finalized: number }[]>`select finalized from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-2')`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-9')`;
      const [full] = await t<{ finalized: number; mismatch_host_keys: string[] }[]>`
        select finalized, mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`;
      await t`reset role`;
      const [left] = await t<{ r: number; d: number }[]>`select
        (select count(*)::int from public.workspace_tree_erasure_requests where workspace_id = ${id}) as r,
        (select count(*)::int from public.workspace_tree_erasure_done where workspace_id = ${id}) as d`;
      return { empty: empty.finalized, partial: partial.finalized, full, left };
    });
    expect(out.empty).toBe(0);
    expect(out.partial).toBe(0);
    expect(out.full.finalized).toBeGreaterThanOrEqual(1);
    expect(out.full.mismatch_host_keys).toContain("web-9");
    expect(out.left).toEqual({ r: 0, d: 0 });
  });

  test("owner_gone is FALSE while auth.users / public.users hold the id, even with a request row", async () => {
    const id = randomUUID();
    const out = await rolledBackRaw(sql, async (t) => {
      await t`insert into auth.users (id, email) values (${id}, ${`wtel-${id.slice(0, 8)}@example.test`})`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      const [r] = await t<{ g: boolean }[]>`select public.workspace_tree_erasure_owner_gone(${id}::uuid) as g`;
      return r.g;
    });
    expect(out).toBe(false);
  });

  test("owner_gone is TRUE for a request row with no user rows (no membership needed)", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      const [r] = await t<{ g: boolean }[]>`select public.workspace_tree_erasure_owner_gone(${id}::uuid) as g`;
      return r.g;
    });
    expect(out).toBe(true);
  });
});
