import { randomUUID } from "node:crypto";
import { readFileSync } from "node:fs";
import path from "node:path";
import { afterAll, beforeAll, describe, expect, test } from "vitest";
import type postgres from "postgres";
import { normalizeRepoUrl } from "@/lib/repo-url";
import { connect, rolledBackRaw } from "./harness-fixture";

// Live-database cases for 215_workspace_repo_disconnected_at (#14806, CTO ruling Q2 and Q8, CLO S1). Gated like the rest
// of the harness: a local disposable Postgres only. Every case runs in a transaction that rolls back.
//
// A wrong stamp makes a CURRENT working copy look like a leftover, and session start then deletes it with its unsaved
// work, so the "sets nothing" rows matter as much as the "sets" rows.
//
// Synthetic data only (cq-test-fixtures-synthesized-only).

const ENABLED = process.env.RLS_FUZZ_LOCAL === "1";
const DSN = process.env.RLS_FUZZ_DATABASE_URL ?? "postgres://postgres:postgres@127.0.0.1:54322/postgres";
const MIG = path.join(__dirname, "../../supabase/migrations");

type Txn = postgres.TransactionSql<{}>;
let sql: postgres.Sql<{}>;

const BASE = "https://github.com/acme-synth/widget";

/** A solo user with their own organization and workspace (created by the auth.users trigger). */
async function seedUser(t: Txn): Promise<{ user: string; ws: string; org: string }> {
  const user = randomUUID();
  await t`insert into auth.users (id, email) values (${user}, ${`u-${user}@example.test`})`;
  const [m] = await t<{ ws: string; org: string }[]>`
    select w.id as ws, w.organization_id as org from workspace_members m join workspaces w on w.id = m.workspace_id
     where m.user_id = ${user} limit 1`;
  return { user, ws: m.ws, org: m.org };
}

const setUrl = (t: Txn, ws: string, url: string | null) => t`update workspaces set repo_url = ${url} where id = ${ws}`;
const clearStamp = (t: Txn, ws: string) => t`update workspaces set repo_disconnected_at = null where id = ${ws}`;
async function stamp(t: Txn, ws: string): Promise<Date | null> {
  const [r] = await t<{ at: Date | null }[]>`select repo_disconnected_at as at from workspaces where id = ${ws}`;
  return r.at;
}

/** Store `from`, clear any stamp, then write `to`; returns the stamp. */
const change = (from: string | null, to: string | null) =>
  rolledBackRaw(sql, async (t) => {
    const { ws } = await seedUser(t);
    await setUrl(t, ws, from);
    await clearStamp(t, ws);
    await setUrl(t, ws, to);
    return stamp(t, ws);
  });

describe.skipIf(!ENABLED)("workspaces.repo_disconnected_at (local, live database)", () => {
  beforeAll(() => {
    sql = connect(DSN);
  });
  afterAll(async () => {
    if (sql) await sql.end({ timeout: 5 });
  });

  test.each<[string, string | null, string | null]>([
    ["the same value", BASE, BASE],
    ["owner and repository case", BASE, "https://github.com/Acme-Synth/Widget"],
    ["host case", BASE, "https://GitHub.com/acme-synth/widget"],
    ["a trailing slash", BASE, `${BASE}/`],
    ["a .git suffix", BASE, `${BASE}.git`],
    ["mixed suffixes", `${BASE}.git/`, BASE],
    ["surrounding whitespace", ` ${BASE}\n`, BASE],
    ["http instead of https", BASE, "http://github.com/acme-synth/widget"],
    ["a www prefix", BASE, "https://www.github.com/acme-synth/widget"],
    ["a first connect from NULL", null, BASE],
    ["a first connect from the empty string", "", BASE],
    ["NULL to the empty string", null, ""],
  ])("sets nothing for %s", async (_name, from, to) => {
    expect(await change(from, to)).toBeNull();
  });

  test.each<[string, string | null]>([
    ["a disconnect (NULL)", null],
    ["a disconnect (empty string)", ""],
    ["another repository of the same owner", "https://github.com/acme-synth/widget-two"],
    ["the same name under another owner", "https://github.com/other-synth/widget"],
    ["another host", "https://git.example.test/acme-synth/widget"],
    ["a name that only extends the old one", "https://github.com/acme-synth/widget.git.bak"],
  ])("sets the time for %s", async (_name, to) => {
    expect(await change(BASE, to)).toBeInstanceOf(Date);
  });

  // Setup writes the normalized form over whatever is stored, so every spelling it folds must be one repository here too.
  test.each([
    "https://GitHub.com/Acme-Synth/widget.git/",
    "https://github.com/acme-synth/widget.git.git//",
    "  https://github.com/acme-synth/widget  ",
    "HTTPS://github.com/acme-synth/widget",
    "https://github.com/acme-synth/widget/.git",
  ])("saving %j again in its normalized form sets nothing", async (raw) => {
    const to = normalizeRepoUrl(raw);
    expect(to).not.toBe(raw);
    expect(await change(raw, to)).toBeNull();
  });

  // The two production writers send several columns as service_role; every case above sends one as the owner.
  test("the setup and disconnect writes as service_role: only the real changes set the time, and it can be read", async () => {
    await rolledBackRaw(sql, async (t) => {
      const { ws } = await seedUser(t);
      await t`set local role service_role`;
      const setup = (url: string) => t`
        update workspaces set repo_url = ${url}, github_installation_id = null, repo_status = 'cloning', repo_error = null,
               repo_last_synced_at = now() where id = ${ws} and repo_status <> 'cloning' returning id`;
      const ready = () => t`update workspaces set repo_status = 'ready', repo_last_synced_at = now() where id = ${ws}`;
      expect(await setup(BASE)).toHaveLength(1);
      // A second setup while the first one clones is refused by the filter, so its other repository sets no time.
      expect(await setup(`${BASE}-two`)).toHaveLength(0);
      expect(await stamp(t, ws)).toBeNull();
      await ready();
      expect(await setup(`${BASE}.git`)).toHaveLength(1);
      await ready();
      expect(await stamp(t, ws)).toBeNull();
      await t`update workspaces set github_installation_id = null, repo_url = null, repo_status = 'not_connected',
                     repo_last_synced_at = null, repo_error = null where id = ${ws}`;
      expect(await stamp(t, ws)).toBeInstanceOf(Date);
      await clearStamp(t, ws);
      await setup(BASE);
      await ready();
      await setup(`${BASE}-two`);
      expect(await stamp(t, ws)).toBeInstanceOf(Date);
    });
  });

  test("the time is the database's own, and a second real change moves it", async () => {
    await rolledBackRaw(sql, async (t) => {
      const { ws } = await seedUser(t);
      await setUrl(t, ws, BASE);
      await setUrl(t, ws, null);
      const [r] = await t<{ same: boolean }[]>`select repo_disconnected_at = now() as same from workspaces where id = ${ws}`;
      expect(r.same).toBe(true);
      await t`update workspaces set repo_disconnected_at = now() - interval '1 day' where id = ${ws}`;
      await setUrl(t, ws, BASE); // a reconnect is not a disconnect: the old time stays
      const [k] = await t<{ old: boolean }[]>`select repo_disconnected_at < now() as old from workspaces where id = ${ws}`;
      expect(k.old).toBe(true);
      await setUrl(t, ws, `${BASE}-two`);
      const [m] = await t<{ same: boolean }[]>`select repo_disconnected_at = now() as same from workspaces where id = ${ws}`;
      expect(m.same).toBe(true);
    });
  });

  test("an update of other columns sets nothing", async () => {
    await rolledBackRaw(sql, async (t) => {
      const { ws } = await seedUser(t);
      await setUrl(t, ws, BASE);
      await t`update workspaces set repo_status = 'error', repo_last_synced_at = now() where id = ${ws}`;
      expect(await stamp(t, ws)).toBeNull();
    });
  });

  test("re-running the address clean-up of migration 163 rewrites rows and sets nothing (S1)", async () => {
    await rolledBackRaw(sql, async (t) => {
      const { ws } = await seedUser(t);
      await setUrl(t, ws, "https://GitHub.com/Acme-Synth/widget.git/");
      await clearStamp(t, ws);
      await t.unsafe(readFileSync(path.join(MIG, "163_renormalize_repo_url.sql"), "utf8"));
      const [r] = await t<{ url: string; at: Date | null }[]>`
        select repo_url as url, repo_disconnected_at as at from workspaces where id = ${ws}`;
      expect(r).toEqual({ url: "https://github.com/Acme-Synth/widget", at: null });
    });
  });

  test("account deletion clears the time only where no member is left, workspace by workspace", async () => {
    await rolledBackRaw(sql, async (t) => {
      const a = await seedUser(t);
      const co = await seedUser(t);
      // A second workspace in the same organization, which keeps a member.
      const shared = randomUUID();
      await t`insert into workspaces (id, organization_id, name) values (${shared}, ${a.org}, 'synthetic shared')`;
      await t`insert into workspace_members (workspace_id, user_id, role) values (${shared}, ${co.user}, 'member')`;
      for (const ws of [a.ws, shared]) {
        await setUrl(t, ws, BASE);
        await setUrl(t, ws, null); // disconnected: github_installation_id is null, as after a real disconnect
      }
      await t`delete from workspace_members where workspace_id = ${a.ws}`;
      await t`select public.anonymise_organization_membership(${a.user}::uuid)`;
      expect(await stamp(t, a.ws)).toBeNull();
      expect(await stamp(t, shared)).toBeInstanceOf(Date);
    });
  });

  test("account deletion still promotes a replacement owner and clears the GitHub connection (081 unchanged)", async () => {
    await rolledBackRaw(sql, async (t) => {
      const a = await seedUser(t);
      const co = await seedUser(t);
      await t`insert into workspace_members (workspace_id, user_id, role) values (${a.ws}, ${co.user}, 'member')`;
      await t`update workspaces set repo_url = ${BASE}, github_installation_id = 424242, repo_status = 'ready',
                repo_last_synced_at = now() where id = ${a.ws}`;
      await t`delete from workspace_members where workspace_id = ${a.ws} and user_id = ${a.user}`;
      await t`select public.anonymise_organization_membership(${a.user}::uuid)`;
      const [r] = await t`
        select w.github_installation_id as inst, w.repo_status, w.repo_last_synced_at as synced, w.repo_url,
               w.repo_disconnected_at as at, o.owner_user_id as owner
          from workspaces w join organizations o on o.id = w.organization_id where w.id = ${a.ws}`;
      expect(r).toEqual({ inst: null, repo_status: "not_connected", synced: null, repo_url: BASE, at: null, owner: co.user });
    });
  });

  test("only the service role reads the column, and nobody can call the trigger function", async () => {
    const [p] = await rolledBackRaw(sql, async (t) => t<Record<string, boolean>[]>`
      select has_column_privilege('authenticated', 'public.workspaces', 'repo_disconnected_at', 'SELECT') as authed,
             has_column_privilege('service_role', 'public.workspaces', 'repo_disconnected_at', 'SELECT') as service,
             has_function_privilege('anon', 'public.stamp_workspace_repo_disconnected()', 'EXECUTE') as fn_anon,
             has_function_privilege('authenticated', 'public.stamp_workspace_repo_disconnected()', 'EXECUTE') as fn_authed`);
    expect(p).toEqual({ authed: false, service: true, fn_anon: false, fn_authed: false });
  });

  test("the down file removes everything and restores the 081 function; the up file applies again", async () => {
    await rolledBackRaw(sql, async (t) => {
      const body = async () =>
        (await t<{ d: string }[]>`select prosrc as d from pg_proc where oid = 'public.anonymise_organization_membership(uuid)'::regprocedure`)[0].d;
      const column = async () =>
        (await t<{ n: number }[]>`select count(*)::int as n from information_schema.columns
           where table_schema = 'public' and table_name = 'workspaces' and column_name = 'repo_disconnected_at'`)[0].n;
      const up = await body();
      await t.unsafe(readFileSync(path.join(MIG, "215_workspace_repo_disconnected_at.down.sql"), "utf8"));
      expect(await column()).toBe(0);
      const down = await body();
      await t.unsafe(readFileSync(path.join(MIG, "081_anonymise_null_workspace_installation.sql"), "utf8"));
      expect(down).toBe(await body());
      await t.unsafe(readFileSync(path.join(MIG, "215_workspace_repo_disconnected_at.sql"), "utf8"));
      expect(await column()).toBe(1);
      expect(await body()).toBe(up);
    });
  });
});
