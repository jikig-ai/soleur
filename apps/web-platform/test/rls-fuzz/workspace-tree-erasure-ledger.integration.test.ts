import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterAll, beforeAll, describe, expect, test } from "vitest";
import type postgres from "postgres";
import { attackAsAnon, connect, rolledBackRaw, withTransientRetry } from "./harness-fixture";

// Live-database cases for 195_workspace_tree_erasure_ledger (#13364) and 196_workspace_tree_erasure_retained_and_paging
// (PR #13387 review: retained rows, owner-gone + keyset list_open, owner-gone-first ages, D4 finalize refusal; fix round 2:
// a member present now is never owner-gone (R2-1), host liveness outlives finalize (R2-2), ages in two windows; fix round 3:
// the host heartbeat (R3-1), the invitation revoke and the finalize retain step (R3-5 a/b)), and
// 197_workspace_tree_erasure_hosts_and_late_members (fix round 4: the round-2/3 schema moved out of the applied 196; the
// revoke + member read in one call (R4-2), finalize's retained count and retained-aware mismatch (R4-4/R4-5), mark_done no
// longer writes the hosts table (R4-6), and the 197 down refusal (R4-11)). Gated like the rest of the harness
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
  `select * from public.list_workspace_tree_erasure_open('web-1', 5, now(), '${ANY_ID}'::uuid)`,
  `select public.record_workspace_tree_erasure_request('${ANY_ID}'::uuid, 'workspace_has_members')`,
  `select public.mark_workspace_tree_erasure_done('${ANY_ID}'::uuid, 'web-1')`,
  `select * from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`,
  `select public.workspace_tree_erasure_owner_gone('${ANY_ID}'::uuid)`,
  `select * from public.workspace_tree_erasure_open_ages(array['web-1'], 10)`,
  `select public.touch_workspace_tree_erasure_host('web-3')`,
  `select * from public.revoke_invitations_and_read_members('${ANY_ID}'::uuid)`,
  `select public.workspace_tree_erasure_user_rows_gone('${ANY_ID}'::uuid)`,
];

const TABLES = [
  "workspace_tree_erasure_requests",
  "workspace_tree_erasure_done",
  "workspace_tree_erasure_counts",
  "workspace_tree_erasure_hosts",
] as const;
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
  workspace_tree_erasure_hosts: [
    "select count(*) from public.workspace_tree_erasure_hosts",
    "insert into public.workspace_tree_erasure_hosts (host_key) values ('web-3')",
    "update public.workspace_tree_erasure_hosts set last_seen_at = now()",
    "delete from public.workspace_tree_erasure_hosts",
  ],
};

describe.skipIf(!ENABLED)("workspace_tree_erasure ledger (local, live database)", () => {
  beforeAll(async () => {
    sql = connect(DSN);
    await q`delete from public.workspace_tree_erasure_done`;
    await q`delete from public.workspace_tree_erasure_requests`;
    await q`delete from public.workspace_tree_erasure_hosts`;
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

  test("no role has any direct SELECT/INSERT/UPDATE/DELETE on any of the four tables", async () => {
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
      // R4-6 (mig 197): mark_done no longer writes the hosts table; web-9's ticks heartbeat it.
      await t`select public.touch_workspace_tree_erasure_host('web-9')`;
      // CTO D4 / R2-2: a host outside the roster seen < 24 h makes finalize refuse.
      const [refused] = await t<{ finalized: number; mismatch_host_keys: string[] }[]>`
        select finalized, mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`;
      await t`reset role`;
      // R2-2: liveness is read from the hosts table (finalize deletes done rows, so they are not evidence)
      await t`update public.workspace_tree_erasure_hosts set last_seen_at = now() - interval '25 hours' where host_key = 'web-9'`;
      await t`set local role service_role`;
      const [full] = await t<{ finalized: number; mismatch_host_keys: string[] }[]>`
        select finalized, mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-1','web-2'])`;
      await t`reset role`;
      const [left] = await t<{ r: number; d: number }[]>`select
        (select count(*)::int from public.workspace_tree_erasure_requests where workspace_id = ${id}) as r,
        (select count(*)::int from public.workspace_tree_erasure_done where workspace_id = ${id}) as d`;
      return { empty: empty.finalized, partial: partial.finalized, refused, full, left };
    });
    expect(out.empty).toBe(0);
    expect(out.partial).toBe(0);
    expect(out.refused.finalized).toBe(0);
    expect(out.refused.mismatch_host_keys).toContain("web-9");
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

  test("owner_gone is TRUE for a request row with no user rows and no member rows", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      const [r] = await t<{ g: boolean }[]>`select public.workspace_tree_erasure_owner_gone(${id}::uuid) as g`;
      return r.g;
    });
    expect(out).toBe(true);
  });

  // --- migration 196 (PR #13387 review) ---------------------------------------------------------------

  test("a RETAINED request is never listed, aged, finalized or counted, and is not owner-gone provenance", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid, 'workspace_has_members')`;
      const listed = await t`select 1 from public.list_workspace_tree_erasure_open('web-1', 100) where workspace_id = ${id}`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-1')`;
      const [fin] = await t<{ finalized: number }[]>`select finalized from public.finalize_workspace_tree_erasure(array['web-1'])`;
      await t`reset role`;
      const [left] = await t<{ n: number; ages: number }[]>`select
        (select count(*)::int from public.workspace_tree_erasure_requests where workspace_id = ${id}) as n,
        (select count(*)::int from public.workspace_tree_erasure_requests where retained_reason is null) as ages`;
      await t`set local role service_role`;
      const ages = await t<{ age_seconds: number }[]>`select age_seconds from public.workspace_tree_erasure_open_ages(array['web-1'], 100)`;
      return { listed: listed.length, finalized: fin.finalized, left: left.n, nonRetained: left.ages, ages: ages.length };
    });
    expect(out.listed).toBe(0);
    expect(out.left).toBe(1); // finalize kept it
    expect(out.ages).toBe(out.nonRetained); // ages sees only non-retained rows
  });

  test("record upserts retained_reason (latest attempt wins) and keeps the first requested_at", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid, 'workspace_has_members')`;
      await t`reset role`;
      await t`update public.workspace_tree_erasure_requests set requested_at = now() - interval '3 days' where workspace_id = ${id}`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`reset role`;
      return t<{ r: string | null; age_s: number }[]>`select retained_reason as r, extract(epoch from now() - requested_at)::int as age_s
        from public.workspace_tree_erasure_requests where workspace_id = ${id}`;
    });
    expect(out).toEqual([{ r: null, age_s: 3 * 86_400 }]);
  });

  test("a retained_reason outside the closed set is refused by the CHECK", async () => {
    await expect(
      asService((t) => t`select public.record_workspace_tree_erasure_request(${randomUUID()}::uuid, 'other')`),
    ).rejects.toMatchObject({ code: "23514" });
  });

  test("list_open omits a request whose user rows still exist (owner not gone)", async () => {
    const id = randomUUID();
    const n = await rolledBackRaw(sql, async (t) => {
      await t`insert into auth.users (id, email) values (${id}, ${`wtel-${id.slice(0, 8)}@example.test`})`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      const rows = await t`select 1 from public.list_workspace_tree_erasure_open('web-1', 100) where workspace_id = ${id}`;
      return rows.length;
    });
    expect(n).toBe(0);
  });

  test("list_open pages by the (requested_at, workspace_id) keyset and refuses a half cursor", async () => {
    const ids = [randomUUID(), randomUUID(), randomUUID()].sort();
    const out = await asService(async (t) => {
      for (const id of ids) await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`reset role`;
      await t`update public.workspace_tree_erasure_requests set requested_at = '2001-01-01T00:00:00Z' where workspace_id in ${t(ids)}`;
      await t`set local role service_role`;
      const p1 = await t<{ workspace_id: string; requested_at: Date }[]>`
        select workspace_id, requested_at from public.list_workspace_tree_erasure_open('web-1', 2)`;
      const last = p1[p1.length - 1];
      const p2 = await t<{ workspace_id: string }[]>`
        select workspace_id from public.list_workspace_tree_erasure_open('web-1', 2, ${last.requested_at}, ${last.workspace_id}::uuid)`;
      return { p1: p1.map((r) => r.workspace_id), p2: p2.map((r) => r.workspace_id) };
    });
    expect(out.p1).toEqual(ids.slice(0, 2));
    expect(out.p2[0]).toBe(ids[2]);
    await expect(
      asService((t) => t`select * from public.list_workspace_tree_erasure_open('web-1', 2, now(), null)`),
    ).rejects.toBeDefined();
  });

  test("open_ages lists owner-gone requests FIRST", async () => {
    const live = randomUUID();
    const gone = randomUUID();
    const out = await rolledBackRaw(sql, async (t) => {
      await t`insert into auth.users (id, email) values (${live}, ${`wtel-${live.slice(0, 8)}@example.test`})`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${live}::uuid)`;
      await t`select public.record_workspace_tree_erasure_request(${gone}::uuid)`;
      await t`reset role`;
      // the live owner's request is the OLDEST, so plain oldest-first would put it first
      await t`update public.workspace_tree_erasure_requests set requested_at = '2000-01-01T00:00:00Z' where workspace_id = ${live}`;
      await t`set local role service_role`;
      return t<{ owner_gone: boolean }[]>`select owner_gone from public.workspace_tree_erasure_open_ages(array['web-1'], 100)`;
    });
    const firstLive = out.findIndex((r) => !r.owner_gone);
    expect(firstLive).toBeGreaterThan(-1);
    expect(out.slice(0, firstLive).every((r) => r.owner_gone)).toBe(true);
    expect(out.slice(firstLive).every((r) => !r.owner_gone)).toBe(true);
  });
  // --- fix round 2 (R2-1, R2-2, split age windows) -----------------------------------------------------

  /** A workspace whose owner is gone (no user rows), owned in organizations by a live member-to-be. */
  const goneWorkspaceWithLiveUser = async (t: Txn): Promise<{ ws: string; member: string }> => {
    const ws = randomUUID();
    const member = randomUUID();
    const org = randomUUID();
    await t`insert into auth.users (id, email) values (${member}, ${`wtel-${member.slice(0, 8)}@example.test`})`;
    await t`insert into public.organizations (id, owner_user_id) values (${org}, ${member})`;
    await t`insert into public.workspaces (id, organization_id) values (${ws}, ${org})`;
    return { ws, member };
  };

  test("R2-1: a member who joins after the deletion's membership read flips owner_gone, list_open and open_ages to NOT gone", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const { ws, member } = await goneWorkspaceWithLiveUser(t);
      const probe = async () => {
        await t`set local role service_role`;
        const [g] = await t<{ g: boolean }[]>`select public.workspace_tree_erasure_owner_gone(${ws}::uuid) as g`;
        const listed = await t`select 1 from public.list_workspace_tree_erasure_open('web-3', 100) where workspace_id = ${ws}`;
        const ages = await t<{ owner_gone: boolean }[]>`select owner_gone from public.workspace_tree_erasure_open_ages(array['web-3'], 100)`;
        await t`reset role`;
        return { gone: g.g, listed: listed.length, agesGone: ages.filter((a) => a.owner_gone).length };
      };
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${ws}::uuid)`; // solo at the read: NOT retained
      await t`reset role`;
      const before = await probe();
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${ws}, ${member}, 'member')`;
      const after = await probe();
      return { before, after };
    });
    expect(out.before).toMatchObject({ gone: true, listed: 1 });
    expect(out.before.agesGone).toBeGreaterThanOrEqual(1);
    expect(out.after).toEqual({ gone: false, listed: 0, agesGone: out.before.agesGone - 1 });
  });

  test("R2-2: the outside host finalizes first (deleting its own done rows), then the stale inside host's finalize is refused", async () => {
    const [first, second] = [randomUUID(), randomUUID()];
    const out = await asService(async (t) => {
      // web-4 is live with the new roster (web-3, web-4); web-3 still runs the stale roster (web-3). Both tick (R3-1),
      // and the heartbeat is the only host write (R4-6: mark_done writes no hosts row).
      await t`select public.touch_workspace_tree_erasure_host('web-3')`;
      await t`select public.touch_workspace_tree_erasure_host('web-4')`;
      await t`select public.record_workspace_tree_erasure_request(${first}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${first}::uuid, 'web-3')`;
      await t`select public.mark_workspace_tree_erasure_done(${first}::uuid, 'web-4')`;
      const [outside] = await t<{ finalized: number }[]>`select finalized from public.finalize_workspace_tree_erasure(array['web-3','web-4'])`;
      await t`select public.record_workspace_tree_erasure_request(${second}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${second}::uuid, 'web-3')`;
      const [inside] = await t<{ finalized: number; mismatch_host_keys: string[] }[]>`
        select finalized, mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-3'])`;
      await t`reset role`;
      const [left] = await t<{ doneOutside: number; secondKept: number; hostRows: number }[]>`select
        (select count(*)::int from public.workspace_tree_erasure_done where host_key = 'web-4') as "doneOutside",
        (select count(*)::int from public.workspace_tree_erasure_requests where workspace_id = ${second}) as "secondKept",
        (select count(*)::int from public.workspace_tree_erasure_hosts where host_key in ('web-3', 'web-4')) as "hostRows"`;
      return { outside: outside.finalized, inside, left };
    });
    expect(out.outside).toBeGreaterThanOrEqual(1);
    // web-4's done rows are gone (finalize deleted them): only the hosts table still proves web-4 is live
    expect(out.left.doneOutside).toBe(0);
    expect(out.inside.finalized).toBe(0);
    expect(out.inside.mismatch_host_keys).toEqual(["web-4"]);
    expect(out.left.secondKept).toBe(1);
    expect(out.left.hostRows).toBe(2);
  });

  test("R4-6: mark_done writes NO hosts row (the heartbeat is the one host write); touch does (positive control)", async () => {
    const out = await asService(async (t) => {
      await t`select public.mark_workspace_tree_erasure_done(${randomUUID()}::uuid, 'web-5')`;
      await t`reset role`;
      const [afterDone] = await t<{ n: number }[]>`select count(*)::int as n from public.workspace_tree_erasure_hosts where host_key = 'web-5'`;
      await t`set local role service_role`;
      await t`select public.touch_workspace_tree_erasure_host('web-5')`;
      await t`reset role`;
      const [afterTouch] = await t<{ n: number }[]>`select count(*)::int as n from public.workspace_tree_erasure_hosts where host_key = 'web-5'`;
      return { afterDone: afterDone.n, afterTouch: afterTouch.n };
    });
    expect(out).toEqual({ afterDone: 0, afterTouch: 1 });
  });

  test("open_ages reads owner-gone and owner-present rows in separate windows (a gone backlog cannot hide a stale owner)", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const live = randomUUID();
      await t`insert into auth.users (id, email) values (${live}, ${`wtel-${live.slice(0, 8)}@example.test`})`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${live}::uuid)`;
      for (let i = 0; i < 3; i++) await t`select public.record_workspace_tree_erasure_request(${randomUUID()}::uuid)`;
      await t`reset role`;
      await t`update public.workspace_tree_erasure_requests set requested_at = now() - interval '30 days' where workspace_id = ${live}`;
      await t`set local role service_role`;
      // limit 2: plain gone-first ordering would return 2 gone rows and never the live owner's 30-day request
      return t<{ owner_gone: boolean; age_seconds: number }[]>`select owner_gone, age_seconds from public.workspace_tree_erasure_open_ages(array['web-3'], 2)`;
    });
    expect(out.filter((r) => r.owner_gone)).toHaveLength(2);
    expect(out.filter((r) => !r.owner_gone).map((r) => Number(r.age_seconds) >= 30 * 86_400)).toContain(true);
    expect(out.findIndex((r) => !r.owner_gone)).toBe(2); // owner-gone listed first
  });
  // --- fix round 3 (R3-1 heartbeat, R3-5 a invitation revoke, R3-5 b finalize retains a late joiner) -----------

  test("R3-1: an outside host seen ONLY through its heartbeat makes a stale-roster finalize return 0", async () => {
    const id = randomUUID();
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${id}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${id}::uuid, 'web-3')`;
      // web-7 has reaped nothing (no done row anywhere): it only runs ticks
      await t`select public.touch_workspace_tree_erasure_host('web-7')`;
      const [refused] = await t<{ finalized: number; mismatch_host_keys: string[] }[]>`
        select finalized, mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-3'])`;
      await t`reset role`;
      const [doneOutside] = await t<{ n: number }[]>`select count(*)::int as n from public.workspace_tree_erasure_done where host_key = 'web-7'`;
      // the guard window stays 24 h: once the heartbeat is older, the same finalize goes through
      await t`update public.workspace_tree_erasure_hosts set last_seen_at = now() - interval '25 hours' where host_key = 'web-7'`;
      await t`set local role service_role`;
      const [after] = await t<{ finalized: number }[]>`select finalized from public.finalize_workspace_tree_erasure(array['web-3'])`;
      return { refused, doneOutside: doneOutside.n, after: after.finalized };
    });
    expect(out.doneOutside).toBe(0);
    expect(out.refused.finalized).toBe(0);
    expect(out.refused.mismatch_host_keys).toEqual(["web-7"]);
    expect(out.after).toBeGreaterThanOrEqual(1);
  });

  test("R3-1: the heartbeat inserts a missing row and refreshes an existing one only when it is older than 1 hour", async () => {
    const out = await asService(async (t) => {
      await t`select public.touch_workspace_tree_erasure_host('web-8')`;
      await t`reset role`;
      const [inserted] = await t<{ n: number }[]>`select count(*)::int as n from public.workspace_tree_erasure_hosts
        where host_key = 'web-8' and last_seen_at > now() - interval '1 minute'`;
      await t`update public.workspace_tree_erasure_hosts set last_seen_at = now() - interval '30 minutes' where host_key = 'web-8'`;
      await t`set local role service_role`;
      await t`select public.touch_workspace_tree_erasure_host('web-8')`;
      await t`reset role`;
      const [kept] = await t<{ age_s: number }[]>`select extract(epoch from now() - last_seen_at)::int as age_s
        from public.workspace_tree_erasure_hosts where host_key = 'web-8'`;
      await t`update public.workspace_tree_erasure_hosts set last_seen_at = now() - interval '2 hours' where host_key = 'web-8'`;
      await t`set local role service_role`;
      await t`select public.touch_workspace_tree_erasure_host('web-8')`;
      await t`reset role`;
      const [refreshed] = await t<{ age_s: number }[]>`select extract(epoch from now() - last_seen_at)::int as age_s
        from public.workspace_tree_erasure_hosts where host_key = 'web-8'`;
      return { inserted: inserted.n, kept: kept.age_s, refreshed: refreshed.age_s };
    });
    expect(out.inserted).toBe(1);
    expect(out.kept).toBe(30 * 60); // within the hour: no write
    expect(out.refreshed).toBe(0);
    await expect(asService((t) => t`select public.touch_workspace_tree_erasure_host('hetzner-1')`)).rejects.toBeDefined();
  });

  test("R3-5 (a) + R4-2: one call revokes PENDING invitations only, then reads the members; an accept after it is refused", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const { ws, member } = await goneWorkspaceWithLiveUser(t);
      const email = `wtel-${member.slice(0, 8)}@example.test`;
      const ins = (extra: string) =>
        t.unsafe(
          `insert into public.workspace_invitations (workspace_id, invitee_email, token_hash, role, expires_at${extra ? `, ${extra}` : ""})
           values ($1, $2, $3, 'member', now() + interval '7 days'${extra ? ", now()" : ""}) returning id`,
          [ws, email, randomUUID()],
        ) as Promise<{ id: string }[]>;
      const [pending] = await ins("");
      const [declined] = await ins("declined_at");
      await t`set local role service_role`;
      const [r] = await t<{ revoked: number; member_user_ids: string[] }[]>`select * from public.revoke_invitations_and_read_members(${ws}::uuid)`;
      const [again] = await t<{ revoked: number; member_user_ids: string[] }[]>`select * from public.revoke_invitations_and_read_members(${ws}::uuid)`;
      const [accept] = await t<{ r: { ok: boolean; reason?: string } }[]>`select public.accept_workspace_invitation(${pending.id}::uuid, ${member}::uuid) as r`;
      await t`reset role`;
      // the member read is the call's second statement: a member row present is returned (directly added here)
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${ws}, ${member}, 'member')`;
      await t`set local role service_role`;
      const [withMember] = await t<{ revoked: number; member_user_ids: string[] }[]>`select * from public.revoke_invitations_and_read_members(${ws}::uuid)`;
      await t`reset role`;
      await t`delete from public.workspace_members where workspace_id = ${ws}`;
      const rows = await t<{ id: string; revoked: boolean; revoked_by: string | null }[]>`
        select id, revoked_at is not null as revoked, revoked_by from public.workspace_invitations where workspace_id = ${ws}`;
      const [members] = await t<{ n: number }[]>`select count(*)::int as n from public.workspace_members where workspace_id = ${ws}`;
      return { r, again, withMember, member, accept: accept.r, rows, members: members.n, pending: pending.id, declined: declined.id };
    });
    expect(out.r).toEqual({ revoked: 1, member_user_ids: [] });
    expect(out.again).toEqual({ revoked: 0, member_user_ids: [] }); // idempotent
    expect(out.withMember).toEqual({ revoked: 0, member_user_ids: [out.member] });
    expect(out.accept).toMatchObject({ ok: false, reason: "revoked" });
    expect(out.members).toBe(0);
    const byId = new Map(out.rows.map((r) => [r.id, r]));
    expect(byId.get(out.pending)).toMatchObject({ revoked: true, revoked_by: null });
    expect(byId.get(out.declined)).toMatchObject({ revoked: false });
  });

  test("R3-5 (b): finalize marks RETAINED a non-retained request whose owner is gone while a member row exists", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const { ws, member } = await goneWorkspaceWithLiveUser(t);
      const solo = randomUUID(); // owner gone, no member: stays open
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${ws}::uuid)`; // solo at account-delete's read
      await t`select public.record_workspace_tree_erasure_request(${solo}::uuid)`;
      await t`reset role`;
      // R4-11: a requested_at no other row has, so the age assertions below are about THIS workspace only
      await t`update public.workspace_tree_erasure_requests set requested_at = '1990-01-01T00:00:00Z' where workspace_id = ${ws}`;
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${ws}, ${member}, 'member')`; // a late joiner
      await t`set local role service_role`;
      const OLD = 30 * 365 * 86_400; // older than any other request's age
      const agesBefore = await t<{ owner_gone: boolean; age_seconds: number }[]>`select owner_gone, age_seconds from public.workspace_tree_erasure_open_ages(array['web-3'], 100)`;
      const [fin] = await t<{ finalized: number; retained: number }[]>`select finalized, retained from public.finalize_workspace_tree_erasure(array['web-3'])`;
      const listed = await t<{ workspace_id: string }[]>`select workspace_id from public.list_workspace_tree_erasure_open('web-3', 100) where workspace_id in (${ws}, ${solo})`;
      await t`reset role`;
      const rows = await t<{ workspace_id: string; retained_reason: string | null }[]>`
        select workspace_id, retained_reason from public.workspace_tree_erasure_requests where workspace_id in (${ws}, ${solo})`;
      await t`set local role service_role`;
      const ages = await t<{ owner_gone: boolean; age_seconds: number }[]>`select owner_gone, age_seconds from public.workspace_tree_erasure_open_ages(array['web-3'], 100)`;
      await t`reset role`;
      const mine = (rows: { owner_gone: boolean; age_seconds: number }[]) => rows.filter((a) => Number(a.age_seconds) >= OLD);
      return { ws, solo, listed: listed.map((l) => l.workspace_id), rows, fin, mineBefore: mine(agesBefore), mineAfter: mine(ages) };
    });
    const byId = new Map(out.rows.map((r) => [r.workspace_id, r.retained_reason]));
    expect(byId.get(out.ws)).toBe("workspace_has_members");
    expect(byId.get(out.solo)).toBeNull();
    expect(out.listed).toEqual([out.solo]);
    // R4-5: finalize reports the retain it made
    expect(out.fin.retained).toBeGreaterThanOrEqual(1);
    // positive control: before finalize, THIS request sat in the owner-present window (a request-stale-owner) ...
    expect(out.mineBefore).toEqual([{ owner_gone: false, age_seconds: expect.anything() }]);
    // ... and after it, it is in no window at all
    expect(out.mineAfter).toEqual([]);
  });

  // --- fix round 4 (R4-4 retained-aware mismatch, R4-11 the 197 down refusal) ---------------------------------

  test("R4-4: an outside host's done row for a RETAINED request is not a roster mismatch; a non-retained one is", async () => {
    const [kept, open] = [randomUUID(), randomUUID()];
    const out = await asService(async (t) => {
      await t`select public.record_workspace_tree_erasure_request(${kept}::uuid, 'workspace_has_members')`;
      await t`select public.mark_workspace_tree_erasure_done(${kept}::uuid, 'web-6')`;
      const [retainedOnly] = await t<{ mismatch_host_keys: string[] }[]>`
        select mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-3'])`;
      await t`select public.record_workspace_tree_erasure_request(${open}::uuid)`;
      await t`select public.mark_workspace_tree_erasure_done(${open}::uuid, 'web-6')`;
      const [withOpen] = await t<{ mismatch_host_keys: string[] }[]>`
        select mismatch_host_keys from public.finalize_workspace_tree_erasure(array['web-3'])`;
      return { retainedOnly: retainedOnly.mismatch_host_keys, withOpen: withOpen.mismatch_host_keys };
    });
    expect(out.retainedOnly).not.toContain("web-6");
    expect(out.withOpen).toContain("web-6");
  });

  const DOWN_197 = readFileSync(
    resolve(__dirname, "../../supabase/migrations/197_workspace_tree_erasure_hosts_and_late_members.down.sql"),
    "utf8",
  );
  const DOWN_197_GUARD = DOWN_197.match(/^DO \$\$[\s\S]*?^END \$\$;/m)?.[0] ?? "";

  /** Run the 197 down's guard in a savepoint: null when it passes, else the refusal message. */
  const runDownGuard = async (t: Txn): Promise<string | null> => {
    await t`savepoint g`;
    const refused = await t.unsafe(DOWN_197_GUARD).then(
      () => null,
      (e: { message?: string }) => String(e.message),
    );
    await t`rollback to savepoint g`;
    return refused;
  };

  test("R4-11, R5-8: the 197 down's guard (executed) refuses only while a NON-retained request has a co-member", async (ctx) => {
    expect(DOWN_197_GUARD).toMatch(/197 down refused/);
    const out = await rolledBackRaw(sql, async (t) => {
      // R5-8 precondition, inside the transaction: no OTHER non-retained request with a co-member exists. Such a row
      // would make the guard refuse for its own reason, so every arm below would read nothing about this setup.
      const [residue] = await t<{ n: number }[]>`
        select count(*)::int as n from public.workspace_tree_erasure_requests r
         where r.retained_reason is null
           and exists (select 1 from public.workspace_members m where m.workspace_id = r.workspace_id and m.user_id <> r.workspace_id)`;
      if (residue.n > 0) return { residue: residue.n };
      const { ws, member } = await goneWorkspaceWithLiveUser(t);
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${ws}::uuid)`;
      await t`reset role`;
      // a non-retained request with NO member row: owner-gone under 196 too, nothing for a host to wrongly reap
      const noMember = await runDownGuard(t);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${ws}, ${member}, 'member')`;
      const coMember = await runDownGuard(t);
      // the same state, the request retained (what finalize does) -> the guard passes
      await t`update public.workspace_tree_erasure_requests set retained_reason = 'workspace_has_members' where workspace_id = ${ws}`;
      const retained = await runDownGuard(t);
      // the owner's OWN member row only (handle_new_user: workspace id = user id, the owner row) is not a co-member
      const owner = randomUUID();
      await t`insert into auth.users (id, email) values (${owner}, ${`wtel-${owner.slice(0, 8)}@example.test`})`;
      const ownRows = await t<{ user_id: string }[]>`select user_id from public.workspace_members where workspace_id = ${owner}`;
      await t`set local role service_role`;
      await t`select public.record_workspace_tree_erasure_request(${owner}::uuid)`;
      await t`reset role`;
      const ownerRowOnly = await runDownGuard(t);
      return { residue: 0, noMember, coMember, retained, ownRows: ownRows.map((r) => r.user_id), owner, ownerRowOnly };
    });
    if (out.residue > 0) {
      ctx.skip(
        `R5-8: ${out.residue} other non-retained workspace_tree_erasure_requests row(s) with a co-member already exist in this database (residue); the guard would refuse for them, so this case cannot assert anything`,
      );
    }
    expect(out.noMember).toBeNull();
    expect(out.coMember).toMatch(/^197 down refused: a non-retained workspace_tree_erasure_requests row has a co-member/);
    expect(out.retained).toBeNull();
    expect(out.ownRows).toEqual([out.owner]); // non-vacuity: the owner's own row is there, and only it
    expect(out.ownerRowOnly).toBeNull();
  });
});
