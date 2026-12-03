// R4-2 / R5-7 (PR #13387 fix rounds 4-5): account-delete's step-3.0 call (revoke_invitations_and_read_members,
// migration 197; solo path only, R5-1) closes the INVITATION-ACCEPT path into a workspace whose owner is being
// erased. Another path adds a member directly: invite_workspace_member (mig 058, redefined in 063), an owner-only RPC
// granted to `authenticated`, so a browser can call it over PostgREST; a plain `.from("workspace_members")
// .insert|upsert|update` from app code would be a third. A member added through either after the step-3.0 read is caught
// only later, by finalize's retain mark. This sentinel keeps those paths narrow:
//   - every named direct-add RPC exists as `CREATE ... FUNCTION public.<name>` in the forward migrations (no phantom
//     names that would pass vacuously);
//   - the RPC name appears only in its wrapper (server/workspace-membership.ts), and the wrapper has no caller yet;
//   - no source file inserts, upserts or updates workspace_members through the table API;
//   - the latest invite_workspace_member still requires the caller to hold role = 'owner'.
// The walk reads the files git tracks under apps/web-platform (plus untracked ones that are not ignored, so a new file
// counts before it is committed), so build output (dist/, out/, .next/, coverage/) never counts. It skips node_modules,
// test, e2e and .next (positive control below). R8-11: the walk takes its root, and a temporary git repo proves an
// ignored file naming the RPC is not read while an un-ignored one is. A new caller must be reviewed against the erasure
// race before it is allow-listed here.
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, mkdtempSync, readdirSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { describe, expect, test } from "vitest";
import { gitFixtureEnv } from "./helpers/git-fixture-env";

const ROOT = resolve(__dirname, "..");
const MIGRATIONS = join(ROOT, "supabase", "migrations");
// coverage/ is not gitignored here, so an untracked report would otherwise be listed by --others.
const SKIP_DIRS = new Set(["node_modules", "test", "e2e", ".next", ".git", "coverage"]);
const WRAPPERS: Record<string, string[]> = {
  invite_workspace_member: ["server/workspace-membership.ts"],
};
/** Callers of the invite wrapper reviewed against the erasure race (none today). */
const INVITE_WRAPPER_CALLERS: string[] = [];
/** Files allowed to insert, upsert or update workspace_members through the table API (none). */
const TABLE_WRITERS: string[] = [];
const TABLE_WRITE = /\.from\(\s*["'`]workspace_members["'`]\s*\)\s*\.\s*(?:insert|upsert|update)\s*\(/;
/** Build and report output the git walk must never read: gitignored (dist, out, test-results, .next) or skipped. */
const BUILD_DIRS = ["dist", "out", "coverage", "test-results", ".next"];

const strip = (src: string) => src.replace(/\/\*[\s\S]*?\*\//g, "").replace(/(^|[^:"'`])\/\/[^\n]*/g, "$1");

/**
 * Paths relative to `root`, from git: `git -C <root>` anchors the listing to that directory whatever the test's cwd is
 * (the repo root or apps/web-platform). A file deleted in the working tree but still tracked is dropped. `env` is the
 * git child's environment (a fixture repo passes a constructed one; the real repo inherits the test's).
 */
function trackedPaths(root: string, env?: NodeJS.ProcessEnv): string[] {
  const listed = execFileSync("git", ["-C", root, "ls-files", "-z", "--cached", "--others", "--exclude-standard"], {
    encoding: "utf8",
    maxBuffer: 64 * 1024 * 1024,
    env,
  });
  return [...new Set(listed.split("\0").filter(Boolean))].filter((p) => existsSync(join(root, p)));
}

function sources(root: string = ROOT, env?: NodeJS.ProcessEnv): { path: string; code: string }[] {
  return trackedPaths(root, env)
    .filter((p) => !p.split("/").some((seg) => SKIP_DIRS.has(seg)))
    .filter((p) => /\.(ts|tsx|js|jsx|mjs|cjs)$/.test(p) && !/\.test\.[cm]?[jt]sx?$/.test(p))
    .map((p) => ({ path: p, code: strip(readFileSync(join(root, p), "utf8")) }));
}

/** Source files whose code names `rpc` as a string literal (the caller check below). */
const callersOf = (files: { path: string; code: string }[], rpc: string) => {
  const re = new RegExp(`["'\`]${rpc}["'\`]`);
  return files.filter((f) => re.test(f.code)).map((f) => f.path);
};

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
    // R6-11: build output is never tracked, so no path under it is read (checked at every depth, not just the root)
    for (const d of BUILD_DIRS) expect(files.filter((f) => f.path.split("/").includes(d)).map((f) => f.path), d).toEqual([]);
    // R7-12: the walk reads nothing git does not list (tracked, or untracked and not ignored), so an ignored build
    // file is never read whether or not a build has run. Listed here on its own, not through trackedPaths().
    const listed = new Set(
      execFileSync("git", ["-C", ROOT, "ls-files", "-z", "--cached", "--others", "--exclude-standard"], {
        encoding: "utf8",
        maxBuffer: 64 * 1024 * 1024,
      }).split("\0"),
    );
    expect(files.map((f) => f.path).filter((p) => !listed.has(p))).toEqual([]);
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
      expect(callersOf(files, rpc).sort()).toEqual([...allowed].sort());
    });
  }

  test("R8-11: the walk skips a gitignored file naming the RPC and reads an un-ignored one (temporary git repo)", () => {
    const dir = mkdtempSync(join(tmpdir(), "direct-add-sentinel-"));
    try {
      const env = gitFixtureEnv(dir);
      execFileSync("git", ["init", "-q"], { cwd: dir, env });
      const call = `export const add = (s: any) => s.rpc("invite_workspace_member", {});\n`;
      writeFileSync(join(dir, ".gitignore"), "dist/\n");
      mkdirSync(join(dir, "dist"));
      mkdirSync(join(dir, "src"));
      writeFileSync(join(dir, "dist", "x.ts"), call);
      writeFileSync(join(dir, "src", "y.ts"), call);
      // x.ts is on disk: what keeps it out is the ignore rule, not its absence
      expect(existsSync(join(dir, "dist", "x.ts"))).toBe(true);
      const walked = sources(dir, env);
      expect(walked.map((f) => f.path).sort()).toEqual(["src/y.ts"]);
      expect(callersOf(walked, "invite_workspace_member")).toEqual(["src/y.ts"]);
    } finally {
      rmSync(dir, { recursive: true, force: true });
    }
  });

  test("inviteWorkspaceMember has no caller outside its own module (a new one is reviewed against the erasure race)", () => {
    const callers = files
      .filter((f) => f.path !== "server/workspace-membership.ts" && /\binviteWorkspaceMember\s*\(/.test(f.code))
      .map((f) => f.path);
    expect(callers.sort()).toEqual([...INVITE_WRAPPER_CALLERS].sort());
  });

  test("the table-write pattern matches an insert/upsert/update chain and nothing else (positive and negative controls)", () => {
    expect(TABLE_WRITE.test(`service.from("workspace_members").insert({ user_id })`)).toBe(true);
    expect(TABLE_WRITE.test(`service\n  .from('workspace_members')\n  .upsert(rows, { onConflict: "x" })`)).toBe(true);
    expect(TABLE_WRITE.test("supabase.from(`workspace_members`) . insert(row)")).toBe(true);
    // R6-11: an update can move a member row into a workspace (workspace_id) as surely as an insert
    expect(TABLE_WRITE.test(`service.from("workspace_members").update({ workspace_id: target }).eq("user_id", id)`)).toBe(true);
    expect(TABLE_WRITE.test(`service.from("workspace_members").select("user_id")`)).toBe(false);
    expect(TABLE_WRITE.test(`service.from("workspace_member_actions").insert(row)`)).toBe(false);
  });

  test("no source file inserts, upserts or updates workspace_members through the table API", () => {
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
