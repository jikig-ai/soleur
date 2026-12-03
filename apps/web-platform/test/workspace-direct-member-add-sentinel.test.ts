// R4-2 / R5-7 (PR #13387 fix rounds 4-5): account-delete's step-3.0 call (revoke_invitations_and_read_members,
// migration 197; solo path only, R5-1) closes the INVITATION-ACCEPT path into a workspace whose owner is being
// erased. Another path adds a member directly: invite_workspace_member (mig 058, redefined in 063), an owner-only RPC
// granted to `authenticated`, so a browser can call it over PostgREST; a plain `.from("workspace_members")
// .insert|upsert` from app code would be a third. A member added through either after the step-3.0 read is caught
// only later, by finalize's retain mark. This sentinel keeps those paths narrow:
//   - every named direct-add RPC exists as `CREATE ... FUNCTION public.<name>` in the forward migrations (no phantom
//     names that would pass vacuously);
//   - the RPC name appears only in its wrapper (server/workspace-membership.ts), and the wrapper has no caller yet;
//   - no source file inserts or upserts workspace_members through the table API;
//   - the latest invite_workspace_member still requires the caller to hold role = 'owner'.
// The walk covers every source root of apps/web-platform except node_modules, test, e2e and .next (positive control
// below). A new caller must be reviewed against the erasure race before it is allow-listed here.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { join, relative, resolve } from "node:path";
import { describe, expect, test } from "vitest";

const ROOT = resolve(__dirname, "..");
const MIGRATIONS = join(ROOT, "supabase", "migrations");
const SKIP_DIRS = new Set(["node_modules", "test", "e2e", ".next", ".git"]);
const WRAPPERS: Record<string, string[]> = {
  invite_workspace_member: ["server/workspace-membership.ts"],
};
/** Callers of the invite wrapper reviewed against the erasure race (none today). */
const INVITE_WRAPPER_CALLERS: string[] = [];
/** Files allowed to insert or upsert workspace_members through the table API (none). */
const TABLE_WRITERS: string[] = [];
const TABLE_WRITE = /\.from\(\s*["'`]workspace_members["'`]\s*\)\s*\.\s*(?:insert|upsert)\s*\(/;

const strip = (src: string) => src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/[^\n]*/g, "$1");

function sources(): { path: string; code: string }[] {
  const out: { path: string; code: string }[] = [];
  const walk = (dir: string) => {
    for (const name of readdirSync(dir)) {
      if (SKIP_DIRS.has(name)) continue;
      const p = join(dir, name);
      if (statSync(p).isDirectory()) walk(p);
      else if (/\.(ts|tsx|js|jsx|mjs|cjs)$/.test(name) && !/\.test\.[cm]?[jt]sx?$/.test(name)) {
        out.push({ path: relative(ROOT, p), code: strip(readFileSync(p, "utf8")) });
      }
    }
  };
  walk(ROOT);
  return out;
}

/** Forward migrations (never the .down.sql), in number order. */
const forwardMigrations = () =>
  readdirSync(MIGRATIONS)
    .filter((f) => /^\d+_.*\.sql$/.test(f) && !f.endsWith(".down.sql"))
    .sort()
    .map((f) => ({ file: f, sql: readFileSync(join(MIGRATIONS, f), "utf8") }));
const createFn = (name: string) => new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\s*\\(`, "i");

describe("R4-2, R5-7: direct member-add paths are called only through their wrappers", () => {
  const files = sources();
  const migrations = forwardMigrations();

  test("the walk sees every source root and none of the skipped ones (positive control)", () => {
    expect(files.length).toBeGreaterThan(50);
    const roots = new Set(files.map((f) => (f.path.includes("/") ? f.path.split("/")[0] : "<root>")));
    for (const r of ["server", "app", "lib", "components", "hooks", "scripts", "<root>"]) expect(roots, r).toContain(r);
    for (const r of SKIP_DIRS) expect(roots, r).not.toContain(r);
    expect(files.map((f) => f.path)).toContain("middleware.ts");
    const wrapper = files.find((f) => f.path === "server/workspace-membership.ts");
    expect(wrapper?.code).toMatch(/\.rpc\(\s*["'`]invite_workspace_member["'`]/);
  });

  for (const rpc of Object.keys(WRAPPERS)) {
    test(`${rpc} exists as CREATE ... FUNCTION public.${rpc} in a forward migration (no phantom name)`, () => {
      expect(migrations.filter((m) => createFn(rpc).test(m.sql)).map((m) => m.file)).not.toEqual([]);
    });
  }

  test("the phantom-name check has teeth (negative control: a name no migration creates is not found)", () => {
    expect(migrations.some((m) => createFn("add_workspace_member_attestation").test(m.sql))).toBe(false);
  });

  for (const [rpc, allowed] of Object.entries(WRAPPERS)) {
    test(`${rpc} appears only in ${allowed.length ? allowed.join(", ") : "no source file"}`, () => {
      const re = new RegExp(`["'\`]${rpc}["'\`]`);
      const callers = files.filter((f) => re.test(f.code)).map((f) => f.path);
      expect(callers.sort()).toEqual([...allowed].sort());
    });
  }

  test("inviteWorkspaceMember has no caller outside its own module (a new one is reviewed against the erasure race)", () => {
    const callers = files
      .filter((f) => f.path !== "server/workspace-membership.ts" && /\binviteWorkspaceMember\s*\(/.test(f.code))
      .map((f) => f.path);
    expect(callers.sort()).toEqual([...INVITE_WRAPPER_CALLERS].sort());
  });

  test("the table-write pattern matches an insert/upsert chain and nothing else (positive and negative controls)", () => {
    expect(TABLE_WRITE.test(`service.from("workspace_members").insert({ user_id })`)).toBe(true);
    expect(TABLE_WRITE.test(`service\n  .from('workspace_members')\n  .upsert(rows, { onConflict: "x" })`)).toBe(true);
    expect(TABLE_WRITE.test("supabase.from(`workspace_members`) . insert(row)")).toBe(true);
    expect(TABLE_WRITE.test(`service.from("workspace_members").select("user_id")`)).toBe(false);
    expect(TABLE_WRITE.test(`service.from("workspace_member_actions").insert(row)`)).toBe(false);
  });

  test("no source file inserts or upserts workspace_members through the table API", () => {
    expect(files.filter((f) => TABLE_WRITE.test(f.code)).map((f) => f.path).sort()).toEqual([...TABLE_WRITERS].sort());
  });

  test("the latest invite_workspace_member still requires the caller to hold role = 'owner' (it is granted to authenticated)", () => {
    const defining = migrations.filter((m) => createFn("invite_workspace_member").test(m.sql));
    const latest = defining[defining.length - 1];
    expect(latest, "no migration defines invite_workspace_member").toBeDefined();
    const start = latest.sql.search(createFn("invite_workspace_member"));
    const end = latest.sql.indexOf("$$;", start);
    expect(end).toBeGreaterThan(start);
    const body = latest.sql.slice(start, end).replace(/\s+/g, " ");
    // the owner check reads the CALLER's own member row (auth.uid()) and refuses with 42501 when it is not an owner
    expect(body).toMatch(/v_inviter_user_id uuid := auth\.uid\(\)/);
    expect(body).toMatch(
      /SELECT EXISTS \( SELECT 1 FROM public\.workspace_members WHERE workspace_id = p_workspace_id AND user_id = v_inviter_user_id AND role = 'owner' \) INTO v_is_owner/,
    );
    expect(body).toMatch(/IF NOT v_is_owner THEN RAISE EXCEPTION [^;]*USING ERRCODE = '42501'/);
    // the grant that makes it browser-callable (why the owner check matters), from the latest defining migration on
    const later = migrations.slice(migrations.indexOf(latest)).map((m) => m.sql).join("\n");
    expect(later).toMatch(/GRANT EXECUTE ON FUNCTION public\.invite_workspace_member\([^)]*\)\s+TO authenticated/);
  });
});
