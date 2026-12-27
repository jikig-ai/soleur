import { describe, it, expect } from "vitest";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";

// Migration-shape test for 202_credential_broker_b1_b11_stores.sql (#11637 PR-3c, PA-43).
// Offline text lint matching the mig-195/198 idiom: asserts lawful-basis annotations,
// RLS/grant posture, SECURITY DEFINER search_path + auth.uid() guards, ON DELETE CASCADE,
// zero seed rows, CHECK constraints, pg_cron schedule, down refusal guard, and verify sentinel.

const DIR = path.join(__dirname, "../../supabase/migrations");
const UP = path.join(DIR, "202_credential_broker_b1_b11_stores.sql");
const DOWN = path.join(DIR, "202_credential_broker_b1_b11_stores.down.sql");
const VERIFY = path.join(__dirname, "../../supabase/verify/202_credential_broker_b1_b11_stores.sql");
const UP_203 = path.join(DIR, "203_credential_broker_b1_admission_stable_cte.sql");
const DOWN_203 = path.join(DIR, "203_credential_broker_b1_admission_stable_cte.down.sql");
const VERIFY_203 = path.join(__dirname, "../../supabase/verify/203_credential_broker_b1_admission_stable_cte.sql");

const read = (p: string): string => (existsSync(p) ? readFileSync(p, "utf8") : "");
const stripComments = (s: string): string => s.replace(/\/\*[\s\S]*?\*\//g, "").replace(/--[^\n]*/g, "");
const squash = (s: string): string => s.replace(/\s+/g, " ").trim();

const raw = read(UP);
const up = stripComments(raw);
const down = stripComments(read(DOWN));
const verify = stripComments(read(VERIFY));
const up203 = stripComments(read(UP_203));
const down203 = stripComments(read(DOWN_203));
const verify203 = stripComments(read(VERIFY_203));

const TABLES = [
  "credential_broker_b1_workspaces",
  "credential_broker_b1_personnel",
  "credential_broker_b11_notices",
] as const;

const RPCS: ReadonlyArray<readonly [string, string]> = [
  ["check_credential_broker_b1_admission", "uuid, uuid, text\\[\\], text"],
  ["upsert_credential_broker_b1_workspace", "uuid, text\\[\\]"],
  ["remove_credential_broker_b1_workspace", "uuid"],
  ["add_credential_broker_b1_personnel", "uuid"],
  ["remove_credential_broker_b1_personnel", "uuid"],
  ["record_credential_broker_b11_notice", "uuid, uuid, text"],
  ["erase_credential_broker_b1_b11_user", "uuid"],
  ["purge_credential_broker_b11_notices", ""],
];

const fnBlock = (name: string): string =>
  up.match(new RegExp(`CREATE\\s+(?:OR\\s+REPLACE\\s+)?FUNCTION\\s+public\\.${name}\\b[\\s\\S]*?\\$\\$;`, "i"))?.[0] ?? "";

const rawTableBlock = (name: string): string =>
  raw.match(new RegExp(`CREATE\\s+TABLE\\s+(?:IF\\s+NOT\\s+EXISTS\\s+)?public\\.${name}\\s*\\([\\s\\S]*?\\n\\);`, "i"))?.[0] ?? "";

const tableBlock = (name: string): string => stripComments(rawTableBlock(name));

describe("migration 202_credential_broker_b1_b11_stores", () => {
  it("ships with a paired down migration and a verify sentinel", () => {
    expect(existsSync(UP)).toBe(true);
    expect(existsSync(DOWN)).toBe(true);
    expect(existsSync(VERIFY)).toBe(true);
  });

  it("has no top-level BEGIN/COMMIT and sets lock_timeout = '5s'", () => {
    expect(up).not.toMatch(/^\s*BEGIN\s*;/im);
    expect(up).not.toMatch(/^\s*COMMIT\s*;/im);
    expect(up).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
  });

  it("checks cross-file FK preconditions via to_regclass", () => {
    expect(up).toMatch(/to_regclass\(\s*'public\.workspaces'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.users'\s*\)/i);
    expect(up).toMatch(/to_regclass\(\s*'public\.workspace_members'\s*\)/i);
  });

  it("inserts zero seed rows outside function definitions", () => {
    // Strip all dollar-quoted function/DO bodies; no top-level INSERT may remain.
    const outsideBodies = up.replace(/\$([A-Za-z_][A-Za-z0-9_]*)?\$[\s\S]*?\$\1\$/g, " ");
    expect(outsideBodies).not.toMatch(/\bINSERT\s+INTO\b/i);
  });

  describe("tables & LAWFUL_BASIS annotations", () => {
    const EXPECTED_COLS: Record<(typeof TABLES)[number], string[]> = {
      credential_broker_b1_workspaces: ["workspace_id", "allowed_repositories", "added_at"],
      credential_broker_b1_personnel: ["user_id", "added_at"],
      credential_broker_b11_notices: ["user_id", "workspace_id", "notice_version", "recorded_at", "member_left_at"],
    };

    for (const t of TABLES) {
      it(`${t}: carries inline -- LAWFUL_BASIS: Art. 6(1)(f) annotation on every column`, () => {
        const block = rawTableBlock(t);
        expect(block, `CREATE TABLE ${t}`).not.toBe("");
        for (const col of EXPECTED_COLS[t]) {
          const line = block.split("\n").find((l) => new RegExp(`^\\s*${col}\\b`).test(l));
          expect(line, `${t}.${col} line`).toBeDefined();
          expect(line, `${t}.${col} LAWFUL_BASIS`).toMatch(/--\s*LAWFUL_BASIS:\s*Art\. 6\(1\)\(f\)/i);
        }
      });
    }

    it("credential_broker_b1_workspaces: validates allowed_repositories (1..64 + credential_broker_repos_valid) and cascades on workspace delete", () => {
      const b = squash(tableBlock("credential_broker_b1_workspaces"));
      expect(b).toMatch(/workspace_id\s+uuid\s+PRIMARY\s+KEY\s+REFERENCES\s+public\.workspaces\s*\(\s*id\s*\)\s+ON\s+DELETE\s+CASCADE/i);
      expect(b).toMatch(/cardinality\(allowed_repositories\)\s+BETWEEN\s+1\s+AND\s+64/i);
      expect(b).toMatch(/public\.credential_broker_repos_valid\(allowed_repositories\)/i);

      const validator = fnBlock("credential_broker_repos_valid");
      expect(validator).toMatch(/\bIMMUTABLE\b/i);
      expect(validator).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp/i);
      expect(validator).toContain("^[a-z0-9]([a-z0-9-]{0,38})/[a-z0-9._-]{1,100}$");
      expect(validator).toMatch(/\.git/);
      expect(up203).toMatch(/array_ndims\(\s*p_repos\s*\)\s+IS\s+DISTINCT\s+FROM\s+1/i);
    });

    it("credential_broker_b1_personnel: user_id PK references public.users(id) ON DELETE CASCADE", () => {
      const b = squash(tableBlock("credential_broker_b1_personnel"));
      expect(b).toMatch(/user_id\s+uuid\s+PRIMARY\s+KEY\s+REFERENCES\s+public\.users\s*\(\s*id\s*\)\s+ON\s+DELETE\s+CASCADE/i);
    });

    it("credential_broker_b11_notices: ON DELETE CASCADE FKs, notice_version regex CHECK, composite PK, and partial purge index", () => {
      const b = squash(tableBlock("credential_broker_b11_notices"));
      expect(b).toMatch(/user_id\s+uuid\s+NOT\s+NULL\s+REFERENCES\s+public\.users\s*\(\s*id\s*\)\s+ON\s+DELETE\s+CASCADE/i);
      expect(b).toMatch(/workspace_id\s+uuid\s+NOT\s+NULL\s+REFERENCES\s+public\.workspaces\s*\(\s*id\s*\)\s+ON\s+DELETE\s+CASCADE/i);
      expect(b).toContain("^b11-v[0-9]+(\\.[0-9]+)?$");
      expect(b).toMatch(/PRIMARY\s+KEY\s*\(\s*user_id\s*,\s*workspace_id\s*\)/i);
      expect(squash(up)).toMatch(
        /CREATE\s+INDEX\s+IF\s+NOT\s+EXISTS\s+credential_broker_b11_notices_purge_idx\s+ON\s+public\.credential_broker_b11_notices\s*\(\s*member_left_at\s*\)\s+WHERE\s+member_left_at\s+IS\s+NOT\s+NULL\s*;/i,
      );
    });
  });

  describe("RLS & grant posture", () => {
    for (const t of TABLES) {
      it(`${t}: RLS enabled (never FORCE), explicit REVOKE ALL from PUBLIC, anon, authenticated, service_role`, () => {
        expect(up).toMatch(new RegExp(`ALTER\\s+TABLE\\s+public\\.${t}\\s+ENABLE\\s+ROW\\s+LEVEL\\s+SECURITY\\s*;`, "i"));
        expect(up).toMatch(
          new RegExp(`REVOKE\\s+ALL\\s+ON\\s+(?:TABLE\\s+)?public\\.${t}\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`, "i"),
        );
      });
    }

    it("never uses FORCE ROW LEVEL SECURITY or creates any RLS policy", () => {
      expect(up).not.toMatch(/\bFORCE\s+ROW\s+LEVEL\s+SECURITY\b/i);
      expect(up).not.toMatch(/\bCREATE\s+POLICY\b/i);
    });

    it("grants SELECT ONLY to service_role on b1_personnel and b11_notices, and zero grants on b1_workspaces", () => {
      expect(up).toMatch(/GRANT\s+SELECT\s+ON\s+TABLE\s+public\.credential_broker_b1_personnel\s+TO\s+service_role\s*;/i);
      expect(up).toMatch(/GRANT\s+SELECT\s+ON\s+TABLE\s+public\.credential_broker_b11_notices\s+TO\s+service_role\s*;/i);
      expect(up).not.toMatch(/GRANT\s+(ALL|INSERT|UPDATE|DELETE)\b[^;]*\bON\s+(?:TABLE\s+)?public\.credential_broker_b1_personnel\b/i);
      expect(up).not.toMatch(/GRANT\s+(ALL|INSERT|UPDATE|DELETE)\b[^;]*\bON\s+(?:TABLE\s+)?public\.credential_broker_b11_notices\b/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(?:TABLE\s+)?public\.credential_broker_b1_workspaces\b/i);
      expect(up).not.toMatch(/GRANT\b[^;]*\bON\s+(?:TABLE\s+)?public\.credential_broker_[^;]*\bTO\s+[^;]*\b(PUBLIC|anon|authenticated)\b/i);
      expect(raw).toMatch(/^--\s*soleur:no-data-api:\s*public\.credential_broker_b1_workspaces\s+—\s+\S+/m);
    });
  });

  describe("trigger & SECURITY DEFINER RPCs", () => {
    it("installs credential_broker_b11_sync_membership AFTER INSERT OR DELETE trigger on workspace_members", () => {
      const trigFn = fnBlock("credential_broker_b11_sync_membership");
      expect(trigFn).toMatch(/RETURNS\s+trigger/i);
      expect(trigFn).toMatch(/SECURITY\s+DEFINER/i);
      expect(trigFn).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
      expect(squash(up)).toMatch(
        /CREATE\s+TRIGGER\s+credential_broker_b11_sync_membership\s+AFTER\s+INSERT\s+OR\s+DELETE\s+ON\s+public\.workspace_members\s+FOR\s+EACH\s+ROW\s+EXECUTE\s+FUNCTION\s+public\.credential_broker_b11_sync_membership\(\)\s*;/i,
      );
      // Must not mimic WORM trigger names (check-tom4-rls-posture.sh Assertion 17).
      expect(up).not.toMatch(/_(?:no_mutate|no_update|no_delete)\b/i);
    });

    for (const [name, args] of RPCS) {
      it(`${name}: SECURITY DEFINER, pins search_path = public, pg_temp, guards auth.uid() IS NOT NULL, and is service_role only`, () => {
        const block = fnBlock(name);
        expect(block, `${name} block`).not.toBe("");
        expect(block).toMatch(/SECURITY\s+DEFINER/i);
        expect(block).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
        expect(block).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
        expect(block).toMatch(/ERRCODE\s*=\s*'42501'/i);

        const sig = args === "" ? "" : args.replace(/,\s*/g, "\\s*,\\s*");
        expect(up).toMatch(
          new RegExp(
            `REVOKE\\s+ALL\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+FROM\\s+PUBLIC\\s*,\\s*anon\\s*,\\s*authenticated\\s*,\\s*service_role\\s*;`,
            "i",
          ),
        );
        expect(up).toMatch(
          new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}\\s*\\(\\s*${sig}\\s*\\)\\s+TO\\s+service_role\\s*;`, "i"),
        );
        expect(up).not.toMatch(
          new RegExp(`GRANT\\s+EXECUTE\\s+ON\\s+FUNCTION\\s+public\\.${name}[^;]*\\bTO\\s+[^;]*\\b(PUBLIC|anon|authenticated)\\b`, "i"),
        );
      });
    }

    it("check_credential_broker_b1_admission enforces all 5 refusal conditions atomically (STABLE single-CTE in 203)", () => {
      const b = squash(fnBlock("check_credential_broker_b1_admission"));
      for (const cond of [
        "workspace-not-listed",
        "no-members",
        "non-personnel-member",
        "notice-missing",
        "repo-not-allowlisted",
      ]) {
        expect(b).toContain(`'${cond}'`);
      }
      expect(b).toMatch(/p_repositories\s*<@\s*v_allowed_repos/i);

      // Migration 203 upgrades check_credential_broker_b1_admission to STABLE single-CTE MVCC snapshot
      // without mutating immutable dev-ledgered 202 (#8583).
      expect(existsSync(UP_203)).toBe(true);
      expect(existsSync(DOWN_203)).toBe(true);
      expect(existsSync(VERIFY_203)).toBe(true);
      expect(up203).not.toMatch(/^\s*BEGIN\s*;/im);
      expect(up203).not.toMatch(/^\s*COMMIT\s*;/im);
      expect(up203).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
      const b203 = squash(
        up203.match(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.check_credential_broker_b1_admission\b[\s\S]*?\$\$;/i)?.[0] ?? "",
      );
      expect(b203).toMatch(/\bSTABLE\b/i);
      expect(b203).toMatch(/SECURITY\s+DEFINER/i);
      expect(b203).toMatch(/SET\s+search_path\s*=\s*public\s*,\s*pg_temp\b/i);
      expect(b203).toMatch(/IF\s+auth\.uid\(\)\s+IS\s+NOT\s+NULL\s+THEN/i);
      expect(b203).toMatch(/\bWITH\s+ws\s+AS\b[\s\S]*?\bmembers\s+AS\b/i);
      expect(down203).toMatch(/CREATE\s+OR\s+REPLACE\s+FUNCTION\s+public\.check_credential_broker_b1_admission/i);
      expect(verify203).toMatch(/\bAS\s+bad\b/i);
      expect(verify203).toContain("provolatile = 's'");
      expect(verify203).toContain("array_ndims(p_repos)");
    });

    it("erase_credential_broker_b1_b11_user cleans personnel, notices, and memberless solo workspace", () => {
      const b = squash(fnBlock("erase_credential_broker_b1_b11_user"));
      expect(b).toMatch(/DELETE\s+FROM\s+public\.credential_broker_b1_personnel\b/i);
      expect(b).toMatch(/DELETE\s+FROM\s+public\.credential_broker_b11_notices\b/i);
      expect(b).toMatch(/DELETE\s+FROM\s+public\.credential_broker_b1_workspaces\b[\s\S]*?NOT\s+EXISTS\s*\(\s*SELECT\s+1\s+FROM\s+public\.workspace_members\b/i);
    });

    it("schedules daily pg_cron job credential_broker_b11_retention_purge at 04:00 UTC", () => {
      expect(up).toContain("'credential_broker_b11_retention_purge'");
      expect(up).toContain("'0 4 * * *'");
      expect(up).toMatch(/cron\.unschedule\s*\(\s*'credential_broker_b11_retention_purge'\s*\)/i);
      expect(up).toMatch(/public\.purge_credential_broker_b11_notices\s*\(\s*\)/i);
    });
  });

  describe("down migration & verify sentinel", () => {
    it("down migration refuses non-empty tables under lock_timeout = '5s', unschedules cron, and drops objects", () => {
      expect(down).toMatch(/SET\s+LOCAL\s+lock_timeout\s*=\s*'5s'\s*;/i);
      expect(down).toMatch(/LOCK\s+TABLE\s+public\.credential_broker_b1_workspaces/i);
      expect(down).toMatch(/RAISE\s+EXCEPTION\s+'202 down refused:/i);
      expect(down).toMatch(/cron\.unschedule\s*\(\s*'credential_broker_b11_retention_purge'\s*\)/i);
      expect(down).toMatch(/DROP\s+TRIGGER\s+IF\s+EXISTS\s+credential_broker_b11_sync_membership\s+ON\s+public\.workspace_members/i);
      for (const [name] of RPCS) {
        expect(down).toMatch(new RegExp(`DROP\\s+FUNCTION\\s+IF\\s+EXISTS\\s+public\\.${name}\\s*\\(`, "i"));
      }
      for (const t of TABLES) {
        expect(down).toMatch(new RegExp(`DROP\\s+TABLE\\s+IF\\s+EXISTS\\s+public\\.${t}\\s*;`, "i"));
      }
      expect(down.indexOf("RAISE EXCEPTION")).toBeLessThan(down.search(/DROP\s+TRIGGER/i));
      expect(down.search(/DROP\s+TRIGGER\b/i)).toBeLessThan(down.search(/LOCK\s+TABLE\b/i));
      expect(down.lastIndexOf("RAISE EXCEPTION")).toBeGreaterThan(down.search(/LOCK\s+TABLE\b/i));
      expect(down.lastIndexOf("RAISE EXCEPTION")).toBeLessThan(down.search(/DROP\s+FUNCTION/i));
    });

    it("verify sentinel checks all 3 tables, RLS/grants, trigger, all 8 RPCs, and pg_cron", () => {
      expect(verify).toMatch(/\bAS\s+bad\b/i);
      for (const t of TABLES) {
        expect(verify).toContain(`public.${t}`);
      }
      for (const [name] of RPCS) {
        expect(verify).toContain(`public.${name}(`);
      }
      expect(verify).toContain("credential_broker_b11_sync_membership");
      expect(verify).toContain("credential_broker_b11_retention_purge");
      expect(verify).toContain("search_path=public, pg_temp");
      expect(verify).not.toMatch(/to_regnamespace\(\s*'cron'\s*\)\s+IS\s+NULL/i);
      expect(verify).toMatch(/\bactive\s*=\s*true\b/i);
      expect(verify).toMatch(/command\s+LIKE\s+'%purge_credential_broker_b11_notices%'/i);
    });
  });
});
