import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
import { afterAll, beforeAll, describe, expect, test } from "vitest";
import type postgres from "postgres";
import { topLevelTxControl } from "../helpers/sql-lex";
import { attackAsAnon, connect, rolledBackRaw } from "./harness-fixture";
import { rethrowIfTransient } from "./verdict";

// Live-database integration & RLS-fuzz cases for migration 202_credential_broker_b1_b11_stores.sql
// (#11637 PR-3c, PA-43, AC-C1, AC-L10). Covers deny-all RLS, service_role SELECT-only DSAR surface,
// atomic B-1 admission RPC (including 0-member vacuous-truth & non-member requester guards),
// Code du travail L.1471-1 3-step retention sweep (leave, rejoin, workspace de-list, replica-mode),
// Art. 17 erase_credential_broker_b1_b11_user + ON DELETE CASCADE, and the 202 down guard. Migration 216 (#13946): an
// unlisted workspace is answered without a scan of its members, the personnel list or the notices (scan counters, two controls).
// Synthetic fixtures only (cq-test-fixtures-synthesized-only): random UUIDs, *.example.test emails.

const ENABLED = process.env.RLS_FUZZ_LOCAL === "1";
const DSN = process.env.RLS_FUZZ_DATABASE_URL ?? "postgres://postgres:postgres@127.0.0.1:54322/postgres";

type Txn = postgres.TransactionSql<{}>;

let sql: postgres.Sql<{}>;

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

/** Create a synthetic auth.users + public.users + solo workspace (handle_new_user provisions public.users/org/ws/member). */
async function seedUser(t: Txn): Promise<{ userId: string; workspaceId: string }> {
  const userId = randomUUID();
  const email = `cb-b1-${userId.slice(0, 8)}@example.test`;
  await t`insert into auth.users (id, email) values (${userId}, ${email})`;
  // Ensure public.users & solo workspace exist if handle_new_user created them; query workspace id.
  const wsRows = await t<{ id: string }[]>`select id from public.workspaces where id = ${userId}`;
  if (wsRows.length === 0) {
    const orgId = randomUUID();
    await t`insert into public.organizations (id, owner_user_id) values (${orgId}, ${userId}) on conflict do nothing`;
    await t`insert into public.workspaces (id, organization_id) values (${userId}, ${orgId}) on conflict do nothing`;
    await t`insert into public.workspace_members (workspace_id, user_id, role) values (${userId}, ${userId}, 'owner') on conflict do nothing`;
  }
  return { userId, workspaceId: userId };
}

/** Create a standalone workspace owned by ownerUserId with ZERO initial rows in workspace_members. */
async function seedEmptyWorkspace(t: Txn, ownerUserId: string): Promise<string> {
  const orgId = randomUUID();
  const wsId = randomUUID();
  await t`insert into public.organizations (id, owner_user_id) values (${orgId}, ${ownerUserId})`;
  await t`insert into public.workspaces (id, organization_id) values (${wsId}, ${orgId})`;
  return wsId;
}

const ANY_ID = randomUUID();
const ANY_WS = randomUUID();

const TABLES = [
  "credential_broker_b1_workspaces",
  "credential_broker_b1_personnel",
  "credential_broker_b11_notices",
] as const;

const TABLE_DML: Record<(typeof TABLES)[number], string[]> = {
  credential_broker_b1_workspaces: [
    "select count(*) from public.credential_broker_b1_workspaces",
    `insert into public.credential_broker_b1_workspaces (workspace_id, allowed_repositories) values ('${ANY_WS}', array['jikigai/soleur'])`,
    "update public.credential_broker_b1_workspaces set added_at = now()",
    "delete from public.credential_broker_b1_workspaces",
  ],
  credential_broker_b1_personnel: [
    "select count(*) from public.credential_broker_b1_personnel",
    `insert into public.credential_broker_b1_personnel (user_id) values ('${ANY_ID}')`,
    "update public.credential_broker_b1_personnel set added_at = now()",
    "delete from public.credential_broker_b1_personnel",
  ],
  credential_broker_b11_notices: [
    "select count(*) from public.credential_broker_b11_notices",
    `insert into public.credential_broker_b11_notices (user_id, workspace_id, notice_version) values ('${ANY_ID}', '${ANY_WS}', 'b11-v1')`,
    "update public.credential_broker_b11_notices set notice_version = 'b11-v1'",
    "delete from public.credential_broker_b11_notices",
  ],
};

const RPC_CALLS = [
  `select public.check_credential_broker_b1_admission('${ANY_WS}'::uuid, '${ANY_ID}'::uuid, array['jikigai/soleur']::text[], 'b11-v1')`,
  `select public.upsert_credential_broker_b1_workspace('${ANY_WS}'::uuid, array['jikigai/soleur']::text[])`,
  `select public.remove_credential_broker_b1_workspace('${ANY_WS}'::uuid)`,
  `select public.add_credential_broker_b1_personnel('${ANY_ID}'::uuid)`,
  `select public.remove_credential_broker_b1_personnel('${ANY_ID}'::uuid)`,
  `select public.record_credential_broker_b11_notice('${ANY_ID}'::uuid, '${ANY_WS}'::uuid, 'b11-v1')`,
  `select public.erase_credential_broker_b1_b11_user('${ANY_ID}'::uuid)`,
  `select public.purge_credential_broker_b11_notices()`,
];

const DOWN_202 = readFileSync(
  resolve(__dirname, "../../supabase/migrations/202_credential_broker_b1_b11_stores.down.sql"),
  "utf8",
);
const DOWN_202_GUARD = DOWN_202.match(/^DO \$\$[\s\S]*?LOCK TABLE[\s\S]*?^END \$\$;/m)?.[0] ?? "";

const DOWN_216 = readFileSync(
  resolve(__dirname, "../../supabase/migrations/216_credential_broker_b1_admission_list_first.down.sql"),
  "utf8",
);
const B1_CHECK = "public.check_credential_broker_b1_admission(uuid,uuid,text[],text)";
const verifySql = (name: string): string => readFileSync(resolve(__dirname, `../../supabase/verify/${name}.sql`), "utf8");

type Scans = { list: number; members: number; personnel: number; notices: number };

/** Scans of the four tables so far. The view shows this backend's own counts at once; it can still hold counts of an earlier
 *  transaction, so only the difference of two reads means something. */
async function scans(t: Txn): Promise<Scans> {
  const [row] = await t<Scans[]>`
    with c as (
      select relname, (coalesce(seq_scan, 0) + coalesce(idx_scan, 0))::int as n
        from pg_stat_xact_user_tables where schemaname = 'public'
    )
    select (select n from c where relname = 'credential_broker_b1_workspaces') as list,
           (select n from c where relname = 'workspace_members') as members,
           (select n from c where relname = 'credential_broker_b1_personnel') as personnel,
           (select n from c where relname = 'credential_broker_b11_notices') as notices`;
  return row;
}

/** Puts another user's workspace on the list, so that a check which forgets to compare the workspace id finds a row. */
async function listAnother(t: Txn, workspaceId: string): Promise<void> {
  await t`select public.upsert_credential_broker_b1_workspace(${workspaceId}::uuid, array['jikigai/soleur']::text[])`;
}

/** The answer of one admission call, and the scans that this one call made. */
async function measureAdmission(t: Txn, workspaceId: string, userId: string): Promise<{ answer: unknown; read: Scans }> {
  const a = await scans(t);
  const [res] = await t<{ r: unknown }[]>`
    select public.check_credential_broker_b1_admission(${workspaceId}::uuid, ${userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
  const b = await scans(t);
  return {
    answer: res.r,
    read: { list: b.list - a.list, members: b.members - a.members, personnel: b.personnel - a.personnel, notices: b.notices - a.notices },
  };
}

const memberCount = async (t: Txn, workspaceId: string): Promise<number> =>
  (await t<{ n: number }[]>`select count(*)::int as n from public.workspace_members where workspace_id = ${workspaceId}`)[0].n;

describe.skipIf(!ENABLED)("credential_broker B-1 & B-11 stores (local, live database)", () => {
  beforeAll(async () => {
    sql = connect(DSN);
  });
  afterAll(async () => {
    if (sql) await sql.end({ timeout: 5 });
  });

  test("anon and authenticated are denied (42501) on all 3 tables for SELECT/INSERT/UPDATE/DELETE", async () => {
    for (const role of ["anon", "authenticated"] as const) {
      for (const table of TABLES) {
        for (const stmt of TABLE_DML[table]) {
          await expect(as[role]((t) => t.unsafe(stmt)), `${role}: ${stmt}`).rejects.toMatchObject({ code: "42501" });
        }
      }
    }
  });

  test("anon and authenticated are denied (42501) on all 8 RPCs; service_role can invoke non-FK RPCs", async () => {
    for (const stmt of RPC_CALLS) {
      await expect(as.anon((t) => t.unsafe(stmt)), `anon: ${stmt}`).rejects.toMatchObject({ code: "42501" });
      await expect(as.authenticated((t) => t.unsafe(stmt)), `authenticated: ${stmt}`).rejects.toMatchObject({
        code: "42501",
      });
    }
    // Positive control: service_role executes read/delete/purge RPCs without 42501.
    const out = await asService(async (t) => {
      const [adm] = await t<{ r: { admit: boolean; condition: string } }[]>`
        select public.check_credential_broker_b1_admission(${ANY_WS}::uuid, ${ANY_ID}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      const [remWs] = await t<{ r: boolean }[]>`select public.remove_credential_broker_b1_workspace(${ANY_WS}::uuid) as r`;
      const [remP] = await t<{ r: boolean }[]>`select public.remove_credential_broker_b1_personnel(${ANY_ID}::uuid) as r`;
      const [erase] = await t<{ r: { personnel_deleted: number } }[]>`select public.erase_credential_broker_b1_b11_user(${ANY_ID}::uuid) as r`;
      const [purge] = await t<{ r: string }[]>`select public.purge_credential_broker_b11_notices() as r`;
      return { adm: adm.r, remWs: remWs.r, remP: remP.r, erase: erase.r, purge: Number(purge.r) };
    });
    expect(out.adm).toEqual({ admit: false, condition: "workspace-not-listed" });
    expect(out.remWs).toBe(false);
    expect(out.remP).toBe(false);
    expect(out.erase.personnel_deleted).toBe(0);
    expect(out.purge).toBeGreaterThanOrEqual(0);
  });

  test("service_role is denied (42501) on all DML for b1_workspaces and on INSERT/UPDATE/DELETE for b1_personnel and b11_notices", async () => {
    for (const stmt of TABLE_DML.credential_broker_b1_workspaces) {
      await expect(asService((t) => t.unsafe(stmt)), `service_role: ${stmt}`).rejects.toMatchObject({ code: "42501" });
    }
    for (const stmt of TABLE_DML.credential_broker_b1_personnel.slice(1)) {
      await expect(asService((t) => t.unsafe(stmt)), `service_role: ${stmt}`).rejects.toMatchObject({ code: "42501" });
    }
    for (const stmt of TABLE_DML.credential_broker_b11_notices.slice(1)) {
      await expect(asService((t) => t.unsafe(stmt)), `service_role: ${stmt}`).rejects.toMatchObject({ code: "42501" });
    }
  });

  test("service_role SELECT succeeds on b1_personnel and b11_notices for both 0-row non-personnel and listed personnel users (DSAR positive control)", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const unlisted = await seedUser(t);
      const listed = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.add_credential_broker_b1_personnel(${listed.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${listed.userId}::uuid, ${listed.workspaceId}::uuid, 'b11-v1')`;

      const unlistedP = await t`select user_id, added_at from public.credential_broker_b1_personnel where user_id = ${unlisted.userId}`;
      const unlistedN = await t`select user_id, workspace_id, notice_version, recorded_at, member_left_at from public.credential_broker_b11_notices where user_id = ${unlisted.userId}`;
      const listedP = await t<{ user_id: string }[]>`select user_id, added_at from public.credential_broker_b1_personnel where user_id = ${listed.userId}`;
      const listedN = await t<{ user_id: string; workspace_id: string; notice_version: string; member_left_at: string | null }[]>`
        select user_id, workspace_id, notice_version, recorded_at, member_left_at from public.credential_broker_b11_notices where user_id = ${listed.userId}`;
      return {
        unlistedP: unlistedP.length,
        unlistedN: unlistedN.length,
        listedP: listedP.map((r) => r.user_id),
        listedN,
        listedId: listed.userId,
        listedWs: listed.workspaceId,
      };
    });
    expect(out.unlistedP).toBe(0);
    expect(out.unlistedN).toBe(0);
    expect(out.listedP).toEqual([out.listedId]);
    expect(out.listedN).toHaveLength(1);
    expect(out.listedN[0]).toMatchObject({
      user_id: out.listedId,
      workspace_id: out.listedWs,
      notice_version: "b11-v1",
      member_left_at: null,
    });
  });

  test("upsert_credential_broker_b1_workspace validates allowed_repositories against REPOSITORY_RE parity", async () => {
    const tooMany = Array.from({ length: 65 }, (_, i) => `jikigai/repo-${i}`);
    const invalidCases: (string | null)[][] = [
      [],
      tooMany,
      ["Jikigai/Soleur"],
      ["jikigai/."],
      ["jikigai/.."],
      ["jikigai/soleur.git"],
      ["jikigai/soleur", "jikigai/soleur"],
      ["jikigai/soleur", null],
      ["-bad/repo"],
      ["jikigai/repo/extra"],
    ];
    await rolledBackRaw(sql, async (t) => {
      const { workspaceId } = await seedUser(t);
      await t`set local role service_role`;
      for (const bad of invalidCases) {
        await t`savepoint bad_repo`;
        await expect(
          t`select public.upsert_credential_broker_b1_workspace(${workspaceId}::uuid, ${bad as string[]}::text[])`,
          JSON.stringify(bad),
        ).rejects.toMatchObject({ code: "22023" });
        await t`rollback to savepoint bad_repo`;
      }
      await t`select public.upsert_credential_broker_b1_workspace(${workspaceId}::uuid, array['jikigai/soleur', 'jikigai/repo_2.test']::text[])`;
      await t`reset role`;
      const [row] = await t<{ allowed_repositories: string[] }[]>`
        select allowed_repositories from public.credential_broker_b1_workspaces where workspace_id = ${workspaceId}`;
      expect(row.allowed_repositories).toEqual(["jikigai/soleur", "jikigai/repo_2.test"]);
    });
  });

  test("record_credential_broker_b11_notice rejects invalid notice_version and non-members, and upserts active members", async () => {
    await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      const outsider = await seedUser(t);
      await t`set local role service_role`;

      await t`savepoint bad_ver`;
      await expect(
        t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'v1-bad')`,
      ).rejects.toMatchObject({ code: "22023" });
      await t`rollback to savepoint bad_ver`;

      await t`savepoint non_member`;
      await expect(
        t`select public.record_credential_broker_b11_notice(${outsider.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`,
      ).rejects.toMatchObject({ code: "42501" });
      await t`rollback to savepoint non_member`;

      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v2.1')`;
      const [row] = await t<{ notice_version: string; member_left_at: string | null }[]>`
        select notice_version, member_left_at from public.credential_broker_b11_notices
         where user_id = ${owner.userId} and workspace_id = ${owner.workspaceId}`;
      expect(row).toEqual({ notice_version: "b11-v2.1", member_left_at: null });
    });
  });

  test("check_credential_broker_b1_admission returns workspace-not-listed for unlisted or NULL workspace", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const { userId, workspaceId } = await seedUser(t);
      await t`set local role service_role`;
      const [unlisted] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${workspaceId}::uuid, ${userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      const [nullWs] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(null::uuid, ${userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      return { unlisted: unlisted.r, nullWs: nullWs.r };
    });
    expect(out.unlisted).toEqual({ admit: false, condition: "workspace-not-listed" });
    expect(out.nullWs).toEqual({ admit: false, condition: "workspace-not-listed" });
  });

  test("check_credential_broker_b1_admission returns no-members on 0-member workspace (no vacuous truth) and non-member requester", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      const outsider = await seedUser(t);
      const emptyWs = await seedEmptyWorkspace(t, owner.userId);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${emptyWs}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${owner.userId}::uuid)`;
      await t`select public.add_credential_broker_b1_personnel(${outsider.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;

      const [zeroMembers] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${emptyWs}::uuid, ${owner.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      const [nonMemberReq] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${outsider.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      return { zeroMembers: zeroMembers.r, nonMemberReq: nonMemberReq.r };
    });
    expect(out.zeroMembers).toEqual({ admit: false, condition: "no-members" });
    expect(out.nonMemberReq).toEqual({ admit: false, condition: "no-members" });
  });

  test("check_credential_broker_b1_admission returns non-personnel-member when any workspace member is not in b1_personnel", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      const coMember = await seedUser(t);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${owner.workspaceId}, ${coMember.userId}, 'member')`;
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${owner.userId}::uuid)`;
      // coMember deliberately NOT added to b1_personnel.
      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${coMember.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      const [res] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      return res.r;
    });
    expect(out).toEqual({ admit: false, condition: "non-personnel-member" });
  });

  test("check_credential_broker_b1_admission returns notice-missing on missing, stale, or member_left_at-stamped notice", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${owner.userId}::uuid)`;

      const [missing] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;

      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      const [stale] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v2') as r`;

      await t`reset role`;
      await t`update public.credential_broker_b11_notices set member_left_at = now() where user_id = ${owner.userId} and workspace_id = ${owner.workspaceId}`;
      await t`set local role service_role`;
      const [stamped] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      return { missing: missing.r, stale: stale.r, stamped: stamped.r };
    });
    expect(out.missing).toEqual({ admit: false, condition: "notice-missing" });
    expect(out.stale).toEqual({ admit: false, condition: "notice-missing" });
    expect(out.stamped).toEqual({ admit: false, condition: "notice-missing" });
  });

  test("check_credential_broker_b1_admission returns repo-not-allowlisted on off-allowlist or NULL repo", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${owner.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;

      const [offList] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur', 'other/repo']::text[], 'b11-v1') as r`;
      const [nullElem] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array['jikigai/soleur', null]::text[], 'b11-v1') as r`;
      return { offList: offList.r, nullElem: nullElem.r };
    });
    expect(out.offList).toEqual({ admit: false, condition: "repo-not-allowlisted" });
    expect(out.nullElem).toEqual({ admit: false, condition: "repo-not-allowlisted" });
  });

  test("check_credential_broker_b1_admission returns exact { admit: true } when all conditions hold", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      const coMember = await seedUser(t);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${owner.workspaceId}, ${coMember.userId}, 'member')`;
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur', 'jikigai/docs']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${owner.userId}::uuid)`;
      await t`select public.add_credential_broker_b1_personnel(${coMember.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${owner.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${coMember.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;

      const [withRepos] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${coMember.userId}::uuid, array['jikigai/soleur']::text[], 'b11-v1') as r`;
      const [emptyRepos] = await t<{ r: unknown }[]>`
        select public.check_credential_broker_b1_admission(${owner.workspaceId}::uuid, ${owner.userId}::uuid, array[]::text[], 'b11-v1') as r`;
      return { withRepos: withRepos.r, emptyRepos: emptyRepos.r };
    });
    expect(out.withRepos).toEqual({ admit: true });
    expect(out.emptyRepos).toEqual({ admit: true });
  });

  test("workspace_members trigger stamps member_left_at on DELETE and clears it on INSERT into a listed workspace only", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const owner = await seedUser(t);
      const member = await seedUser(t);
      const unlistedWs = await seedEmptyWorkspace(t, owner.userId);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${owner.workspaceId}, ${member.userId}, 'member')`;
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${unlistedWs}, ${member.userId}, 'member')`;

      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${owner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.record_credential_broker_b11_notice(${member.userId}::uuid, ${owner.workspaceId}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${member.userId}::uuid, ${unlistedWs}::uuid, 'b11-v1')`;
      await t`reset role`;

      await t`delete from public.workspace_members where workspace_id = ${owner.workspaceId} and user_id = ${member.userId}`;
      await t`delete from public.workspace_members where workspace_id = ${unlistedWs} and user_id = ${member.userId}`;

      const [leftListed] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices
         where user_id = ${member.userId} and workspace_id = ${owner.workspaceId}`;
      const [leftUnlisted] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices
         where user_id = ${member.userId} and workspace_id = ${unlistedWs}`;

      // Re-insert into both workspaces: listed clears member_left_at, unlisted keeps it stamped.
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${owner.workspaceId}, ${member.userId}, 'member')`;
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${unlistedWs}, ${member.userId}, 'member')`;

      const [rejoinListed] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices
         where user_id = ${member.userId} and workspace_id = ${owner.workspaceId}`;
      const [rejoinUnlisted] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices
         where user_id = ${member.userId} and workspace_id = ${unlistedWs}`;

      return {
        leftListed: leftListed.left,
        leftUnlisted: leftUnlisted.left,
        rejoinListed: rejoinListed.left,
        rejoinUnlisted: rejoinUnlisted.left,
      };
    });
    expect(out).toEqual({
      leftListed: true,
      leftUnlisted: true,
      rejoinListed: false,
      rejoinUnlisted: true,
    });
  });

  test("L.1471-1 retention sweep: leaving W1 starts clock on W1 only while W2 stays active; past 2 years deletes W1 and keeps W2", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      const w1 = await seedEmptyWorkspace(t, u.userId);
      const w2 = await seedEmptyWorkspace(t, u.userId);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${w1}, ${u.userId}, 'owner'), (${w2}, ${u.userId}, 'owner')`;
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${w1}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.upsert_credential_broker_b1_workspace(${w2}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${w1}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${w2}::uuid, 'b11-v1')`;
      await t`reset role`;

      await t`delete from public.workspace_members where workspace_id = ${w1} and user_id = ${u.userId}`;
      // Still within 2 years -> purge deletes nothing.
      await t`set local role service_role`;
      const [earlyPurge] = await t<{ n: string }[]>`select public.purge_credential_broker_b11_notices() as n`;
      await t`reset role`;

      // Age W1's member_left_at past 2 years.
      await t`update public.credential_broker_b11_notices set member_left_at = now() - interval '2 years 1 day' where user_id = ${u.userId} and workspace_id = ${w1}`;
      await t`set local role service_role`;
      const [latePurge] = await t<{ n: string }[]>`select public.purge_credential_broker_b11_notices() as n`;
      await t`reset role`;

      const remaining = await t<{ workspace_id: string; member_left_at: string | null }[]>`
        select workspace_id, member_left_at from public.credential_broker_b11_notices where user_id = ${u.userId}`;
      return { earlyPurge: Number(earlyPurge.n), latePurge: Number(latePurge.n), remaining, w2 };
    });
    expect(out.earlyPurge).toBe(0);
    expect(out.latePurge).toBeGreaterThanOrEqual(1);
    expect(out.remaining).toEqual([{ workspace_id: out.w2, member_left_at: null }]);
  });

  test("L.1471-1 retention sweep: step 1 clears stale member_left_at for an active member of a listed workspace so sweep keeps row", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${u.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${u.workspaceId}::uuid, 'b11-v1')`;
      await t`reset role`;

      // Simulate stale >2y member_left_at while user is currently active in the listed workspace.
      await t`update public.credential_broker_b11_notices set member_left_at = now() - interval '3 years' where user_id = ${u.userId} and workspace_id = ${u.workspaceId}`;
      await t`set local role service_role`;
      const [purged] = await t<{ n: string }[]>`select public.purge_credential_broker_b11_notices() as n`;
      await t`reset role`;

      const rows = await t<{ member_left_at: string | null }[]>`
        select member_left_at from public.credential_broker_b11_notices where user_id = ${u.userId} and workspace_id = ${u.workspaceId}`;
      return { purged: Number(purged.n), rows };
    });
    expect(out.purged).toBe(0);
    expect(out.rows).toEqual([{ member_left_at: null }]);
  });

  test("L.1471-1 retention sweep: de-listing W1 stamps member_left_at on active members and sweep past 2 years deletes W1 while keeping W2", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      const w1 = await seedEmptyWorkspace(t, u.userId);
      const w2 = await seedEmptyWorkspace(t, u.userId);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${w1}, ${u.userId}, 'owner'), (${w2}, ${u.userId}, 'owner')`;
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${w1}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.upsert_credential_broker_b1_workspace(${w2}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${w1}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${w2}::uuid, 'b11-v1')`;

      // De-list W1 while u is STILL a member of W1.
      const [removed] = await t<{ r: boolean }[]>`select public.remove_credential_broker_b1_workspace(${w1}::uuid) as r`;
      await t`reset role`;
      const [afterDelist] = await t<{ stamped: boolean }[]>`
        select member_left_at is not null as stamped from public.credential_broker_b11_notices where user_id = ${u.userId} and workspace_id = ${w1}`;

      await t`update public.credential_broker_b11_notices set member_left_at = now() - interval '2 years 2 days' where user_id = ${u.userId} and workspace_id = ${w1}`;
      await t`set local role service_role`;
      await t`select public.purge_credential_broker_b11_notices()`;
      await t`reset role`;

      const remaining = await t<{ workspace_id: string }[]>`
        select workspace_id from public.credential_broker_b11_notices where user_id = ${u.userId}`;
      return { removed: removed.r, afterDelist: afterDelist.stamped, remaining: remaining.map((r) => r.workspace_id), w2 };
    });
    expect(out.removed).toBe(true);
    expect(out.afterDelist).toBe(true);
    expect(out.remaining).toEqual([out.w2]);
  });

  test("L.1471-1 retention sweep: step 2 stamps member_left_at after replica-mode member deletion bypassing trigger", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${u.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${u.workspaceId}::uuid, 'b11-v1')`;
      await t`reset role`;

      // Bypass trigger via replica mode (same mechanism anonymise_workspace_members uses).
      await t`set local session_replication_role = 'replica'`;
      await t`delete from public.workspace_members where workspace_id = ${u.workspaceId} and user_id = ${u.userId}`;
      await t`set local session_replication_role = 'origin'`;

      const [beforeSweep] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices where user_id = ${u.userId} and workspace_id = ${u.workspaceId}`;
      await t`set local role service_role`;
      await t`select public.purge_credential_broker_b11_notices()`;
      await t`reset role`;
      const [afterSweep] = await t<{ left: boolean }[]>`
        select member_left_at is not null as left from public.credential_broker_b11_notices where user_id = ${u.userId} and workspace_id = ${u.workspaceId}`;
      return { beforeSweep: beforeSweep.left, afterSweep: afterSweep.left };
    });
    expect(out).toEqual({ beforeSweep: false, afterSweep: true });
  });

  test("Art. 17 erase_credential_broker_b1_b11_user deletes personnel, notices, and memberless solo workspace while keeping multi-member workspace", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const solo = await seedUser(t);
      const teamOwner = await seedUser(t);
      const coMember = await seedUser(t);
      await t`insert into public.workspace_members (workspace_id, user_id, role) values (${teamOwner.workspaceId}, ${coMember.userId}, 'member')`;

      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${solo.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.upsert_credential_broker_b1_workspace(${teamOwner.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${solo.userId}::uuid)`;
      await t`select public.add_credential_broker_b1_personnel(${teamOwner.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${solo.userId}::uuid, ${solo.workspaceId}::uuid, 'b11-v1')`;
      await t`select public.record_credential_broker_b11_notice(${teamOwner.userId}::uuid, ${teamOwner.workspaceId}::uuid, 'b11-v1')`;
      await t`reset role`;

      // Simulate step 5.7 (anonymise_workspace_members): solo workspace has 0 members left; teamOwner's workspace still has coMember.
      await t`delete from public.workspace_members where user_id in (${solo.userId}, ${teamOwner.userId})`;

      await t`set local role service_role`;
      const [soloRes] = await t<{ r: { personnel_deleted: number; notices_deleted: number; workspaces_deleted: number } }[]>`
        select public.erase_credential_broker_b1_b11_user(${solo.userId}::uuid) as r`;
      const [soloAgain] = await t<{ r: { personnel_deleted: number; notices_deleted: number; workspaces_deleted: number } }[]>`
        select public.erase_credential_broker_b1_b11_user(${solo.userId}::uuid) as r`;
      const [teamRes] = await t<{ r: { personnel_deleted: number; notices_deleted: number; workspaces_deleted: number } }[]>`
        select public.erase_credential_broker_b1_b11_user(${teamOwner.userId}::uuid) as r`;
      await t`reset role`;

      const [counts] = await t<{ soloWs: number; teamWs: number }[]>`select
        (select count(*)::int from public.credential_broker_b1_workspaces where workspace_id = ${solo.workspaceId}) as "soloWs",
        (select count(*)::int from public.credential_broker_b1_workspaces where workspace_id = ${teamOwner.workspaceId}) as "teamWs"`;
      return { soloRes: soloRes.r, soloAgain: soloAgain.r, teamRes: teamRes.r, counts };
    });
    expect(out.soloRes).toEqual({ personnel_deleted: 1, notices_deleted: 1, workspaces_deleted: 1 });
    expect(out.soloAgain).toEqual({ personnel_deleted: 0, notices_deleted: 0, workspaces_deleted: 0 });
    expect(out.teamRes).toEqual({ personnel_deleted: 1, notices_deleted: 1, workspaces_deleted: 0 });
    expect(out.counts).toEqual({ soloWs: 0, teamWs: 1 });
  });

  test("Art. 17 ON DELETE CASCADE backstop removes b1_personnel and b11_notices when public.users row is deleted", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.add_credential_broker_b1_personnel(${u.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${u.workspaceId}::uuid, 'b11-v1')`;
      await t`reset role`;

      // Run the saga cleanup RPCs (without erase_credential_broker_b1_b11_user) so FK ON DELETE CASCADE is genuinely tested.
      await t`select public.anonymise_workspace_members(${u.userId}::uuid)`;
      await t`select public.anonymise_organization_membership(${u.userId}::uuid)`;
      await t`select public.anonymise_workspace_member_actions(${u.userId}::uuid)`;
      await t`delete from public.users where id = ${u.userId}`;

      const [left] = await t<{ p: number; n: number }[]>`select
        (select count(*)::int from public.credential_broker_b1_personnel where user_id = ${u.userId}) as p,
        (select count(*)::int from public.credential_broker_b11_notices where user_id = ${u.userId}) as n`;
      return left;
    });
    expect(out).toEqual({ p: 0, n: 0 });
  });

  test("202 down migration guard refuses while any of the three tables is non-empty and passes when empty", async () => {
    expect(DOWN_202_GUARD).toMatch(/202 down refused/);
    const runGuard = async (t: Txn): Promise<string | null> => {
      await t`savepoint g202`;
      const err = await t.unsafe(DOWN_202_GUARD).then(
        () => null,
        (e: { message?: string }) => {
          rethrowIfTransient(e);
          return String(e.message);
        },
      );
      await t`rollback to savepoint g202`;
      return err;
    };

    const out = await rolledBackRaw(sql, async (t) => {
      // Clear any pre-existing test residue inside this rolled-back transaction.
      await t`delete from public.credential_broker_b11_notices`;
      await t`delete from public.credential_broker_b1_personnel`;
      await t`delete from public.credential_broker_b1_workspaces`;

      const empty = await runGuard(t);

      const u = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.add_credential_broker_b1_personnel(${u.userId}::uuid)`;
      await t`reset role`;
      const withPersonnel = await runGuard(t);

      return { empty, withPersonnel };
    });
    expect(out.empty).toBeNull();
    expect(out.withPersonnel).toMatch(/^202 down refused: non-empty B-1\/B-11 store\(s\)/);
  });

  test("216: an unlisted workspace with a member is answered from the list alone, with no scan of members, personnel or notices", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      const other = await seedUser(t);
      const members = await memberCount(t, u.workspaceId);
      await t`set local role service_role`;
      await listAnother(t, other.workspaceId);
      return { members, ...(await measureAdmission(t, u.workspaceId, u.userId)) };
    });
    expect(out.members).toBe(1); // without a member the zero below would prove less
    expect(out.answer).toEqual({ admit: false, condition: "workspace-not-listed" });
    expect(out.read).toMatchObject({ members: 0, personnel: 0, notices: 0 });
    expect(out.read.list).toBeGreaterThan(0);
  });

  test("216 control: a listed workspace does scan all four tables, so the counters see what the function reads", async () => {
    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      await t`set local role service_role`;
      await t`select public.upsert_credential_broker_b1_workspace(${u.workspaceId}::uuid, array['jikigai/soleur']::text[])`;
      await t`select public.add_credential_broker_b1_personnel(${u.userId}::uuid)`;
      await t`select public.record_credential_broker_b11_notice(${u.userId}::uuid, ${u.workspaceId}::uuid, 'b11-v1')`;
      return measureAdmission(t, u.workspaceId, u.userId);
    });
    expect(out.answer).toEqual({ admit: true });
    for (const n of Object.values(out.read)) expect(n).toBeGreaterThan(0);
  });

  test("216 control: after 216's down (203's body) the same unlisted call scans the members; a second down changes nothing, and a later body is refused", async () => {
    // The file is one BEGIN; ... COMMIT; transaction; this one is already open, so exactly those two lines come out.
    expect(DOWN_216.match(/^BEGIN;$/gm)).toHaveLength(1);
    expect(DOWN_216.match(/^COMMIT;$/gm)).toHaveLength(1);
    const statements = DOWN_216.replace(/^(?:BEGIN|COMMIT);$/gm, "");
    expect(topLevelTxControl(statements)).toEqual([]);

    const out = await rolledBackRaw(sql, async (t) => {
      const u = await seedUser(t);
      const other = await seedUser(t);
      const members = await memberCount(t, u.workspaceId);
      await t.unsafe(statements); // as postgres, which owns the function; service_role could not replace it
      const body = async () => (await t<{ m: string }[]>`select md5(prosrc) as m from pg_proc where oid = ${B1_CHECK}::regprocedure`)[0].m;
      const once = await body();
      await t.unsafe(statements);
      const twice = await body();
      await t`savepoint later`;
      // A later migration edits this body, so its comments stay. The refusal must see the edit, not the comments.
      const [{ def }] = await t<{ def: string }[]>`select pg_get_functiondef(${B1_CHECK}::regprocedure) as def`;
      const later = def.replace("v_member_count < 1", "v_member_count < 2");
      const changed = later !== def;
      await t.unsafe(later);
      const refused = await t.unsafe(statements).then(
        () => null,
        (e: { message?: string }) => {
          rethrowIfTransient(e);
          return String(e.message);
        },
      );
      await t`rollback to savepoint later`;
      await t`set local role service_role`;
      await listAnother(t, other.workspaceId);
      return { members, once, twice, changed, refused, ...(await measureAdmission(t, u.workspaceId, u.userId)) };
    });
    expect(out.members).toBe(1);
    expect(out.answer).toEqual({ admit: false, condition: "workspace-not-listed" });
    expect(out.read.members).toBeGreaterThan(0);
    expect(out.twice).toBe(out.once);
    expect(out.changed).toBe(true);
    expect(out.refused).toMatch(/^216 down refused:/);
  });

  test("verify/203 and verify/216 run here, with the columns check_name and bad: every row reads 0, and the access rows read 1 once authenticated may run the check", async () => {
    for (const [name, count, accessRow] of [
      ["203_credential_broker_b1_admission_stable_cte", 2, "b1_admission_is_stable_definer_and_service_role_only"],
      ["216_credential_broker_b1_admission_list_first", 4, "b1_admission_owner_bypasses_rls_and_only_service_role_may_execute"],
    ] as const) {
      const out = await rolledBackRaw(sql, async (t) => {
        const rows = [...(await t.unsafe(verifySql(name)))];
        await t.unsafe(`grant execute on function ${B1_CHECK} to authenticated`);
        return { rows, granted: [...(await t.unsafe(verifySql(name)))] };
      });
      expect(out.rows, name).toHaveLength(count);
      for (const row of out.rows) {
        expect(Object.keys(row), name).toEqual(["check_name", "bad"]);
        expect(row, name).toMatchObject({ check_name: expect.any(String), bad: 0 });
      }
      expect(out.granted.filter((r) => r.bad !== 0), name).toEqual([{ check_name: accessRow, bad: 1 }]);
    }
  });
});
